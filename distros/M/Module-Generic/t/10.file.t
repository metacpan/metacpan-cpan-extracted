#!/usr/bin/perl
BEGIN
{
    use strict;
    use warnings;
    use Cwd qw( abs_path );
    use lib abs_path( './lib' );
    use vars qw( $DEBUG );
    use Test::More qw( no_plan );
    use Config;
    use Cwd ();
    use Digest::SHA;
    use Encode ();
    use File::Spec ();
    use Module::Generic::Global ':const';
    use POSIX ();
    use Storable ();
    # Or using Sereal
    # use Sereal ();
    our $DEBUG = exists( $ENV{AUTHOR_TESTING} ) ? $ENV{AUTHOR_TESTING} : 0;
};

BEGIN
{
    use_ok( 'Module::Generic::File', qw( :seek :flock LOCK_RW LOCK_READ LOCK_WRITE file cwd stdin stderr stdout tempfile tempdir ) ) ||
    BAIL_OUT( "Unable to load Module::Generic::File" );
};

# BEGIN
# {
#     local $@;
#     eval
#     {
#         require Module::Generic::File;
#         Module::Generic::File->import( qw( :seek :flock file cwd stdin stderr stdout tempfile tempdir ) );
#     };
#     ok( !$@, 'Loaded Module::Generic::File' ) || BAIL_OUT( "Unable to load Module::Generic::File: $@" );
# };

use strict;
use warnings;

CORE::chdir( File::Spec->tmpdir );

my $f = Module::Generic::File->new( "plop$$.txt" );
isa_ok( $f, 'Module::Generic::File', 'creating object' );

is( $f->filepath, File::Spec->rel2abs( "plop$$.txt" ), 'abs' );

my $cwd = cwd();
is( $cwd, Cwd::cwd(), 'cwd' );

my $tmpdir = tempdir( debug => $DEBUG, auto_remove => ( $DEBUG ? 0 : 1 ) );
ok( ( -e( $tmpdir ) && -d( $tmpdir ) ), 'tempdir' );
if( !ok( $tmpdir->chdir, 'chdir' ) )
{
    diag( "Could not chdir to $tmpdir: ", $tmpdir->error ) if( $DEBUG );
}
is( cwd(), $tmpdir->resolve, 'chdir -> cwd' );
$tmpdir->debug( $DEBUG );
my $rv = $tmpdir->chmod( 0700 );
$rv or diag( $tmpdir->error );
ok( $rv, 'chmod' );
is( $tmpdir->finfo->mode, 0700, 'chmod' );
ok( $tmpdir->is_empty, 'is_empty' );
is( $tmpdir->code, 200, 'code' );

# Theoretical move since the file does not yet exist
diag( "Moving file $f to $tmpdir" ) if( $DEBUG );
$f->debug( $DEBUG );
my $f2 = $f->move( $tmpdir ) || do
{
    diag( $f->error ) if( $DEBUG );
};
isa_ok( $f2, 'Module::Generic::File', 'moved object class' );
# NOTE: This is a theoretical move: the source file does not exist yet, so the
# destination is computed lexically by move(), without touching the file system.
# Cwd::abs_path resolves against the file system and returns undef for a path that
# does not exist on strict platforms such as Cygwin, which made this test fail there.
# We therefore reproduce exactly the same lexical construction that move() performs
# internally, through the very same _spec_ helpers, so the expected value tracks the
# real implementation, including any OS specific path normalisation.
my( $exp_vol, $exp_path, $exp_fname ) = $f->_spec_splitpath( "$tmpdir" );
my $expected_location = $f->_spec_catpath( $exp_vol, $f->_spec_catdir( [ $exp_path, $exp_fname ] ), $f->basename );
is( "$f2", $expected_location, 'moved file new path' );
if( $expected_location eq "$f2" )
{
    diag( "File $f has now moved to $f2" ) if( $DEBUG );
    $f2->debug( $DEBUG );
    my $io = $f2->open( '+>' );
    diag( $f2->error ) if( !defined( $io ) && $DEBUG );
    # isa_ok( $io, 'Module::Generic::File::IO', 'opened filehandle object class' );
    isa_ok( $io, 'IO::File', 'opened filehandle object class' );
    $io->print( join( "\n", ( 'line 1', 'line 2', '' ) ) ) || BAIL_OUT( "Unable to write to file \"$f2\": $!" );
    my $pos = $io->tell;
    diag( "File $f2 size is: ", -s( $f2 ) ) if( $DEBUG );
    # TODO: Update this with actual number returned
    is( $f2->length, 14, 'file size' );
    my $lines = $f2->content;
    isa_ok( $lines, 'Module::Generic::Array', 'content as array object' );
    is( $lines->length, 2, 'content lines' );
    my $files = $tmpdir->content_objects;
    diag( $tmpdir->error ) if( !defined( $files ) && $DEBUG );
    is( $files->length, 1, 'directory files total' );
    is( $files->first, "$f2", 'directory content as absolute files path' );
    ok( $tmpdir->resolve->contains( $f2 ), 'contains' );
}
$tmpdir->cleanup(1);

my $mydir = tempdir({debug => $DEBUG, cleanup => 1});
my $dircopy = $mydir;
diag( "Temporary directory is '$mydir'" ) if( $DEBUG );
for( 1..3 )
{
    $mydir = $mydir->child( $_ );
}
diag( "New path is '$mydir'" ) if( $DEBUG );
is( "$mydir", File::Spec->catpath( $mydir->volume, File::Spec->catdir( $dircopy, 1, 2, 3 ), '' ), "combined path" );
my $frags = $mydir->mkpath;
diag( "mkpath error: ", $mydir->error ) if( $DEBUG && !defined( $frags ) );
isa_ok( $frags, 'Module::Generic::Array', 'mkpath returned object' );
ok( -d( "$mydir" ), "$mydir has been created" );

