##----------------------------------------------------------------------------
## Module Generic - ~/lib/Module/Generic/File.pm
## Version v0.19.0
## Copyright(c) 2021-2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2021/05/20
## Modified 2026/12/24
## All rights reserved
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package Module::Generic::File;
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    warnings::register_categories( 'Module::Generic' );
    use version;
    use parent qw( Module::Generic );
    use vars qw( $OS2SEP $DIR_SEP $MODE_BITS $DEFAULT_MMAP_SIZE 
                 $MMAP_USE_FILE_MAP $GLOBBING $ILLEGAL_CHARACTERS );
    use Config ();
    use Data::UUID ();
    use Encode ();
    use Errno ();
    use Fcntl qw( :DEFAULT :flock SEEK_SET SEEK_CUR SEEK_END );
    use File::Glob ();
    use File::Spec ();
    use IO::Dir ();
    use IO::File ();
    use Module::Generic::Finfo;
    # constants are already exported with the use Fcntl
    use Module::Generic::File::IO ();
    use Module::Generic::Global ':const';
    use Scalar::Util ();
    use Time::HiRes qw( sleep );
    use URI ();
    use URI::file ();
    use Wanted;
    # Use the same export mechanism as Fcntl
    our @EXPORT_OK = 
    (
        qw( cwd devnull file rmtree rootdir stdin stderr stdout sys_tmpdir tempfile tempdir ),
        @Fcntl::EXPORT_OK
    );
    # Fcntl import tags are: 'flock', 'Fcompat', 'seek', 'mode'
    # Merge the export tags
    our %EXPORT_TAGS = %Fcntl::EXPORT_TAGS;
    $EXPORT_TAGS{default} = [ @EXPORT_OK ];

    # Export Fcntl O_* constants for convenience
    # our @EXPORT = grep( /^O_/, keys( %Fcntl:: ) );
    our @EXPORT = grep( /^O_/, @Fcntl::EXPORT );

    # Allow users to import your own tags
    $EXPORT_TAGS{file} = [ qw( cwd devnull file rmtree rootdir stdin stderr stdout sys_tmpdir tempfile tempdir ) ];

    use overload (
        q{""}    => sub{ $_[0]->filename },
        bool     => sub{1},
        fallback => 1,
    );
    use constant HAS_PERLIO_MMAP => ( version->parse($]) >= version->parse('v5.16.0') ? 1 : 0 );

    # https://en.wikipedia.org/wiki/Path_(computing)
    # perlport
    our $OS2SEP  =
    {
        amigaos     => '/',
        android     => '/',
        aix         => '/',
        bsdos       => '/',
        beos        => '/',
        bitrig      => '/',
        cygwin      => '/',
        darwin      => '/',
        dec_osf     => '/',
        dgux        => '/',
        dos         => "\\",
        dragonfly   => '/',
        dynixptx    => '/',
        freebsd     => '/',
        gnu         => '/',
        gnukfreebsd => '/',
        haiku       => '/',
        hpux        => '/',
        interix     => '/',
        iphoneos    => '/',
        irix        => '/',
        linux       => '/',
        machten     => '/',
        # alias
        mac         => ':',
        macos       => ':',
        midnightbsd => '/',
        minix       => '/',
        mirbsd      => '/',
        mswin32     => "\\",
        msys        => '/',
        netbsd      => '/',
        netware     => "\\",
        next        => '/',
        nto         => '/',
        openbsd     => '/',
        os2         => '/',
        # Extended Binary Coded Decimal Interchange Code
        os390       => '/',
        os400       => '/',
        qnx         => '/',
        riscos      => '.',
        sco         => '/',
        sco_sv      => '/',
        solaris     => '/',
        sunos       => '/',
        svr4        => '/',
        svr5        => '/',
        symbian     => "\\",
        unicos      => '/',
        unicosmk    => '/',
        vms         => '/',
        vos         => '>',
        win32       => "\\",
    };
    $DIR_SEP = $OS2SEP->{ lc( $^O ) };
    # Credits: David Golden for code borrowed from Path::Tiny;
    $MODE_BITS = 
    {
        om => 0007,
        gm => 0070,
        um => 0700,
    };
    my $m = 0;
    $MODE_BITS->{ $_ } = ( 1 << $m++ ) for( qw( ox ow or gx gw gr ux uw ur ) );
    $DEFAULT_MMAP_SIZE = 10240;
    # Default to use PerlIO mmap layer if possible
    $MMAP_USE_FILE_MAP = 0;
    # Bug #92 <https://github.com/libwww-perl/URI/issues/92>
    # $URI::file::DEFAULT_AUTHORITY = undef;
    $GLOBBING = 0;
    # [\\/:"*?<>|]+ are illegal characters under Windows
    # <https://www.oreilly.com/library/view/regular-expressions-cookbook/9781449327453/ch08s25.html>
    # Catching non-ascii characters: [^\x00-\x7F]
    # Credits to: File::Util
    $ILLEGAL_CHARACTERS = qr/[\x5C\/\|\015\012\t\013\*\"\?\<\:\>]/;
    our $VERSION = 'v0.19.0';
};

use strict;
no warnings 'redefine';

sub init
{
    my $self = shift( @_ );
    my $file;
    if( ( ( @_ % 2 ) || 
          ( scalar( @_ ) == 2 && ref( $_[1] ) eq 'HASH' )
        ) && 
        ( !ref( $_[0] ) || ( ref( $_[0] ) && overload::Method( $_[0], '""' ) ) ) )
    {
        $file = shift( @_ );
        # stringify it if it were overloaded
        $file = "$file";
    }
    my $opts = $self->_get_args_as_hash( @_ );
    # autoremove relies on the complete filepath being set, but this happens at the end of the init, so we delay setting this property until later
    my $autoremove;
    $autoremove = CORE::delete( $opts->{auto_remove} ) if( CORE::exists( $opts->{auto_remove} ) );
    $self->{autoflush}      = 1;
    # Activated when this is a file or directory created by us, such as a temporary file
    $self->{auto_remove}    = 0;
    $self->{file}           = ( $file // '' );
    $self->{base_dir}       = '' unless( CORE::length( $self->{base_dir} ) );
    $self->{base_file}      = '';
    # Should we collapse dots? In most of the cases, it is ok, but there might be
    # symbolic links in the path that could complicate things and even create recursion
    $self->{collapse}       = 1;
    $self->{debug}          = 0;
    # Do glob on file upon resolve so that any shell meta characters are resolved
    # e.g. ~joe/some/file.txt would be resolved to /home/joe/some/file.txt
    # otherwise the filename would remain "~joe/some/file.txt"
    # This is useful when you have filename with meta characters in their file path, like:
    # /some/where/A [A-12] file.pdf
    $self->{glob}           = $GLOBBING;
    $self->{max_recursion}  = 12;
    $self->{os}             = undef;
    $self->{resolved}       = 0;
    # directory or file. This is instrumental in playing with paths before applying them to
    # the filesystem
    $self->{type}           = '';
    $self->{use_file_map}   = $MMAP_USE_FILE_MAP unless( CORE::exists( $self->{use_file_map} ) );
    $self->{_init_strict_use_sub} = 1;
    $self->SUPER::init( %$opts );
    $self->{_is_utf8}       = Encode::is_utf8( $self->{file} ) ? 1 : 0;
    $self->{_handle}        = '';
    # Pervious location prior to chdir, so we can revert to it when necessary
    $self->{_prev_cwd}      = '';
    $self->{_spec_class}    = $self->_spec_class( $self->{os} || $^O );
    $self->{_uri_file_class}= $self->_uri_file_class( $self->{os} || $^O );
    $self->{changed}        = '';
    $self->{locked}         = 0;
    $self->{opened}         = '';
    # We store the original PID so we can use it in method 'locked'
    $self->{pid}            = $$;
    $file = $self->{file} || return( $self->error( "No file was provided." ) );
    unless( CORE::length( $self->{base_dir} ) )
    {
        my $base_dir = '';
        if( CORE::length( $self->{base_file} ) )
        {
            # base reference file is a directory
            if( -d( $self->{base_file} ) )
            {
                # base_file is already an absolute file path thanks to _make_abs
                $base_dir = $self->{base_file};
            }
            # otherwise use its parent directory
            else
            {
                my( $vol, $dirs, $element ) = $self->_spec_splitpath( $self->{base_file} );
                $base_dir = $self->_spec_catpath( $vol, $dirs );
            }
        }
        # Otherwise, use the current directory
        else
        {
            $base_dir = $self->_uri_file_cwd || do
            {
                my $tmpdir = $self->sys_tmpdir;
                CORE::chdir( $tmpdir ) || return( $self->error( "Current directory does not exist. It was most likely removed while perl was running and I could not chdir to the system temporary directory '$tmpdir': $!" ) );
                $base_dir = $tmpdir;
            };
        }
        $self->{base_dir} = $base_dir;
    }
    $file = $self->filename( $file ) || return( $self->pass_error );

    if( defined( $autoremove ) && $autoremove )
    {
        # We want a share repo safe across processes and threads
        my $repo_key = CORE::join( ';', ( ref( $self ) || $self ), "$file", $$, ( HAS_THREADS ? threads->tid : () ) );
        my $repo = Module::Generic::Global->new( 'files_to_remove' => $self, key => $repo_key ) ||
            die( Module::Generic::Global->error );
        $repo->set( $self->{auto_remove} = 1 );
    }
    $self->{_orig} = [CORE::caller(1)];
    return( $self );
}

sub abs
{
    my $self = shift( @_ );
    my $path = shift( @_ );
    return( $self ) if( !defined( $path ) || !CORE::length( $path ) );
    my $file = $self->filepath;
    my $new = $self->_spec_file_name_is_absolute( $path ) ? $path : $self->_uri_file_abs( $path, $file );
    return( $self->new( $new, os => $self->{os} ) );
}

sub absolute { return( shift->abs( @_ ) ); }

# $obj->append( $string );
# $obj->append( $string, $open_options );
# $obj->append( $string, %open_options );
# $obj->append( $scalar_ref );
# $obj->append( $scalar_ref, $open_options );
# $obj->append( $scalar_ref, %open_options );
sub append
{
    my $self = shift( @_ );
    if( !$self->is_dir )
    {
        my $file = $self->filepath;
        my $data = shift( @_ );
        return( $self->error( "I was expecting a string or a scalar reference, but instead got '$data'." ) ) if( ref( $data ) && ref( $data ) ne 'SCALAR' );
        my $opts = $self->_get_args_as_hash( @_ );
        # mode could also be provided as '+<' to enable append and read afterward.
        $opts->{mode} //= '>>';
        my $opened = $self->opened;
        my $io;
        my $pos;
        # try-catch
        local $@;
        if( $opened )
        {
            return( $self->error( "I do not have the permissions to append to this opened file \"${file}\"." ) ) if( !$self->can_append );
            $io = $opened;
            # It's not that I cannot get the position in file I am writing to, but rather
            # that later, I need to seek, and thus read from the file
            if( $self->can_read )
            {
                $pos = $io->tell;
                $io->seek(0, 2);
            }
        }
        else
        {
            $io = $self->open( $opts->{mode}, @_ ) || return( $self->pass_error );
        }

        my $rv;
        eval
        {
            $rv = $io->print( ref( $data ) ? $$data : $data );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error occured while trying to append ", CORE::length( ref( $data ) ? $$data : $data ), " bytes of data to file \"${file}\": $@" ) );
        }
        return( $self->error( "Unable to write ", CORE::length( ref( $data ) ? $$data : $data ), " bytes of data to file \"${file}\": $!" ) ) if( !$rv );

        if( $opened )
        {
            if( defined( $pos ) )
            {
                $io->seek( $pos, 0 );
            }
        }
        else
        {
            $io->close;
        }
    }
    return( $self );
}

sub as
{
    my $self = shift( @_ );
    my $os;
    if( ( !( @_ % 2 ) && !ref( $_[0] ) && ref( $_[1] ) eq 'HASH' ) ||
        ( ( @_ % 2 ) && !ref( $_[0] ) && ref( $_[1] ) ne 'HASH' ) )
    {
        $os = shift( @_ );
    }
    my $opts = $self->_get_args_as_hash( @_ );
    $os //= $opts->{os} || $^O;
    my $currentOS = $self->{os} || $^O;
    return( $self ) if( $os =~ /^(dos|mswin32|netware|symbian|win32)$/i && $currentOS =~ /^(dos|mswin32|netware|symbian|win32)$/i );
    local $URI::file::DEFAULT_AUTHORITY = undef;
    $opts->{volume} //= '';

    my( $volume, $parent, $file ) = $self->_spec_splitpath( $self->filename );
    my @dirs   = $self->_spec_splitdir( $parent );
    my $new_dirs = $self->_spec_catdir( [ @dirs ], $os );
    my $path = $self->_spec_catpath( $opts->{volume}, $new_dirs, $file, $os );
    return( $self->new( $path, os => $os, debug => $self->debug ) );
}

# This class does not convert to an HASH, but the TO_JSON method will convert to a string
sub as_hash { return( $_[0] ); }

sub atime { return( shift->finfo->reset->atime ); }

# sub auto_remove { return( shift->_set_get_boolean( 'auto_remove', @_ ) ); }
sub auto_remove
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $v = $self->_set_get_boolean( 'auto_remove', @_ );
        # We want a share repo safe across processes and threads
        my $file = $self->filename;
        my $repo_key = CORE::join( ';', ( ref( $self ) || $self ), "$file", $$, ( HAS_THREADS ? threads->tid : () ) );
        my $repo = Module::Generic::Global->new( 'files_to_remove' => $self, key => $repo_key ) ||
            die( Module::Generic::Global->error );
        if( $v )
        {
            $repo->set(1);
        }
        else
        {
            $repo->remove;
        }
    }
    return( $self->_set_get_boolean( 'auto_remove' ) );
}

sub autoflush
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $v = $self->_set_get_boolean( 'autoflush', @_ );
        my $fh = $self->opened;
        if( $fh && !$self->is_dir )
        {
            $fh->autoflush( $v );
        }
        return( $v );
    }
    return( $self->_set_get_boolean( 'autoflush' ) );
}

sub base_dir { return( shift->_make_abs( 'base_dir', @_ ) ); }

sub base_file { return( shift->_make_abs( 'base_file', @_ ) ); }

sub baseinfo
{
    my $self = shift( @_ );
    my $exts = $self->_get_args_as_array( @_ );
    my $path = $self->filename;
    my $dir_sep = $self->_os2sep;
    if( -d( $path ) || substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ) ) eq $dir_sep )
    {
        while( substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ) ) eq $dir_sep )
        {
            substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ), '' );
        }
        return( '' ) if( !CORE::length( $path ) );
        # my @dirs = $self->_spec_splitdir( $path );
        my( $vol, $parent, $me ) = $self->_spec_splitpath( $path );
        my $parent_path = $self->_spec_catpath( $vol, $parent );
        if( want( 'LIST' ) )
        {
            return( $me, $parent_path, '' );
        }
        else
        {
            return( $self->new_scalar( $me ) );
        }
    }
    else
    {
        # splitpath works both on files and directories
        my( $vol, $parent, $file ) = $self->_spec_splitpath( $path );
        my $suff;
        foreach my $ext ( @$exts )
        {
            $ext = ref( $ext ) eq 'Regexp' ? $ext : qr/\Q$ext\E$/i;
            if( $file =~ s/($ext)// )
            {
                $suff = $1;
                last;
            }
        }
        if( want( 'LIST' ) )
        {
            my $parent_path = $self->_spec_catpath( $vol, $parent );
            return( $file, $parent_path, $suff );
        }
        else
        {
            return( $self->new_scalar( $file ) );
        }
    }
}

sub basename { return( scalar( shift->baseinfo( @_ ) ) ); }

sub binmode { return( shift->_filehandle_method( 'binmode', 'file', @_ ) ); }

sub block_size { return( shift->finfo->reset->block_size ); }

sub blocking { return( shift->_filehandle_method( 'blocking', 'file', @_ ) ); }

sub blocks { return( shift->finfo->reset->blocks ); }

sub can_append
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    my $io = $self->opened;
    if( $self->is_dir )
    {
        return( -e( $file ) && -w( $file ) );
    }
    else
    {
        # File is not opened so we do not know if the file handle is writable
        return(0) if( !$io );
        my $flags;
        # try-catch
        local $@;
        eval
        {
            $flags = $io->fcntl( F_GETFL, 0 );
        };
        if( $@ )
        {
            return( $self->error( "An error occurred while trying to check if we can append to ", ( $self->is_dir ? 'directory' : 'file handle for ' ), " \"${file}\": $@" ) );
        }
        return( $flags & ( O_APPEND | O_RDWR ) );
    }
}

sub can_exec { return( shift->finfo->can_exec( @_ ) ); }

sub can_read
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    if( $self->is_dir )
    {
        return( $self->finfo->can_read );
    }
    else
    {
        my $opened = $self->opened // '';
        my $io;
        if( $opened )
        {
            $io = $opened;
        }
        else
        {
            $io = $self->open( @_ ) || return(0);
        }
        # $rv = $io->read( my $buff, 1024 );
        # try-catch
        local $@;
        my $flags;
        eval
        {
            $flags = $io->fcntl( F_GETFL, 0 );
        };
        if( $@ )
        {
            return( $self->error( "An error occurred while trying to check if we can read from ", ( $self->is_dir ? 'directory' : 'file handle for ' ), " \"${file}\": $@" ) );
        }

        my $v = ( ( $flags == O_RDONLY ) || ( $flags & ( O_RDONLY | O_RDWR ) ) );
        $v++ unless( $flags & O_ACCMODE );
        $io->close unless( $opened );
        return( $v );
    }
}

sub can_write
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    my $io = $self->opened;
    if( $self->is_dir )
    {
        return( -e( $file ) && -w( $file ) );
    }
    else
    {
        if( $io )
        {
            # try-catch
            local $@;
            my $flags;
            eval
            {
                $flags = $io->fcntl( F_GETFL, 0 );
            };
            if( $@ )
            {
                return( $self->error( "An error occurred while trying to check if we can write to ", ( $self->is_dir ? 'directory' : 'file handle for ' ), " \"${file}\": $@" ) );
            }
            warn( "Error getting the file handle flags: ", $io->error ) if( !defined( $flags ) );
            return( $self->pass_error( $io->error ) ) if( !defined( $flags ) );
            my $bits = ( O_APPEND | O_WRONLY | O_CREAT | O_RDWR );
            return( $flags & ( O_APPEND | O_WRONLY | O_CREAT | O_RDWR ) );
        }
        elsif( $self->finfo->can_write )
        {
            return(1);
        }
        # File is not opened so we do not know if the file handle is writable
        return(0);
    }
}

sub canonpath
{
    my $self = shift( @_ );
    my $os   = shift( @_ ) || $self->{os} || $^O;
    # return( URI::file->new( $self->filename )->file( $os ) );
    return( $self->_uri_file_class->new( $self->filename )->file( $os ) );
}

sub changed
{
    my $self = shift( @_ );
    if( @_ )
    {
        return( $self->_set_get_scalar( 'changed', @_ ) );
    }
    my $time = $self->_set_get_scalar( 'changed' );
    my $file = $self->filename;
    if( !$time && !-e( $file ) )
    {
        return(0);
    }
    elsif( !$time && -e( $file ) )
    {
        return(1);
    }
    return( $time != [CORE::stat( $file )]->[9] );
}

sub checksum_md5
{
    my $self = shift( @_ );
    return( $self->error( "File ", $self->filename, " does not exist." ) ) if( !$self->exists );
    return( $self->error( "File ", $self->filename, " is not a file." ) ) if( !$self->is_file );
    if( $self->_load_class( 'Crypt::Digest::MD5' ) )
    {
        return( Crypt::Digest::MD5::md5_file_hex( $self->filename ) );
    }
    else
    {
        $self->_load_class( 'Digest::MD5' ) || return( $self->pass_error );
        my $md5 = Digest::MD5->new;
        my $is_opened = $self->is_opened;
        my $fh;
        if( $is_opened )
        {
            my $fname = $self->filename;
            my $clone = $self->new( "$fname" ) || return( $self->pass_error );
            $fh = $clone->open( '<', { binmode => 'raw' } ) || return( $self->pass_error( $clone->error ) );
        }
        else
        {
            $fh = $self->open( '<', { binmode => 'raw' } ) || return( $self->pass_error );
        }
        # try-catch
        local $@;
        eval
        {
            $md5->addfile( $fh );
        };
        $fh->close;
        if( $@ )
        {
            return( $self->error( "Error adding file handle $fh to \$md5->addfile: $@" ) );
        }
        return( $md5->hexdigest );
    }
}

sub checksum_sha256
{
    my $self = shift( @_ );
    return( $self->error( "File ", $self->filename, " does not exist." ) ) if( !$self->exists );
    return( $self->error( "File ", $self->filename, " is not a file." ) ) if( !$self->is_file );
    if( $self->_load_class( 'Crypt::Digest::SHA256' ) )
    {
        return( Crypt::Digest::SHA256::sha256_file_hex( $self->filename ) );
    }
    else
    {
        $self->_load_class( 'Digest::SHA' ) || return( $self->pass_error );
        my $sha = Digest::SHA->new(256);
        my $is_opened = $self->is_opened;
        my $fh;
        if( $is_opened )
        {
            my $fname = $self->filename;
            my $clone = $self->new( "$fname" ) || return( $self->pass_error );
            $fh = $clone->open( '<', { binmode => 'raw' } ) || return( $self->pass_error( $clone->error ) );
        }
        else
        {
            $fh = $self->open( '<', { binmode => 'raw' } ) || return( $self->pass_error );
        }
        # try-catch
        local $@;
        eval
        {
            $sha->addfile( $fh );
        };
        $fh->close;
        if( $@ )
        {
            return( $self->error( "Error adding file handle $fh to \$md5->addfile: $@" ) );
        }
        return( $sha->hexdigest );
    }
}

sub checksum_sha512
{
    my $self = shift( @_ );
    return( $self->error( "File ", $self->filename, " does not exist." ) ) if( !$self->exists );
    return( $self->error( "File ", $self->filename, " is not a file." ) ) if( !$self->is_file );
    if( $self->_load_class( 'Crypt::Digest::SHA512' ) )
    {
        return( Crypt::Digest::SHA512::sha512_file_hex( $self->filename ) );
    }
    else
    {
        $self->_load_class( 'Digest::SHA' ) || return( $self->pass_error );
        my $sha = Digest::SHA->new(512);
        my $is_opened = $self->is_opened;
        my $fh;
        if( $is_opened )
        {
            my $fname = $self->filename;
            my $clone = $self->new( "$fname" ) || return( $self->pass_error );
            $fh = $clone->open( '<', { binmode => 'raw' } ) || return( $self->pass_error( $clone->error ) );
        }
        else
        {
            $fh = $self->open( '<', { binmode => 'raw' } ) || return( $self->pass_error );
        }
        # try-catch
        local $@;
        eval
        {
            $sha->addfile( $fh );
        };
        $fh->close;
        if( $@ )
        {
            return( $self->error( "Error adding file handle $fh to \$md5->addfile: $@" ) );
        }
        return( $sha->hexdigest );
    }
}

sub chdir
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    return( $self->error( "File \"${file}\" is not a directory, so you cannot use chdir." ) ) if( !$self->is_dir );
    my $curr = $self->cwd;
    CORE::chdir( $file ) || return( $self->error( "Cannot chdir to directory \"${file}\": $!" ) );
    $self->_prev_cwd( $curr );
    return( $self );
}

sub child
{
    my $self = shift( @_ );
    my $file = shift( @_ );
    return( $self->error( "No child was provided for our filename \"", $self->filename, "\"." ) ) if( !defined( $file ) || !CORE::length( $file ) );
    my $new;
    my $path = $self->filename;
    my $dir_sep = $self->_os2sep;
    my( $vol, $dir, $this ) = $self->_spec_splitpath( $path );
    if( -d( $path ) || substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ) ) eq $dir_sep )
    {
        while( substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ) ) eq $dir_sep )
        {
            substr( $path, -CORE::length( $dir_sep ), CORE::length( $dir_sep ), '' );
        }
    }
    $new = $self->_spec_catpath( $vol, $path, $file );
    # We do not resolve the overall file path, because the user may depend on what he/she provided us initially, or here as a child
    return( $self->new( $new, { resolved => 1, os => $self->{os}, debug => $self->debug } ) );
}

sub children
{
    my $self = shift( @_ );
    # It does not exist yet, we return an empty array.
    if( !$self->exists )
    {
        require Module::Generic::Array;
        return( Module::Generic::Array->new );
    }
    elsif( !$self->is_directory )
    {
        return( $self->error( "children() can only be called on a directory." ) );
    }
    $self->open || return( $self->pass_error );
    my @files = $self->read( exclude_invisible => 1, as_object => 1 );
    return( $self->pass_error ) if( !scalar( @files ) && $self->error );
    require Module::Generic::Array;
    my $all = Module::Generic::Array->new( \@files );
    $self->close;
    return( $all );
}

sub chmod
{
    my $self = shift( @_ );
    my $this = shift( @_ );
    return( $self->error( "No mode was provided for file \"", $self->filename, "\"." ) ) if( !defined( $this ) || !CORE::length( $this ) );
    my $mode;
    if( $this =~ /^\d+$/ )
    {
        $mode = CORE::substr( $this, 0, 1 ) eq '0' ? oct( $this ) : $this;
    }
    elsif( $this =~ /^[augo]+[=+-][rwx]+/ )
    {
        # Credits: David Golden for this nifty code borrowed from Path::Tiny
        $mode = $self->finfo->reset->mode;
        foreach my $def ( CORE::split( /,[[:blank:]\h]*/, $this ) )
        {
            if( /^(?<who>[augo]+)(?<what>[=+-])(?<perms>[rwx]+)$/ )
            {
                my $ref = { %+ };
                $ref->{who} =~ s/a/ugo/g;
                foreach my $w ( CORE::split( //, $ref->{who} ) )
                {
                    my $p = 0;
                    $p |= $MODE_BITS->{ "${w}$_" } for( CORE::split( //, $ref->{perms} ) );
                    if ( $ref->{what} eq '=' )
                    {
                        $mode = ( $mode & ~$MODE_BITS->{ "${w}m" } ) | $p;
                    }
                    else
                    {
                        $mode = $ref->{what} eq '+' ? ( $mode | $p ) : ( $mode & ~$p );
                    }
                }
            }
            else
            {
                warn( "Relative mode definition \"$def\" is malformed." ) if( warnings::enabled( 'Module::Generic' ) );
            }
        }
    }
    my $file = $self->filename;
    CORE::chmod( $mode, $file ) || return( $self->error( sprintf( "An error occurred while changing mode for file \"$file\" to %o: $!", $mode ) ) );
    $self->finfo->reset;
    return( $self );
}

sub chown
{
    my $self = shift( @_ );
    my( $uid, $gid ) = @_;
    my $f = $self->filename;
    my $what = $self->is_dir ? 'directory' : 'file';
    # try-catch
    local $@;
    my $rv;
    eval
    {
        $rv = CORE::chown( $uid, $gid, "$f" );
    };
    if( $@ )
    {
        return( $self->error( "Unable to chown ${what} $f: $@" ) );
    }
    return( $rv );
}

sub cleanup { return( shift->_set_get_boolean( 'auto_remove', @_ ) ); }

sub close
{
    my $self = shift( @_ );
    my $io = $self->opened || return( $self );
    if( $self->is_file )
    {
        my $fd = $io->fileno;
        $io->close;
        # We use the file as the universal key, just like flock locks the file on its inode
        my $repo_key = $self->filepath;
        my $repo = Module::Generic::Global->new( 'fd_locks' => CORE::ref( $self ), key => "$repo_key" ) ||
            return( $self->pass_error( Module::Generic::Global->error ) );
        # Clear any lock state
        $repo->remove;
        # Clear instance lock state
        $self->locked(0);
    }
    $self->opened( undef );
    return( $self );
}

sub code
{
    my $self = shift( @_ );
    if( @_ )
    {
        return( $self->_set_get_number( 'code', @_ ) );
    }
    else
    {
        $self->finfo->reset;
        my $code = $self->_set_get_number( 'code' );
        if( $self->exists )
        {
            if( $self->is_dir )
            {
                if( !$self->finfo->can_exec )
                {
                    $code = 403; # Forbidden
                }
            }
            else
            {
                if( !$self->changed )
                {
                    $code = 304; # Not modified
                }
                elsif( !$self->finfo->can_read )
                {
                    $code = 403; # Forbidden
                }
                elsif( $self->is_empty )
                {
                    if( $code == 201 )
                    {
                        # ok then
                    }
                    else
                    {
                        $code = 204; # no content
                    }
                }
            }
        }
        else
        {
            # Unless it has been removed
            unless( $code == 410 )
            {
                $code = 404; # Not found
            }
        }
        return( Module::Generic::Number->new( $code ) );
    }
}

sub collapse { return( shift->_set_get_boolean( 'collapse', @_ ) ); }

# RFC 3986 section 5.2.4
# This is aimed for web URI initially, but is also used for filesystems in a simple way
sub collapse_dots
{
    my $self = shift( @_ );
    my $path = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    # To avoid warnings
    $opts->{separator} //= '';
    # A path separator is provided when dealing with filesystem and not web URI
    # We use this to know what to return and how to behave
    my $sep  = CORE::length( $opts->{separator} ) ? $opts->{separator} : '/';
    return( '' ) if( !CORE::length( $path ) );
    # my $u = $opts->{separator} ? URI::file->new( $path ) : URI->new( $path );
    my $u = $opts->{separator} ? $self->_uri_file_class->new( $path ) : URI->new( $path );
    $u->path( $path ) if( $path =~ /^[[:blank:]\h]+/ || $path =~ /[[:blank:]\h]+$/ );
    # unless( CORE::index( "$u", '.' ) != -1 || CORE::index( "$u", '..' ) != -1 )
    unless( $u =~ /(?:(?:(?:^|\/)\.{1,2}\/)|(?:\/\.{1,2}(?:\/|$)))/ )
    {
        return( $u );
    }
    my( @callinfo ) = caller;
    $path = $opts->{separator} ? $u->file( $self->{os} || $^O ) : $u->path;
    my @new = ();
    my $len = CORE::length( $path );

    # "If the input buffer begins with a prefix of "../" or "./", then remove that prefix from the input buffer"
    if( substr( $path, 0, 2 ) eq ".${sep}" )
    {
        substr( $path, 0, 2 ) = '';
    }
    elsif( substr( $path, 0, 3 ) eq "..${sep}" )
    {
        substr( $path, 0, 3 ) = '';
    }
    # "if the input buffer begins with a prefix of "/./" or "/.", where "." is a complete path segment, then replace that prefix with "/" in the input buffer"
    elsif( substr( $path, 0, 3 ) eq "${sep}.${sep}" )
    {
        substr( $path, 0, 3 ) = $sep;
    }
    elsif( substr( $path, 0, 2 ) eq "${sep}." && 2 == $len )
    {
        substr( $path, 0, 2 ) = $sep;
    }
    elsif( $path eq '..' || $path eq '.' )
    {
        $path = '';
    }
    elsif( $path eq $sep )
    {
        return( $u );
    }

    # -1 is used to ensure trailing blank entries do not get removed
    my @segments = CORE::split( "\Q$sep\E", $path, -1 );
    for( my $i = 0; $i < scalar( @segments ); $i++ )
    {
        my $segment = $segments[$i];
        # "if the input buffer begins with a prefix of "/../" or "/..", where ".." is a complete path segment, then replace that prefix with "/" in the input buffer and remove the last segment and its preceding "/" (if any) from the output buffer"
        if( $segment eq '..' )
        {
            pop( @new );
        }
        elsif( $segment eq '.' )
        {
            next;
        }
        else
        {
            push( @new, ( defined( $segment ) ? $segment : '' ) );
        }
    }
    # Finally, the output buffer is returned as the result of remove_dot_segments.
    my $new_path = CORE::join( $sep, @new );
    # substr( $new_path, 0, 0 ) = $sep unless( substr( $new_path, 0, 1 ) eq '/' );
    substr( $new_path, 0, 0 ) = $sep unless( $self->_spec_file_name_is_absolute( $new_path ) );
    if( $opts->{separator} )
    {
        # $u = URI::file->new( $new_path );
        $u = $self->_uri_file_class->new( $new_path );
    }
    else
    {
        $u->path( $new_path );
    }
    return( $u );
}

sub contains
{
    my $self = shift( @_ );
    my $this = shift( @_ );
    return( $self->error( "Can only call contains on a directory." ) ) if( !$self->is_dir );
    unless( $self->_is_object( $this ) && $self->_is_a( $this => 'Module::Generic::File' )  )
    {
        if( ref( $this ) && !overload::Method( $this, '""' ) )
        {
            return( $self->error( "I was expecting a string or a stringifyable object, but instead I got '$this'." ) );
        }
        $this = $self->new( "$this", os => $self->{os} ) || return( $self->pass_error );
    }
    my $file = $self->filepath;
    my $kid  = $this->filepath;
    my $dir_sep = $self->_os2sep;
    return( CORE::index( $kid, "${file}${dir_sep}" ) == 0 ? $self->true : $self->false );
}

sub content
{
    my $self = shift( @_ );
    my $a = $self->new_array;
    return( $a ) if( !$self->exists );
    my $opts = $self->_get_args_as_hash( @_ );
    my $file = $self->filepath;
    my $opened = $self->opened;
    my $io;
    my $pos;
    if( $self->is_dir )
    {
        if( $opened )
        {
            $io = $opened;
            $pos = $io->tell;
            $io->rewind || return( $self->error( "Unable to position ourself at the top of the directory \"${file}\": $!" ) );
        }
        else
        {
            # $io = $self->open( $opts ) || return( $self->pass_error );
            if( !( $io = $self->open( $opts ) ) )
            {
                return( $self->pass_error );
            }
        }
        my $vol = $self->volume;
        $a = $self->new_array( [ map( $self->_spec_catpath( $vol, $file, $_ ), grep{ !/^\.{1,2}$/ } $io->read ) ] );
        local $@;
        # Put it back where it was
        eval
        {
            $io->seek( $pos ) if( defined( $pos ) );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error has occurred while trying to get the content for \"${file}\": $@" ) );
        }
    }
    else
    {
        if( $opened )
        {
            $io = $opened;
            # Prevent error of reading on a non-readable file handle
            return( $a ) if( !$self->can_read );
            $pos = $io->tell;
            my $rv;
            # try-catch
            local $@;
            eval
            {
                $rv = $io->seek(0,0);
            };
            if( $@ )
            {
                return( $self->error( "An unexpected error has occurred while trying to get the content for \"${file}\": $@" ) );
            }
            return( $self->error( "Unable to position ourself at the top of the file \"${file}\": $!" ) ) if( !$rv );
        }
        else
        {
            $io = $self->open( '<', $opts ) || return( $self->pass_error );
        }
        $a = $self->new_array( [ $io->getlines ] );
        eval
        {
            $io->seek( $pos, Fcntl::SEEK_SET ) if( defined( $pos ) );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error has occurred while trying to get the content for \"${file}\": $@" ) );
        }
    }
    $io->close unless( $opened );
    return( $a );
}

sub content_objects
{
    my $self = shift( @_ );
    return( $self->error( "This method \"content_objects\" can only be used on directories." ) ) if( !$self->is_dir );
    my $ref = $self->content;
    return( $self->error( "Array provided is not an array reference or an array object." ) ) if( !$self->_is_array( $ref ) );
    unless( $self->_is_a( $ref, 'Module::Generic::Array' ) )
    {
        $ref = $self->new_array( $ref ) || return( $self->pass_error );
    }
    my $new = $ref->map(sub
    {
        return( $self->new( $_, { os => $self->{os} } ) );
    });
    return( $new );
}

sub copy { return( shift->_move_or_copy( copy => @_ ) ); }

sub cp { return( shift->copy( @_ ) ); }

sub ctime { return( shift->finfo->reset->ctime ); }

sub cwd
{
    my $cwd = URI::file->cwd;
    my $u;
    if( substr( $cwd, 0, 7 ) eq 'file://' )
    {
        $u = URI->new( $cwd );
    }
    else
    {
        $u = URI::file->new( $cwd );
    }
    return( __PACKAGE__->new( $u->file( $^O ) ) );
}

sub delete
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    my $rv;
    if( $self->is_dir )
    {
        # try-catch
        local $@;
        eval
        {
            $rv = CORE::rmdir( $file );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error has occurred while trying to remove ", ( $self->is_dir ? 'directory' : 'file' ), " \"${file}\": $@" ) );
        }
        return( $self->error( "Unable to remove directory \"${file}\": $!" ) ) if( !$rv );
    }
    else
    {
        # try-catch
        local $@;
        eval
        {
            $rv = CORE::unlink( $file );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error has occurred while trying to remove ", ( $self->is_dir ? 'directory' : 'file' ), " \"${file}\": $@" ) );
        }
        return( $self->error( "Unable to remove file \"${file}\": $!" ) ) if( !$rv );
    }
    $self->code(410); # Gone
    $self->finfo->reset;
    return( $self );
}

