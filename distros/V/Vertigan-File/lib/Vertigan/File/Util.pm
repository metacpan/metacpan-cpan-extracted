=head1 NAME

Vertigan::File::Util - Directory, path and file utilities 

=head1 VERSION

Version 0.0.7

=head1 SYNOPSIS

  use Vertigan::File::Util qw(:all);

  make_dir('/data/reports/2026', { mode => 0750 });
  my @txt  = get_dir('/data/reports', { files => '*.txt', paths => 'full' });
  my $real = check_path($path, root => '/data', file => 1)
    or die "not below /data\n";
  my ($dir, $name, $ext) = filename_parts($real);

=head1 DESCRIPTION

Functions that deal with directories, paths and whole files, where
L<Vertigan::File> deals with what is in them. They were part of that module,
which no longer exports them: import them from here.

L</make_dir> and L</tmpdir> follow the C<dirmode> set with
L<Vertigan::File/file_default>. L<Vertigan::File/clear_file>,
L<Vertigan::File/move_file>, L<Vertigan::File/safe_cat> and
L<Vertigan::File/tmpfile> keep track of files that module has open, and are
imported from it.

=head1 EXPORTS

  use Vertigan::File::Util qw(get_dir make_dir);
  use Vertigan::File::Util qw(:all);          # everything below
  use Vertigan::File::Util qw(:all :fatal);   # croak on failure

Nothing is exported by default. C<:util> and C<:utils> are the same as
C<:all>. C<:fatal>, added to any import list, makes L</make_dir>,
L</remove_dir>, L</deltree>, L</copy_file>, L</touch_file> and L</tmpdir>,
where imported in it, croak at the caller's line with the reason instead of
reporting an error and returning false (see
L<Vertigan::Logging/fatal_import>). The others answer a question, and their
false result is an answer.

=head1 FUNCTIONS

=cut

package Vertigan::File::Util;
use v5.16;
use warnings;
use Carp qw(croak);
use Exporter ();
use File::Spec;
use Sys::Hostname;
use Time::HiRes qw(gettimeofday);
use Vertigan::Logging qw(error);
use Vertigan::String qw(lckeys keycut);
use Vertigan::File ();   # which loads this module when it is first needed, and not before

our $VERSION     = '0.0.7';
our @EXPORT      = ();
our @EXPORT_OK   = qw(make_dir remove_dir deltree copy_file touch_file check_path clean_path
	get_dir get_mode filename_parts dir_sep pwd unique_name tmpdir);
our %EXPORT_TAGS = (map { $_ => [ @EXPORT_OK ] } qw(all util utils));
{ no warnings 'once'; *import = Vertigan::Logging::fatal_import(qw(make_dir remove_dir deltree copy_file touch_file tmpdir)); }

# Vertigan::File calls these functions, and passes on calls to them by its own
# name, so the two are one unit
# for Carp: an error or a croak reports the line of the program that called them
our @CARP_NOT = qw(Vertigan::File);

my $Default = Vertigan::File::_defaults();   # the live settings, so file_default applies here too

=head2 make_dir

  make_dir($path);                      # Create a directory
  make_dir($path1, $path2);             # Create multiple directories
  make_dir($path, { mode => 0755 });    # Exactly 0755, whatever the umask
  make_dir($path, { chmod => '0750' }); # The same, for 0750
  make_dir($path, { owner => 'www',     # Create with owner and group
                    group => 'www' });

Creates one or more directories, including any intermediate parent
directories that do not yet exist, using C<File::Path::make_path>. The
C<mode>, C<owner>, C<user>, C<uid>, C<group> and C<verbose> options are
passed on to it. C<chmod> sets an exact mode, whatever the umask, on every
directory this call created (existing ones are left alone); it is applied
by the module, so it works with every version of File::Path. Without
C<chmod>, the C<mode> (default 0755, see L<Vertigan::File/file_default>) is applied
exactly in the same way.

Returns 1 on success. Otherwise a single error is reported listing each
path that couldn't be created and why, and it returns undef.

=cut

sub make_dir {
my ($err,%mparg);
my %opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my @mp = qw (mode chmod verbose owner user uid group);
for (@mp) { if (defined $opts{$_}) { $mparg{$_} = $opts{$_}; } }
if (defined $mparg{'mode'}) { $mparg{'mode'} = Vertigan::File::oct_mode($mparg{'mode'}); }
else { $mparg{'mode'} = Vertigan::File::oct_mode($Default->{'dirmode'}); }
if (defined $mparg{'chmod'}) {
	$mparg{'chmod'} = Vertigan::File::oct_mode($mparg{'chmod'});
	# Created with the final permissions (the umask can only narrow them), so
	# a directory is never briefly more open than asked for
	$mparg{'mode'} = $mparg{'chmod'} unless (defined $opts{'mode'});
}
else { $mparg{'chmod'} = $mparg{'mode'}; }
# chmod is applied here rather than by File::Path, whose chmod option only
# exists from version 2.11 and is silently ignored by older Perls' copies.
# Like File::Path's, it applies to exactly the directories that were created.
my $chmod = delete $mparg{'chmod'};
$mparg{'error'} = \$err;
require File::Path;
my @made = File::Path::make_path(@_, \%mparg);
if ($err && @$err) {
	# One line, so the reported location follows the message
	my @why = map { my ($file, $message) = %$_; ($file eq '') ? $message : "$file: $message" } @$err;
	error("" . join('; ', @why));
	return undef;
}
for my $d (@made) {
	next if (((stat $d)[2] & 07777) == $chmod);
	unless (chmod $chmod, $d) { error "can't chmod $d: $!"; return undef; }
}
return 1;
}

=head2 remove_dir

  remove_dir($path);                    # Remove directory (safe mode)
  remove_dir($path1, $path2);           # Remove multiple directories
  remove_dir($path, { force => 1 });    # Remove without safe mode
  remove_dir($path, { keep_root => 1 }); # Empty it but keep $path itself

Removes one or more directories and everything in them, using
C<File::Path::remove_tree>. By default this works in safe mode, which never
changes permissions: anything that can't be deleted as it stands (such as
the contents of a read-only directory) is left in place and reported. Pass
C<{ force =E<gt> 1 }> to let it make read-only files and directories
writable so they can be deleted; that only works where you're allowed to
change their permissions.

C<keep_root>, C<verbose> and C<result> are passed on to
C<File::Path::remove_tree>; any other options are ignored, so an options
hash shared with other calls can be passed as is.

Returns 1 if everything was removed. Otherwise a single error is reported
listing each path that couldn't be removed and why, and it returns undef.

=cut

sub remove_dir {
my $err;
my $args = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
$args //= {};   # always a hash, so it can be passed on to the functions called below
# Only the options remove_tree knows are passed on, so an options hash shared
# with other calls doesn't make File::Path warn about the rest
my %rt = map { exists $args->{$_} ? ($_ => $args->{$_}) : () } qw(verbose keep_root result);
$rt{'safe'} = ($args->{'force'}) ? 0 : 1;
$rt{'error'} = \$err;
require File::Path;
File::Path::remove_tree(@_, \%rt);
if ($err && @$err) {
	# One line, so the reported location follows the message
	my @why = map { my ($file, $message) = %$_; ($file eq '') ? $message : "$file: $message" } @$err;
	error("" . join('; ', @why));
	return undef;
}
return 1;
}

=head2 deltree

  deltree(@olddirs);  # Recursively delete all directories in @olddirs

An alias for L</remove_dir>, which returns 1 if everything was removed and
otherwise reports the failures at error level and returns undef.

=cut

sub deltree {
	goto &remove_dir;
}

=head2 copy_file

  copy_file('file1.txt','file2.txt');

Use L<File::Copy> to copy a file in a platform independent manner. Returns 1
on success. If the copy fails an error is reported with the reason and it
returns undef. Leaving out either name croaks.

=cut

sub copy_file {
my $opts = (ref $_[-1] eq 'HASH') ? pop : undef;   # a shared options hash is accepted and ignored
unless (@_ >= 2 && defined $_[0] && defined $_[1]) { croak "copy_file: please supply the name to copy and the name to copy it to"; }
require File::Copy;
unless (File::Copy::copy(@_)) {
	error "can't copy $_[0] to $_[1]: $!";
	return undef;
}
return 1;
}

=head2 touch_file

  touch_file($file);                    # Touch a single file
  touch_file($file1, $file2, $file3);   # Touch multiple files

Updates the modification timestamp of each file to the current time. If
a file does not exist it is created, along with any missing parent
directories. Accepts a list of filenames; processes each in turn.

Returns 1 if every file was touched. Otherwise an error is reported for each
one that couldn't be, the others are still touched, and it returns undef.

=cut

sub touch_file {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
$opts //= {};
my $ok = 1;
for my $file (@_) {
	if (-e $file) {
		utime(undef, undef, $file) or do { error "couldn't touch $file: $!"; $ok = 0; };
	} else {
		my ($dir,$fil,$ext) = filename_parts($file);
		# The directory is made with dirmode, never the file's mode (a file mode
		# such as 0600 would make a directory its owner can't enter).
		if (length $dir && ! -d $dir) { my %d = %{$opts}; delete @d{qw(mode chmod)}; unless (make_dir($dir,\%d)) { $ok = 0; next; } }   # make_dir has reported why
		# Append mode creates the file without truncating it, so if another
		# process creates and writes it in the moment since the -e check, its
		# content survives; the timestamp is then set as for an existing file
		my $han = Vertigan::File::open4write($file, { %{$opts}, access => 'append' });
		if ($han) {
			if (Vertigan::File::close_file($file)) {
				utime(undef, undef, $file) or do { error "couldn't touch $file: $!"; $ok = 0; };
			}
			else { $ok = 0; }   # close_file has reported why
		}
		else { $ok = 0; }   # open4write has reported why
	}
}
return $ok ? 1 : undef;
}

