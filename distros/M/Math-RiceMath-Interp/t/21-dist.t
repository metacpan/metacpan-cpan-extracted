package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Copy qw(copy);
use File::Find;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

BEGIN {
    my $up = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
    plan( skip_all => 'repository checkout required' )
        if !-e File::Spec->catfile( $up, '.git' );
}

my $root = File::Spec->catdir( $Bin, File::Spec->updir );
my $make = $ENV{MAKE} || 'make';

if ( system( $make, '--version' ) != 0 ) {
    skip_all('make is not installed');
}

my $tmp  = tempdir( CLEANUP => 1 );
my $copy = File::Spec->catdir( $tmp, 'perl' );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            my $to  = File::Spec->catfile( $copy, $rel );
            if ( -d $File::Find::name ) {
                make_path($to);
            }
            else {
                copy( $File::Find::name, $to ) or croak "copy $rel: $!";
            }
            return;
        },
    },
    $root
);

sub in_copy {
    my @command = @_;
    my $pid     = fork;
    croak "fork: $!" if !defined $pid;
    if ( !$pid ) {
        chdir $copy or exit 127;
        open STDOUT, '>',  File::Spec->devnull or exit 127;
        open STDERR, '>&', \*STDOUT            or exit 127;
        exec @command or exit 127;
    }
    waitpid $pid, 0;
    return $? >> 8;
}

is( in_copy( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL works' );
is( in_copy( $make, 'distcheck' ),   0, 'make distcheck works' );
is( in_copy( $make, 'dist' ),        0, 'make dist works' );
ok( ( glob File::Spec->catfile( $copy, 'Math-RiceMath-Interp-v0.1.2.tar.gz' ) ),
    'make dist made a tarball' );

done_testing;

1;
