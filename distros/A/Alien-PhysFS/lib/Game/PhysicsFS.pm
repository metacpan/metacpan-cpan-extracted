package Game::PhysicsFS v0.0.1 {
    use v5.40;
    use base 'Exporter';
    use Affix qw[affix typedef Enum Struct Pointer /Int/ Void Callback String Bool];
    use Alien::PhysFS;
    use Carp   qw[croak confess];
    use Config qw[%Config];

=encoding utf-8

=head1 NAME

Game::PhysicsFS - Perl wrapper for PhysicsFS, the portable game asset filesystem

=head1 SYNOPSIS

    use v5.40;
    use Game::PhysicsFS qw[:all];

    init($0) or die Game::PhysicsFS::GetError();
    setSaneConfig( 'My Company', 'My Game', 'ZIP', 0, 1 )
        or die Game::PhysicsFS::GetError();

    my $png = ReadFile('/game/player.png');
    say scalar @{ EnumerateFiles('/game') };

    my $stat = GetStat('/game/player.png');
    say $stat->{filesize} if $stat;

    deinit();

=head1 DESCRIPTION

C<Game::PhysicsFS> gives Perl programs a virtual filesystem layered over directories and archives (ZIP, 7z, GRP, WAD,
and more, depending on how PhysicsFS was built). These bindings are made with C<Affix>. The shared library is supplied
by C<Alien::PhysFS>.

Every C function keeps its upstream name, minus the C<PHYSFS_> prefix. A few Perl-friendly helpers are also provided:
C<ReadFile>, C<WriteFile>, C<GetSearchPath>, C<EnumerateFiles>, C<GetStat>, and C<GetError>.

Full upstream API documentation is at L<https://icculus.org/physfs/docs/html/physfs_8h.html>.

=head2 Paths and notation

Functions that set up search paths and write directories take I<platform-dependent> paths: C<C:\MyGame\assets> on
Windows, C</home/me/assets> on Unix. Once paths are mounted, all file names passed to the virtual filesystem use
I<platform-independent> notation: forward slashes, no drive letters, and no leading separator is required.
C<getDirSeparator()> returns the native separator for the current platform; virtual paths always use C</>.

=head2 Functions that shadow Perl builtins

Several PhysicsFS names are also Perl builtins (C<close>, C<delete>, C<exists>, C<mkdir>, C<seek>, and C<stat>).
Importing them with C<:all> does not override the builtin when you call a bare word such as C<exists($path)>. Call the
PhysicsFS version fully qualified:

    Game::PhysicsFS::exists('/game/player.png');
    Game::PhysicsFS::stat('/game/player.png', \%info);
    Game::PhysicsFS::close($handle);

Conversely, call Perl's builtin explicitly when you need it:

    CORE::close($fh);

=head2 Features

Each feature below is an Exporter tag. C<:all> is the default catch-all.

=cut

    my $alien = Alien::PhysFS->new;
    my $info  = $alien->package_info;
    croak 'Could not find PhysicsFS' unless $info;
    my $lib = $info->libpath;    # libfiles[0] is the import library on Windows; libpath is the DLL
    croak 'PhysicsFS has no loadable library' unless defined $lib && length $lib;
    _all();                      # Always load everything
    $ENV{PATH} = join( $Config{path_sep}, ( @{ $info->bindirs // [] } ), $ENV{PATH} // '' );
    our ( %EXPORT_TAGS, @EXPORT_OK );

    sub import ( $pkg, @wants ) {
        {
            no strict 'refs';
            (s[^:][_]r)->() for @wants;
        }
        @EXPORT_OK = sort map {@$_} values %EXPORT_TAGS;
        $EXPORT_TAGS{all} = [@EXPORT_OK];
        __PACKAGE__->export_to_level( 1, $pkg, @wants );
    }

    sub _affix_and_export ( $name, $args, $ret ) {
        my ($n) = ref $name ? @$name : $name;
        confess "Failed to affix $n" unless affix( $lib, [ 'PHYSFS_' . $name, $name ], $args, $ret );
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $n;
    }

    sub _const_and_export ( $name, $value ) {
        no strict 'refs';
        *{$name} = sub () {$value};
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
    }

    sub _func_and_export ( $name, $sub ) {
        no strict 'refs';
        *{$name} = $sub;
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
    }

    sub _typedef_and_export ( $name, $type //= () ) {
        no strict 'refs';
        defined $type ? typedef( $name, $type ) : typedef($name);
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
    }

    sub _enum_and_export ( $name, $values ) {
        no strict 'refs';
        typedef $name, Enum [@$values];
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, ref $_ ? $_->[0] : $_ for @$values;
    }

    # Affix marshals char ** returns as a plain Perl ARRAY ref of strings. Keep a fallback for an explicit
    # Pointer[String] in case a future Affix changes that.
    sub _string_list ($list) {
        return () unless defined $list;
        return @$list if ref $list eq 'ARRAY';
        return ()     if is_null($list);
        my @out;
        for ( my $i = 0;; $i++ ) {
            my $item = $list->[$i];
            last unless defined $item && length $item;
            push @out, $item;
        }
        return @out;
    }

=head3 C<:all>

Import all functions, types, and constants.

=cut

    sub _all () {
        state $done++ && return;
        _version();
        _init();
        _error();
        _mount();
        _files();
        _list();
        _stat();
    }

=head3 C<:version> - Version information

=head4 C<Version>

The underlying struct exposed as a hash reference with C<major>, C<minor>, and C<patch> keys. Upstream defines these as
unsigned 8-bit fields: C<major> revision, C<minor> revision, and C<patch>level.

=head4 C<getLinkedVersion( $version )>

    getLinkedVersion( \my %version );

Get the version of PhysicsFS that is actually linked into the program. C<$version> must be a hash reference; it is
filled with C<major>, C<minor>, and C<patch> keys. The return value is C<void>.

With a shared library the runtime version can differ from the version you compiled against. This is a real function and
is safe to call at any time, even before C<init( )>.

=head4 C<VER_MAJOR>, C<VER_MINOR>, C<VER_PATCH>

Constants holding the linked library's major, minor, and patch values.

=head4 C<VERSION( )>

Returns the linked PhysicsFS version as a version string such as C<v3.3.0>. This is not the module version
(C<$Game::PhysicsFS::VERSION>).

=cut

    sub _version () {
        state $done++ && return;
        _typedef_and_export Version => Struct [ major => UInt8, minor => UInt8, patch => UInt8 ];
        _affix_and_export getLinkedVersion => [ Pointer [ Version() ] ], Void;
        getLinkedVersion( \my %version );
        _const_and_export VER_MAJOR => $version{major};
        _const_and_export VER_MINOR => $version{minor};
        _const_and_export VER_PATCH => $version{patch};
        _func_and_export VERSION => sub ( $class = undef ) {
            state $ver //= sprintf 'v%d.%d.%d', map { $version{$_} } qw[major minor patch];
            $ver;
        };
    }

=head3 C<:init> - Initialization and paths

=head4 C<init( $argv0 )>

Initialize the PhysicsFS library. This must be called before any other PhysicsFS function and, ideally, before the
program changes its working directory. Pass C<$0>, or the platform-specific value described by upstream (for example an
Android init struct pointer). Returns non-zero on success and zero on failure; use C<GetError()> for details. Not
thread-safe.

=head4 C<deinit( )>

Deinitialize PhysicsFS. This closes files opened through PhysicsFS, blanks the search and write paths, frees memory,
and invalidates all PhysicsFS file handles. Returns non-zero on success. It can fail if an open write handle cannot be
flushed, so close write handles yourself first. After a successful deinit, C<init( )> may be called again to restart
the subsystem with default state.

=head4 C<isInit( )>

Returns non-zero if PhysicsFS has been initialized, zero before C<init( )> and after C<deinit( )>. Safe to call at any
time.

=head4 C<setSaneConfig( $organization, $appName, $archiveExt, $includeCdRoms, $archivesFirst )>

Helper that builds a common configuration. The write directory is set to C<getPrefDir($organization, $appName)>,
created if needed. The search path becomes the write directory, the base directory, and optionally CD-ROM directories.
Files whose extension matches C<$archiveExt> are discovered in those paths and mounted at C</>; C<$archiveExt> is
case-insensitive and must not include the dot. Use C<undef> to skip archive discovery. C<$includeCdRoms> may block
while drives spin up. C<$archivesFirst> prepends rather than appends discovered archives. Returns non-zero on success.

=head4 C<getPrefDir( $org, $app )>

Return the platform-specific directory where the user can store preferences and save games for this application. The
directory is created if needed. The returned string is read-only and valid until the next call to this function or
C<deinit()>; copy it if you need to keep it. Returns C<undef> on failure.

Keep C<$org> stable and C<$app> unique and stable for each application. Use letters, numbers, and spaces; UTF-8 is
accepted. On Windows this may resemble C<C:\Users\bob\AppData\Roaming\My Company\My Game>; on Linux,
C</home/bob/.local/share/My Game>.

=head4 C<getBaseDir( )>

Return the directory the application was launched from, in platform-dependent notation. This is usually the install
directory and may differ from the process working directory. The string is read-only and remains valid until
C<deinit()>. On Android this may be the APK path, which can be mounted and narrowed with C<setRoot()>.

=head4 C<getWriteDir( )>

Return the current write directory in platform-dependent notation, or C<undef> if none is set. The default is no write
directory.

=head4 C<setWriteDir( $newDir )>

Set the root directory for all files opened for writing. The path is platform-dependent. Passing C<undef> disables
writing until another directory is set. This fails if the current write directory still has open files. Returns
non-zero on success.

=head4 C<getDirSeparator( )>

Return the platform's native directory separator string: C<\> on Windows, C</> on Unix, and C<:> on classic Mac OS. It
may be more than one character. This is only for constructing native search and write paths; virtual filesystem paths
always use C</>.

=head4 C<permitSymbolicLinks( $allow )>

Enable or disable following symbolic links inside the virtual filesystem. Symlinks are denied by default because a link
could escape the search or write paths. C<$allow> is any boolean. Calling this after C<init()> is safe. C<stat()> never
follows a symlink; if links are denied, C<stat()> treats a symlink as nonexistent.

=head4 C<symbolicLinksPermitted( )>

Return non-zero if symbolic links are currently permitted, zero otherwise. Defaults to false after initialization.

=head4 C<setRoot( $archive, $subdir )>

Make a subdirectory of a mounted archive or directory its virtual root. For example, if C<x.zip> contains C<y/z.txt>
and is mounted at C</a>, then C<setRoot( 'x.zip', '/y' )> makes C</a/z.txt> resolve to that file. C<$archive> is the
platform-dependent path originally mounted; C<$subdir> is a platform-independent virtual path. Pass C<undef> or C</> to
clear a previously set root. Returns non-zero on success.

Only future path lookups are affected; handles already open keep their old view. A root may be set on the write
directory too.

=cut

    sub _init () {
        state $done++ && return;
        _affix_and_export init                   => [String], Bool;
        _affix_and_export deinit                 => [], Bool;
        _affix_and_export isInit                 => [], Bool;
        _affix_and_export setSaneConfig          => [ String, String, String, Bool, Bool ], Bool;
        _affix_and_export getPrefDir             => [ String, String ], String;
        _affix_and_export getBaseDir             => [], String;
        _affix_and_export getWriteDir            => [], String;
        _affix_and_export setWriteDir            => [String], Bool;
        _affix_and_export getDirSeparator        => [], String;
        _affix_and_export permitSymbolicLinks    => [Bool], Void;
        _affix_and_export symbolicLinksPermitted => [], Bool;
        _affix_and_export setRoot                => [ String, String ], Bool;
    }

=head3 C<:error> - Error handling

Errors are per-thread. Most calls report failure with a boolean or null return; these functions explain why.

=head4 C<ErrorCode> and the C<ERR_*> constants

The C<PHYSFS_ErrorCode> enum. Upstream describes the values as follows:

=over

=item C<ERR_OK>

Success; no error.

=item C<ERR_OTHER_ERROR>

Error not otherwise covered here.

=item C<ERR_OUT_OF_MEMORY>

Memory allocation failed.

=item C<ERR_NOT_INITIALIZED>

PhysicsFS is not initialized.

=item C<ERR_IS_INITIALIZED>

PhysicsFS is already initialized.

=item C<ERR_ARGV0_IS_NULL>

Needed argv[0], but it was NULL.

=item C<ERR_UNSUPPORTED>

Operation or feature unsupported.

=item C<ERR_PAST_EOF>

Attempted to access past end of file.

=item C<ERR_FILES_STILL_OPEN>

Files still open.

=item C<ERR_INVALID_ARGUMENT>

Bad parameter passed to a function.

=item C<ERR_NOT_MOUNTED>

Requested archive/dir not mounted.

=item C<ERR_NOT_FOUND>

File (or whatever) not found.

=item C<ERR_SYMLINK_FORBIDDEN>

Symlink seen when not permitted.

=item C<ERR_NO_WRITE_DIR>

No write directory has been specified.

=item C<ERR_OPEN_FOR_READING>

Wrote to a file opened for reading.

=item C<ERR_OPEN_FOR_WRITING>

Read from a file opened for writing.

=item C<ERR_NOT_A_FILE>

Needed a file, got a directory, etc.

=item C<ERR_READ_ONLY>

Wrote to a read-only filesystem.

=item C<ERR_CORRUPT>

Corrupted data encountered.

=item C<ERR_SYMLINK_LOOP>

Infinite symbolic link loop.

=item C<ERR_IO>

I/O error (hardware failure, etc).

=item C<ERR_PERMISSION>

Permission denied.

=item C<ERR_NO_SPACE>

No space (disk full, over quota, etc).

=item C<ERR_BAD_FILENAME>

Filename is bogus or insecure.

=item C<ERR_BUSY>

Tried to modify a file the OS needs.

=item C<ERR_DIR_NOT_EMPTY>

Tried to delete a directory with files in it.

=item C<ERR_OS_ERROR>

Unspecified OS-level error.

=item C<ERR_DUPLICATE>

Duplicate entry.

=item C<ERR_BAD_PASSWORD>

Bad password.

=item C<ERR_APP_CALLBACK>

Application callback reported an error.

=back

=head4 C<getLastErrorCode( )>

Return the current thread's last error as an C<ErrorCode> value. Returns C<ERR_OK> if no error has been recorded since
the last read. Calling this function clears the thread's error state, as does reading the deprecated text error. If you
need both the code and its message, read the code and pass it to C<getErrorByCode( )>. Safe before C<init( )>.

=head4 C<getErrorByCode( $code )>

Return a read-only, static English description for an error code, or C<undef> if the code is unknown. The strings are
stable and suitable as keys for your own localization. Safe before C<init( )>.

=head4 C<setErrorCode( $code )>

Set the current thread's error code. This is mainly useful inside custom I/O callbacks. Any subsequent PhysicsFS call
may overwrite it, so it is not a general-purpose error-reporting mechanism.

=head4 C<GetError( )>

Perl helper that reads the current thread's error code, converts it with C<getErrorByCode( )>, and returns the string
(or C<Unknown PhysicsFS error> if the code has no description). Like C<getLastErrorCode( )>, this consumes the error
state.

=cut

    sub _error () {
        state $done++ && return;
        _enum_and_export ErrorCode => [
            qw[
                ERR_OK ERR_OTHER_ERROR ERR_OUT_OF_MEMORY
                ERR_NOT_INITIALIZED ERR_IS_INITIALIZED
                ERR_ARGV0_IS_NULL ERR_UNSUPPORTED ERR_PAST_EOF
                ERR_FILES_STILL_OPEN ERR_INVALID_ARGUMENT
                ERR_NOT_MOUNTED ERR_NOT_FOUND ERR_SYMLINK_FORBIDDEN
                ERR_NO_WRITE_DIR ERR_OPEN_FOR_READING
                ERR_OPEN_FOR_WRITING ERR_NOT_A_FILE ERR_READ_ONLY
                ERR_CORRUPT ERR_SYMLINK_LOOP ERR_IO
                ERR_PERMISSION ERR_NO_SPACE ERR_BAD_FILENAME
                ERR_BUSY ERR_DIR_NOT_EMPTY ERR_OS_ERROR
                ERR_DUPLICATE ERR_BAD_PASSWORD ERR_APP_CALLBACK
            ]
        ];
        _affix_and_export getLastErrorCode => [], ErrorCode();
        _affix_and_export getErrorByCode   => [ ErrorCode() ], String;
        _affix_and_export setErrorCode     => [ ErrorCode() ], Void;
        _func_and_export GetError => sub () {
            my $code = 0 + getLastErrorCode();
            return getErrorByCode($code) // 'Unknown PhysicsFS error';
        };
    }

=head3 C<:mount> - Mounting archives and directories

=head4 C<mount( $newDir, $mountPoint, $appendToPath )>

Add a directory or archive to the search path. C<$newDir> is a platform-dependent path. C<$mountPoint> is a
platform-independent virtual location; C<undef> or C<''> means C</>. C<$appendToPath> appends rather than prepends.
Returns non-zero on success.

Mount points need not already exist. Multiple archives may be mounted at the same point; their files are interpolated
into one tree and earlier search-path entries win when names overlap. This makes archives useful for overrides and
mods. Duplicate mounts of the same archive are ignored, even if a different mount point is requested. A symlink in
C<$newDir> is allowed regardless of C<permitSymbolicLinks( )>.

=head4 C<unmount( $oldDir )>

Remove a directory or archive from the search path. C<$oldDir> must be the exact platform-dependent string passed to
C<mount( )>, not the virtual mount point. Matching is case-sensitive. This fails if any files from that entry are still
open. Returns non-zero on success.

=head4 C<getMountPoint($dir)>

Return the virtual mount point for a previously mounted platform-dependent path, or C<undef> on failure. The returned
string is read-only and valid until the entry is unmounted. Entries mounted with a null mount point report C</>.

=cut

    sub _mount () {
        state $done++ && return;
        _affix_and_export mount         => [ String, String, Bool ], Bool;
        _affix_and_export unmount       => [String], Bool;
        _affix_and_export getMountPoint => [String], String;
    }

=head3 C<:files> - File access

File handles are opaque objects returned by C<openRead>, C<openWrite>, or C<openAppend>. Pass them unmodified to the
other functions in this tag. The C<_File> typedef is exported as the handle type.

Remember that C<close>, C<delete>, C<exists>, C<mkdir>, C<seek>, and C<stat> shadow Perl builtins; see L</Functions
that shadow Perl builtins>.

=head4 C<mkdir( $dirName )>

Create a directory under the write directory using platform-independent notation. Missing parents are created too. If a
parent is created but a later component fails, the parent is left behind. Returns non-zero on success.

=head4 C<delete( $filename )>

Delete a file or empty directory under the write directory using platform-independent notation. A directory must be
empty to be deleted. Deleting a symlink removes the link, not its target. Returns non-zero on success.

=head4 C<exists( $filename )>

Return non-zero if a matching entry exists anywhere in the search path. The name is in platform-independent notation.
Symlinks are ignored unless C<permitSymbolicLinks( 1 )> has been called.

=head4 C<openWrite( $filename )>, C<openAppend( $filename )>, C<openRead( $filename )>

Open a file under the write directory (write/append) or search path (read) using platform-independent notation.
C<openWrite> creates or truncates the file and starts at byte 0. C<openAppend> creates the file or starts at its end.
C<openRead> starts at byte 0. Each returns an opaque handle or C<undef> on failure. Symlinks are ignored unless enabled
with C<permitSymbolicLinks()>.

=head4 C<close( $handle )>

Close a PhysicsFS file handle. Returns non-zero on success; failure is possible if buffered writes cannot be flushed,
and a failed handle stays open. Always check the result of closing a file opened for writing.

=head4 C<eof( $handle )>

Return non-zero when a read handle has reached end of file.

=head4 C<tell( $handle )>

Return the current byte offset from the start of the file, or C<-1> on error.

=head4 C<seek( $handle, $pos )>

Move the next read or write position to C<$pos> bytes from the start of the file. Seeking before byte 0 or past the end
is an error. Returns non-zero on success.

=head4 C<fileLength( $handle )>

Return the file's length in bytes, or C<-1> if it cannot be determined. Another thread or process writing the same file
can make this value stale immediately.

=head4 C<setBuffer( $handle, $bufsize )>

Set the I/O buffer size in bytes for a handle. Reading buffers up to C<$bufsize> ahead; writing buffers until the
buffer is full or flushed. Compressed archives decompress into the buffer, which can offset CPU cost. Passing C<0>
removes an existing buffer. Handles are unbuffered by default. Returns non-zero on success.

=head4 C<flush( $handle )>

Flush a buffered write handle. For read handles and unbuffered handles this is a successful no-op. Returns non-zero on
success.

=head4 C<readBytes( $handle, \$buffer, $len )>

Read up to C<$len> bytes from a read handle into the scalar referenced by C<$buffer>. Returns the number of bytes read,
which may be less than requested at EOF, or C<-1> on complete failure. C<eof()> and C<GetError()> can explain a short
read.

=head4 C<writeBytes( $handle, \$data, $len )>

Write C<$len> bytes from the scalar referenced by C<$data> to a write handle. Returns the number of bytes written,
which may be less than requested, or C<-1> on complete failure. Upstream limits a single call to 63 bits of data so
that C<-1> remains distinguishable.

=head4 C<ReadFile( $filename )>

Perl helper that opens a file for reading, sizes it with C<fileLength( )>, reads it with C<readBytes( )>, closes the
handle, and returns the whole file as a scalar. Returns C<undef> if any step fails.

=head4 C<WriteFile($filename, $data)>

Perl helper that opens a file for writing, writes all of C<$data> with C<writeBytes( )>, closes the handle, and returns
a boolean.

=cut

    sub _files () {
        state $done++ && return;
        _typedef_and_export _File => Void;
        _affix_and_export mkdir      => [String], Bool;
        _affix_and_export delete     => [String], Bool;
        _affix_and_export exists     => [String], Bool;
        _affix_and_export openWrite  => [String], Pointer [ _File() ];
        _affix_and_export openAppend => [String], Pointer [ _File() ];
        _affix_and_export openRead   => [String], Pointer [ _File() ];
        _affix_and_export close      => [ Pointer [ _File() ] ], Bool;
        _affix_and_export eof        => [ Pointer [ _File() ] ], Bool;
        _affix_and_export tell       => [ Pointer [ _File() ] ], Int64;
        _affix_and_export seek       => [ Pointer [ _File() ], UInt64 ], Bool;
        _affix_and_export fileLength => [ Pointer [ _File() ] ], Int64;
        _affix_and_export setBuffer  => [ Pointer [ _File() ], UInt64 ], Bool;
        _affix_and_export flush      => [ Pointer [ _File() ] ], Bool;
        _affix_and_export readBytes  => [ Pointer [ _File() ], Pointer [Void], UInt64 ], Int64;
        _affix_and_export writeBytes => [ Pointer [ _File() ], Pointer [Void], UInt64 ], Int64;
        _func_and_export ReadFile => sub ($filename) {
            my $handle = openRead($filename) or return undef;
            my $size   = fileLength($handle);
            my $buf    = "\0" x $size;
            my $read   = readBytes( $handle, \$buf, $size );
            Game::PhysicsFS::close($handle);
            return $read == $size ? $buf : undef;
        };
        _func_and_export WriteFile => sub ( $filename, $data ) {
            my $handle = openWrite($filename) or return undef;
            my $len    = length $data;
            my $wrote  = writeBytes( $handle, \$data, $len );
            Game::PhysicsFS::close($handle);
            return $wrote == $len;
        };
    }

=head3 C<:list> - Listing and searching

=head4 C<EnumerateCallback>

The C<PHYSFS_EnumerateCallback> callback type. Affix passes three arguments: C<$data> (the application value supplied
to C<enumerate( )>), C<$origdir> (the full platform-independent directory being enumerated), and C<$fname> (one entry's
name, without the directory). The callback returns an integer: C<1> to keep going (C<PHYSFS_ENUM_OK>), C<0> to stop
successfully (C<PHYSFS_ENUM_STOP>), or C<-1> to stop with an error (C<PHYSFS_ENUM_ERROR>). These enum constants are not
exported, so use the documented numbers.

=head4 C<getSearchPath( )>

Low-level accessor for the current search path. The default is an empty list. In C the result must be released with
C<freeList( )>; Affix currently copies the strings into a Perl array reference, so prefer C<GetSearchPath( )>.

=head4 C<enumerateFiles( $dir )>

Low-level directory listing for a platform-independent directory. Matching directories in the search path are
interpolated: results contain no duplicates and are sorted in case-sensitive Unicode order. Since PhysicsFS 2.1 a
failure returns no partial list. In C the result must be released with C<freeList( )>; prefer C<EnumerateFiles( )>.

=head4 C<getCdRomDirs( )>

Low-level list of platform-dependent paths for drives with accessible inserted media. "CD-ROM" includes DVD, HD-DVD,
CDRW, and Blu-Ray filesystems, but not audio-only discs. This call may block while drives spin up. In C the result must
be released with C<freeList( )>.

=head4 C<enumerate( $dir, $callback, $data )>

Call C<$callback> once per entry found in platform-independent directory C<$dir>, passing C<$data> through as the first
argument. Returns non-zero on success; stopping early with return value C<0> also counts as success. Returning C<-1>
from the callback makes this fail with C<ERR_APP_CALLBACK>.

Unlike C<enumerateFiles( )>, this form does not sort and may report duplicate names. It reports entries as they are
found in each archive.

=head4 C<freeList( $list )>

Low-level deallocator for C-style lists returned by PhysicsFS. Passing C<undef> is a safe no-op. Do not pass the Perl
array references returned by Affix to this function; those are already copied Perl values.

=head4 C<GetSearchPath( )>

Perl helper returning an array reference of search path entries as strings.

=head4 C<EnumerateFiles( [ $dir ] )>

Perl helper returning an array reference of file names in C<$dir>. Defaults to the virtual root (C<'/'>). Results are
interpolated, deduplicated, and sorted.

=cut

    sub _list () {
        state $done++ && return;
        _typedef_and_export EnumerateCallback => Callback [ [ Pointer [Void], String, String ] => Int ];
        _affix_and_export getSearchPath  => [], Pointer [String];
        _affix_and_export enumerateFiles => [String], Pointer [String];
        _affix_and_export getCdRomDirs   => [], Pointer [String];
        _affix_and_export enumerate      => [ String, EnumerateCallback(), Pointer [Void] ], Int;
        _affix_and_export freeList       => [ Pointer [Void] ], Void;
        _func_and_export GetSearchPath  => sub () { return [ _string_list( getSearchPath() ) ] };
        _func_and_export EnumerateFiles => sub ( $dir = '/' ) {
            return [ _string_list( enumerateFiles($dir) ) ];
        };
    }

=head3 C<:stat> - Metadata

=head4 C<FileType> and the C<FILETYPE_*> constants

The C<PHYSFS_FileType> enum: C<FILETYPE_REGULAR> (a normal file), C<FILETYPE_DIRECTORY>, C<FILETYPE_SYMLINK>, and
C<FILETYPE_OTHER> (something like a device).

=head4 C<Stat>

The C<PHYSFS_Stat> struct, exposed as a hash reference with these fields:

=over

=item C<filesize>

Size in bytes, or C<-1> for non-files and unknown sizes.

=item C<modtime>, C<createtime>, C<accesstime>

Seconds since the Unix epoch, or C<-1> when unavailable or not applicable.

=item C<filetype>

One of the C<FILETYPE_*> values.

=item C<readonly>

Non-zero when the archive considers the entry read-only. This is an estimate: an overlapping write directory can still
make the path writable by creating it elsewhere.

=back

=head4 C<stat( $filename, \%info )>

Fill C<%info> with metadata for a platform-independent path. Returns non-zero on success; on failure the hash contents
are undefined. This function never follows symlinks: if links are denied, a symlink is treated as nonexistent; if links
are permitted, the link itself is described.

=head4 C<GetStat( $filename )>

Perl helper around C<stat( )>. Returns a hash reference with the fields described under C<Stat>, or C<undef> on
failure.

=cut

    sub _stat () {
        state $done++ && return;
        _enum_and_export FileType => [qw[FILETYPE_REGULAR FILETYPE_DIRECTORY FILETYPE_SYMLINK FILETYPE_OTHER]];
        _typedef_and_export Stat =>
            Struct [ filesize => Int64, modtime => Int64, createtime => Int64, accesstime => Int64, filetype => FileType(), readonly => Int ];
        _affix_and_export stat => [ String, Pointer [ Stat() ] ], Bool;
        _func_and_export GetStat => sub ($filename) {
            my %stat;
            return undef unless Game::PhysicsFS::stat( $filename, \%stat );
            return \%stat;
        };
    }

=head1 SEE ALSO

L<Affix>, L<Alien::PhysFS>, L<https://icculus.org/physfs/>, L<https://icculus.org/physfs/docs/html/physfs_8h.html>

=head1 AUTHOR

Sanko Robinson - L<https://github.com/sanko/>

=head1 LICENSE

Copyright (C) 2026 by Sanko Robinson.

This library is free software; you can redistribute it and/or modify it under the terms of the Artistic License 2.0.

=cut

};
#
1;