=head2 filename_parts

	my ($dir,$file,$ext) = filename_parts($path);

This uses splitpath from L<File::Spec> but the trailing directory separator is
removed from the base and the volume (if present) is prepended. Thus 
C<C:\Windows\file.txt> will return C<C:\Windows>, C<file> and C<txt> and 
"/home/bobo/file.txt" will return '/home/bobo', 'file' and 'txt' respectively.
The format must match the system your script is running under as using
"C:\Windows\file.txt" under linux will return '', 'C:\Windows\file.txt' and ''.

  my ($dir,$file,$ext,$version) = filename_parts('DISK$USER:[JOHN]FILE.TXT;3');

On VMS a file spec is split by VMS's own rules and a fourth value is returned,
the version number (undef if there is none). The directory keeps its closing
bracket, so the example gives C<DISK$USER:[JOHN]>, C<FILE>, C<TXT> and C<3>;
the type follows the last dot not escaped with C<^>, so C<README.> has an
empty type. On other systems nothing changes and three values are returned.

=cut

sub filename_parts {
my $fname = shift;
my ($volume,$dir,$file) = File::Spec->splitpath( $fname );
if ($^O eq 'VMS') {
	# A VMS spec is DEVICE:[DIR.SUB]NAME.TYPE;VERSION. The closing ] (or >)
	# is part of the directory, not a separator to remove; the version comes
	# off the end; and the type follows the last dot not escaped with ^, so
	# NAME. has an empty type
	my $version = ($file =~ s/;([-+]?\d*)\z//) ? $1 : undef;
	return ($volume . $dir, undef, undef, $version) if ($file eq '');   # no file part, as elsewhere
	my ($atom,$ext) = ($file =~ /\A(.*)(?<!\^)\.([^.]*)\z/s) ? ($1, $2) : ($file, undef);
	return ($volume . $dir, $atom, $ext, $version);
}
if (length($dir) > 1) { chop $dir; }
unless ($volume eq '') { $dir = $volume . $dir; }
my ($atom,$ext) = split(/\.([^\.]+)$/, $file);
return($dir,$atom,$ext);
}

=head2 dir_sep

  my $sep = dir_sep;
  if ($sep eq '\') { say 'probably windows'; }
  else { say 'probably unix'; }

Returns the file separator for the current operating system. On Windows this is
\ on nearly everything else it is /. It cannot fail.

=cut

sub dir_sep {
state $sep = File::Spec->catfile('', '');
return $sep;
}

=head2 pwd

  use Vertigan::File::Util qw(:all);
  my $dir = pwd();                      # Get current working directory
  my $dir = pwd('origin');              # Get script's home directory
  pwd();                                # Print current working directory

Returns the current working directory via C<Cwd::getcwd>, or the directory
containing the running script via C<FindBin> when called with C<'origin'>.
If called in void context, prints the result instead of returning it. If the
directory can't be determined (the current directory has been removed, say) an
error is reported with the reason and it returns undef.

=cut

sub pwd {
my $op = shift;
my $dir;
if (($op // '') eq 'origin') {
	require FindBin;
	$dir = FindBin::again();
} else {
	require Cwd;
	$dir = Cwd::getcwd();   # same answer as cwd(), without running /bin/pwd
}
unless (defined $dir) { error "can't determine the directory: $!"; return undef; }
$dir = _fname($dir);
if (defined wantarray) { return $dir; }
else { say $dir; }
}

=head2 check_path

  use Vertigan::File::Util qw(:all);
	my $fullpath = check_path($path); # Return canonical path of $path
	if (check_path($path,root=>'/home')) { say "$path is below /home"; }
	if (check_path($path,mode=>'4755'))  { say "$path is suid executable"; }
	if (check_path($path,mode=>'644'))   { say "$path has mode 0644 exactly"; }
	if (check_path($path,read=>1))       { say "$path is readable"; }
	if (check_path($path,write=>1))      { say "$path is writeable"; }
	if (check_path($path,exec=>1))       { say "$path is executable"; }
	if (check_path($path,file=>1))       { say "$path is a file"; }
	if (check_path($path,dir=>1))        { say "$path is a directory"; }
	if (check_path($path,symlink=>1))    { say "$path is a symlink"; }
	if (check_path($path,text=>1))       { say "$path is a text file"; }
	if (check_path($path,binary=>1))     { say "$path is a binary file"; }
	if (check_path($path,empty=>1))      { say "$path has 0 bytes"; }
	if (check_path($path,nonzero=>1))    { say "$path is not empty"; }
	if (check_path($path,size=>'>1000')) { say "$path is over 1000 bytes"; }
	if (check_path($path,mine=>1))       { say "$path is owned by me"; }
	if (check_path($path,owner=>'www'))  { say "$path is owned by user 'www'"; }
	if (check_path($path,setuid=>1))     { say "$path is setuid"; }
	if (check_path($path,setgid=>1))     { say "$path is setgid"; }
	if (check_path($path,sticky=>1))     { say "$path has sticky bit set"; }
	if (check_path($path,symlink=>0))    { say "$path is not a symlink"; }
	# You can combine multiple tests in one call
	system($path) unless (! check_path($path,root=>'/bin',exec=>1,mine=>1));

Will call C<Cwd::abs_path> on the given path and return the canonical path if it
exists or undef if it doesn't. This means it resolves symlinks and ../..
particles to the actual path. Will also take one or more tests to run and
return 0 if any of them fail and the canonical path if everything passes.
If the path doesn't exist, returns undef; that is an answer, not an error, and
nothing is reported. Calling it with no path at all croaks, as does a
misspelt test or a bad C<root>.

C<size> takes an optional leading comparison operator (C<E<gt>>, C<E<lt>>,
C<E<gt>=>, C<E<lt>=>, C<=>) followed by a byte count; with no operator an
exact match is required. C<owner> takes either a username or a numeric uid.
C<root> passes when the path is the root directory or anywhere below it, after
symlinks and C<..> are resolved, so it can't be escaped that way. The root must
name an existing directory: an empty or undefined root croaks, rather than
being taken to mean the current directory.

The yes/no tests (C<read>, C<write>, C<exec>, C<file>, C<dir>, C<symlink>,
C<empty>, C<nonzero>, C<mine>, C<setuid>, C<setgid>, C<sticky>, C<text>
and C<binary>) can be negated with a false value, so C<dir =E<gt> 0> means
"is not a directory".

A test name that isn't recognised croaks, even if the path doesn't exist, so
a misspelt test can never pass by accident.

=cut

sub check_path {
# Returns a single value, so failures return an explicit undef or 0 rather
# than an empty list: check_path() used inside a list or hash constructor
# must not shift the elements after it
my $dir = shift;
unless (defined $dir) { croak "check_path: please supply a path"; }
my %opt = (ref $_[0] eq 'HASH') ? lckeys shift : lckeys(@_);
require Cwd;
my @tests = keys %opt;
unless (@tests) { return (-e $dir) ? _fname(Cwd::abs_path($dir)) : undef; }
state $test = {
	read    => sub { my $dir = shift; return 0 unless (-r $dir); return 1; },
	write   => sub { my $dir = shift; return 0 unless (-w $dir); return 1; },
	exec    => sub { my $dir = shift; return 0 unless (-x $dir); return 1; },
	file    => sub { my $dir = shift; return 0 unless (-f $dir); return 1; },
	dir     => sub { my $dir = shift; return 0 unless (-d $dir); return 1; },
	symlink => sub { my $dir = shift; return 0 unless (-l $dir); return 1; },
	empty   => sub { my $dir = shift; return 0 unless (-z $dir); return 1; },
	nonzero => sub { my $dir = shift; return 0 unless (-s $dir); return 1; },
	mine    => sub { my $dir = shift; return 0 unless (-o $dir); return 1; },
	size => sub {
		my ($dir,%opt) = @_;
		my $spec = $opt{'size'};
		return 0 unless (defined $spec && $spec =~ /^(<=|>=|<|>|=)?\s*(\d+)$/);
		my ($op,$val) = ($1 || '=', $2);
		my $sz = (stat $dir)[7];
		if    ($op eq '>')  { return 0 unless ($sz >  $val); }
		elsif ($op eq '<')  { return 0 unless ($sz <  $val); }
		elsif ($op eq '>=') { return 0 unless ($sz >= $val); }
		elsif ($op eq '<=') { return 0 unless ($sz <= $val); }
		else                { return 0 unless ($sz == $val); }
		return 1;
	},
	owner => sub {
		my ($dir,%opt) = @_;
		my $want = $opt{'owner'};
		my $uid = (stat $dir)[4];
		if ($want =~ /^\d+$/) { return 0 unless ($uid == $want); }
		else {
			my $wantuid = (getpwnam($want))[2];
			return 0 unless (defined $wantuid && $uid == $wantuid);
		}
		return 1;
	},
	setuid  => sub { my $dir = shift; return 0 unless (-u $dir); return 1; },
	setgid  => sub { my $dir = shift; return 0 unless (-g $dir); return 1; },
	sticky  => sub { my $dir = shift; return 0 unless (-k $dir); return 1; },
	text    => sub { my $dir = shift; return 0 unless (-T $dir); return 1; },
	binary  => sub { my $dir = shift; return 0 unless (-B $dir); return 1; },
	root => sub {
		my ($dir,%opt) = @_;
		my $p = Cwd::abs_path($opt{'root'});
		return undef unless ($p); # root doesn't exist
		my $d = $opt{'_real'} // Cwd::abs_path($dir);
		my $sep = &dir_sep;
		$p =~ s/\Q$sep\E$//;   # strip any trailing separator so it isn't doubled below
		return 1 if ($d eq $p);   # the path IS the root
		return 0 unless (length($p) && $d =~ /^\Q$p\E\Q$sep\E/);
		return 1;
	},
	mode => sub {
		my ($dir,%opt) = @_;
		my $mode = (stat($dir))[2]; 
		if (length($opt{'mode'}) == 3) { $mode = sprintf "%03o", $mode & 07777; }
		else { $mode = sprintf "%04o", $mode & 07777; }
		return 0 unless ($mode eq $opt{'mode'});
		return 1;
	}
};
# Test names are checked before the path, so a misspelt test is reported
# (and fails) even when the path doesn't exist
for (@tests) {
	next if (exists $test->{$_});
	croak "check_path: undefined test '$_'";
}
# Cwd::abs_path(undef) is the current directory, so an unset root would
# silently mean "below wherever we're running", which is everywhere from /
if (exists $opt{'root'} && ! (defined $opt{'root'} && length $opt{'root'})) {
	croak "check_path: root must name a directory, not be empty or undef";
}
return undef unless (-e $dir);
# Resolve the path once, and use it both for the root test and for the return
# value, so a symlink that changes between two resolutions cannot make the test
# pass for one path while a different path is returned.
my $real = Cwd::abs_path($dir);
return undef unless (defined $real);
$opt{'_real'} = $real;
state $yesno = { map { $_ => 1 } qw(read write exec file dir symlink empty nonzero mine setuid setgid sticky text binary) };
for (@tests) {
	# A false value on a yes/no test means "must not": dir => 0 is "not a directory"
	if ($yesno->{$_} && ! $opt{$_}) { return 0 if ($test->{$_}->($dir,%opt)); }
	else { return 0 unless ($test->{$_}->($dir,%opt)); }
}
return _fname($real);
}

=head2 clean_path

  my $clean = clean_path('base/dir/../file');           # base/file
  my $win   = clean_path('C:\Docs\..\Videos');          # C:/Videos
  my $unc   = clean_path('\\\\server\share\..\folder'); 
  # //server/share/folder (can't recurse into //server/share)

Performs platform-agnostic lexical normalisation of path strings. It handles 
Unix-style layouts, Windows drive letters, and UNC network shares by resolving 
C<..>, C<.>, and duplicate slashes purely through text manipulation.

B<Note:> This function does B<not> access the filesystem. It does not verify 
if paths exist, check file permissions, or resolve directory symlinks. It
cannot fail, but an undefined path is a mistake and croaks.

B<Security Warning:> This is a universal string cleaner with no safety 
checking. It does B<not> prevent path traversal attacks on its own. For secure 
file operations, you B<must> pass the final concatenated path through 
L</check_path> using the C<root> option to explicitly verify 
that the resolved path resides within your trusted base directory.

=cut

sub clean_path {
	my ($path) = @_;
	croak 'clean_path: please supply a path' unless (defined $path);

	# 1. Standardise all backward slashes to forward slashes
	$path =~ s{\\}{/}g;

	# 2. Extract Windows/UNC volume prefix (e.g., "C:" or "//server/share")
	my $volume = '';
	if ($path =~ s{^([A-Za-z]:)}{}) {
		# Matches drive letters like C:
		$volume = $1;
	} elsif ($path =~ s{^//([^/]+/[^/]+)}{}) {
		# Matches UNC network shares like //server/share
		$volume = "//$1";
	}

	# 3. Check and preserve if the remaining path is absolute
	my $is_absolute = ($path =~ s{^\s*/+}{} ? 1 : 0);

	# 4. Tokenise and resolve the '..' segments using a stack
	my @parts = split m{/+}, $path;
	my @stack;

	foreach my $segment (@parts) {
		next if $segment eq '' || $segment eq '.';

		if ($segment eq '..') {
			if (@stack && $stack[-1] ne '..') {
				pop @stack;
			} elsif (!$is_absolute && $volume eq '') {
				# Only keep leading '..' if it is a truly relative local path
				push @stack, '..';
			}
		} else {
			push @stack, $segment;
		}
	}

	# 5. Rebuild the final string
	my $result = join('/', @stack);

	# If absolute or has a volume prefix, ensure it uses a leading slash divider
	if ($is_absolute || $volume ne '') {
		return "$volume/$result";
	}

	return $result eq '' ? '.' : $result;
}

=head2 get_dir

  my @files  = get_dir();                                      # list cwd
  my @files  = get_dir({files => '*.txt'});                    # glob filter in cwd
  my @paths  = get_dir('/var/log', {paths => 'full'});         # full paths
  my @abs    = get_dir($d, {paths => 'absolute', symlink => 1});# symlinks only, absolute paths
  my @match  = get_dir($d, {if => '^.*\.txt$'});               # regex include filter
  my @others = get_dir($d, {unless => '^.*\.txt$'});           # regex exclude filter
  my @dirs   = get_dir($d, {dir => 1});                        # subdirectories only
  my @big    = get_dir($d, {file => 1, size => '>1000'});      # files over 1 KB

Returns a list of entries from a directory. If no directory argument is
supplied it defaults to the current working directory; an undefined one
croaks. If the path is not a readable directory an error is reported and it
returns an empty list.

B<Arguments>

=over 4

=item C<$dir> (optional)

Path to the directory to list. Defaults to C<pwd()> when omitted.

=item C<%opts> (optional hash ref)

A hash reference of options. All of the path-test options accepted by
L</check_path> (C<file>, C<dir>, C<read>, C<write>, C<exec>, C<symlink>,
C<size>, C<owner>, etc.) may be used here and will be applied as filters:
only entries that pass every specified test are returned, and a false value
negates a yes/no test (C<dir =E<gt> 0> lists everything but directories).

The module's general options (C<nolock>, C<encoding>, C<tries> and so on)
are ignored, so an options hash shared with other calls can be passed as
is. The exceptions are C<dir>, C<mode> and C<owner>, which are general
options elsewhere but are always filters here, since C<get_dir> creates
nothing. Any other key is treated as a filter, so a misspelt one croaks
rather than returning an unfiltered list.

In addition, the following options are recognised:

=over 4

=item C<files =E<gt> $glob>

A shell-style glob pattern (C<*>, C<?>, C<[...]>) matched against the bare
filename. Only entries whose name matches the pattern are returned.

  files => '*.txt'      # text files only
  files => 'access_*'   # names beginning with "access_"

C<files> and C<if>/C<unless> can be combined; all filters must pass.

=item C<paths =E<gt> $mode>

Controls the form of the strings in the returned list.

  'relative'   # bare filename only (default)
  'full'       # directory prepended:  /var/log/syslog
  'absolute'   # as 'full', but $dir is first resolved to its real path
               # via check_path(), so symlinked parents are expanded

=item C<if =E<gt> $regex>

A regular expression. Only entries whose bare filename matches are returned.

  if => '^access'           # names starting with "access"
  if => '\.(pl|pm)$'        # Perl source files

=item C<unless =E<gt> $regex>

A regular expression. Entries whose bare filename matches are B<excluded>.

  unless => '\.bak$'        # skip backup files
  unless => '^\.?#'         # skip editor temp files

=back

=back

B<Return value>

A list of filenames or paths (depending on C<paths>) that satisfy all
supplied filters. On failure it reports the error and returns an empty list
(undef in scalar context), so C<if (my @files = get_dir($dir))> is false.
Dot and dot-dot entries are always excluded.

In character mode (see L<Vertigan::File/File names>) names that are valid UTF-8 come back
decoded, and the C<files>, C<if> and C<unless> patterns are matched against
the decoded names.

=cut

sub get_dir {
my %opt = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $dir = (@_) ? shift : pwd();
unless (defined $dir) { croak "get_dir: the directory is undefined; leave it out for the current directory"; }

my (@files,@back);
my $glob = keycut(\%opt,'files');
my $paths = keycut(\%opt,'paths','relative');
my $if = keycut(\%opt,'if');
my $unless = keycut(\%opt,'unless');
# defined and non-empty, so a filter of "0" is still a filter
my $have_glob = (defined $glob && length $glob);
my $have_if = (defined $if && length $if);
my $have_unless = (defined $unless && length $unless);
# Everything left that isn't one of the module's general options is a
# check_path filter. dir, mode and owner are general options elsewhere, but
# get_dir never creates anything or takes a target directory, so here they
# can only mean the check_path tests.
state $filter = {dir => 1, mode => 1, owner => 1};
my %tests = map { $_ => $opt{$_} } grep { $filter->{$_} || ! exists $Default->{$_} } keys %opt;
# One probe with a path that can't exist checks the filter names once: an
# unknown name croaks here, before anything is read.
check_path('', \%tests) if (%tests);
if ($have_glob) {
	# Translate a shell glob to a regex, keeping bracket classes intact so
	# [!a] (or [^a]) negates and [a-z] is a range, and quoting everything else.
	# The name is matched with \A..\z and /s below, so a name with a newline in
	# it cannot slip past a pattern such as *.txt.
	my @c = split //, $glob;
	my $re = '';
	for (my $i = 0; $i < @c; $i++) {
		my $ch = $c[$i];
		if ($ch eq '*') { $re .= '.*'; }
		elsif ($ch eq '?') { $re .= '.'; }
		elsif ($ch eq '[') {
			my $j = $i + 1;
			my $neg = '';
			if ($j < @c && ($c[$j] eq '!' || $c[$j] eq '^')) { $neg = '^'; $j++; }
			my $start = $j;
			$j++ if ($j < @c && $c[$j] eq ']');   # a ] right after the [ is a literal member
			$j++ while ($j < @c && $c[$j] ne ']');
			if ($j < @c) { $re .= '[' . $neg . join('', @c[$start .. $j - 1]) . ']'; $i = $j; }
			else { $re .= '\\['; }   # no closing ]: a literal [
		}
		else { $re .= quotemeta $ch; }
	}
	$glob = $re;
}
state $ds = dir_sep;
if (check_path($dir,dir=>1,read=>1)) {
	if ($paths eq 'absolute') { $dir = check_path($dir); }
	opendir(my $dh, $dir) or do { error "cannot open $dir: $!"; return; };
	@files = grep { !/^\.\.?$/ } readdir($dh);
	closedir($dh);
	#return @files unless (%opt or $paths ne 'absolute');
	my $globrgx;
	if ($have_glob) {
		$globrgx = eval { qr/\A$glob\z/s };
		unless ($globrgx) { (my $why = $@) =~ s/ at \S+ line \d+\.?\s*\z//; croak "get_dir: invalid 'files' glob pattern: $why"; }
	}
	my $ifrgx = ($have_if) ? qr/$if/ : undef;
	my $unrgx = ($have_unless) ? qr/$unless/ : undef;
	# In character mode the names are decoded (see _fname), and the paths that
	# are tested are built from the bytes, so each names its file whatever the
	# directory is called
	my $chars = Vertigan::String::unicode_mode();
	my $bdir = $dir;
	utf8::encode($bdir) if ($chars && utf8::is_utf8($bdir));
	for my $raw (@files) {
		my $valid = 1;
		my $name = _fname($raw);
		my $full_path = $bdir . $ds . $raw;
		if (defined $globrgx) { $valid = 0 unless ($name =~ $globrgx); }
		if (defined $ifrgx) { $valid = 0 unless ($name =~ $ifrgx); }
		if (defined $unrgx) { $valid = 0 if ($name =~ $unrgx); }
		my $file = ($paths eq 'relative') ? $name : $chars ? _fname($full_path) : $full_path;
		if (%tests && $valid) { $valid = 0 unless (check_path($full_path,\%tests)); }
		if ($valid) { push @back,$file; }
	}
	return @back;
} else {
	error "$dir is not a readable directory";
	return;
}
}

=head2 get_mode

	my $mode = get_mode($filename);

Returns the file mode permission of a unix file in numeric form (eg 4755).
If the path doesn't exist an error is reported and it returns undef.
Calling it with no path at all croaks.

=cut

sub get_mode {
my $path = shift;
unless (defined $path) { croak "get_mode: please supply a path"; }
if (-e $path) { return sprintf "%04o", (stat($path))[2] & 07777; }
else { error "$path doesn't exist"; return undef; }
}

=head2 unique_name

  my $uid  = unique_name();             # Generate a unique string
  my $file = unique_name('tmp_%X');     # Replace %X with unique string
  my $file = unique_name($tmpl, '%T');  # Replace custom marker with
                                        #   unique string

Generates a unique string in the maildir naming format,
C<seconds.MmicrosecondsRrandomPpidQcounter.host>, for example
C<1791301317.M028067Ra126f3P83Q1.myhost>. The microseconds are zero-padded,
and in the host part C</> and C<:> are written as C<\057> and C<\072>.
With no arguments returns the raw unique string. If a template is provided,
substitutes the marker (default C<%X>) with the unique string and returns
the result. A custom marker can be supplied as a second argument. It cannot
fail.

The names are unique, not secret: the time, pid and counter can be
guessed and the random part is only Perl's C<rand>. Use C<randchars> from
L<Vertigan::String> for anything that must not be guessable, such as a
session ID or a token.

=cut

sub unique_name {
my ($filename, $mod) = @_;
state $count = 1;
# Looked up once per process. The host part follows the maildir rules:
# '/' would split the path and ':' starts the flags of a name in cur/,
# so they are written as \057 and \072
state $host = do {
	my $h = eval { hostname() };
	$h = 'rand' . sprintf("%02x%02x%02x", rand(256), rand(256), rand(256)) unless (defined $h && length $h);
	$h =~ s{/}{\\057}g; $h =~ s{:}{\\072}g;
	$h;
};
# In list context gettimeofday gives exact seconds and microseconds; the
# microseconds are zero-padded so equal names mean equal times
my ($sec, $usec) = gettimeofday();
my $rstring = sprintf("%d.M%06dR%02x%02x%02xP%dQ%d.%s", $sec, $usec, rand(256), rand(256), rand(256), $$, $count++, $host);
if ($filename) { 
	$mod = '%X' unless (defined $mod);
	$filename =~ s/\Q$mod\E/$rstring/;
	return $filename;
} else { return $rstring; }
}

=head2 tmpdir

  my $dir = tmpdir();                        # $dir is $TMPDIR or /tmp
  my $dir = tmpdir('myprog');                # $dir is /tmp/myprog
  my $dir = tmpdir({prefer=>'mem'});         # $dir is /dev/shm
  my $dir = tmpdir({prefer=>'local'})        # $dir is $TMPDIR or $HOME
  my $dir = tmpdir('tmp',{prefer=>'local'}); # $dir is $HOME/tmp

  # Under Windows
  my $dir = tmpdir();                      # $dir is %TMP%
  my $dir = tmpdir('myprog');              # $dir is %TMP%\myprog
  my $dir = tmpdir({prefer=>'local'});     # $dir is %LOCALAPPDATA%

  exit 1 unless ($dir);   # tmpdir has already reported why

Searches a list of common locations for temporary storage and returns
the first one that is found to be a writeable directory. The C<prefer>
option changes which locations are tried first, but if they fail the
rest of the list is still searched. On unix-like systems the order is:

  (default)  $TMPDIR, /tmp, /var/tmp, /dev/shm, $HOME
  local      $TMPDIR, $HOME, /tmp, /var/tmp, /dev/shm
  mem        /dev/shm, $TMPDIR, /tmp, /var/tmp, $HOME

On Windows C<%TMP%>, C<%TEMP%>, C<%APPDATA%> and C<%LOCALAPPDATA%> are
tried (C<%LOCALAPPDATA%> first with C<prefer=E<gt>'local'>), followed by
F<c:\windows\temp> and F<c:\temp>. Environment variables that are unset,
empty or tainted are skipped.

If a sub directory is supplied it will be created and/or tested for
writeability under each location in turn. Failed attempts are not
reported as they happen; if every location fails, a single error is
reported listing why each one failed, and undef is returned.

=cut

sub tmpdir {
my $opts = (ref $_[-1] eq 'HASH') ? lckeys pop : ();
my $dir = shift;
my $sep = &dir_sep();
my @try;
my $prefer = $opts->{'prefer'} // '';
if ($sep eq "\\") {
	@try = ('c:\windows\temp','c:\temp');
	if ($prefer eq 'local') { unshift @try, $ENV{localappdata},$ENV{'TMP'},$ENV{'TEMP'},$ENV{appdata}; }
	else { unshift @try, $ENV{'TMP'},$ENV{'TEMP'},$ENV{appdata},$ENV{localappdata}; }
} else {
	my $home = $ENV{'HOME'};
	my $tmpenv = $ENV{'TMPDIR'};
	if    ($prefer eq 'local') { @try = ($tmpenv, $home, '/tmp', '/var/tmp', '/dev/shm'); }
	elsif ($prefer eq 'mem')   { @try = ('/dev/shm', $tmpenv, '/tmp', '/var/tmp', $home); }
	else                       { @try = ($tmpenv, '/tmp', '/var/tmp', '/dev/shm', $home); }
}
# Unset environment entries are dropped rather than becoming "/$dir" at the
# filesystem root, and tainted ones are skipped (as File::Spec->tmpdir does)
# because creating a directory from a tainted path dies under -T.
require Scalar::Util;
@try = grep { defined && length && ! Scalar::Util::tainted($_) } @try;
# Candidates are tried quietly: make_path collects its failures in $err
# instead of reporting them, so nothing is reported until every option has
# been exhausted, and then once, with the reason each candidate failed.
require File::Path;
my $dmode = Vertigan::File::oct_mode($Default->{'dirmode'});
my @why;
for (@try) {
	unless (-d $_ && -w _) { push @why, "$_: not a writeable directory"; next; }
	return _fname($_) unless ($dir);
	my $d = "$_$sep$dir";
	File::Path::make_path($d, { mode => $dmode, chmod => $dmode, error => \my $err });
	return _fname($d) if (-d $d && -w _);
	if ($err && @$err) { push @why, map { my ($f,$m) = %$_; ($f eq '' ? $d : $f) . ": $m" } @$err; }
	else { push @why, "$d: not a writeable directory"; }
}
error "can't find any writeable directories (" . join('; ', @why) . ")";
return undef;
}

sub END {
}

# Internal: a file name or path from the system as this module returns it: in
# character mode (Vertigan::String::unicode_mode) decoded if it is valid UTF-8,
# and otherwise as its bytes. Perl gives a decoded name back to the system
# as the same bytes, so either way it still names the same file.
sub _fname {
my $s = shift;
return $s unless (defined $s && Vertigan::String::unicode_mode() && ! utf8::is_utf8($s));
utf8::decode($s);
return $s;
}

1;		# Return valid for require and use statements
__END__

=head1 SEE ALSO

L<Vertigan::File>, L<Vertigan::Logging>, L<File::Path>, L<File::Copy>, L<Cwd>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2023 Steven Vertigan. All rights reserved.

This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.

=head1 AUTHOR

Steven Vertigan, <F<steven@vertigan.au>>

=cut

# vim: ts=2 sts=2 sw=2 noet:
