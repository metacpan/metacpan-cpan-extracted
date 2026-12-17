package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(abs_path getcwd);
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Find     qw(find);
use File::Path     qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);

my $dist = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $make = $ENV{MAKE} // 'make';

plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $dist, '..', 'docs', 'perl.md' )
    || !-f File::Spec->catfile( $dist, 'Makefile.PL' );

my $have_make = system( $make, '--version' ) == 0;
plan( skip_all => 'make is not installed' ) if !$have_make;

# Given a temporary copy of perl/ outside the tree, when the dist steps run, then they work.
my $tmp  = tempdir( CLEANUP => 1 );
my $copy = File::Spec->catdir( $tmp, 'perl' );
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @files, $File::Find::name if -f $File::Find::name;
            return;
        },
    },
    $dist
);
for my $file (@files) {
    my $target = File::Spec->catfile( $copy, File::Spec->abs2rel( $file, $dist ) );
    make_path( dirname($target) );
    copy( $file, $target ) or croak "Cannot copy $file: $!";
}

my $start = getcwd();
chdir $copy or croak "Cannot enter $copy: $!";
my $quiet = q{>} . File::Spec->devnull() . ' 2>&1';
is( system("$^X Makefile.PL $quiet"), 0, 'perl Makefile.PL works' );
is( system("$make distcheck $quiet"), 0, 'make distcheck works' );
is( system("$make dist $quiet"),      0, 'make dist works' );
my @tarballs = glob 'Math-RiceMath-Expmath-v0.1.2.tar.gz';
is( scalar @tarballs, 1, 'make dist made one tarball' );
chdir $start or croak "Cannot return to $start: $!";

done_testing;

1;
