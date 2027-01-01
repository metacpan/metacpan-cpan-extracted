=head1 NAME

Vertigan::File - The swiss army chainsaw of file toolboxes

=head1 DESCRIPTION

This is the library I wish I'd had when I started writing in PERL one score and 
ten years ago. It allows you to operate directly on filenames without having to 
think about file handles, locks, codesets and race conditions (unless you want 
to). It defaults to doing the right thing so when you slurp a file it's already
been locked and converted to UTF8. When you write a file it's locked and 
atomically written so you won't get bitten by race conditions. If you need 
granular control all functions can be configured with a universal L<options hash|/"OPTIONS HASH">.

It's not just baby's first file slurper though - things the gurus won't tell you 
about like an unsafe option to flag text as UTF8 without parsing for a 100X 
speed increase lie below as well as a safe_cat function that can't fail at
writing data. Also a motley collection of utility functions I've had need for 
over the years have now moved to L<Vertigan::File::Util>. 

=cut

package Vertigan::File;
use v5.14;
use warnings;
use Exporter;
use version 0.77;
use Fcntl qw(:DEFAULT :flock :seek);
use Time::HiRes qw(usleep);
use File::Spec;
use Vertigan::String qw(encode decode flagutf8 lckeys);
use Carp qw(croak);
use Vertigan::Logging qw(error warning);

our $VERSION = version->declare('v0.0.7');
our @ISA     = qw(Exporter);
our (@EXPORT, @EXPORT_OK, %EXPORT_TAGS);

# This module and Vertigan::File::Util are one unit for Carp, so an error or a
# croak in either reports the line of the program that called them
our @CARP_NOT = qw(Vertigan::File::Util);

# The library directory, if this file was found by a relative path ("use lib
# 'lib'"): that path stops working if the program changes directory before
# Vertigan::File::Util or Vertigan::File::Path is loaded
my $LIB;
unless (File::Spec->file_name_is_absolute(__FILE__)) {
	($LIB) = File::Spec->rel2abs(__FILE__) =~ m{\A(.+)[/\\]Vertigan[/\\]File\.pm\z}s;
}

# The functions of Vertigan::File::Util that this module uses, or that may be
# called by a full name here from when they were part of it: _load puts them in
# this package, and AUTOLOAD calls it if one is needed before that
my %UTIL;

BEGIN {
	%UTIL = map { $_ => 1 } qw(make_dir remove_dir deltree copy_file touch_file filename_parts dir_sep pwd
								check_path clean_path get_dir get_mode unique_name tmpdir);
	my @stnd = qw(file2hash hash2file slurp burp file_write file_default path);
	my @open = qw(open4read open4write close_file write_file read_file clear_file move_file safe_cat atomic_open tmpfile);
	my @lock = qw(lock_file unlock_file dot_unlock dot_lock);
	@EXPORT      = @stnd;
	@EXPORT_OK   = (@open, @lock, @EXPORT);
	%EXPORT_TAGS = (
		'all'     => [ @EXPORT_OK ],
		'io'      => [ @open      ],
		'std'     => [ @stnd      ],
		'lock'    => [ @lock      ],
	);
	# import is replaced by one that also understands :fatal (see the POD).
	# Everything that reports an error when it fails is covered; file_default,
	# whose false result is an answer, is not.
	*import = Vertigan::Logging::fatal_import(grep { $_ ne 'file_default' } @{ $EXPORT_TAGS{'all'} });
}

my (%dotlocked, %writeopen, %readopen, %tmpopen);
my %writeonly;   # names in %writeopen whose handle can't be read through
# For exit cleanup across fork and chdir: the pid that created each temp file
# and lock, and its absolute path (resolved when it was made, before any chdir),
# so each process removes what it made and neither removes the other's.
my (%tmp_abs, %dot_pid, %dot_abs, %dot_name);
my $PID = $$;    # the process that opened the handles; only it closes them at exit

# Every option name the module accepts in an options hash, with its
# module-wide default where it has one and undef where it doesn't.
# Vertigan::File::Util shares it (see _defaults): its get_dir relies on this
# list to tell general options from check_path filters, so a new option
# should be added here too.
my %Default = (
	tries  => 40,
	delay  => 50,
	nolock => 0,
	mode => 0644,
	dirmode => 0755,
	map { $_ => undef } qw(access append binmode buffer bytes checkpid chmod chomp dir
		encode encoding eol exclusive ext failfast fast flags force group keep layer noclose
		notemp owner pidgrace prefer safe staleage sync sys uid user verbose)
);

=head1 SYNOPSIS

  use Vertigan::File;
  
  my @lines = slurp $file;
  burp $file, @lines;

  my %conf = file2hash $file;
  hash2file \%conf, $file;

=cut

sub file_default {
my %in = (ref $_[0] eq 'HASH') ? lckeys shift : lckeys @_;
for my $k ('mode', 'dirmode') {
	next unless (defined $in{$k});
	$in{$k} = oct_mode($in{$k});
}
my @keys = keys %in;
# Everything is checked before anything is changed, so a call that croaks
# changes nothing
if (defined wantarray && ! wantarray && @keys > 1) {
	croak "file_default: in scalar context only one default can be set; assign to a hash to set several";
}
my %old = map { $_ => $Default{$_} } @keys;
for (@keys) { $Default{$_} = $in{$_}; }
return %old if (wantarray);
return $old{ $keys[0] } if (@keys);
return undef;
}

=head2 use Vertigan::File qw ( :fatal );

  use Vertigan::File qw(:std :fatal);          # the defaults, made fatal
  use Vertigan::File qw(read_file :fatal);     # just read_file, made fatal
  use Vertigan::File qw(:io :lock :fatal);

  my $conf = read_file($file);   # croaks, at this line, if it can't be read

Not a group of functions but a switch that can be added to any import list.
It makes the functions you import in that list croak when they fail, as
C<autodie> does for Perl's own, instead of reporting the error and returning
false. The message is the reason, as it would have been reported, and the
croak is at your line. The error is then not also reported to the outputs
set by L<Vertigan::Logging>, so it appears once.

Every function that reports an error when it fails is covered, which is all but
L</file_default>. A function covered by C<:fatal> does not croak for a result
that is simply empty, such as an empty file read as a list. The functions of
L<Vertigan::File::Util> have a C<:fatal> of their own, in that module's import.

Only the names in your own import list are changed, and only in your own
package. Calls by the full name, such as C<Vertigan::File::read_file(...)>,
are not covered, nor are the module's own calls to its functions.

=head2 use Vertigan::File qw ( :std );

Exports all the top level functions that allow file operations on filenames 
and abstract away the gory details of file handles: the L</slurp>, L</burp>,
L</file2hash>, L</hash2file> and L</file_default> functions, and L</path>, which
makes an object of a path. These are the defaults, which you get with no list.

=head3 file_default

  file_default({ tries => 10, delay => 100, mode => '0640' });
  file_default(tries => 10, delay => 100);   # flat list also accepted

Overrides the module-wide defaults used when an option isn't supplied
explicitly. Currently covers C<tries>, C<delay>, C<mode> and C<dirmode>.
Takes either a hash reference or a flat list of key/value pairs. C<mode>
and C<dirmode> are read as described for C<mode> in the
L<options hash|/"OPTIONS HASH">; an invalid one croaks.

It returns the values the defaults had before the call, so they can be put
back afterwards. In scalar context it returns the previous value of the one
default being set; in list context it returns a hash of the previous values
of every default named, whatever their number. Setting several defaults in
scalar context croaks, as there is no single value to return. In void context
nothing is returned. A default that was never set comes back as C<undef>, and
C<mode> and C<dirmode> come back as numbers, ready to pass in again. The
keys come back in lower case. A call that croaks changes nothing.

  my $olddelay = file_default(delay => 25);       # 50, unless changed before
  my %old = file_default(delay => 10, tries => 5);
  # ... code that needs different defaults ...
  file_default(%old);                             # put both back

=head3 slurp

  @array = slurp $file;             # Return $file as an array
  @array = slurp $file, {chomp=>0}; # Don't chomp line endings.

Reads in a file and returns it as an array with the line endings chomped. Can
also return a scalar or load an array string by pointer. Is a wrapper for the
more extensively documented L</read_file> with the C<chomp> option preset to
true. Can be extensively modified through the L<standard options hash|/"OPTIONS HASH">.
If the file can't be read the reason is reported at error level and, as for
L</read_file>, it returns undef in scalar context or an empty list in list
context. A missing file name croaks.

=cut

sub slurp {
my $opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
unless (defined $_[0]) { croak "slurp: please supply a file name or handle"; }
$opt->{'chomp'} = 1 unless (exists $opt->{'chomp'});
if (wantarray) { return &read_file(@_, $opt); }
else { &read_file(@_, $opt); }
}

=head3 burp

  burp $file, @array;              # Write @array to $file
  burp $file, @array, {EOL=>undef}; # Don't append line endings.

Takes a filename and an array/string/pointer to write to it. By default each
line of an array gets C<$/> (normally C<"\n">) appended. That is a plain LF on
every platform, Windows included; pass C<{EOL=E<gt>"\r\n"}> for CRLF. Is a wrapper for the
more extensively documented L</write_file> with the C<EOL> option preset to
default. Can be extensively modified through the L<standard options hash|/"OPTIONS HASH">.
Returns 1 on success. If the file can't be written the reason is reported at
error level and, as for L</write_file>, it returns undef. A missing file name
croaks.

=cut

sub burp {
my $opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
unless (defined $_[0]) { croak "burp: please supply a file name or handle"; }
$opt->{'eol'} = $/ unless (exists $opt->{'eol'});
&write_file(@_, $opt);
}

=head3 file2hash

  my %hash = file2hash $file;          # Reads key:val from each line of $file
  file2hash($file,\%hash);             # Pass hash reference instead
  file2hash($file,\%hash,'=');         # Use '=' as the separator
  file2hash($file,\%hash,'\s*=\s*');   # A string is a regexp, so this is too
  file2hash($file,\%hash,qr/\s*=\s*/); # ...as is a qr// object
  file2hash($file,\%hash,\%opts);      # Pass an options hash
  # Passing anonymous options hash
  my %hash = file2hash($file, { nolock=>1, encoding=>'UTF8' }, '=');
  # Ignore lines starting with '#'
  my %hash = file2hash($file, { comment=>'#' }, '=');

