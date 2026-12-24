#!/usr/bin/perl
BEGIN
{
    use strict;
    use warnings;
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Test::More;
    use Config;
    use Fcntl qw( :mode );
    use File::Spec ();
    use File::Temp ();
    use IO::Dir ();
    use POSIX ();
    use Time::HiRes ();
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

BEGIN
{
    use_ok( 'Module::Generic::File', 'file' ) or BAIL_OUT( "Cannot load Module::Generic::File" );
};

use strict;
use warnings;
no warnings 'Module::Generic';

my $is_win = ( $^O =~ /^(?:MSWin32|cygwin|msys)$/ ) ? 1 : 0;
my $has_fork = ( $Config{d_fork} && !$is_win );

# NOTE: Copy and move
subtest 'Copy and move' => sub
{
    my $d = workdir();
    my( $a, $b, $c ) = map( path( $d, $_ ), qw( a b c ) );
    # Larger than one read, not a multiple of the buffer size.
    my $data = join( '', map( chr( $_ % 256 ), 1..2500001 ) );
    spew( $a, $data );
    my $new = file( $a )->copy( $b );
    isa_ok( $new, 'Module::Generic::File', 'copy() returned value' );
    is( "$new", $b, 'new file path' );
    ok( slurp( $b ) eq $data, 'content is identical' );
    $new = $new->move( $c );
    is( "$new", $c, 'moved file path' );
    ok( slurp( $c ) eq $data, 'content is identical after move' );
    is( list( $d ), 'a,c', 'no temporary file left behind' );

    my $empty = spew( path( $d, 'empty' ), '' );
    ok( file( $empty )->copy( path( $d, 'empty2' ) ), 'copy an empty file' );
    is( -s( path( $d, 'empty2' ) ), 0, 'empty file' );
};

# NOTE: Overwrite
subtest 'Overwrite' => sub
{
    foreach my $what ( qw( copy move ) )
    {
        my $d = workdir();
        my $a = spew( path( $d, 'a' ), 'new' );
        my $b = spew( path( $d, 'b' ), 'old' );
        my $sub = path( $d, 'sub' );
        mkdir( $sub );
        spew( path( $sub, 'a' ), 'old' );
        my $f = file( $a );
        ok( !$f->$what( $b ), "$what refuses to overwrite by default" );
        like( $f->error, qr/overwrite/, 'error message' );
        is( slurp( $b ), 'old', 'target is unchanged' );
        ok( !$f->$what( $sub ), "$what refuses to overwrite a file inside the target directory" );
        is( slurp( path( $sub, 'a' ) ), 'old', 'file in target directory is unchanged' );
        my $new = $f->$what( $sub, overwrite => 1 );
        is( "$new", path( $sub, 'a' ), 'new file path in target directory' );
        is( slurp( path( $sub, 'a' ) ), 'new', "$what with overwrite" );
        is( list( $sub ), 'a', 'no temporary file left behind' );
    }
};

# NOTE: Relative destination
subtest 'Relative destination' => sub
{
    my $d = workdir();
    my( $src, $cwd ) = map( path( $d, $_ ), qw( src cwd ) );
    mkdir( $_ ) for( $src, $cwd );
    spew( path( $src, 'a' ), 'A' );
    my $prev = Cwd::getcwd();
    chdir( $cwd );
    my $f = file( path( $src, 'a' ) );
    my $new = $f->copy( 'b' );
    my $bad = $f->copy( 'missing/' );
    chdir( $prev );
    ok( -e( path( $cwd, 'b' ) ), 'file created in the current directory' );
    ok( ( $new && $new->exists ), 'returned object represents the file created' );
    ok( !$bad, 'a trailing separator requires an existing directory' );
    is( list( $cwd ), 'b', 'nothing else created' );
};

# NOTE: Directories
subtest 'Directories' => sub
{
    my $d = workdir();
    my( $x, $y, $z ) = map( path( $d, $_ ), qw( x y z ) );
    mkdir( $x );
    spew( path( $x, 'f' ), 'F' );
    my $f = file( $x );
    ok( !$f->copy( $y ), 'copying a directory is not supported' );
    ok( !-e( $y ), 'and it leaves nothing behind' );
    my $new = $f->move( $y );
    is( "$new", $y, 'path of a directory moved to a new name' );
    mkdir( $z );
    $new = $new->move( $z );
    is( "$new", path( $z, 'y' ), 'path of a directory moved into another' );
    is( slurp( path( $z, 'y', 'f' ) ), 'F', 'content is there' );
};

# NOTE: Permissions
subtest 'Permissions' => sub
{
    plan( skip_all => 'Unix permissions required' ) if( $is_win );
    my $umask = umask( 022 );
    my $d = workdir();
    my $a = spew( path( $d, 'a' ), 'new', 0755 );
    my $b = spew( path( $d, 'b' ), 'old', 0600 );
    file( $a )->copy( $b, overwrite => 1 );
    is( slurp( $b ), 'new', 'content replaced' );
    is( mode( $b ), '0600', 'copy retains the permissions of the file replaced' );
    file( $a )->copy( path( $d, 'c' ) );
    is( mode( path( $d, 'c' ) ), '0644', 'copy applies the umask to a new file' );
    umask( 077 );
    file( $a )->copy( path( $d, 'e' ) );
    is( mode( path( $d, 'e' ) ), '0600', 'copy applies a restrictive umask to a new file' );
    umask( $umask );
};

# NOTE: Links
subtest 'Links' => sub
{
    my $d = workdir();
    my( $a, $real, $l, $dangling, $h ) = map( path( $d, $_ ), qw( a real l dangling h ) );
    plan( skip_all => 'Symbolic links required' ) if( $is_win || !eval{ symlink( $real, $l ) } );
    spew( $a, 'new' );
    spew( $real, 'old' );
    symlink( path( $d, 'nope' ), $dangling );
    my $f = file( $a );
    ok( !$f->copy( $dangling ), 'does not write through a dangling symbolic link' );
    ok( !-e( path( $d, 'nope' ) ), 'target of the dangling symbolic link is not created' );
    ok( !$f->move( $dangling ), 'does not replace a dangling symbolic link' );
    ok( $f->copy( $l, overwrite => 1 ), 'copy to a symbolic link' );
    ok( -l( $l ), 'copy retains the link' );
    is( slurp( $real ), 'new', 'copy updates the file linked' );
    spew( $real, 'old' );
    ok( $f->move( $l, overwrite => 1 ), 'move to a symbolic link' );
    ok( !-l( $l ), 'move replaces the link' );
    is( slurp( $real ), 'old', 'move leaves the file linked untouched' );
    SKIP:
    {
        skip( 'hard links not supported', 2 ) if( !eval{ link( $real, $h ) } );
        ok( !file( $real )->copy( $h, overwrite => 1 ), 'a file cannot be copied onto itself' );
        is( slurp( $real ), 'old', 'content is preserved' );
    };
};

# NOTE: File handles
subtest 'File handles' => sub
{
    my $d = workdir();
    my $a = spew( path( $d, 'a' ), 'data' );
    my $g = path( $d, 'g' );
    my $f = file( $a );
    open( my $fh, '>', $g ) || die( $! );
    print( $fh 'before,' );
    ok( $f->copy( $fh, overwrite => 1 ), 'copy to a file handle' );
    print( $fh ',after' );
    close( $fh );
    is( slurp( $g ), 'before,data,after', 'data is written in the right order' );
    open( $fh, '>', $g ) || die( $! );
    ok( $f->move( $fh, overwrite => 1 ), 'move to a file handle' );
    close( $fh );
    is( slurp( $g ), 'data', 'content moved to the file handle' );
    is( list( $d ), 'g', 'the source is gone, and nothing else was created' );
    spew( $a, 'data' );
    open( $fh, '>:utf8', $g ) || die( $! );
    ok( !$f->copy( $fh, overwrite => 1 ), 'a file handle with a utf8 layer is an error, and not an exception' );
    close( $fh );
    ok( $f->copy( IO::Dir->new( $d ), overwrite => 1 ) ? 0 : 1, 'copy to its own directory using a directory handle' );
    is( slurp( $a ), 'data', 'source untouched' );
};

# NOTE: Special files
subtest 'Special files' => sub
{
    plan( skip_all => 'fork and mkfifo required' ) if( !$has_fork );
    my $d = workdir();
    my $p = path( $d, 'pipe' );
    my $g = path( $d, 'g' );
    my $a = spew( path( $d, 'a' ), 'data' );
    POSIX::mkfifo( $p, 0600 ) || plan( skip_all => "mkfifo: $!" );
    my $pid = fork();
    if( !$pid )
    {
        spew( $g, slurp( $p ) );
        POSIX::_exit(0);
    }
    ok( file( $a )->copy( $p, overwrite => 1 ), 'copy to a named pipe' );
    waitpid( $pid, 0 );
    ok( -p( $p ), 'the named pipe has not been replaced by a regular file' );
    is( slurp( $g ), 'data', 'data went through' );
};

# NOTE: Move across file systems
subtest 'Move across file systems' => sub
{
    my $d = workdir();
    my $o = other_fs( $d );
    plan( skip_all => 'No other writable file system found' ) if( !defined( $o ) );
    my $a = spew( path( $d, 'a' ), 'secret', 0600 );
    utime( 1000000000, 1000000000, $a );
    my $new = file( $a )->move( path( $o, 'b' ) );
    is( "$new", path( $o, 'b' ), 'new path' );
    is( slurp( "$new" ), 'secret', 'content' );
    is( mode( "$new" ), '0600', 'permissions are retained' );
    is( ( stat( "$new" ) )[9], 1000000000, 'modification time is retained' );
    ok( !-e( $a ), 'source is gone' );
    spew( $a, 'other' );
    ok( !file( $a )->move( path( $o, 'b' ) ), 'does not overwrite by default' );
    is( slurp( path( $o, 'b' ) ), 'secret', 'target is unchanged' );
    ok( -e( $a ), 'source is still there' );
    symlink( 'a', path( $d, 'l' ) );
    ok( file( path( $d, 'l' ) )->move( path( $o, 'l' ) ), 'move a symbolic link' );
    is( readlink( path( $o, 'l' ) ), 'a', 'it is still a symbolic link' );
    mkdir( path( $d, 'x' ) );
    ok( !file( path( $d, 'x' ) )->move( path( $o, 'x' ) ), 'moving a directory to another file system is not supported' );
    ok( -d( path( $d, 'x' ) ), 'and the directory is still there' );
    is( list( $o ), 'b,l', 'no temporary file left behind' );
};

# NOTE: Failure leaves the target untouched
subtest 'Failure leaves the target untouched' => sub
{
    plan( skip_all => 'fork and alarm required' ) if( !$has_fork );
    my $d = workdir();
    my $p = path( $d, 'pipe' );
    my $b = spew( path( $d, 'b' ), 'old' );
    POSIX::mkfifo( $p, 0600 ) || plan( skip_all => "mkfifo: $!" );
    # Write some data then hang so the copy is interrupted mid-way.
    my $pid = fork();
    if( !$pid )
    {
        open( my $fh, '>', $p );
        syswrite( $fh, 'partial' );
        sleep(30);
        POSIX::_exit(0);
    }
    my $f = file( $p );
    local $@;
    eval
    {
        local $SIG{ALRM} = sub{ die( "timeout\n" ) };
        alarm(1);
        $f->copy( $b, overwrite => 1 );
        alarm(0);
    };
    is( $@, "timeout\n", 'exception from a signal handler is propagated' );
    kill( KILL => $pid );
    waitpid( $pid, 0 );
    is( slurp( $b ), 'old', 'target is unchanged' );
    is( list( $d ), 'b,pipe', 'temporary file removed' );

    SKIP:
    {
        skip( 'cannot test permissions as root', 3 ) if( !$> );
        my $sub = path( $d, 'sub' );
        mkdir( $sub );
        my $t = spew( path( $sub, 't' ), 'old' );
        chmod( 0500, $sub );
        my $src = file( spew( path( $d, 'src' ), 'new' ) );
        ok( !$src->copy( $t, overwrite => 1 ), 'fails if the target directory is not writable' );
        like( $src->error, qr/temporary file/, 'error message' );
        is( slurp( $t ), 'old', 'target is unchanged' );
        chmod( 0700, $sub );
    };
};

# NOTE: Concurrent readers
subtest 'Concurrent readers' => sub
{
    plan( skip_all => 'fork required' ) if( !$has_fork );
    my $d = workdir();
    my $size = 1500000;
    my $a = spew( path( $d, 'a' ), 'a' x $size );
    my $b = spew( path( $d, 'b' ), 'b' x $size );
    my $t = spew( path( $d, 't' ), 'a' x $size );
    my $pid = fork();
    if( !$pid )
    {
        my( $fa, $fb ) = ( file( $a ), file( $b ) );
        for( 1..50 )
        {
            $_->copy( $t, overwrite => 1 ) || POSIX::_exit(1) for( $fb, $fa );
        }
        POSIX::_exit(0);
    }
    my( $reads, $bad ) = ( 0, 0 );
    while( waitpid( $pid, POSIX::WNOHANG() ) == 0 )
    {
        my $data = slurp( $t );
        $reads++;
        $bad++ unless( length( $data ) == $size && $data =~ /\A(?:a+|b+)\z/ );
    }
    is( $?, 0, 'all copies succeeded' );
    ok( $reads, "$reads reads" );
    is( $bad, 0, 'the target was never seen incomplete' );
};

# NOTE: Concurrent writers without overwrite
subtest 'Concurrent writers without overwrite' => sub
{
    plan( skip_all => 'fork required' ) if( !$has_fork );
    foreach my $what ( qw( copy move ) )
    {
        my $wrong = 0;
        for my $round ( 1..15 )
        {
            my $d = workdir();
            my $t = path( $d, 't' );
            my %pids;
            my $start = Time::HiRes::time() + 0.05;
            for my $n ( 1..6 )
            {
                my $pid = fork();
                if( !$pid )
                {
                    my $f = file( spew( path( $d, "src$n" ), "content $n" ) );
                    Time::HiRes::sleep( 0.0005 ) while( Time::HiRes::time() < $start );
                    POSIX::_exit( $f->$what( $t ) ? 0 : 1 );
                }
                $pids{ $pid } = $n;
            }
            my @winners;
            foreach my $pid ( keys( %pids ) )
            {
                waitpid( $pid, 0 );
                push( @winners, $pids{ $pid } ) if( $? == 0 );
            }
            $wrong++ unless( scalar( @winners ) == 1 && slurp( $t ) eq "content $winners[0]" );
        }
        is( $wrong, 0, "$what: exactly one process wins, and its content is not overwritten" );
    }
};

sub list
{
    opendir( my $dh, $_[0] ) || die( $! );
    return( join( ',', sort( grep{ !/^\.\.?$/ } readdir( $dh ) ) ) );
}

sub mode { return( sprintf( '%04o', ( stat( $_[0] ) )[2] & 07777 ) ); }

# Temporary directory on a different file system than $dir, or undef.
sub other_fs
{
    my $dir = shift( @_ );
    foreach my $try ( '/dev/shm', '/run/shm', "/run/user/$<" )
    {
        next unless( -d( $try ) && -w( _ ) && ( stat( $try ) )[0] != ( stat( $dir ) )[0] );
        return( File::Temp::tempdir( DIR => $try, CLEANUP => 1 ) );
    }
    return;
}

sub path { return( File::Spec->catfile( @_ ) ); }

sub slurp
{
    my $f = shift( @_ );
    open( my $fh, '<:raw', $f ) || return( "Unable to open $f: $!" );
    my $data = do{ local $/; <$fh> };
    close( $fh );
    return( $data // '' );
}

sub spew
{
    my( $f, $data, $mode ) = @_;
    open( my $fh, '>:raw', $f ) || die( "Unable to open $f in write mode: $!" );
    print( $fh $data ) || die( $! );
    close( $fh ) || die( $! );
    chmod( $mode, $f ) if( defined( $mode ) );
    return( $f );
}

sub workdir { return( File::Temp::tempdir( CLEANUP => 1 ) ); }

done_testing();

__END__
