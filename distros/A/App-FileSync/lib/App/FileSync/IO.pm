package App::FileSync::IO;

# Filesystem primitives shared by the client, the server, the trash and the
# snapshots.  Each one used to be written out two to four times; keeping them
# here means a fix (such as O_EXCL temporaries) lands everywhere at once.

use App::FileSync::Platform;

use strict;
use warnings;
use autodie qw(:all);

use Digest::SHA ();
use Exporter qw(import);
use Errno ();
use Fcntl qw(O_RDONLY SEEK_END);
use File::Basename qw(dirname);
use File::Copy ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use IO::Handle ();
use Readonly;
use Sub::Private { mode => 'enforce' };
use Time::HiRes ();

use App::FileSync::Constants qw($MODE_MASK $TEMP_PREFIX $STAT_MODE $STAT_MTIME $SHA_BITS);
use App::FileSync::I18N qw(throw message os_error strip_location);

use version; our $VERSION = version->declare('0.004.1');

our @EXPORT_OK = qw(
	read_text open_file temp_file write_atomic install_file clear_target
	set_mtime sha256_file list_dir copy_preserving append_line ensure_dir
	defer_dir_syncs
);

# File::Temp wants at least four X's; ten keep collisions out of reach even
# with thousands of uploads in one directory.
Readonly::Scalar my $TEMP_TEMPLATE => $TEMP_PREFIX . ('X' x 10);

# Catalogue key for each open mode, so the error names what was attempted.
Readonly my %OPEN_KEY => (
	'<'  => 'io.read',
	'>'  => 'io.write',
	'>>' => 'io.append',
);

# A mode open_file accepts: one of those, optionally followed by I/O layers
# such as ":raw".  Pipes ("-|", "|-") and read-write ("+<") are refused.
Readonly my $MODE => qr/\A(>>|<|>)((?::[A-Za-z0-9_]+(?:\([A-Za-z0-9_-]*\))?)*)\z/;

# The permission bits a new file would get from open() under the current
# umask.  File::Temp creates 0600 files, which would otherwise leak into the
# master and every replica.
Readonly::Scalar my $CREATE_MODE => oct('666');

# Windows has no POSIX permission bits worth setting.
Readonly::Scalar my $HAS_MODES => $^O ne 'MSWin32';

# Windows cannot open a directory to flush it; its file system orders the
# metadata itself.
Readonly::Scalar my $CAN_SYNC_DIRS => $^O ne 'MSWin32';

# How install_file reopens a closed temporary file to flush it: POSIX
# flushes through any descriptor, even a read-only one (so a 0400 umask
# still works), while Windows needs write access.
Readonly::Scalar my $SYNC_OPEN => $^O eq 'MSWin32' ? '+<' : '<';

# The directory sets of the open defer_dir_syncs batches.  install_file and
# ensure_dir add to every open one, so each batch's flush covers whatever was
# installed while it was open, even when two overlap in one process.
my @BATCHES;

# The errors that mean "this file system or OS cannot flush", not "the flush
# failed": the data is then as safe as the platform makes it.
Readonly my @CANNOT_SYNC => qw(EINVAL ENOSYS ENOTSUP EOPNOTSUPP);

=encoding utf8

=head1 NAME

App::FileSync::IO - filesystem primitives for App::FileSync

=head1 SYNOPSIS

	use App::FileSync::IO qw(write_atomic read_text sha256_file);

	write_atomic('/srv/filesync/.filesync/repos/docs/master.json', $json);
	my $text = read_text($path);

=head1 DESCRIPTION

Every function raises a catalogued error (see L<App::FileSync::I18N>) that
names the path and carries the operating system's reason.

=head1 FUNCTIONS

=head2 open_file

Purpose: open a file in binary mode.

Args: C<$path>, C<$mode> (C<< < >>, C<< > >> or C<<< >> >>>, optionally followed by
I/O layers such as C<:raw>).  Any other mode, such as a pipe (C<-|>) or
read-write (C<< +< >>), is refused rather than passed to C<open>, so a path can
never be run as a command.

Returns: the filehandle.

Side Effects: creates or truncates the file for C<< > >>, creates it for
C<<< >> >>>.

Usage:

	my $fh = open_file($path, '<');