Takes a file name as the first parameter and returns/fills a hash made from
splitting each line at the first ':' or a supplied separator. The separator is
a regular expression, given as a string or a C<qr//> object, so C<'='> and
C<'\h*=\h*'> both work. Write a character that is special in a regexp (C<|>,
C<.>, C<*>, C<+>, C<?>, C<(>, C<[>, C<\>, C<^>, C<$>) with a backslash, or quote
it with C<qr/\Q|\E/>. A pattern that doesn't compile croaks. Captures inside
the pattern are fine: the key is always what comes before the first match.

B<NB:> what a hash reference argument means depends on context. In list
context (C<my %h = file2hash(...)>) it is the
L<standard options hash|/"OPTIONS HASH">; otherwise the first hash reference
is the hash to be filled, and an options hash must come after it. The options hash and
separator can be passed in any order but come after a passed hash reference.

Keys and values come back exactly as the file holds them: nothing is
unescaped, so a backslash is a backslash. Windows (CRLF) line endings are
accepted, blank lines are skipped, and if a key appears more than once the
last line wins. With the C<comment> option set to a string, any line that
starts with that string is ignored: C<< comment=E<gt>'#' >> skips C<# note> but
not C<  # note>, since the line has to start with it, and a key that
starts with the string can't be read while it is set. The line is dropped
before the separator is looked for, so a comment may contain the separator. The
string must be non-empty with no line ending, otherwise it croaks. C<undef> or
leaving it out turns it off. A line with no separator is skipped, and the skipped lines
are reported in a single warning that gives their line numbers but not their
content, which may be sensitive. An empty file is not a problem: it gives an
empty hash and no warning.

When it fills a hash it returns 1, including for an empty file, so a
failure (undef) is the only false result. In list context an empty file and
a failure both give an empty list; pass a hash reference to tell them
apart.

=cut

sub file2hash {
local $@;   # a separator pattern is compiled with eval; leave the caller's $@ alone
my $wa = wantarray; my $hash; my $sep = ':';
my $file = shift; my $opts;
unless (defined $file) { croak "file2hash: please supply a file name or handle"; }
if (defined $_[0]) {  # Check for second parameter
	if (ref $_[0] eq 'HASH') { 
		if ($wa) { $opts = lckeys shift; }
		else { $hash = shift; }
	}
	else {
		unless ($wa) { croak "file2hash: the second argument must be a hash reference"; }
		$sep = shift; 
	}
}
if (defined $_[0]) {  # Check for third parameter
	if (ref $_[0] eq 'HASH') { $opts = lckeys shift; }
	else { $sep = shift; }
}
if (defined $_[0]) {  # Check for fourth parameter
	if (ref $_[0] eq 'HASH') { $opts = lckeys shift; }
	else { $sep = shift; }
}
$opts //= {};   # always a hash, so it can be passed on to the functions called below
unless (ref $sep eq 'Regexp' || (defined $sep && length $sep)) {
	croak "file2hash: separator must be a non-empty string or a qr// regexp";
}
my $comment = $opts->{'comment'};
if (defined $comment && (ref $comment || ! length $comment || $comment =~ /[\r\n]/)) {
	croak "file2hash: comment must be a non-empty string with no line ending";
}
my $slurp;
&read_file($file,\$slurp,$opts);
return unless (defined $slurp);   # read_file has already reported why
my (@pairs,@bad);
# Fast path for the usual file: one regex over the whole file, provided every
# line is a pair (a blank or malformed line, or a separator that is a pattern,
# takes the full path below). Only a string with no regex metacharacter is
# read here, where it means the same as a pattern and as literal text. A
# comment line could look like a pair, so the comment option takes the full path.
if (! defined $comment && ref $sep ne 'Regexp' && $sep !~ /[\\\[\](){}.*+?^\$|]/) {
	# CRs are line endings (hash2file never writes one inside a record), so
	# they are stripped first and the plain greedy pattern does the rest
	$slurp =~ s/\r$//mg if (index($slurp, "\r") >= 0);
	@pairs = $slurp =~ /^(.*?)\Q$sep\E(.*)$/mg;
	my $lines = ($slurp =~ tr/\n//);
	$lines++ if (length $slurp && substr($slurp, -1) ne "\n");
	if (@pairs == 2 * $lines) {
		if ($wa) { return @pairs; }
		%{$hash} = @pairs;
		return 1;
	}
	@pairs = ();
}
# The separator is a regular expression, as a string or a qr// object (the
# documented API). (.*?) is the first capture group, so $1 is always the key
# even when the caller's pattern contains captures of its own.
my $sepre = eval { qr/^(.*?)(?:$sep)/s };
unless (defined $sepre) {
	(my $why = $@) =~ s/ at \S+ line \d+\.?\s*\z//s;
	croak "file2hash: invalid separator pattern '$sep': $why";
}
my $n = 0;
for my $line (split /\n/, $slurp) {
	$n++;
	$line =~ s/\r\z//;   # CRLF line endings
	next if ($line eq '');
	next if (defined $comment && index($line, $comment) == 0);
	if ($line =~ $sepre) {
		my ($k,$v) = ($1, substr($line, $+[0]));
		push @pairs, $k, $v;
	} else { push @bad, $n; }
}
if (@bad) {
	# Line numbers only: the content of a malformed line may be sensitive
	my @show = (@bad > 5) ? (@bad[0..4], '...') : @bad;
	warning "ignored " . scalar(@bad) . " line(s) with no separator in $file (line " . join(', ', @show) . ")";
}
if ($wa) { return @pairs; }
%{$hash} = @pairs;
return 1;
}

=head3 hash2file

  hash2file \%hash, $file;           # Writes %hash to $file as "key:val\n"
  hash2file(\%hash,$file,'|');       # Use pipe char instead of ':'
  hash2file(\%h,$f,{EOL=>"\r\n"});   # Use windows line feeds

The counterpart to L</file2hash>, this function writes a hash to disk with one
"key:value" line per key. The separator is written as it is, but file2hash reads
it as a regular expression, so a separator such as C<|> is read back with
C<'\|'> or C<qr/\Q|\E/>. The separator and L<options hash|/"OPTIONS HASH">
can be passed in either order but the first 2 parameters must be a hash
reference and file name.

This is a plain, quick way to save a hash, not a data format. To keep every
line one record, line endings (LF and CR) are removed from keys and values, and
the separator is removed from keys (and so is the end of a key that would join
the separator written after it into an earlier one), so no content can add,
remove or alter records when the file is read back. A value may contain the separator, since
lines are split at its first occurrence. An C<undef> value is written as an
empty one. Nothing else is changed, so what comes back is what was written
less those characters, and different keys that become the same text collapse
into one. Use the same separator to read the file back: C<file2hash> takes it
as a regular expression (see above).

The separator must be a non-empty string with no line ending. C<EOL> may only
be C<"\n"> or C<"\r\n">. If the separator or C<EOL> is invalid, or the first
argument isn't a hash reference, it croaks and nothing is written. Returns 1
on success; if the file can't be written the reason is reported at error level
and it returns undef.

=cut

sub hash2file {
my $hashref = shift; my $filename = shift;
my $string; my $sep = ':'; my $opts;
if (defined $_[0]) {  # Check for third parameter
	if (ref $_[0] eq 'HASH') { $opts = lckeys shift; }
	else { $sep = shift; }
}
if (defined $_[0]) {  # Check for fourth parameter
	if (ref $_[0] eq 'HASH') { $opts = lckeys shift; }
	else { $sep = shift; }
}
$opts //= {};   # always a hash, so it can be passed on to the functions called below
unless (ref $hashref eq 'HASH') { croak "hash2file: first argument must be a hash reference"; }
unless (defined $sep && ! ref $sep && length $sep && $sep !~ /[\r\n]/) {
	croak "hash2file: separator must be a non-empty string with no line ending";
}
my $LF = (defined $opts->{'eol'}) ? $opts->{'eol'} : $/;
unless (defined $LF && $LF =~ /\A\r?\n\z/) { croak "hash2file: EOL must be \"\\n\" or \"\\r\\n\""; }
# Line endings come out of keys and values. The separator comes out of keys
# until the first one in "key.separator" is the one we add: removing one can
# join the pieces either side into another, and a key that ends with the start
# of the separator would join with the one we add, so that tail is cut off
my $clean = sub { my $t = shift; $t = '' unless (defined $t); $t =~ tr/\r\n//d; return $t; };
$string = '';
for my $k (keys %{$hashref}) {
	my $key = $clean->($k);
	# A single-character separator (the usual case) is removed with one global
	# substitution: linear, so a key of many separators can't burn CPU, and
	# exact (there is no partial of a one-character separator to worry about).
	# A multi-character separator keeps the original removal, which rescans from
	# the start so overlapping separators come out exactly as before.
	if (length $sep == 1) { $key =~ s/\Q$sep\E//g; }
	else {
		my $p;
		while (($p = index($key . $sep, $sep)) < length $key) {
			substr($key, $p, ($p + length $sep <= length $key) ? length $sep : length $key) = '';
		}
	}
	$string .= $key . $sep . $clean->($hashref->{$k}) . $LF;
}
&write_file($filename,\$string,$opts);
}

=head3 path

  my $p = path('/etc/motd');                 # any file or directory
  my @lines = $p->slurp;                     # slurp('/etc/motd')
  path($file)->copy($to);                    # copy_file($file, $to)
  my $t = path('?');                         # a new temporary directory

Returns a L<Vertigan::File::Path> object for a path, which has the functions
of this module as methods. It is C<< Vertigan::File::Path->new >>, and loads
that module on the first call.

=cut

sub path { _load('Path') unless ($INC{'Vertigan/File/Path.pm'}); unshift @_, 'Vertigan::File::Path'; goto &Vertigan::File::Path::new; }

=head2 use Vertigan::File qw ( :lock );

Exports the dot_lock, dot_unlock, lock_file and unlock_file functions.

=head3 dot_lock

  use Vertigan::File qw ( :lock );
  dot_lock('/etc/passwd');                  # Create /etc/passwd.lck
  dot_lock('/etc/passwd', { ext=>'.locked', # Create /etc/passwd.locked
                            tries => 10,    # Attempt 10 times
                            delay => 100,   # Sleep 100 ms between attempts
                            keep => 1,      # Don't remove automatically
                          } );

  # Break a lock left behind by a dead process, or one simply too old
  dot_lock('/etc/passwd', { checkpid => 1 });      # local processes only
  dot_lock('/etc/passwd', { staleage => 300 });    # older than 5 minutes
  dot_lock('/etc/passwd', { checkpid => 1, staleage => 300 }); # both

  # Don't wait for a lock this process already holds
  dot_lock('/etc/passwd', { failfast => 1 });

Create an advisory lock semaphore with the current PID in it.

The lock is made so that it exists only once it is complete: the PID is
written to a file of its own in the same directory, which is then
hard-linked to the lock name. Linking fails if the name is already taken, so
only one process can hold the lock, and nobody can find it empty or
half-written, or find it left that way by a process that died. On a file
system without hard links (some network shares and FAT) the lock is created
and the PID written afterwards, which leaves a moment in which it is empty;
C<checkpid> and C<pidgrace> allow for that. If the process is killed at the
wrong instant a hidden file named F<.lck.I<something>.tmp> can be left
beside the lock; it is not a lock and is safe to delete.

C<checkpid> and C<staleage> break a lock that has been left behind. Both are
off by default, so normally a lock is only ever waited for.

=over 2

=item C<checkpid>

Reads the PID written into the existing lock file and checks whether that
process is still running. If it isn't, the lock is removed at once, before
any waiting. B<Only use this for locks taken on the same host>: PIDs aren't
shared between machines, so for a lock shared over NFS a live process on
another host would look like a dead one here. Even locally it isn't
airtight, since PIDs are reused: rarely, a lock may be judged live because
an unrelated process now has the same PID.

=item C<staleage>

A lock file older than this many seconds (by modification time) is treated
as stale, but only once the normal C<tries>/C<delay> wait has run out, so a
holder that is merely slow gets its full chance first. This works across
hosts, but it can't tell a dead holder from a busy one, so choose a value
well above how long the lock is ever normally held. There is no default.

=item C<pidgrace>

Used with C<checkpid>. A lock made by this module is complete from the moment
it exists, but one made on a file system without hard links, by an older
version, or by another program may have been created empty with its PID
written a moment later. So an empty lock file, or one holding a PID whose
newline has not arrived, belongs to a process that is about to finish
writing it, or that died before it could. It is left alone for this many
seconds after it was created and, if it is still not complete after that,
is treated as stale like a dead holder's. A lock already that old when
C<dot_lock> first looks is broken at once; a younger one is looked at again
when the normal C<tries>/C<delay> wait has run out. Defaults to 2. Anything
else that isn't a PID, such as text from another program, is never judged by
C<checkpid>; only C<staleage> can break it.

=back

With both, the PID check is made first, and the age is used when the lock
file has no readable PID. A lock that is broken is replaced by a new one
for this process.

=over 2

=item C<failfast>

If the lock already exists and holds this process's own PID, give up at once
instead of waiting for it. Nothing else in this process can release it while
the call waits, so waiting for it would only delay the same failure by
C<tries> times C<delay>; the call reports "it is already held by this
process" and returns undef, as for any lock that can't be taken. It is a
mistake in the program that taking the same lock twice shows, such as a
function that locks a file calling another that locks it again. Off by
default, because a lock that holds our PID is not always held by us: a stale
one left by a dead process whose PID this one has since been given looks the
same, and so does one inherited across C<fork> by a child that has the same
PID as its dead parent (never, in practice). Neither C<checkpid> nor
C<staleage> is consulted for it, since a lock of this process is never
stale.

=back

A stale lock is removed only if, at the moment of removal, it is still the
very file that was judged stale (same inode, size, modification time and
PID). If another process has broken it and taken the lock in the meantime,
that new lock is left alone and the call carries on waiting for it. This
makes two processes breaking the same stale lock safe in all but one
case: a process that releases a lock, and another that takes it, in the
few microseconds between this check and the removal. That cannot be closed
without a lock of its own to break locks, which is itself a lock that can be
left behind.

Returns 1 once every file is locked. A file that doesn't exist, or whose lock
can't be taken, is reported as an error with the reason, the others are
still tried, and it returns undef.

=cut

sub dot_lock {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $ext = $opts->{'ext'} // '.lck';
my $lfile; my $ok = 1;
state $ds = &dir_sep;
for (@_) {
	if (-e $_) {
		if (-d $_) { 
			$lfile = ($_ =~ /\Q$ds\E$/) ? $_ . $ext : "$_$ds$ext" ;
		} else { $lfile = $_ . $ext; }
		# Waiting for a lock this process already holds can never succeed
		if ($opts->{'failfast'} && _lock_ours($lfile)) {
			error "can't create $lfile: it is already held by this process";
			$ok = 0;
			next;
		}
		# Fast path: a dead-PID lock is unambiguous, so clear it before
		# wasting any time in the tries/delay loop below, which can never
		# succeed against a lock that isn't going anywhere on its own.
		if ($opts->{'checkpid'}) { _break_lock($lfile, {checkpid=>1, pidgrace=>$opts->{'pidgrace'}}); }
		my $made = _dot_create($lfile, $opts);
		my $why = "$!";   # saved before the stale check below can change it
		# Last-resort path: only reached once the retry loop above has
		# already given a legitimate holder every configured chance.
		# Re-checks the PID (it may have died mid-wait) and, if configured,
		# also allows an age-based call now that the holder's had its turn.
		if (defined $made && !$made && ($opts->{'checkpid'} || $opts->{'staleage'}) && _break_lock($lfile,$opts)) {
			$made = _dot_create($lfile, $opts);
			$why = "$!";
		}
		if ($made) { unless ($opts->{'keep'}) { $dotlocked{$_} = $ext; $dot_pid{$_} = $$; $dot_abs{$_} = File::Spec->rel2abs($lfile); $dot_name{$_} = $lfile; } }
		elsif (defined $made) { error "can't create $lfile: $why"; $ok = 0; }
		else { $ok = 0; }   # atomic_open has reported why
	} else { error "$_ does not exist"; $ok = 0; }
}
return $ok ? 1 : undef;
}

=head3 dot_unlock

  use Vertigan::File qw ( :lock );
  dot_lock('/etc/passwd');                    # Create /etc/passwd.lck
  dot_unlock('/etc/passwd');                  # Remove /etc/passwd.lck

  dot_lock('/etc/passwd', {ext=>'.locked'});  # Create /etc/passwd.locked
  dot_unlock('/etc/passwd');                  # Remove /etc/passwd.locked
                                               # (extension is remembered)
  dot_unlock('/etc/passwd',{ext=>'.locked'}); # Explicit ext also works,
                                               # e.g. after a restart when
                                               # nothing is remembered

Returns 1 once every lock is removed. A lock file that can't be removed is
reported as an error with the reason, the others are still tried, and it
returns undef.

Only a lock this process owns is removed. The lock file holds the PID of the
process that took it, and C<dot_unlock> removes it only if that is its own.
A lock that holds another PID is left alone and reported, naming the process
that holds it. That is what happens when the lock this process took was
broken as stale and taken by someone else in the meantime, or when a forked
child tries to release its parent's lock. A lock file that is not a lock of
this process in any other way, such as an empty one, is left alone and
reported in the same way.

  dot_unlock('/etc/passwd', { force => 1 });  # remove it whoever holds it

C<force> removes the lock without looking at who holds it. It is for a lock
taken with C<keep> and released by a different process, or one left behind
by a process that has gone. The check is made just before the file is
removed and again immediately before the removal, so a lock replaced in
between is not removed. What remains is a window of a few microseconds in
which a lock could be released by its owner and taken by another process
between that last look and the removal, which only matters if two processes
are both removing the same lock.

=cut

sub dot_unlock {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $ext = $opts->{'ext'} // '.lck';
my $lfile; my $ok = 1;
state $ds = &dir_sep;
for (@_) {
	my $x = (defined $dotlocked{$_}) ? $dotlocked{$_} : $ext;
	if (-d $_) { $lfile = ($_ =~ /\Q$ds\E$/) ? $_ . $x : "$_$ds$x" ; }
	else { $lfile = $_ . $x; }
	my $go = 1;
	unless ($opts->{'force'}) {
		my $seen = _lock_sig($lfile);
		if (defined $seen) {
			my $pid = $$;
			my ($line) = $seen =~ /\A\d+:\d+:\d+:\d+:(.*)\z/s;
			if (! defined $line || $line !~ /\A\Q$pid\E\r?\n\z/) {
				my ($other) = (defined $line) ? $line =~ /\A([1-9]\d*)\r?\n/ : ();
				error "not removing $lfile: " . ((defined $other) ? "it is held by process $other" : "it is not a lock of this process");
				$go = 0; $ok = 0;
			}
			# Still the very lock that was looked at: if it has been replaced
			# since, it is someone else's
			elsif ((_lock_sig($lfile) // '') ne $seen) {
				error "not removing $lfile: it changed while being released";
				$go = 0; $ok = 0;
			}
		}
		# A missing lock is reported by the unlink below
	}
	if ($go && ! unlink $lfile) { error "could not remove $lfile: $!"; $ok = 0; }
	delete $dotlocked{$_};
}
return $ok ? 1 : undef;
}

=head3 lock_file

  use Vertigan::File qw ( :lock :io );
  my $filehandle = open4write($file);

  lock_file($filehandle);   # Lock with shared lock
  lock_file($filehandle,1); # Lock with exclusive lock
  lock_file($file, { 
              tries => 40,  # Attempt 40 times
              delay => 50,  # Sleep 50 ms between attempts
              exclusive=>1  # Lock $file's handle with exclusive lock
            });

If the given filename is registered as open (via L</open4read> or
L</open4write>), its handle will be locked. If passed a file handle lock it 
with a shared lock by default or exclusive if second parameter is true.
By default will attempt 40 times with a 50ms wait between attempts (about 2
seconds) before giving up. Only contention is waited out: if the lock
can't be taken for any other reason, such as a closed handle or a
filesystem without lock support, it gives up at once. Returns 1
once the lock is held; otherwise the reason is reported at error level and it
returns undef.

This is called automatically by all opening routines unless disabled by
passing {nolock => 1}. A lock that can't be taken fails the open, so
nothing is read or written without it.

=cut

sub lock_file {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my ($fh,$ex) = @_;
my $mode;
my $tries = (defined $opts->{'tries'}) ? $opts->{'tries'} : $Default{'tries'}; 
my $delay = (exists $opts->{'delay'}) ? $opts->{'delay'} : $Default{'delay'};
$ex = (exists $opts->{'exclusive'}) ? $opts->{'exclusive'} : $ex;
my $lname = (defined $fh && ref $fh ne 'GLOB') ? $fh : 'the file handle';
if (defined $fh) {
	unless (ref $fh eq 'GLOB') {
		if (defined $writeopen{$fh}) { $fh = $writeopen{$fh}; }
		elsif (defined $readopen{$fh}) { $fh = $readopen{$fh}; }
		else { croak "lock_file: can't lock $fh until it's opened"; }
	}
} else { croak "lock_file: please supply a file name or handle"; }
if ($ex) { $mode = LOCK_EX|LOCK_NB; }
else { $mode = LOCK_SH|LOCK_NB; }
$delay = $delay * 1000;
my $count = 0;
# A closed handle is reported through error() below, so perl's own warning is noise
no warnings 'closed';
until (flock($fh,$mode)) {
	my $why = "$!";
	# Only contention (or an interrupted call) is worth waiting out; any other
	# failure, such as a closed handle or a filesystem without locking, won't
	# change however long we wait
	my $retry = ($!{EWOULDBLOCK} || $!{EAGAIN} || $!{EINTR});
	my $intr = $!{EINTR};
	$count++;
	if (! $retry || ($tries && $count >= $tries)) { error "could not lock $lname: $why"; return undef; }
	usleep($delay) unless ($intr);
}
return 1;
}

=head3 unlock_file

  unlock_file($file); # Unlock $file

If passed a filename will unlock the filehandle. If passed a file handle
unlock the handle directly. Closing a file with L</close_file> releases its
lock as well, so this is only needed to give up a lock while keeping the
file open. Returns 1 on success. If the unlock fails an error is reported and
it returns undef. A name that isn't open croaks.

=cut

sub unlock_file {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $fh = shift;
if (defined $fh) {
	unless (ref $fh eq 'GLOB') {
		if (defined $writeopen{$fh}) { $fh = $writeopen{$fh}; }
		elsif (defined $readopen{$fh}) { $fh = $readopen{$fh}; }
		else { croak "unlock_file: $fh is not open, therefore not locked"; }
	}
{ no warnings 'closed';   # reported through error() instead
  unless (flock($fh,LOCK_UN)) { error "error unlocking file handle: $!"; return undef; } }
return 1;
} else { croak "unlock_file: please supply a file name or handle"; }
}

=head2 use Vertigan::File qw ( :io );

Import lower level opening routines that can operate on the file handle
Exports L</read_file>, L</write_file>, L</open4read>, L</open4write>,
L</close_file>, L</clear_file>, L</move_file>, L</safe_cat>, L</tmpfile> and
L</atomic_open>.

=head3 read_file

  use Vertigan::File qw ( :io);
  my $scalar = read_file($file);         # Slurp $file and return as scalar
  my $scalar; read_file($file,\$scalar); # Slurp $file into $scalar
  my @array = read_file($file);          # Slurp file and return as array
  my @array; read_file($file,\@array);   # Slurp $file into @array
  read_file($file,\@array, {chomp =>1}); # Remove CR/LF from returned lines
  my @arr = read_file($file,{nolock=>1});# Slurp $file without locking
  read_file($file,\@arr, { noclose =>1});# Leave filehandle open
  # Use a newline as the line terminator. Default is any line ending (\R)
  my @arr = read_file($file,{EOL=>"\n"});
  my @rec = read_file($file,{EOL=>'|', chomp=>1});   # Split on a literal |
  my @arr = read_file($file,{EOL=>qr/\r?\n/});      # Split on a pattern
  # Attempt to lock file 10 times, with 100ms delay between attempts
  my @arr = read_file $file, { tries => 10, delay => 100 };

C<EOL> is a literal string in every context, so C<'|'> and C<'.'> mean those
characters; pass a C<qr//> for a pattern. Note that C<'\n'> in single quotes is
a backslash and an C<n>: write C<"\n">. With no C<EOL> a file is split into
lines at any line ending (C<\R>) and a scalar is chomped by C<$/>; an undefined
or empty C<EOL> returns the whole file as a single element.

Reads a file into memory and into the provided string/array ref or returns it
as a string/array. Will take either a filehandle or filename as the first 
parameter. An optional second parameter is the string or array to load the file
into. Will default to using unbuffered sysread and explicit encoding but can
also use perls buffered IO and layers depending on what you put in the options
hash. By default the content is decoded as UTF-8; bytes that aren't valid
UTF-8 are kept as Latin-1 rather than lost. If you use the layer or encoding
parameters to force the use of Perl's IO, the layer you give does the
decoding instead. C<buffer> is shorthand for using Perl's IO and layers:
with no layer named it uses C<:encoding(UTF-8)>, so the text comes back the
same as by default, except that a PerlIO C<:encoding> layer turns each invalid
byte into the text C<\xHH> (with a warning) rather than keeping it as a
Latin-1 character. The C<encode> options only apply to the sysread path.

A handle that sysread can't read uses Perl's IO automatically: one that
already has a character layer (C<:utf8> or an C<:encoding>) is read through
the layers it has, and an in-memory handle (C<open $fh, '<', \$text>) is
read as if C<buffer> had been given. An C<encoding> or C<layer> option still
takes precedence.

Like most IO functions in this module the default behavior is to attempt to
lock the file before opening. See the options hash for more info.

C<read_file> only closes a handle it opened itself. A handle you pass, or a
file you opened with L</open4read> or L</open4write>, is left open. Reading a
file this process has open for writing works too: a read-write handle is
read through (from the start), while for a write-only one the writer is
flushed and the file is read through a second handle, leaving the writer
untouched.

A string or array reference you pass is filled with the file's content,
replacing whatever it held before (it is never appended to). If the file
can't be opened or read, the reason is reported at error level and
C<read_file> returns undef in scalar context or an empty list in list
context, and a reference you passed is left untouched. An empty file returns an empty
string, so C<defined> tells a failed read from an empty one. Content from a
read that failed part way through is never returned. A pipe is read until the
other end closes it, which it waits for.

=head4 SYSREAD OPTIONS

  # Force UTF8 conversion
  read_file($file,\@arr,{ encode=>'UTF-8' });

  # Read file in Latin1 encoding
  read_file $file, \@arr, { encode => 'iso-8859-1' };

  # Assume file is UTF8 and flag without checking (dangerous but fast)
  read_file $file, \@array, { encode => 'flagutf8' };

  # Treat file as binary, do no conversions
  $string = read_file $file, { encode => 'bytes' };

=head4 PERLIO OPTIONS

  # Force PerlIO and buffered reads (UTF-8, as by default)
  @array = read_file($file, { buffer => 1 });

  # Read as UTF-8 (Note 'encoding' vs 'encode' for sysread options)
  @array = read_file $file, { encoding => 'UTF-8' }

  # Decode UTF-16LE, then convert CRLF to LF
  @array = read_file $file, {layer => ':raw:encoding(UTF-16LE):crlf'};

The layer option overwrites the encoding option so 
C<{encoding=E<gt>'UTF-8', layer=E<gt>':crlf'}> will lose the UTF-8 conversion. Instead do
C<{layer=E<gt>':encoding(UTF-8):crlf'}> although given read_file defaults to splitting
arrays with a C<\R> regex that covers unix, windows and legacy mac encodings a 
better solution is to use C<{ chomp=E<gt>1 }> and never have to think about line 
endings again. You can read more about layers on the L<PerlIO man page|PerliO> and 
encoding options at L<Encode>.

=cut

sub read_file {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $file = shift; my $errfile = $file;
unless (defined $file) { croak "read_file: please supply a file name or handle"; }
unless (_file_arg_ok($file)) { croak "read_file: the first argument must be a file name or handle, not a " . ref($file) . " reference"; }
my($string,@array,$enc,$fh,$makearray);
my $mc = 0; my $wantarray = wantarray; my $rebin = 0; my $read_ok = 1;
my $stref = \$string; my $arref = \@array;
if (defined $_[0]) {
	if (ref $_[0] eq 'ARRAY') { $arref = shift; $makearray = 1; }
	else { $stref = shift; }
}
# Content is read into a private buffer and only copied into a passed scalar
# once the whole read has succeeded, so its old content is replaced (never
# appended to) and a failed read leaves it untouched
my $outref;
if ($stref != \$string) { $outref = $stref; $stref = \$string; }
# buffer is shorthand for "use PerlIO layers"; with no layer named it uses
# the module's default encoding, UTF-8, so it changes the IO, not the text
if ($opts->{'buffer'} && ! $opts->{'encoding'} && ! $opts->{'layer'}) { $opts->{'encoding'} = 'UTF-8'; }
if ($opts->{'encoding'}) { $enc = ":raw:encoding($opts->{'encoding'})"; $mc=1; $rebin=1; }
if ($opts->{'layer'}) { $enc = $opts->{'layer'}; $mc=1; $rebin=1; }
# Only a handle this call opened is closed afterwards: a passed handle, or one
# the caller registered with open4read or open4write, is left as it was
my ($own, $sideread) = (0, 0);
if (_is_handle($file)) { $fh = $file; $errfile = 'passed filehandle'; $rebin=1; }
elsif ($readopen{$file}) {
	$fh = $readopen{$file}; $rebin=1;
	# If the file was atomically replaced since it was opened, this handle is on
	# the old inode: drop it and open the file that is there now, so the read
	# isn't stale. A handle on a pipe or other non-regular source is left alone.
	my @h = stat $fh; my @d = stat $file;
	if (@h && @d && -f $file && ($h[0] != $d[0] || $h[1] != $d[1])) {
		close_file($file);
		$fh = open4read($file, $opts); $own = 1; $rebin = 0;
		delete $readopen{$file} if (defined $fh && ! $opts->{'noclose'});
	}
}
elsif ($writeopen{$file} && ! $writeonly{$file}) { $fh = $writeopen{$file}; $rebin=1; }   # opened read-write
elsif ($writeopen{$file}) {
	# A write-only writer can't be read through, so the read uses a second
	# handle and leaves the writer alone. It is flushed first so its data is
	# visible, and no lock is taken: this process already holds the
	# exclusive one, and asking again would wait on itself
	require IO::Handle;
	$writeopen{$file}->flush;
	unless (open($fh, '<', $file)) { error "can't open $file for reading: $!"; return; }
	$sideread = 1; $rebin = 1;
}
else {
	$fh = open4read($file, $opts);
	$own = 1;
	# Unless noclose keeps it, the handle is this call's own and doesn't stay in the register
	delete $readopen{$file} if (defined $fh && ! $opts->{'noclose'});
}
# Nothing was opened, so there is nothing to read or close. open4read has
# already reported why; a passed or registered handle may have been closed.
return unless (defined $fh);
unless (defined fileno($fh)) { error "can't read $errfile: the handle isn't open"; return; }
# Handles sysread/syswrite can't serve use the PerlIO path instead: one with a
# character layer already on it (sysread dies on those), whose layers are then
# used as they are, and an in-memory one (no real file descriptor), which gets
# the default UTF-8 layer as if buffer had been given. An explicit encoding or
# layer option still decides.
if ($rebin && ! $mc) {
	if (grep { /^(?:utf8|encoding)/ } PerlIO::get_layers($fh)) { $mc = 1; $enc = undef; }
	elsif (fileno($fh) < 0) { $mc = 1; $enc = ':raw:encoding(UTF-8)'; }
}
if ($rebin && $mc && defined $enc) { binmode($fh,$enc); }
if ($mc or $opts->{'buffer'}) {								# read using perl IO with implicit encoding
	if ($rebin) { seek($fh, 0, SEEK_SET); }
	if (my $size = -s $fh) {
		# Read until end of file: the byte size is only a chunk hint, since a
		# layer can turn one byte into several characters (an invalid byte
		# becomes "\xHH"), and stopping at $size characters would silently
		# drop the end of the file
		my ($pos, $read) = 0; 
		do {
			defined($read = read $fh, ${$stref}, $size, $pos) or do { error "error reading $errfile: $!"; $read_ok = 0; };
			$pos += $read if ($read);
			} while ($read);
		} else { ${$stref} = do { local $/; <$fh> }; }
} else {                                      # Lets sysread like it's 1999!
	# Only a regular file's size can be trusted, and not when it is 0: a pipe
	# has none, and a file in /proc says 0 until it is read. Those are read
	# until there is no more
	my $size_left = (-f $fh) ? -s _ : 0;
	my $toend = ! $size_left;
	if ($rebin) { sysseek($fh, 0, SEEK_SET); }
	${$stref} = '' unless (defined ${$stref});   # the offset below is its length
	while( $toend || $size_left > 0 ) {
		my $read_cnt = sysread($fh, ${$stref}, $toend ? 65536 : $size_left, length ${$stref});
		next if (! defined $read_cnt && $!{EINTR});   # a signal came while waiting for a pipe
		unless (defined $read_cnt) { error "sysread error on $errfile: $!"; $read_ok = 0; last; }
		last unless ($read_cnt);   # end of file came early: it shrank after being sized
		$size_left -= $read_cnt unless ($toend);
	}
	if (exists $opts->{'encode'}) {
		if ($opts->{'encode'} eq 'flagutf8') { flagutf8 $stref; }
		elsif ($opts->{'encode'} eq 'bytes') {}
		else {
			# decode reports a bad scheme or undecodable bytes and returns
			# undef; that is a failed read, so the content is not returned.
			my $d = decode($opts->{'encode'}, ${$stref});
			if (defined $d) { ${$stref} = $d; } else { $read_ok = 0; }
		}
	} else { ${$stref} = decode('UTF-8', ${$stref}) unless (utf8::decode(${$stref})); }
}
if ($sideread) { close $fh; }
elsif ($own && ! $opts->{'noclose'}) { close $fh; }   # a private handle
return unless ($read_ok);   # partial content is not returned as if it were the file
# eol is a literal string in every context; only a qr// object is a pattern.
# The default for splitting into lines is any line ending (\R)
my $eol = (exists $opts->{'eol'}) ? $opts->{'eol'} : undef;
if ($wantarray || $makearray) {
	if (exists $opts->{'eol'} && ! (defined $eol && length $eol)) { @{$arref} = (${$stref}); }   # no eol: one element, unsplit
	else {
		my $re = ! defined $eol ? qr/\R/ : (ref $eol eq 'Regexp') ? $eol : qr/\Q$eol\E/;
		if (! $opts->{'chomp'}) {
			# Splitting after each line ending keeps the endings. A lookbehind
			# for \R is variable-length, which Perls before 5.30 can't compile,
			# so the default uses this equivalent made of single-character
			# lookbehinds (a \r only ends a line when no \n follows it)
			my $after = defined $eol ? qr/(?<=$re)/ : qr/(?<=[\n\x0B\x0C\x85\x{2028}\x{2029}])|(?<=\r)(?!\n)/;
			@{$arref} = split($after, ${$stref});
		}
		else { @{$arref} = split(/$re/, ${$stref}); }
	}
} elsif ($opts->{'chomp'}) {
	$eol = $/ unless (exists $opts->{'eol'});
	if (ref $eol eq 'Regexp') { ${$stref} =~ s/(?:$eol)\z//; }   # $/ can't hold a pattern
	elsif (defined $eol && length $eol) { local $/ = $eol; chomp ${$stref}; }
}
${$outref} = ${$stref} if ($outref);
return unless defined $wantarray;
if ($wantarray) { return @{$arref}; }
else { return ${$stref}; }
}

=head3 write_file

  use Vertigan::File qw( :io );

  write_file($file, @lines);             # Write a list of lines
  write_file($file, \@array);            # Write an array by reference
  write_file($file, \$scalar);           # Write a scalar by reference
  write_file($fh, @lines);               # Write to an open handle

  write_file($file, @lines, { EOL => "\n" });   # Set the line ending
  write_file($file, @lines, { append => 1 });   # Append to the file
  write_file($file, @lines, { notemp => 1 });   # Skip the temp file
  write_file($file, @lines, { noclose => 1 });  # Leave handle open
  write_file($file, @lines, { sync => 1 });     # Survive a crash or power loss

  # Permissions (see PERMISSIONS below)
  write_file($file, @lines, { mode => 0644 });  # Force mode 0644
  write_file($file, @lines, { mode => '0640' }); # Octal string ok
  write_file($file, @lines, { mode => undef }); # Don't force a mode

  # Encoding (see ENCODING AND IO below)
  write_file($file, \$data, { encode => 'bytes' });    # Raw bytes
  write_file($file, \$data, { encoding => 'UTF-8' });  # Buffered PerlIO
  write_file($file, \$data, { layer => ':encoding(UTF-16LE):crlf' });

Writes content to a file or an open filehandle. The first argument is a
filename or an open glob; the rest is the content, supplied as a list
of lines, a single array reference, or a scalar reference. An optional
trailing hash reference carries options. By default the write is
atomic: content goes to a temporary file in the same directory and is
renamed into place on success, so a reader never sees a partial file.
Content is UTF-8 encoded unless an explicit C<encoding>, C<layer> or
C<encode> option is given. Locking and retry options (C<tries>,
C<delay>, C<nolock>) pass down to the opening routines; see the
L<options hash|/"OPTIONS HASH"> for the full list.

Returns 1 once the content has reached the target with the requested
permissions. On any failure (opening, writing, closing, the final
rename or the chmod) the reason is reported once at error level and it
returns undef. On the atomic path a failed write never touches the existing
target and leaves no temporary file behind.

A scalar reference is never modified: content is encoded into a private
copy, so passing a reference only saves the copy that joining a list of
lines makes, and a reference to a constant (C<\"text">) is fine.

=head4 WRITE PATHS

How the write happens depends on the first argument and a couple of
options:

=over 2

=item *

B<Atomic> (the default). Content is staged in a temporary file and
C<rename>d over the target, so readers only ever see the old content or
the new, never a mixture (for crash safety, see L</DURABILITY>). The
file being replaced is locked while this happens, so it waits for readers
and other writers using it; C<nolock =E<gt> 1> skips that. If the target
is a symlink, the file it points to is replaced and the link is kept.
The owner, group and permissions of the replaced file are carried over;
only root can give a file to another user, so for anyone else the group is
kept where they belong to it and the file otherwise becomes theirs.

Because the target becomes a fresh inode, anything tied to the old inode
is not carried over: other hard links to it keep the old content, and ACLs
and extended attributes are lost. Use C<notemp> where those matter.

Locking each write doesn't make a read-modify-write safe: another process
can write between your read and your write. For that, hold one lock
across both, for example:

  my $fh = open4write($file, { access => 'update' });   # exclusive lock
  my $data = read_file($file);
  write_file($file, change($data));
  close_file($file);                                      # lock released

=item *

B<notemp>. Pass C<notemp =E<gt> 1> to write straight to the
destination with no temporary file. This keeps the original inode but
is B<not> atomic: an interrupted write can leave a partial file.

=item *

B<noclose>. Pass C<noclose =E<gt> 1> to write directly and leave the
handle open and registered for further writes. This also skips the
temp file.

=item *

B<Open handle>. If the first argument is a glob, or a filename already
opened with L</open4write>, the data is written straight to that
handle. No temp file, no rename, and no locking is managed for you;
you control the handle yourself. The handle is flushed, so a write error
is reported by this call, but it is not closed: C<write_file> only closes
handles it opened itself.

=back

C<append =E<gt> 1> also forces a non-atomic write (it implies
C<notemp>): appending to a fresh temporary file and then renaming it
over the target would discard the existing content.

=head4 DURABILITY

A successful write is in the operating system's cache, not necessarily
on disk: after a crash or power loss the file can turn out empty or
partial, and on the atomic path even the rename may be lost, depending
on the filesystem. Pass C<sync =E<gt> 1> to flush and C<fsync> the data
before success is reported, on any write path; on the atomic path the
temporary file is synced before the rename and the directory after it.
If the sync fails the write fails, and the atomic path keeps the
original. Syncing costs time on every write (from a fraction of a
millisecond on an SSD to tens of milliseconds on a spinning disk or
NFS), so it is off by default. Only regular files are synced; a pipe,
device or in-memory handle is just flushed.

=head4 PERMISSIONS

The C<mode> option controls the permissions of the resulting file. It
applies only when the target is a plain filename; for a passed glob or
an already-open handle it is ignored, since the caller owns the
handle.

=over 2

=item C<mode =E<gt> 0644>

Force an exact mode after writing, regardless of umask. An octal
string such as C<'0640'> works too and is converted for you.

=item C<mode> omitted

An existing file keeps its current permissions across the write; a
new file is created with the default mode (0644 unless changed
through L</file_default>).

=item C<mode =E<gt> undef>

Do not force a mode. An existing file keeps the permissions it already
has; a new file keeps whatever its creation produced, subject to the
process umask.

=back

B<NB:> On the atomic path the target is replaced by a new inode, so
the preserved or requested mode is re-applied with an explicit
C<chmod>. The full permission bits are carried (mask C<07777>), so
setuid, setgid and the sticky bit survive a rewrite. The C<chmod> is
skipped when the file already has the wanted mode, so writing to a file
you can write but don't own doesn't fail.

=head4 ENCODING AND IO

Two mechanisms can write the content, and the options decide which.

By default the content is encoded to bytes and written with
C<syswrite>. The C<encode> option controls that conversion:

  write_file($file, \$data, { encode => 'UTF-8' });    # the default
  write_file($file, \$data, { encode => 'iso-8859-1' });
  write_file($file, \$data, { encode => 'flagutf8' }); # fast UTF-8
  write_file($file, \$data, { encode => 'bytes' });    # no conversion

C<flagutf8> is the fast path for text: it writes the same UTF-8 bytes as
the default, but uses Perl's own internal UTF-8 representation of the
string instead of running a full encoder, and writes pure ASCII without
any conversion at all. C<bytes> writes the string's bytes unchanged and
is for data that is already encoded; a character above C<0xFF> can't be
written that way and is reported as an error.

Supplying C<encoding>, C<layer>, or C<buffer> instead switches to
Perl's buffered IO: the content is written with C<print> through the
layers you name, with the character set encoded as described below.
C<buffer> is shorthand for this path: with no layer named it uses
C<:encoding(UTF-8)>, so it writes the same bytes as the default path. The
C<encode> options only apply to the syswrite path.

On current Perls a PerlIO C<:encoding> layer doesn't report write errors,
so a full disk would go unnoticed (and on the atomic path a truncated file
would replace the original). C<write_file> therefore never writes through
one: the character set it names (from C<encoding>, C<buffer>, or an
C<:encoding(...)> at the top of a C<layer>, optionally with C<:crlf> above
it) is encoded by the module and the bytes are printed through the
remaining layers, which do report errors. The bytes written are the same.
A C<layer> with anything else above its C<:encoding> is used exactly as
given, as is the layer on a handle you pass in, so write errors through
those can't be detected.

A handle that syswrite can't write to uses this path automatically: one that
already has a character layer is written through the layers it has, and an
in-memory handle is written as if C<buffer> had been given. An C<encoding>
or C<layer> option still takes precedence.

  write_file($file, \$data, { encoding => 'UTF-8' });
  write_file($file, \$data, { layer => ':encoding(UTF-16LE):crlf' });

As with L</read_file>, C<layer> overrides C<encoding>, and note that
C<encode> (the syswrite path) and C<encoding> (the PerlIO path) are
distinct options.

=cut

sub write_file {
local $@;   # this function uses eval internally; leave the caller's $@ alone
my $args = {};
if (ref $_[-1] eq 'HASH') {
	my $h = pop;
	# A hash reference as the data, write_file($f, \%h), is a mistake: by
	# position it looks like an options hash, but a data hash holds no option
	# names and nothing else is being written. An empty hash is taken as
	# (empty) options, as before.
	if (@_ == 1 && keys(%$h) && ! grep { exists $Default{lc $_} } keys %$h) {
		croak "write_file: cannot write a hash reference; pass a string, an array reference or a scalar reference";
	}
	$args = lckeys $h;
}
my $file = shift; my $errfile = $file; my $close = 1; my $passed = 0;
unless (_file_arg_ok($file)) { croak "write_file: the first argument must be a file name or handle, not a " . ref($file) . " reference"; }
my $eol = (exists $args->{'eol'}) ? $args->{'eol'} : '';
$eol = '' unless (defined $eol);   # eol => undef means no line ending
my $rebin = 0; my $mc = 0; my $write_ok = 1; my $own = 0;
# Only the first thing to go wrong is reported; what fails after it is a
# consequence, and the caller needs one error, not a chain
my $fail = sub { error(@_) if ($write_ok); $write_ok = 0; return; };
my $target = $file;   # the file actually replaced (a symlink's destination)
my ($tlock, @owner);  # lock on, and owner of, the file being replaced
my($enc,$fh,$base,$filename,$ext,$mode);

# buffer is shorthand for "use PerlIO layers"; with no layer named it uses
# the module's default encoding, UTF-8, so it changes the IO, not the text
if ($args->{'buffer'} && ! $args->{'encoding'} && ! $args->{'layer'}) { $args->{'encoding'} = 'UTF-8'; }
# A PerlIO :encoding layer loses write errors on current Perls (a full disk
# goes unnoticed), so the character set it would use is encoded here instead
# and the bytes are printed through the remaining layers, which report them
my ($charset, $crlf);
if ($args->{'encoding'}) { $charset = $args->{'encoding'}; $enc = ':raw'; $mc = 1; }
if ($args->{'layer'}) {
	$enc = $args->{'layer'}; $mc = 1; undef $charset;
	# Only an :encoding at the top of the layers can be done here, with a
	# :crlf above it (translating characters) done here too; anything else
	# is used exactly as given
	if ($enc =~ /\A(.*?):encoding\(([^)]+)\)(:crlf)?\z/) { ($enc, $charset, $crlf) = ($1, $2, $3); }
}
# open4write must not put the layer on itself: it is applied below
my %oargs = %{$args}; delete @oargs{qw(encoding layer)};
# Check an explicit encoding before opening anything, so a bad name can't
# truncate the target or leave a temporary file behind (encode croaks, or the
# encoding is simply unknown). bytes and flagutf8 need no encoder.
my @cs_check = ($args->{'encode'}, $charset);   # a copy: grep must not alias (and so vivify) $args->{encode}
for my $cs (grep { defined && ! /\A(?:bytes|flagutf8|utf-?8)\z/i } @cs_check) {
	local ($@, $SIG{__DIE__});
	next if (eval { encode($cs, ''); 1 });
	(my $why = $@) =~ s/ at \S+ line \d+\.?\s*\z//s; $why =~ s/\A\S+:\s*//;
	error "write_file: $why"; return undef;
}
my $usetemp = ($args->{'noclose'} || $args->{'notemp'} || $args->{'append'}) ? 0 : 1;

if (defined $file) {
	# A passed or already-registered handle is written in place: no temp file
	if (_is_handle($file)) { $fh = $file; $errfile = 'passed filehandle'; $rebin=1; $usetemp = 0; $passed = 1; }
	else {
		if (defined $writeopen{$file}) { $fh = $writeopen{$file}; $rebin=1; $usetemp = 0; }
		else {
			if (exists $args->{'mode'}) {
				if (defined $args->{'mode'}) {
					$args->{'mode'} = oct_mode($args->{'mode'});
				}
				elsif (-e $file) { $args->{'mode'} = (stat $file)[2] & 07777; }   # mode => undef keeps an existing file's permissions
			}
			else {
				if (-e $file) { $args->{'mode'} = (stat _)[2] & 07777; }
				else { $args->{'mode'} = oct_mode($Default{'mode'}); }
			} $mode = $args->{'mode'};
			# A device, fifo or socket (or a symlink to one) must be written in
			# place: replacing it with a fresh inode would destroy it, and other
			# programs would then read or fill the new file.
			if ($usetemp && -e $file && ! -f _) { $usetemp = 0; }
			if ($usetemp) {
				# Replace the file a symlink points to, not the link itself, so
				# the link survives and the data goes where open() would put it
				my $hops = 0;
				while (-l $target) {
					my $to = readlink $target;
					last unless (defined $to);
					unless (File::Spec->file_name_is_absolute($to)) {
						my ($d) = &filename_parts($target);
						$to = File::Spec->catfile($d, $to) if (length $d);
					}
					$target = $to;
					if (++$hops > 40) { error "too many levels of symbolic links in $file"; return undef; }
				}
				($base,$filename,$ext) = &filename_parts($target);
				$base = '.' unless (length $base);   # a bare name: no need to ask for the directory
				if (-e $target) {
					@owner = (stat _)[4,5];
					# Lock the file being replaced, so this waits for readers and
					# writers holding it (a lock this process holds would only
					# wait on itself). One that can't be opened at all can still
					# be replaced, unlocked; a lock timeout fails the write.
					unless ($args->{'nolock'} || $readopen{$file} || $readopen{$target}) {
						if (open($tlock, '>>', $target) || open($tlock, '<', $target)) {
							unless (lock_file($tlock,1,$args)) { close $tlock; return undef; }
						}
						else { undef $tlock; }
					}
				}
				# The temporary file is this call's own: it isn't kept in the register
				($fh,$filename) = tmpfile($base, $args);
				delete $writeopen{$filename} if (defined $fh);
			}
			else {
				$fh = open4write($file, \%oargs);
				$own = 1;
				# Set the requested mode on the handle before writing, so a
				# private file is never briefly readable while it holds data.
				if (defined $fh && defined $mode) { chmod $mode, $fh; }
				# Unless noclose keeps it, the handle is this call's own and doesn't stay in the register
				if (defined $fh && ! $args->{'noclose'}) { delete $writeopen{$file}; delete $writeonly{$file}; }
			}
		}
	}
} else { croak "write_file: please supply a file name or handle"; }
# open4write or tmpfile has already reported why nothing could be opened
return undef unless (defined $fh && ref $fh && defined fileno($fh));
# Handles sysread/syswrite can't serve use the PerlIO path instead: one with a
# character layer already on it (sysread dies on those), whose layers are then
# used as they are, and an in-memory one (no real file descriptor), which gets
# the default UTF-8 layer as if buffer had been given. An explicit encoding or
# layer option still decides.
if ($rebin && ! $mc) {
	if (grep { /^(?:utf8|encoding)/ } PerlIO::get_layers($fh)) { $mc = 1; $enc = undef; }
	elsif (fileno($fh) < 0) { $mc = 1; $enc = ':raw'; $charset = 'UTF-8'; }
}
if ($mc && defined $enc && length $enc) { binmode($fh,$enc); }
my $buf; my $bufr; my $type = ref $_[0];
if ($type) {
	if ($type eq 'ARRAY') { $buf = join($eol, @{$_[0]}) . $eol; $bufr = \$buf; }
	else { $bufr = shift; }
} else { $buf = join($eol, @_) . $eol; $bufr = \$buf; }
if ($args->{'buffer'} || $mc) {
	if (defined $charset) {
		my $c = ${$bufr};
		$c =~ s/\n/\r\n/g if ($crlf);
		if ($charset =~ /\Autf-?8\z/i) {
			# The fast UTF-8 route, as for flagutf8: pure ASCII is already its
			# own UTF-8, and anything else only needs Perl's internal form
			utf8::encode($c) if (utf8::is_utf8($c) || $c =~ /[^\x00-\x7F]/);
		}
		else { $c = encode($charset, $c); }
		$bufr = \$c;
	}
	if ($args->{'append'}) { seek($fh,0,SEEK_END); }
	else { seek($fh,0,SEEK_SET) unless (! $rebin || $passed); }
	unless (print $fh ${$bufr}) { $fail->("error writing to $errfile: $!"); }
	# Only a regular file can be truncated: not a pipe, socket, device or
	# in-memory handle (and those have no stale tail to remove). A handle the
	# caller passed in is written at its current position and never truncated.
	if ($rebin && ! $passed && ! $args->{'append'} && -f $fh) { truncate($fh,tell($fh)) or do { $fail->("error truncating $errfile: $!"); }; }
} else {
	# Encoding always produces a private string: the caller's is never changed
	if (exists $args->{'encode'}) {
		if ($args->{'encode'} eq 'flagutf8') {
			# A string that is already UTF-8 internally becomes its own UTF-8
			# bytes just by clearing the flag, and pure ASCII needs nothing.
			# The copy is copy-on-write, so this costs no more than it must.
			if (utf8::is_utf8(${$bufr}) || ${$bufr} =~ /[^\x00-\x7F]/) { my $c = ${$bufr}; utf8::encode($c); $bufr = \$c; }
		}
		elsif ($args->{'encode'} eq 'bytes') {}
		else { my $e = encode($args->{'encode'}, ${$bufr}); $bufr = \$e; }
	} else { my $e = encode('UTF-8', ${$bufr}); $bufr = \$e; }
	if ($args->{'append'}) { sysseek($fh,0,SEEK_END); }
	else { sysseek($fh,0,SEEK_SET) unless (! $rebin || $passed); }
	my $size_left = length( ${$bufr} );
	my $offset = 0;
	while( $size_left > 0 ) {
		my $write_cnt = eval { syswrite($fh, ${$bufr}, $size_left, $offset) };
		unless( $write_cnt ) {
				$fail->("error writing to $errfile: " . ($@ ? $@ =~ s/ at \S+ line \d+\.?\n?\z//r : $!));
				last ;
		}
		$size_left -= $write_cnt ;
		$offset += $write_cnt ;
	}
	if ($rebin && ! $passed && ! $args->{'append'} && -f $fh) { truncate($fh,sysseek($fh,0,SEEK_CUR)) or do { $fail->("error truncating $errfile: $!"); }; }
}
# sync => 1: the data is flushed and synced to disk before success is
# reported, so it survives a crash or power loss. Only a regular file can
# be synced; anything else (a pipe, a device, an in-memory handle) is just
# flushed. A failed sync is a failed write, so the atomic path keeps the
# original.
if ($write_ok && $args->{'sync'}) {
	require IO::Handle;
	unless ($fh->flush && (! -f $fh || $fh->sync)) { $fail->("error syncing $errfile to disk: $!"); }
}
my $late_chmod = 0;
if ($usetemp) {
	# Owner and mode are set on the handle, before it is closed and renamed.
	# Doing it by name afterwards let a local user who controls the directory
	# swap the name for a symlink between the write and the chown, so that root
	# gave them the file; and it left a window in which the mode was wrong.
	if ($write_ok && @owner) {
		# Keep the replaced file's owner and group. Only root can give a file
		# away, so for anyone else this keeps the group where they belong to
		# it, and otherwise the file ends up owned by its writer. Best effort:
		# where fchown is unavailable, the owner is simply not carried over.
		my @now = (stat $fh)[4,5];
		if ($now[0] != $owner[0] || $now[1] != $owner[1]) {
			chown($owner[0], $owner[1], $fh) or chown(-1, $owner[1], $fh);
		}
	}
	if ($write_ok && defined $mode && ((stat $fh)[2] & 07777) != $mode) {
		# fchmod on most systems; where it is unavailable the mode is set on
		# the name after the rename instead (a small window, as before).
		chmod($mode, $fh) or $late_chmod = 1;
	}
	# A close can be the first place a write error shows up (buffered IO,
	# NFS, quotas), so the temp file only replaces the target if it closed
	unless (close $fh) { $fail->("error closing temp file for $file: $!"); }
	if ($write_ok) {
		unless (rename($filename,$target)) { $fail->("can't replace $file: $!"); }
	}
	unlink $filename unless ($write_ok);   # never leave a failed temp file behind
	delete $tmpopen{$filename};
	# Best effort: on filesystems that need it, this makes the renamed name
	# itself survive a crash (the data was synced above)
	if ($write_ok && $args->{'sync'} && open my $dh, '<', $base) { $dh->sync; close $dh; }
	close $tlock if ($tlock);   # the old file is gone from view; let its waiters go
}
elsif ($own && ! $args->{'noclose'}) {
	unless (close $fh) { $fail->("error closing $errfile: $!"); }   # a private handle
}
elsif ($write_ok) {
	# A handle left open (passed in, registered by the caller, or noclose) is
	# flushed instead, so a write error shows up now rather than later
	require IO::Handle;
	unless ($fh->flush) { $fail->("error writing to $errfile: $!"); }
}
# Only chmod when the mode actually differs: re-applying a file's existing
# mode fails with EPERM on a writeable file owned by someone else. On the
# atomic path the mode was set on the handle above; $late_chmod is set only
# where fchmod was unavailable.
if ($write_ok && defined $mode && (! $usetemp || $late_chmod)
	&& ((stat $file)[2] & 07777) != $mode) {
	chmod $mode, $file or do { $fail->("can't chmod $file: $!"); };
}
return 1 if ($write_ok);   # the data reached the target with the requested mode
return undef;
}

=head3 open4read

  use Vertigan::File qw ( :io );
  my $fh = open4read($file);               # Open, lock and return handle
  my $fh = open4read($file,{ nolock => 1 });# Open but don't try to lock
  open4read($file, { encoding => 'UTF-8' });# Apply a PerlIO :encoding(UTF-8) layer
  open4read($file, { layer => ':raw' });    # Open and disable Perl IO
  open4read($file, { binmode => 1,         # Open in binary mode
                       tries => 10,        # Attempt to lock 10 times
                       delay => 100 } );   # Sleep 100ms between attempts

Will open a read-only filehandle for the passed filename and store it in 
the internal register for future read operations. Can return the file 
handle for direct operations. By default B<no> PerlIO encoding layer is
applied - the handle is opened raw - and it will attempt to lock the file
40 times with a 50ms sleep (2 seconds) before giving up if a shared
lock cannot be gotten. This routine is used by L</read_file> and L</slurp>.

It returns the handle. If the file doesn't exist, can't be opened, or can't
be locked in time, the reason is reported once at error level and it returns
undef, with nothing left open. A missing file name croaks.

B<NB:> C<encoding>/C<layer> here only matter if you intend to read the
handle yourself with Perl's buffered IO (C<E<lt>$fhE<gt>>, C<read>). By
default L</read_file> reads with C<sysread> and does its own UTF-8
conversion via C<decode>, so that all the encoding logic lives in one
place. If you do open a handle with a layer and then give it to
L</read_file>, it notices the layer and reads through it.

=cut

sub open4read {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $file = shift;
unless (defined $file) { croak "open4read: please supply a file name"; }
if ($readopen{$file}) { return $readopen{$file}; }
if ($writeopen{$file}) { close_file($file); }
my $enc = '';
if ($opts->{'encoding'}) { $enc = ":encoding($opts->{'encoding'})"; }
if ($opts->{'layer'}) { $enc = $opts->{'layer'}; }
my $handle   = undef;     # this will be filled in on success
unless (-e $file) { error "$file doesn't exist"; return undef; }
# open() autovivifies a glob into $handle even when it fails, so its return
# value, not defined($handle), is the only reliable test of success
unless (open($handle, "< $enc", $file)) { error "can't open $file for reading: $!"; return undef; }
# Without the lock the read isn't safe, so a lock failure fails the open
# (lock_file has reported why); nolock => 1 is there for unlocked reads
unless ($opts->{'nolock'} || lock_file($handle,0,$opts)) { close $handle; return undef; }
if ($opts->{'binmode'}) { binmode($handle); }
$readopen{$file} = $handle;
return $handle;
}

=head3 open4write

  use Vertigan::File qw ( :io );
  my $fh = open4write($file);               # Open, lock and return handle
  my $fh = open4write($file,{ nolock => 1 });# Open but don't try to lock
  open4write($file, { encoding => 'UTF-8' });# Apply a PerlIO :encoding(UTF-8) layer
  open4write($file, { layer => ':raw' });    # Open and disable Perl IO
  open4write($file, { bytes => 1 });        # No encoding layer (as by default)
  open4write($file, { binmode => 1,         # Open in binary mode
                       tries => 10,         # Attempt to lock 10 times
                       delay => 100 } );    # Sleep 100ms between attempts

  # The 'access' option selects how the handle is opened
  open4write($file, { access => 'overwrite'  }); # Truncate, write-only 
  open4write($file, { access => 'append'     }); # Write to end, write-only
  open4write($file, { access => 'update'     }); # Read+write, keep content
  open4write($file, { access => 'rewrite'    }); # Read+write, truncate first
  open4write($file, { access => 'readappend' }); # Read+write, write to end

Will open a filehandle for the passed filename and store it in the internal
register for future writing operations. Can return the file handle for direct
operations. By default B<no> PerlIO encoding layer is applied - the handle
is opened raw - and it will attempt to lock the file 40 times with a 50ms
sleep (2 seconds) before giving up if an exclusive lock cannot be
gotten. This routine is used by L</write_file> and L</burp>.

It returns the handle. If the file can't be opened, locked in time or
truncated, the reason is reported once at error level and it returns undef,
with nothing left open. A missing file name croaks.

B<NB:> On current Perls an C<:encoding> layer doesn't report write errors,
so if you write through a handle opened with one, a full disk goes
unnoticed. L</write_file> avoids this by encoding itself.

C<encoding>/C<layer> here only matter if you intend to write the
handle yourself with Perl's buffered IO (C<print>). By default
L</write_file> writes with C<syswrite> and does its own UTF-8 conversion
via C<encode>, so that all the encoding logic lives in one place. If you
do open a handle with a character layer and then give it to
L</write_file>, it notices the layer and writes through it, though write
errors through an C<:encoding> layer still can't be detected.

By default the handle is opened write-only with truncation (C<< > >>). The
C<access> option chooses a different open mode using a plain English word, or
the traditional fopen/Perl token if you prefer. The standalone C<append>
boolean is equivalent to C<< access => 'append' >>; if both are supplied,
C<access> wins. Note that C<update> (C<< +< >>) opens read-write B<without>
truncating and requires the file to already exist, whereas C<rewrite> and
C<readappend> create the file if it is not there. A file open in any mode
can be read back with L</read_file>: a read-write handle is read through,
and for a write-only one a second handle is used.

The full set of accepted C<access> values is below; any word in a row is
interchangeable:

  Access word   Perl mode   Effect                                  Aliases
  -----------   ---------   --------------------------------------  ---------------------------
  overwrite     >           truncate then write (the default)       truncate, clobber, >
  append        >>          write to the end of file                add, a, >>
  update        +<          read+write, keep content (must exist)   modify, inplace, rw, r+, +
  rewrite       +>          read+write, truncate first              rwt, w+, +>
  readappend    +>>         read+write, write to the end            rwa, a+, +>>

=cut

sub open4write {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $file = shift;
unless (defined $file) { croak "open4write: please supply a file name"; }
if ($writeopen{$file}) { return $writeopen{$file}; }
if ($readopen{$file}) { close_file($file); }
#my $enc = ':encoding(UTF-8)';
my $enc;
if ($opts->{'bytes'}) { $enc = ''; }
if ($opts->{'encoding'}) { $enc = ":encoding($opts->{'encoding'})"; }
if ($opts->{'layer'}) { $enc = $opts->{'layer'}; }
my $mode = '>';
my $handle   = undef;     # this will be filled in on success
state $modemap = {
	overwrite => '>',  truncate => '>',  clobber => '>',  '>'  => '>',
	append     => '>>', add => '>>', a => '>>',                               '>>' => '>>',
	update     => '+<', modify => '+<', inplace => '+<', rw => '+<', 'r+' => '+<', '+<' => '+<',
	rewrite    => '+>', rwt => '+>', 'w+' => '+>',                            '+>' => '+>',
	readappend => '+>>', rwa => '+>>', 'a+' => '+>>',                         '+>>' => '+>>',
};

if (defined $opts->{'access'}) { $mode = $modemap->{ lc $opts->{'access'} } // '>'; }
elsif ($opts->{'append'}) { $mode = '>>'; }

# '>' and '+>' truncate at open() time, which would destroy an existing
# file's content while we're still waiting on the lock below. If the file
# is already there, open non-destructively instead and truncate ourselves
# once the lock is actually held.
my $trunc = 0; my $openmode = $mode;
if (($mode eq '>' || $mode eq '+>') && -f $file) {   # only regular files: devices and pipes can't be truncated
	$trunc = 1; $openmode = '+<';
}

# open() autovivifies a glob into $handle even when it fails, so its return
# value, not defined($handle), is the only reliable test of success
my $ok;
if ($trunc && $mode eq '>') {
	# Write-only without O_TRUNC; '+<' would also demand read permission
	$ok = sysopen($handle, $file, O_WRONLY|O_CREAT);
	if ($ok && defined $enc && length $enc) { binmode($handle, $enc); }
}
else { $ok = open($handle, "$openmode " . (defined $enc ? $enc : ''), $file); }
unless ($ok) { error "can't open $file for writing: $!"; return undef; }
# Without the lock the write isn't safe, so a lock failure fails the open
# (lock_file has reported why); nolock => 1 is there for unlocked writes
unless ($opts->{'nolock'}) {
	unless (lock_file($handle,1,$opts)) { close $handle; return undef; }
	# The file may have been renamed away (atomically replaced) while we waited
	# for the lock, leaving our handle on an inode no name points at. Writing
	# there would be lost, so open the file that is there now instead.
	my @mine = stat $handle; my @now = stat $file;
	if (-f $handle && (! @now || $mine[0] != $now[0] || $mine[1] != $now[1])) {
		close $handle;
		my $depth = ($opts->{'_reopened'} || 0) + 1;
		if ($depth > 10) { error "can't open $file for writing: it keeps being replaced"; return undef; }
		return open4write($file, { %{$opts}, _reopened => $depth });
	}
}
if ($trunc) {
	# An open that could not empty the file has not done what was asked
	unless (truncate($handle,0)) { error "can't truncate $file: $!"; close $handle; return undef; }
	seek($handle,0,SEEK_SET);
}
if ($opts->{'binmode'}) { binmode($handle); }
$writeopen{$file} = $handle;
$writeonly{$file} = ($mode !~ /^\+/);   # '>' and '>>' can't be read through
return $handle;
}

=head3 close_file

  use Vertigan::File qw ( :io);
  close_file($file);   # Close handle registered under $file
  close_file($fh);     # Close a glob handle directly

Closes the handle registered under a filename (or a glob you pass),
removes it from the register and so releases its lock. Returns 1 on success.
A write error can first show up when the file is closed: that is reported
as an error with the reason and the function returns undef. Closing a
filename that isn't open croaks.

=cut

sub close_file {
my $filename = shift;
if (ref $filename eq 'GLOB') {
	return 1 if (close($filename));
	error "error closing passed filehandle: $!";
	return undef;
}
my $handle;
if ($readopen{$filename}) { $handle = delete $readopen{$filename}; }
elsif ($writeopen{$filename}) { $handle = delete $writeopen{$filename}; delete $writeonly{$filename}; }
else { croak "close_file: called on unopened file " . ($filename // ''); }
return 1 if (close($handle));
# A write error can first show up at close, so it is reported here
error "error closing $filename: $!";
return undef;
}

=head3 file_write

  file_write $file, $msg;  # Append $msg to $file and leave open

This appends a line/array to a file and leaves it open for further
writes. Equivalent to calling C<write_file> with C<append=E<gt>1> and
C<noclose=E<gt>1> which is, in fact, what it does. Useful for logging
updates to a results file as you process large jobs. Returns 1 on success; on
failure the reason is reported at error level and it returns undef, as for
L</write_file>.

=cut

sub file_write {
my $opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
unless (defined $_[0]) { croak "file_write: please supply a file name or handle"; }
$opt->{'append'} = 1 unless (exists $opt->{'append'});
$opt->{'noclose'} = 1 unless (exists $opt->{'noclose'});
&write_file(@_,$opt);
}

=head3 atomic_open

  use Vertigan::File qw( :io );
  my ($fh, $name) = atomic_open();          # Open a new unique file
  my $fh = atomic_open($name);              # Open a specific filename
	
  # Open unique file in $dir
  my ($fh, $name) = atomic_open({ dir => $dir });

  # Open with custom retries
  my ($fh, $name) = atomic_open({ tries => 40, delay => 100 });

  # Open with custom sysopen flags
  my ($fh, $name) = atomic_open({ flags => O_WRONLY|O_CREAT|O_EXCL }); 

Opens a file exclusively using C<sysopen> with C<O_RDWR|O_CREAT|O_EXCL>
by default, retrying while the name is already taken until the attempt
limit is reached. Any other failure, such as a missing directory, no
permission or a full disk, is final at once.
When called without a filename, generates a unique name via C<unique_name>,
retrying with a fresh name on each failure; in this mode returns both the
filehandle and the filename. When called with an explicit filename, retries
on the same name and returns only the filehandle. The C<dir> option
prepends a directory to the generated or supplied name. C<tries> defaults
to 40 and C<delay> to 50ms.

If every attempt fails, one error is reported with the reason and the
function returns undef (an empty list when called without a filename).

=cut

sub atomic_open {
my $opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $npass = shift;
my $tries = (defined $opt->{'tries'}) ? $opt->{'tries'} : $Default{'tries'}; 
my $delay = (exists $opt->{'delay'}) ? $opt->{'delay'} : $Default{'delay'};
my $perms = (defined $opt->{'mode'}) ? oct_mode($opt->{'mode'}) : $Default{'mode'};
$delay = $delay * 1000;
my $flags = (defined $opt->{'flags'}) ? $opt->{'flags'} : O_RDWR|O_CREAT|O_EXCL;
my $sep = &dir_sep(); my $dir = '';
my $name = ($npass) ? $npass : &unique_name();
if ($opt->{'dir'}) { $dir = $opt->{'dir'} . $sep; $name = $dir . $name; } 
my ($lfh, $count, $opened) = (undef, 0, 0);
while (1) {
	if (sysopen($lfh, $name, $flags, $perms)) { $opened = 1; last; }
	# Only a taken name (or an interrupted call) is worth retrying; a missing
	# directory, no permission or a full disk won't change by waiting
	last unless ($!{EEXIST} || $!{EINTR});
	my $intr = $!{EINTR};
	$count++;
	last if ($tries && $count >= $tries);
	usleep($delay) unless ($intr);
	unless ($npass) { $name = $dir . &unique_name(); }
}
unless ($opened) {
	error("can't create $name: $!");
	return $npass ? undef : ();
}
return $npass ? $lfh : ($lfh, $name);
}

=head3 tmpfile

  use Vertigan::File qw( :io );
  my ($fh, $name) = tmpfile();              # Create temp file in default dir
  my ($fh, $name) = tmpfile($dir);          # Create temp file in $dir
  
  # Create temp file with options
  my ($fh, $name) = tmpfile({ dir => $dir, tries => 40 });

Creates a uniquely named temporary file using C<atomic_open> and registers
it in the open file tables. The directory defaults to the system temp
directory via C<tmpdir> if not supplied. The file is created mode 0600, so
it is private even in a shared directory such as F</tmp>; pass C<mode> to
override. Returns the filehandle and full path on success. If no file can be
created the reason is reported at error level and it returns an empty list.

B<NB:> Files opened via C<tmpfile> are tracked internally and should be
closed with C<close_file> rather than Perl's built-in C<close>, so they
are correctly removed from the open file registry. A temporary file that
still exists when the program exits is deleted automatically; rename or
move it first if you want to keep it.

=cut

sub tmpfile {
my $opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $dir = shift;
$opt //= {};
if ($opt->{'dir'} && ! $dir) { $dir = $opt->{'dir'}; }
unless ($dir) {
	$dir = tmpdir($opt);
	return unless ($dir);   # tmpdir has reported why
}
$opt->{'dir'} = $dir unless ($opt->{'dir'});
$opt->{'mode'} = 0600 unless (exists $opt->{'mode'});   # a temp file is private unless the caller says otherwise

my ($lfh,$n1) = atomic_open($opt);
return unless (defined $lfh);   # atomic_open has reported why
$tmpopen{$n1} = $$; $tmp_abs{$n1} = File::Spec->rel2abs($n1);
$writeopen{$n1} = $lfh;
return $lfh,$n1;
}

=head3 move_file

  use Vertigan::File qw( :io );
  move_file('file1.txt','file2.txt');

Use L<File::Copy> to move a file in a platform independent manner. Returns 1
on success. If the move fails an error is reported with the reason and it
returns undef. Leaving out either name croaks.

=cut

sub move_file {
my $opts = (ref $_[-1] eq 'HASH') ? pop : undef;   # a shared options hash is accepted and ignored
unless (@_ >= 2 && defined $_[0] && defined $_[1]) { croak "move_file: please supply the name to move and the name to move it to"; }
require File::Copy;
my $from = $_[0];
unless (File::Copy::move(@_)) {
	error "can't move $_[0] to $_[1]: $!";
	return undef;
}
# Once moved, a temp file is the caller's to keep: it is no longer removed at exit
delete $tmpopen{$from} if (defined $from && ! ref $from);
return 1;
}

=head3 clear_file

	# Delete a file
	clear_file '/tmp/tmplog.txt';
	clear_file('/tmp/tmplog.txt',{nolock => 1}); # Don't open and lock first

	# To truncate an open file handle
	my $fh = open4write '/etc/motd';
	clear_file $fh;
	print $fh "New Text";
	clear_file($fh, {sys => 1});   # A handle used with sysread/syswrite

This dual-purpose function takes a list of files and/or filehandles. If given a
filehandle it will truncate (remove) the existing content for writing new data;
it is rewound with C<seek>, or with C<sysseek> if you pass C<sys =E<gt> 1> for a
handle you use with C<sysread>/C<syswrite>.
If given a file it will wait for a file lock then unlink it.

Any missing directories in a file's path are created, so after a
C<clear_file> the path is ready for a fresh file; this makes it handy for
starting a log from empty. A file that doesn't exist counts as cleared.
Taking the lock never changes the file, so if the unlink fails (for example
because the directory isn't writable) the content is left intact. A file you
can delete but not open for writing is deleted without the lock.

Returns 1 if every file and handle was cleared. If any couldn't be, an error
is reported for each and it returns undef; the others are still cleared.

=cut

sub clear_file {
my $args = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
$args //= {};   # always a hash, so it can be passed on to the functions called below
state $win = (&dir_sep eq "\\");
my $ok = 1;
for my $filename (@_) {
	if (ref $filename eq 'GLOB') {
		if ($args->{'sys'}) { sysseek $filename, 0, SEEK_SET; }
		else { seek $filename, 0, SEEK_SET; }
		unless (truncate $filename, 0) { error "can't truncate passed filehandle: $!"; $ok = 0; }
	} else {
		my ($dir,$file,$ext) = filename_parts($filename);
		# The directory is made with dirmode, never the file's mode: a file mode
		# such as 0600 would otherwise make a directory its owner can't enter.
		if (length $dir && ! -d $dir) { my %d = %{$args}; delete @d{qw(mode chmod)}; unless (make_dir($dir,\%d)) { $ok = 0; next; } }   # make_dir has reported why
		next unless (-e $filename);   # already gone: nothing to clear
		my ($lh,$own);
		unless ($args->{'nolock'}) {
			if ($writeopen{$filename}) { $lh = $writeopen{$filename}; }   # already ours and locked
			else {
				# A shared lock we hold would block our own exclusive one
				close_file($filename) if ($readopen{$filename});
				# Append mode takes the exclusive lock without truncating, so
				# the content survives if the unlink fails. A file that can't
				# be opened for writing can still be deleted, just unlocked.
				if (open($lh, '>>', $filename)) {
					$own = 1;
					# Deleting under another process's lock isn't safe either
					unless (lock_file($lh,1,$args)) { close $lh; $ok = 0; next; }
				}
				else { undef $lh; }
			}
			# Windows can't delete an open file, so the lock is given up first
			if ($win && $lh) {
				if ($own) { close $lh; $own = 0; } else { close_file($filename); }
				undef $lh;
			}
		}
		if (unlink $filename) {
			close_file($filename) if ($writeopen{$filename} || $readopen{$filename});   # the name is gone
		} else { error "can't clear $filename: $!"; $ok = 0; }
		close $lh if ($own);
	}
}
return 1 if ($ok);
return undef;
}

=head3 safe_cat

  use Vertigan::File qw( :io );
  my $name = safe_cat($dir, \$text);            # Add a file to $dir
  my $name = safe_cat($dir, \@lines);           # Lines, joined as write_file does
  my $name = safe_cat($dir, $fh);               # Stream from a file handle
  my $name = safe_cat($dir, \*STDIN, { name => 'upload.dat' });

  my $name = safe_cat($dir, $data, {
      name  => 'report.txt',  # The name to use, if it is free
      force => 1,             # ...and replace a file of that name if not
      tmp   => '/data/work',  # Where it is built (default $dir/tmp)
      mode  => 0640,          # Permissions (default 0644)
      sync  => 0,             # Don't flush it to disk before it appears
      paths => 'full',        # Return $dir/$name rather than $name
  });

Writes the data to a new file in C<$dir> in a way that can't lose or damage
anything, in the manner of the maildir delivery procedure and C<safecat>: the
data is first built in a file of its own in a temporary directory, flushed and
synced to disk, closed, and only then made to appear in C<$dir> in one atomic
step. A reader of C<$dir> sees the whole file or nothing, never a partial one,
and a crash at any point leaves C<$dir> as it was. If any step fails, the
temporary file is removed, nothing appears in C<$dir>, a single error is
reported and it returns undef, so the caller still has its data. On success it
returns the name of the file, which is C<name> if that was given and free and
a generated unique name (see L<unique_name|Vertigan::File::Util/unique_name>)
otherwise.

The data is one of:

=over 2

=item *

A file handle (a glob, a reference to one, an C<IO::Handle>, or an in-memory
handle). It is read in chunks of C<bufsize> bytes until the end and never
held in memory whole, so it can be far larger than memory and can be a pipe
or a socket. Its bytes are copied exactly; one that carries a character
layer is read as characters and written encoded as for a string. A read
error fails the call and is never mistaken for the end of the data. The
handle is read but not closed.

=item *

A reference to a scalar, written as it is.

=item *

A reference to an array of lines, joined with C<eol> (none by default, so
the lines carry their own endings) and followed by one.

=item *

A string, which is the content itself and not a file name.

=back

Strings and lines are written as UTF-8 unless C<encode> names another
character set, C<'bytes'> for no conversion or C<'flagutf8'>, as for
L</write_file>. The conversion is done by the module and never by a PerlIO
C<:encoding> layer, which on current Perls hides write errors. C<encoding>
is accepted as another name for C<encode>. The data is never modified.

An existing file is never replaced unless you say so. If the preferred
C<name> is taken, a unique name is used instead, and the name is claimed in
the same atomic step that makes the file appear, so two processes asking
for the same name can't both get it. With C<force =E<gt> 1> and a C<name>,
the file of that name is replaced, atomically: a reader sees the old file or
the new one. C<force> does nothing without a C<name>. The replacement does
not inherit the old file's owner, group or other hard links, and a symbolic
link of that name is replaced rather than followed. A directory of that
name can't be replaced and is an error.

=over 2

=item C<name>

The file name to use, which must be a name and not a path: one with a
directory separator, a NUL, or just C<.> or C<..> croaks.

=item C<force>

Replace an existing file called C<name> (above).

=item C<tmp>

The directory the file is built in. It defaults to F<tmp> inside C<$dir>
and must be on the same filesystem as C<$dir>, which is checked before
anything is written. If it doesn't exist a warning is issued and it is
created, with C<dirmode> (see L</file_default>). So is C<$dir> itself, if it
doesn't exist, with a warning, parents and all; one that exists as something
other than a directory is an error.

=item C<mode>

The permissions of the file, whatever the umask, set before it appears. It
is read as described for C<mode> in the L<options hash|/"OPTIONS HASH">.
Defaults to the C<mode> of L</file_default>, 0644 unless changed.

=item C<sync>

True by default: the file is synced to disk before it appears and the
directory is synced after, so the file survives a crash or power loss once
the call returns. C<sync =E<gt> 0> skips both, which is faster but leaves
the data in the operating system's cache.

=item C<paths>

What is returned: C<'relative'> (the default) is the bare file name, C<'full'>
puts C<$dir> in front of it and C<'absolute'> does the same with C<$dir>
resolved to its real path, as for L<get_dir|Vertigan::File::Util/get_dir>.

=item C<dirmode>

The permissions to create C<tmp> with.

=item C<eol>, C<encode>, C<bufsize>, C<tries>, C<delay>

The line ending for an array of lines; the character set; the size of the
chunks a handle is read in (default 65536); and how many times (default 40)
to try for a free name or temporary file, and how long to wait between
temporary file attempts, as in L</atomic_open>.

=back

Where hard links aren't supported (Windows, FAT and some network shares) the
file is renamed into place instead, still never over an existing file; the
check and the rename aren't one atomic step there. A temporary file that is
left behind when the program ends is removed. One left by a process that was
killed outright stays in C<tmp>, where the maildir rules let it be cleaned
up after a day and a half.

A missing directory or data croaks, as does a bad C<name>, C<mode>, C<paths>
or C<bufsize>, an unsupported kind of data, or more than two arguments.
Everything else that can fail is reported once and returns undef.

L<Vertigan::Mail/maildir_write> delivers a message to a maildir with it.

=cut

sub safe_cat {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
$opts //= {};
pop @_ while (@_ > 2 && ! defined $_[-1]);   # an options hash that doesn't exist yet
croak "safe_cat: please supply the directory to write to" unless (defined $_[0] && length $_[0]);
croak "safe_cat: please supply the data to write" unless (@_ >= 2 && defined $_[1]);
croak "safe_cat: too many arguments; pass several lines as an array reference" if (@_ > 2);
my ($dir, $data) = @_;
my $sep = dir_sep();
require Scalar::Util;
my $rt = Scalar::Util::reftype($data) // '';
my $kind;
if (ref(\$data) eq 'GLOB' || $rt eq 'GLOB' || $rt eq 'IO') { $kind = 'handle'; }
elsif (! ref $data) { $kind = 'string'; }
elsif (ref $data eq 'ARRAY') { $kind = 'lines'; }
elsif (ref $data eq 'SCALAR') {
	croak "safe_cat: please supply the data to write" unless (defined ${$data});
	$kind = 'string'; $data = ${$data};
}
else { croak "safe_cat: the data must be a string, a reference to a scalar or array, or a file handle (not a " . ref($data) . " reference)"; }
my $name = $opts->{'name'};
if (defined $name) {
	croak "safe_cat: the name must be a file name, not a path" if (! length $name || $name eq '.' || $name eq '..' || $name =~ m{[/\0]} || index($name, $sep) >= 0);
}
my $paths = $opts->{'paths'} // 'relative';
croak "safe_cat: paths must be relative, full or absolute" unless ($paths =~ /\A(?:relative|full|absolute)\z/);
my $bufsize = $opts->{'bufsize'} // 65536;
croak "safe_cat: bufsize must be a positive whole number" unless ($bufsize =~ /\A[1-9]\d*\z/);
my $mode = (defined $opts->{'mode'}) ? oct_mode($opts->{'mode'}) : $Default{'mode'};
my $dirmode = (defined $opts->{'dirmode'}) ? oct_mode($opts->{'dirmode'}) : $Default{'dirmode'};
my $sync = (exists $opts->{'sync'}) ? ($opts->{'sync'} ? 1 : 0) : 1;
my $charset = $opts->{'encode'} // $opts->{'encoding'};
# Check an unknown character set now, before a temporary file is created, so a
# bad name doesn't leave one behind (bytes and flagutf8 need no encoder).
if (defined $charset && $charset !~ /\A(?:bytes|flagutf8|utf-?8)\z/i) {
	local ($@, $SIG{__DIE__});
	unless (eval { encode($charset, ''); 1 }) {
		(my $why = $@) =~ s/ at \S+ line \d+\.?\s*\z//s; $why =~ s/\A\S+:\s*//;
		croak "safe_cat: $why";
	}
}
my $eol = $opts->{'eol'} // '';
my $max = $opts->{'tries'} // $Default{'tries'}; $max = 1000 unless ($max);

unless (-d $dir) {
	if (-e $dir) { error "$dir is not a directory"; return undef; }
	warning("directory $dir doesn't exist, creating it");
	return undef unless (make_dir($dir, { mode => $dirmode }));   # make_dir has reported why
}
my $tmp = (defined $opts->{'tmp'}) ? $opts->{'tmp'} : $dir . $sep . 'tmp';
unless (-d $tmp) {
	if (-e $tmp) { error "$tmp is not a directory"; return undef; }
	warning("temporary directory $tmp doesn't exist, creating it");
	return undef unless (make_dir($tmp, { mode => $dirmode }));   # make_dir has reported why
}
# link and rename both need the two to be on the same filesystem; finding out
# now is better than after the data has been written
{
	my ($d1, $d2) = ((stat $dir)[0], (stat $tmp)[0]);
	if (defined $d1 && defined $d2 && $d1 != $d2) { error "the temporary directory $tmp and $dir are on different filesystems"; return undef; }
}

my ($fh, $tpath, $tname);
# The one place a failure is reported: the temporary file goes, then the reason
my $fail = sub {
	my $e = $!;
	close $fh if ($fh && defined fileno($fh));
	if (defined $tpath) { unlink $tpath; delete $tmpopen{$tpath}; }
	$! = $e;
	error(@_);
	return undef;
};
my %ao = (dir => $tmp, mode => $mode);
for ('tries', 'delay') { $ao{$_} = $opts->{$_} if (defined $opts->{$_}); }
($fh, $tpath) = atomic_open(\%ao);
return undef unless (defined $fh);   # atomic_open has reported why, and there is nothing to remove
$tmpopen{$tpath} = $$; $tmp_abs{$tpath} = File::Spec->rel2abs($tpath);
$tname = substr($tpath, length($tmp) + length($sep));

my $encode = sub {   # characters in, bytes out
	my $s = shift;
	if (! defined $charset || $charset =~ /\Autf-?8\z/i || $charset eq 'flagutf8') {
		utf8::encode($s) if (utf8::is_utf8($s) || $s =~ /[^\x00-\x7F]/);
		return $s;
	}
	return $s if ($charset eq 'bytes');
	return encode($charset, $s);
};
my $werr;
my $put = sub {   # writes a string of bytes, all of it
	my $bytes = shift;
	my ($len, $off) = (length $bytes, 0);
	while ($off < $len) {
		my $n = eval { syswrite($fh, $bytes, $len - $off, $off) };
		if ($@) { ($werr = $@) =~ s/ at \S+ line \d+\.?\n?\z//; return 0; }
		return 0 unless ($n);
		$off += $n;
	}
	return 1;
};

if ($kind eq 'handle') {
	my $chars = (grep { /\A(?:utf8|encoding)/ } PerlIO::get_layers($data)) ? 1 : 0;
	unless (defined fileno($data)) { return $fail->("can't read the data: the handle isn't open"); }
	while (1) {
		my $buf;
		my $n = read($data, $buf, $bufsize);
		unless (defined $n) { return $fail->("error reading the data: $!"); }
		last unless ($n);
		$buf = $encode->($buf) if ($chars);
		unless ($put->($buf)) { return $fail->("error writing to $tpath: " . ($werr // $!)); }
	}
} else {
	my $content = ($kind eq 'lines') ? join($eol, @{$data}) . $eol : $data;
	unless ($put->($encode->($content))) { return $fail->("error writing to $tpath: " . ($werr // $!)); }
}
if (((stat $fh)[2] & 07777) != $mode) {   # the umask can only have narrowed it
	unless (chmod $mode, $tpath) { return $fail->("can't set the mode of $tpath: $!"); }
}
if ($sync) {
	require IO::Handle;
	unless ($fh->sync) { return $fail->("can't sync $tpath to disk: $!"); }
}
# On NFS a write error can first show up at close
unless (close $fh) { return $fail->("can't close $tpath: $!"); }

my $chosen;
if ($opts->{'force'} && defined $name) {
	# rename, unlike link, replaces what is there, atomically
	my $final = $dir . $sep . $name;
	unless (rename $tpath, $final) { return $fail->("can't replace $final: $!"); }
	$chosen = $name;
} else {
	my $cand = (defined $name) ? $name : $tname;
	my $n = 0;
	while (1) {
		my $final = $dir . $sep . $cand;
		# link, unlike rename, never replaces a file already there
		if (link $tpath, $final) { unlink $tpath; $chosen = $cand; last; }
		my $err = "$!";
		my ($exists, $nolinks) = ($!{EEXIST}, ($!{EPERM} || $!{EOPNOTSUPP} || $!{ENOTSUP} || $!{ENOSYS} || $!{EXDEV} || $^O eq 'MSWin32'));
		# Over NFS a retransmitted link can report failure for one that worked:
		# if the name now points at our file, it is there
		my @ours = stat $tpath; my @there = stat $final;
		if (@ours && @there && $ours[0] == $there[0] && $ours[1] == $there[1]) { unlink $tpath; $chosen = $cand; last; }
		if ($exists || ($nolinks && (-e $final || -l $final))) {
			# the name is taken: our own unique name is the next best, then fresh ones
			return $fail->("can't find a free name in $dir after $n tries") if (++$n >= $max);
			$cand = ($cand ne $tname) ? $tname : unique_name();
			next;
		}
		if ($nolinks) {
			# No hard links here (Windows, FAT, some network shares): rename,
			# which the check above has made sure is not over an existing file
			if (rename $tpath, $final) { $chosen = $cand; last; }
			$err = "$!";
		}
		return $fail->("can't move $tpath to $final: $err");
	}
}
delete $tmpopen{$tpath};
# Best effort: on filesystems that need it, this makes the new name itself
# survive a crash (the data was synced above)
if ($sync && open my $dh, '<', $dir) { $dh->sync; close $dh; }
if ($paths eq 'relative') { return $chosen; }
if ($paths eq 'absolute') { my $real = check_path($dir); $dir = $real if (defined $real); }
return $dir . $sep . $chosen;
}

=head2 Directories, paths and other utilities

  use Vertigan::File;
  use Vertigan::File::Util qw(:all);

The functions that work with directories and paths, and with whole files that
aren't open, are in L<Vertigan::File::Util>:
L<check_path|Vertigan::File::Util/check_path>,
L<clean_path|Vertigan::File::Util/clean_path>,
L<copy_file|Vertigan::File::Util/copy_file>,
L<deltree|Vertigan::File::Util/deltree>,
L<dir_sep|Vertigan::File::Util/dir_sep>,
L<filename_parts|Vertigan::File::Util/filename_parts>,
L<get_dir|Vertigan::File::Util/get_dir>,
L<get_mode|Vertigan::File::Util/get_mode>,
L<make_dir|Vertigan::File::Util/make_dir>, L<pwd|Vertigan::File::Util/pwd>,
L<remove_dir|Vertigan::File::Util/remove_dir>,
L<tmpdir|Vertigan::File::Util/tmpdir>,
L<touch_file|Vertigan::File::Util/touch_file> and
L<unique_name|Vertigan::File::Util/unique_name>. Import them from there. They
follow L</file_default>.

=head4 NB

This module loads L<Vertigan::File::Util> the first time it needs it itself.
Reading a file doesn't, but writing one normally does. A program that calls
C<chroot> or gives up its privileges after it starts, or forks many workers,
should load it at startup, with C<use Vertigan::File::Util ();>, as it may not
be readable later, and workers then share one copy.

=cut

sub END {
	# Cleanup at exit must not stop part way or change the exit status, so
	# each step runs in an eval: under a die handler its error is still
	# shown, as a warning, and the rest of the cleanup carries on
	local $?;
	my $try = sub { eval { $_[0]->(); 1 } or warn $@ };
	# Only the process that opened the handles closes them: a forked child
	# shares the descriptors and must not flush or close them for the parent.
	if ($$ == $PID) {
		foreach my $name (keys %writeopen) { $try->(sub { close_file($name) }); }
		foreach my $name (keys %readopen) { $try->(sub { close_file($name) }); }
	}
	# Temp files and locks are removed by whichever process created them, by the
	# absolute path noted when they were made, so a fork or a later chdir can't
	# leave them behind and a child can't remove the parent's.
	foreach my $file (keys %dotlocked) {
		next unless (($dot_pid{$file} // $PID) == $$);
		my $abs = $dot_abs{$file} // $file;
		my $show = $dot_name{$file} // $abs;   # the lock name as the caller knows it, for messages
		$try->(sub {
			if (_lock_ours($abs)) { unlink $abs or $!{ENOENT} or error "could not remove $show: $!"; }
			elsif (defined(my $sig = _lock_sig($abs))) {
				# our lock was broken as stale and taken by someone else: leave it, and say so
				my ($line) = $sig =~ /\A\d+:\d+:\d+:\d+:(.*)\z/s;
				my ($other) = (defined $line) ? $line =~ /\A([1-9]\d*)/ : ();
				error "not removing $show: " . ((defined $other) ? "it is held by process $other" : "it is not a lock of this process");
			}
		});
	}
	foreach my $file (keys %tmpopen) {
		next unless (($tmpopen{$file} // $PID) == $$);
		my $abs = $tmp_abs{$file} // $file;
		# A temp file its owner has already removed is not an error
		$try->(sub { unlink $abs or $!{ENOENT} or error "could not remove temporary file $abs: $!" });
	}
}

# Called for a function this package doesn't have. For one of
# Vertigan::File::Util's, which happens when it is needed here, or is called by
# its full name, before that module is loaded, it loads it and passes the call on.
sub AUTOLOAD {
our $AUTOLOAD;
my ($name) = $AUTOLOAD =~ /(\w+)\z/;
return if ($name eq 'DESTROY' || $name eq 'unimport');   # Perl's own calls, which need no answer
croak "Undefined subroutine &$AUTOLOAD called" unless ($UTIL{$name});
_load();
goto &{ Vertigan::File::Util->can($name) };
}

# Internal: loads Vertigan::File::Util and puts its functions in this package, or
# loads the module of Vertigan::File:: named, on the first call that needs it.
# $@ and $! are kept, as the caller may be about to report one of them.
sub _load {
local ($@, $!);
local @INC = (defined $LIB) ? ($LIB, @INC) : @INC;
my $module = shift // 'Util';
require "Vertigan/File/$module.pm";
return if ($module ne 'Util' || defined &dir_sep);
no strict 'refs';
*{$_} = Vertigan::File::Util->can($_) for (keys %UTIL);
return;
}

# Internal: the module-wide defaults themselves, not a copy, for
# Vertigan::File::Util, so that a file_default change reaches its functions.
sub _defaults { return \%Default; }

# Internal: true if the argument is a file handle (a glob, or a blessed handle
# such as an IO::File), as opposed to a file name.
sub _is_handle {
my $f = shift;
return 0 unless (ref $f);
return 1 if (ref $f eq 'GLOB');
require Scalar::Util;
my $rt = Scalar::Util::reftype($f);
return (defined $rt && ($rt eq 'GLOB' || $rt eq 'IO')) ? 1 : 0;
}

# Internal: true if the first argument to read_file/write_file is usable: a file
# name, a handle, or a blessed object (which stringifies to its name). A plain
# ARRAY/HASH/SCALAR/CODE reference as the file is a mistake.
sub _file_arg_ok {
my $f = shift;
return 1 unless (ref $f);
return 1 if (_is_handle($f));
require Scalar::Util;
return Scalar::Util::blessed($f) ? 1 : 0;
}

# Internal: converts a mode or chmod option to the number chmod expects.
# The rules it applies are documented under mode in the OPTIONS HASH.
sub oct_mode {
# An invalid mode is a mistake in the calling code, so it croaks, naming the
# public function that was called
my %opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $m = shift;
$m = $opts{'mode'} unless defined $m && length $m;
unless (defined $m && length $m) { croak "oct_mode: no file mode given"; }
# A number (0644 written in code, 420) is already the mode, but text is
# octal digits with or without a leading zero ('644', '0644', '0o644').
# The digits alone can't tell them apart: 0644 arrives as 420, which also
# looks octal, so the decision is made on how the value was created. The
# flags are read before anything below stringifies the value.
require B;
my $flags = B::svref_2object(\$m)->FLAGS;
my $v;
if (($flags & B::SVf_POK()) && $m =~ /\A\s*0[oO]?([0-7]+)\s*\z/) { $v = oct("0$1"); }   # leading zero: always text, never a number's own digits
elsif ($flags & (B::SVf_IOK() | B::SVf_NOK())) { $v = $m if ($m == int($m)); }       # a number
elsif ($m =~ /\A\s*([0-7]+)\s*\z/) { $v = oct("0$1"); }                              # text without a leading zero
unless (defined $v && $v >= 0 && $v <= 07777) {
	croak "oct_mode: invalid file mode '$m': use a number such as 0644 or a string of octal digits such as '644'";
}
return $v;
}

# Internal: true if the lock file $lfile is stale under the checkpid and/or
# staleage options described in dot_lock's POD. Doesn't touch the file.
sub _lock_stale {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $lfile = shift;
my $mtime = (stat $lfile)[9];
return 0 unless (defined $mtime);   # gone, or never there
my $age = time() - $mtime;          # negative if the clock is behind the file's
if ($opts->{'checkpid'}) {
	if (open my $lfh, '<', $lfile) {
		local $/ = "\n";
		my $line = <$lfh>;
		close $lfh;
		$line = '' unless (defined $line);
		# dot_lock writes "PID\n". A PID is only believed when its newline is
		# there, so a half-written one is never read as a smaller number.
		if ($line =~ /\A([1-9]\d*)\r?\n/) {
			my $pid = $1;
			return 0 if (kill(0,$pid) || $!{EPERM});
			return 1;    # no such process (and we're allowed to know) - stale
		}
		# An empty file, or digits with no newline yet, is a lock whose owner
		# has created it but not finished writing its PID (or died doing so).
		# It is given pidgrace seconds to be completed; after that nobody is
		# going to complete it, and it is stale.
		if ($line =~ /\A\d*\z/) {
			my $grace = (defined $opts->{'pidgrace'}) ? $opts->{'pidgrace'} : 2;
			return 1 if ($age >= $grace);
		}
	}
	# Anything else (unreadable, or text that isn't a PID) is not ours to judge
	# by PID - fall through to the age
}
if (defined $opts->{'staleage'}) {
	return 1 if ($age >= $opts->{'staleage'});
}
return 0;
}

# Internal: what identifies a lock file as the very file that was looked at:
# its device, inode, size, modification time and first line. undef if it isn't there.
sub _lock_sig {
my $lfile = shift;
my @st = stat $lfile;
return undef unless (@st);
my $line = '';
if (open my $fh, '<', $lfile) { local $/ = "\n"; $line = <$fh>; close $fh; $line = '' unless (defined $line); }
return join(':', @st[0,1,7,9], $line);
}

# Internal: removes the lock file $lfile if it is stale under $opts (see
# _lock_stale), but only if it is still the very file that was judged stale
# when the removal is made. Another process may have broken the same lock and
# taken it in the meantime, and that new lock must not be removed. Returns 1
# if the stale lock is gone, whoever removed it, and 0 if it is still there
# (not stale, or replaced by a lock that has not been judged, or not removable).
sub _break_lock {
my ($lfile, $opts) = @_;
my $seen = _lock_sig($lfile);
return 1 unless (defined $seen);   # already gone
return 0 unless (_lock_stale($lfile, $opts));
my $now = _lock_sig($lfile);
return 1 unless (defined $now);    # someone else broke it
return 0 unless ($now eq $seen);   # a different lock, or one that has changed since it was judged
return 1 if (unlink $lfile);
return $!{ENOENT} ? 1 : 0;
}

# Internal: creates the lock file $lfile holding this process's PID, so that
# it exists only once it is complete. The PID is written to a file of its own
# in the same directory, which is then hard-linked to the lock name: link
# fails if the name exists, so only one process can take the lock, and nobody
# can see the lock empty or half written, or find it left that way by a
# process that died. Without hard links (some network and FAT file systems)
# the lock is created and then written, which has that window. Waits for a
# held lock as the tries and delay options say. Returns 1 if it holds the lock,
# 0 with $! saying why if it doesn't, or undef if it failed in a way atomic_open
# has already reported.
sub _dot_create {
my ($lfile, $opts) = @_;
my $tries = (defined $opts->{'tries'}) ? $opts->{'tries'} : $Default{'tries'};
my $delay = (exists $opts->{'delay'}) ? $opts->{'delay'} : $Default{'delay'};
my ($vol, $dir, undef) = File::Spec->splitpath($lfile);
my $tmp = File::Spec->catpath($vol, $dir, '.lck.' . unique_name() . '.tmp');
my $tfh = atomic_open($tmp, { mode => $opts->{'mode'}, tries => 3, delay => 1 });
return undef unless (defined $tfh);   # atomic_open has reported why
unless ((print $tfh "$$\n") && close($tfh)) {
	my $e = $!;
	close $tfh; unlink $tmp;
	$! = $e;
	return 0;
}
my ($got, $nolinks, $count) = (0, 0, 0);
while (1) {
	if (link($tmp, $lfile)) { $got = 1; last; }
	my ($e, $exists, $intr) = ($! + 0, $!{EEXIST}, $!{EINTR});
	$nolinks = ($!{EPERM} || $!{EOPNOTSUPP} || $!{ENOTSUP} || $!{ENOSYS}) ? 1 : 0;
	# Over NFS a retransmitted link can report failure for one that worked:
	# if the lock name now points at our file, we have the lock
	my @ours = stat $tmp; my @there = stat $lfile;
	if (@ours && @there && $ours[0] == $there[0] && $ours[1] == $there[1]) { $got = 1; last; }
	$! = $e;
	last unless ($exists || $intr);   # only a held lock (or an interrupted call) is worth waiting for
	$count++;
	last if ($tries && $count >= $tries);
	usleep($delay * 1000) unless ($intr);
}
my $e = $! + 0;
unlink $tmp;
$! = $e;
return 1 if ($got);
if ($nolinks) {
	my $lfh = atomic_open($lfile, $opts);
	return undef unless (defined $lfh);   # atomic_open has reported why
	unless ((print $lfh "$$\n") && close($lfh)) { my $e = $!; close $lfh; unlink $lfile; $! = $e; return 0; }
	return 1;
}
return 0;
}

# Internal: true if the lock file $lfile exists and holds this process's PID.
sub _lock_ours {
my $lfile = shift;
return ((_lock_sig($lfile) // '') =~ /\A\d+:\d+:\d+:\d+:\Q$$\E\r?\n\z/) ? 1 : 0;
}

1;		# Return valid for require and use statements
__END__


=head1 OPTIONS HASH

Most functions take an optional hash reference of options as their last
argument, and the higher-level functions pass it on to the ones they call.
So C<file2hash($f, \%h, {encoding=E<gt>'latin1', tries=E<gt>10})> reads the
file as Latin-1 and makes the lock wait for up to 10 attempts. Option names
are not case sensitive (C<EOL> and C<eol> are the same). The options below are
understood by more than one function; options that belong to a single
function are described with that function.

If you haven't met an options hash before, it is a list of C<< name => value >>
pairs in curly braces, put after the other arguments. Name only the settings
you want to change; everything you leave out keeps its default:

  my @lines = slurp $file;                                  # all defaults
  my @lines = slurp $file, { tries => 100, delay => 100 };  # wait longer
  my @lines = slurp $file, { encode => 'iso-8859-1' };      # Latin-1 file

There is no single timeout setting. When another program has a file locked,
the module tries for the lock C<tries> times and sleeps for C<delay>
milliseconds between attempts, so the longest wait is roughly the two
multiplied together. The defaults of 40 and 50 give about 2 seconds, and the
100 and 100 above about 10. With C<< tries => 0 >> it never gives up. To change
the wait for the whole program instead of one call, see
L</Changing the defaults>.

The encoding is chosen in the same way, with C<encode>, which names the
character set the file uses on disk (UTF-8 if you don't say). Unlike the wait,
it can't be changed with L</file_default>, so if you need the same one in many
places, keep your options in a hash of your own and pass a reference to it.
This converts an old Latin-1 file to UTF-8:

  my %latin1 = (encode => 'iso-8859-1');
  my @lines  = slurp $oldfile, \%latin1;
  burp $newfile, @lines;                  # no options, so it writes UTF-8

=head2 How options are passed down

The functions in this module are built on top of one another, and each one
hands your options on to the ones it calls. L</file2hash> calls L</read_file>,
which calls L</open4read>, which calls L</lock_file>, so an option given at the
top works its way down to whichever function uses it:

  file2hash($file, \%conf, { encode => 'iso-8859-1', tries => 100 });

  # file2hash     passes both options on
  #   read_file     uses encode, to convert the text
  #     open4read     passes them on again
  #       lock_file     uses tries, to wait for the lock

This means that you can give a high-level function the options of the
lower-level ones beneath it: anything L</read_file> understands also works with
L</slurp> and L</file2hash>, and anything L</write_file> understands also works
with L</burp> and L</hash2file>. A function on the way down may fill in an
option of its own, as L</slurp> does with C<chomp>, but only if you haven't set
it. Each function works on its own copy, so your hash is never changed and you
can use it for as many calls as you like.

=head2 Changing the defaults

L</file_default> changes the value that is used when an option isn't given. It
covers four options: C<tries>, C<delay>, C<mode> (for new files) and C<dirmode>
(for new directories). The change reaches every function in the same way, and
lasts for the rest of the program, including any other modules in it that use
this one. An option in the call itself still wins, for that call only:

  file_default(tries => 100, delay => 100);  # wait about 10 seconds
  my @lines = slurp $file;                   # 100 tries, 100 ms apart
  my @lines = slurp $file, { tries => 5 };   # 5 tries, still 100 ms apart

It returns the values it replaced, so you can change a default for a while and
then put it back:

  my %old = file_default(mode => '0600');    # new files are private
  write_file($secret, \$key);
  file_default(%old);                        # back to how it was

=head2 Locking and retries

=over 2

=item C<tries>

The number of times to attempt a file locking/opening operation, with C<delay>
between attempts. Only contention is retried (a lock held elsewhere, or a name
already taken); other failures are reported at once. Set to 0 to disable this
behaviour and attempt operations indefinitely. Defaults to 40 (see
L</file_default>).

=item C<delay>

The number of milliseconds to wait in between failed locking or opening
operations. Defaults to 50.

=item C<nolock>

Open, read, write or delete without taking a lock. The call then neither
waits for other processes using the file nor makes them wait.

=back

=head2 Opening and closing

=over 2

=item C<noclose>

Leave the handle that L</read_file> or L</write_file> opened open and
registered, so later calls on the same file reuse it. Close it with
L</close_file>.

=item C<append>

Write to the end of the file instead of replacing its content. For
L</write_file> this also means the write isn't atomic (see C<notemp> there).

=item C<binmode>

Call C<binmode> on the handle L</open4read> or L</open4write> opens, so it
reads and writes raw bytes.

=item C<verbose>

Have File::Path report each directory as
L<make_dir|Vertigan::File::Util/make_dir> creates it or
L<remove_dir|Vertigan::File::Util/remove_dir> removes it.

=back

=head2 Lines

=over 2

=item C<chomp>

Remove the line ending from each line L</read_file> returns (or the final
one, in scalar context). L</slurp> turns this on by default.

=item C<eol>

For L</read_file>, the line separator: a literal string, or a C<qr//> for a
pattern. With none, lines end at any line ending (C<\R>). For L</write_file>
and L</burp>, the ending added to each line of a list (none for
C<write_file>, C<$/> for C<burp>). For L</hash2file>, the ending of each
record, C<"\n"> or C<"\r\n">.

=back

=head2 Encoding and layers

=over 2

=item C<encode>

The conversion L</read_file> and L</write_file> do themselves on their
default C<sysread>/C<syswrite> path: C<'UTF-8'> (the default), any character
set name such as C<'iso-8859-1'>, C<'flagutf8'> for fast UTF-8 (on reading
it doesn't check the bytes, which is fast but unsafe for untrusted input),
or C<'bytes'> for no conversion at all. It is ignored when C<encoding>,
C<layer> or C<buffer> chooses Perl's buffered IO instead.

=item C<encoding>

A character set to read or write through Perl's buffered IO. For
L</open4read> and L</open4write> it puts an C<:encoding> layer on the
handle; L</write_file> encodes the content itself instead, because an
C<:encoding> layer doesn't report write errors.

=item C<layer>

A complete PerlIO layer string, such as C<':raw:encoding(UTF-16LE):crlf'>.
It overrides C<encoding>.

=item C<buffer>

Use Perl's buffered IO with the default UTF-8, as if C<encoding> were
C<'UTF-8'>.

=back

=head2 Permissions and placement

=over 2

=item C<mode>

The permissions of a file L</write_file>, L</atomic_open> or L</tmpfile>
creates, or of a directory L<make_dir|Vertigan::File::Util/make_dir> creates.
See each function for what happens to an existing file; the defaults (0644 for
files, 0755 for directories) can be changed with L</file_default>.

A mode can be given as a number, such as C<0644> written in your code, which
is used as is, or as text, which is read as octal digits with or without a
leading zero: C<'644'>, C<'0644'> and C<'0o644'> are all 0644, so modes read
from config files work, and surrounding whitespace is ignored. Anything else
(a non-octal digit, C<'rw-r--r--'>, or a value outside 0 to 07777) croaks,
rather than using some other mode. One case is ambiguous: Perl keeps a
number alongside a string once the string has been used in arithmetic, and
from then on can't tell it from a number, so text without a leading zero that has been used that way
(C<my $m = '644'; $m + 0;>) is read as the number 644. Text with a leading
zero is always read correctly.

=item C<chmod>

Exact permissions applied after creation, whatever the umask: by
L<make_dir|Vertigan::File::Util/make_dir> to the directories it creates. Read
the same way as C<mode>.

=item C<dir>

The directory L</atomic_open> or L</tmpfile> creates its file in.

=item C<ext>

The extension of the lock file L</dot_lock> creates and L</dot_unlock>
removes. Defaults to C<.lck>; L</dot_unlock> remembers the one used.

=back

=head1 UNICODE HANDLING

=head2 The approach

Decode on the way in, encode on the way out, and think in characters between
the two. Every file module lets you do that. This one, like L<File::Slurper>,
does it by default, and treats the file as the boundary. You work with file
names, not handles, so there is no layer to remember, and the options describe
the file on disk, never your string. The rest follows from that:

=over 2

=item *

Don't decode what L</read_file> gives you, or encode what you give to
L</write_file>: either does the job twice. If you do have encoded bytes, write
them with C<< { encode => 'bytes' } >>.

=item *

Perl's UTF-8 flag doesn't matter. The same characters write the same bytes
whether or not the string has it.

=item *

The conversion belongs to the reading and writing functions, not to the handle.
L</open4read> and L</open4write> return raw handles, so give one a layer
(C<< encoding => 'UTF-8' >>) if you are going to use it directly. L</read_file>
and L</write_file> notice a layer that is there, and don't convert again.

=item *

Text read as C<'bytes'> isn't text yet. In particular, reading it as a list
splits on C<\R>, which matches the byte 0x85, and that is part of some
characters in UTF-8: pass C<< EOL => "\n" >> as well.

=back

=head2 sysread or PerlIO

There are two ways through the module, and the option you use picks one.
C<encode> goes with the default, which moves the whole file with C<sysread> or
C<syswrite> and converts it in memory, in one step. C<encoding>, C<layer> and
C<buffer> use Perl's buffered IO, and reading then goes through a PerlIO layer.
These are times for 10 MB of text with a few accents in each line, already in
memory, on Perl 5.38; yours will differ, but the proportions are the point:

                                    read     write
  default                          14 ms     20 ms
  { encode => 'flagutf8' }          2 ms      2 ms
  { buffer => 1 }                  60 ms      3 ms
  open with :encoding(UTF-8)       37 ms     61 ms

Plain ASCII takes 1 or 2 ms to read by default, as there is nothing to
convert. For files of a few kilobytes none of this matters, since opening and
locking the file takes longer than reading it. (C<buffer> writes quickly
because L</write_file> does the encoding itself: see L</ENCODING AND IO>.)

So use the default unless you need what PerlIO offers, which is a stack of
layers, such as C<< { layer => ':raw:encoding(UTF-16LE):crlf' } >>.

They also differ on bytes that aren't valid UTF-8. The default reads those as
Latin-1 and the rest as UTF-8. A PerlIO layer turns each into the text C<\xHH>
with a warning, except that an incomplete character at the very end of the file
is dropped without one.

=head2 flagutf8

UTF-8 is what Perl uses inside a string, so a file that is already valid UTF-8
only needs the flag switched on, and C<< { encode => 'flagutf8' } >> does just
that. It read the text above 8 times faster than the default and 20 times
faster than an C<:encoding> layer. It gains nothing on ASCII or small files.

It is safe for writing, where the characters are already known to be good: use
it freely there. The one difference is that the default replaces what isn't
legal Unicode, such as half of a surrogate pair, and this doesn't.

B<Reading is another matter: it takes your word that the bytes are valid.> If
they aren't, the result is not a slightly wrong string but a broken one, in
which C<length>, C<index> and regular expressions can disagree about where the
characters are. That can hide part of the content from a check made on it.
Under taint mode it also untaints the content. Use it for big files that your
own program wrote, and never for an upload, a download or anything else from
outside.

=head2 Compared with other modules

What sets them apart is the default, and what they do with bad input:

  Vertigan::File    UTF-8          reads bad bytes as Latin-1, silently
  File::Slurper     UTF-8          dies
  Path::Tiny        bytes          slurp_utf8 warns, and substitutes
  Mojo::File        bytes          decodes if given an encoding
  File::Slurp       bytes          binmode => ':utf8' flags without a check
  open              bytes          :encoding(UTF-8) warns, and substitutes

This module's choice suits real files, where one old Latin-1 line in a log or a
config file is no reason to lose the rest. Its price is that you aren't told: a
Windows-1252 file, for one, comes back looking right except for its quotes and
dashes. When bad input should be refused, read the bytes and check them
yourself:

  my $text = read_file($file, { encode => 'bytes' });
  utf8::decode($text) or die "$file is not UTF-8\n";

=head2 File names

The system gives file names as bytes. In character mode, which L<Vertigan>'s
C<:UTF8>, C<:Unicode>, C<:Way> and C<:all> turn on (see
L<Vertigan::String/CHARACTER MODE>), the names this module gets from the
system are decoded when they are valid UTF-8: those
L<get_dir|Vertigan::File::Util/get_dir> lists and the paths it returns, and
the paths L<check_path|Vertigan::File::Util/check_path>,
L<pwd|Vertigan::File::Util/pwd>, L<tmpdir|Vertigan::File::Util/tmpdir> and
L</safe_cat> (with C<< paths => 'absolute' >>) return. A name that is not
valid UTF-8 is left as its bytes, so it still names its file. Without the mode
every name stays as its bytes, as before.

A name you pass in is used as Perl uses it: a decoded name (one with Perl's
UTF-8 flag on, as decoded text, form values in character mode and literals
under C<use utf8> have) as its UTF-8, and any other as its bytes. So a name
this module returned, decoded or not, can be passed back unchanged.

B<NB:> joining a name that is not valid UTF-8, which stays as bytes, to a
decoded one makes the result a decoded string, in which the bytes have become
characters, and that path no longer names the file.
L<get_dir|Vertigan::File::Util/get_dir> builds the paths it tests and returns
from the bytes, so its own are safe; join such names to bytes yourself, using
L<Vertigan::String/octets> on the decoded part.

=head1 SEE ALSO
 
=over 2
 
=item *
 
L<File::Slurper> - Provides a straightforward set of functions for the most
common tasks of reading/writing text and binary files.
 
=item *
 
L<Path::Tiny> - Lightweight and comprehensive file handling, including simple
methods for reading, writing, and editing text and binary files.
 
=item *
 
L<Mojo::File> - Similar to Path::Tiny for the L<Mojo> toolkit, works in bytes
unless given an encoding.
 
=back
 
=head1 AUTHOR
 
Steven Vertigan, <F<steven@vertigan.au>>

=head1 ACKNOWLEDGEMENTS

Vertigan::File would not exist without the contributions of the following folk.
Some are the coding giants whose shoulder I stand on and others are the gurus
who took the time to tolerate, even answer my questions.
 
=over
 
=item *

Ikegami
 
=item *
 
Larry Wall, The PerlPort Team, and a host of others too numerous to mention.

=item *

L<Claude|https://claude.ai/>

=back

=head1 VERSION

Version 0.0.7

=head1 COPYRIGHT & LICENSE
 
Copyright (c) 2023 Steven Vertigan. All rights reserved.
 
This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.
=cut

# vim: ts=2 sts=2 sw=2 noet:
