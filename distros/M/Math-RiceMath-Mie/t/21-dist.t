package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use Cwd        qw(abs_path getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin;

my $make      = 'make';
my $have_make = grep { -x File::Spec->catfile( $_, $make ) } File::Spec->path;
skip_all("$make is not installed") if !$have_make;

my $dist = abs_path( File::Spec->catdir( $FindBin::Bin, '..' ) );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $dist, '..', '.git' );
my $tmp  = tempdir( CLEANUP => 1 );
my $copy = File::Spec->catdir( $tmp, 'perl' );

# Copy the whole dist directory, dot files included, to a place outside the tree.
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel    = File::Spec->abs2rel( $File::Find::name, $dist );
            my $target = File::Spec->catfile( $copy, $rel );
            my ( undef, $dir ) = File::Spec->splitpath($target);
            make_path($dir);
            copy( $File::Find::name, $target ) or croak "Cannot copy $rel: $!";
        },
    },
    $dist
);

my $start = getcwd();
chdir $copy or croak "Cannot enter $copy: $!";

is( system( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL works' );
is( system( $make, 'distcheck' ),   0, 'make distcheck works' );
is( system( $make, 'dist' ),        0, 'make dist works' );
my @tarballs = glob 'Math-RiceMath-Mie-*.tar.gz';
is( scalar @tarballs, 1, 'make dist makes one tarball' );

chdir $start or croak "Cannot return to $start: $!";

done_testing();

1;