sub dev_null { return( ref( $_[0] ) ? $_[0]->_spec_devnull( { os => $_[0]->{os} } ) : shift->_spec_devnull ); }

sub devnull { return( shift->dev_null ); }

sub device { return( shift->finfo->reset->device ); }

sub digest
{
    my $self = shift( @_ );
    my $algo;
    $algo = shift( @_ ) if( !ref( $_[0] ) );
    my $opts = $self->_get_args_as_hash( @_ );
    if( !$self->_is_class_loadable( 'Digest' ) )
    {
        return( $self->error( "Module Digest, which is required for this method, is not installed on your system." ) );
    }
    $self->_load_class( 'Digest' ) || return( $self->pass_error );
    $opts->{algo} //= $algo // 'SHA-256';
    $opts->{algo} = 'SHA-256' if( $opts->{algo} eq 'SHA' );
    if( $opts->{algo} =~ /^([a-zA-Z]+)(\d{1,3})$/ )
    {
        $opts->{algo} = uc( $1 . '-' . $2 );
    }
    $opts->{format} //= 'hex';
    $opts->{format} = lc( $opts->{format} );
    $opts->{algo} = uc( $opts->{algo} );
    my $file = $self->filename;
    my $fh = $self->handle || return( $self->pass_error );
    $fh->seek(0,0);
    # $fh->binmode;
    my $d = Digest->new( $opts->{algo} ) ||
        return( $self->error( "Unable to instantiate an Digest object: $!" ) );
    $d->addfile( $fh );
    my $rv;
    if( $opts->{format} eq 'binary' )
    {
        # try-catch
        local $@;
        eval
        {
            $rv = $d->digest;
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error occurred while trying to get the digest with algorithm \"$opts->{algo}\" for file \"${file}\": $@" ) );
        }
    }
    elsif( $opts->{format} eq 'hex' || $opts->{format} eq 'hexdigest' )
    {
        # try-catch
        local $@;
        eval
        {
            $rv = $d->hexdigest;
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error occurred while trying to get the digest with algorithm \"$opts->{algo}\" for file \"${file}\": $@" ) );
        }
    }
    elsif( $opts->{format} eq 'base64' || 
           $opts->{format} eq 'b64' || 
           $opts->{format} eq 'base64digest' ||
           $opts->{format} eq 'b64digest' )
    {
        # try-catch
        local $@;
        eval
        {
            $rv = $d->base64digest;
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error occurred while trying to get the digest with algorithm \"$opts->{algo}\" for file \"${file}\": $@" ) );
        }
    }
    else
    {
        return( $self->error( "Unknown format \"$opts->{format}\" provided to get the digest (cryptographic hash) of \"${file}\"." ) );
    }
    return( $rv );
}

sub dirname { return( shift->parent ); }

sub empty
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    if( $self->is_dir )
    {
        return( $self->rmtree( @_ ) );
    }
    else
    {
        my $opened = $self->opened;
        my $io;
        if( $opened )
        {
            return( $self->error( "Unable to read from opened file \"${file}\"." ) ) if( !$self->can_read );
            return( $self->error( "Unable to write to opened file \"${file}\"." ) ) if( !$self->can_write );
            # Because of system portability issues with truncate, we use try-catch
            # try-catch
            local $@;
            eval
            {
                $io = $opened;
                $io->seek(0,0);
                $io->truncate( $io->tell );
            };
            if( $@ )
            {
                return( $self->error( "Unable to seek and truncate file \"${file}\": $@" ) );
            }
        }
        else
        {
            # No need to do more than this to empty
            $io = $self->open( '>' ) || return( $self->pass_error );
            $io->close;
        }
    }
    return( $self );
}

sub eof { return( shift->_filehandle_method( 'eof', 'file', @_ ) ); }

sub exists { return( shift->finfo->exists ); }

sub extension
{
    my $self = shift( @_ );
    return( '' ) if( $self->is_dir );
    my $file = $self->filepath;
    if( @_ )
    {
        my $new = shift( @_ ); # It could be empty if the user wanted to remove the extension
        $new //= '';
        if( CORE::length( $new ) )
        {
            $file =~ s/\.(\w+)$/\.${new}/;
        }
        else
        {
            $file =~ s/\.(\w+)$//;
        }
        return( $self->new( $file,
            debug     => $self->debug,
            base_dir  => $self->base_dir,
            base_file => $self->base_file,
            os        => $self->{os},
        ) );
    }
    else
    {
        my $ext = ( $file =~ /\.(\w+)$/ )[0] || '';
        return( $self->new_scalar( $ext ) );
    }
}

sub extensions
{
    my $self = shift( @_ );
    if( @_ )
    {
        return( $self ) if( $self->is_dir );
        my $extensions = shift( @_ ); # It could be empty if the user wanted to remove the extension
        $extensions //= '';
        my $parent = $self->parent;
        my $base = $self->basename;
        my @parts = split( /\./, $base );
        my $top = shift( @parts );
        my $new = $parent->child( length( $extensions ) ? join( '.', $top, $extensions ) : $top );
        return( $new );
    }
    else
    {
        my $a = $self->new_array;
        # Return empty if this is a directory
        return( $a ) if( $self->is_dir );
        my $base = $self->basename;
        my @parts = split( /\./, $base );
        shift( @parts );
        $a = $self->new_array( \@parts );
        return( $a );
    }
}

sub fcntl { return( shift->_filehandle_method( 'fcntl', 'file', @_ ) ); }

sub fdopen { return( shift->_filehandle_method( 'fdopen', 'file', @_ ) ); }

sub file
{
    if( Scalar::Util::blessed( $_[0] ) && $_[0]->isa( __PACKAGE__ ) )
    {
        # file( $file_obj );
        # file( $file_obj, $options_hash_ref );
        # file( $file_obj, %options );
        if( scalar( @_ ) == 1 ||
            ( scalar( @_ ) == 2 && ref( $_[1] ) eq 'HASH' ) || 
            ( scalar( @_ ) > 2 && !( ( scalar( @_ ) - 1 ) % 2 ) ) )
        {
            return( __PACKAGE__->new( @_ ) );
        }
        # $obj->file( $file_obj );
        # $obj->file( $file_obj, $options_hash_ref );
        # $obj->file( $file_obj, %options );
        elsif( Scalar::Util::blessed( $_[1] ) && $_[1]->isa( __PACKAGE__ ) )
        {
            return( shift->new( @_ ) );
        }
        # $obj->file( '/some/file' );
        # $obj->file( '/some/file', $options_hash_ref );
        # $obj->file( '/some/file', %options );
        # $obj->file( $stringifyable_object );
        # $obj->file( $stringifyable_object, $options_hash_ref );
        # $obj->file( $stringifyable_object, %options );
        elsif( ( !ref( $_[1] ) || 
                 ( ref( $_[1] ) && overload::Method( $_[1], '""' ) )
               )
               &&
               (
                 scalar( @_ ) == 2 ||
                 # there is more than 2 parameters and what follows is an has of options
                 ( scalar( @_ ) > 2 && 
                   ( !( ( scalar( @_ ) - 2 ) % 2 ) || ref( $_[2] ) eq 'HASH' )
                 )
               ) )
        {
            return( shift->new( @_ ) );
        }
        else
        {
            return( $_[0]->error( "Unknown set of parameters: '", CORE::join( "', '", @_ ), "'." ) );
        }
    }
    else
    {
        return( __PACKAGE__->new( @_ ) );
    }
}

sub filehandle { return( shift->handle( @_ ) ); }

sub filename
{
    my $self = shift( @_ );
    my $newfile;
    if( @_ )
    {
        $newfile = shift( @_ );
        return( $self->error( "New file provided, but it was an empty string." ) ) if( !defined( $newfile ) || !CORE::length( $newfile ) );
    }

    if( defined( $newfile ) )
    {
        my $base_dir = $self->base_dir;
        my $dir_sep  = $self->_os2sep;
        $base_dir .= $dir_sep unless( substr( $base_dir, -CORE::length( $dir_sep ), CORE::length( $dir_sep ) ) eq $dir_sep );
        # Resolve the path if there is any link
        my $already_resolved = $self->resolved;
        my $resolved;
        if( !$already_resolved && ( $resolved = $self->resolve( $newfile ) ) )
        {
            $newfile = $resolved;
            $self->resolved(1);
        }

        if( substr( $newfile, 0, 7 ) eq 'file://' )
        {
            $newfile = URI->new( $newfile )->file;
        }

        # If we provide a string for the abs() method it works on Unix, but not on Windows
        # By providing an object, we make it work
        unless( $self->_spec_file_name_is_absolute( $newfile ) )
        {
            # $newfile = URI::file->new( $newfile )->abs( URI::file->new( $base_dir ) )->file( $^O );
            $newfile = $self->_uri_file_abs( $newfile, $base_dir );
        }
        if( $self->{collapse} )
        {
            $self->{filename} = $self->collapse_dots( $newfile, { separator => $dir_sep })->file( $self->_uri_file_os_map( $self->{os} ) || $^O );
        }
        else
        {
            # $self->{filename} = URI::file->new( $newfile )->file( $^O );
            $self->{filename} = $self->_uri_file_new( $newfile );
        }
        if( $self->{_is_utf8} && !Encode::is_utf8( "$self->{filename}" ) )
        {
            $self->{filename} = Encode::decode_utf8( $self->{filename} );
        }

        # It potentially does not exist
        my $finfo = $self->finfo( $newfile );
        if( !$finfo->exists )
        {
            $self->code(404);
        }
        else
        {
            $self->code(200);
        }
        # Force to create new Apache2::SSI::URI object
    }
    return( $self->{filename} );
}

sub fileno { return( shift->_filehandle_method( 'fileno', 'file', @_ ) ); }

## Alias
sub filepath { return( shift->filename( @_ ) ); }

sub find
{
    my $self = shift( @_ );
    my $cb;
    $cb = pop( @_ ) if( ref( $_[-1] ) eq 'CODE' );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "Can only call find on a directory." ) ) if( !$self->is_dir );
    return( $self->error( "No callback code reference was provided." ) ) if( !defined( $cb ) && ( !CORE::exists( $opts->{callback} ) || ( CORE::exists( $opts->{callback} ) && ref( $opts->{callback} ) ne 'CODE' ) ) );
    $opts->{method} //= 'find';
    return( $self->error( "Unsupported method '$opts->{method}'. Use either 'find' or 'finddepth'." ) ) if( $opts->{method} ne 'find' && $opts->{method} ne 'finddepth' );
    $cb //= delete( $opts->{callback} );
    if( !$self->_is_class_loadable( 'File::Find' ) )
    {
        return( $self->error( "File::Find is required, but is not installed in your system." ) );
    }
    $self->_load_class( 'File::Find' ) || return( $self->pass_error );
    my $dir = $self->filepath;
    my $p = +{ map( ( CORE::exists( $opts->{ $_ } ) ? ( $_ => $opts->{ $_ } ) : () ), qw( bydepth dangling_symlinks follow follow_fast follow_skip no_chdir postprocess preprocess untaint untaint_pattern untaint_skip ) ) };
    $p->{wanted} = sub
    {
        local $_ = $self->new( $File::Find::name, { base_dir => $File::Find::dir, os => $self->{os} } ) || return( $self->pass_error );
        $cb->( $_ );
    };
    my $cwd = $self->cwd();
    my $skip = {};
    # It can be files or directories to skip
    if( $opts->{skip} )
    {
        return( $self->error( "Parameter \"skip\" was provided, but it is not an array reference." ) ) if( ( Scalar::Util::reftype( $opts->{skip} ) // '' ) ne 'ARRAY' );
        foreach my $f ( @{$opts->{skip}} )
        {
            my $this = file( $f );
            $skip->{ "$this" } = $this;
        }
    }

    $p->{preprocess} = sub
    {
        my @files = @_;
        my $curr_dir = $File::Find::dir;
        for( my $i = 0; $i <= $#files; $i++ )
        {
            my $curr_file = CORE::join( '/', $curr_dir, $files[$i] );
            if( CORE::exists( $skip->{ $curr_file } ) || $files[$i] CORE::eq '.' || $files[$i] CORE::eq '..' )
            {
                CORE::splice( @files, $i, 1 );
                $i--;
            }
        }
        @files = sort( @files ) if( $opts->{sort} );
        return( @files );
    };

    # try-catch
    local $@;
    eval
    {
        if( $opts->{method} eq 'finddepth' )
        {
            File::Find::finddepth( $p, $dir );
        }
        else
        {
            File::Find::find( $p, $dir );
        }
    };
    if( $@ )
    {
        return( $self->error( "An unexpected error has occurred in File::Find::$opts->{method}(): $@" ) );
    }
    return( $self );
}

sub finddepth
{
    my $self = shift( @_ );
    my $cb;
    $cb = pop( @_ ) if( ref( $_[-1] ) eq 'CODE' );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{method} = 'finddepth';
    return( $self->find( $opts, $cb ) );
}

sub finfo
{
    my $self = shift( @_ );
    my $newfile;
    if( @_ )
    {
        $newfile = shift( @_ );
        return( $self->error( "New file path specified but is an empty string." ) ) if( !defined( $newfile ) || !CORE::length( $newfile ) );
    }
    elsif( !$self->{finfo} )
    {
        $newfile = $self->filename;
        return( $self->error( "No file path set. This should not happen." ) ) if( !defined( $newfile ) || !CORE::length( $newfile ) );
    }

    if( defined( $newfile ) )
    {
        $self->{finfo} = Module::Generic::Finfo->new( $newfile, debug => $self->debug );
        return( $self->pass_error( Module::Generic::Finfo->error ) ) if( !$self->{finfo} );
    }
    return( $self->{finfo} );
}

# Get the flags in effect after the file was opened
sub flags
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    my $io = $self->opened;
    return(0) if( $self->is_dir || !$io || lc( $^O ) eq 'win32' || lc( $^O ) eq 'mswin32' );
    my $flags;
    # try-catch
    local $@;
    eval
    {
        # force numeric context
        $flags = ( 0 + $io->fcntl( F_GETFL, 0 ) );
    };
    if( $@ )
    {
        warn( "An error occurred while trying to get flags for opened file \"${file}\": $@" ) if( warnings::enabled( 'Module::Generic' ) );
        return(0);
    }
    return( $flags );
}

sub flatten
{
    my $self = shift( @_ );
    my $path = $self->resolved ? $self : $self->resolve( @_ );
    return( $self->pass_error ) if( !defined( $path ) );
    my $dir_sep = $self->_os2sep;
    return( $self->new( $self->collapse_dots( "$path", { separator => $dir_sep } )->file( $self->{os} || $^O ), { os => $self->{os} } ) );
}

sub flock { return( shift->_filehandle_method( 'flock', 'file', @_ ) ); }

sub flush { return( shift->_filehandle_method( 'flush', 'file', @_ ) ); }

sub format_write { return( shift->_filehandle_method( 'format_write', 'file', @_ ) ); }

sub fragments { return( shift->split( remove_leading_sep => 1 ) ); }

sub getc { return( shift->_filehandle_method( 'getc', 'file', @_ ) ); }

# sub getline { return( shift->_filehandle_method( 'getline', 'file', @_ ) ); }
sub getline
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{chomp} //= 0;
    my $l = $self->_filehandle_method( 'getline', 'file' );
    return if( !defined( $l ) );
    chomp( $l ) if( $opts->{chomp} );
    return( $l );
}

sub getlines { return( shift->_filehandle_method( 'getlines', 'file', @_ ) ); }

sub gid { return( shift->finfo->reset->gid ); }

sub glob
{
    my $self = shift( @_ );
    my $opts = {};
    $opts = pop( @_ ) if( @_ && ref( $_[-1] ) eq 'HASH' );
    my $os = $self->{os} || $^O;
    my $path = $self->filename;
    my $pattern;
    if( scalar( @_ ) )
    {
        # pattern provided, if any, must be a regular string
        return( $self->error( "Unsupported pattern provided ($_[0]). It must be a regular scalar, but instead is '", overload::StrVal( $_[0] ), "'" ) ) if( ref( $_[0] ) );
        $pattern = shift( @_ );
    }
    my $make_objects = ( exists( $opts->{object} ) ? CORE::delete( $opts->{object} ) : 1 );
    my $flags;
    # Parameters have been provided, so we set the flags.
    if( scalar( keys( %$opts ) ) && $os !~ /^(mswin32|win32|vms|riscos)$/i )
    {
        $opts->{brace} //= 0;
        # Expand expression starting with ~ to user home directory
        $opts->{expand} //= 1;
        $opts->{no_case} //= 0;
        $opts->{no_magic} //= 0;
        $flags = 0;
        $flags |= &File::Glob::GLOB_NOCASE if( $opts->{no_case} );
        if( exists( $opts->{sort} ) )
        {
            # By default, File::Glob sort the files, but you can speed it up by providing 'sort' with a false value to indicate it not to do any sorting.
            if( $opts->{sort} )
            {
                $flags |= &File::Glob::GLOB_ALPHASORT;
            }
            else
            {
                $flags |= &File::Glob::GLOB_NOSORT;
            }
        }
        $flags |= &File::Glob::GLOB_BRACE if( $opts->{brace} );
        $flags |= &File::Glob::GLOB_NOMAGIC if( $opts->{no_magic} );
        $flags |= &File::Glob::GLOB_TILDE if( $opts->{expand} );
    }
    # Those do not work in virtualisation
    if( $os eq $^O )
    {
        if( Wanted::want( 'LIST' ) )
        {
            my @files;
            if( $os =~ /^(mswin32|win32|vms|riscos)$/i )
            {
                $self->_load_class( 'File::DosGlob' ) || return( $self->pass_error );
                @files = File::DosGlob::glob( ( $self->is_dir && defined( $pattern ) ) ? CORE::join( $OS2SEP->{ lc( $os ) }, $path, $pattern ) : $path );
            }
            else
            {
                @files = &File::Glob::bsd_glob( ( ( $self->is_dir && defined( $pattern ) ) ? CORE::join( $OS2SEP->{ lc( $os ) }, $path, $pattern ) : $path ), ( ( defined( $flags ) && $flags != 0 ) ? $flags : () ) );
                return( $self->error( "Error globbing with pattern '", ( defined( $pattern ) ? $pattern : $path ), "': $!" ) ) if( !scalar( @files ) && &File::Glob::GLOB_ERROR );
            }

            if( $make_objects )
            {
                for( my $i = 0; $i < scalar( @files ); $i++ )
                {
                    my $f = $self->new( $files[$i] ) || do
                    {
                        # Somehow, we failed at creating an object for this file, so we skip it.
                        CORE::splice( @files, $i, 1 );
                        $i--;
                        next;
                    };
                    $files[$i] = $f;
                }
            }
            return( @files );
        }
        else
        {
            if( $os =~ /^(mswin32|win32|vms|riscos)$/i )
            {
                $self->_load_class( 'File::DosGlob' ) || return( $self->pass_error );
                $path = File::DosGlob::glob( ( $self->is_dir && defined( $pattern ) ) ? CORE::join( $OS2SEP->{ lc( $os ) }, $path, $pattern ) : $path );
            }
            else
            {
                $path = &File::Glob::bsd_glob( ( ( $self->is_dir && defined( $pattern ) ) ? CORE::join( $OS2SEP->{ lc( $os ) }, $path, $pattern ) : $path ), ( ( defined( $flags ) && $flags != 0 ) ? $flags : () ) );
                return( $self->error( "Error globbing with pattern '", ( defined( $pattern ) ? $pattern : $path ), "': $!" ) ) if( !$path && &File::Glob::GLOB_ERROR );
            }
        }
    }
    return( $path ) if( !CORE::length( $path ) );
    return( $self->new( $path, { resolved => 1, os => $self->{os} } ) );
}

sub globbing { return( shift->_set_get_boolean( 'globbing', @_ ) ); }

sub gobble { return( shift->load( @_ ) ); }

sub gush { return( shift->unload( @_ ) ); }

sub handle
{
    my $self = shift( @_ );
    my $opened = $self->opened;
    return( $opened ) if( $opened );
    $opened = $self->open( @_ ) || return( $self->pass_error );
    return( $opened );
}

sub has_valid_name
{
    my $self = shift( @_ );
    my $name = @_ ? shift( @_ ) : $self->basename;
    return( $name !~ /$ILLEGAL_CHARACTERS/ ? $self->true : $self->false );
}

sub inode { return( shift->finfo->reset->inode ); }

sub ioctl { return( shift->_filehandle_method( 'ioctl', 'file', @_ ) ); }

sub is_absolute
{
    my $self = shift( @_ );
    return( $self->_spec_file_name_is_absolute( $self->filepath ) );
}

sub is_dir { return( shift->finfo->is_dir ); }

{
    no warnings 'once';
    *is_directory = \&is_dir;
}

sub is_empty
{
    my $self = shift( @_ );
    if( $self->is_dir )
    {
        return(1) if( !$self->exists );
        # 2022-09-27: works, but need something more efficient, because we could potentially be dealing with thousands of files
        # return( $self->content->length == 0 );
        my $file = $self->filepath;
        my $is_empty = 1;
        my $opened = $self->opened;
        my( $io, $pos, $elem );
        if( $opened )
        {
            $io = $opened;
            $pos = $io->tell;
            $io->rewind || return( $self->error( "Unable to position ourself at the top of the directory \"${file}\": $!" ) );
        }
        else
        {
            if( !( $io = $self->open ) )
            {
                return( $self->pass_error );
            }
        }

        while( defined( $elem = $io->read ) )
        {
            next if( $elem eq '.' || $elem eq '..' );
            $is_empty = 0, last;
        }
        $io->seek( $pos ) if( defined( $pos ) );
        $io->close unless( $opened );
        return( $is_empty );
    }
    else
    {
        $self->finfo->reset;
        return( $self->finfo->size == 0 );
    }
}

sub is_file { return( shift->finfo->is_file ); }

sub is_link { return( shift->finfo->is_link ); }

sub is_opened { return( shift->opened( @_ ) ); }

sub is_part_of
{
    my $self = shift( @_ );
    my $this = shift( @_ );
    unless( $self->_is_object( $this ) && $self->_is_a( $this => 'Module::Generic::File' )  )
    {
        if( ref( $this ) && !overload::Method( $this, '""' ) )
        {
            return( $self->error( "I was expecting a string or a stringifyable object, but instead I got '$this'." ) );
        }
        $this = $self->new( "$this", { os => $self->{os} } ) || return( $self->pass_error );
    }
    my $file = $self->filepath;
    return( $self->error( "Directory provided \"${this}\" to check if our file \"${file}\" is part of its file path is actually not a directory." ) ) if( !$this->is_dir );
    my $parent = $this->filepath;
    my $dir_sep = $self->_os2sep;
    return( CORE::index( $file, "${parent}${dir_sep}" ) == 0 ? $self->true : $self->false );
}

sub is_relative
{
    my $self = shift( @_ );
    return( !$self->_spec_file_name_is_absolute( $self->filepath ) );
}

sub is_rootdir
{
    my $self = shift( @_ );
    return( $self->filepath eq $self->_spec_rootdir );
}

sub iterator
{
    my $self = shift( @_ );
    my $cb   = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "No code reference was provided as a callback for each element found." ) ) if( ref( $cb ) ne 'CODE' );
    return( $self ) if( !$self->is_dir );
    my $seen = {};
    my $crawl;
    $crawl = sub
    {
        my $dir = shift( @_ );
        return if( !$dir->finfo->can_read );
        my $vol = $dir->volume;
        my $io = $dir->open || return( $self->pass_error );
        while( my $elem = $io->read )
        {
            next if( $elem eq '.' || $elem eq '..' );
            my $e = $self->new( $self->_spec_catpath( $vol, "$dir", $elem ), { os => $self->{os} } ) || next;
            if( $e->is_link && $opts->{follow_link} )
            {
                # Links are resolved and resulting file path made absolute
                # try-catch
                local $@;
                my $rv;
                eval
                {
                    $rv = $e->readlink;
                };
                if( $@ )
                {
                    return( $self->error( "An unexpected error occurred while crawling \"$dir\": $@" ) );
                }
                # Already been there
                next if( ++$seen->{ "$rv" } > 1 );
                $e = $rv if( $rv );
            }
            $cb->( $e );

            if( $e->is_dir && $opts->{recurse} )
            {
                $crawl->( $e );
            }
        }
        $io->close;
    };
    $crawl->( $self );
    return( $self );
}

sub join
{
    my $self = &_function2method( \@_ ) || return( __PACKAGE__->pass_error );
    my $frags = $self->_get_args_as_array( @_ );
    for( my $i = 0; $i < scalar( @$frags ); $i++ )
    {
        if( ref( $frags->[$i] ) && 
            $self->_is_a( $frags->[$i], 'Module::Generic::File' ) )
        {
            my $elems = $frags->[$i]->split;
            CORE::splice( @$frags, $i, 1, @$elems );
            $i += ( scalar( @$elems ) - 1 );
        } 
    }
    # For Windows OS
    my $vol = $self->volume;
    my $base = pop( @$frags );
    my $dirs = $self->_spec_catdir( [ @$frags ] );
    my $new = $self->_spec_catpath( $vol, $dirs, $base );
    return( $self->new( $new, debug => $self->debug, os => $self->{os} ) );
}

sub last_accessed { return( shift->finfo->reset->atime ); }

sub last_modified { return( shift->finfo->reset->mtime ); }

sub length
{
    my $self = shift( @_ );
    return( $self->new_number(0) ) if( !$self->exists );
    $self->finfo->reset;
    return( $self->finfo->size );
}

sub line
{
    my $self = shift( @_ );
    my $code = shift( @_ );
    return( $self->error( "No callback code was provided for line()" ) ) if( !defined( $code ) || ref( $code ) ne 'CODE' );
    return( $self->error( "File \"", $self->filename, "\" is not opened." ) ) if( !$self->opened );
    return( $self->error( "File \"", $self->filename, "\" is not opened in read mode." ) ) if( !$self->can_read );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{chomp} //= 0;
    $opts->{auto_next} //= 0;
    my $l;
    while( defined( $l = $self->getline ) )
    {
        chomp( $l ) if( $opts->{chomp} );
        local $_ = $l;
        my $rv = $code->( $l );
        if( !defined( $rv ) && !$opts->{auto_next} )
        {
            last;
        }
    }
    return( $self );
}

sub lines
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    unless( $self->is_file )
    {
        if( !$self->exists )
        {
            return( $self->error( "The file (", $self->filename, ") you are trying to get its lines from does not exist." ) );
        }
        else
        {
            return( $self->error( "You can only call lines() on a file." ) );
        }
    }
    my $a = $self->new_array;
    return( $a ) if( !$self->exists || $self->is_dir || !$self->finfo->can_read );
    # If binmode option was provided, the file was opened with it
    my $is_opened = $self->opened;
    my $io = $is_opened ? $is_opened : $self->open( $opts );
    return( $self->pass_error ) if( !defined( $io ) );
    my $file = $self->filepath;
    my $pos;
    my $can_read;
    my @lines = ();
    if( $is_opened )
    {
        $pos = $io->tell;
    }

    # try-catch
    local $@;
    eval
    {
        # Make sure we are at the top of the file
        $io->seek(0,0);
        @lines = $io->getlines;
        if( $is_opened )
        {
            $io->seek( $pos, 0 );
        }
        else
        {
            $io->close;
        }
    };
    if( $@ )
    {
        return( $self->error( "Unable to read file \"${file}\": $@" ) );
    }

    $a = $self->new_array( \@lines );
    if( $opts->{chomp} )
    {
        if( ref( $opts->{chomp} ) eq 'Regexp' )
        {
            s/$opts->{chomp}$//gs for( @$a );
        }
        # Much faster
        else
        {
            # Reference: <https://en.wikipedia.org/wiki/Newline>
            my $map = 
            {
            aix     => "\n",
            amigaos => "\n",
            beos    => "\n",
            darwin  => "\n",
            dos     => "\r\n",
            freebsd => "\n",
            linux   => "\n",
            netbsd  => "\n",
            openbsd => "\n",
            # Different from macos which is MacOS v9, before it moved to FreeBSD
            mac     => "\n",
            macos   => "\r",
            macosx  => "\n",
            mswin32 => "\r\n",
            os390   => "\025",
            os400   => "\025",
            riscos  => "\n",
            solaris => "\n",
            sunos   => "\n",
            symbian => "\r\n",
            unix    => "\n",
            vms     => "\n",
            windows => "\r\n",
            win32   => "\r\n",
            };
            foreach my $os ( split( /[[:blank:]]*\|[[:blank:]]*/, $opts->{chomp} ) )
            {
                local $/ = $map->{ $os } if( exists( $map->{ $os } ) );
                CORE::chomp( @$a );
            }
        }
    }
    return( $a );
}

sub link
{
    my $self = shift( @_ );
    # perlport: "link (RISC OS) Not implemented"
    return( $self ) if( $^O =~ /^(riscos)$/i );
    my $this = shift( @_ );
    return( $self->error( "No target for hard link was provided." ) ) if( !defined( $this ) || !CORE::length( $this ) );
    unless( $self->_is_object( $this ) && $self->_is_a( $this => 'Module::Generic::File' )  )
    {
        if( ref( $this ) && !overload::Method( $this, '""' ) )
        {
            return( $self->error( "I was expecting a string or a stringifyable object, but instead I got '$this'." ) );
        }
        $this = $self->new( "$this", { os => $self->{os} } ) || return( $self->pass_error );
    }

    return( $self->error( "There is already a file at \"${this}\"." ) ) if( $this->exists );
    my $file = $self->filepath;
    my $dest = $this->filepath;
    my $rv;
    # try-catch
    local $@;
    eval
    {
        $rv = CORE::symlink( $file, $dest );
    };
    if( $@ )
    {
        return( $self->error( "An unexpected error has occurred while trying to create a hard link from \"${file}\" to \"${dest}\": $@" ) );
    }
    return( $self->error( "Unable to create hard link from \"${file}\" to \"${dest}\": $!" ) ) if( !$rv );
    return( $self );
}

sub load
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    my $file = $self->filename;
    return if( $self->is_dir );
    $opts->{binmode} //= '';
    $opts->{want_object} //= 0;
    my $binmode = $opts->{binmode};
    $binmode =~ s/^\://g;
    my $fh = $self->opened;
    unless( $fh )
    {
        # try-catch
        local $@;
        eval
        {
            $fh = IO::File->new( "<$file" );
        };
        if( $@ )
        {
            return( $self->error( "An error occured while trying to open and read file \"$file\": $@" ) );
        }        
        return( $self->error( "Unable to open file \"$file\" in read mode: $!" ) ) if( !$fh );
    }

    # try-catch
    local $@;
    eval
    {
        $fh->binmode( ":${binmode}" ) if( CORE::length( $binmode ) );
    };
    if( $@ )
    {
        return( $self->error( "An error occured while trying to open and read file \"$file\": $@" ) );
    }

    my $pos;
    if( $self->can_read )
    {
        # try-catch
        local $@;
        eval
        {
            $pos = $fh->tell;
            # Move at the beginning of the file
            $fh->seek(0, 0);
        };
        if( $@ )
        {
            return( $self->error( "An error occured while trying to open and read file \"$file\": $@" ) );
        }
    }
    my $size;
    my $buf;
    if( $binmode eq ':unix' && ( $size = -s( $fh ) ) )
    {
        # try-catch
        local $@;
        eval
        {
            $fh->read( $buf, $size );
        };
        if( $@ )
        {
            return( $self->error( "An error occured while trying to open and read file \"$file\": $@" ) );
        }
        return( $buf );
    }
    else
    {
        local $/;
        $buf = scalar( <$fh> );
    }
    if( defined( $pos ) )
    {
        # try-catch
        local $@;
        # Restore cursor position in file
        eval
        {
            $fh->seek( $pos, 0 );
        };
        if( $@ )
        {
            return( $self->error( "An error occured while trying to open and read file \"$file\": $@" ) );
        }
    }

    if( $opts->{want_object} || want( 'OBJECT' ) )
    {
        return( $self->new_scalar( \$buf ) );
    }
    else
    {
        return( $buf );
    }
}

sub load_csv
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self ) if( $self->is_dir );
    my $file = $self->filepath;
    if( !$self->exists )
    {
        return( $self->error( "CSV file $file does not exist." ) );
    }
    # No need to go further
    elsif( $self->is_empty )
    {
        return( [] );
    }
    elsif( !$self->_load_class( 'Text::CSV' ) )
    {
        return( $self->error( "Text::CSV does not seem to be installed." ) );
    }

    # Used for opening the file, or setting the perl layer encoding.
    $opts->{binmode} //= 'utf-8';
    $opts->{binmode} = lc( $opts->{binmode} ) if( $opts->{binmode} );
    $opts->{detect_bom} //= 1;
    my $sep  = $opts->{sep_char} || $opts->{separator} || $opts->{sep} || ',';
    $opts->{sep_char} //= $sep;
    my $defaults =
    {
        binary      => 1,
        quote_char  => '"',
        escape_char => '"',
        sep_char    => ',',
        skip_empty_rows => sub{ [] },
    };
    foreach my $k ( keys( %$defaults ) )
    {
        next if( exists( $opts->{ $k } ) );
        $opts->{ $k } = $defaults->{ $k };
    }

    my @core_options = qw(
        accessors allow_loose_escapes allow_loose_quotes always_quote
        allow_unquoted_escape allow_whitespace auto_diag binary blank_is_undef callbacks
        comment_str decode_utf8 diag_verbose eol empty_is_undef escape_char escape_null
        formula formula_handling keep_meta_info quote quote_binary quote_char quote_empty
        quote_space sep sep_char skip_empty_rows strict types undef_str verbatim
    );
    # my @text_csv_opts = grep{ exists( $opts->{ $_ } ) } @core_options;
    my $args = {};
    foreach my $k ( @core_options )
    {
        if( exists( $opts->{ $k } ) )
        {
            # We remove the options from $opts, so we can pass the remaining options to our 'open' method.
            # We could do without, but it is cleaner this way.
            $args->{ $k } = delete( $opts->{ $k } );
        }
    }

    # If the user prefers a callback for each CSV row
    my $callback;
    if( exists( $opts->{callback} ) &&
        ref( $opts->{callback} // '' ) eq 'CODE' )
    {
        $callback = $opts->{callback};
    }

    my $csv;
    # try-catch
    local $@;
    eval
    {
        $csv = Text::CSV->new( $args );
    };
    if( $@ )
    {
        return( $self->error( "Error instantiating a new Text::CSV object: $@" ) );
    }

    my $headers = $opts->{headers} || [];
    my $io;
    my $opened = $io = $self->opened;
    my( $enc, $first_row );
    if( $opts->{detect_bom} )
    {
        $self->__message( 6, "Checking for BOM in CSV file." );
        if( $opened )
        {
            $self->close;
        }
        $self->__message( 6, "Opening the CSV file ${file} in raw mode." );
        $opened = $io = $self->open( '<', { binmode => 'raw' } ) || return( $self->pass_error );
        my $buffer = $self->getline;
        defined( $buffer ) or return( $self->pass_error );
        # See perlunicode
        my $re2enc = [
            # Big endian: 0x00 0x00 0xFE 0xFF
            qr/\x00\x00\xfe\xff/    => 'utf-32be',
            # Little endian: 0xFF 0xFE 0x00 0x00
            qr/\xff\xfe\x00\x00/    => 'utf-32le',
            qr/\xef\xbb\xbf/        => 'utf-8',
            # Big endian: 0xFE 0xFF
            qr/\xfe\xff/            => 'utf-16be',
            # Little endian: 0xFF 0xFE
            qr/\xff\xfe/            => 'utf-16le',
            qr/\xf7\x64\x4c/        => 'utf-1',
            qr/\xdd\x73\x66\x73/    => 'utf-ebcdic',
            qr/\x0e\xfe\xff/        => 'scsu',
            qr/\xfb\xee\x28/        => 'bocu-1',
            qr/\x84\x31\x95\x33/    => 'gb-18030',
            qr/\x{feff}/            => '',
        ];
        my $seek_offset = 0;
        for( my $i = 0; $i < scalar( @$re2enc ); $i += 2 )
        {
            my $re = $re2enc->[$i];
            my $e  = $re2enc->[$i+1];
            if( $buffer =~ s/^($re)// )
            {
                $seek_offset = CORE::length($1);
                $enc = $e;
                last;
            }
        }

        if( !CORE::length( $buffer ) )
        {
            return( $self->error( "This file ${file} is an empty CSV file with a BOM nonetheless." ) );
        }

        if( defined( $enc ) )
        {
            $enc = '' if( $enc eq 'utf-ebcdic' );
        }

        $io->seek( $seek_offset, SEEK_SET ) ||
            return( $self->error( "Unable to seek in file ${file}: $!" ) );
        if( CORE::length( $enc // '' ) )
        {
            # Mark the file handle with the right perl IO layer.
            $io->binmode( ":encoding($enc)" );
        }
        # Default to $opts->{encoding} if it was provided, and we have no encoding found from the BOM.
        elsif( CORE::length( $opts->{binmode} // '' ) )
        {
            $io->binmode( ":encoding($opts->{binmode})" );
        }

        eval
        {
            $first_row = $csv->getline($io);
        };
        if( $@ )
        {
            return( $self->error( "Unable to parse CSV header line: $@" ) );
        }
        elsif( !$first_row )
        {
            # Make sure error_diag() is called in scalar context.
            return( $self->error( "Unable to parse CSV header line in file ${file}: ", scalar( $csv->error_diag ) ) );
        }
    }

    # If we detected the BOM, we will have an $opened (i,e, $io) value set.
    if( !$opened )
    {
        $io = $self->open( '<', $opts ) || return( $self->pass_error );
    }
    elsif( !$self->can_read )
    {
        return( $self->error( "CSV file \"${file}\" is opened, but not in read mode. Cannot load data from it." ) );
    }

    my $cols = $opts->{cols} // $opts->{columns};
    my $process_headers;
    if( !defined( $cols ) || Scalar::Util::reftype( $cols // '' ) ne 'ARRAY' )
    {
        if( $headers eq 'auto' || 
            $headers eq 'uc' || 
            $headers eq 'lc' || 
            ref( $headers ) eq 'CODE' || 
            ref( $headers ) eq 'HASH' )
        {
            local $@;
            eval
            {
                my $row = $first_row ? $first_row : $csv->getline( $io );
                undef( $first_row );
                if( $headers eq 'uc' )
                {
                    my @new = map( uc( $_ ), @$row );
                    $headers = \@new;
                }
                elsif( $headers eq 'lc' )
                {
                    my @new = map( lc( $_ ), @$row );
                    $headers = \@new;
                }
                elsif( ref( $headers ) eq 'CODE' )
                {
                    local $@;
                    my $new = eval{ $headers->( $row ); };
                    if( $@ )
                    {
                        return( $self->error( "Callback returned an error: $@" ) );
                    }
                    if( defined( $new ) )
                    {
                        if( Scalar::Util::reftype( $new ) ne 'ARRAY' )
                        {
                            warn( "Value returned by the callback is not an array reference or an array object." ) if( $self->_is_warnings_enabled( 'Module::Generic' ) );
                            $headers = [];
                        }
                        else
                        {
                            $headers = $new;
                        }
                    }
                }
                elsif( ref( $headers ) eq 'HASH' )
                {
                    my $new = [map{ CORE::length( $headers->{ $_ } // '' ) ? $headers->{ $_ } : $_ } @$row];
                    $headers = $new;
                }
                else
                {
                    $headers = $row;
                }
            };
            if( $@ )
            {
                return( $self->error( "Error trying to fetch the first line of the CSV file to find the headers: $@" ) );
            }
        }
        # User wants to skip the headers. So no columns provided, and no headers: we will return an array reference of array references (1 per line of CSV data).
        elsif( $headers eq 'skip' || $headers eq 'discard' )
        {
            $process_headers = $headers;
            eval
            {
                # We just fetch it, and discard it. We make sure to do this in scalar context.
                my $row = $first_row ? $first_row : $csv->getline( $io );
                undef( $first_row );
            };
            if( $@ )
            {
                return( $self->error( "Error trying to fetch the first line (headers) of the CSV file: $@" ) );
            }
            $headers = [];
        }
        $cols = ( defined( $headers ) && scalar( @$headers ) ) ? $headers : [];
    }
    # The user has provided explicit column names to use, but still want to discard the headers
    elsif( $headers eq 'skip' || $headers eq 'discard' )
    {
        $process_headers = $headers;
        eval
        {
            # We just fetch it, and discard it. We make sure to do this in scalar context.
            my $row = $first_row ? $first_row : $csv->getline( $io );
            undef( $first_row );
        };
        if( $@ )
        {
            return( $self->error( "Error trying to fetch the first line (headers) of the CSV file: $@" ) );
        }
        $headers = [];
    }


    # Does the user have any expectation of the kind of data he wants in return? array or hash reference ?
    my $expects;
    if( exists( $opts->{expects} ) && defined( $opts->{expects} ) )
    {
        if( $opts->{expects} ne 'array' &&
            $opts->{expects} ne 'hash' )
        {
            return( $self->error( "Invalid value. You can only expect an 'array', or an 'hash'." ) );
        }
        $expects = $opts->{expects};
    }

    my $has_cols = scalar( @$cols );
    # Start the line counter
    my $n = $first_row ? 1 : 0;
    my $no_cols = $has_cols ? scalar( @$cols ) : 0;
    my $is_warnings_enabled = $self->_is_warnings_enabled( 'Module::Generic' );
    # If there are too many warnings, we will just stop warnings about it.
    my $too_many_warnings = 0;
    my $all = [];
    my $process = sub
    {
        my $row = shift( @_ );
        if( $has_cols && !( defined( $expects ) && $expects eq 'array' ) )
        {
            my $row_no_cols = scalar( @$row );
            # If the number of columns at this line does not match the number of headers columns, and the warnings is enabled, we warn about it.
            if( $has_cols && 
                $row_no_cols != $no_cols && 
                $is_warnings_enabled &&
                ++$too_many_warnings <= 10 )
            {
                warn( "Number of columns (${row_no_cols}) at line $n does not match the number of columns we have (${no_cols}) in CSV file ${file}" );
            }
            my $ref = {};
            @$ref{ @$cols } = @$row;
            if( defined( $callback ) )
            {
                my $rv = eval
                {
                    $callback->( $ref );
                };
                if( $@ )
                {
                    $self->error( "An error occurred executing callback with data from CSV at line $n", { cause => { data => $ref } } );
                    return(0);
                }
                # Returned value from callback is defined, but explicitly false, we indicate that this is the end
                elsif( defined( $rv ) && !$rv )
                {
                    return( $rv );
                }
            }
            else
            {
                push( @$all, $ref );
            }
        }
        else
        {
            if( defined( $callback ) )
            {
                my $rv = eval
                {
                    $callback->( $row );
                };
                if( $@ )
                {
                    $self->error( "An error occurred executing callback with data from CSV at line $n", { cause => { data => $row } } );
                    return(0);
                }
                # Returned value from callback is defined, but explicitly false, we indicate that this is the end
                elsif( defined( $rv ) && !$rv )
                {
                    return( $rv );
                }
            }
            else
            {
                push( @$all, $row );
            }
        }
        return(1);
    };

    # If we have a initial first raw from our detect BOM operation earlier, then we use that line of data now.
    $process->( $first_row ) if( $first_row );

    # Read each line of CSV data until the end.
    my $row;
    # while( my $row = $csv->getline( $io ) )
    while( $io->opened && ( $row = eval{ $csv->getline( $io ) } ) )
    {
        $n++;
        my $rv = $process->( $row );
        if( !$rv )
        {
            if( $self->error )
            {
                return( $self->pass_error );
            }
            return( $self->new_array );
        }
    }
    if( $@ )
    {
        return( $self->error( "Error trying to load data from CSV file $file: $@" ) );
    }
    elsif( !$csv->eof && ( my $error = $csv->error_diag ) )
    {
        warn( "Warning: error reading a CSV line: ${error}" ) if( $is_warnings_enabled );
    }
    # Return a Module::Generic::Array object.
    return( $self->new_array( $all ) );
}

sub load_json
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    # Inherited from Module::Generic
    my $j = $self->new_json || return( $self->pass_error );
    if( exists( $opts->{boolean_values} ) && 
        $self->_is_array( $opts->{boolean_values} ) )
    {
        $j->boolean_values( @{$opts->{boolean_values}} );
    }
    if( exists( $opts->{filter_json_object} ) && 
        ref( $opts->{filter_json_object} ) eq 'CODE' )
    {
        $j->filter_json_object( $opts->{filter_json_object} );
    }
    if( exists( $opts->{filter_json_single_key_object} ) && 
        ref( $opts->{filter_json_single_key_object} ) eq 'HASH' &&
        scalar( keys( %{$opts->{filter_json_single_key_object}} ) ) &&
        ref( $opts->{filter_json_single_key_object}->{ [keys( %{$opts->{filter_json_single_key_object}} ) ]->[0] } ) eq 'CODE' )
    {
        $j->filter_json_single_key_object( %{$opts->{filter_json_single_key_object}} );
    }
    if( exists( $opts->{decode_prefix} ) && 
        defined( $opts->{decode_prefix} ) && 
        CORE::length( $opts->{decode_prefix} ) )
    {
        $j->decode_prefix( $opts->{decode_prefix} );
    }
    my $json = $self->load_utf8;
    return( $self->pass_error ) if( !CORE::defined( $json ) );
    return( '' ) if( !CORE::length( $json ) );
    if( want( 'OBJECT' ) )
    {
        my $buf = $j->decode( $json );
        return( $self->new_scalar( \$buf ) );
    }
    else
    {
        # try-catch
        local $@;
        my $rv;
        eval
        {
            $rv = $j->decode( $json );
        };
        if( $@ )
        {
            return( $self->error( "Error while decoding ", CORE::length( $json ), " bytes of json data: $@" ) );
        }
        return( $rv );
    }
}

sub load_perl
{
    my $self = shift( @_ );
    # try-catch
    local $@;
    my $v;
    eval
    {
        $v = do( $self->filepath );
    };
    if( $@ )
    {
        return( $self->error( "Error while loading ", $self->length, " bytes of perl data: $@" ) );
    }

    if( !defined( $v ) && $@ )
    {
        return( $self->error( "Error while loading ", $self->length, " bytes of perl data: $@" ) );
    }
    elsif( !defined( $v ) && $! )
    {
        return( $self->error( "Error while loading ", $self->length, " bytes of perl data: $1" ) );
    }
    return( $v );
}

sub load_utf8
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return if( $self->is_dir );
    $opts->{binmode} = 'utf8';
    if( want( 'OBJECT' ) )
    {
        $opts->{want_object} = 1;
    }
    return( $self->load( $opts ) );
}

sub lock
{
    my $self = shift( @_ );
    my $flags;
    if( @_ && !ref( $_[0] ) && $_[0] =~ /^\d+$/ )
    {
        $flags = shift( @_ );
    }
    my $opts = $self->_get_args_as_hash( @_ );
    unless( defined( $flags ) )
    {
        $flags = 0;
        if( (
                CORE::exists( $opts->{exclusive} ) &&
                CORE::defined( $opts->{exclusive} ) &&
                $opts->{exclusive}
            ) ||
            (
                CORE::exists( $opts->{mode} ) &&
                CORE::defined( $opts->{mode} ) &&
                $opts->{mode} eq 'exclusive'
            ) )
        {
            $flags |= LOCK_EX;
        }
        elsif( (
                CORE::exists( $opts->{shared} ) &&
                CORE::defined( $opts->{shared} ) &&
                $opts->{shared}
            ) ||
            (
                CORE::exists( $opts->{mode} ) &&
                CORE::defined( $opts->{mode} ) &&
                $opts->{mode} eq 'shared'
            ) )
        {
            $flags |= LOCK_SH;
        }
        else
        {
            $flags |= LOCK_SH;
        }
        $flags |= LOCK_NB if( $opts->{non_blocking} || $opts->{nb} );
        $flags |= LOCK_UN if( $opts->{unlock} );
    }
    my $file = $self->filename;
    my $io = $self->opened || return( $self->error( "File is not opened yet. You must open the file \"${file}\" first to lock it." ) );
    # perlport: "(VMS, RISC OS, VOS) Not implemented"
    return(1) if( $^O =~ /^(vms|riscos|vos)$/i );
    my $fd = $io->fileno;
    return( $self->error({
        message => "No file descriptor found for this filehandle.",
        code => 400
    }) ) if( !defined( $fd ) );
    return( $self->unlock ) if( ( $flags & LOCK_UN ) );
    if( ( $flags & LOCK_EX ) && !$self->can_write )
    {
        return( $self->error({ message => "The file is not opened in write mode, but the flags '$flags' requires an exclusive lock, which only works with filehandle opened in write mode.", code => 500 }) );
    }
    elsif( ( $flags & LOCK_SH ) && !$self->can_read )
    {
        return( $self->error({ message => "The file is not opened in read mode, but the flags '$flags' requires a shared lock, which only works with filehandle opened in read or read/write mode.", code => 500 }) );
    }
    my $is_locked = $self->locked;

    my( $timeout, $wait_step );
    if( CORE::exists( $opts->{timeout} ) && $opts->{timeout} =~ /^\d+(?:\.\d+)?$/ )
    {
        $timeout = $opts->{timeout};
    }
    $wait_step = ( defined( $timeout ) && $timeout < 0.5 ) ? $timeout : 0.5;

    # Credits:
    # <https://stackoverflow.com/questions/6855796/what-else-can-i-do-sleep-when-the-sleep-cant-work-well-with-alarm>
    my $sleep_tight = sub
    {
        my $end = Time::HiRes::time() + shift( @_ );
        for(;;)
        {
            my $delta = $end - Time::HiRes::time();
            last if( $delta <= 0 );
            select( undef, undef, undef, $delta );
        }
    };

    my $repo_key = "$file";
    my $repo = Module::Generic::Global->new( 'fd_locks' => CORE::ref( $self ), key => $repo_key ) ||
        return( $self->pass_error( Module::Generic::Global->error ) );
    my $current_state = $repo->get || {};
    if( $is_locked && ( !$current_state || ref( $current_state // '' ) ne 'HASH' ) )
    {
        $current_state = $io->lock_state;
    }
    # If we have a current lock state, we use it first, as it provides great granularity, and allows us to take the proper steps.
    if( ref( $current_state ) eq 'HASH' &&
        CORE::exists( $current_state->{flags} ) )
    {
        # Double locking pitfall will result in hanging forever, so we handle it here gracefully.
        # If this is not a thread process, and it is gone, we remove the lock repo, and try again.
        if( $current_state->{tid} == 0 && 
            $current_state->{pid} &&
            !kill( 0, $current_state->{pid} ) )
        {
            $repo->remove;
            $self->unlock;
        }
        # A TTL has been provided by the user, and it has been reached.
        elsif( $current_state->{timestamp} && 
              defined( $current_state->{ttl} ) &&
              $current_state->{ttl} =~ /^\d+$/ &&
              ( $current_state->{timestamp} + $current_state->{ttl} ) < time() )
        {
            $repo->remove;
            $self->unlock;
        }
        # The previous lock is a shared lock, and so is ours, so it will succeed. Let is play.
        elsif( $current_state->{flags} &&
            ( $current_state->{flags} & LOCK_SH ) &&
            ( $flags & LOCK_SH ) )
        {
            # Ok, let the flock occur; it will work.
        }
        else
        {
            if( $current_state->{pid} &&
                $current_state->{pid} eq $$ )
            {
                # The previous lock was registered by our own process
            }

            # If a timeout has been set, and the flags do not include non-blocking, we wait and check if the lock has not been released in the meantime.
            if( defined( $timeout ) && !( $flags & LOCK_NB ) )
            {
                my $lock_removed = 0;
                my $now = Time::HiRes::time();
                my $end   = $now + $timeout;
                while( ( $now + $wait_step ) < $end )
                {
                    $current_state = $repo->get;
                    if( !defined( $current_state ) ||
                        (
                            CORE::ref( $current_state // '' ) eq 'HASH' &&
                            !scalar( keys( %$current_state ) )
                        ) )
                    {
                        $repo->remove;
                        $self->unlock;
                        $lock_removed++;
                        last;
                    }
                    $sleep_tight->( $wait_step );
                    $now += $wait_step;
                }

                unless( $lock_removed )
                {
                    return( $self->error({
                        message => "The file \"$file\" is locked after $timeout seconds timeout by process $current_state->{pid} in thread $current_state->{tid} from class " . $current_state->{caller}->[0] . ", and at line " . $current_state->{caller}->[2],
                        # Request timeout
                        code => 408,
                    }) );
                }
            }
            elsif( !( $flags & LOCK_NB ) )
            {
                return( $self->error({
                    message => "The file \"$file\" is locked by process $current_state->{pid} in thread $current_state->{tid} from class " . $current_state->{caller}->[0] . ", and at line " . $current_state->{caller}->[2],
                    # Resource is locked
                    code => 423,
                }) );
            }
            # If it has the non-blocking bit set, we let it play
        }
    }

    # If non-blocking, fail immediately if not acquired
    if( $flags & LOCK_NB )
    {
        my $rc = $io->flock( $flags );
        # An error occurred
        if( !defined( $rc ) && $io->error )
        {
            return( $self->pass_error( $io->error ) );
        }
        elsif( !$rc )
        {
            if( $!{EWOULDBLOCK} )
            {
                return( $self->error({
                    message => "Another process with thread ID $current_state->{tid} and pid $current_state->{pid} already holds a lock on the file \"$file\" with flags $current_state->{flags}, and registered from class ", $current_state->{caller}->[0], " at line ", $current_state->{caller}->[2], ".",
                    # Resource is locked
                    code => 423
                }) );
            }
            else
            {
                return( $self->error({
                    message => "Non-blocking lock failed for file \"$file\": $!",
                    # Resource is locked
                    code => 423
                }) );
            }
        }
        my $caller = [caller];
        $repo->set({
            flags => $flags,
            pid => $$,
            tid => ( HAS_THREADS ? threads->tid() : 0 ),
            timestamp => time(),
            'caller' => $caller,
            ( $opts->{ttl} ? ( ttl => $opts->{ttl} ) : () ),
        });
        $self->locked( $flags );
        return( $self );
    }

    # If we have a timeout defined, we use the flags, possibly blocking, as-is, otherwise, we add the non-blocking bit to avoid hanging forever.
    my $test_flags = defined( $timeout ) ? $flags : ( $flags | LOCK_NB );
    # Defaults to 3 seconds timeout if none is specified, otherwise we would risk hanging forever.
    $timeout //= 3;
    # lock share = 1, exclusive = 2, unlock = 8, non-blocking = 4
    # Avoid hanging forever.
    local $SIG{ALRM} = sub{ die( "timeout" ); };
    alarm( $timeout );
    # try-catch
    local $@;
    my $rc = eval
    {
        $io->flock( $test_flags );
    };
    alarm(0);
    if( $@ =~ /timeout/ )
    {
        return( $self->error({
            message => "Timed out after $timeout seconds while attempting to set a lock on file \"$file\".",
            # Gateway Timeout
            code => 408
        }) );
    }
    elsif( $@ )
    {
        my $e = $@;
        $e =~ s/\r?\n$//gs;
        return( $self->error({
            message => "Unable to set a lock on file \"${file}\": $e",
            # Resource is locked
            code => 423
        }) );
    }
    elsif( $!{EWOULDBLOCK} )
    {
        return( $self->error({
            message => "Another process with thread ID $current_state->{tid} and pid $current_state->{pid} already holds a lock on the file \"$file\" with flags $current_state->{flags}, and registered from class ", $current_state->{caller}->[0], " at line ", $current_state->{caller}->[2], ".",
            # Resource is locked
            code => 423,
        }) );
    }
    elsif( $rc )
    {
        # Successfully locked
    }
    else
    {
        return( $self->error({
            message => "Unable to set a lock on file \"$file\": $!",
            # Resource is locked
            code => 423,
        }) );
    }
    $self->locked( $flags );
    my $caller = [caller];
    $repo->set({
        flags => $flags,
        pid => $$,
        tid => ( HAS_THREADS ? threads->tid() : 0 ),
        timestamp => time(),
        'caller' => $caller,
        ( $opts->{ttl} ? ( ttl => $opts->{ttl} ) : () ),
    });
    return( $self );
}

sub locked
{
    my $self = shift( @_ );
    my $flags = $self->_set_get_scalar( 'locked', @_ );
    # File is not opened, so it cannot be locked
    # $fh is a Module::Generic::File::IO object
    my $fh = $self->opened || return(0);
    return( $flags ) if( scalar( @_ ) );
    my $rv = $fh->locked;
    return( $rv );
}

sub max_recursion { return( shift->_set_get_number( 'max_recursion', @_ ) ); }

sub makepath { return( shift->mkpath( @_ ) ); }

sub mime
{
    my $self = shift( @_ );
    if( !$self->exists )
    {
        return( '' );
    }
    $self->_load_class( 'Module::Generic::File::Magic' ) ||
        return( $self->pass_error );
    my $magic = Module::Generic::File::Magic->new ||
        return( $self->pass_error( Module::Generic::File::Magic->error ) );
    my $mime = $magic->mime_type_from_file( $self );
    if( !defined( $mime ) && $magic->error )
    {
        return( $self->pass_error( $magic->error ) );
    }
    return( $mime );
}

{
    no warnings 'once';
    *mtype     = \&mime;
    *mimetype  = \&mime;
    *mime_type = \&mime;
}

sub mkdir
{
    my $self = shift( @_ );
    my $oct;
    $oct = shift( @_ ) if( @_ );
    my $filename = $self->filename;
    if( $self->exists )
    {
        return( $self->error( "There is already a file \"$filename\", so I cannot create a directory." ) ) if( $self->is_file );
        return( $self->error( "Directory \"$filename\" already exists." ) );
    }
    my $rv = CORE::mkdir( $filename, ( defined( $oct ) ? $oct : () ) );
    return( $self->error( "Error creating directory \"$filename\": $!" ) ) if( !defined( $rv ) );
    return( $self );
}

sub mkpath
{
    my $self = shift( @_ );
    my $cb   = sub{1};
    $cb = pop( @_ ) if( ref( $_[-1] ) eq 'CODE' );
    my @args = @_;
    if( !scalar( @args ) )
    {
        if( $self->exists )
        {
            return( $self->new_array( [ $self ] ) );
        }
        else
        {
            @args = ( $self );
        }
    }
    # return( $self->error( "No path to create was provided." ) ) if( !scalar( @args ) );
    my $max_recursion = $self->max_recursion;

    my $process;
    $process = sub
    {
        my $path = shift( @_ );
        $path = $path->filepath if( $self->_is_object( $path ) && $path->isa( 'Module::Generic::File' ) );
        my $params = {};
        $params = shift( @_ ) if( @_ && ref( $_[0] ) eq 'HASH' );
        $params->{recurse} //= 0;
        return( $self->error({ message => "Too many recursion. Exceeded the threshold of $max_recursion", code => 400  }) ) if( $max_recursion > 0 && $params->{recurse} >= $max_recursion );
        # my( $vol, $dirs, $fname ) = $self->_spec_splitpath( $path );
        # my @fragments = $self->_spec_splitdir( $dirs );
        my $vol = [$self->_spec_splitpath( $path )]->[0];
        my @fragments = $self->_spec_splitdir( $path );
        my $curr = $self->new_array;
        my $parent_path  = '';
        foreach my $dir ( @fragments )
        {
            # $parent_path = $curr->length ? $self->_spec_catpath( $vol, $self->_spec_catdir( [ @$curr ] ) ) : '';
            $parent_path = $curr->length ? $self->_spec_catdir( [ @$curr ] ) : '';
            my $current_path = $self->_spec_catpath( $vol, $self->_spec_catdir( [ @$curr, $dir ] ) );
            if( !-e( "$current_path" ) )
            {
                if( !CORE::mkdir( "$current_path" ) )
                {
                    return( $self->error( "Unable to create directory \"$current_path\" ", ( CORE::length( "$parent_path" ) ? "under $parent_path" : "at filesystem root" ), ": $!" ) ) unless( $! =~ /\bFile exists\b/i );
                }
                local $_ = $current_path;
                my $rv;
                # try-catch
                local $@;
                eval
                {
                    $rv = $cb->({
                        dir    => $dir,
                        path   => $current_path,
                        parent => $parent_path,
                        volume => $vol,
                    });
                };
                if( $@ )
                {
                    return( $self->error( "Callback raised an exception on fragment \"$dir\" for path \"current_path\": $@" ) );
                }
                return if( !$rv );
            }
            # See readlink in perlport
            elsif( $^O !~ /^(mswin32|win32|vms|riscos)$/i && -l( $current_path ) )
            {
                my $actual = CORE::readlink( $current_path ) || return( $self->error( "Unable to read the symbolic link \"$current_path\": $!" ) );
                # my $before = URI::file->new( $current_path )->file( $^O );
                my $before = $self->_uri_file_new( $current_path );
                # my $after  = URI::file->new( $actual )->abs( $before )->file( $^O );
                my $after  = $self->_uri_file_abs( $actual, $before );
                $params->{recurse}++;
                # try-catch
                local $@;
                eval
                {
                    $process->( $after, $params );
                };
                if( $@ )
                {
                    return( $self->error( "An unexpected error occurred while trying to resolve the symbolic link \"$current_path\": $@" ) );
                }
            }
            elsif( !-d( $current_path ) )
            {
                return( $self->error( "Found a non-directory element \"$current_path\" ", ( CORE::length( $parent_path ) ? "under $parent_path" : "at filesystem root" ), ": $!" ) );
            }
            $curr->push( $dir );
        }
        return( $self->_spec_catpath( $vol, $self->_spec_catdir( [ @$curr ] ) ) );
    };

    my $new = $self->new_array;
    foreach my $path ( @args )
    {
        my $actual = $process->( $path ) || return( $self->pass_error );
        my $o = $self->new( $actual, { resolved => 1, os => $self->{os} });
        $new->push( $o );
    }
    return( $new );
}

# $self->mmap( my $var, 8196, '+<' );
# $self->mmap( my $var, 8196 );
# Use the size of $var
# $self->mmap( my $var );
# Ref: <https://www.man7.org/linux/man-pages/man2/mmap.2.html>
sub mmap
{
    my $self = shift( @_ );
    return( $self->error( "\$file->mmap( my \$variable ); or \$file->mmap( my \$variable, '+>' );" ) ) if( @_ < 1 || @_ > 3 );
    my $file = $self->filename || return( $self->error( "There is no file associated with this object!" ) );
    # Make sure the file exists
    $self->touch unless( $self->exists );
    my $opened;
    my $fh = $opened = $self->opened;
    if( !$fh )
    {
        $fh = $self->open( '+<' ) || return( $self->pass_error );
    }
    my $has_size = ( @_ >= 2 ? 1 : 0 );
    my $var_size = CORE::length( $_[0] // '' );
    my $size = (
        @_ >= 2
            ? $_[1]
            : ( CORE::defined( $_[0] ) && CORE::length( $_[0] ) )
                ? CORE::length( $_[0] ) 
                : $DEFAULT_MMAP_SIZE
    );
    return( $self->error( "mmap size is set to 0, which is not possible." ) ) if( !$size );
    my $mode = ( @_ == 3 ? $_[2] : '+<' );
    my $ok_modes = [qw( > +> >> +>> < +< )];
    my $map =
    {
        'r'  => '<',
        'r+' => '+<',
        'w'  => '>',
        'w+' => '+>',
        'a'  => '>>',
        'a+' => '+>>',
    };
    # File::Map does not recognise the mode with letters
    $mode = $map->{ lc( $mode ) } if( CORE::exists( $map->{ lc( $mode ) } ) );

    if( !scalar( grep( $_ eq $mode, @$ok_modes ) ) )
    {
        return( $self->error( "Unsupported file mode '$mode'" ) );
    }
    elsif( $mode eq '>' || $mode eq '+>' || $mode eq '>>' || $mode eq '+>>' )
    {
        warn( "Do not use mode '", ( $_[2] || $mode ), "', this will not work as you would expect. Alway prefer < for read-only or +< for read-write" ) if( warnings::enabled( 'Module::Generic' ) );
    }
    elsif( !HAS_PERLIO_MMAP && $mode =~ /^([\<\>\+]+)[[:blank:]\h]*\:encoding\([[:blank:]\h]*utf\-?8[[:blank:]\h]*\)$/i )
    {
        $mode = "${1}:utf8";
        warn( "Use of utf8 encoding is supported by File::Map, but result is unknown" ) if( warnings::enabled( 'Module::Generic' ) );
    }
    elsif( !HAS_PERLIO_MMAP && $mode =~ /\:(\w+)\([^\)]+\)/ )
    {
        return( $self->error( "You cannot use encoding $1 with File::Map. Encoding do not work with File::Map" ) );
    }

    $self->autoflush(1);
    # If we can write to file, we ensure the file has the same size as the one specified,
    # or else File::Map would issue an exception.
    # Afterward, when there is changes, it is ok for the data to be smaller
    if( $self->can_write )
    {
        if( $mode eq '>' || $mode eq '+>' || $mode eq '+<' || $mode eq '>>' )
        {
            my $fsize = $self->length;
            # Need to fill the file with the required allocation
            # No size argument was provided, so the size was guessed from the variable length
            # There is no prefix to the data
            if( !$has_size && $var_size )
            {
                # Position at beginning of file
                $self->seek( 0, SEEK_SET ) || return( $self->pass_error );
                $self->print( $_[0] ) || return( $self->pass_error );
                $self->truncate( $self->tell ) || return( $self->error( "Unable to truncate the file: $!" ) );
                $self->seek( 0, SEEK_SET ) || return( $self->pass_error );
            }
            else
            {
                if( $var_size && $var_size > $size )
                {
                    return( $self->error( "The mmap size specified ($size) is lower than the size of the variable provided ($var_size)." ) );
                }
                elsif( !$var_size && $size < $fsize )
                {
                    return( $self->error( "File already contain $fsize bytes of data, but required size ($size) is smaller than current content. You need to either set the required size to $fsize or empty or adjust the file content beforehand." ) );
                }

                if( $var_size )
                {
                    # Position at beginning of file
                    $self->seek( 0, SEEK_SET ) || return( $self->pass_error );
                    $self->print( $_[0] . ( ( $size - $var_size ) x "\000" ) ) || return( $self->pass_error );
                    # Cut everything after
                    $self->truncate( $self->tell ) || return( $self->error( "Unable to truncate the file: $!" ) );
                    $self->seek( 0, SEEK_SET ) || return( $self->pass_error );
                }
                else
                {
                    # Current file size is smaller than our required size, so we expand it with nulls
                    if( $size > $fsize )
                    {
                        # So we know how much to grab to return content initially
                        $var_size = $fsize;
                        # Position ourself
                        $self->seek( 0, SEEK_END ) || return( $self->pass_error );
                        $self->print( "\000" x ( $size - $fsize ) ) || return( $self->pass_error );
                        $self->seek( 0, SEEK_SET ) || return( $self->pass_error );
                    }
                    elsif( $size == $fsize )
                    {
                        $var_size = $fsize;
                    }
                    else
                    {
                        return( $self->error( "File already contain $fsize bytes of data, but required size ($size) is smaller than current content. You need to either set the required size to $fsize or empty or adjust the file content beforehand." ) );
                    }
                }
            }
        }
    }
    else
    {
        my $fsize = $self->length;
        if( $size > $fsize )
        {
            warn( "Required size is $size but file size is smaller with $fsize bytes, and I do not have permission to write to it to fill the gap necessary for File::Map to work.\n" ) if( warnings::enabled( 'Module::Generic' ) );
        }
    }
    # If it was not initially opened, close it now
    # If the user had opened it, he/she will receive an error that he/she needs to close it first and that's ok for he/she to receive this error
    $self->close if( !$opened );

    if( HAS_PERLIO_MMAP && !$self->use_file_map )
    {
        my $io = $self->open( "${mode}:mmap" ) || return( $self->pass_error );
        my $object = tie( $_[0], 'Module::Generic::File::Map', {
            file    => $file,
            fh      => $io,
            debug   => $self->debug,
            me      => $self,
            size    => $size,
            # initial variable data length, if any. This could be zero
            length  => $var_size,
        });
        return( $object );
    }
    else
    {
        if( !$self->_load_class( 'File::Map' ) )
        {
            return( $self->error( "You perl version ($]) does not support PerlIO mmap, or you have set the property \"use_file_map\" to true and you do not have File::Map installed. Install File::Map at least if you want to use this method." ) );
        }

        # try-catch
        local $@;
        eval
        {
            File::Map::map_file( $_[0], $file, $mode, 0, $size );
        };
        if( $@ )
        {
            return( $self->error( "An error occurred while using mmap with File::Map: $@" ) );
        }
        return( $self );
    }
}

sub mode { return( shift->finfo->reset->mode ); }

sub move { return( shift->_move_or_copy( move => @_ ) ); }

sub mtime { return( shift->finfo->reset->mtime ); }

sub mv { return( shift->move( @_ ) ); }

sub nlink { return( shift->finfo->reset->nlink ); }

sub open
{
    my $self = shift( @_ );
    my $opts = {};
    $opts = pop( @_ ) if( ref( $_[-1] ) eq 'HASH' );
    $opts->{autoflush} //= $self->autoflush;
    my $file = $self->filename;
    return( $self->error( ( $self->is_dir ? 'Directory' : 'File' ), " \"${file}\" is already opened. You need to close it first to re-open it." ) ) if( $self->opened );
    # return( $self->error( ( $self->is_dir ? 'Directory' : 'File' ), " \"${file}\" does not exist." ) ) if( !$self->exists && !CORE::length( $_[0] ) );
    my $io;
    if( $self->is_dir )
    {
        $io = IO::Dir->new( $file ) || return( $self->error( "Unable to open directory \"${file}\": $!" ) );
        $self->opened( $io );
    }
    else
    {
        my $existed = $self->exists;
        my $mode = shift( @_ ) || '<';
        if( CORE::exists( $opts->{create} ) && $opts->{create} )
        {
            $mode = '>';
        }
        elsif( CORE::exists( $opts->{append} ) && $opts->{append} )
        {
            $mode = '>>';
        }
        my $map = 
        {
            '<+' => '+<',
        };
        $mode = $map->{ $mode } if( CORE::exists( $map->{ $mode } ) );
        # try-catch
        local $@;
        eval
        {
            $io = Module::Generic::File::IO->new( "$file", "$mode", @_ );
        };
        if( $@ )
        {
            return( $self->error( "Unable to open file \"${file}\" with mode '${mode}': $@" ) );
        }
        return( $self->error( "Unable to open file \"$file\": ", Module::Generic::File::IO->error ) ) if( !$io );

        if( CORE::exists( $opts->{binmode} ) )
        {
            if( !defined( $opts->{binmode} ) || !CORE::length( $opts->{binmode} ) )
            {
                # try-catch
                local $@;
                my $rv;
                eval
                {
                    $rv = $io->binmode;
                };
                if( $@ )
                {
                    return( $self->error( "An unexpected error has occured while trying to open file \"${file}\": $@" ) );
                }
                return( $self->error( "Unable to set binmode to binary for file \"$file\": $!" ) ) if( !$rv );
            }
            else
            {
                $opts->{binmode} =~ s/^\://g;
                my $layer;
                if( $opts->{binmode} =~ /^(?:bytes|crlf|mmap|perlio|pop|raw|scalar|stdio|unix|utf8)\b/ )
                {
                    $layer = $opts->{binmode};
                }
                elsif( index( $opts->{binmode}, '(' ) != -1 )
                {
                    $layer = $opts->{binmode};
                }
                else
                {
                    $layer = "encoding($opts->{binmode})";
                }
                # try-catch
                local $@;
                my $rv;
                eval
                {
                    $rv = $io->binmode( ":$layer" );
                };
                if( $@ )
                {
                    return( $self->error( "An unexpected error has occured while trying to open file \"${file}\": $@" ) );
                }
                return( $self->error( "Unable to set binmode to \"$opts->{binmode}\" for file \"$file\": $!" ) ) if( !$rv );
            }
        }
        $io->autoflush( $opts->{autoflush} ) if( CORE::exists( $opts->{autoflush} ) && CORE::length( $opts->{autoflush} ) );
        $self->opened( $io );
        if( !$existed && $self->can_write )
        {
            $self->code(201); # created
        }

        if( $opts->{lock} && !CORE::exists( $opts->{exclusive} ) && !CORE::exists( $opts->{shared} ) )
        {
            # 4 possibilities:
            # 1) regular open mode >, +>, >>, <, +<; or
            # 2) fopen style: "r", "r+", "w", "w+", "a", and "a+"; or
            # 3) Fcntl bitwise permissions to be used for sysopen, such as:
            #    O_APPEND, O_ASYNC, O_CREAT, O_DEFER, O_EXCL, O_NDELAY, O_NONBLOCK, O_SYNC, O_TRUNC
            #    O_RDONLY, O_WRONLY, O_RDWR
            #    For example: O_WRONLY|O_APPEND
            if( $mode eq '>' ||
                # $mode eq '+>' || 
                # $mode eq '>>' || $mode eq '+<' || 
                # $mode eq 'w' ||
                $mode eq 'w'
                # $mode eq 'w+' || 
                # $mode eq 'r+' ||
                # $mode eq 'a' || 
                # $mode eq 'a+'
            )
            {
                $opts->{exclusive}++;
            }
            elsif( $mode eq '<' || $mode eq 'r' )
            {
                $opts->{shared}++;
            }
            elsif( $mode =~ /^\d+$/ )
            {
                if( $mode & ( O_CREAT | O_EXCL | O_WRONLY | O_RDWR ) )
                {
                    $opts->{exclusive}++;
                }
                else
                {
                    $opts->{shared}++;
                }
            }
        }

        if( $opts->{shared} || $opts->{exclusive} || $opts->{non_blocking} || $opts->{nb} )
        {
            $self->lock( $opts ) || return( $self->pass_error );
        }
        $io->truncate(0) if( $opts->{truncate} );
    }
    # Opening the file in read mode does not change its file information, so we only 
    # reset finfo if it was opened in write mode.
    $self->finfo->reset if( $self->can_write );
    return( $io );
}

sub open_bin
{
    my $self = shift( @_ );
    my $opts = {};
    $opts = pop( @_ ) if( ref( $_[-1] ) eq 'HASH' );
    $opts->{binmode} = ':raw';
    return( $self->open( @_, $opts ) );
}

sub open_utf8
{
    my $self = shift( @_ );
    my $opts = {};
    $opts = pop( @_ ) if( ref( $_[-1] ) eq 'HASH' );
    $opts->{binmode} = 'utf8';
    return( $self->open( @_, $opts ) );
}

sub opened
{
    my $self = shift( @_ );
    if( @_ )
    {
        return( $self->_set_get_scalar( 'opened', @_ ) );
    }
    else
    {
        my $fh = $self->_set_get_scalar( 'opened' );
        if( !defined( $fh ) || !Scalar::Util::blessed( $fh ) )
        {
            return( $self->new_null );
        }
        # Maybe the underlying file handle was closed, and if so we update our stored value
        if( !CORE::fileno( $fh ) )
        {
            $self->_set_get_scalar( opened => undef() );
            return( $self->new_null );
        }
        # Directory handle
        return( $fh ) if( $self->is_dir );
        if( !$fh->opened )
        {
            return( $self->new_null );
        }
        return( $fh );
    }
}

sub os { return( shift->_set_get_scalar( 'os', @_ ) ); }

sub parent
{
    my $self = shift( @_ );
    # The user is providing a digit indicating the number of hops he wants to go up
    if( @_ && defined( $_[0] ) && $_[0] =~ /^\d+$/ )
    {
        my $n = shift( @_ );
        my $me = $self;
        my $parent = $me->parent;
        my $i = 0;
        while( $parent && ++$i < $n )
        {
            my $p = $parent->parent;
            last if( $p eq $parent );
            $parent = $p;
        }
        return( $parent );
    }
    # No need to compute this twice, send what we have cached
    return( $self->{parent} ) if( $self->{parent} );
    # I deliberately did not do split( '/', $path, -1 ) so that if there is a trailing '/', it will not be counted
    # 2021-03-27: Was working well, but only on Unix systems...
    # my @segments = split( '/', $self->filename, -1 );
    my( $vol, $parent, $file ) = $self->_spec_splitpath( $self->filename );
    $vol //= '';
    $file //= '';
    my @segments = $self->_spec_splitpath( $self->_spec_catfile( [ $parent, $file ] ) );
    pop( @segments );
    return( $self ) if( !scalar( @segments ) );
    # return( $self->new( join( '/', @segments ), ( $r ? ( apache_request => $r ) : () ) ) );
    # return( $self->new( $vol . $self->_spec_catdir( [ @segments ] ) ) );
    $self->{parent} = $self->new( $self->_spec_catpath( $vol, $self->_spec_catdir( [ @segments ] ), '' ), os => $self->{os} );
    return( $self->{parent} );
}

sub parents
{
    my $self = shift( @_ );
    my( $vol, $parent, $file ) = $self->_spec_splitpath( $self->filename );
    my @dirs = CORE::grep{ CORE::length( $_ // '' ) } $self->_spec_splitdir( $parent );
    return( $self->new_array( \@dirs ) );
}

sub print { return( shift->_filehandle_method( 'print', 'file', @_ ) ); }

sub printflush { return( shift->_filehandle_method( 'printflush', 'file', @_ ) ); }

sub printf { return( shift->_filehandle_method( 'printf', 'file', @_ ) ); }

sub println { return( shift->_filehandle_method( 'say', 'file', @_ ) ); }

sub rdev { return( shift->finfo->reset->rdev ); }

sub read
{
    my $self = $_[0];
    return( __PACKAGE__->error( "read() must be called by an object." ) ) if( !( Scalar::Util::blessed( $self ) && $self->isa( 'Module::Generic::File' ) ) );
    my $file = $self->filepath;
    my $io = $self->opened;
    return( $self->error( ( $self->is_dir ? 'Directory' : 'File' ), " \"${file}\" is not opened." ) ) if( !$io );
    if( $self->is_dir )
    {
        my $opts = $self->_get_args_as_hash( @_[1..$#_] );
        $opts->{as_object} //= 0;
        $opts->{exclude_invisible} //= 0;
        if( want( 'LIST' ) )
        {
            # try-catch
            local $@;
            my @all;
            eval
            {
                @all = $io->read;
            };
            if( $@ )
            {
                return( $self->error( "An unexpected error has occurred while trying to read from ", ( $self->is_dir ? 'directory' : 'file' ), " \"${file}\": $@" ) );
            }
            return if( !scalar( @all ) );

            if( $opts->{sort} )
            {
                my $basedir = $self->filename;
                if( $opts->{sort} eq 'modify' )
                {
                    if( $opts->{reverse} )
                    {
                        @all = sort{ [stat( "${basedir}/${b}" )]->[9] <=> [stat( "${basedir}/${a}" )]->[9] } @all;
                    }
                    else
                    {
                        @all = sort{ [stat( "${basedir}/${a}" )]->[9] <=> [stat( "${basedir}/${b}" )]->[9] } @all;
                    }
                }
                elsif( $opts->{sort} eq 'access' )
                {
                    if( $opts->{reverse} )
                    {
                        @all = sort{ [stat( "${basedir}/${b}" )]->[8] <=> [stat( "${basedir}/${a}" )]->[8] } @all;
                    }
                    else
                    {
                        @all = sort{ [stat( "${basedir}/${a}" )]->[8] <=> [stat( "${basedir}/${b}" )]->[8] } @all;
                    }
                }
                elsif( ref( $opts->{sort} ) eq 'CODE' )
                {
                    @all = sort{ $opts->{sort}->( $a, $b ) } @all;
                }
                else
                {
                    @all = sort{ $a cmp $b } @all;
                }
            }

            if( $opts->{as_object} )
            {
                @all = grep( !/^\./, @all ) if( $opts->{exclude_invisible} );
                for( my $i = 0; $i < scalar( @all ); $i++ )
                {
                    $all[$i] = $self->new( $all[$i], base_dir => $self->filename ) || return( $self->pass_error );
                }
            }
            else
            {
                return( grep( !/^\./, @all ) ) if( $opts->{exclude_invisible} );
            }
            return( @all );
        }
        else
        {
            # try-catch
            local $@;
            my $f;
            eval
            {
                $f = $io->read;
            };
            if( $@ )
            {
                return( $self->error( "An unexpected error has occurred while trying to read from ", ( $self->is_dir ? 'directory' : 'file' ), " \"${file}\": $@" ) );
            }
            return( $f ) if( !defined( $f ) );
            if( substr( $f, 0, 1 ) eq '.' && $opts->{exclude_invisible} )
            {
                return( $self->read( $opts ) );
            }

            if( $opts->{as_object} )
            {
                $f = $self->new( $f, base_dir => $self->filename ) || return( $self->pass_error );
            }
            return( $f );
        }
    }
    else
    {
        # $io->read( $buff, $size, $offset );
        return( $io->read( $_[1], $_[2], $_[3] ) ) if( scalar( @_ ) >= 4 );
        # $io->read( $buff, $size );
        return( $io->read( $_[1], $_[2] ) )        if( scalar( @_ ) >= 3 );
        # $io->read( $buff );
        return( $io->read( $_[1] ) )               if( scalar( @_ ) >= 2 );
    }
}

sub readdir
{
    my $self = shift( @_ );
    return( $self->error( "readdir() can only be called on a directory." ) ) if( !$self->is_dir );
    return( $self->read( @_ ) );
}

# perlport: "(Win32, VMS, RISC OS) Not implemented."
sub readlink
{
    my $self = shift( @_ );
    return( $self ) if( $^O =~ /^(mswin32|win32|vms|riscos)$/i );
    return( $self ) if( !$self->exists );
    return( $self ) if( !$self->is_link );
    my $file = $self->filepath;
    my $rv = CORE::readlink( $self->filepath ) || 
        return( $self->error( "An unexpected error occurred while trying to read link \"${file}\": $!" ) );
    return( $self->new( $rv, { base_dir => $self->parent, os => $self->{os} } ) );
}

sub realpath
{
    my $self = shift( @_ );
    my $path = shift( @_ ) || $self->filename;
    $self->_load_class( 'Cwd' ) || return( $self->pass_error );
    # try-catch
    local $@;
    my $real = eval
    {
        return( Cwd::realpath( $path ) );
    };
    return( $self->error( "Error getting the real path for $path: $@" ) ) if( $@ );
    return( $self->new( $real, { base_dir => $self->parent, os => $self->{os} } ) );
}

sub relative
{
    my $self = shift( @_ );
    my $base = @_ ? shift( @_ ) : $self->base_dir;
    return( $self->_spec_abs2rel( [ $self->filepath, $base ] ) );
}

sub remove { return( shift->delete( @_ ) ); }

sub rename { return( shift->move( @_ ) ); }

sub resolve
{
    my $self = shift( @_ );
    my $path = shift( @_ ) || $self->filename;
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{recurse} //= 0;
    my $max_recursion = $self->max_recursion // 0;
    return( $self->error( "Too many recursion. Exceeded the threshold of $max_recursion" ) ) if( $max_recursion > 0 && $opts->{recurse} >= $max_recursion );
    my $os = $self->{os} || $^O;
    my $globbing = CORE::exists( $opts->{globbing} ) ? $opts->{globbing} : $self->{globbing};
    if( substr( $path, 0, 7 ) eq 'file://' )
    {
        $path = URI->new( $path )->file;
    }
    # Those do not work in virtualisation
    if( $globbing && $os eq $^O )
    {
        if( $os =~ /^(mswin32|win32|vms|riscos)$/i )
        {
            $self->_load_class( 'File::DosGlob' ) || return( $self->pass_error );
            $path = File::DosGlob::glob( $path );
        }
        else
        {
            $path = &File::Glob::bsd_glob( $path );
        }
    }
    my( $vol, $dirs, $fname ) = $self->_spec_splitpath( $path );
    my @fragments = $self->_spec_splitdir( $dirs );
    my $curr = $self->new_array;
    my $parent_path  = '';
    foreach my $dir ( @fragments )
    {
        my $current_path = $self->_spec_catdir( [ @$curr, $dir ] );
        # Stop right here. There is a missing path, thus we cannot resolve
        if( !-e( $current_path ) )
        {
            # Return false, but not undef, which we use for errors
            return( '' );
        }
        elsif( $os !~ /^(mswin32|win32|vms|riscos)$/i && -l( $current_path ) )
        {
            # try-catch
            local $@;
            eval
            {
                my $actual = CORE::readlink( $current_path );
                my $before = URI::file->new( $current_path, ( $self->{os} || $^O ) );
                # my $after  = URI::file->new( $actual )->abs( $before )->file( $^O );
                my $after  = $self->_uri_file_abs( $actual, $before );
                $opts->{recurse}++;
                unless( $self->_spec_file_name_is_absolute( $after ) )
                {
                    $after = $self->resolve( $after, $opts );
                }
                my @new = $self->_spec_splitdir( $after );
                $curr = $self->new_array( \@new );
            };
            if( $@ )
            {
                return( $self->error( "An unexpected error occurred while trying to resolve the symbolic link \"$current_path\": $@" ) );
            }
            next;
        }
        $curr->push( $dir );
    }
    # TODO: Remove debugging
    my $debug = $self->debug // 0;
    if( $debug >= 4 )
    {
        my $test = $self->_spec_catpath( $vol, $self->_spec_catdir( [ @$curr ] ), $fname );
        if( !CORE::length( $test ) )
        {
            # Resolved file is empty
        }
    }
    return( $self->new( $self->_spec_catpath( $vol, $self->_spec_catdir( [ @$curr ] ), $fname ), { resolved => 1, os => $self->{os}, ( $self->{base_dir} ? ( base_dir => $self->{base_dir} ) : () ), debug => $self->debug }) );
}

sub resolved { return( shift->_set_get_boolean( 'resolved', @_ ) ); }

sub rmdir
{
    my $self = shift( @_ );
    return( $self ) if( !$self->is_dir );
    my $dir = $self->filename;
    my $rv;
    # try-catch
    local $@;
    eval
    {
        $rv = CORE::rmdir( $dir );
    };
    if( $@ )
    {
        return( $self->error( "An error occurred while trying to remove the directory \"$dir\": $@" ) );
    }
    return( $self->error( "Unable to remove directory \"$dir\": $!. Is it empty?" ) ) if( !$rv );
    return( $self );
}

# $obj->rmtree( $some_dir_path );
# $obj->rmtree( $some_dir_path, $options_hashref );
# Module::Generic::File->rmtree( $some_dir_path );
# Module::Generic::File->rmtree( $some_dir_path, $options_hashref );
# rmtree( $some_dir_path );
# rmtree( $some_dir_path, $options_hashref );
# file( $some_dir_path )->rmtree;
sub rmtree
{
    my $self = &_function2method( \@_ ) || return( __PACKAGE__->pass_error );
    my $dir  = $self->filepath;
    return( $self->error( "Can only call rmtree on a directory." ) ) if( !$self->is_dir );
    my $opts = $self->_get_args_as_hash( @_ );
    if( !$self->_is_class_loadable( 'File::Find' ) )
    {
        return( $self->error( "File::Find is required, but is not installed in your system." ) );
    }
    $self->_load_class( 'File::Find' ) || return( $self->pass_error );
    $opts->{max_files} //= 0;
    $opts->{keep_root} //= 0;
    my $p = +{ map( ( CORE::exists( $opts->{ $_ } ) ? ( $_ => $opts->{ $_ } ) : () ), qw( bydepth dangling_symlinks follow follow_fast follow_skip no_chdir postprocess preprocess untaint untaint_pattern untaint_skip ) ) };
    my $files = $self->new_array;
    $p->{wanted} = sub
    {
        return if( $opts->{max_files} > 0 && $files->length >= $opts->{max_files} );
        $files->push( $File::Find::name );
    };

    # try-catch
    local $@;
    eval
    {
        File::Find::find( $p, $dir );
    };
    if( $@ )
    {
        return( $self->error( "An unexpected error has occurred while trying to scan directory \"$dir\": $@" ) );
    }

    my $total = $files->length;
    my $dirs_to_remove = $self->new_array;
    $files->for(sub
    {
        my( $i, $f ) = @_;
        if( -d( $f ) )
        {
            $dirs_to_remove->push( $f );
            $files->splice( $i, 1 );
            $files->return(-1);
        }
    });

    my $prefix = $opts->{dry_run} ? '[DRY RUN]' : '[LIVE]';

    # first, we remove all files we found with File::Find
    # then, we check those file path to derive their respective directory and we remove them as well
    # We start in reverse order to get the deepest files first
    my $error_files = $self->new_array;
    $files->foreach(sub
    {
        my $f = shift( @_ );
        if( $opts->{dry_run} )
        {
            if( !-e( $f ) || !-w( $f ) )
            {
                $error_files->push( $f );
            }
            else
            {
            }
        }
        else
        {
            # try-catch
            local $@;
            eval
            {
                CORE::unlink( $f ) || do
                {
                    $error_files->push( $f );
                };
            };
            if( $@ )
            {
                $error_files->push( $f );
                warn( "An error occurred while trying to remove file \"$f\": $@" ) if( warnings::enabled( 'Module::Generic' ) );
            }
        }
        return(1);
    });
    if( my $total_err = $error_files->length )
    {
        if( $total_err > 10 )
        {
            return( $self->error( $error_files->length, " files could not be removed." ) );
        }
        else
        {
            return( $self->error( "The following files could not be removed: ", $error_files->join( ', ' )->scalar ) );
        }
    }

    my $cwd = $self->cwd;
    # If our current working directory is or contained by the one we want to remove, 
    # we chdir to the previous directory if any or default system one
    if( $cwd eq $self || $cwd->contains( $self ) )
    {
        my $go_there = sub
        {
            my $where = shift( @_ );
            # try-catch
            local $@;
            eval
            {
                CORE::chdir; # Switch to HOME, or LOGDIR. See chdir in perlfunc
            };
            if( $@ )
            {
                warn( "Unable to chdir to ", ( defined( $where ) ? "\"${where}\"" : 'default system location (if any)' ), ": $@" ) if( warnings::enabled( 'Module::Generic' ) );
            }
        };

        if( my $prev_cwd = $self->_prev_cwd )
        {
            $self->chdir( $prev_cwd ) || $go_there->( $prev_cwd );
        }
        else
        {
             $go_there->();
        }
    }

    $dirs_to_remove->sort->reverse->foreach(sub
    {
        my $d = shift( @_ );
        if( $opts->{dry_run} )
        {
            if( !-e( $d ) || !-w( $d ) )
            {
                $error_files->push( $d );
            }
            else
            {
            }
        }
        else
        {
            # try-catch
            local $@;
            eval
            {
                CORE::rmdir( $d ) || do
                {
                    $error_files->push( $d );
                };
            };
            if( $@ )
            {
                $error_files->push( $d );
                warn( "An error occurred while trying to remove directory \"$d\": $@" ) if( warnings::enabled( 'Module::Generic' ) );
            }
        }
        # Return true
        return(1);
    });
    unless( $opts->{keep_root} || !-e( $dir ) )
    {
        CORE::rmdir( $dir ) || do
        {
            warn( "Unable to remove the directory \"$dir\": $!\n" ) if( warnings::enabled( 'Module::Generic' ) );
        };
    }
    $error_files->foreach(sub
    {
    });
    return( $self );
}

sub rewind { return( shift->_filehandle_method( 'rewind', 'directory', @_ ) ); }

sub rewinddir { return( shift->rewind( @_ ) ); }

sub root_dir
{
    my $self = shift( @_ );
    return( $self->new( $self->_spec_rootdir, { os => $self->{os} }) );
}

sub rootdir { return( shift->root_dir ); }

sub save
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    if( $self->exists && $self->is_directory )
    {
        return( $self->error( "save() can only be used on a file." ) );
    }
    $self->unload( $data, { binmode => ':raw', autoflush => 1 } ) ||
        return( $self->pass_error );
    return( $self );
}

sub say { return( shift->_filehandle_method( 'say', 'file', @_ ) ); }

sub seek { return( shift->_filehandle_method( 'seek', 'file|directory', @_ ) ); }

sub size
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    my $file = $self->filepath;
    if( $self->is_dir )
    {
        if( !$self->_is_class_loadable( 'File::Find' ) )
        {
            return( $self->length );
        }
        $self->_load_class( 'File::Find' ) || return( $self->length );
        my $total = 0;
        $opts->{follow_link} //= 0;
        my $p = +{ map( ( CORE::exists( $opts->{ $_ } ) ? ( $_ => $opts->{ $_ } ) : () ), qw( bydepth dangling_symlinks follow follow_fast follow_skip no_chdir postprocess preprocess untaint untaint_pattern untaint_skip ) ) };
        $p->{follow} = CORE::delete( $opts->{follow_link} );
        $p->{wanted} = sub
        {
            $total += -s( $File::Find::name ) if( -f( $File::Find::name ) );
        };

        # try-catch
        local $@;
        eval
        {
            File::Find::find( $p, $file );
        };
        if( $@ )
        {
            return( $self->error( "An unexpected error has occurred while calling File::Find::find() to compte recursively all files size in directory \"${file}\": $@" ) );
        }
        return( $self->new_number( $total ) );
    }
    else
    {
        return( $self->length );
    }
}

sub slurp { return( shift->load( @_ ) ); }

sub slurp_utf8 { return( shift->load_utf8( @_ ) ); }

sub spew { return( shift->unload( @_ ) ); }

sub spew_utf8 { return( shift->unload_utf8( @_ ) ); }

sub split
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    # e.g. /some/where/my/file.txt
    my $file = $self->filename;
    $opts->{remove_leading_sep} //= 0;
    my( $vol, $path, $base ) = $self->_spec_splitpath( $file );
    # /some/where/my/
    my $frags = [$self->_spec_splitdir( $path )];
    pop( @$frags ) if( scalar( @$frags ) > 1 && !CORE::length( $frags->[-1] ) );
    shift( @$frags ) if( scalar( @$frags ) > 1 && !CORE::length( $frags->[0] ) && $opts->{remove_leading_sep} );
    push( @$frags, $base );
    return( $self->new_array( $frags ) );
}

sub splitdir
{
    my $self = shift( @_ );
    my $path = shift( @_ );
    return( $self->error( "No path was provided to split." ) ) if( !CORE::defined( $path ) || !CORE::length( $path // '' ) );
    return( $self->_spec_splitdir( $path ) );
}

sub splitpath
{
    my $self = shift( @_ );
    return( $self->_spec_splitpath( $self->filename ) );
    my( $vol, $parent, $file ) = $self->_spec_splitpath( $self->filename );
    my @dirs = map{ CORE::length( $_ // '' ) } $self->_spec_splitdir( $parent );
    return( $self->new_array( \@dirs ) );
}

sub spurt { return( shift->unload( @_ ) ); }

sub spurt_utf8 { return( shift->unload_utf8( @_ ) ); }

sub stat { return( shift->finfo->reset ); }

sub stderr { return( &_function2method( \@_ )->_standard_io( 'stderr', @_ ) ); }

sub stdin { return( &_function2method( \@_ )->_standard_io( 'stdin', @_ ) ); }

sub stdout { return( &_function2method( \@_ )->_standard_io( 'stdout', @_ ) ); }

{
    no warnings 'once';
    *stringify = \&load_utf8;
}

sub suffix { return( shift->extension( @_ ) ); }

sub symlink
{
    my $self = shift( @_ );
    # perlport: "symlink (Win32, RISC OS) Not implemented"
    return( $self ) if( $^O =~ /^(mswin32|win32|riscos)$/i );
    my $this = shift( @_ );
    return( $self->error( "No target for symbolic link was provided." ) ) if( !defined( $this ) || !CORE::length( $this ) );
    unless( $self->_is_object( $this ) && $self->_is_a( $this => 'Module::Generic::File' )  )
    {
        if( ref( $this ) && !overload::Method( $this, '""' ) )
        {
            return( $self->error( "I was expecting a string or a stringifyable object, but instead I got '$this'." ) );
        }
        $this = $self->new( "$this", { os => $self->{os} } ) || return( $self->pass_error );
    }

    return( $self->error( "There is already a file at \"${this}\"." ) ) if( $this->exists );
    my $file = $self->filepath;
    my $dest = $this->filepath;
    my $rv;
    # try-catch
    local $@;
    eval
    {
        $rv = CORE::symlink( $file, $dest );
    };
    if( $@ )
    {
        return( $self->error( "An unexpected error has occurred while trying to create a symbolic link from \"${file}\" to \"${dest}\": $@" ) );
    }
    return( $self->error( "Unable to create link from \"${file}\" to \"${dest}\": $!" ) ) if( !$rv );
    return( $self );
}

sub sync { return( shift->_filehandle_method( 'sync', 'file', @_ ) ); }

sub sys_tmpdir { return( __PACKAGE__->new( ref( $_[0] ) ? shift->_spec_tmpdir : File::Spec->tmpdir ) ); }

sub sysread { return( shift->_filehandle_method( 'sysread', 'file', @_ ) ); }

sub sysseek { return( shift->_filehandle_method( 'sysseek', 'file', @_ ) ); }

sub syswrite { return( shift->_filehandle_method( 'syswrite', 'file', @_ ) ); }

sub tell { return( shift->_filehandle_method( 'tell', 'file|directory', @_ ) ); }

sub tempdir { return( &_function2method( \@_ )->tmpdir( @_ ) ); }

sub tempfile
{
    my $self = &_function2method( \@_ ) || __PACKAGE__;
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{tmpdir} //= 0;
    if( CORE::exists( $opts->{unlink} ) )
    {
        $opts->{auto_remove} = CORE::delete( $opts->{unlink} );
    }
    elsif( CORE::exists( $opts->{cleanup} ) )
    {
        $opts->{auto_remove} = CORE::delete( $opts->{cleanup} );
    }
    $opts->{auto_remove} = 0 unless( CORE::exists( $opts->{auto_remove} ) );
    my $uuid = Data::UUID->new;
    my $fname = $uuid->create_str;
    if( CORE::exists( $opts->{extension} ) && !CORE::exists( $opts->{suffix} ) )
    {
        $opts->{suffix} = CORE::delete( $opts->{extension} );
    }
    elsif( CORE::exists( $opts->{ext} ) && !CORE::exists( $opts->{suffix} ) )
    {
        $opts->{suffix} = CORE::delete( $opts->{ext} );
    }

    # $fname .= $opts->{suffix} if( CORE::defined( $opts->{suffix} ) && CORE::length( $opts->{suffix} ) && $opts->{suffix} =~ /^\.[\w\-\_]+$/ );
    if( CORE::defined( $opts->{suffix} ) && CORE::length( $opts->{suffix} ) && $opts->{suffix} =~ /^[\w\-\_\.]+$/ )
    {
        if( $opts->{suffix} !~ /[A-Za-z0-9_]/ )
        {
            warn( "Warning only: suffix provided looks unusual: \"$opts->{suffix}\"\n" ) if( warnings::enabled( 'Module::Generic' ) );
        }
        substr( $opts->{suffix}, 0, 0, '.' ) if( substr( $opts->{suffix}, 0, 1 ) ne '.' );
        $fname .= $opts->{suffix};
    }
    my $dir;
    my $sys_tmpdir = $self->_spec_tmpdir;
    my $base_vol = [$self->_spec_splitpath( $sys_tmpdir )]->[0];
    if( defined( $opts->{dir} ) && CORE::length( $opts->{dir} ) )
    {
        if( !-e( $opts->{dir} ) )
        {
            return( $self->error( "Directory provided \"$opts->{dir}\" does not exist." ) );
        }
        # perl resolves for us if this is a symbolic link
        elsif( !-d( $opts->{dir} ) )
        {
            return( $self->error( "Directory provided \"$opts->{dir}\" is actually not a directory." ) );
        }
        elsif( !-w( $opts->{dir} ) )
        {
            warn( "Warning only: directory provided is not writable for uid $>\n" ) if( warnings::enabled( 'Module::Generic' ) );
        }
        $dir = $opts->{dir};
        $base_vol = [$self->_spec_splitpath( $dir )]->[0];
    }
    elsif( $opts->{tmpdir} )
    {
        # $dir = $self->_spec_catpath( $base_vol, $sys_tmpdir, $uuid->create_str );
        $dir = $self->tmpdir(
            cleanup => $opts->{auto_remove},
            tmpdir  => 1,
        );
        return( $self->error( "Found an existing directory with the name just generated: \"$dir\". This should never happen." ) ) if( -e( $dir ) );
        CORE::mkdir( $dir ) || return( $self->error( "Unable to create temporary directory \"$dir\": $!" ) );
    }

    unless( defined( $dir ) )
    {
        $dir = $sys_tmpdir;
    }
    CORE::delete( @$opts{ qw( dir suffix ) } );
    $opts->{open} //= 0;
    my $open = CORE::delete( $opts->{open} );
    # $opts->{resolved} = 1;
    my( $parent, $me );
    ( $base_vol, $parent, $me ) = $self->_spec_splitpath( $dir );
    $dir = $self->_spec_catdir( [ $parent, $me ] );
    CORE::delete( @$opts{ qw( tmpdir tempdir ) } );
    my $new = $self->new( $self->_spec_catpath( $base_vol, $dir, $fname ), %$opts ) || return( $self->pass_error );
    if( $open )
    {
        # Given, we clobber existing file with '+>', which is inherently dangerous we check first if the file exists, and try up to 3 time to generate a new file name, and return an error if we fail.
        # This is paranoid code to ensure it is safe.
        my $attempts = 0;
        while( $new->exists && ++$attempts < 4 )
        {
            # Get a new one
            $fname = $uuid->create_str;
            $fname .= '.' . $new->extension;
            $new = $self->new( $self->_spec_catpath( $base_vol, $dir, $fname ), %$opts ) || return( $self->pass_error );
        }
        if( $new->exists )
        {
            return( $self->error( "Unable to create a unique temporary file after 4 attempts." ) );
        }
        $opts->{mode} //= '+>';
        my $mode = CORE::delete( $opts->{mode} );
        $new->open( $mode, $opts ) || return( $self->pass_error );
        $new->chmod( $opts->{perms} ) if( CORE::exists( $opts->{perms} ) );
    }
    return( $new );
}

sub tmpdir
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts    = {%$opts};
    no warnings 'once';
    local $Module::Generic::File::DEBUG = $opts->{debug} if( CORE::exists( $opts->{debug} ) );
    my $uuid = Data::UUID->new;
    my $parent;
    my $sys_tmpdir = $self->_spec_tmpdir;
    if( CORE::exists( $opts->{dir} ) && defined( $opts->{dir} ) && CORE::length( $opts->{dir} ) )
    {
        if( !-e( $opts->{dir} ) )
        {
            return( $self->error( "Directory provided \"$opts->{dir}\" does not exist." ) );
        }
        # perl resolves for us if this is a symbolic link
        elsif( !-d( $opts->{dir} ) )
        {
            return( $self->error( "Directory provided \"$opts->{dir}\" is actually not a directory." ) );
        }
        elsif( !-w( $opts->{dir} ) )
        {
            warn( "Warning only: directory provided is not writable for uid $>\n" ) if( warnings::enabled( 'Module::Generic' ) );
        }
        $parent = $opts->{dir};
    }
    elsif( $opts->{tmpdir} )
    {
        $parent = $sys_tmpdir;
    }

    # We need to fallback to the system-wide temporary directory, or else with 'cd', we would risk creating a temporary directory inside another temporary directory.
    unless( defined( $parent ) )
    {
        $parent = $sys_tmpdir;
    }

    # Necessary contortion to accomodate systems like Windows that use 'volume'
    my( $vol, $basedir, $fname ) = $self->_spec_splitpath( $parent );
    my $dir = $self->_spec_catpath( $vol, $self->_spec_catdir( [ $basedir, $fname ] ), $uuid->create_str );
    return( $self->error( "Found an existing directory with the name just generated: \"${dir}\". This should never happen." ) ) if( -e( $dir ) );
    my $perms = CORE::exists( $opts->{perms} )
        ? $opts->{perms}
        : CORE::exists( $opts->{mode} )
            ? $opts->{mode}
            : undef;
    # Apply the requested permissions at creation time. Without an explicit mode,
    # retain the normal mkdir behaviour, which honours the process umask.
    CORE::mkdir( $dir, ( $perms // 0777 ) ) || return( $self->error( "Unable to create temporary directory \"$dir\": $!" ) );
    if( defined( $perms ) )
    {
        # Restore any requested permission bits removed by the umask.
        if( !CORE::chmod( $perms, $dir ) )
        {
            my $error = "Unable to set permissions on temporary directory \"$dir\": $!";
            $error .= "; unable to remove directory: $!" if( !CORE::rmdir( $dir ) );
            return( $self->error( $error ) );
        }
    }
    # These options have already been consumed and must not be passed to init().
    CORE::delete( @$opts{ qw( dir tmpdir mode perms ) } );
    $opts->{resolved} = 1;
    if( CORE::exists( $opts->{unlink} ) )
    {
        $opts->{auto_remove} = CORE::delete( $opts->{unlink} );
    }
    elsif( CORE::exists( $opts->{cleanup} ) )
    {
        $opts->{auto_remove} = CORE::delete( $opts->{cleanup} );
    }
    $opts->{auto_remove} = 0 unless( CORE::exists( $opts->{auto_remove} ) );
    return( $self->new( $dir, $opts ) );
}

sub tmpnam { return( shift->tmpname( @_ ) ); }

sub tmpname { return( shift->tempfile( @_ )->basename ); }

sub touch
{
    my $self = shift( @_ );
    my $file = $self->filepath;
    if( !$self->exists )
    {
        my $io = $self->open( '>' ) || return( $self->pass_error );
        $io->close;
    }
    else
    {
        # works for both directory and files
        my $now = time();
        CORE::utime( $now, $now, $file );
    }
    return( $self );
}

# Idea borrowed from Path::Tiny
sub touchpath
{
    my $self = shift( @_ );
    $self->parent->mkpath || return( $self->pass_error( $self->parent->error ) );
    return( $self->touch );
}

sub truncate { return( shift->_filehandle_method( 'truncate', 'file', @_ ) ); }

sub type
{
    my $self = shift( @_ );
    if( @_ )
    {
        $self->_set_get_scalar( 'type', @_  );
    }
    # Try to guess it
    elsif( !$self->{type} && $self->exists )
    {
        $self->_set_get_scalar( type => $self->is_dir ? 'directory' : 'file' );
    }
    return( $self->_set_get_scalar( 'type' ) );
}

sub uid { return( shift->finfo->reset->uid ); }

sub ungetc { return( shift->_filehandle_method( 'ungetc', 'file', @_ ) ); }

sub unlink
{
    my $self = shift( @_ );
    return( $self->error( "Cannot call unlink on a directory." ) ) if( $self->is_dir );
    my $file = $self->filepath;
    # Would only remove the most recent version on VMS
    CORE::unlink( $file ) || return( $self->error( "Unable to remove file \"${file}\": $!" ) );
    return( $self );
}

sub unload
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    return( $self ) if( ( ref( $data ) eq 'SCALAR' && !CORE::length( $$data ) ) || ( !ref( $data ) && !CORE::length( $data ) ) );
    return( $self->error( "I was expecting either a string or a scalar reference, but instead I got '$data'." ) ) if( ref( $data ) && ref( $data ) ne 'SCALAR' && !overload::Method( $data, '""' ) );
    return( $self ) if( $self->is_dir );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{append} //= 0;
    $opts->{lock} //= 0;
    my $file = $self->filepath;
    my $io;
    my $opened = $io = $self->opened;
    if( !$opened )
    {
        if( $opts->{append} )
        {
            $io = $self->open( '>>', $opts ) || return( $self->pass_error );
        }
        else
        {
            $io = $self->open( '>', $opts ) || return( $self->pass_error );
        }
    }
    elsif( !$self->can_write )
    {
        return( $self->error( "File \"$file\" is opened, but not in write mode. Cannot unload data into it." ) );
    }
    $self->lock if( $opts->{lock} );
    if( !$io->print( ref( $data ) ? $$data : $data ) )
    {
        $self->unlock if( $opts->{lock} );
        return( $self->error( "Unable to print ", CORE::length( ref( $data ) ? $$data : $data ), " bytes of data to file \"${file}\": $!" ) );
    }
    $self->unlock if( $opts->{lock} );
    # close it if it were close before we opened it
    $io->close if( !$opened );
    return( $self );
}

sub unload_csv
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    return( $self ) if( $self->is_dir );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{binmode} //= 'utf-8';
    my $sep  = $opts->{sep_char} || $opts->{separator} || $opts->{sep} || ',';
    $opts->{sep_char} //= $sep;
    $opts->{quote_char} //= '"';
    $opts->{escape_char} //= '"';
    $opts->{binary} //= 1;
    $opts->{autoflush} //= 1;
    my @core_options = qw(
        accessors allow_loose_escapes allow_loose_quotes always_quote
        allow_unquoted_escape allow_whitespace auto_diag binary blank_is_undef callbacks
        comment_str decode_utf8 diag_verbose eol empty_is_undef escape_char escape_null
        formula formula_handling keep_meta_info quote quote_binary quote_char quote_empty
        quote_space sep sep_char skip_empty_rows strict types undef_str verbatim
    );
    # my @text_csv_opts = grep{ exists( $opts->{ $_ } ) } @core_options;
    my $args = {};
    foreach my $k ( @core_options )
    {
        if( exists( $opts->{ $k } ) )
        {
            # We remove the options from $opts, so we can pass the remaining options to our 'open' method.
            # We could do without, but it is cleaner this way.
            $args->{ $k } = delete( $opts->{ $k } );
        }
    }

    my $headers  = $opts->{headers} || [];

    if( Scalar::Util::reftype( $data // '' ) ne 'ARRAY' && ref( $data // '' ) ne 'CODE' )
    {
        return( $self->error( "Data provided is not an array reference or anonymous subroutine." ) );
    }
    elsif( !$self->_load_class( 'Text::CSV' ) )
    {
        return( $self->error( "Text::CSV does not seem to be installed." ) );
    }

    $opts->{lock} //= 0;
    my $file = $self->filepath;
    my $callback;
    if( ref( $data ) eq 'CODE' )
    {
        $callback = $data;
    }

    my $io;
    my $opened = $io = $self->opened;
    if( !$opened )
    {
        if( $opts->{append} )
        {
            $io = $self->open( '>>', $opts ) || return( $self->pass_error );
        }
        else
        {
            $io = $self->open( '>', $opts ) || return( $self->pass_error );
        }
    }
    elsif( !$self->can_write )
    {
        return( $self->error( "File \"$file\" is opened, but not in write mode. Cannot unload data into it." ) );
    }

    my $csv;
    # try-catch
    local $@;
    eval
    {
        $csv = Text::CSV->new( $args );
    };
    if( $@ )
    {
        return( $self->error( "Error instantiating a new Text::CSV object: $@" ) );
    }

    my( $is_array, $is_hash );
    my $warnings_enabled = $self->_is_warnings_enabled( 'Module::Generic' );
    $self->lock if( $opts->{lock} );
    # The user has provided us with a callback to get the data to write to the CSV file
    if( defined( $callback ) )
    {
        my $n = 0;
        my $cols = $opts->{cols} // $opts->{columns};
        while(1)
        {
            $n++;
            my $row = eval
            {
                $callback->( $self );
            };
            if( $@ )
            {
                $self->unlock if( $opts->{lock} );
                return( $self->error( "An error has occurred while trying to execute the callback for CSV line No $n: $@" ) );
            }
            elsif( !$row )
            {
                last;
            }
            # We make sure the data received is acceptable
            elsif( Scalar::Util::reftype( $row // '' ) eq 'ARRAY' )
            {
                $is_array //= 1;
            }
            elsif( ref( $row // '' ) eq 'HASH' )
            {
                $is_hash //= 1;
            }
            else
            {
                warn( "CSV row of data returned by the callback is neither an array or an hash reference for CSV line $n." ) if( $warnings_enabled );
                next;
            }

            # This is done once
            unless( defined( $is_array ) && defined( $is_hash ) )
            {
                $is_array = Scalar::Util::reftype( $row // '' ) eq 'ARRAY' ? 1 : 0;
                $is_hash  = ref( $row // '' ) eq 'HASH' ? 1 : 0;
                if( $headers eq 'auto' )
                {
                    if( !$is_hash )
                    {
                        warn( "You can only set the option 'headers' to 'auto' when you provide an array reference of hash reference." ) if( $self->_is_warnings_enabled( 'Module::Generic' ) );
                        $headers = [];
                    }
                    else
                    {
                        # We sort it to make it predictable
                        $headers = [sort( keys( %$row ) )];
                    }
                }
                elsif( Scalar::Util::reftype( $headers ) ne 'ARRAY' )
                {
                    $self->unlock if( $opts->{lock} );
                    return( $self->error( "Invalid value provided for 'headers'. It can only be an array reference of headers or 'auto' (if the data is an array of hash reference)." ) );
                }

                if( defined( $headers ) && scalar( @$headers ) )
                {
                    $n = 1;
                    eval
                    {
                        $csv->say( $io => $headers );
                    };
                    if( $@ )
                    {
                        $self->unlock if( $opts->{lock} );
                        return( $self->error( "Error writing the CSV headers to the file ${file}: $@" ) );
                    }
                    elsif( my $error = $csv->error_diag )
                    {
                        warn( "Warning: error trying to write headers for line $n to the CSV file ${file}: ${error}" ) if( $warnings_enabled );
                    }
                }
            }

            if( $is_array && ref( $row ) eq 'HASH' || $is_hash && Scalar::Util::reftype( $row // '' ) eq 'ARRAY' )
            {
                warn( "Row data type switched at line $n. Expected " . ( $is_array ? 'array' : 'hash' ) . " reference." ) if( $warnings_enabled );
                next;
            }
            elsif( $is_array )
            {
                eval
                {
                    $csv->say( $io => $row );
                };
                if( $@ )
                {
                    $self->unlock if( $opts->{lock} );
                    return( $self->error( "Error writing the CSV data for line $n to the file ${file}: $@" ) );
                }
                elsif( my $error = $csv->error_diag )
                {
                    warn( "Warning: error trying to write data for line $n to the file ${file}: ${error}" ) if( $warnings_enabled );
                }
            }
            elsif( $is_hash )
            {
                unless( defined( $cols ) && Scalar::Util::reftype( $cols // '' ) eq 'ARRAY' )
                {
                    $cols = ( defined( $headers ) && scalar( @$headers ) ) ? $headers : [sort( keys( %$row ) )];
                }
                my $vals = [@$row{ @$cols }];
                eval
                {
                    $csv->say( $io => $vals );
                };
                if( $@ )
                {
                    $self->unlock if( $opts->{lock} );
                    return( $self->error( "Error writing the CSV data for line $n to the file ${file}: $@" ) );
                }
                elsif( my $error = $csv->error_diag )
                {
                    warn( "Warning: error trying to write data for line $n to the file ${file}: ${error}" ) if( $warnings_enabled );
                }
            }
        }
    }
    elsif( scalar( @$data ) )
    {
        $is_array = Scalar::Util::reftype( $data->[0] // '' ) eq 'ARRAY';
        $is_hash  = ref( $data->[0] // '' ) eq 'HASH';
        if( !$is_array && !$is_hash )
        {
            $self->unlock if( $opts->{lock} );
            return( $self->error( "Data provided is neither an array reference nor an hash reference." ) );
        }
        elsif( $headers eq 'auto' )
        {
            if( !$is_hash )
            {
                warn( "You can only set the option 'headers' to 'auto' when you provide an array reference of hash reference." ) if( $self->_is_warnings_enabled( 'Module::Generic' ) );
                $headers = [];
            }
            else
            {
                # We sort it to make it predictable
                $headers = [sort( keys( %{$data->[0]} ) )];
            }
        }
        elsif( Scalar::Util::reftype( $headers ) ne 'ARRAY' )
        {
            $self->unlock if( $opts->{lock} );
            return( $self->error( "Invalid value provided for 'headers'. It can only be an array reference of headers or 'auto' (if the data is an array of hash reference)." ) );
        } 

        if( defined( $headers ) && scalar( @$headers ) )
        {
            eval
            {
                $csv->say( $io => $headers );
            };
            if( $@ )
            {
                $self->unlock if( $opts->{lock} );
                return( $self->error( "Error writing the CSV headers to the file ${file}: $@" ) );
            }
            elsif( my $error = $csv->error_diag )
            {
                warn( "Warning: error trying to write headers to the CSV file ${file}: ${error}" ) if( $warnings_enabled );
            }
        }

        if( $is_array )
        {
            for( my $i = 0; $i < scalar( @$data ); $i++ )
            {
                eval
                {
                    $csv->say( $io => $data->[$i] );
                };
                if( $@ )
                {
                    $self->unlock if( $opts->{lock} );
                    return( $self->error( "Error writing the CSV data at offset $i to the file ${file}: $@" ) );
                }
            }
        }
        elsif( $is_hash )
        {
            my $cols = $opts->{cols} // $opts->{columns};
            unless( defined( $cols ) && Scalar::Util::reftype( $cols // '' ) eq 'ARRAY' )
            {
                $cols = ( defined( $headers ) && scalar( @$headers ) ) ? $headers : [sort( keys( %{$data->[0]} ) )];
            }
            for( my $i = 0; $i < scalar( @$data ); $i++ )
            {
                my $ref = $data->[$i];
                my $vals = [@$ref{ @$cols }];
                eval
                {
                    $csv->say( $io => $vals );
                };
                if( $@ )
                {
                    $self->unlock if( $opts->{lock} );
                    return( $self->error( "Error writing the CSV data at offset $i to the file ${file}: $@" ) );
                }
                elsif( my $error = $csv->error_diag )
                {
                    warn( "Warning: error trying to write data for offset ${i} to the file ${file}: ${error}" ) if( $warnings_enabled );
                }
            }
        }
    }
    $self->unlock if( $opts->{lock} );
    # close it if it were close before we opened it
    $io->close if( !$opened );
    return( $self );
}

sub unload_json
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    # my $j = JSON->new->allow_nonref->allow_blessed->convert_blessed->allow_tags->relaxed;
    my $j = $self->new_json->allow_tags(0) || return( $self->pass_error );
    my $equi =
    {
        order   => 'canonical',
        ordered => 'canonical',
        sorted  => 'canonical',
        sort    => 'canonical',
    };

    foreach my $opt ( keys( %$opts ) )
    {
        # We already save the data using the binmode utf8, so we do not want JSON to also encode it into utf8
        next if( $opt eq 'utf8' );
        my $ref;
        $ref = $j->can( exists( $equi->{ $opt } ) ? $equi->{ $opt } : $opt ) || do
        {
            warn( "Unknown JSON option '${opt}'\n" ) if( $self->_warnings_is_enabled( 'Module::Generic' ) );
            next;
        };

        # try-catch
        local $@;
        eval
        {
            $ref->( $j, $opts->{ $opt } );
        };
        if( $@ )
        {
            if( $@ =~ /perl[[:blank:]\h]+structure[[:blank:]\h]+exceeds[[:blank:]\h]+maximum[[:blank:]\h]+nesting[[:blank:]\h]+level/i )
            {
                my $max = $j->get_max_depth;
                return( $self->error( "Unable to encode perl data to json: $@ (max_depth value is ${max})" ) );
            }
            else
            {
                return( $self->error( "Unable to encode perl data to json: $@" ) );
            }
        }
    }
    my $json = $j->encode( $data );
    $self->unload_utf8( $json ) || return( $self->pass_error );
}

sub unload_perl
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    my $callback;
    if( $opts->{pretty} )
    {
        $self->_load_class( 'Data::Pretty' ) ||
            return( $self->error );
        $callback = sub{ return( Data::Pretty::dump( @_ ) ); };
    }
    elsif( $opts->{callback} && ref( $opts->{callback} ) eq 'CODE' )
    {
        $callback = $opts->{callback};
    }
    else
    {
        $self->_load_class( 'Data::Dump' ) || return( $self->pass_error );
        no warnings 'once';
        local $Data::Dump::INDENT = $opts->{indent} if( exists( $opts->{indent} ) );
        local $Data::Dump::TRY_BASE64 = $opts->{max_binary_size} if( exists( $opts->{max_binary_size} ) );
        local $Data::Dump::LINEWIDTH = $opts->{max_width} if( exists( $opts->{max_width} ) );
        $callback = sub{ return( Data::Dump::dump( @_ ) ); };
    }

    my $rv;
    # try-catch
    local $@;
    eval
    {
        $rv = $self->unload_utf8( $callback->( $data ) );
    };
    if( $@ )
    {
        return( $self->error( "Unable to dump perl data to file: $@" ) );
    }
    return( $self->pass_error ) if( !$rv );
    return( $rv );
}

sub unload_utf8
{
    my $self = shift( @_ );
    my $data = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{binmode} = 'utf8';
    return( $self->unload( $data, $opts ) );
}

sub unlock
{
    my $self = shift( @_ );
    return( $self ) if( !$self->locked );
    my $file = $self->filepath;
    my $io = $self->opened;
    return( $self->error( "File is not opened yet. You must open the file \"${file}\" first to unlock semaphore." ) ) if( !$io );

    my $repo_key = "$file";
    my $repo = Module::Generic::Global->new( 'fd_locks' => CORE::ref( $self ), key => $repo_key ) ||
        return( $self->pass_error( Module::Generic::Global->error ) );
    my $rv = $repo->lock;
    if( !$rv )
    {
        warn( "Failed to acquire a shared lock for file $file: ", $repo->error ) if( $self->_is_warnings_enabled( 'Module::Generic' ) );
    }
    my $current_state = $repo->get || {};
    if( ref( $current_state ) eq 'HASH' &&
        (
            CORE::exists( $current_state->{tid} ) &&
            $current_state->{tid} != ( HAS_THREADS ? threads->tid() : 0 )
        ) ||
        (
            int( $current_state->{tid} ) == 0 &&
            $current_state->{pid} != $$
        ) )
    {
        warn( "Process $$ from thread ", ( HAS_THREADS ? threads->tid() : 0 ), " attempted to unlock file \"$file\" owned by thread $current_state->{tid} and pid $current_state->{pid} registered in class ", $current_state->{caller}->[0], " at line ", $current_state->{caller}->[2] ) if( $self->_is_warnings_enabled( 'Module::Generic' ) );
    }

    my $flags = LOCK_UN;
    my $rc;
    # try-catch
    local $@;
    eval
    {
        $rc = $io->flock( $flags );
    };
    if( $@ )
    {
        my $e = $@;
        $e =~ s/\r?\n$//gs;
        # Not strictly necessary
        $repo->unlock;
        return( $self->error({ message => "Unable to unlock file \"${file}\": $e", code => 500 }) );
    }

    if( $rc )
    {
        $self->locked(0);
        $repo->unlock;
        $repo->remove;
    }
    else
    {
        # Not strictly necessary
        $repo->unlock;
        return( $self->error( "Unable to remove the lock from file \"${file}\" using flags '$flags': $!" ) );
    }
    return( $self );
}

sub unmap
{
    my $self = shift( @_ );
    return( $self->error( "No variable provided to unmap" ) ) if( !scalar( @_ ) );
    return( $self->error( "Variable provided is undefined" ) ) if( !defined( $_[0] ) );
    if( !$self->_load_class( 'File::Map' ) )
    {
        return( $self->error( "Unable to unmap. File::Map is not installed on your system" ) );
    }
    # try-catch
    local $@;
    eval
    {
        File::Map::unmap( $_[0] );
    };
    if( $@ )
    {
        return( $self->error( "Error calling File::Map::unmap on the variable provided: $@" ) );
    }
    return( $self );
}

sub uri
{
    my $self = shift( @_ );
    return( $self->_uri_file_class->new( $self->filename ) );
}

sub use_file_map { return( shift->_set_get_boolean( 'use_file_map', @_ ) ); }

sub utime
{
    my $self = shift( @_ );
    # $atime and $mtime may very well be null, in which case, on most system this will
    # set those time to current time.. See man page of utime(2)
    my( $atime, $mtime ) = @_;
    return( CORE::utime( $atime, $mtime, $self->filename ) );
}

sub volume
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $vol = shift( @_ );
        my $fpath = $self->filepath;
        my( $old_vol, $dir, $fname ) = $self->_spec_splitpath( $fpath );
        $self->filename( $self->_spec_catpath( $vol, $dir, $fname ) );
        return( $old_vol );
    }
    return( [$self->_spec_splitpath( $self->filepath )]->[0] );
}

# $f->write( $data );
# $f->write( @list_of_data );
sub write
{
    my $self = shift( @_ );
    return( __PACKAGE__->error( "read() must be called by an object." ) ) if( !( Scalar::Util::blessed( $self ) && $self->isa( 'Module::Generic::File' ) ) );
    my $file = $self->filepath;
    # Noop
    return( $self ) if( $self->is_dir );
    my $io = $self->opened;
    return( $self->error( "File \"${file}\" is not opened." ) ) if( !$io );
    return( $self->error( "File \"${file}\" is not opened with write permission." ) ) if( !$self->can_write );
    # Nothing to write was provided
    return( $self ) if( !scalar( @_ ) );

    my $rv;
    # try-catch
    local $@;
    eval
    {
        $rv = $io->print( @_ );
    };
    if( $@ )
    {
        return( $self->error( "An unexpected error has occurred while trying to write to file \"${file}\": $@" ) );
    }
    return( $self->error( "Unable to print data to file \"${file}\": $!" ) ) if( !$rv );
    return( $self );
}

# Copies the regular file, or the content readable at $from, to $to.
# The data is written to a temporary file in the same directory as the target and renamed into
# place only once complete. Thus $to is only ever seen with its previous content or with its
# entire new content, and any failure leaves it untouched.
# Atomicity is impossible when $to is a file handle or a special file (device, named pipe, etc.),
# so in those cases only we write to it directly.
# With the 'move' option this is the second half of a cross-filesystem move: source metadata are
# preserved and we ensure the source has not changed while we were reading it.
sub _atomic_copy
{
    my $self = shift( @_ );
    my( $from, $to, $opts ) = @_;
    my $what = $opts->{move} ? 'move' : 'copy';
    my $prefix = "Unable to $what file \"${from}\" to \"${to}\"";
    $self->_load_class( 'Cwd' ) || return( $self->pass_error );
    CORE::open( my $in, '<:raw', $from ) || return( $self->error( "${prefix}: $!" ) );
    # Check the file handle so we are looking at the data we actually read.
    my @src = Time::HiRes::stat( $in );
    return( $self->error( "${prefix}: the source is a directory, and only files can be copied." ) ) if( -d( $in ) );

    if( ref( $to ) )
    {
        # sysread/syswrite die on a handle with a utf8 layer.
        return( $self->error( "${prefix}: the destination file handle has a utf8 layer. Use binmode() on it first." ) ) if( grep{ $_ eq 'utf8' } PerlIO::get_layers( $to, output => 1 ) );
        # syswrite bypasses the buffer, so flush anything pending first.
        $to->flush;
        $self->_atomic_write( $in, $to ) || return( $self->error( "${prefix}: $!" ) );
        return( $self );
    }

    my @dst = CORE::stat( $to );
    if( @dst && !-f( _ ) && !$opts->{move} )
    {
        # Do not use O_CREAT: if the special file has disappeared, we must not replace it
        # with a regular file.
        CORE::sysopen( my $out, $to, O_WRONLY ) || return( $self->error( "${prefix}: $!" ) );
        CORE::binmode( $out );
        $self->_atomic_write( $in, $out ) || return( $self->error( "${prefix}: $!" ) );
        CORE::close( $out ) || return( $self->error( "${prefix}: $!" ) );
        return( $self );
    }
    # On copy, update the file the symlink points to. On move, replace the link itself
    # (same behaviour as rename). Without 'overwrite', leave the link alone and let
    # _atomic_install report it.
    if( $opts->{overwrite} && !$opts->{move} && -l( $to ) )
    {
        my $real = Cwd::realpath( $to );
        return( $self->error( "${prefix}: cannot resolve the symbolic link: $!" ) ) if( !defined( $real ) || !CORE::length( $real ) );
        $to = $real;
    }
    # Inode 0 is meaningless on some platforms.
    if( @dst && $dst[1] && $dst[0] eq $src[0] && $dst[1] eq $src[1] )
    {
        return( $self->error( "${prefix}: they are the same file." ) );
    }

    # uid, gid and mode the new file should have.
    # A new inode is created, so without this a protected file would become world-readable.
    # When there is nothing to preserve, the kernel applies the umask or the directory default ACL.
    my $meta;
    if( $opts->{move} )
    {
        $meta = [@src[4, 5], ( $src[2] & 07777 )];
    }
    elsif( @dst )
    {
        # setuid/setgid bits belonged to the previous content, not the new one.
        $meta = [@dst[4, 5], ( $dst[2] & 01777 )];
    }

    my( $vol, $dir ) = File::Spec->splitpath( $to );
    my $sync = $opts->{sync} && $Config::Config{d_fsync};
    my( $tmp, $out );
    # try-catch
    local $@;
    my( $rv, $err );
    # Even if an alarm or a die from a signal handler is in flight, we still need to
    # clean up the temporary file before letting the exception propagate.
    my $ok = eval
    {
        for( 1..10 )
        {
            my $path = File::Spec->catpath( $vol, $dir, sprintf( '.%x-%x-%08x.tmp', $$, Time::HiRes::time() * 1000000, CORE::int( CORE::rand( 0xffffffff ) ) ) );
            # O_EXCL means we never open a file (or follow a symlink) that someone else
            # already created. That is what makes this safe, not the randomness of the name.
            if( CORE::sysopen( $out, $path, ( O_WRONLY | O_CREAT | O_EXCL ), ( $meta ? 0600 : 0666 ) ) )
            {
                $tmp = $path;
                last;
            }
            last if( !$!{EEXIST} );
        }
        if( !defined( $tmp ) )
        {
            $err = "cannot create a temporary file in the target directory, which is required to do this atomically: $!";
            return(1);
        }
        CORE::binmode( $out );
        $self->_atomic_write( $in, $out ) || do{ $err = $!; return(1); };
        $self->_atomic_metadata( $out, $tmp, $meta, $opts->{move} ) if( $meta );
        if( $sync && !$out->sync && ( $!{EIO} || $!{ENOSPC} || $!{EDQUOT} ) )
        {
            $err = $!;
            return(1);
        }
        # Some errors (quota, NFS) are only reported on close.
        CORE::close( $out ) || do{ $err = $!; return(1); };
        if( $opts->{move} )
        {
            my $utime = Time::HiRes->can( 'utime' );
            $utime ? $utime->( @src[8, 9], $tmp ) : CORE::utime( @src[8, 9], $tmp );
            # The source will be removed, so we must not lose writes that arrived while we were reading.
            my @now = Time::HiRes::stat( $from );
            if( !@now || CORE::join( ',', @now[0, 1, 7, 9] ) ne CORE::join( ',', @src[0, 1, 7, 9] ) )
            {
                $err = 'the source was modified while it was being read.';
                return(1);
            }
        }
        $self->_atomic_install( $tmp, $to, $opts->{overwrite} ) || do{ $err = $!; return(1); };
        undef( $tmp );
        # The new directory entry also needs to reach stable storage.
        # This is best-effort: some platforms cannot do it, and the file is already in place.
        $dir = File::Spec->catpath( $vol, $dir, '' );
        $dir = File::Spec->curdir if( !CORE::length( $dir ) );
        if( $sync && CORE::open( my $dh, '<', $dir ) )
        {
            $dh->sync;
        }
        $rv = 1;
        return(1);
    };
    my $e = $@;
    if( !$rv )
    {
        # Must be closed first or unlink fails under Windows.
        CORE::close( $out ) if( $out );
        CORE::unlink( $tmp ) if( defined( $tmp ) );
        die( $e ) if( !$ok );
        return( $self->error( "${prefix}: $err" ) );
    }
    return( $self );
}

# Renames $from to $to on the same filesystem.
# Returns true on success, false with $! set on failure.
sub _atomic_install
{
    my $self = shift( @_ );
    my( $from, $to, $overwrite ) = @_;
    return( CORE::rename( $from, $to ) ) if( $overwrite );
    # rename silently replaces the target. Checking existence first would race.
    # link fails if the target exists, even if it is a dangling symlink.
    # Whether link follows a symlink is platform-dependent, so we avoid it for links.
    if( $Config::Config{d_link} && !-l( $from ) )
    {
        if( CORE::link( $from, $to ) )
        {
            return(1) if( CORE::unlink( $from ) );
            my $errno = $! + 0;
            CORE::unlink( $to );
            $! = $errno;
            return(0);
        }
        return(0) if( $!{EEXIST} || $!{EXDEV} || $!{ENOENT} );
    }
    # No hard links (FAT, or the kernel refuses). Reserve the name with an empty file
    # and then replace it.
    CORE::sysopen( my $fh, $to, ( O_WRONLY | O_CREAT | O_EXCL ), 0600 ) || return(0);
    CORE::close( $fh );
    return(1) if( CORE::rename( $from, $to ) );
    my $errno = $! + 0;
    CORE::unlink( $to );
    $! = $errno;
    return(0);
}

# Sets uid, gid and mode on the temporary file.
# Best effort only: only root can change the owner, and some filesystems have no
# ownership concept. Must never end up granting broader access than before.
sub _atomic_metadata
{
    my $self = shift( @_ );
    my( $fh, $file, $meta, $special ) = @_;
    my( $uid, $gid, $mode ) = @$meta;
    # Operate on the file handle so we are sure we are touching our own file.
    my $chown = $Config::Config{d_fchown} ? $fh : $file;
    my $chmod = $Config::Config{d_fchmod} ? $fh : $file;
    my @now = CORE::stat( $fh );
    my $same_gid = ( $now[5] == $gid || CORE::chown( -1, $gid, $chown ) );
    my $same_uid = ( $now[4] == $uid || CORE::chown( $uid, -1, $chown ) );
    # Group changed: do not give the new group more access than "other" previously had.
    $mode &= ~( 0070 & ~( ( $mode & 0007 ) << 3 ) ) if( !$same_gid );
    $mode &= 01777 if( !$special || !$same_uid || !$same_gid );
    # chmod after chown, because chown clears setuid/setgid.
    # We created the file, so this only fails if the filesystem has no permission support.
    CORE::chmod( $mode, $chmod );
    return( $self );
}

# Moves a regular file, a symlink or a directory to $to.
sub _atomic_move
{
    my $self = shift( @_ );
    my( $from, $to, $opts ) = @_;
    my @src = CORE::lstat( $from );
    my $prefix = "Unable to move file \"${from}\" to \"${to}\"";
    return( $self->error( "${prefix}: $!" ) ) if( !@src );
    my $is_link = -l( _ );
    my $is_dir  = -d( _ );
    my $is_file = -f( _ );

    # A file handle has no path we can rename to.
    if( ref( $to ) )
    {
        $self->_atomic_copy( $from, $to, $opts ) || return( $self->pass_error );
        CORE::unlink( $from ) || return( $self->error( "The file \"${from}\" was copied, but could not be removed: $!" ) );
        return( $self );
    }

    # rename never replaces a file (or a non-empty directory) with a directory.
    return( $self ) if( $is_dir ? CORE::rename( $from, $to ) : $self->_atomic_install( $from, $to, $opts->{overwrite} ) );
    my $errno = $! + 0;
    # On NFS the rename may have succeeded on the server but the reply was lost.
    # The retry then fails because the source is gone.
    if( $!{ENOENT} && !CORE::lstat( $from ) )
    {
        my @dst = CORE::lstat( $to );
        return( $self ) if( @dst && $src[1] && $dst[1] eq $src[1] );
    }
    $! = $errno;
    return( $self->error( "${prefix}: $!" ) ) if( !$!{EXDEV} );

    # Target is on another filesystem.
    if( $is_link )
    {
        my $link = CORE::readlink( $from );
        my( $vol, $dir ) = File::Spec->splitpath( $to );
        my $tmp = File::Spec->catpath( $vol, $dir, sprintf( '.%x-%x-%08x.tmp', $$, Time::HiRes::time() * 1000000, CORE::int( CORE::rand( 0xffffffff ) ) ) );
        # symlink fails if the target already exists, same as link.
        CORE::symlink( $link, $tmp ) || return( $self->error( "${prefix}: $!" ) );
        if( !$self->_atomic_install( $tmp, $to, $opts->{overwrite} ) )
        {
            my $err = "$!";
            CORE::unlink( $tmp );
            return( $self->error( "${prefix}: $err" ) );
        }
    }
    elsif( $is_file )
    {
        # Source will be unlinked, so force the data to stable storage regardless of the caller's choice.
        $self->_atomic_copy( $from, $to, { %$opts, move => 1, sync => 1 } ) || return( $self->pass_error );
    }
    else
    {
        return( $self->error( "${prefix}: only regular files and symbolic links can be moved to another file system." ) );
    }
    # Do not remove the target if unlink fails: we may have replaced an existing file,
    # and it is better to have the data twice than not at all.
    CORE::unlink( $from ) || return( $self->error( "The file \"${from}\" was copied to \"${to}\", but could not be removed: $!" ) );
    return( $self );
}

# Writes everything readable from $in to $out.
# Returns true on success, false with $! set on failure.
sub _atomic_write
{
    my $self = shift( @_ );
    my( $in, $out ) = @_;
    my $buf;
    while(1)
    {
        my $bytes = CORE::sysread( $in, $buf, 1048576 );
        # Interrupted by a signal
        next if( !defined( $bytes ) && $!{EINTR} );
        return(0) if( !defined( $bytes ) );
        return(1) if( !$bytes );
        my $offset = 0;
        while( $offset < $bytes )
        {
            my $written = CORE::syswrite( $out, $buf, $bytes - $offset, $offset );
            next if( !defined( $written ) && $!{EINTR} );
            return(0) if( !$written );
            $offset += $written;
        }
    }
}

sub _filehandle_method
{
    my $self = shift( @_ );
    # e.g. print, printf, seek, tell, rewinddir, close, etc
    my $what = shift( @_ );
    # 'file' or 'directory'
    my $for  = shift( @_ );
    my $file = $self->filepath;
    my $type = $self->is_dir ? 'directory' : 'file';
    my $ok = [CORE::split( /\|/, $for )];
    return( $self->error( "You cannot call \"${what}\" on a ${type}. You can only call this on ${for}" ) ) if( !scalar( CORE::grep( $_ eq $type, @$ok ) ) );
    my $opened = $self->opened || 
        return( $self->error( ucfirst( $type ), " \"${file}\" is not opened yet." ) );
    # return( $opened->$what( @_ ) );
    my @rv = ();
    # try-catch
    local $@;
    eval
    {
        if( wantarray() )
        {
            @rv = $opened->$what( @_ );
        }
        else
        {
            $rv[0] = $opened->$what( @_ );
        }
    };
    if( $@ )
    {
        warn( "An unexpected error occurred while trying to call ${what} on ${type} \"${file}\": $@\n" );
        return( $self->error( "An unexpected error occurred while trying to call ${what} on ${type} \"${file}\": $@" ) );
    }
    return( $self->error({ skip_frames => 1, message => "Error with $what on file \"$file\": $!" }) ) if( ( !scalar( @rv ) || !CORE::defined( $rv[0] ) ) && $what ne 'getline' );
    return( wantarray() ? @rv : $rv[0] );
}

# my $self = &_function2method( \@_ );
sub _function2method
{
    my $ref = shift( @_ );
    return( __PACKAGE__ ) if( !scalar( @$ref ) );
    if( Scalar::Util::blessed( $ref->[0] ) && $ref->[0]->isa( __PACKAGE__ ) )
    {
        my @caller = caller(2);
        # if we were called from 'file' method, our directory to remove is already set in 
        # our object, so we take only one or two arguments:
        # file( $dir_to_remove )->rmtree
        if( CORE::defined( $caller[3] ) &&
            substr( $caller[3], rindex( $caller[3], '::' ) + 2 ) eq 'file' && 
            $caller[0] eq ref( $ref->[0] ) )
        {
            return( shift( @$ref ) );
        }
        # An object followed by a hash of parameters, so only 2 arguments.
        # The directory to remove is embedded in our object.
        # $obj->rmtree( $options_hashref )
        elsif( ref( $ref->[1] ) eq 'HASH' || scalar( @$ref ) == 1 )
        {
            return( shift( @$ref ) );
        }
        # The second argument is a directory:
        # $obj->rmtree( $some_dir_path );
        # or
        # $obj->rmtree( $some_dir_path, $options_hashref );
        else
        {
            # return( shift( @$ref )->new( shift( @$ref ) ) );
            return( shift( @$ref ) );
        }
    }
    # Module::Generic::File->rmtree( $dir_to_remove );
    # Module::Generic::File->rmtree( $dir_to_remove, $options_hashref );
    # Module::Generic::File->rmtree( $dir_to_remove, %options );
    # Module::Generic::File->tempfile( $options_hashref );
    # Module::Generic::File->tempfile( %options );
    elsif( CORE::index( $ref->[0], '::' ) != -1 && $ref->[0]->isa( __PACKAGE__ ) )
    {
        # The 2nd arg is a file path, either as a string or an overloaded string
        # There is nothing more or the 3rd arg is an hash ref of options or there is an even number of options
        if( ( !ref( $ref->[1] ) || ref( $ref->[1] ) && overload::Method( $ref->[1], '""' ) ) &&
            ( scalar( @$ref ) == 2 || 
              ref( $ref->[2] ) eq 'HASH' || 
              ( scalar( @$ref ) > 3 && !( scalar( @$ref ) % 2 ) )
            ) )
        {
            return( shift( @$ref )->new( shift( @$ref ) ) );
        }
        else
        {
            return( shift( @$ref ) );
        }
    }
    # Imported in the caller's namespace:
    # rmtree( $dir_to_remove );
    # or
    # rmtree( $dir_to_remove, $options_hashref );
    elsif( ref( $ref->[0] ) ne 'HASH' )
    {
        if( ( !ref( $ref->[0] ) || ref( $ref->[0] ) && overload::Method( $ref->[0], '""' ) ) &&
            ( scalar( @$ref ) == 1 || 
              ref( $ref->[1] ) eq 'HASH' || 
              ( scalar( @$ref ) > 2 && !( ( scalar( @$ref ) - 1 ) % 2 ) )
            ) )
        {
            return( __PACKAGE__->new( shift( @$ref ) ) );
        }
        else
        {
            return( __PACKAGE__ );
        }
    }
    else
    {
        return( __PACKAGE__ );
    }
}

sub _make_abs
{
    my $self = shift( @_ );
    my $field = shift( @_ ) || return( $self->error( "No field provided." ) );
    if( @_ )
    {
        my $this = shift( @_ );
        if( Scalar::Util::blessed( $this ) && $this->isa( 'URI::file' ) )
        {
            # $this = URI->new_abs( $this )->file( $^O );
            $this = URI->new_abs( $this )->file( $self->{os} || $^O );
        }
        elsif( !$self->_spec_file_name_is_absolute( "$this" ) )
        {
            # $this = URI::file->new_abs( "$this" )->file( $^O );
            $this = URI::file->new_abs( "$this" )->file( $self->{os} || $^O );
            # $this = $self->_uri_file_class->new_abs( "$this" )->file( $self->{os} || $^O );
        }
        $self->{ $field } = $this;
    }
    return( $self->{ $field } );
}

sub _move_or_copy
{
    my $self = shift( @_ );
    # 'move' or 'copy'
    my $what = shift( @_ );
    # destination
    my $dest = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "No clue what action \"$what\" is. I was expecting 'move' or 'copy'." ) ) if( $what ne 'move' && $what ne 'copy' );
    $opts->{overwrite} //= 0;
    $opts->{sync} //= 1;
    my $file = $self->filename;
    my $exists = $self->exists;
    # A bare glob (e.g. *STDOUT), as opposed to a reference to one
    $dest = \*$dest if( ref( \$dest ) eq 'GLOB' );
    # If $dest is an IO::Dir handle, recover the directory path it was opened on.
    # IO::Dir has no public method for this.
    if( $self->_is_object( $dest ) && $dest->isa( 'IO::Dir' ) && ${*$dest}{io_dir_path} )
    {
        $dest = ${*$dest}{io_dir_path};
    }
    # Destination is a glob. We cannot extract a path from it, so leave it as-is
    # unless the object provides a filename method (e.g. File::Temp).
    my $fh;
    if( ( Scalar::Util::reftype( $dest ) // '' ) =~ /^(?:GLOB|IO)$/ )
    {
        $fh = $dest;
        $dest = $dest->filename if( $self->_is_object( $dest ) && $dest->can( 'filename' ) );
        # We can only rename to a path. If we have one, drop the handle.
        undef( $fh ) if( $what eq 'move' && !ref( $dest ) );
    }
    # Unusable destination type
    elsif( ref( $dest ) && !overload::Method( $dest, '""' ) )
    {
        return( $self->error( "For the destination, I was expecting a string or a file or directory handle, but instead I got '$dest'." ) );
    }
    return( $self->error( "No destination was provided to $what file \"${file}\"." ) ) if( !defined( $dest ) || !CORE::length( "$dest" ) );

    if( !defined( $fh ) )
    {
        $dest = "$dest";
        # Our object resolves a relative path against the source file's location.
        # The system resolves it against the current directory. That is where the
        # file will actually land. A trailing separator is significant and rel2abs()
        # would strip it.
        if( $exists && !File::Spec->file_name_is_absolute( $dest ) )
        {
            $dest = File::Spec->rel2abs( $dest ) . ( substr( $dest, -1 ) eq $DIR_SEP ? $DIR_SEP : '' );
        }

        # If the destination is a directory, place the source inside it
        # (standard Unix behaviour for both files and directories).
        if( -d( $dest ) )
        {
            my( $vol, $path, $name ) = $self->_spec_splitpath( $dest );
            $dest = $self->_spec_catpath( $vol, $self->_spec_catdir( [ $path, $name ] ), $self->basename );
        }
    }

    # If the file exists, perform the real move/copy. Otherwise just rewrite the path
    # (virtual move/copy).
    if( $exists )
    {
        # These checks only produce a clearer error. The real protection against
        # overwriting is in _atomic_install().
        my $target = $fh // $dest;

        # Extra safety when the source itself is a directory.
        if( $self->is_dir && !-l( $file ) )
        {
            if( -e( $target ) && !-d( $target ) )
            {
                return( $self->error( "There is already a file at \"${dest}\". Cannot overwrite a file with a directory." ) );
            }
            if( -e( $target ) && -d( $target ) && !$opts->{overwrite} )
            {
                return( $self->error( "There already exists a directory \"${dest}\"." ) );
            }
        }
        elsif( -e( $target ) && !-d( $target ) && !$opts->{overwrite} )
        {
            return( $self->error( "Unable to $what file \"${file}\" to \"${dest}\". A file with the same name exists and the option \"overwrite\" is not enabled." ) );
        }
        elsif( -d( $target ) && !$self->is_dir )
        {
            return( $self->error( "There is already a directory at \"${dest}\". Cannot overwrite a directory with a file." ) );
        }

        my $code = $what eq 'move' ? '_atomic_move' : '_atomic_copy';
        $self->$code( $file, $target, $opts ) || return( $self->pass_error );
    }

    # Nothing we can do with a handle that has no path; return it as-is.
    return( $dest ) if( ref( $dest ) );
    # Return a new file object for the destination path.
    return( $self->new( $dest, base_file => $self, debug => $self->debug ) );
}

sub _os2sep
{
    my $self = shift( @_ );
    return( $OS2SEP->{lc( $self->{os} || $^O )} );
}

sub _prev_cwd { return( shift->_set_get_scalar( '_prev_cwd', @_ ) ); }

sub _spec_abs2rel
{
    my $self = shift( @_ );
    my( $args, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->abs2rel( @$args ) );
}

sub _spec_canonpath
{
    my $self = shift( @_ );
    my( $path, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->canonpath( $path ) );
}

sub _spec_catdir
{
    my $self = shift( @_ );
    my( $dirs, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->catdir( @$dirs ) );
}

sub _spec_catfile
{
    my $self = shift( @_ );
    my( $frags, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->catfile( @$frags ) );
}

sub _spec_catpath
{
    my $self = shift( @_ );
    my( $volume, $directory, $file, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->catpath( $volume, $directory, ( $file // '' ) ) );
}

sub _spec_class
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    # _spec_class object property would have been set upon object instantiation
    # but if $os is specified, or _spec_class is not set yet, we go on
    return( $self->{_spec_class} ) if( Scalar::Util::blessed( $self ) && $self->{_spec_class} && !defined( $os ) );
    $os = $^O if( !defined( $os ) );
    my $os_map = 
    {
        amiga   => 'AmigaOS',
        amigaos => 'AmigaOS',
        cygwin  => 'Cygwin',
        dos     => 'OS2',
        freebsd => 'Unix',
        linux   => 'Unix',
        mac     => 'Mac',
        macos   => 'Mac',
        msdos   => 'OS2',
        mswin32 => 'Win32',
        netware => 'Win32',
        os2     => 'OS2',
        symbian => 'Win32',
        vms     => 'VMS',
        win32   => 'Win32',
    };
    # Slightly different than what File::Spec does, because the os provided is provided
    # potentially by a user
    my $module = $os_map->{lc( $os )} || 'Unix';

    $self->_load_class( "File::Spec::$module" ) || return( $self->pass_error );
    return( "File::Spec::$module" );
}

sub _spec_curdir
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    my $class = $self->_spec_class( $os );
    return( $class->curdir );
}

sub _spec_devnull
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    my $class = $self->_spec_class( $os );
    return( $class->devnull );
}

sub _spec_file_name_is_absolute
{
    my $self = shift( @_ );
    my( $path, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->file_name_is_absolute( $path ) );
}

sub _spec_rel2abs
{
    my $self = shift( @_ );
    my( $args, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->rel2abs( @$args ) );
}

sub _spec_rootdir
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    my $class = $self->_spec_class( $os );
    return( $class->rootdir );
}

sub _spec_splitdir
{
    my $self = shift( @_ );
    my( $file, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->splitdir( $file ) );
}

sub _spec_splitpath
{
    my $self = shift( @_ );
    my( $file, $os ) = @_;
    my $class = $self->_spec_class( $os );
    return( $class->splitpath( $file ) );
}

sub _spec_tmpdir
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    my $class = $self->_spec_class( $os );
    return( $class->tmpdir );
}

sub _spec_updir
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    my $class = $self->_spec_class( $os );
    return( $class->updir );
}

sub _standard_io
{
    my $self = shift( @_ );
    my $what = shift( @_ ) ||
        return( $self->error( "No standard io name was provided." ) );
    $what = lc( $what );
    my $opts = $self->_get_args_as_hash( @_ );
    my $map =
    {
    'stdin' => { 'fileno' => CORE::fileno( STDIN ), mode => 'r' },
    'stdout' => { 'fileno' => CORE::fileno( STDOUT ), mode => 'w' },
    'stderr' => { 'fileno' => CORE::fileno( STDERR ), mode => 'w' },
    };
    return( $self->error( "\L$what\E is not a standard io." ) ) if( !CORE::exists( $map->{ $what } ) );
    my $def = $map->{ $what };
    my $io = IO::File->new;
    $io->fdopen( @$def{qw( fileno mode )} ) || 
        return( $self->error( "Unable to fdopen io \U${what}\E with fileno ", $def->{fileno}, " and option '", $def->{mode}, "': $!" ) );

    if( CORE::exists( $opts->{binmode} ) )
    {
        if( !defined( $opts->{binmode} ) || !CORE::length( $opts->{binmode} ) )
        {
            $io->binmode || return( $self->error( "Unable to set binmode to binary for io \U$what\E: $!" ) );
        }
        else
        {
            $opts->{binmode} = 'encoding(utf-8)' if( lc( $opts->{binmode} ) eq 'utf-8' );
            $opts->{binmode} =~ s/^\://g;
            $io->binmode( ":$opts->{binmode}" ) || return( $self->error( "Unable to set binmode to \"$opts->{binmode}\" for io \U$what\E: $!" ) );
        }
    }
    $io->autoflush( $opts->{autoflush} ) if( CORE::exists( $opts->{autoflush} ) && CORE::length( $opts->{autoflush} ) );
    return( $io );
}

sub _uri_file_abs
{
    my $self = shift( @_ );
    my( $path, $base ) = @_;
    # Maybe better?
    # return( URI::file->new( $path )->abs( URI::file->new( $base ) )->file( $self->{os} ) );
    # URI->new expressly removes leading and trailing space, and URI::file calls URI->new
    # So, we need to create an instance and replace the modified path with the original one, i.e. the one with some leading and/or trailing spaces
    if( $path =~ /^[[:blank:]\h]+/ || $path =~ /[[:blank:]\h]+$/ )
    {
        my $u = URI::file->new( $path );
        $u->path( $path );
        return( $u->abs( $base )->file( $self->{os} ) );
    }
    else
    {
        return( URI::file->new( $path )->abs( $base )->file( $self->{os} ) );
    }
}

sub _uri_file_class
{
    my $self = shift( @_ );
    my $os = shift( @_ );
    # _uri_file_class object property would have been set upon object instantiation
    # but if $os is specified, or _uri_file_class is not set yet, we go on
    return( $self->{_uri_file_class} ) if( $self->{_uri_file_class} && !defined( $os ) );
    $os = $^O if( !defined( $os ) );
    my $os_map =
    {
        dos     => 'FAT',
        freebsd => 'Unix',
        linux   => 'Unix',
        mac     => 'Mac',
        macos   => 'Mac',
        msdos   => 'FAT',
        mswin32 => 'Win32',
        os2     => 'OS2',
        qnx     => 'QNX',
        win32   => 'Win32',
    };
    # Slightly different than what File::Spec does, because the os provided is provided
    # potentially by a user
    my $module = $os_map->{lc( $os )} || 'Unix';

    $self->_load_class( "URI::file::$module" ) || return( $self->pass_error );
    return( "URI::file::$module" );
}

sub _uri_file_cwd
{
    my $self = shift( @_ );
    # This is optional and may be undefined
    my $os   = shift( @_ );
    my $cwd  = URI::file->cwd || return( '' );
    return( URI->new( $cwd )->file( $os || $self->{os} || $^O ) );
}

sub _uri_file_new
{
    my $self = shift( @_ );
    my $file = shift( @_ );
    # This is optional and may be undefined
    my $os   = shift( @_ );
    return( $self->_uri_file_class->new( $file )->file( $os || $self->{os} || $^O ) );
}

sub _uri_file_os_map
{
    my $self = shift( @_ );
    my $os = shift( @_ ) || return;
    my $os_map =
    {
        dos     => 'dos',
        freebsd => 'Unix',
        linux   => 'Unix',
        mac     => 'mac',
        macos   => 'MacOS',
        msdos   => 'msdos',
        mswin32 => 'MSWin32',
        os2     => 'os2',
        qnx     => 'qnx',
        unix    => 'Unix',
        win32   => 'win32',
    };
    return( $os_map->{lc( $os )} );
}

sub DESTROY
{
    # <https://perldoc.perl.org/perlobj#Destructors>
    CORE::local( $., $@, $!, $^E, $? );
    CORE::return if( Module::Generic::_in_global_destruction() );
    my $self = CORE::shift( @_ );
    CORE::return if( !CORE::defined( $self ) );
    my $file = $self->filepath;
    CORE::return unless( defined( $file ) );
    no warnings 'uninitialized';

    # Revert back to the directory we were before there was a chdir, if any
    # This way, we avoid making change of directory permanent throughout our entire
    # program, even after our object has died
    if( my $prev_cwd = $self->{_prev_cwd} )
    {
        CORE::chdir( $prev_cwd );
    }

    my $repo_key = CORE::join( ';', ( ref( $self ) || $self ), "$file", $$, ( HAS_THREADS ? threads->tid : () ) );
    my $repo     = Module::Generic::Global->new( 'files_to_remove' => $self, key => $repo_key ) ||
        die( Module::Generic::Global->error );
    $repo->remove;
    # For non-object context, we need to call cleanup to ensure there is no leftover
    my $repo_locks = Module::Generic::Global->new( 'fd_locks' => CORE::ref( $self ), key => "$file" );
    $repo_locks->cleanup;

    # Could use also O_TEMPORARY provided by Fcntl to instruct the system to automatically
    # remove the file, but it is not supported on all platforms.
    my $orig = $self->{_orig};
    if( $self->auto_remove )
    {
        my @info = caller();
        my $sub  = [caller(1)]->[3];
        return unless( -e( $file ) );
        if( $self->is_dir )
        {
            $self->rmtree;
        }
        else
        {
            $self->delete;
        }
    }
    else
    {
        my @info = caller();
    }
};

# NOTE: For CBOR and Sereal
sub FREEZE
{
    my $self = CORE::shift( @_ );
    my $serialiser = CORE::shift( @_ ) // '';
    my $class = CORE::ref( $self );
    my @props = qw(
        autoflush auto_remove base_dir base_file collapse debug filename glob max_recursion
        os resolved type use_file_map _orig
    );
    my $hash  = {};
    foreach my $prop ( @props )
    {
        if( exists( $self->{ $prop } ) )
        {
            $hash->{ $prop } = $self->{ $prop };
        }
    }
    # Return an array reference rather than a list so this works with Sereal and CBOR
    # On or before Sereal version 4.023, Sereal did not support multiple values returned
    if( $serialiser eq 'Sereal' )
    {
        require Sereal::Encoder;
        require version;
    
        if( version->parse( Sereal::Encoder->VERSION ) <= version->parse( '4.023' ) )
        {
            CORE::return( [$class, $hash] );
        }
    }
    # But Storable want a list with the first element being the serialised element
    CORE::return( $class, $hash );
}

sub STORABLE_freeze { return( shift->FREEZE( @_ ) ); }

sub STORABLE_thaw { return( shift->THAW( @_ ) ); }

# NOTE: CBOR will call the THAW method with the stored classname as first argument, the constant string CBOR as second argument, and all values returned by FREEZE as remaining arguments.
# NOTE: Storable calls it with a blessed object it created followed with $cloning and any other arguments initially provided by STORABLE_freeze
sub THAW
{
    # STORABLE_thaw would issue $cloning as the 2nd argument, while CBOR would issue
    # 'CBOR' as the second value.
    my( $self, undef, @args ) = @_;
    my $ref = ( CORE::scalar( @args ) == 1 && CORE::ref( $args[0] ) eq 'ARRAY' ) ? CORE::shift( @args ) : \@args;
    my $class = ( CORE::defined( $ref ) && CORE::ref( $ref ) eq 'ARRAY' && CORE::scalar( @$ref ) > 1 ) ? CORE::shift( @$ref ) : ( CORE::ref( $self ) || $self );
    my $hash = CORE::ref( $ref ) eq 'ARRAY' ? CORE::shift( @$ref ) : {};
    my $new;
    # Storable pattern requires to modify the object it created rather than returning a new one
    if( CORE::ref( $self ) )
    {
        foreach( CORE::keys( %$hash ) )
        {
            $self->{ $_ } = CORE::delete( $hash->{ $_ } );
        }
        $new = $self;
    }
    else
    {
        $new = CORE::bless( $hash => $class );
    }
    CORE::return( $new );
}

sub TO_JSON { return( shift->filepath ); }

# NOTE: IO::File class modification
{
    package
        IO::File;

    sub flock { CORE::flock( shift( @_ ), shift( @_ ) ); }
}

# NOTE: Module::Generic::File::Map class
{
    package
        Module::Generic::File::Map;
    BEGIN
    {
        use strict;
        use warnings;
        use parent qw( Tie::Scalar );
    };

    sub TIESCALAR
    {
        my $this = shift( @_ );
        my $class = ref( $this ) || $this;
        my $opts = shift( @_ );
        if( ref( $opts ) ne 'HASH' )
        {
            warn( "I was expecting an hash reference of options, but got instead '$opts'\n" );
            return;
        }

        my( $io, $file );
        if( !( $io = $opts->{fh} ) )
        {
            warn( "No file handle provided\n" );
            return;
        }
        if( !( $file = $opts->{file} ) )
        {
            warn( "No file path was provided.\n" );
            return;
        }
        no strict 'refs';
        my $ref = \$file;
        ${$$ref} = $opts;
        return( bless( $ref => $class ) );
    }

    sub FETCH
    {
        my $self = shift( @_ );
        no strict 'refs';
        my $fh;
        if( !( $fh = ${$$self}->{fh} ) )
        {
            warn( "Filehandle is gone!\n" );
            return;
        }
        my $parent  = ${$$self}->{me};
        my $data    = $parent->load;
        # Initial variable length, if any, because initially the file may be padded with nulls
        # and we do not want them. We could use unpack( 'A*', $data );, but the variable data
        # itself could have some nulls too, so we cannot rely on this.
        my $var_len = ${$$self}->{length} // 0;
        # $data =~ s/\0+$//gs;
        # $data = unpack( 'A*', $data );
        return( substr( $data, 0, $var_len ) ) if( $var_len );
        #$data = unpack( 'Z*', $data );
        $data =~ s/\0+$//g;
        return( $data );
    }

    sub STORE
    {
        my $self = shift( @_ );
        no strict 'refs';
        my $fh;
        if( !( $fh = ${$$self}->{fh} ) )
        {
            warn( "Filehandle is gone!\n" );
            return;
        }
        my $size   = ${$$self}->{size};
        my $parent = ${$$self}->{me};
        unless( $fh->opened )
        {
            warn( "filehandle is not opened for file \"", $parent->filename, "\".\n" );
        }
        $parent->lock( shared => 1 );
        $fh->seek(0,0) || do
        {
            warn( "Unable to set position at beginning in file \"", $parent->filename, "\": $!\n" );
            # return;
        };
        # This needs to be print and not syswrite, because we cannot mix syswrite and read/print
        if( !$fh->print( $_[0] ) )
        {
            $parent->unlock;
            warn( "Unable to write ", CORE::length( $_[0] // '' ), " byte(s) to file \"", $parent->filename, "\": $!\n" );
            return;
        }
        $parent->unlock;
        $fh->sync;
        $fh->flush;
        # $fh->print( "\000" x ( $size - length( $_[0] ) ) );
        if( !CORE::defined( $fh->truncate( $fh->tell ) ) )
        {
            warn( "Unable to truncate file \"", $parent->filename, "\": $!\n" );
            return;
        };
        CORE::delete( ${$$self}->{length} );
    }

    sub DESTROY
    {
        # <https://perldoc.perl.org/perlobj#Destructors>
        CORE::local( $., $@, $!, $^E, $? );
        CORE::return if( Module::Generic::_in_global_destruction() );
        my $self = CORE::shift( @_ );
        CORE::return if( !CORE::defined( $self ) );
        undef( $self );
    }

    sub message
    {
        my $self = shift( @_ );
        no strict 'refs';
        my $parent = ${$$self}->{me};
        return( $parent->message( @_ ) );
    }
#     sub message
#     {
#         my $self = shift( @_ );
#         my $parent = ${$$self}->{me};
#         return if( !scalar( @_ ) );
#         return if( $_[0] =~ /^\d+$/ && $_[0] >= $parent->debug );
#         shift( @_ );
#         $txt = join( '', map( ( ref( $_ ) eq 'CODE' ) ? $_->() : ( $_ // '' ), @_ ) );
#         my( $pkg, $file, $line, @otherInfo ) = caller( $stackFrame );
#         my $sub = ( caller( $stackFrame + 1 ) )[3] // '';
#         my $sub2 = substr( $sub, rindex( $sub, '::' ) + 2 );
#         my $mesg_raw = "${pkg}::${sub2}( $self ) [$line]: " . $txt;
#         $mesg_raw    =~ s/\n$//gs;
#         my $prefix = '##';
#         my $mesg = "${prefix} " . join( "\n${prefix} ", split( /\n/, $mesg_raw ) );
#         print( STDERR $mesg, "\n" );
#     }
}

1;

# NOTE: POD
__END__

=encoding utf-8

=head1 NAME

Module::Generic::File - File Object Abstraction Class

=head1 SYNOPSIS

    use Module::Generic::File qw( cwd file rootdir tempfile tempdir sys_tmpdir stdin stderr stdout );
    my $f = Module::Generic::File->new( '/some/file' );
    $f->append( "some data" );
    $f->open && $f->write( "some data" );
    my $d = file( "/my/directory/somewhere" );
    $d->makepath;
    $d->chdir;
    $d->contains( $f );
    my $d = file( $tmpdir )->mkpath->first;
    $f->is_part_of( $d );
    $f->touchpath;
    my $f = $d->child( "file.txt" )->touch;
    $f->code == 201 && say "Created!";
    say "File is empty" if( $f->is_empty );

    my $file = tempfile();
    my $dir  = tempdir();

    my $tmpname = $f->tmpname( suffix => '.txt' );
    my $f2 = $f->abs( $tmpname );
    my $sys_tmpdir = $f->sys_tmpdir;
    my $f3 = $f2->move( $sys_tmpdir )->touch;
    my $io = $f->open;
    say "Can read" if( $f->can_read );
    say "Can write" if( $f->can_write );
    say "Can execute" if( $f->can_exec );
    $f->close if( $f->opened );
    say "File is ", $f->length, " bytes big.";

    my $f = tempfile({ suffix => '.txt', auto_remove => 0 })->move( sys_tmpdir() );
    $f->open( '+>', { binmode => 'utf8' } );
    $f->seek(0,0);
    $f->truncate($f->tell);
    $f->append( <<EOT );
    Mignonne, allons voir si la rose
    Qui ce matin avoit desclose
    Sa robe de pourpre au Soleil,
    A point perdu cette vesprée
    Les plis de sa robe pourprée,
    Et son teint au vostre pareil.
    EOT
    my $digest = $f->digest( 'sha256' );
    $f->close;
    say $f->extension->length; # 3
    # Enable cleanup, auto removing temporary file during perl cleanup phase

    $file->utime( time(), time() );
    # or to set the access and modification time to current time:
    $file->utime;

    # Create a file object in a different OS than yours
    my $f = file( q{C:\Documents\Some\File.pdf}, os => 'Win32' );
    $f->parent; # C:\Documents\Some
    $f->filnema; # C:\Documents\Some\File.pdf

    # Get URI:
    my $u = $f->uri;
    say $u; # file:///Documents/Some/File.pdf

    # Enable globbing globally for all future objects:
    $Module::Generic::File::GLOBBING = 1;
    # or by object:
    my $f = file( "~john/some/where/file.txt", { globbing => 1 } );

    my $d = file( './some/where' );
    my @files = $d->glob( '*.pl' );
    die( "Something went wrong: ", $d->error ) if( !@files && $d->error );
    my $last_file = $d->glob( '*.pl' ) ||
    die( "Something went wrong: ", $d->error ) if( !defined( $last_file ) );
    my @all = $d->glob( '*.pl', {
        brace => 1,
        expand => 1,
        no_case => 1,
        no_magic => 1,
        sort => 1,
    });
    $d->open || die( $d->error );
    my @files = $d->read;

    my $data = $file->load_perl || die( $file->error );
    $file->unload_perl( $data, { indent => 4, max_binary_size => 1024, max_width => 60 } ) ||
        die( $file->error );

    $file->flock(1) || die( $file->error );
    my $new_object = $file->realpath;
    my $new_object = Module::Generic::File->realpath( "/some/where/file.txt" );

    my $file = Module::Generic::File->new("data.csv");

    # Load CSV data
    my $data = $file->load_csv(
        headers => 'auto',
        binmode => 'utf-8',
        expects => 'array',
        # Passing along a Text::CSV option
        sep_char   => ',',
        quote_char => '"',
    ) || die( $file->error );

    # Unload CSV data
    $file->unload_csv(
        $data,
        headers      => 'auto',
        # Passing along a Text::CSV option
        sep_char     => ',',
        binmode      => 'utf-8',
        always_quote => 1,
    ) || die( $file->error );

    my $data = $file->load_utf8;
    # also, as an alias:
    my $data = $file->stringify;

=head1 VERSION

    v0.19.0

=head1 DESCRIPTION

This packages provides a comprehensive and versatile set of methods and functions to manipulate files and directories.

It has this unique feature that enables you to work with files in different operating system context, by providing the C<os> parameter. For example, assuming your environment is a unix flavoured operating system, you could still do this:

    use Module::Generic::File qw( file );
    my $f = file( q{C:\Documents\Newsletters\Summer2018.pdf}, os => 'win32' );
    $f->parent; # C:\Documents\Newsletters

Then, switch to old Mac format:

    my $f2 = $f->as( 'mac' );
    say $f2; # Documents:Newsletters:Summer2018.pdf

=head1 METHODS

=head2 new

Takes a file as its first parameter, whether the file actually exists or not is ok.
This will instantiate an object that is used to access other key methods. It takes the following optional parameters:

=over 4

=item * C<autoflush>

Enables or disables autoflush. Takes a boolean value and defaults to true.

=item * C<auto_remove>

Takes a boolean value. Automatically removes the temporary directory or file when the objects is cleaned up by perl.

=item * C<base_dir>

Sets the base directory for this file. If none is provided, it will attempt to get the current working directory, and if it cannot find it, most likely because it has been removed while your perl script was running, then it will try to C<chdir> to the system temporary directory, and if that, too, fails, it will set an L<error|Module::Generic/error> return C<undef>

=item * C<base_file>

Sets the base file for this file, i.e. the reference file frm which the base directory will be derived, if not already specified.

=item * C<collapse>

Enables or disables the collapsing of dots in the file path.

This will attempt to resolve and remove the dots to provide an absolute file path without dots. For example:

C</../a/b/../c/./d.html> would become C</a/c/d.html>

=item * C<globbing>

Boolean value, by default set to the value of the package variable C<$GLOBBING>, which itself is false by default.

If enabled, this will allow L</resolve> to do globbing on the filename, so that any shell meta characters are resolved. For example C<~joe/some/file.txt> would be resolved to C</home/joe/some/file.txt>

Otherwise the filename would remain C<~joe/some/file.txt>

This is useful when you have filename with meta characters in their file path, like C</some/where/A [A-12] file.pdf>

See also L</globbing> to change the parameter for the current object, and also the L</glob> and L</resolve>

=item * C<max_recursion>

Sets the maximum recursion allowed. Defaults to 12.

Its value is used in L</mkpath> and L</resolve>

=item * C<os>

If provided, this will tell L<Module::Generic::File> to treat this new file as belonging to the specified operating system. This makes it possible to manipulate files or directories as if under a different system than the one you are currently using.

Look also at L</as> to change a file to make it suitable for a different OS, such as C<Mac>, C<Win32>, C<dos>, C<Linux>, etc.

=item * C<resolved>

A boolean flag which states whether this file has been resolved already or not.

=item * C<type>

The type of file this is. Either a file or a directory.

=back

=head2 abs

If no argument is provided, this return the current object, since the underlying file is already changed into absolute file path.

If a file path is provided, then it will change it into an absolute one and return a new L<Module::Generic::File> object.

=head2 absolute

This is a convenient alias to L</abs>

=head2 append

Provided with some data as its first argument, and assuming the underlying file is a file and not a directory, this will open it if it is not already opened and append the data provided.

If the file was already opened, whatever position you were in the file, will be restored after having appended the data.

It returns the curent file object upon success for chaining or undef and sets an error object if an error occurred.

=head2 as

Provided with an C<OS> name, and this will return a filename with a format suitable for that operating system, notwithstanding the one you are currently using.

=head2 atime

This is a shortcut to L<Module::Generic::Finfo/atime>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 auto_remove

This takes a boolean value and enables or disables the auto remove of temporary file or directory created by this module upon perl cleanup phase.

=head2 autoflush

This takes a boolean value and enables or disables the auto flush.

=head2 base_dir

This sets the base directory of reference for this file object.

=head2 base_file

This sets the base file of reference for this file object.

=head2 baseinfo

This returns a list containing:

=over 4

=item 1. the file base name

=item 2. the file directory path

=item 3. the file suffix if the file is a file or an empty string if this is a directory

=back

In scalar context, it returns the file base name as a L<Module::Generic::Scalar> object.

This method accepts as an optional parameter a list or an array reference of possible extensions.

=head2 basename

This returns the file base name as a L<Module::Generic::Scalar> object.

You can provide optionally a list or array reference of possible extensions or regular expressions.

    my $f = Module::Generic::File->new( "/some/where/my/file.txt" );
    my $base = $f->basename( [qw( .zip .txt .pl )] ); # returns "file"
    my $base = $f->basename( qr/\.(.*?)$/ ); # returns "file"

=head2 binmode

Sets or get the file binmode.

=head2 block_size

This is a shortcut to L<Module::Generic::Finfo/block_size>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 blocking

Turns on or off blocking or non-blocking io for file opened.

=head2 blocks

This is a shortcut to L<Module::Generic::Finfo/blocks>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 can_append

Returns true if the file or directory are writable, and data can be added to it. False otherwise.

If an error occurred, undef will be returned an an exception will be set.

=head2 can_exec

This is an alias for L<Module::Generic::Finfo/can_exec>

=head2 can_read

Returns true if the file or directory are readable. False otherwise.

If an error occurred, undef will be returned an an exception will be set.

=head2 can_write

Returns true if the file or directory are writable. False otherwise.

If an error occurred, undef will be returned an an exception will be set.

=head2 canonpath

Takes an optional parameter representing the name of the operating system for which to canonise this file path. If no operating system name is provided, this will revert to C<$^O>. See L<perlvar> for more information about this variable.

Returns the canon path of the file object based on the operating system specified.

=head2 changed

Returns true if the file was changed, false otherwise.

=head2 chdir

If the file object is a directory, this will attempt to L<perlfunc/chdir> to it.

It returns the current file object upon success, or undef and sets an exception object if an error occurred.

=head2 child

This should be called using a directory object.

Provided with a file name (not a full path), and this will return a new file object based on the combination of the directory path and the file specified.

=head2 children

    my $d = Module::Generic::File->new( '/some/directory' );
    # Returns a Module::Generic::Array object.
    my $files = $d->children;
    say "Found ", $files->length, " files.";

This method can only be used on a directory object. It returns a L<Module::Generic::Array> object of all the files and directories directly under the current directory object.

if the directory does not exist, it returns an empty L<Module::Generic::Array> object.

Upon error, it sets an L<error object|Module::Generic::Exception>, and returns C<undef> in scalar context, and an empty list in list context.

=head2 chmod

Provided with an octal value or a human file mode such as C<a+rw> and this will attempt to set the file or directory mode accordingly.

It returns the current object upon success or undef and sets an exception object upon error.

=head2 chown

Provided with an C<uid> and a C<gid> and this will call L<perlfunc/chown> on the underlying directory or file.

Both C<uid> and C<gid> must be provided, but you can provide a value of C<-1> to tell perl you do not want to change the value.

It returns true if the file or directory was changed, or o otherwise.

If an error occurred, it sets an L<error|Module::Generic/error> and return C<undef>

See L<perlport> for C<chown> portability limitations.

=head2 cleanup

This is an alias for L</auto_remove>. It enables or disables the auto cleanup of temporary file or directory upon perl cleanup phase.

    $tmp->cleanup(1); # Enable it
    my $bool = $tmp->cleanup;

=head2 close

Close the underlying file or directory.

Returns the current object, or the object itself if no handle is open.

=head2 code

Sets or gets the http-equivalent 3-digits code describing the status of the underlying directory or file.

If a value is provided, it will set the code, but if no value is provided it will guess the code based on the file readability, existence, etc.

=head2 collapse_dots

In line with section 5.2.4 of the rfc 33986, this will flaten (i.e. remove) any dots there may be in the element file path.

It takes an optional list or hash reference of parameters, including C<separator> which is used a directory separator. If not provided, it will revert to the default value for the current system.

=head2 contains

This can only be called using a directory object and is provided with a file or file object.

It returns true if the file is contained within the directory.

=head2 content

This method returns the content of the directory or file as a L<Module::Generic::Array>

If this is a directory, it returns an L<Module::Generic::Array> object with all the files within that directory, but excluding C<.> and C<..> and only within that directory, so this is not recurring.

If this is a regular file, it returns its content as an L<Module::Generic::Array> object.

If an error occurred, it returns undef and set an exception object.

=head2 content_objects

This methods works exclusively on directory object, and will return C<undef> and set an L<error|Module::Generic/error> if you attempt to use it on anything else but a directory object.

It returns an L<array object|Module::Generic::Array> of L<file objects|Module::Generic::File>. Do not use this on directory containing very large number of items for obvious reasons.

=head2 copy

    $src->copy( $destination );
    $src->copy( $destination, overwrite => 1 );
    $src->copy( $destination, { overwrite => 1 } );

Copies the file to the given destination.

If the destination is an existing directory, the file is copied inside it.

If the destination already exists, the operation fails unless the option C<overwrite> is true.

Only regular files can be copied. If the object represents a directory, this returns C<undef> and sets an exception. Use L</move> if you need to move a directory.

A relative destination is resolved against the current directory.

If the file does not exist, this only changes the path virtually.

The copy is atomic. The data is written to a temporary file in the same directory as the target and renamed into place only when complete. Another process therefore sees either the previous content or the complete new content. If anything fails (disk full, etc.), the target is left untouched.

This has a few consequences:

=over 4

=item * You need write permission on the directory that contains the target. Write permission on the target file alone is not sufficient.

=item * The replaced file is a new inode. It keeps its permissions and, as far as your privileges allow, its owner and group. It does not keep its setuid/setgid bits, ACLs, extended attributes, or other hard links. If the group cannot be preserved, the new group is not given more access than others had. A process that already had the old file open continues to see the old content.

=item * Without C<overwrite>, a file created by another process in the meantime is never overwritten. On file systems that do not support hard links the target may briefly appear as an empty file.

=item * If the target is a symbolic link and C<overwrite> is true, the file it points to is replaced and the link itself is kept.

=item * Special files (devices, named pipes) and file handles are written to directly, so the operation is not atomic in those cases.

=item * If the process is killed with C<SIGKILL>, a hidden temporary file ending in C<.tmp> may be left behind.

=back

By default the method also waits until the data has reached the disk before returning, so the file is complete even after a power failure. You can disable this with C<sync => 0>, which is faster when copying many files. This does not affect atomicity with respect to other processes.

    $src->copy( $destination, sync => 0 );

You can pass a C<GLOB> or an L<IO::Handle> as the destination. In that case C<overwrite> is still required if the handle is opened on something that already exists. If the handle has no C<filename> method it is returned as-is.

The method returns a new L<Module::Generic::File> object for the resulting path.

The shortcut C<cp> is also available.

=head2 cp

Shorthand for L</copy>

=head2 checksum_md5

This performs a md5 checksum as an hex value and returns it.

It tries to load L<Crypt::Digest::MD5> if it is installed, otherwise it will default to L<Digest::MD5>.
It requires the file to be a plain text file and not a directory, otherwise this sets an L<error|Module::Generic/error> and return C<undef>

On success, this returns a md5 hex digest of the underlying file.

=head2 checksum_sha256

This performs a sha256 checksum as an hex value and returns it.

It tries to load L<Crypt::Digest::SHA256> if it is installed, otherwise it will default to L<Digest::SHA>.
It requires the file to be a plain text file and not a directory, otherwise this sets an L<error|Module::Generic/error> and return C<undef>

On success, this returns a SHA-256 hex digest. of the underlying file.

=head2 checksum_sha512

This performs a sha512 checksum as an hex value and returns it.

It tries to load L<Crypt::Digest::SHA512> if it is installed, otherwise it will default to L<Digest::SHA>.
It requires the file to be a plain text file and not a directory, otherwise this sets an L<error|Module::Generic/error> and return C<undef>

On success, this returns a SHA-512 hex digest. of the underlying file.

=head2 ctime

This is a shortcut to L<Module::Generic::Finfo/ctime>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 cwd

Returns a new L<Module::Generic::File> object representing the current working directory.

=head2 delete

This will attempt to remove the underlying directory or file and returns the current object upon success or undef and set the exception object if an error occurred.

=head2 dev_null

Alias for L</devnull>

=head2 device

This is a shortcut to L<Module::Generic::Finfo/device>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 devnull

Returns a raw string representation of the null device.

    my $devnull = Module::Generic::File->devnull();

or

    use Module::Generic::File qw( devnull );
    my $devnull = devnull();

So, typically, for Unix-like system, this would return C</dev/null>, for Windows32 C<nul>, for OS2 C</dev/nul>, old Mac OS C<Dev:Null>

=head2 digest

This takes a given algorithm and returns its cryptographic digest upon success or undef and sets an error object if an error occurred.

This method can only be used if you have installed the module L<Digest>

The supported algorithms the same ones mentionned on the documentation for L<Digest>, which are, for example: C<MD5>, C<SHA-1>, C<SHA-256>, C<SHA-384>, C<SHA-512>

It does not actually matter the case or whether there is or not an hyphen, so, for example, you could very well use C<sha256> instead of C<SHA-256>

=head2 dirname

Returns the current element parent directory as an object.

=head2 empty

This will remove the element's content.

If the element is a directory, it will remove all element within using L</rmtree> and if the element is a regular file, it will empty its content by truncating it if it is already opened, or by opening it in write mode and immediately close it.

It returns the current object upon success or undef and sets an exception object if an error occurred.

=head2 eof

Returns true when the end of file is reached, false otherwise.

=head2 exists

Returns true if the underlying directory or file exists, false otherwise.

This uses L<Module::Generic::Finfo/exists>

=head2 extension

If an argument is provided, and is undefined or zero byte in length, this will remove the extension characterised with the following pattern C<qr/\.(\w+)$/>. otherwise, if a non-empty value was provided, it will substitute any previous value for the new one and return a new L<Module::Generic::File> object.

If no argument is provided, this simply returns the current file extension as a L<Module::Generic::Scalar> object if it is a regular file, or an empty string if it is a directory.

Extension is simply defined with the regular expression C<\.(\w+)$>

    my $f = file( "/some/where/file.txt" );
    my $new = $f->extension( 'pl' ); # /some/where/file.pl
    my $new = $f->extension( undef() ); # /some/where/file

Keep in mind that changing the extension of the file object does not actually alter the file on the filesystem, if any. For that you need to do something like:

    my $f2 = $f->extension( 'png' );
    $f->move( $f2 ) || die( $f->error );

Now C</some/where/file.txt> has been moved to C</some/where/file.png> on the filesystem.

=head2 extensions

In retrieval mode, this returns all extensions found as an L<array object|Module::Generic::Array>.

Because the notion of "extension" is very fluid, this treats as extension anything that follows the initial dot in a filename. For example:

    my $f = Module::Generic::File->new( '/some/where/file.txt' );
    my $exts = $f->extensions;

C<$exts> contains C<txt> only, but:

    my $f = Module::Generic::File->new( '/some/where/file.txt.gz' );
    my $exts = $f->extensions;

C<$exts> now contains C<txt> and C<gz>. And:

    my $f = Module::Generic::File->new( '/some/where/file.unknown.txt.gz' );
    my $exts = $f->extensions;

C<$exts> would contain C<unknown>, C<txt> and C<gz>. However:

    my $f = Module::Generic::File->new( '/some/where/file' );
    my $exts = $f->extensions;

C<$exts> would be an empty L<array object|Module::Generic::Array>.

If this is called on a directory, this returns an empty L<array object|Module::Generic::Array>.

In assignment mode, this takes a string of one or more extensions and change the file object basename accordingly.

For example:

    my $f = Module::Generic::File->new( '/some/where/file.txt' );
    $f->extensions( 'txt.gz' );
    # $f is now /some/where/file.txt.gz

    my $f = Module::Generic::File->new( '/some/where/file.txt.gz' );
    $f->extensions( undef );
    # $f is now /some/where/file

=head2 fcntl

=for Pod::Coverage fdopen

Creates a new L<IO::Handle> object based on the file's file descriptor.

=head2 filehandle

Returns the current file handle for the file/directory object by calling L</handle>

If the file/directory is not opened yet, L</handle> will try to open the element and return the file handle.

=head2 filename

Returns the full absolute file path to the file/directory.

If a parameter is provided, it replaces the previous value.

See also L</filepath> for an alias.

=head2 fileno

Returns the element file descriptor by calling L<perlfunc/fileno>

=head2 filepath

This is an alias for L</filename>

=head2 find

Assuming the current object represents an existing directory, this takes an optional hash or hash reference of options followed by a code reference. This is used as a callback with the module L<File::Find/find>

The callback can also be provided with the C<callback> option.

It returns whatever L<File::Find/find> returns or undef and sets an exception object if an error occurred.

The currently supported options are:

=over 4

=item * C<callback>

A code reference representing the callback called for each element found while crawling directories.

The variable C<$_> representing the current file or directory found, will be made available as a L<Module::Generic::File> object, and will also be passed as the first argument to the callback.

=item * C<method>

The L<File::Find> method to use to perform the search. By default this is C<find>.

Possible values are: C<find> and C<finddepth>

=item * C<skip>

An array reference of files or directories path to skip.

Each of the file or directories path thus provided will be converted into an L<Module::Generic::File> with an absolute file path to avoid unpleasant surprise, since L<File::Find> L<perlfunc/chdir> into each new directory it finds.

=back

Additional L<File::Find> options supported. See L<File::Find> documentation for their description.

=over 4

=item * C<bydepth>

=item * C<dangling_symlinks>

=item * C<follow>

=item * C<follow_fast>

=item * C<follow_skip>

=item * C<no_chdir>

=item * C<postprocess>

=item * C<preprocess>

=item * C<untaint>

=item * C<untaint_pattern>

=item * C<untaint_skip>

=back

=head2 finddepth

Same as L</find>, but using C<finddepth> as the L<File::Find> method instead.

=head2 finfo

Returns the current L<Module::Generic::Finfo> object for the current element.

If a value is provided, it will replace the current L<Module::Generic::Finfo> object.

=head2 flags

Returns the bitwise flags for the current element.

If the element is a directory, it will return 0.

This uses L<perlfunc/fcntl> and C<F_GETFL> from L<Fcntl> to achieve the result.

It returns undef and sets an exception object if an error occurred.

=head2 flatten

This will resolve the file/directory path and remove the possible dots in its path.

It will return a new object, or undef and set an exception object if an error occurred.

=head2 flock

This is a thin wrapper around L<perlfunc/flock> method of the same name.

=head2 flush

This is a thin wrapper around L<IO::Handle> method of the same name.

As described in the L<IO::Handle> documentation, this "causes perl to flush any buffered data at the perlio api level. Any unread data in the buffer will be discarded, and any unwritten data will be written to the underlying file descriptor. Returns C<0 but true> on success, C<undef> on error."

=head2 format_write

This is a thin wrapper around L<IO::Handle> method of the same name.

=head2 fragments

Returns an array object (L<Module::Generic::Array>) of path fragments. For example:

Assuming the file object is: /some/where/in/time.txt

    my $frags = $f->fragments;
    # Returns: ['some', 'where', 'in', 'time.txt'];

=head2 getc

This is a thin wrapper around L<IO::Handle> method of the same name.

This "pushes a character with the given ordinal value back onto the given handle's input stream. Only one character of pushback per handle is guaranteed."

=head2 getline

    my $line = $file->getline;
    my $line = $file->getline( chomp => 1 );

This is a thin wrapper around L<IO::Handle> method of the same name.

"This works like <$io> described in C<I/O Operators> in perlop except that it's more readable and can be safely called in a list context but still returns just one line. If used as the conditional within a C<while> or C-style C<for> loop, however, you will need to emulate the functionality of <$io> with C<defined($_ = $io->getline)>."

It also takes an optional hash or hash reference of the following parameters:

=over 4

=item * C<chomp>

When provided with a true value, this will call L<perlfunc/chomp> on each line returned by C<getline>

=back

=head2 getlines

This is a thin wrapper around L<IO::Handle> method of the same name.

"This works like <$io> when called in a list context to read all the remaining lines in a file, except that it's more readable. It will also return an error if accidentally called in a scalar context."

=head2 gid

This is a shortcut to L<Module::Generic::Finfo/gid>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 glob

Provided with a pattern with meta characters, or using the current object underlying filename by default, and this will call L<File::Glob/bsd_glob> to resolve those meta characters, if any. For example:

C<~joe/some/file.txt> would be resolved to C</home/joe/some/file.txt>

otherwise the filename would remain C<~joe/some/file.txt>

This is useful when you have filename with meta characters in their file path, like:

C</some/where/A [A-12] file.pdf>

It also accepts the following options, but only for operating systems that are not Windows, VMS or RiscOS:

Quoting, for convenience, from L<File::Glob>

=over 4

=item C<brace>

"Pre-process the string to expand "{pat,pat,...}" strings like csh(1).  The pattern '{}' is left unexpanded for historical reasons (and csh(1) does the same thing to ease typing of find(1) patterns)."

=item C<expand>

"Expand patterns that start with '~' to user name home directories."

=item C<no_case>

"By default, file names are assumed to be case sensitive; this flag makes C<glob()> treat case differences as not significant."

=item C<no_magic>

"Only returns the pattern if it does not contain any of the special characters C<*>, C<?> or C<[>." This option "is provided to simplify implementing the historic csh(1) globbing behaviour and should probably not be used anywhere else."

=item C<object>

If this is false, then C<glob> will not turn each of the files found into an L<Module::Generic::File> object, which means the list returned will contain files as a regular string, essentially a pass-through from the results returned by L<File::Glob/bsd_glob>

=item C<sort>

if true, this will "sort filenames is alphabetical order (case does not matter) rather than in ASCII order."

If false, this will not sort files, which speeds up L<File::Glob/bsd_glob>.

This defaults to true.

=back

If the resulting value is empty, which means that nothing was found, it returns an empty string (not C<undef>), otherwise, it returns a new L<Module::Generic::File> object of the resolved file.

This method uses L<File::DosGlob> for windows-related platforms and L<File::Glob> for all other cases to perform globbing.

If the current file object represents a directory, the pattern provided, if any, will be expanded inside that directory.

In list context, it returns a list of all the files expanded, each one as a L<Module::Generic::File> object, and in scalar context, it returns the last file expanded, also as a L<Module::Generic::File> object.

If you call C<glob> in list context, but do not want all the files found to be turned into L<Module::Generic::File> objects, then pass the option C<object> with a false value.

Example:

    use Module::Generic::File qw( file );
    my $d = file( './some/where/' );
    my @files = $d->glob( '*.pl' );
    die( "Something went wrong: ", $d->error ) if( !@files && $d->error );
    my $last_file = $d->glob( '*.pl' ) ||
    die( "Something went wrong: ", $d->error ) if( !defined( $last_file ) );
    my @all = $d->glob( '*.pl', {
        brace => 1,
        expand => 1,
        no_case => 1,
        no_magic => 1,
        sort => 1,
    });
    my $new_file = $file->glob( './some/where/*.pl' );

=head2 globbing

Set or get the boolean value of the current object.

If enabled, globbing will be enabled and this will have the effect of performing L</glob> upon resolving the filename.

Returns the current boolean value.

=head2 gobble

Assuming this is object represents a regular file, this will return its content as a regular string.

If the object represents a directory, it will return undef.

See also L</load>

=head2 gush

This does thd countrary of L</gobble>. It will outpour the data provided into the underlying file element.

This only works on file object and if a directory object is used, this will do nothing and merely return the current object used.

See also L</unload>

=head2 handle

Returns the current file/directory handle if it is already opened, or attempts to open it.

It will return undef and set an exception object if an error occurred.

=head2 has_valid_name

This optionally takes a file name, or default to the underlying object file base name, and checks if it contains any illegal characters.

It returns true if it is clean or false otherwise.

The regular expression used is: C<< [\x5C\/\|\015\012\t\013\*\"\?\<\:\>] >>

=head2 inode

This is a shortcut to L<Module::Generic::Finfo/inode>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 ioctl

This is a thin wrapper around L<IO::Handle> method of the same name.

=head2 is_absolute

Returns true if the element is an absolute path or false otherwise.

=head2 is_dir

Returns true if the element is a directory or false otherwise.

=head2 is_directory

This is an alias for L</is_dir>

=head2 is_empty

Returns true if the element is empty or false otherwise.

If the element is a directory C<empty> means there is no file or directory within.

If the element is a regular file, C<empty> means it is zero byte big.

=head2 is_file

Returns true if the element is regular file or false otherwise.

=head2 is_link

Returns true if the element is symbolic link or false otherwise.

=head2 is_opened

Alias to L</opened>

=head2 is_part_of

Provided with a directory path or a L<Module::Generic::File> object representing a directory and this returns true if the current element is part of the provided directory path, or false otherwise.

It returns undef and set an exception object if an error occurred.

=head2 is_relative

Returns true if the current element path is relative or false otherwise.

=head2 is_rootdir

Returns true if the current element represents the system root directory, such as C</> under Linux system or, for example, C<C:\\> under windows or false otherwise.

=head2 iterator

Assuming the current element is a directory, this method takes a code reference as a callback whicih will be called for every element found inside the directory.

It takes a list or an hash reference of optional parameters:

=over 4

=item * C<recurse>

If true, this method will traverse the directories within recursively.

=item * C<follow_link>

If true, the symbolic link will be resolved and followed.

=back

The returned value from the callback is ignored.

=head2 join

Takes a list or an array reference of path fragments and this returns a new L<Module::Generic::File> object.

It does not use nor affect the current object used and it can actually be called as a class method. For example:

    my $f = Module::Generic::File->join( qw( this is here.txt ) );
    # Returning a file object for /this/is/here.txt or maybe on Windows C:\\this\is\here.txt
    my $f = Module::Generic::File->join( [qw( this is here.txt )] ); # works too
    my $f2 = $f->join( [qw( new path please )] ); # works using an existing object
    # Returns: /new/path/please

=head2 last_accessed

This is a shortcut to L<Module::Generic::Finfo/atime>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 last_modified

This is a shortcut to L<Module::Generic::Finfo/mtime>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 length

This returns the size of the element as a L<Module::Generic::Number> object.

if the element does not yet exist, L<Module::Generic::Number> object representing the value 0 is returned.

This uses L<Module::Generic::Finfo/size>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 line

Provided with a callback as a subroutine reference or anonymous subroutine, and this will call the callback passing it each line of the file.

If the callback returns C<undef>, this will terminate the browsing of each line, unless the option C<auto_next> is set. See below.

It takes some optional arguments as follow:

=over 4

=item * C<chomp> boolean

If true, each line will be L<perlfunc/chomp>'ed before being passed to the callback.

=item * C<auto_next> boolean

If true, this will ignore the return value from the callback and will move on to the next line.

=back

=head2 lines

Assuming this is a regular file , this methods returns its content as an array object (L<Module::Generic::Array>) of lines.

If a directory object is called, or the element does not exist or the file element is not readable, this still returns the array object, but empty.

If an error occurred, C<undef> is returned and an exception is set.

This method takes an optional hash or hash reference of parameters, which is passed to the L</open> method when opening the file.

Also the additional following parameters are recognised:

=over 4

=item * C<chomp>

    # will perform a regular chomp
    my $array = $f->lines( chomp => 1 );
    # will do a chomp after setting locally $/ to \r\n
    my $array = $f->lines( chomp => 'windows' );
    # will do a chomp (not a regular expression) for both unix and window system types
    my $array = $f->lines( chomp => 'unix|windows' );
    my $array = $f->lines( chomp => qr/[\r]/ );
    my $array = $f->lines({ chomp => 1 });
    my $array = $f->lines({ chomp => windows });
    my $array = $f->lines({ chomp => 'unix|windows' });
    my $array = $f->lines({ chomp => qr/[\r]/ });

This can be either just a string, a true value or a regular expression, for example using L<perlfunc/qr>

If a regular expression is provided, it will be used to weed out end of line carriage returns (multiple times) that will be captured using this regular expression you provide explicitly.

Otherwise, if you merely provide a true value, such as C<1>, then, by default, this will use L<perlfunc/chomp> and remove the trailing new line based on the value of C<$/>.

If the value of C<chomp> is C<windows> or C<macos> (i.e. MacOS v9, the old one) or C<unix>, then this will set a local value of C<$/> to the corresponding line feed and carriage return sequence, typically C<\r\n> for Windows and C<\r> for MacOS and C<\n> for unix and then call L<perlfunc/chomp>. This is very fast, but will remove only the specific sequence. This means if you have a line such as:

    Double whammy\r

But you call L</lines> as:

    my $lines = $f->lines( chomp => 'windows' );

It will not work, because Windows sequence is C<\r\n>, so here you would need to use C<mac> instead.

Also the following line:

    Double whammy\n\n

Then, you are on a Linux system and call:

    my $lines = $f->lines( chomp => 1 );

This will return:

    Double whammy\n

Because L<perlfunc/chomp> only remove one sequence. If you want to remove all occurrences, you need to specify your regular expression.

    my $lines = $f->lines( chomp => qr/[\r\n]/ );

And this will be applied on each line for multiple occurrences, but note that on large file, it will be slow.

Alternatively you can provide more than one os by separating them with a pipe (C<|>), such as:

    my $lines = $f->lines( chomp => 'unix|windows' );

Supported os names are: aix, amigaos, beos, darwin, dos, freebsd, linux, netbsd, openbsd, mac, macos, macosx, mswin32, os390, os400, riscos, solaris, sunos, symbian, unix, vms, windows, and win32

=back

=head2 link

    my $source->link( '/some/where/here.txt' );
    # Now /some/where/here.txt is a hard link to $source file
    # or alternatively:
    my $target = '/some/where/here.txt';
    my $original_source = $source->link( $target );

Provided with a file path or an L<Module::Generic::File> object, and this will call L<perlfunc/link> to create a hard link from the current object file to that file.

On the following operating system not supported by perl, this will merely return the current object itself: RISC OS

This returns the current object upon success and undef and sets an exception object if an error occurred.

See also L</symlink>

=head2 load

Assuming this element is an existing file, this will load its content and return it as a regular string.

If the C<binmode> used on the file is C<:unix>, then this will call L<perlfunc/read> to load the file content, otherwise it localises the input record separator C<$/> and read the entire content in one go. See L<perlvar/$INPUT_RECORD_SEPARATOR>

If this method is called on a directory object, it will return undef.

=head2 load_csv

    my $array_object = $file->load_csv( %options ) ||
        die( $file->error );
    # Passing the options as an hash reference
    my $array_object = $file->load_csv( $options ) ||
        die( $file->error );

This takes an optional hash or hash reference of options, loads the CSV file data, and returns them an L<array object|Module::Generic::Array> of rows. Each row can be either an array reference or a hash reference, depending on the options provided.

If an empty row is found in the CSV, an equally empty row of hash reference, or array reference will be added to the result set. This behavior can be modified with the C<skip_empty_rows> option passed to L<Text::CSV> (default is to return an empty array reference).

This method requires L<Text::CSV> to work, and it will attempt to load it dynamically.

If an error occurs, it will set an L<error object|Module::Generic::Exception>, and returns an empty list in list context, or C<undef> in scalar context.

Below are the supported options. Any other options will be passed directly to L<Text::CSV> upon object instantiation.

=over 4

=item * C<binmode>

Optional. Specifies the encoding to apply when reading the file. This defaults to C<utf-8>

=item * C<callback>

Optional. If provided, must be a code reference, such as an anonymous subroutine or a reference to a subroutine. This callback will be called for each parsed CSV row. The callback receives one argument: an hash reference, or an array reference representing the row retrieved. Returning any false value, such as C<undef> or C<0>, stops further processing.

The type of data the callback receives (array reference or hash reference) depends on other options you provide.

For example, if you do not provide any columns using C<cols> or C<columns>, or if you expect an array reference to be returned, then the callback will be called with an array reference of columns.

Any exception thrown during the execution of the callback will be caught, and an L<error object|Module::Generic::Exception> will be set, and an empty list will be returned in list context, and C<undef> will be returned in scalar context.

=item * C<columns> or C<cols>

Optional. Specifies the exact column names to be returned in the final dataset.

For example:

    my $array_object = $file->load_csv(
        cols => [qw( name age locale zipcode )],
    ) || die( $file->error );

Note that you could also achieve the same result with the C<headers> option.

=item * C<detect_bom>

Optional. Defaults to true.

If set to a true value, this will check the CSV file for a C<BOM> (Byte-order mark), remove it by seeking past it, and use it to determine the necessary underlying encoding of the file to read the rest of the data. The encoding is then applied to the filehandle with L<binmode|perlfunc/binmode>.

Using the C<BOM> detection, it recognises C<bocu-1>, C<gb-18030>, C<utf-ebcdic>, C<utf-1>, C<utf-8>, C<utf-16be>, C<utf-16le>, C<utf-32be>, C<utf-32le>, C<scsu>

=item * C<expects>

Optional. Determines the expected return format.

If not specified, defaults to hash references if C<cols> (or C<columns>) or C<headers> option value provides column names, otherwise array references.

=over 8

=item * C<array>

Returns an L<array object|Module::Generic::Array> of array references.

=item * C<hash>

Returns an L<array object|Module::Generic::Array> of hash references.

=back

For example:

    my $array_object = $file->load_csv(
        headers => [qw( name age locale zipcode )],
        expects => 'array'
    ) || die( $file->error );

This would return an L<array object|Module::Generic::Array> of array references, even though we provided headers names.

However

    my $array_object = $file->load_csv(
        headers => [qw( name age locale zipcode )],
    ) || die( $file->error );

would return an L<array object|Module::Generic::Array> of hash references.

=item * C<headers>

Optional. Defines how the first row of the CSV should be treated. This is only used if the option C<cols> or C<columns> is not used.

Depending on the value, it affects the return value.

It can take the following values:

=over 8

=item * C<auto>

Uses the first row as headers, and returns an L<array object|Module::Generic::Array> of hash references.

=item * C<discard> or C<skip>

Skips the first row, and returns an L<array object|Module::Generic::Array> of array reference, one for each row of CSV data.

=item * C<lc>

Converts headers to lowercase, and returns an L<array object|Module::Generic::Array> of hash references, with all keys thus set to lowercase.

=item * C<uc>

Converts headers to uppercase, and returns an L<array object|Module::Generic::Array> of hash references, with all keys thus set to uppercase.

=item * an hash reference

Provides a mapping of headers. The keys being the original headers values, and the hash reference values being the replacement header value.

For example, assuming a CSV with the headers: C<name>, C<date>, C<locale>

    my $array_object = $file->load_csv(
        headers => 
        {
            name => 'customer_name',
            date => 'transaction_date',
        }
    ) || die( $file->error );

This will return an L<array object|Module::Generic::Array> of hash references, with the keys: C<customer_name>, C<transaction_date>, and C<locale>

=item * an array reference

This is equivalent to using the option C<cols> or C<columns>, since it sets an arbitrary set of headers notwithstanding whatever headers may exist.

The difference with C<cols> or C<columns> is that it will replace the headers, whereas with C<cols> or C<columns>, it just specified column names, but does not replace the headers, so you would need to do something like:

    my $array_object = $file->load_csv(
        cols => [qw( customer_name transaction_date locale )],
        headers => 'discard',
    ) || die( $file->error );

So, you are better off simply doing:

    my $array_object = $file->load_csv(
        headers => [qw( customer_name transaction_date locale )],
    ) || die( $file->error );

If the number of headers provided is lower than the actual number of columns in the CSV data, only the data for the given headers will be returned. Conversely, if the headers provided exceeds the number of columns found, those extra headers values will be C<undef>

For example, let's imagine we have a CSV with the headers: C<name>, C<date>, C<locale>, C<zipcode>, but we provide only the headers C<name>, C<date>, C<locale>, such as:

    use Data::Pretty qw( dump );
    my $array_object = $file->load_csv(
        headers => [qw( name date locale )],
    ) || die( $file->error );
    say dump( $array_object );

would produce something like:

    {
        name => 'John Doe',
        date => '2025-03-18',
        locale => 'ja_JP',
    }

even though the data also included a C<zipcode> column, but since we only provided 3 headers, the resulting array object contains only 3 headers.

If you provide more headers than there are columns of data, the extra headers will have their value for each row set to C<undef>, since there are no corresponding data.

=item * an anonymous subroutine, or a subroutine reference (C<CODE>)

This callback will be called once, and the current array reference of headers will be passed as its sole argument.

It expects an array reference of headers as a replacement.

If the callback dies, the error will be caught, and an error will be returned.

If the callback returns a false value, it will be ignored, and if the value returned is no an array reference, a warning will be emitted if the C<use warnings> pragma is enabled, and the value will be ignored.

=back

=item * C<sep_char> or C<separator> or C<sep>

Optional. Defines the column separator used in the CSV file. This defaults to the comma, i.e. C<,>

=item * Any additional options

Any extra options provided will be passed directly to L<Text::CSV> during object instantiation. Examples include C<quote_char>, C<escape_char>, C<always_quote>, etc.

See the L<Text::CSV> documentation for more information.

=back

=head2 load_json

This will load the file data, which is assumed to be json in utf8, then decode it using L<JSON> and return the resulting perl data.

This requires the L<JSON> module to be installed or it will set an L<error|Module::Generic/error> and return undef.

If an eror occurs during decoding, this will set an L<error|Module::Generic/error> and return undef.

You can provide the following options to change the way C<JSON> will decode the data:

=over 4

=item * C<boolean_values>

See L<JSON/boolean_values>

=item * C<filter_json_object>

See L<JSON/filter_json_object>

=item * C<filter_json_single_key_object>

See L<JSON/filter_json_single_key_object>

=item * C<decode_prefix>

See L<JSON/decode_prefix>

=back

=head2 load_perl

This will load perl's data structure from file using L<perlfunc/do> and return the resulting perl data.

It sets an L<error|Module::Generic/error> and returns C<undef> if an error occurred.

=head2 load_utf8

This does the same as L</load>, but ensure the binmode used is C<:utf8> before proceeding.

=head2 lock

    # Exports the same constant as Fcntl's flock
    use Module::Generic::File qw( :flock );
    $file->lock( LOCK_SH ); # lock share
    # Do some coding
    $file->unlock;

or, using an hash or hash reference of options instead:

    use Module::Generic::File;
    # Shared lock with timeout
    $file->lock( shared => 1, timeout => 2 ) || die( $file->error );
    # Do some coding
    $file->unlock;
    # Exclusive non-blocking lock
    $file->lock( exclusive => 1, non_blocking => 1 ) || warn( $file->error );

This method locks the file using a combination of L<perlfunc/flock>, ensuring thread-safe and process-safe access via a shared repository (C<fd_locks>) managed by L<Module::Generic::Global>. Supports exclusive (C<LOCK_EX>) and shared (C<LOCK_SH>) locks, with optional non-blocking (C<LOCK_NB>) and timeout behavior. In blocking mode, it uses a non-blocking loop to retry until the lock is acquired or the timeout expires, avoiding indefinite waits. In non-blocking mode, fails immediately if the lock cannot be acquired.

It takes either a numeric argument representing the flag bitwise, or a list or hash reference of optional parameters, such as:

Accepts either a numeric bitwise flag (e.g., C<LOCK_EX | LOCK_NB>) or an hash or hash reference of options:

=over 4

=item * C<exclusive>

Enables an exclusive lock using the bit of C<Fcntl::LOCK_EX>

=item * C<shared>

Enables a shared lock using the bit of C<Fcntl::LOCK_SH>

=item * C<non_blocking> or C<nb>

Enables non-blocking mode using the bit of C<Fcntl::LOCK_NB>. Fails immediately if the lock cannot be acquired.

=item * C<unlock>

Unlocks the file using the bit of C<Fcntl::LOCK_UN>

=item * C<timeout>

A positive number (integer or decimal, e.g., C<5>, C<0.5>) specifying the maximum wait time in seconds. Uses a non-blocking retry loop with a wait step (minimum of C<timeout> or 0.1 seconds). Defaults to 5 seconds.

=item * C<ttl>

An optional positive integer specifying the lock’s time-to-live in seconds. If a lock’s age exceeds C<ttl>, it’s considered stale and removed, allowing reacquisition. Ignored if unset.

=item * C<no_retry>

If true, bypasses the retry loop, performing a single C<flock> call. Useful for applications like L<Promise::Me> requiring immediate lock attempts.

=back

This returns the current object upon success or undef and set an exception object if an error occurred.

In threaded environments, L</lock> synchronizes access to file descriptors using a shared hash (C<$FD_LOCKS>), ensuring thread-safe locking. Each thread must call L</lock> to acquire an exclusive or shared lock before file operations:

    use threads;
    my $file = Module::Generic::File->tempfile( cleanup => 1 );
    my $fh = $file->open( '+>', { autoflush => 1 } );
    my @threads = map
    {
        threads->create(sub
        {
            if( !$file->lock( exclusive => 1 ) )
            {
                warn( "Thread $_: Failed to lock: ", $file->error );
                return(0);
            }
            $fh->write( "Thread $_: Data\n" );
            $file->unlock;
            return(1);
        });
    } 1..5;
    $_->join for @threads;

Returns the current object on success, or C<undef> with an L<error|Module::Generic/error> on failure. On platforms where L<flock> is not supported (VMS, RISC OS, VOS), returns true without locking.

=head2 locked

Returns true if the file is locked. More specifically, this returns the value of the flags originally used to lock the file.

L</locked> checks the file's lock state dynamically in threaded or forked environments, using a non-blocking L<flock> call, and a shared hash (C<$FD_LOCKS>). Returns the lock flags if set, C<0E0> if locked externally, or C<0> if unlocked or unopened.

Example:

    use threads;
    my $file = Module::Generic::File->tempfile;
    my $fh = $file->open( '+>' );
    my $thread = threads->create(sub {
        $file->lock( exclusive => 1 );
        sleep(1);
        $file->unlock;
    });
    sleep(0.1);
    print "Locked: ", $file->locked, "\n"; # Prints 0E0
    $thread->join;

Returns C<undef> with an L<error|Module::Generic/error> if the lock check fails.

=head2 mkdir

    $file->mkdir || die( $file->error );
    $file->mkdir(0700) || die( $file->error );

Creates the directory represented by the file object. This will fail if the parent directory does not exist, so this does not create a path. For that check L</makepath>

It takes an optional octal value as the directory permissions.

It returns true upon success and C<undef> upon failure. The error, if any, can be retrieved with L<error|Module::Generic/error>

=head2 makepath

This is an alias to L</mkpath>

=head2 mime

    my $file = Module::Generic::File->new( '/some/pdf/file.pdf' );

    say $file->mime;       # application/pdf
    say $file->mtype;      # application/pdf
    say $file->mimetype;   # application/pdf
    say $file->mime_type;  # application/pdf

    my $file = Module::Generic::File->new( '/var/log' );
    say $file->mime;       # inode/directory

This returns the mime type of the underlying file if it exists.
If it does not exist yet, it returns an empty string.

If the target is a symbolic link it will return C<inode/symlink> instead of the linked file.

It returns true upon success and C<undef> upon failure. The error, if any, can be retrieved with L<error|Module::Generic/error>

=head2 max_recursion

Sets or gets the maximum recursion limit.

=head2 mime_type

Get the mime type for the underlying file.

=head2 mimetype

Alias for L</mime_type>

=head2 mtype

Alias for L</mime_type>

=head2 mkpath

This takes an optional code reference that is used as a callback.

It will create the path corresponding to the element, or to the list of path fragments provided as optional arguments.

For each path fragments, this will call the callback and provide it with an hash reference containing the following keys:

=over 4

=item * C<dir>

The current path fragment as a regular string

=item * C<parent>

The current parent full path as a string

=item * C<path>

The current full path as a regular string

=item * C<volume>

On Windows, this would contain the volume name as a string.

=back

The return value of the callback is ignored and any fatal exception occurring during the callback will be trapped, an error object set, and C<undef> returned.

For example:

    my $f = Module::Generic::File->new( "/my/directory/file.txt" );
    # Assuming the directories in this example do not exist at all
    $f->mkpath(sub
    {
        my $ref = shift( @_ );
        # $ref->{dir} would contain 'my'
        # $ref->{path} would contain '/my'
        # $ref->{parent} would contain '/'
        # $ref->{volume} would be empty
    });

It returns an array object (L<Module::Generic::Array>) of all the path fragments.

If an error occurred, this returns undef and set an exception object.

=head2 mmap

    use Module::Generic::File qw( tempfile );
    my $file = tempfile({ unlink => 1 });
    $file->mmap( my $var, 10240, '+<' );
    # or
    $file->mmap( my $var, 10240 );
    # or; the size will be derived from the size of the variable $var content
    $file->mmap( my $var );
    # then:
    $var = "Hello there";
    $var =~ s/Hello/Good bye/;

With fork:

    use Module::Generic::File qw( tempfile );
    use POSIX ();
    use Storable::Improved ();

    my $file = tempfile({ unlink => 1 });
    $file->mmap( my $result, 10240, '+<' );
    # Block signal for fork
    my $sigset = POSIX::SigSet->new( POSIX::SIGINT );
    POSIX::sigprocmask( POSIX::SIG_BLOCK, $sigset ) || 
        die( "Cannot block SIGINT for fork: $!\n" );
    my $pid = fork();
    # Parent
    if( $pid )
    {
        POSIX::sigprocmask( POSIX::SIG_UNBLOCK, $sigset ) || 
            die( "Cannot unblock SIGINT for fork: $!\n" );
        if( kill( 0 => $pid ) || $!{EPERM} )
        {
            # Blocking wait; use POSIX::WNOHANG for non-blocking wait
            waitpid( $pid, 0 );
            print( "Exit value: ", ( $? >> 8 ), "\n" );
            print( "Signal: ", ( $? & 127 ), "\n" );
            print( "Has core dump? ", ( $? & 128 ), "\n" );
        }
        else
        {
            print( "Child $pid already gone\n" );
        }
        my $object = Storable::Improved::thaw( $result );
    }
    elsif( $pid == 0 )
    {
        # Do some work
        my $object = My::Package->new;
        $result = Storable::Improved::freeze( $object );
    }
    else
    {
        if( $! == POSIX::EAGAIN() )
        {
            die( "fork cannot allocate sufficient memory to copy the parent's page tables and allocate a task structure for the child.\n" );
        }
        elsif( $! == POSIX::ENOMEM() )
        {
            die( "fork failed to allocate the necessary kernel structures because memory is tight.\n" );
        }
        else
        {
            die( "Unable to fork a new process: $!\n" );
        }
    }

Provided with some option parameters and this will create a mmap. Mmap are powerful in that they can be used and shared among processes including fork, I<but excluding threads> (see below a warning). Of course, it you want to share objects or other less simple structures, you need to use serialisers like L<Storable::Improved> or L<Sereal>.

If the file is not opened yet, this will open it using the mode specified, or C<+<> by default. If the file is already opened, an error will be returned that the file cannot be opened by C<mmap> because it is already opened.

If your perl version is greater or equal to v5.16.0, then it will use perl native L<PerlIO|PerlIO/:mmap>, otherwise if you have L<File::Map> installed, it will use it as a substitute.

You can force this method to use L<File::Map> by either setting the global package variable C<$MMAP_USE_FILE_MAP> to true, or the object property L</use_file_map> to true.

If L<File::Map> is used, you can call L</unmap> to terminate the tie, but you should not need to do it since L<File::Map> does it automatically for you. This is not necessary if you are using perl's native L<mmap|PerlIO/:mmap>

The options parameters are:

=over 4

=item 1. C<variable>

A variable that will be tied to the file object.

=item 2. C<size>

The maximum size of the variable allocated in the mmap'ed file. If this not provided, then the size will be derived from the size of the variable, or if the variable is not defined or empty, it will use the package global variable C<$DEFAULT_MMAP_SIZE>, which is set to 10Kb (10240 bytes) by default.

For those with a perl version lower than C<5.16.0>, be careful that if you use more than the size allocated, this will raise an error with L<File::Map>. With L<PerlIO> there is no such restriction.

=item 3. C<mode>

The mode in which to mmap open the file. Possible modes are the same as with L<open|perlfunc/open>, however, C<mmap> will not work if you chose a mode like: >, +>, >> or +>>, thus if you want to mmap the file in read only, use < and if you want read-write, use +<. You can also use letters, such as C<r> for read-only and C<r+> for read-write.

The mode can be accompanied by a PerlIO layer like C<:raw>, which is the default, or C<:encoding(utf-8)>, but note that while L<PerlIO> mmap, if your perl version is greater or equal to C<v5.16.0>, will work fine with utf-8, L<File::Map> warns of possibly unknown results when using utf-8 encoder. So if your perl version is equal or greater than C<5.16.0> you are safe, but otherwise, be careful if all works as you expect. Of course, if you use serialisers like L<Storable::Improved> or L<Sereal>, then you should not use an encoding, or at least use C<:raw>, which, again, is the default for L<File::Map>

=back

See also L<BSD documentation for mmap|https://man.openbsd.org/mmap>

=head3 B<Thread-Safety Warning>

L</mmap> is not thread-safe for shared mappings. Use it only in single-threaded or multi-process (e.g., C<fork>) contexts. Concurrent access in threads can lead to undefined behavior.

=head2 mode

This is a shortcut to L<Module::Generic::Finfo/mode>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 move

Behaves like L</copy>, except that it moves the file instead of copying it.

Additional points:

=over 4

=item * A directory can also be moved, but only within the same file system. If the destination is an existing directory, the source is moved inside it.

=item * If the target is a symbolic link and C<overwrite> is true, the link itself is replaced.

=item * Permissions and modification time come from the source. The same is true when moving across file systems, as well as for the owner and group as far as your privileges allow.

=item * When moving across file systems the target appears atomically and the source is removed only after the target is complete and has reached the disk (regardless of the C<sync> option). For a short time both exist. If the source is modified while it is being read, the method returns an error and leaves both the source and the target untouched.

=back

The shortcut C<mv> is also available.

=head2 mtime

This is a shortcut to L<Module::Generic::Finfo/mtime>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 mv

Shorthand for L</move>

=head2 nlink

This is a shortcut to L<Module::Generic::Finfo/nlink>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 open

This takes an optional mode or defaults to E<lt>

Other valid mode can be >, +>, >>, +<, w, w+, r+, a, a+, < and r or an integer representing a bitwise value such as O_APPEND, O_ASYNC, O_CREAT, O_DEFER, O_EXCL, O_NDELAY, O_NONBLOCK, O_SYNC, O_TRUNC, O_RDONLY, O_WRONLY, O_RDWR. For example: C<O_WRONLY|O_APPEND> For that see L<Fcntl>

Provided with an optional list or hash reference of parameters and this will open the underlying element.

Possible options are:

=over 4

=item * C<autoflush>

Takes a boolean value

=item * C<binmode>

The binmode value, with or without the semi colon before, such as C<utf8> or C<binary>

=item * C<lock>

If true, this will set a lock based on the mode in which to open the file.

For example, opening the file in write or append mode, will lead to an exclusive lock while opening the file in read mode will lead to a shared lock.

=item * C<truncate>

If true, this will truncate the file after opening it.

=back

In threaded applications, use the C<lock> option to prevent concurrent access to the same file. Each thread creates its own file handle, but L</lock> ensures exclusive or shared access as needed.

=head2 open_bin

This opens the file using binmode value of C<:raw>

=head2 open_utf8

This opens the file using binmode value of C<:utf8>

=head2 opened

Returns the current element file handle if it is opened or a smart null value using L<Module::Generic/new_null>

L<Module::Generic/new_null> will return a sensitive null based on the caller's expectations. Thus if the caller expects an hash reference, L<Module::Generic/new_null> would return an empty hash reference.

=head2 parent

    use Module::Generic::File qw( file );
    my $file = file( '/some/where/some/place/file.txt' );
    my $parent = $file->parent; # /some/where/some/place
    $file->parent(3); # /some/where
    $file->parent(1); # /some/where/some/place
    $file->parent(0); # /some/where/some/place
    # Digits exceeds the number of possible parents
    $file->parent(12); # /

Returns the parent element of the current object, as an C<Module::Generic::File> object.

If you provide a digit, it will return the parent in the hierarchy at the desired offset (starting from 1.

If the digit provided, exceeds the number of possible parents, the root file object will be returned.

=head2 parents

    my $f = Module::Generic::File->new( '/some/where/myfile.txt' );
    my $all = $f->parents; # ['some', 'where']

This returns an L<array object|Module::Generic::Array> containing all the parent directories for the current element.

=head2 print

Calls L<perlfunc/print> on the file handle and pass it whatever arguments is provided.

=head2 printf

Calls L<perlfunc/printf> on the file handle and pass it whatever arguments is provided.

=head2 printflush

This is a thin wrapper around L<IO::Handle> method of the same name.

"Turns on autoflush, print ARGS and then restores the autoflush status of the C<IO::Handle> object. Returns the return value from print."

=head2 println

Calls L<perlfunc/say> on the file handle and pass it whatever arguments is provided.

=head2 rdev

This is a shortcut to L<Module::Generic::Finfo/rdev>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 read

If the element is a directory, this will call L<IO::Dir/read> and return the value received.

If it is called in list context, then this will return an array of all the directory elements, otherwise, this will return one directory element.

If the option C<as_object> is provided and set to a true value, that element will be returned as an L<Module::Generic::File> object.

If this is called in list context and the option C<exclude_invisible> is provided and set to a true value, the array of directory elements returned will exclude any element that starts with a dot.

If the element is a regular file, then it takes the same arguments as L<perlfunc/read>, meaning:

    $io->read( $buff, $size, $offset );
    # or
    $io->read( $buff, $size );
    # or
    $io->read( $buff );

If an error occurred, this returns undef and set an exception object.

=head2 readdir

This is an alias to L</read>, but can only be called on a directory, or it will return an error.

=head2 readlink

This calls L<perlfunc/readlink> and returns a new L<Module::Generic::File> object, but this does nothing and merely return the current object if the current operating system is one of Win32, VMS, RISC OS, or if the underlying file does not actually exist or of course if the element is actually not a symbolic link.

If an error occurred, this returns undef and set an exception object.

=head2 realpath

Provided with a path, or using by default the value returned by L</filename> and this will attempt to load L<Cwd> and use C<Cwd::realpath>

Upon success, it returns a new L<Module::Generic::File> object based on the value returned by C<Cwd::realpath>, and upon error, it sets an error object, and returns C<undef> in scalar context or an empty list in list context.

=head2 relative

Provided a base directory or using L</base_dir> by default and this returns a relative path representation of the current element, as a new L<Module::Generic::File> object.

=head2 rename

This is an alias for L</move>

=head2 remove

This is an alias for L</delete>

=head2 resolve

Provided with a path and a list or hash reference of optional parameters and this will attempt at resolving the file path.

It returns a new L<Module::Generic::File> object or undef and sets an exception object if an error occurred.

The parameter supported are:

=over 4

=item * C<glob>

A boolean, which, if true, will use L<perlfunc/glob> to resolve any meta characters.

If glob is turned on and the glob results into an empty string, implying nothing was found, then this will set an L<error|Module::Generic/error> with code C<404> and return C<undef>.

If no C<glob> parameter is provided, this reverts to the C<globbing> property of the object set upon instantiation.

See L</glob> for more information and L</new> for the C<globbing> object property.

=item * C<recurse>

If true, this will have resolve perform recursively.

=back

=head2 resolved

Returns true if the file object has been resolved or false otherwise.

=head2 rewind

This will call L<perlfunc/rewind> on the file handle.

=head2 rewinddir

This will call L<IO::Dir/rewinddir> on the directory file handle.

=head2 rmdir

Removes the directory represented by ths object. It silently ignores and return the current object if it is called ona a file object.

If the directory is not empty, this will set an error and return undef.

If all goes well, it returns the value returned by L<perlfunc/rmdir>

=head2 root_dir

This returns an object representation of the system root directory.

=head2 rootdir

This is an alias for L</root_dir>

This is also a class function that can be imported.

=head2 save

    my $f = Module::Generic::File->new( '/some/where/file.txt' );
    # Saved as raw binary
    $f->save( $some_data ) || die( $f->error );

This method takes some data as it unique argument, and save it to the underlying file, as raw binary.

It returns the current object upon success, and upon error, it sets an L<exception object|Module::Generic::Exception> and returns C<undef> in scalar context, or an empty list in list context.

=head2 say

This will call L<perlfunc/say> on the file handle.

=head2 seek

This will call L<perlfunc/seek> on the file handle.

=head2 size

Provided with an optional list or hash reference of parameters and this returns the size of the underlying element.

Option parameters are:

=over 4

=item * C<follow_link>

If true, links will be followed in calculating the size of a directory. This defaults to false.

=back

Besides the above parameters, you can use the same parameters than the ones used in L<File::Find>, namely: bydepth, dangling_symlinks, follow, follow_fast, follow_skip, no_chdir, postprocess, preprocess, untaint, untaint_pattern and untaint_skip.

For more information see L<File::Find/%options>

This method returns a new L<Module::Generic::Number> object representing the total size, or undef and set an exception object if an error occurred.

=head2 slurp

This is an alias for L</load> It is there, because the name as a method is somewhat popular.

=head2 slurp_utf8

This is an alias for L</load_utf8>

=head2 spew

This is an alias for L</unload>

=head2 spew_utf8

This is an alias for L</unload_utf8>

=head2 split

This does the reverse of L</join> and will return an array object (L<Module::Generic::Array>) representing the path fragments of the underlying object file or directory. For example:

    # $f is /some/where/in/time.txt
    my $frags = $f->split;
    # Returns ['', 'some', 'where', 'in', 'time.txt']

It can take an optional hash or hash reference of parameters. The only one currently supported is C<remove_leading_sep>, which, if true, will skip the first entry of the array:

    my $frags = $f->split( remove_leading_sep => 1 );
    # Returns ['some', 'where', 'in', 'time.txt']

=head2 splitdir

    my $some_directory_path = '/some/where/in/here';
    my @parts = $f->splitdir( $some_directory_path );
    # Returns an array of ('some', 'where', 'in', 'here')

This takes a directory path, and return the call to C<File::Spec->splitdir>, which is an array of directories.

=head2 splitpath

    my $f = Module::Generic::File->new( '/some/where/myfile.txt' );
    my( $vol, $dir, $filename ) = $f->splitpath;
    # $vol would be undef
    # $dir would be /some/where
    # $filename would be myfile.txt

This takes no arguments, and returns:

=over 4

=item 1. the volume, if any, such as on Windows platform, otherwise C<undef>

=item 2. the directory path, such as C</some/where>

=item 3. the filename

=back

=head2 spurt

This is an alias for L</unload>

=head2 spurt_utf8

This is an alias for L</unload_utf8>

=head2 stat

Returns the value from L</finfo>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 stderr

This returns a filehandle object referencing C<STDERR>. It takes an optional hash or hash reference of following options:

=over 4

=item * C<autoflush>

This takes a boolean value. If true, auto flushing will be enabled on this filehandle, otherwise, if false, it will be disabled.

=item * C<binmode>

This takes the same value as you would provide to L<perlfunc/binmode>

=back

You can import this function into your namespace, such as:

    use Module::Generic::File qw( stderr );
    my $io = stderr;
    # etc...

Or you can also call it from another C<Module::Generic::File> object:

    use Module::Generic::File qw( file );
    my $f = file( $some_file_name );
    my $err = $f->stderr;

=head2 stdin

This returns a filehandle object referencing C<STDIN>. It takes an optional hash or hash reference of following options:

=over 4

=item * C<autoflush>

This takes a boolean value. If true, auto flushing will be enabled on this filehandle, otherwise, if false, it will be disabled.

=item * C<binmode>

This takes the same value as you would provide to L<perlfunc/binmode>

=back

You can import this function into your namespace, such as:

    use Module::Generic::File qw( stdin );
    my $io = stdin;
    # etc...

Or you can also call it from another C<Module::Generic::File> object:

    use Module::Generic::File qw( file );
    my $f = file( $some_file_name );
    my $in = $f->stdin;

=head2 stdout

This returns a filehandle object referencing C<STDOUT>. It takes an optional hash or hash reference of following options:

=over 4

=item * C<autoflush>

This takes a boolean value. If true, auto flushing will be enabled on this filehandle, otherwise, if false, it will be disabled.

=item * C<binmode>

This takes the same value as you would provide to L<perlfunc/binmode>

=back

You can import this function into your namespace, such as:

    use Module::Generic::File qw( stdout );
    my $io = stdout;
    # etc...

Or you can also call it from another C<Module::Generic::File> object:

    use Module::Generic::File qw( file );
    my $f = file( $some_file_name );
    my $out = $f->stdout;

=head2 stringify

This is an alias for L</load_utf8>

=head2 symlink

    my $source->symlink( '/some/where/here.txt' );
    # Now /some/where/here.txt is a symbolic link to $source file
    # or alternatively:
    my $target = '/some/where/here.txt';
    my $original_source = $source->symlink( $target );

Provided with a file path or an L<Module::Generic::File> object, and this will call L<perlfunc/symlink> to create a symbolic link from the current object file to that file.

On the following operating system not supported by perl, this will merely return the current object itself: Win32 and RISC OS

This returns the current object upon success and undef and sets an exception object if an error occurred.

See also L</link>

=head2 sync

This is a thin wrapper around L<IO::Handle> method of the same name.

"L</sync> synchronizes a file's in-memory state  with  that  on the physical medium. L</sync> does not operate at the perlio api level, but operates on the file descriptor (similar to L<perlfunc/sysread>, L<perlfunc/sysseek> and L<perlfunc/systell>). This means that any data held at the L<perlio|PerlIO> api level will not be synchronized. To synchronize data that is buffered at the perlio api level you must use the flush method. L</sync> is not implemented on all platforms. Returns C<0 but true> on success, C<undef> on error, C<undef> for an invalid handle. See fsync(3c)."

=head2 sysread

This is a thin wrapper around L<IO::Handle> method of the same name.

=head2 sysseek

This is a thin wrapper around L<IO::Handle> method of the same name.

=head2 syswrite

This is a thin wrapper around L<IO::Handle> method of the same name.

=head2 tell

Calls L<perlfunc/tell> on the current element file handle, passing it whatever information was provided.

=head2 tempdir

Alias for L</tmpdir>

=head2 tempfile

Returns a new L<Module::Generic::File> object representing a unique temporary file.

It takes the following optional parameters:

=over 4

=item * C<cleanup>

If true, this will enable the auto-remove option of the object. See L</auto_remove>

See also C<unlink> which is an alias.

=item * C<dir>

A directory path to be used to create the temporary file within.

This parameter takes precedence over C<tmpdir>

=item * C<mode>

This is the mode used to open this temporary file. It is used as arguement to L</open>

By default, the mode used is C<< +> >>

=item * C<open>

If true, the temporary file will be opened. It defaults to false.

Any additional options will be passed directly to L</open>

For example:

    my $f = $self->new_tempfile(
        autoflush => 1,       # passed directly to 'open'
        cleanup   => 1,
        binmode   => 'utf8',  # passed directly to 'open'
        dir       => $Config->{var_dir},
        open      => 1,
        suffix    => '.zip', # or extension => 'zip',
    ) || return( $self->pass_error );
    my $fh = $f->handle;

=item * C<perms>

    my $tempfile = tempfile( perms => 0600 );

Takes an octal value like C<0600> and instructs this function to set the permissions on the file accordingly.

=item * C<suffix> or C<extension>

A suffix to add to the temporary file including leading dot, such as C<.txt>. You can also specify the extension without any leading dot, such as C<txt>

=item * C<tmpdir>

The path or object of a directory within which to create the temporary file.

See also C<dir>

=item * C<unlink>

If true, this will enable the auto-remove option of the object. See L</auto_remove>

See also C<cleanup> which is an alias.

=back

=head2 tmpdir

This method returns a temporary directory object.

It takes an optional list or hash reference of parameters:

=over 4

=item * C<cleanup>

Takes a boolean value.

If true, this will enable the auto-remove feature of the directory object. See L</auto_remove>

See also C<unlink>

=item * C<dir>

Takes a string representing an existing directory.

If provided, this will instruct this method to create the temporary directory below this directory.

=item * C<perms> or C<mode>

    my $tempdir = tmpdir( perms => 0700 );

Takes an octal value like C<0700> and instructs this function to set the permissions on the directory accordingly.

=item * C<tmpdir>

Takes a boolean value.

If true, the temporary directory will be created below the system wide temporary directory. This system temporary directory is taken from L<File::Spec/tmpdir>

=item * C<unlink>

Takes a boolean value.

If true, this will enable the auto-remove feature of the directory object. See L</auto_remove>

See also C<cleanup>

=back

Upon success, this returns a new L<Module::Generic::File> object representing the new temporary directory, or if an error occurred, it returns undedf and sets an exception object.

=head2 tmpnam

This is an alias for L</tmpname>

=head2 tmpname

This returns the basename of a new temporary directory object.

=head2 touch

This method mirrors the command line utility of the same name and is to be used for a file object.

It creates the file with no content if it does not already exist. If the file exists, it merely update its modification time.

It returns the current object upon success, or undef and sets an exception object if an error occurred.

=head2 touchpath

This is a variation from L</touch> in that it will create the path leading to the underlying file object, and then L</touch> the file to create it.

It returns the current object upon success, or undef and sets an exception object if an error occurred.

=head2 truncate

This will call L</truncate> on the file handle of the underlying file object.

=head2 type

Returns the type of element this object represents. It can be either C<file> or C<directory>.

If there is no value set, this will try to guess it.

=head2 uid

This is a shortcut to L<Module::Generic::Finfo/uid>

It ensures the information returned is always fresh by calling L<Module::Generic::Finfo/reset>

=head2 ungetc

This is a thin wrapper around L<IO::Handle> method of the same name.

"Pushes a character with the given ordinal value back onto the given handle's input stream. Only one character of pushback per handle is guaranteed."

=head2 unlink

This will attempt to remove the underlying file.

It will return undef and set an exception object if this method is called on a directory object.

It returns the current object upon success, or undef and sets an exception object if an error occurred.

=head2 unload

Provided with some data in the first parameter, and a list or hash reference of optional parameters and this will add this data to the underlying file element.

The available options are:

=over 4

=item C<append>

If true and assuming the file is not already opened, the file will be opened using >> otherwise > will be used.

=item C<lock>

If true, L</unload> will perform a lock after opening the file and unlock it before closing it.

=back

Other options are the same as the ones used in L</open>

It returns the current object upon success, or undef and sets an exception object if an error occurred.

=head2 unload_csv

    $file->unload_csv( $data, %options ) ||
        die( $file->error );
    # or, passing the options as an hash reference
    $file->unload_csv( $data, $options ) ||
        die( $file->error );

This takes an array reference (which can be an array object, such as L<Module::Generic::Array>), and either an hash or hash reference of options, and writes the given data to the underlying file as CSV data using L<Text::CSV>. So, you need L<Text::CSV> to be installed in order to use this method.

The data provided must be an array reference of either array reference or a hash reference, or an anonymous subroutine serving as a callback to feed in data.

If a callback is provided, instead of an array reference, this callback will be called repeatedly until it returns a false value, such as C<undef>, or C<0>. The callback receives the file object as its argument and must return an array reference or hash reference per row. The data type is sticky, so if the callback returns a certain data type, it must keep returning that data type for all rows. Subsequent rows whose data type would differ would trigger a warning (if they are enabled), and that row would be ignored.

Any exception thrown by the callback will be caught, and an L<error object|Module::Generic::Exception> will be set and an empty list will be returned in list context, or C<undef> in scalar context.

If the callback is returning a true value that is neither an array reference nor an hash reference, a warning will be issued if warnings are enabled for C<Module::Generic>, and that data will be ignored.

When writing data to the file, it uses the L<say method|Text::CSV/say> that uses the value of C<$\> to write the new line delimiter.

If an error occurs, it will set an L<error object|Module::Generic::Exception>, and returns an empty list in list context, or C<undef> in scalar context.

Below are the supported options. Any other options will be passed directly to L<Text::CSV> upon object instantiation.

=over 4

=item * C<append>

Optional. Defaults to false.

If set to true, appends data to an existing CSV file instead of overwriting it.

=item * C<binmode>

Optional. Defaults to C<utf-8>.

Specifies the encoding to apply when writing the file.

=item * C<cols> or C<columns>

Optional. An array reference specifying the order of columns for hash reference data. Defaults to sorted keys from the first row if C<headers> is not set.

=item * C<headers>

Optional Defines how headers should be handled:

=over 8

=item * C<auto>

Uses the sorted keys of the first hash reference as headers.

=item * C<ARRAY>

An array reference (or, an array object, such as L<Module::Generic::Array>) that specifies custom set of headers.

=back

=item * C<lock>

Optional. Defaults to false.

If set to true, applies a lock to the file during writing to prevent concurrent modifications.

=item * C<sep_char> or C<separator> or C<sep>

Optional. Default to C<,>

Defines the column separator to use in the output CSV file.

=item * Any additional options

Any extra options provided will be passed directly to L<Text::CSV> during object instantiation. Examples include C<quote_char>, C<escape_char>, C<always_quote>, etc.

=back

Returns the file object upon success or an L<error object|Module::Generic::Exception> if an error occurred.

=head2 unload_json

Provided some perl data and an optional hash or hash reference of options and this will encode those data and save it as utf8 data to the file.

If the L<JSON> module is not installed or an error occurs during JSON encoding, this sets an L<error|Module::Generic/error> and returns undef.

The L<JSON> object provided by L<Module::Generic/new_json> already has the following options enabled: C<allow_nonref>, C<allow_blessed>, C<convert_blessed>, and C<relaxed>.

As of version v0.0.9 of this module, the option C<allow_tags> is not enabled by default anymore, mainly, because JSON requires the tagged package to be loaded at the time of the parsing, and there is no callback mechanism to do so dynamically, and it would fail.

Supported options are as follows, including any of the L<JSON> supported options:

=over 4

=item C<allow_blessed>

Boolean. When enabled, this will not return an error when it encounters a blessed reference that L<JSON> cannot convert otherwise. Instead, a JSON C<null> value is encoded instead of the object.

=item C<allow_nonref>

Boolean. When enabled, this will convert a non-reference into its corresponding string, number or null L<JSON> value. Default is enabled.

=item C<allow_tags>

Boolean. When enabled, upon encountering a blessed object, this will check for the availability of the C<FREEZE> method on the object's class. If found, it will be used to serialise the object into a nonstandard tagged L<JSON> value (that L<JSON> decoders cannot decode). 

=item C<allow_unknown>

Boolean. When enabled, this will not return an error when L<JSON> encounters values it cannot represent in JSON (for example, filehandles) but instead will encode a L<JSON> "null" value.

=item C<ascii>

Boolean. When enabled, will not generate characters outside the code range 0..127 (which is ASCII).

=item C<canonical> or C<ordered>

Boolean value. If true, the JSON data will be ordered. Note that it will be slower, especially on a large set of data.

=item C<convert_blessed>

Boolean. When enabled, upon encountering a blessed object, L<JSON> will check for the availability of the C<TO_JSON> method on the object's class. If found, it will be called in scalar context and the resulting scalar will be encoded instead of the object.

=item C<indent>

Boolean. When enabled, this will use a multiline format as output, putting every array member or object/hash key-value pair into its own line, indenting them properly.

=item C<latin1>

Boolean. When enabled, this will encode the resulting L<JSON> text as latin1 (or iso-8859-1),

=item C<max_depth>

Integer. This sets the maximum nesting level (default 512) accepted while encoding or decoding. When the limit is reached, this will return an error.

=item C<pretty>

Boolean value. If true, the JSON data will be generated in a human readable format. Note that this will take considerably more space.

=item C<space_after>

Boolean. When enabled, this will add an extra optional space after the ":" separating keys from values.

=item C<space_before>

Boolean. When enabled, this will add an extra optional space before the ":" separating keys from values.

=item C<utf8>

Boolean. This option is ignored, because the JSON data are saved to file using UTF-8 and double encoding would produce mojibake.

=back

=head2 unload_perl

Just like L</unload>, this takes some perl data structure (most likely an hash or an array), and some options passed as a list or as an hash reference and will open the file using C<:utf8> for L<perlfunc/binmode> and save the perl data structure to it using either L<Data::Pretty> (with the option C<pretty>), L<Data::Dump> or a callback code if one is provided.

If no callback option is specified and L<Data::Dump> is not installed, this will return an error.

The following options are supported:

=over 4

=item C<callback>

A code reference. This is a callback code that will be called with the data to format, and the returned value will be saved to file. If a fatal error occurs during the callback, it will be trapped and this method will return C<undef> in scalar context or an empty list in list context after having set an L<error object|Module::Generic/error>

=item C<indent>

Integer. This is the number of spaces to use as indentation of lines. By default, L<Data::Dump> uses 2 spaces.

=item C<max_binary_size>

Integer. This is the size threshold of binary data above which it will be converted into base64.

=item C<max_width>

Integer. This is the line width threshold after which a new line will be inserted by L<Data::Dump>. The default is 60.

=item C<pretty>

Boolean (C<0> or C<1>). If true, then this will use L<Data::Pretty> instead of L<Data::Dump>. If it is not installed, it will return an L<error|Module::Generic/error>.

=back

=head2 unload_utf8

Just like L</unload>, this takes some data and some options passed as a list or as an hash reference and will open the file using C<:utf8> for L<perlfunc/binmode> and save the data to it.

=head2 unlock

This will unlock the underlying file if it was locked.

It returns the current object upon success, or undef and sets an exception object if an error occurred.

=head2 unmap

    $file->unmap( $var ) || die( $file->error );

Untie the previously tied variable to the file object. See L</mmap>

This is useful only if you are using L<File::Map>, which happens if your perl version is lower than C<5.16.0> or if you have set the global package variable C<MMAP_USE_FILE_MAP> to a true value, or if you have set the file object property L</use_file_map> to a true value.

=head2 uri

Returns a L<URI> file object, such as C<file:///Documents/Some/File.pdf>

=head2 use_file_map

Set or get the boolean value for using L<File::Map> in the L</mmap> method. By default, the value is taken from the package global variable C<$MMAP_USE_FILE_MAP>, and also by default if your perl version is greater or equal to C<v5.16.0>, then L</mmap> will use L<PerlIO/:mmap>. By setting this to true, you can force L/mmap> to use L<File::Map> rather than L<PerlIO/:mmap>

It returns the current file object upon success, or C<undef> and sets an L<error|Module::Generic/error> object upon failure.

=head2 utime

Provided with an optional access time and modification time as unix timestamp value, i.e. 10 digits representing the number of seconds elapsed since epoch, and this will change the access and modification time of the underline file or directory. For example:

    $f->utime( time(), time() );
    # is same, on most system, as:
    $f->utime;

Quoting L<perlfunc/utime>, "if the first two elements of the list are C<undef>, the utime(2) syscall from your C library is called with a null second argument. On most systems, this will set the file's access and modification times to the current time"

It returns the value returned by the core C<utime> function, which is true if the file was changed, and false otherwise.

=head2 volume

Sets or gets the volume of the underlying file or directory. This is only applicable under windows.

=head2 write

Provided with some data and this will add them to the underlying file element.

It will merely return the current object if this is a directory element, and it will return undef and set an exception object if the file is not opened.

It returns the current object upon success, or undef and sets an exception object if an error occurred.

For example:

    $f->open;
    $f->write( $data );
    $f->write( @list_of_data );
    # or
    $f->open->write( $data );

In multi-threaded environments, use L</lock> to prevent data corruption when multiple threads write to the same file. For example:

    $file->open( '>>', lock => 1 )->write( "Thread-safe data" );

=head1 CLASS FUNCTIONS

=head2 cwd

Returns the current working directory by calling L<URI::file/cwd>

=head2 devnull

This may also be called as C<dev_null>

Returns the system's null device file path.

=head2 file

Takes a string, an optional hash reference of parameters and returns an L<Module::Generic::File> object.

It can be called the following ways:

    file( $file_obj );
    file( $file_obj, $options_hash_ref );
    file( $file_obj, %options );

    $obj->file( $file_obj );
    $obj->file( $file_obj, $options_hash_ref );
    $obj->file( $file_obj, %options );

    $obj->file( '/some/file' );
    $obj->file( '/some/file', $options_hash_ref );
    $obj->file( '/some/file', %options );
    $obj->file( $stringifyable_object );
    $obj->file( $stringifyable_object, $options_hash_ref );
    $obj->file( $stringifyable_object, %options );

    file( "/some/file.txt" );
    file( "./my/directory" );

=head2 rmtree

This takes a path, or an L<Module::Generic::File> object and some optional parameters as a list or as an hash reference and removes the underlying path, whether it contains elements within or not. So this is a recursive removal of all element within the given directory path. Thus, it must be called on a directory object.

It takes the following optional parameters:

=over 4

=item * C<dry_run>

If true, this will only pretend to remove the files recursively. This is useful for testing without actually removing anything.

=item * C<keep_root>

If true, then L</rmtree> will keep the directory and remove all of its content. If false, it will also remove the directory itself on top of its content. Defaults to false.

=item * C<max_files>

Set the maximum numberof file beyond which this function will refuse to perform.

This is useful, if you know you expect only a certain number of files within a directory and you do not want the program to hang, or possibly you do not want it to removethe directory because too many files within would be a sign of an error, etc.

=back

You can also pass other parameters such as the one used by L<File::Find>, namely: bydepth, dangling_symlinks, follow, follow_fast, follow_skip, no_chdir, postprocess, preprocess, untaint, untaint_pattern and untaint_skip

See L<File::Find/%options> for more information.

Example of usage:

    $obj->rmtree( $some_dir_path );
    $obj->rmtree( $some_dir_path, $options_hashref );
    Module::Generic::File->rmtree( $some_dir_path );
    Module::Generic::File->rmtree( $some_dir_path, $options_hashref );
    rmtree( $some_dir_path );
    rmtree( $some_dir_path, $options_hashref );
    file( $some_dir_path )->rmtree;

Upon success it returns the current object. If it was called as a class function, an object is created, and it will be returned upon success too.

It returns undef and set an exception object if this is called on a file object.

=head2 rootdir

This returns an object representation of the system root directory.

=head2 sys_tmpdir

Returns a new L<Module::Generic::File> object representing the path to the system temporary directory as returned by L<File::Spec/tmpdir>

=head2 tempdir

Returns a new L<Module::Generic::File> object representing a unique temporary directory.
This method returns a temporary directory object.

It takes an optional list or hash reference of parameters:

=over 4

=item * C<cleanup>

Takes a boolean value.

If true, this will enable the auto-remove feature of the directory object. See L</auto_remove>

See also C<unlink>

=item * C<dir>

Takes a string representing an existing directory.

If provided, this will instruct this method to create the temporary directory below this directory.

=item * C<perms> or C<mode>

    my $tempdir = tmpdir( perms => 0700 );

Takes an octal value like C<0700> and instructs this function to set the permissions on the directory accordingly.

=item * C<tmpdir>

Takes a boolean value.

If true, the temporary directory will be created below the system wide temporary directory. This system temporary directory is taken from L<File::Spec/tmpdir>

=item * C<unlink>

Takes a boolean value.

If true, this will enable the auto-remove feature of the directory object. See L</auto_remove>

See also C<cleanup>

=back

Upon success, this returns a new L<Module::Generic::File> object representing the new temporary directory, or if an error occurred, it returns undedf and sets an exception object.

=head2 tempfile

Returns a new L<Module::Generic::File> object representing a unique temporary file.

It takes the following optional parameters:

=over 4

=item * C<cleanup>

If true, this will enable the auto-remove option of the object. See L</auto_remove>

See also C<unlink> which is an alias.

=item * C<dir>

A directory path to be used to create the temporary file within.

This parameter takes precedence over C<tmpdir>

=item * C<mode>

This is the mode used to open this temporary file. It is used as arguement to L</open>

By default, the mode used is C<< +> >>

=item * C<open>

If true, the temporary file will be opened. It defaults to false.

Any additional options will be passed directly to L</open>

For example:

    my $f = $self->new_tempfile(
        autoflush => 1,       # passed directly to 'open'
        cleanup   => 1,
        binmode   => 'utf8',  # passed directly to 'open'
        dir       => $Config->{var_dir},
        open      => 1,
        suffix    => '.zip', # or extension => 'zip',
    ) || return( $self->pass_error );
    my $fh = $f->handle;

=item * C<perms>

    my $tempfile = tempfile( perms => 0600 );

Takes an octal value like C<0600> and instructs this function to set the permissions on the file accordingly.

=item * C<suffix> or C<extension>

A suffix to add to the temporary file including leading dot, such as C<.txt>. You can also specify the extension without any leading dot, such as C<txt>

=item * C<tmpdir>

The path or object of a directory within which to create the temporary file.

See also C<dir>

=item * C<unlink>

If true, this will enable the auto-remove option of the object. See L</auto_remove>

See also C<cleanup> which is an alias.

=back

Upon success, this returns a new L<Module::Generic::File> object representing the new temporary file, or if an error occurred, it returns undedf and sets an exception object.

=head1 EXCEPTION

This module does not C<croak> or die (at least not intentionally) as a design under the belief that it is up to the main code of the script to control the flow and any interruptions.

When an error occurrs, the methods under this package will return undef and set an L<Module::Generic::Exception> object that can be retrieved using the inherited L<Module::Generic/error> method.

For example:

    my $f = Module::Generic::File->new( "/my/file.txt" );
    $f->open || die( $f->error );

However, L<Module::Generic/error> used to return undef, is smart and knows in a granular way (thanks to L<Wanted>) the context of the caller. Thus, if the method is chained, L<Module::Generic/error> will instead return a L<Module::Generic::Null> object to allow the chaining to continue and avoid the perl error that would have otherwise occurred: "method called on an undefined value"

=head1 OVERLOADING

Objects of this package are overloaded and their stringification will call L</filename>

=head1 SERIALISATION

=for Pod::Coverage FREEZE

=for Pod::Coverage STORABLE_freeze

=for Pod::Coverage STORABLE_thaw

=for Pod::Coverage THAW

=for Pod::Coverage TO_JSON

Serialisation by L<CBOR|CBOR::XS>, L<Sereal> and L<Storable::Improved> (or the legacy L<Storable>) is supported by this package. To that effect, the following subroutines are implemented: C<FREEZE>, C<THAW>, C<STORABLE_freeze> and C<STORABLE_thaw>

=head1 VIRTUALISATION

This module has this unique feature that enables you to work with files in different operating system context. For example, assuming your environment is a unix flavoured operating system, you could still do this:

    use Module::Generic::File qw( file );
    my $f = file( q{C:\Documents\Newsletters\Summer2018.pdf}, os => 'win32' );
    $f->parent; # C:\Documents\Newsletters

Then, switch to old Mac format:

    my $f2 = $f->as( 'mac' );
    say $f2; # Documents:Newsletters:Summer2018.pdf

Those files manipulation under different os, of course, have limitation since you cannot use real filesystem related method like C<open>, C<print>, etc, on, say a win32 based file object in a Unix environment, as it would not work.

=head1 THREAD & PROCESS SAFETY

L<Module::Generic::File> is designed to be fully thread-safe and process-safe, ensuring data integrity across Perl ithreads and mod_perl’s threaded Multi-Processing Modules (MPMs) such as Worker or Event. It combines system-level file locking (C<flock>) with Perl-level synchronisation via L<Module::Generic::Global> to provide robust, system-wide thread-safe, and process-safe file operations.

Key considerations for thread and process safety:

=over 4

=item * B<File Handles>

File handles created by L</open>, L</write>, L</append>, and similar methods are per-object and exclusive to each thread or process. System-level file locking via L</lock> (using L<perlfunc/flock>) ensures safe concurrent access to file contents across all processes and threads on the system, while L<Module::Generic::Global>’s C<fd_locks> namespace coordinates lock state within a process:

    use threads;
    my $file = Module::Generic::File->new( "shared.txt", auto_remove => 1 );
    my $obj = $file->open( '+>', autoflush => 1 );
    my @threads = map
    {
        threads->create(sub
        {
            my $fh = $obj->open( '+>>', { lock => 1, exclusive => 1 });
            if( !$fh )
            {
                warn( "Thread $_: Failed to open: ", $file->error );
                return(0);
            }
            $fh->write( "Thread $_: Hello\n" );
            $fh->close;
            return(1);
        });
    } 1..5;
    $_->join for( @threads );

This ensures thread-safe writes, with L<perlfunc/flock> preventing concurrent file access system-wide and C<fd_locks> ensuring threads coordinate lock attempts, even across separate file instances. Lock failures (e.g., file already locked) return C<undef> with an error object (HTTP code C<423> for locked, C<504> for timeout).

=item * B<Auto-Removal>

The L</auto_remove> feature, used by L</tempfile> and L</tempdir> with C<cleanup>, tracks files in the C<files_to_remove> namespace of L<Module::Generic::Global>, storing a boolean (1) to indicate removal eligibility. This repository is thread-safe, protected by L<Module::Generic::Global>’s synchronisation (C<CORE::lock> for ithreads or C<APR::ThreadRWLock> for rare mod_perl non-threaded cases). In C<DESTROY>, the module checks the instance’s C<auto_remove> flag independently of the repository state, ensuring robust cleanup:

    my $temp = Module::Generic::File->tempfile( cleanup => 1 );
    $temp->auto_remove(1); # Thread-safe, removed in DESTROY

Files and directories are removed per-object in C<DESTROY>, eliminating the need for global cleanup at process exit.

=item * B<File Locking>

File locking combines system-level and Perl-level synchronisation for system-wide thread- and process-safe file access:

=over 4

=item - B<System-Level (C<flock>)>

L</lock> and L</unlock> use C<flock> to enforce exclusive (C<LOCK_EX>) or shared (C<LOCK_SH>) locks on file descriptors, ensuring safe concurrent access to file contents across all processes and threads. If the file is already locked, L</lock> returns C<undef> with an error (code 423). A C<timeout> option (e.g., C<timeout => 5>) triggers an error (code 504) if the lock isn’t acquired in time.

=item - B<Perl-Level (C<Module::Generic::Global>)>

The C<fd_locks> namespace tracks lock state, storing metadata (lock flags, thread ID, timestamp), protected by L<Module::Generic::Global>’s C<lock> method. This ensures thread-safe coordination within a process, preventing redundant C<flock> calls and maintaining consistent lock state across threads, even with separate file instances:

    my $file = Module::Generic::File->new( "shared.txt" );
    my $fh = $file->open( '>>', { lock => 1, exclusive => 1, timeout => 5 });
    if( $fh )
    {
        $fh->write( "Process $$: Data\n" );
        $fh->close;
    }
    else
    {
        warn "Failed to lock: ", $file->error;
    }

=back

=item * B<Memory Mapping>

The L</mmap> method is designed for inter-process communication (e.g., with L<perlfunc/fork>) and is not thread-safe for shared mappings. Avoid using L</mmap> in threaded environments, as concurrent access to mapped memory can cause undefined behaviour. Use L</mmap> with processes instead:

    my $file = Module::Generic::File->tempfile( unlink => 1 );
    $file->mmap( my $var, 10240, '+<' );
    my $pid = fork();
    if( $pid == 0 )
    {
        $var = "Child data";
        exit;
    }
    waitpid( $pid, 0 );
    print $var; # Child data

See the L</mmap> method for detailed warnings.

=item * B<Tied Scalars>

When callbacks are set via L</callback> (e.g., for custom file operations), the scalar is tied to C<Module::Generic::Scalar::Tie>. Tied scalar operations are thread-safe, as they rely on L<Module::Generic::Global>’s synchronisation. However, callbacks themselves are not inherently thread-safe. If a callback accesses shared resources, you must implement additional synchronisation (e.g., using L<perlfunc/lock> or L<Thread::Semaphore>).

=item * B<Process Safety>

File operations (e.g., L</open>, L</write>, L</delete>) are safe across processes, relying on system-level file descriptors and L<perlfunc/flock> for coordination. Use L</lock> to ensure safe access to shared files:

    my $file = Module::Generic::File->new( "shared.txt" );
    my $fh = $file->open( '>>', { lock => 1, exclusive => 1 });
    $fh->write( "Process $$: Data\n" );
    $fh->close;

=item * B<mod_perl Considerations>

=over 4

=item - B<Prefork MPM>

File operations are per-process, with C<files_to_remove> and C<fd_locks> isolated by process ID. System-level L<perlfunc/flock> ensures safe file access across processes.

=item - B<Threaded MPMs (Worker/Event)>

Shared repositories are protected by L<Module::Generic::Global>’s synchronisation (typically L<perlfunc/lock>, or L<APR::ThreadRWLock> in rare non-threaded Perl cases), and L<perlfunc/flock> ensures file-level safety. Users should call C<< Module::Generic::Global->cleanup_register >> in mod_perl handlers to clear repositories after requests, preventing memory leaks.

=item - B<Thread-Unsafe Functions>

Avoid Perl functions like L<perlfunc/localtime>, L<perlfunc/readdir>, L<perlfunc/srand>, or operations like L<perlfunc/chdir>, L<perlfunc/umask>, L<perlfunc/chroot> in threaded MPMs, as they may affect all threads. Consult L<perlthrtut|http://perldoc.perl.org/perlthrtut.html> and L<mod_perl documentation|https://perl.apache.org/docs/2.0/user/coding/coding.html#Thread_environment_Issues> for details.

=back

=item * B<Cleanup>

Temporary files and directories (via L</tempfile>, L</tempdir>) are cleaned up thread-safely using the C<files_to_remove> namespace. Ensure C<cleanup> or L</auto_remove> is enabled for automatic removal:

    my $temp = Module::Generic::File->tempfile( cleanup => 1 );
    $temp->mkpath; # Auto-removed in DESTROY

=back

For debugging file operations in threaded or multi-process environments, use:

    ipcs -m  # List shared memory segments (if mmap used)
    ipcs -s  # List semaphores (if locking used)
    ls -l /proc/$$/fd  # List open file descriptors

Note that the actual commands vary based on your Operating System.

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 SEE ALSO

L<Module::Generic::Finfo>, L<Module::Generic>, L<Module::Generic::Exception>, L<Module::Generic::Number>, L<Module::Generic::Scalar>, L<Module::Generic::Array>, L<Module::Generic::Null>, L<Module::Generic::Boolean>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2021-2024 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated
files under the same terms as Perl itself.

=cut