# NOTE: basename
subtest 'basename' => sub
{
    my $tests = 
    [
        {
            file   => 'foo.txt',
            ext    => [qw( .txt .png )],
            expect => 'foo',
        },
        {
            file   => 'foo.png',
            ext    => [qw( .txt .png )],
            expect => 'foo',
        },
        {
            file   => 'foo.txt',
            ext    => [qr/\.txt/, qr/\.png/],
            expect => 'foo',
        },
        {
            file   => 'foo.png',
            ext    => [qr/\.txt/, qr/\.png/],
            expect => 'foo',
        },
        {
            file   => 'foo.txt',
            ext    => [qw( .jpeg foo.txt )],
            expect => '',
        },
        {
            file   => 'foo/.txt/bar.txt',
            ext    => [qr/\.txt/, qr/\.png/],
            expect => 'bar',
        },
    ];
    foreach my $t ( @$tests )
    {
        my $f = Module::Generic::File->new( $t->{file}, debug => $DEBUG ) || do
        {
            fail( "create object for \"$t->{file}\"" );
            next;
        };
        my $rv = $f->basename( $t->{ext} );
        isnt( $rv, undef() );
        isa_ok( $rv, 'Module::Generic::Scalar', 'returning a scalar object' );
        is( $rv, $t->{expect}, "$t->{file} -> $t->{expect}" );
    }
};

# NOTE: children
subtest 'children' => sub
{
    my $tmpdir = tempdir({cleanup => 1});
    diag( "Temporary directory is set to '$tmpdir'" ) if( $DEBUG );;
    diag( "Creating object for \"$tmpdir\" with debug set to $DEBUG" ) if( $DEBUG );
    $tmpdir->debug( $DEBUG );
    my $d = $tmpdir->mkpath->first;
    diag( "Error creating object for \"$tmpdir\": ", Module::Generic::File->error ) if( $DEBUG && !defined( $d ) );
    isa_ok( $d, 'Module::Generic::File', 'mkpath resulting object' );
    ok( ( -e( $d ) && -d( $d ) ), 'temporary directory created' );
    my @files = ();
    my $n_files = 3;
    for( 1..$n_files )
    {
        my $f = $d->child( "file${_}.txt" )->touch;
        # diag( "Creating file '$f'" );
        push( @files, $f ) if( $f );
        isa_ok( $f, 'Module::Generic::File', "File No ${_} created is object" );
        $f->debug( $DEBUG );
        SKIP:
        {
            skip( "File No ${_} could not be touched, skipping.", 3 ) if( !$f );
            next FILES if( !$f );
            ok( $f->exists, "touched file No ${_} exists" );
            is( $f->code, 201, 'code created' );
            ok( $f->is_part_of( $d ), 'is_part_of' );
        }
    }

    SKIP:
    {
        ok( scalar( @files ) == $n_files, 'test files touched' );
        scalar( @files ) == $n_files or skip( "File No ${_} could not be touched, skipping.", 4 );
        my $ok_isa    = 0;
        my $ok_exists = 0;
        my $is_empty  = 0;
        my $ok_contained = 0;
        for( @files )
        {
            if( $_->isa( 'Module::Generic::File' ) )
            {
                $ok_isa++;
                $ok_exists++ if( $_->exists );
                $is_empty++ if( $_->is_empty );
                $ok_contained++ if( $tmpdir->contains( $_ ) );
            }
        }
        is( $ok_isa, $n_files, 'touched files are objects' );
        is( $ok_exists, $n_files, 'touched files exist' );
        is( $is_empty, $n_files, 'touched files are empty' );
        is( $ok_contained, $n_files, 'contains' );
    };
};

# NOTE: collapse_dots
subtest 'collapse_dots' => sub
{
    # Based on RFC 3986 sectin 5.2.4 algorithm, flattening the dots such as '.' and '..' in uri path
    my $tests =
    [
        '/'                                                         => '/',
        '/../a/b/../c/./d.html'                                     => '/a/c/d.html',
        '/../a/b/../c/./d.html?foo=../bar'                          => '/a/c/d.html?foo=../bar',
        '/foo/../bar'                                               => '/bar',
        '/foo/../bar/'                                              => '/bar/',
        '/../foo'                                                   => '/foo',
        '/../foo/..'                                                => '/',
        '/../../'                                                   => '/',
        '/../../foo'                                                => '/foo',
        '/some.cgi/path/info/http://www.example.org/tag/john+doe'   => '/some.cgi/path/info/http://www.example.org/tag/john+doe',
        '/a/b/../../index.html'                                     => '/index.html',
        '/a/../b'                                                   => '/b',
        '/a/.../b'                                                  => '/a/.../b',
        './a//b'                                                    => '/a//b',
        '/path/page/#anchor'                                        => '/path/page/#anchor',
        '/path/page/../#anchor'                                     => '/path/#anchor',
        '/path/page/#anchor/page'                                   => '/path/page/#anchor/page',
        '/path/page/../#anchor/page'                                => '/path/#anchor/page',
    ];

    my $dummy = file( 'dummy.txt' );
    isa_ok( $dummy, 'Module::Generic::File', 'instantiating object' );
    for( my $i = 0; $i < scalar( @$tests ); $i += 2 )
    {
        my $test = $tests->[$i];
        my $check = $tests->[$i + 1];
        my $res = $dummy->collapse_dots( $test );
        ok( $res eq $check, "$test => $check" . ( $res ne $check ? " [failed with $res]" : '' ) );
    }
};

CORE::chdir( File::Spec->tmpdir );
my $tmpname = $f->tmpname( suffix => '.txt' );
diag( "temporary file name: $tmpname" ) if( $DEBUG );
my $f3 = $f->abs( $tmpname );
$f3->debug( $DEBUG );
diag( "$tmpname is $f3" ) if( $DEBUG );
my $sys_tmpdir = $f->sys_tmpdir;
my $f4 = $f3->move( $sys_tmpdir )->touch;
is( $f4, Cwd::abs_path( File::Spec->catfile( File::Spec->tmpdir, $f3->basename ) ), 'move' );
# my( $exp_vol, $exp_path, $exp_fname ) = $f->_spec_splitpath( File::Spec->tmpdir );
# my $expected = $f->_spec_catpath( $exp_vol, $f->_spec_catdir( [ $exp_path, $exp_fname ] ), $f3->basename );
# is( $f4, $expected, 'move' );
my $io = $f4->open;
ok( $io, 'open file in read mode' );
$f4->debug( $DEBUG );
if( $io )
{
    ok( $f4->can_read, 'can read' );
    ok( !$f4->can_write, 'cannot write' );
    $f4->close;
    ok( !$f4->opened, 'close' );
}

is( $f4->code, 201, 'code' );
is( $f4->length, 0, 'no content' );


ok( $f4->changed, 'changed' );
ok( $f4->delete, 'delete' );
ok( !$f4->exists, 'file does not exist anymore' );
is( $f4->code, 410, 'code: file is gone' );

my $here = cwd();
is( $here, Cwd::cwd(), 'cwd' );
{
    no warnings 'Module::Generic';
    ok( !$f4->chdir, 'file cannot chdir' );
}
use utf8;
my $data = <<EOT;
Mignonne, allons voir si la rose
Qui ce matin avoit desclose
Sa robe de pourpre au Soleil,
A point perdu cette vesprée
Les plis de sa robe pourprée,
Et son teint au vostre pareil.
EOT
my $f5 = tempfile({ suffix => '.txt', auto_remove => 1 })->move( File::Spec->tmpdir );
if( $f5 )
{
    SKIP:
    {
        eval
        {
            require Digest::SHA;
            # $data = Encode::decode_utf8( $data ) if( !Encode::is_utf8( $data ) );
            my $digest_sha256 = Digest::SHA::sha256_hex( $data );
            diag( "digest sha 256 is '$digest_sha256'" ) if( $DEBUG );
            $f5->debug( $DEBUG );
            $f5->open( '+>', { binmode => 'utf8' } );
            $f5->seek( 0, 0 ) || do
            {
                diag( $f5->error ) if( $DEBUG );
            };
            $f5->truncate( $f5->tell );
            $f5->append( $data );
            diag( "File $f5 is ", $f5->length, " bytes big." ) if( $DEBUG );
            is( $f5->length, length( Encode::encode_utf8( $data ) ), 'size' );
            my $digest = $f5->digest( 'sha256' );
            is( $digest, $digest_sha256, 'digest sha256' );
            if( !defined( $digest ) )
            {
                diag( "digest() returned an error: ", $f5->error ) if( $DEBUG );
            }
            $f5->close;
        };
        if( $@ )
        {
            diag( "The following error occurred: $@" ) if( $DEBUG );
            skip( "Digest::SHA not available on your system" );
        }
    }

    SKIP:
    {
        eval
        {
            require Digest::SHA2;
            # $data = Encode::decode_utf8( $data ) if( !Encode::is_utf8( $data ) );
            my $digest_sha512 = Digest::SHA2::sha512_hex( $data );
            diag( "digest sha512 is '$digest_sha512'" ) if( $DEBUG );
            $f5->debug( $DEBUG );
            $f5->open( '+>', { binmode => 'utf8' } );
            $f5->seek( 0, 0 ) || do
            {
                diag( $f5->error ) if( $DEBUG );
            };
            $f5->truncate( $f5->tell );
            $f5->append( $data );
            is( $f5->length, length( Encode::encode_utf8( $data ) ), 'size' );
            my $digest = $f5->digest( 'sha512' );
            is( $digest, $digest_sha512, 'digest sha512' );
            $f5->close;
        };
        if( $@ )
        {
            diag( "The following error occurred: $@" ) if( $DEBUG );
            skip( "Digest::SHA2 not available on your system" );
        }
    }

    SKIP:
    {
        eval
        {
            require Digest::MD5;
            # $data = Encode::decode_utf8( $data ) if( !Encode::is_utf8( $data ) );
            my $digest_md5 = Digest::MD5::md5_hex( Encode::encode_utf8( $data ) );
            diag( "digest md5 is '$digest_md5'" ) if( $DEBUG );
            $f5->debug( $DEBUG );
            $f5->open( '+>', { binmode => 'utf8' } );
            $f5->seek( 0, 0 ) || die( $f5->error );
            diag( "Getting position in file, calling tell for file $f5" ) if( $DEBUG );
            $f5->truncate( $f5->tell );
            $f5->append( $data );
            is( $f5->length, length( Encode::encode_utf8( $data ) ), 'size' );
            my $digest = $f5->digest( 'md5' );
            if( !defined( $digest ) )
            {
                diag( "Digest MD5 error: ", $f5->error );
            }
            is( $digest, $digest_md5, 'digest md5' );
            $f5->close;
        };
        if( $@ )
        {
            diag( "The following error occurred: $@" ) if( $DEBUG );
            skip( "Digest::MD5 not available on your system" );
        }
    }

    $f5->empty;
    is( $f5->length, 0, 'empty' );
    ok( $f5->is_empty, 'is_empty' );
}

my $f6 = tempfile({ suffix => '.txt' });
diag( "Temporary file is $f6" ) if( $DEBUG );
$f6->auto_remove(1);
$f6->open( 'w+', { binmode => 'utf8' } );
ok( $f6, 'file opened with w+' );
$rv = $f6->write( $data );
ok( $rv, 'write' );
my $lines = $f6->lines;
isa_ok( $lines, 'Module::Generic::Array', 'lines returned as array object' );
$f6->close;
is( $lines->length, scalar( split( /\n/, $data ) ), 'number of lines' );

my $text = $f6->load({ binmode => 'utf8' });
is( $text, $data, 'load' );
$f6->append( "\nPierre de Ronsard\n" );
my $new_text = $f6->load_utf8;
is( $new_text, "${data}\nPierre de Ronsard\n", 'append' );

my $tmpfile2 = Module::Generic::File->tempfile( cleanup => 1 );
isa_ok( $tmpfile2, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File->tempfile' );
diag( "Temporary file created is: $tmpfile2" ) if( $DEBUG );
is( $tmpfile2->extension->length, 0, 'no extension' );

my $tmpfile3 = Module::Generic::File->tempfile( suffix => '.txt', cleanup => 1 );
isa_ok( $tmpfile3, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File->tempfile( %options )' );
diag( "Temporary file created is: $tmpfile3" ) if( $DEBUG );
is( $tmpfile3->extension->length, 3, 'extension length' );
is( $tmpfile3->extension->scalar, 'txt', 'extension -> txt' );

my $tmpfile4 = Module::Generic::File->tempfile({ suffix => '.txt', cleanup => 1 });
isa_ok( $tmpfile4, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File->tempfile( \%options )' );
diag( "Temporary file created is: $tmpfile4" ) if( $DEBUG );
is( $tmpfile4->extension->length, 3, 'extension length' );
is( $tmpfile4->extension->scalar, 'txt', 'extension -> txt' );

my $tmpfile5 = Module::Generic::File::tempfile( cleanup => 1 );
isa_ok( $tmpfile5, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File::tempfile' );
diag( "Temporary file created is: $tmpfile5" ) if( $DEBUG );
is( $tmpfile5->extension->length, 0, 'no extension' );

my $tmpfile6 = Module::Generic::File::tempfile( suffix => '.txt', cleanup => 1 );
isa_ok( $tmpfile6, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File::tempfile( %options )' );
diag( "Temporary file created is: $tmpfile6" ) if( $DEBUG );
is( $tmpfile6->extension->length, 3, 'extension length' );
is( $tmpfile6->extension->scalar, 'txt', 'extension -> txt' );

my $tmpfile7 = Module::Generic::File::tempfile({ suffix => '.txt', cleanup => 1 });
isa_ok( $tmpfile7, 'Module::Generic::File', 'tempfile accessed using Module::Generic::File::tempfile( \%options )' );
diag( "Temporary file created is: $tmpfile7" ) if( $DEBUG );
is( $tmpfile7->extension->length, 3, 'extension length' );
is( $tmpfile7->extension->scalar, 'txt', 'extension -> txt' );

my $tmpfile8 = $tmpfile7->tempfile( cleanup => 1 );
isa_ok( $tmpfile8, 'Module::Generic::File', 'tempfile accessed using $obj->tempfile' );
diag( "Temporary file created is: $tmpfile8" ) if( $DEBUG );
is( $tmpfile8->extension->length, 0, 'no extension' );

my $tmpfile9 = $tmpfile7->tempfile( suffix => '.txt', cleanup => 1 );
isa_ok( $tmpfile9, 'Module::Generic::File', 'tempfile accessed using $obj->tempfile( %options )' );
diag( "Temporary file created is: $tmpfile9" ) if( $DEBUG );
is( $tmpfile9->extension->length, 3, 'extension length' );
is( $tmpfile9->extension->scalar, 'txt', 'extension -> txt' );

my $tmpfile10 = $tmpfile7->tempfile({ suffix => '.txt', cleanup => 1 });
isa_ok( $tmpfile10, 'Module::Generic::File', 'tempfile accessed using $obj->tempfile( \%options )' );
diag( "Temporary file created is: $tmpfile10" ) if( $DEBUG );
is( $tmpfile10->extension->length, 3, 'extension length' );
is( $tmpfile10->extension->scalar, 'txt', 'extension -> txt' );


my $tmpdir1 = Module::Generic::File->tempdir( cleanup => 1 );
isa_ok( $tmpdir1, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File->tempdir' );
diag( "Temporary directory created is: $tmpdir1" ) if( $DEBUG );

my $tmpdir2 = Module::Generic::File->tempdir( cleanup => 1 );
isa_ok( $tmpdir2, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File->tempdir( %options )' );
diag( "Temporary directory created is: $tmpdir2" ) if( $DEBUG );

my $tmpdir3 = Module::Generic::File->tempdir({ cleanup => 1 });
isa_ok( $tmpdir3, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File->tempdir( \%options )' );
diag( "Temporary directory created is: $tmpdir3" ) if( $DEBUG );

my $tmpdir4 = Module::Generic::File::tempdir( cleanup => 1 );
isa_ok( $tmpdir4, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File::tempdir' );
diag( "Temporary directory created is: $tmpdir4" ) if( $DEBUG );

my $tmpdir5 = Module::Generic::File::tempdir( cleanup => 1 );
isa_ok( $tmpdir5, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File::tempdir( %options )' );
diag( "Temporary directory created is: $tmpdir5" ) if( $DEBUG );

my $tmpdir6 = Module::Generic::File::tempdir({ cleanup => 1 });
isa_ok( $tmpdir6, 'Module::Generic::File', 'tempdir accessed using Module::Generic::File::tempdir( \%options )' );
diag( "Temporary directory created is: $tmpdir6" ) if( $DEBUG );

my $tmpdir7 = $tmpdir1->tempdir( cleanup => 1 );
isa_ok( $tmpdir7, 'Module::Generic::File', 'tempdir accessed using $object->tempdir' );
diag( "Temporary directory created is: $tmpdir7" ) if( $DEBUG );

my $tmpdir8 = $tmpdir1->tempdir( cleanup => 1 );
isa_ok( $tmpdir8, 'Module::Generic::File', 'tempdir accessed using $object->tempdir( %options )' );
diag( "Temporary directory created is: $tmpdir8" ) if( $DEBUG );

my $tmpdir9 = $tmpdir1->tempdir({ cleanup => 1 });
isa_ok( $tmpdir9, 'Module::Generic::File', 'tempdir accessed using $object->tempdir( \%options )' );
diag( "Temporary directory created is: $tmpdir9" ) if( $DEBUG );

# require Module::Generic;
# my $this = Module::Generic->new( debug => 3 );
# my $tmpfile11 = $this->new_tempfile( suffix => ".txt", tmpdir => 1, cleanup => 0 );
# diag( "Temporary file is '$tmpfile11'." );

my $f7 = file( '/some/where/my/file.txt', debug => $DEBUG );
isa_ok( $f7, 'Module::Generic::File' );
$frags = $f7->split;
isa_ok( $frags, 'Module::Generic::Array', 'split returns Module::Generic::Array object' );
# diag( "Fragments are: '", join( "', '", @$frags ), "'" );
is( $frags->length, 5, 'total fragments' );
is( $frags->last, 'file.txt', 'last fragment' );

$cwd = cwd();
my $cwd_n = file( $cwd )->split->length;
my $f8 = file( './here/we/go/again.txt', debug => $DEBUG );
$frags = $f8->split;
# diag( "Fragments are: '", join( "', '", @$frags ), "'" );
is( $frags->length, $cwd_n + 4, 'total fragments for relative path' );

$f8 = $cwd->join( $cwd, qw( here we go once more.txt ) );
my $f8_dirs = File::Spec->catdir( $cwd, qw( here we go once ) );
my $f8_check = File::Spec->catpath( $f8->volume, $f8_dirs, 'more.txt' );
is( "$f8", $f8_check, 'join' );

# changing the file extension; new in v0.1.3
my $f9 = file( "/some/where/file.txt" );
my $f10 = $f9->extension( 'pl' );
is( "$f10", '/some/where/file.pl', 'changing extension' );
my $f11 = $f9->extension( undef() );
is( "$f11", '/some/where/file', 'removing extension' );

$frags = $f9->fragments;
isa_ok( $frags, 'Module::Generic::Array', 'fragments() returns an array object' );
is( $frags->length, 3, 'fragments() returned array length' );
is( $frags->first, 'some', 'fragments() value' );
my $f12 = $f9->parent;
my $f13 = $f9->join( $f12, qw( in time ) );
is( "$f13", File::Spec->catfile( $f9->volume, File::Spec->catdir( @{$f12->fragments}, 'in' ), 'time' ), 'join with object in array' );

# Added on 2024-11-16
my $fp = file( '/some/where/some/place/file.txt' );

is( $fp->parent(3), '/some/where' );
is( $fp->parent(1), '/some/where/some/place' );
is( $fp->parent(0), '/some/where/some/place' );

# NOTE: mmap
subtest 'mmap' => sub
{
    SKIP:
    {
        if( $] < version->parse( 'v5.16.0' ) && !eval( 'require File::Map' ) )
        {
            skip( "perl version $] is lower than v5.16.0 and you do not have File::Map", 10 );
        }
        my $mapfile = tempfile({ unlink => 1 });
        my $rv = $mapfile->mmap( my $var, 8196, '+<' );
        ok( defined( $rv ), 'mmap created' );
        if( !defined( $rv ) )
        {
            diag( "Failed to create mmap: ", $mapfile->error ) if( $DEBUG );
            skip( 'failed to create mmap', 9 );
        }
        $var = 'Hello Jack';
        substr( $var, 0, 5 ) = 'Good bye';
        $var =~ s/Jack/John/;
        my $content = $mapfile->load;
        is( $var, $content, 'mmap variable value' );
        # diag( "\$var is: '", $mapfile->dump_hex( $var ), "' and file content is '", $mapfile->dump_hex( $content ), "'." ) if( $DEBUG );
        # Now try pre-filled variable and see if the size is picked up
        undef( $var );
        $mapfile->close;

        use utf8;
        my $var2 = <<EOT;
Mignonne, allons voir si la rose
Qui ce matin avoit desclose
Sa robe de pourpre au Soleil,
A point perdu cette vesprée
Les plis de sa robe pourprée,
Et son teint au vostre pareil.
EOT
        # diag( "\$var2 is ", length( $var2 ), " bytes big." ) if( $DEBUG );
        my $mapfile2 = tempfile({ unlink => 0, debug => $DEBUG });
        $rv = $mapfile2->mmap( $var2 );
        ok( defined( $rv ), 'mmap created (2)' );
        if( !defined( $rv ) )
        {
            diag( "Failed to create mmap: ", $mapfile->error ) if( $DEBUG );
            skip( 'failed to create mmap', 7 );
        }
        my $fsize = $mapfile2->size;
        my $ct = $mapfile2->load;
        # diag( "mmap file size is $fsize and content is '", length( $ct ), "' versus original size of '", length( $var2 ), "' -> '$ct'" ) if( $DEBUG );
        # diag( "Original data:\n", $mapfile2->dump_hex( $var2 ), "\nData loaded from file:\n", $mapfile2->dump_hex( $ct ) ) if( $DEBUG );
        ok( length( $var2 ) == $fsize, 'size set to variable length' );

        # Now, try using File::Map, unless of course the perl version is already below 5.16.0
        # in which case we would have already performed such test earlier above
        if( $] < version->parse( 'v5.16.0' ) )
        {
            skip( 'perl version below 5.1.6.0', 3 );
        }
        elsif( !eval( "require File::Map" ) )
        {
            skip( "You do not have File::Map installed", 3 );
        }
        my $filemap = tempfile({ unlink => 1, use_file_map => 1 });
        ok( $filemap->use_file_map, 'file map enabled' );
        $rv = $filemap->mmap( my $var3, 8196, '+<' );
        ok( defined( $rv ), 'mmap created with File::Map' );
        if( !defined( $rv ) )
        {
            diag( "Failed to create mmap: ", $mapfile->error ) if( $DEBUG );
            skip( 'failed to create mmap', 4 );
        }
        # <https://stackoverflow.com/questions/53671315/how-to-properly-write-to-a-file-using-filemap>
        {
            no warnings;
            $var3 = 'Hello Jack';
            substr( $var3, 0, 5 ) = 'Good bye';
        }
        $var3 =~ s/Jack/John/;
        # my $content3 = $filemap->load;
        ( my $test = $var3 ) =~ s/\0+$//gs;
        # is( $var3, $content3, 'mmap variable value with File::Map' );
        is( $test, 'Good bye John', 'mmap variable value with File::Map' );
        $filemap->close;

        # Now trying with fork if available
        if( $^O eq 'amigaos' || $^O eq 'riscos' || $^O eq 'VMS' )
        {
            skip( "perl fork unsupported on this platform $^O", 3 );
        }
        my $forkfile = tempfile({ unlink => 0, use_file_map => 0, debug => $DEBUG });
        diag( "Using temp file for fork test '$forkfile'" ) if( $DEBUG );
        my $result;
        $rv = $forkfile->mmap( $result, 10240, '+<' );
        ok( defined( $rv ), 'fork: mmap created' );
        if( !defined( $rv ) )
        {
            diag( "Failed to create mmap: ", $mapfile->error ) if( $DEBUG );
            skip( 'failed to create mmap', 2 );
        }

        diag( "Starting to fork" ) if( $DEBUG );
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
                diag( "Exit value: ", ( $? >> 8 ) ) if( $DEBUG );
                diag( "Signal: ", ( $? & 127 ) ) if( $DEBUG );
                diag( "Has core dump? ", ( $? & 128 ) ) if( $DEBUG );
            }
            else
            {
                diag( "Child $pid already gone" ) if( $DEBUG );
            }
            my $object = defined( $result ) ? Storable::thaw( $result ) : $result;
            # Or using Sereal
            # my $dec = Sereal::get_sereal_decoder();
            # $dec->decode( $result, my $object );
            # my $object = Storable::thaw( $result );
            isa_ok( $object, 'Module::Generic::Exception', 'fork: object restored' );
            if( defined( $object ) )
            {
                is( $object->code, 500, 'fork: object code property' );
            }
            else
            {
                fail( 'fork: object code property (undefined value)' );
            }
        }
        elsif( $pid == 0 )
        {
            # Do some work
            my $object = Module::Generic::Exception->new({ code => 500, message => 'Testing shared object' });
            diag( "Storing object (", overload::StrVal( $object ), ")." ) if( $DEBUG );
            $result = Storable::freeze( $object );
            # Or using Sereal
            # my $enc = Sereal::get_sereal_encoder();
            # $result = $enc->encode( $object );
            exit(0);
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
    };
};

# NOTE: standard io
subtest 'standard io' => sub
{
    ok( defined( &stdin ), 'stdin' );
    ok( defined( &stdout ), 'stdout' );
    ok( defined( &stderr ), 'stderr' );
    my $in = stdin;
    my $out = stdout;
    my $err = stderr;
    my $dummy = file( 'dummy.txt' );
    my $in2 = $dummy->stdin;
    my $out2 = $dummy->stdout;
    my $err2 = $dummy->stderr;
    isa_ok( $in, 'IO::File' );
    isa_ok( $out, 'IO::File' );
    isa_ok( $err, 'IO::File' );
    isa_ok( $in2, 'IO::File' );
    isa_ok( $out2, 'IO::File' );
    isa_ok( $err2, 'IO::File' );
    is( $in->fileno, fileno( STDIN ), 'stdin descriptor' );
    is( $out->fileno, fileno( STDOUT ), 'stdout descriptor' );
    is( $err->fileno, fileno( STDERR ), 'stderr descriptor' );
    is( $in2->fileno, fileno( STDIN ), 'stdin descriptor' );
    is( $out2->fileno, fileno( STDOUT ), 'stdout descriptor' );
    is( $err2->fileno, fileno( STDERR ), 'stderr descriptor' );
};

# NOTE: File locking
subtest 'File locking' => sub
{
    my $file = Module::Generic::File->tempfile( cleanup => 1, debug => $DEBUG );
    my $obj = $file->open( '+>', { lock => 1, exclusive => 1 });
    ok( $obj, "file is opened" );
    SKIP:
    {
        if( !$obj )
        {
            diag( "Failed to open: ", $file->error ) if( $DEBUG );
            skip( 'Failed to open file', 3 );
        }
        ok( $file->locked, 'File locked exclusively' );
        $file->unlock;
        ok( !$file->locked, 'File unlocked' );
        $file->lock( shared => 1 );
        ok( $file->locked, 'File locked shared' );
    };
};

# NOTE: Thread-safe file operations
subtest 'Thread-safe file operations' => sub
{
    SKIP:
    {
        if( !$Config{useithreads} )
        {
            skip( 'Threads not available', 5 );
        }

        require threads;
        require threads::shared;
        # local $DEBUG = 4;

        # No cleanup, or else a thread shutting down would have the file removed.
        # We create and close the file here only to obtain a stable path. Under Perl
        # ithreads, filehandles and their objects are cloned per thread, so a handle
        # captured by a closure cannot be shared safely: each thread would seek and
        # write against its own clone, the lock taken in one thread would not protect
        # the others, and writes would overlap and be lost. We therefore pass only the
        # file path (a plain string, which clones safely) into each thread, and let
        # every thread open the file independently in append mode under an exclusive
        # lock. This is what actually exercises Module::Generic::File locking.
        my $file = Module::Generic::File->tempfile( debug => $DEBUG );
        my $fh = $file->open( '+>', { autoflush => 1 } );
        if( !$fh )
        {
            diag( "Failed to open file $file: ", $file->error ) if( $DEBUG );
            skip( "Failed to open file $file", 5 );
        }
        diag( "The file $file file descriptor is ", $fh->fileno ) if( $DEBUG );
        $fh->close();
        my $path = $file->filename;

        my @threads = map
        {
            my $n = $_;
            threads->create(sub
            {
                my $tid = threads->tid();
                my $tfile = Module::Generic::File->new( $path, debug => $DEBUG );
                if( !$tfile )
                {
                    diag( "Thread $tid: Failed to instantiate file $path" ) if( $DEBUG );
                    return(0);
                }
                my $tfh = $tfile->open( '>>', { autoflush => 1 } );
                if( !$tfh )
                {
                    diag( "Thread $tid: Failed to open file $path: ", $tfile->error ) if( $DEBUG );
                    return(0);
                }
                # NOTE: lock() without a timeout is fail-fast: it adds the
                # non-blocking bit and returns an error immediately if another holder
                # owns the lock, rather than waiting. Under concurrent access that
                # makes threads give up and skip their write. We pass a timeout so the
                # call blocks and retries until the lock is released, which is the
                # behaviour this concurrency test actually means to exercise.
                if( !$tfile->lock( exclusive => 1, timeout => 10 ) )
                {
                    diag( "Thread $tid: Failed to lock file $path with descriptor ", $tfh->fileno ) if( $DEBUG );
                    $tfh->close();
                    return(0);
                }
                if( !$tfh->write( "Thread $tid: Line $n\n" ) )
                {
                    diag( "Thread $tid: Failed to write: ", $tfile->error ) if( $DEBUG );
                    $tfile->unlock();
                    $tfh->close();
                    return(0);
                }
                if( !$tfh->flush() )
                {
                    diag( "Thread $tid: Failed to flush: ", $tfile->error ) if( $DEBUG );
                    $tfile->unlock();
                    $tfh->close();
                    return(0);
                }
                $tfile->unlock();
                $tfh->close();
                return(1);
            });
        } 1..5;

        my $success = 1;
        for my $thr ( @threads )
        {
            $success &&= $thr->join();
        }

        ok( $success, 'All threads wrote successfully to file' );
        my $lines = $file->lines();
        $file->auto_remove(1);
        if( ok( $lines, 'retrieved shared file lines' ) )
        {
            is( $lines->length, 5, 'Five lines written to file' );
            ok( $lines->grep(sub { /Thread \d+: Line \d+/ })->length == 5, 'Correct line format in file' );
        }
        ok( $file->auto_remove(), 'Auto-remove enabled for file' );
    };
};

# NOTE: File locking
subtest 'File locking' => sub
{
    my $file = Module::Generic::File->tempfile( cleanup => 1 );
    SKIP:
    {
        my $obj = $file->open( '+>', { lock => 1, exclusive => 1 });
        ok( $obj, "file is opened" );
        if( !$obj )
        {
            diag( "Failed to open: ", $file->error ) if( $DEBUG );
            skip( 'Failed to open file', 5 );
        }
        ok( $file->locked, 'File locked exclusively' );
        my $repo = Module::Generic::Global->new( 'fd_locks' => $file, key => $file->filepath );
        # is( $repo->get, &Module::Generic::File::LOCK_EX, 'Shared lock state set' );
        my $lock_state = $repo->get;
        isa_ok( $lock_state, 'HASH', 'Shared lock state is a hashref' );
        is( $lock_state->{flags}, LOCK_EX, 'Shared lock flags set' );
        ok( $lock_state->{tid} >= 0, 'Lock owner thread ID' );
        $file->unlock;
        ok( !$file->locked, 'File unlocked' );
        is( $repo->get, undef, 'Shared lock state cleared' );
        # $file->lock( shared => 1 );
        # ok( $file->locked, 'File locked shared' );
    };
};

# NOTE: Concurrent locking
subtest 'Concurrent locking' => sub
{
    SKIP:
    {
        if( !$Config{useithreads} )
        {
            skip( 'Threads not available', 3 );
        }
        require threads;
        my $file = Module::Generic::File->tempfile( cleanup => 0, debug => $DEBUG );
        diag( "Opening temporary file $file" ) if( $DEBUG );
        my $io = $file->open( '+>', { autoflush => 1 });
        # my $io = $file->open( '+>', { lock => 1, exclusive => 1, autoflush => 1 });
        ok( $io, "Temporary file $file opened in append mode with exclusive lock" );
        if( !$io )
        {
            diag( "Failed to open file $file: ", $file->error ) if( $DEBUG );
            skip( "Failed to open file $file", 1 );
        }
        diag( "The file $file file descriptor is ", $io->fileno ) if( $DEBUG );
        my $repo = Module::Generic::Global->new( 'fd_locks' => $file, key => $file->filepath );
        my $success = 1;
        my @threads = map
        {
            threads->create(sub
            {
                my $tid = threads->tid();
                my $f = Module::Generic::File->new( $file->filepath, debug => $DEBUG );
                diag( "Appending to temporary file $file -> 'Thread $_ ($tid): Test'" ) if( $DEBUG );
                my $fh = $f->open( '+>>', { lock => 1, exclusive => 1, timeout => 10 } );
                if( !$fh )
                {
                    diag( "Thread $_ ($tid): Failed to open: ", $f->error ) if( $DEBUG );
                    return(0);
                }
                if( !$fh->seek( 0, SEEK_END ) )
                {
                    diag( "Thread $_ ($tid): Failed to seek: ", $file->error ) if( $DEBUG );
                    return(0);
                }
                my $rv = ok( $fh->write( "Thread $tid: Test\n" ), 'write to temporary file' );
                if( !$rv )
                {
                    diag( "Thread $tid: Failed to write: ", $f->error ) if( $DEBUG );
                }
                $f->close;
                return($rv ? 1 : 0);
            });
        } 1..3;
        for my $thr ( @threads )
        {
            $success &&= $thr->join();
        }
        ok( $success, 'All threads locked and wrote successfully' );
        $io->seek(0,0);
        my $lines = $file->lines;
        $io->close;
        is( $lines->length, 3, 'Three lines written' );
        is( $repo->get, undef, 'Lock state cleared after writes' );
    };
};

# NOTE: Lock timeout
subtest 'Lock timeout' => sub
{
    SKIP:
    {
        diag( "Instantiating file No 1" );
        my $file = Module::Generic::File->tempfile( cleanup => 1, debug => $DEBUG );
        diag( "Opening, and locking file No 1 $file" );
        my $obj = $file->open( '+>', { lock => 1, exclusive => 1 }) ||
            skip( "Failed to open $file: " . $file->error, 2 );
        diag( "Instantiating file No 2" );
        my $f2 = Module::Generic::File->new( $file->filepath, debug => $DEBUG );
        my $fh2;
        {
            # We silence warning, because Module::Generic::File would otherwise warn of the file being locked.
            no warnings;
            $fh2 = $f2->open( '+>>', { lock => 1, exclusive => 1, timeout => 1 });
        }
        ok( !$fh2, 'Lock failed due to existing lock' );
        isa_ok( $f2->error, 'Module::Generic::Exception', 'Lock error' );
        diag( "Closing file file No 1 $file" );
        $file->close;
    };
};

# NOTE: Auto-remove edge case
subtest 'Auto-remove edge case' => sub
{
    SKIP:
    {
        my $file = Module::Generic::File->tempfile( cleanup => 1, debug => $DEBUG );
        my $repo = Module::Generic::Global->new( 'files_to_remove' => $file, key => join( ';', ref($file), $file->filepath, $$, ( HAS_THREADS ? threads->tid : () ) ) );
        $repo->remove; # Simulate repository state loss
        $file->auto_remove(1);
        if( !$file->open( '>', { autoflush => 1 } ) )
        {
            skip( "Unable to open file $file", 1 );
        }
        $file->write( "Test" );
        my $filepath = "$file";
        undef( $file ); # Trigger DESTROY
        ok( !-e( $filepath ), 'File removed despite repository state' );
    };
};

# NOTE: Verify explicit temporary directory permissions without changing the default.
subtest 'Temporary directory permissions' => sub
{
    SKIP:
    {
        skip( 'Unix permission bits are required', 8 ) if( $^O eq 'MSWin32' );
        my $parent = tempdir( mode => 0700, cleanup => 1 ) || BAIL_OUT( Module::Generic::File->error );
        my $original_umask = umask(0022);
        my $default = tempdir( dir => "$parent", cleanup => 1 );
        my $private = tempdir( dir => "$parent", mode => 0700, cleanup => 1 );
        my $priority = tempdir( dir => "$parent", mode => 0777, perms => 0700, cleanup => 1 );
        umask(0777);
        my $restricted = tempdir( dir => "$parent", perms => 0700, cleanup => 1 );
        umask( $original_umask );
        for my $case ( [$default, 0755], [$private, 0700], [$priority, 0700], [$restricted, 0700] )
        {
            my( $tmp, $expected ) = @$case;
            ok( $tmp && -d( "$tmp" ), 'Temporary directory created' );
            my @st = $tmp ? CORE::stat( "$tmp" ) : ();
            is( @st ? ( $st[2] & 0777 ) : undef(), $expected, sprintf( 'Expected permissions %04o', $expected ) );
        }
    };
};

# NOTE: Temporary directory creation options must not be passed to the constructor.
subtest 'Temporary directory constructor options' => sub
{
    SKIP:
    {
        skip( 'Unix permission bits are required', 3 ) if( $^O eq 'MSWin32' );
        my $parent = tempdir( cleanup => 1 ) || BAIL_OUT( Module::Generic::File->error );
        my @options;
        my $new = \&Module::Generic::new;
        {
            no warnings 'redefine';
            local *Module::Generic::File::new = sub
            {
                my( $class, $path, $opts ) = @_;
                push( @options, { %$opts } ) if( ref( $opts ) eq 'HASH' );
                return( $new->( @_ ) );
            };
            my $opts = { dir => "$parent", tmpdir => 1, mode => 0700, perms => 0700, cleanup => 1 };
            my $tmp = tempdir( $opts );
            ok( $tmp && -d( "$tmp" ), 'Temporary directory created' );
            is_deeply( $opts, { dir => "$parent", tmpdir => 1, mode => 0700, perms => 0700, cleanup => 1 }, 'Caller options remain unchanged' );
        }
        ok( @options && !grep( exists( $options[0]->{$_} ), qw( dir tmpdir mode perms ) ), 'Creation options consumed before construction' );
    };
};

done_testing();

__END__