=head3 EXAMPLE

	my $out = open_file('/tmp/report.bin', '>');
	print {$out} $bytes;
	close $out;

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'path', type => 'string', min => 1 },
		{ name => 'mode', type => 'string', matches => qr/\A(?:>>|<|>)(?::\w+(?:\([\w-]*\))?)*\z/ },
	]

=head4 OUTPUT

	{ type => 'handle' }

=head3 MESSAGES

	Key        Meaning                          Resolution
	io.read    the file cannot be opened        check it exists and is readable
	io.write   the file cannot be created       check the directory is writable
	io.append  the file cannot be appended to   check permissions and free space
	io.read    the mode is not one of the above (the reason is io.bad_mode)

=head3 FORMAL SPECIFICATION

	open_file : PATH × MODE ↛ HANDLE
	pre  base(mode) ∈ {<, >, >>} ∧ (base(mode) = < ⇒ path ∈ dom FS)
	base(mode) ∉ {<, >, >>} ⇒ raises io.read (io.bad_mode)
	post mode = > ⇒ FS'(path) = ⟨⟩

=cut

sub open_file {
	my ($path, $mode) = @_;
	local $@;	# its evals must not clear the caller's $@

	# Only the documented modes: a pipe mode such as "-|" would run $path as
	# a shell command, and "+<" would open the file for writing.
	my ($base) = defined $mode ? $mode =~ $MODE : ();
	throw('io.read', { path => $path, error => message('io.bad_mode', { mode => $mode // '' }) })
		unless defined $base;

	my $fh;
	unless (eval { open $fh, $mode, $path; 1 }) {
		throw($OPEN_KEY{$base}, { path => $path, error => os_error($@) });
	}
	binmode $fh;

	return $fh;
}

=head2 read_text

Purpose: read a whole file as bytes.

Args: C<$path>.

Returns: the contents (an empty string for an empty file).

Side Effects: none.

Usage:

	my $json = read_text($config_path);

=head3 EXAMPLE

	my $marker = read_text("$root/.filesync-root");

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'path', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'string' }

=head3 MESSAGES

	Key       Meaning                     Resolution
	io.read   the file cannot be opened   check it exists and is readable
	io.read   the path is a directory     pass a file

=head3 FORMAL SPECIFICATION

	read_text : PATH ↛ seq BYTE
	pre  path ∈ dom FS
	post result = FS(path)

=cut

sub read_text {
	my ($path) = @_;
	local $@;	# its evals must not clear the caller's $@

	my $fh = open_file($path, '<');
	my $text = do { local $/; <$fh> };
	# A directory opens for reading on Unix, and the read fails.  Slurping
	# gives '' for an empty file, so undef is that read error: check it
	# here, because close reports it (through autodie) only from Perl 5.38.
	my $read_error = defined $text ? undef : os_error();
	eval { close $fh; 1 } or throw('io.read', { path => $path, error => os_error($@) });
	throw('io.read', { path => $path, error => $read_error }) if defined $read_error;

	return $text;
}

=head2 temp_file

Purpose: create a temporary file beside its final location.

Args: C<$directory>; created if missing.

Returns: an arrayref C<[ $filehandle, $path ]>.

Side Effects: creates the file exclusively (C<O_EXCL>), so a planted file or
symlink of the same name cannot be written through.  Its permissions are those
an ordinary C<open> would give under the current umask.  The name starts with
C<.filesync-tmp->, which the scanner ignores and stale-temp cleanup removes.

Usage:

	my ($fh, $temp) = @{ temp_file($directory) };

=head3 EXAMPLE

	my ($fh, $temp) = @{ temp_file('/home/foo/Documents/notes') };
	print {$fh} $bytes;
	close $fh;
	install_file($temp, '/home/foo/Documents/notes/plan.txt');

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'directory', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'arrayref', min => 2, max => 2 }

=head3 MESSAGES

	Key          Meaning                                  Resolution
	io.mkdir     the directory cannot be created          check permissions
	io.temp      no temporary file can be made there      check permissions and free space

=head3 FORMAL SPECIFICATION

	ΔFS
	dir? : PATH ; t! : PATH
	t! ∉ dom FS ∧ dirname(t!) = dir? ∧ FS' = FS ∪ {t! ↦ ⟨⟩}

=cut

sub temp_file {
	my ($directory) = @_;
	local $@;	# its evals must not clear the caller's $@

	ensure_dir($directory);

	my ($fh, $path);
	eval {
		($fh, $path) = File::Temp::tempfile($TEMP_TEMPLATE, DIR => $directory, UNLINK => 0);
		1;
	} or throw('io.temp', { path => $directory, error => os_error($@) });

	binmode $fh;
	chmod($CREATE_MODE & ~umask, $path) if $HAS_MODES;

	return [ $fh, $path ];
}

=head2 write_atomic

Purpose: replace a file's contents so readers see the old or the new version,
never a mixture.

Args: C<$path>, C<$data> (bytes).

Returns: 1.

Side Effects: creates missing parent directories; writes a temporary file in
the same directory, flushes it to the disk, renames it over C<$path> and
flushes the directory, so after a power cut C<$path> holds the old or the new
version, never an empty or torn file.  The temporary file is removed if any
step fails.

Usage:

	write_atomic($path, json_encode($config) . "\n");

=head3 EXAMPLE

	write_atomic('/tmp/state.json', qq({"ok":1}\n));

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'path', type => 'string', min => 1 },
		{ name => 'data', type => 'string' },
	]

=head4 OUTPUT

	{ type => 'integer', min => 1, max => 1 }

=head3 MESSAGES

	Key        Meaning                                Resolution
	io.temp    no temporary file can be created       check permissions and space
	io.write   writing or closing the file failed     check free space
	io.sync    the disk refused to flush the file     check the disk
	io.rename  the new file cannot replace the old    check permissions

=head3 FORMAL SPECIFICATION

	ΔFS
	path? : PATH ; data? : seq BYTE
	FS'(path?) = data? ∧ Disk'(path?) = data?
	∀ t : dom FS' \ dom FS • ¬ prefix(TEMP, basename t)

=cut

sub write_atomic {
	my ($path, $data) = @_;
	local $@;	# its evals must not clear the caller's $@

	my ($fh, $temp) = @{ temp_file(dirname($path)) };

	# print and flush are outside autodie's reach, so their failure is
	# checked here.  Perl's buffer must reach the OS before fsync can send it
	# on to the disk.
	my $written = print {$fh} $data;
	$written &&= $fh->flush();
	my $synced  = $written && eval { _sync_handle($fh, $temp); 1 };
	my $sync_error = $@;
	my $closed  = eval { close $fh; 1 };
	unless ($written && $closed) {
		my $error = os_error($@);
		_discard($temp);
		throw('io.write', { path => $temp, error => $error });
	}
	unless ($synced) {
		_discard($temp);
		die $sync_error;	## no critic (ErrorHandling::RequireCarping) -- rethrow unchanged
	}

	_rename_or_discard($temp, $path);
	_sync_dir(dirname($path));
	return 1;
}

=head2 install_file

Purpose: move a verified temporary file into place.

Args: C<$temp>, C<$target>, optional C<$mtime> (epoch, may be fractional) and
C<$mode> (permission bits).

Returns: C<$target>.

Side Effects: flushes C<$temp>'s data to the disk, sets its mode (not on
Windows) and mtime, removes whatever is at C<$target> (a file, a symlink or an
empty directory), renames, then flushes the directory.  So once it returns,
C<$target> survives a power cut, and a record written after it (a client's
base) never describes data the disk does not hold.  While a
L</defer_dir_syncs> batch is open the directory is flushed by the batch
instead.  C<$temp> is removed if any step before the rename fails, and the
error is raised unchanged.

Usage:

	install_file($temp, $abs, $mtime, $mode);

=head3 EXAMPLE

	my ($fh, $temp) = @{ temp_file($dir) };
	print {$fh} $content;
	close $fh;
	install_file($temp, "$dir/report.txt", 1_700_000_000, oct(644));

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'temp',   type => 'string', min => 1 },
		{ name => 'target', type => 'string', min => 1 },
		{ name => 'mtime',  type => 'number', optional => 1 },
		{ name => 'mode',   type => 'integer', optional => 1, min => 0 },
	]

=head4 OUTPUT

	{ type => 'string', min => 1 }

=head3 MESSAGES

	Key                Meaning                                     Resolution
	io.read            the temporary file cannot be reopened       check permissions
	io.sync            the disk refused to flush the file          check the disk
	io.remove          the old file cannot be removed              check permissions
	io.replace_dir     a non-empty directory is in the way         move it aside
	io.rename          the new file cannot be moved into place     check permissions

=head3 FORMAL SPECIFICATION

	ΔFS
	temp?, target? : PATH
	pre  temp? ∈ dom FS
	post FS'(target?) = FS(temp?) ∧ temp? ∉ dom FS' ∧ Disk'(target?) = FS(temp?)
	failure ⇒ temp? ∉ dom FS'

=cut

sub install_file {
	my ($temp, $target, $mtime, $mode) = @_;

	local $@;	# its eval must not clear the caller's $@

	# The caller hands the temporary file over, so a failure at any step
	# removes it: left behind, it would sit in the tree until the stale-temp
	# sweep.
	my $ready = eval {
		# Before the chmod, which may make it read-only.  The caller wrote
		# and closed it; fsync reaches the data through a fresh descriptor.
		my $fh = _open_for_sync($temp);
		_sync_handle($fh, $temp);
		close $fh;
		chmod($mode & $MODE_MASK, $temp) if defined $mode && $HAS_MODES;
		set_mtime($temp, $mtime);
		clear_target($target);
		1;
	};
	unless ($ready) {
		my $error = $@;
		_discard($temp);
		die $error;	## no critic (ErrorHandling::RequireCarping) -- rethrow unchanged
	}
	_rename_or_discard($temp, $target);
	_sync_dir_soon(dirname($target));

	return $target;
}

=head2 defer_dir_syncs

Purpose: flush directories once per session instead of once per file.

Args: none.

Returns: a batch object.  Until its C<flush> method is called (or it goes out
of scope), L</install_file> and L</ensure_dir> record the directories they
change instead of flushing each at once; C<flush> then flushes each recorded
directory once, and ends the batch.  The files themselves are still flushed
before each rename, so a name never points at data the disk does not hold.
L</write_atomic> always flushes at once: it writes the records that must come
after a batch's flush.

Side Effects: none until C<flush>, which flushes directories to the disk.  A
batch dropped without C<flush> (a failed session) flushes nothing: nothing
records its files as synced, and the next session plans from the tree.

Usage:

	my $batch = defer_dir_syncs();
	install_file($_->{temp}, $_->{target}) for @files;
	$batch->flush();		# before writing what records them
	write_atomic($base_path, $base);

=head3 EXAMPLE

	my $batch = App::FileSync::IO::defer_dir_syncs();
	for my $n (1 .. 3) {
		my ($fh, $temp) = @{ temp_file('/tmp/demo') };
		print {$fh} "file $n\n";
		close $fh;
		install_file($temp, "/tmp/demo/$n.txt");
	}
	$batch->flush();	# one flush of /tmp/demo, not three

=head3 API SPECIFICATION

=head4 INPUT

	[]

=head4 OUTPUT

	{ type => 'object', can => ['flush'] }

=head3 MESSAGES

C<flush> raises:

	Key        Meaning                                  Resolution
	io.sync    the disk refused to flush a directory    check the disk

=head3 FORMAL SPECIFICATION

	ΔBatches
	b! : BATCH
	Batches' = Batches ∪ {b! ↦ ∅}
	flush(b) ⇒ ∀ d : Batches(b) • kind_Disk'(d) = kind(d) ∧ Batches' = Batches \ {b}

=cut

sub defer_dir_syncs {
	my $dirs = {};
	push @BATCHES, $dirs;
	return bless { dirs => $dirs }, 'App::FileSync::IO::DirBatch';
}

=head2 clear_target

Purpose: make room for a file at C<$path>.

Args: C<$path>.

Returns: 1.

Side Effects: removes a symlink or file at C<$path>, or an empty directory.
A non-empty directory is never removed.

Usage:

	clear_target($abs);

=head3 EXAMPLE

	clear_target('/tmp/old-copy.txt');

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'path', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'integer', min => 1, max => 1 }

=head3 MESSAGES

	Key              Meaning                              Resolution
	io.remove        the file or symlink cannot go        check permissions
	io.replace_dir   a non-empty directory is in the way  move it aside

=head3 FORMAL SPECIFICATION

	ΔFS
	path? : PATH
	path? ∈ dom FS ∧ (kind path? ≠ dir ∨ children path? = ∅) ⇒ path? ∉ dom FS'
	path? ∉ dom FS at the removal (removed by another process) ⇒ success

=cut

sub clear_target {
	my ($path) = @_;
	local $@;	# its evals must not clear the caller's $@

	# Another process may remove the target between the test and the removal:
	# it is then gone, which is all this was for.
	my $gone = sub { !-e $path && !-l $path };

	# Symlinks first: -d follows them, and a link to a directory must be
	# unlinked, not rmdir'ed.
	if (-l $path || (-e _ && !-d _)) {
		eval { unlink $path; 1 } or $gone->() or throw('io.remove', { path => $path, error => os_error($@) });
	} elsif (-d _) {
		eval { rmdir $path; 1 } or $gone->() or throw('io.replace_dir', { path => $path });
	}

	return 1;
}

=head2 set_mtime

Purpose: set a file's modification time, keeping sub-second precision where
the platform allows.

Args: C<$path>, C<$mtime> (epoch; C<undef> leaves the file alone).

Returns: 1.

Side Effects: changes the file's atime and mtime.  Where C<Time::HiRes::utime>
is unimplemented (some Windows builds) whole seconds are stored, which the
2-second comparison tolerance already allows for.

Usage:

	set_mtime($temp, 1_700_000_123.456);

=head3 EXAMPLE

	set_mtime('/tmp/a.txt', time - 3600);

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'path',  type => 'string', min => 1 },
		{ name => 'mtime', type => 'number', optional => 1 },
	]

=head4 OUTPUT

	{ type => 'integer', min => 1, max => 1 }

=head3 MESSAGES

	Key        Meaning                         Resolution
	io.utime   the timestamp cannot be set     check ownership of the file

=head3 FORMAL SPECIFICATION

	ΔFS
	path? : PATH ; m? : ℝ ∪ {⊥}
	m? = ⊥ ⇒ FS' = FS
	m? ≠ ⊥ ⇒ |mtime'(path?) − m?| < 1

=cut

sub set_mtime {
	my ($path, $mtime) = @_;
	local $@;	# its evals must not clear the caller's $@

	return 1 unless defined $mtime;

	# Time::HiRes::utime returns the number of files changed rather than
	# dying, so a missing or foreign file shows up as 0 with $! set.
	my $changed = eval { Time::HiRes::utime($mtime, $mtime, $path) };
	return 1 if $changed;
	throw('io.utime', { path => $path, error => os_error() }) if defined $changed;

	# Only the "unimplemented" croak is expected; anything else is a real
	# failure, reported with the reason Time::HiRes gave.
	my $error = $@;
	throw('io.utime', { path => $path, error => strip_location($error) })
		unless !ref $error && $error =~ /unimplemented/i;

	eval { utime(int($mtime), int($mtime), $path); 1 }
		or throw('io.utime', { path => $path, error => os_error($@) });
	return 1;
}

=head2 sha256_file

Purpose: hash a file's contents.

Args: C<$path>.

Returns: the lower-case hex SHA-256, or C<undef> when C<$path> is not a
readable regular file.

Side Effects: none.

Usage:

	my $hash = sha256_file($abs);

=head3 EXAMPLE

	print sha256_file('/etc/hostname'), "\n";

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'path', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'string', optional => 1, matches => qr/\A[0-9a-f]{64}\z/ }

=head3 MESSAGES

None; an unreadable file yields C<undef>.

=head3 FORMAL SPECIFICATION

	sha256_file : PATH ⇸ HEX64
	sha256_file(p) = sha256(FS(p))   if p ∈ dom FS ∧ kind p = file ∧ readable p

=cut

sub sha256_file {
	my ($path) = @_;
	local $@;	# its evals must not clear the caller's $@

	my $sha = Digest::SHA->new($SHA_BITS);
	my $ok = -f $path && eval { $sha->addfile($path, 'b'); 1 };

	return $ok ? $sha->hexdigest() : undef;
}

=head2 list_dir

Purpose: the entries of a directory.

Args: C<$directory>.

Returns: an arrayref of names, sorted, without C<.> and C<..>; C<undef> when
the directory cannot be read (C<$!> says why).

Side Effects: none.

Usage:

	my $names = list_dir($dir) or return 0;

=head3 EXAMPLE

	print "$_\n" for @{ list_dir('/tmp') || [] };

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'directory', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'arrayref', optional => 1 }

=head3 MESSAGES

None; an unreadable directory yields C<undef>.

=head3 FORMAL SPECIFICATION

	list_dir : PATH ⇸ seq NAME
	list_dir(d) = sort(children d \ {".", ".."})   if readable d

=cut

sub list_dir {
	my ($directory) = @_;

	# A missing or unreadable directory is an answer here, not an exception,
	# so autodie is switched off for this one call and $! is left for the
	# caller to report.
	my $dh;
	my $opened = do { no autodie qw(opendir); opendir($dh, $directory) };
	return undef unless $opened;	## no critic (Subroutines::ProhibitExplicitReturnUndef)

	my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir($dh);
	closedir $dh;

	return \@names;
}

=head2 copy_preserving

Purpose: copy one regular file, keeping its mode and mtime.

Args: C<$source>, C<$destination>, optional C<\@stat> of the source (saves a
second C<stat> when the caller already has one).

Returns: 1.

Side Effects: creates C<$destination>'s parent directories; overwrites
C<$destination>.

Usage:

	copy_preserving($from, $to, \@stat);

=head3 EXAMPLE

	copy_preserving('/srv/a.txt', '/backup/a.txt');

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'source',      type => 'string', min => 1 },
		{ name => 'destination', type => 'string', min => 1 },
		{ name => 'stat',        type => 'arrayref', optional => 1 },
	]

=head4 OUTPUT

	{ type => 'integer', min => 1, max => 1 }

=head3 MESSAGES

	Key       Meaning                      Resolution
	io.copy   the copy could not be made   check space and permissions

=head3 FORMAL SPECIFICATION

	ΔFS
	src?, dst? : PATH
	FS'(dst?) = FS(src?) ∧ mtime'(dst?) = mtime(src?) ∧ mode'(dst?) = mode(src?)

=cut

sub copy_preserving {
	my ($source, $destination, $stat) = @_;

	$stat = [ Time::HiRes::stat($source) ] unless ref($stat) eq 'ARRAY' && @{$stat};
	ensure_dir(dirname($destination));

	File::Copy::copy($source, $destination)
		or throw('io.copy', { from => $source, to => $destination, error => "$!" });

	chmod($stat->[$STAT_MODE] & $MODE_MASK, $destination) if $HAS_MODES;
	utime($stat->[$STAT_MTIME], $stat->[$STAT_MTIME], $destination);

	return 1;
}

=head2 append_line

Purpose: append one line to a log or journal.

Args: C<$path>, C<$line> (without a newline).

Returns: 1.

Side Effects: creates C<$path> and its directory if needed.  If the file ends
in a torn line from a killed run, a newline is written first so the new entry
is not glued to the fragment.

Usage:

	append_line($journal, json_encode($event));

=head3 EXAMPLE

	append_line('/tmp/run.log', 'started');

=head3 API SPECIFICATION

=head4 INPUT

	[
		{ name => 'path', type => 'string', min => 1 },
		{ name => 'line', type => 'string' },
	]

=head4 OUTPUT

	{ type => 'integer', min => 1, max => 1 }

=head3 MESSAGES

	Key         Meaning                           Resolution
	io.append   the file cannot be appended to    check permissions and space

=head3 FORMAL SPECIFICATION

	ΔFS
	path? : PATH ; line? : seq CHAR
	let old = FS(path?) if path? ∈ dom FS, else ⟨⟩
	let sep = "\n" if old ≠ ⟨⟩ ∧ last old ≠ "\n", else ⟨⟩
	FS'(path?) = old ⁀ sep ⁀ line? ⁀ "\n"

=cut

sub append_line {
	my ($path, $line) = @_;
	local $@;	# its evals must not clear the caller's $@

	ensure_dir(dirname($path));
	my $prefix = _ends_mid_line($path) ? "\n" : '';

	my $fh = open_file($path, '>>');
	my $written = print {$fh} $prefix, $line, "\n";
	my $closed  = eval { close $fh; 1 };
	throw('io.append', { path => $path, error => os_error($@) }) unless $written && $closed;

	return 1;
}

=head2 ensure_dir

Purpose: make sure a directory exists.

Args: C<$directory>.

Returns: C<$directory>.

Side Effects: creates it and any missing parents, and flushes the directory
that holds each new one (or leaves that to an open L</defer_dir_syncs>
batch), so a file later flushed inside it cannot lose its directory in a
power cut.

Usage:

	ensure_dir(dirname($path));

=head3 EXAMPLE

	ensure_dir('/tmp/a/b/c');

=head3 API SPECIFICATION

=head4 INPUT

	[ { name => 'directory', type => 'string', min => 1 } ]

=head4 OUTPUT

	{ type => 'string', min => 1 }

=head3 MESSAGES

	Key        Meaning                          Resolution
	io.mkdir   the directory cannot be created  check permissions
	io.sync    the disk refused to flush it     check the disk

=head3 FORMAL SPECIFICATION

	ΔFS
	d? : PATH
	kind'(d?) = dir ∧ kind_Disk'(d?) = dir ∧ ∀ a : ancestors d? • kind'(a) = dir

=cut

sub ensure_dir {
	my ($directory) = @_;

	unless (-d $directory) {
		my @made = make_path($directory, { error => \my $errors });
		throw('io.mkdir', { path => $directory, error => _path_error($errors) })
			unless -d $directory;
		my %parents = map { dirname($_) => 1 } @made;
		_sync_dir_soon($_) for sort keys %parents;
	}

	return $directory;
}

# _open_for_sync
# Purpose:     reopen a written, closed file so it can be flushed.
# Entry:       $path exists.
# Exit:        returns the handle.
# Side effects: raises io.read when it cannot be opened.  Not exported: open_file
#              refuses "+<", which Windows needs here.
sub _open_for_sync :Private {
	my ($path) = @_;
	local $@;	# its eval must not clear the caller's $@

	my $fh;
	eval { open $fh, $SYNC_OPEN, $path; 1 } or throw('io.read', { path => $path, error => os_error($@) });
	return $fh;
}

# _sync_handle
# Purpose:     flush a file's data from the OS cache to the disk.
# Entry:       $fh is open on it (a directory's included), and anything written
#              through it has been flushed; $path names it for the message.
# Exit:        returns 1 when flushed, 0 when the OS or file system cannot
#              flush (a Perl without fsync, or a file system that refuses it).
# Side effects: raises io.sync for any other failure: the data may not be on
#              the disk, so nothing may be recorded as if it were.
sub _sync_handle :Private {
	my ($fh, $path) = @_;
	local $@;	# its eval must not clear the caller's $@

	# IO::Handle::sync croaks where Perl was built without fsync.  It works on
	# any handle, a read-only one or a directory's included.
	my $synced = eval { $fh->sync() };
	return 1 if $synced;
	my $error = $@ ? strip_location($@) : os_error();
	return 0 if $@ ? $@ =~ /not implemented/ : _cannot_sync();
	throw('io.sync', { path => $path, error => $error });
}

# _sync_dir
# Purpose:     flush a directory's entries to the disk, so a rename or a new
#              name in it survives a power cut.
# Entry:       $dir is a directory.
# Exit:        returns 1 when flushed, 0 when the platform cannot (Windows, or
#              a directory that cannot be opened for reading).
# Side effects: raises io.sync when the flush itself fails.
sub _sync_dir :Private {
	my ($dir) = @_;

	return 0 unless $CAN_SYNC_DIRS;
	my $dh;
	{
		no autodie qw(sysopen);
		sysopen($dh, $dir, O_RDONLY) or return 0;
	}
	my $synced = _sync_handle($dh, $dir);
	close $dh;
	return $synced;
}

# _cannot_sync
# Purpose:     whether $! says the platform cannot flush, rather than that a
#              flush failed.
# Entry:       $! is set by the failed fsync.
# Exit:        returns 1 or 0.
# Side effects: none.
sub _cannot_sync :Private {
	return (grep { $!{$_} } @CANNOT_SYNC) ? 1 : 0;
}

# _sync_dir_soon
# Purpose:     flush a directory now, or record it in every open batch.
# Entry:       $dir is a directory.
# Exit:        returns 1.
# Side effects: as _sync_dir when no batch is open.
sub _sync_dir_soon :Private {
	my ($dir) = @_;

	if (@BATCHES) {
		$_->{$dir} = 1 for @BATCHES;
	} else {
		_sync_dir($dir);
	}
	return 1;
}

# _end_batch
# Purpose:     take a batch's directory set out of the open ones.
# Entry:       $dirs is the set defer_dir_syncs made.
# Exit:        returns 1.
# Side effects: changes @BATCHES.
sub _end_batch :Private {
	my ($dirs) = @_;

	@BATCHES = grep { $_ != $dirs } @BATCHES;
	return 1;
}

# _rename_or_discard
# Purpose:     rename a temporary file over its target.
# Entry:       $temp exists; $target's directory exists.
# Exit:        returns 1, or raises io.rename after removing $temp.
# Side effects: $temp disappears either way.
sub _rename_or_discard :Private {
	my ($temp, $target) = @_;
	local $@;	# its evals must not clear the caller's $@

	unless (eval { rename $temp, $target; 1 }) {
		my $error = os_error($@);
		_discard($temp);
		throw('io.rename', { from => $temp, to => $target, error => $error });
	}

	return 1;
}

# _discard
# Purpose:     best-effort removal of a temporary file after a failure.
# Entry:       $path may or may not exist.
# Exit:        returns 1.
# Side effects: removes $path when it can; never raises, so the original
#              error is the one the caller reports.
sub _discard :Private {
	my ($path) = @_;

	{ no autodie qw(unlink); unlink $path }
	return 1;
}

# _ends_mid_line
# Purpose:     detect a log or journal whose last line was torn by a kill.
# Entry:       $path may or may not exist.
# Exit:        returns 1 when the file is non-empty and its last byte is not
#              a newline, otherwise 0.
# Side effects: none.
sub _ends_mid_line :Private {
	my ($path) = @_;

	return 0 unless -s $path;

	my $fh = open_file($path, '<');
	# Only the final byte matters.
	seek($fh, -1, SEEK_END);
	read($fh, my $last, 1);
	close $fh;

	return (defined $last && $last ne "\n") ? 1 : 0;
}

# _path_error
# Purpose:     the first reason File::Path recorded, for an io.mkdir message.
# Entry:       $errors is File::Path's error arrayref (may be undef or empty).
# Exit:        returns the reason text, or the current $! when there is none.
# Side effects: none.
sub _path_error :Private {
	my ($errors) = @_;

	my ($first) = @{ $errors || [] };
	my ($reason) = $first ? values %{$first} : ();
	return defined $reason && length $reason ? $reason : "$!";
}

# The object defer_dir_syncs returns.  Its methods are compiled in this
# package, so they may call its private subs, and nothing else touches
# @BATCHES.

# flush
# Purpose:     flush each directory recorded since the batch opened, and end it.
# Entry:       none.
# Exit:        returns the number of directories flushed (0 if already ended).
# Side effects: flushes directories; raises io.sync when one fails.
sub App::FileSync::IO::DirBatch::flush {
	my ($self) = @_;

	my $dirs = delete $self->{dirs} or return 0;
	_end_batch($dirs);
	_sync_dir($_) for sort keys %{$dirs};
	return scalar keys %{$dirs};
}

# DESTROY
# Purpose:     end a batch that was dropped without flush.
# Entry:       none.
# Exit:        none.
# Side effects: changes @BATCHES; flushes nothing.
sub App::FileSync::IO::DirBatch::DESTROY {
	my ($self) = @_;

	_end_batch($self->{dirs}) if $self->{dirs};
	return;
}

1;

__END__

=head1 LIMITATIONS

=over 4

=item * C<write_atomic> and C<install_file> flush the file before the rename
and its directory after, and C<ensure_dir> flushes the parent of each
directory it makes.  A sync session opens a L</defer_dir_syncs> batch, so
each transferred file costs one disk flush and each changed directory one
more per session.  The
order matters more than the speed: the server records a client's base, and
the client its cache, only after the files they describe are on the disk, so
a power cut cannot leave a record that makes the next sync copy a damaged
file over a good one.  Moves to the trash and conflict renames are not
flushed: one lost in a power cut brings the file back, and the next sync
treats it as new.  Where the OS or file system cannot flush (Perl built
without fsync, or C<EINVAL>/C<ENOTSUP> from the file system), the data is as
safe as the platform makes it.  On Windows directories are not flushed.

=item * C<File::Copy::copy> does not copy extended attributes, ACLs or
alternate data streams.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
