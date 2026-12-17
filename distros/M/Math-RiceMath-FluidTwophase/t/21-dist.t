package main;
use strict;
use warnings;
use Carp qw(croak);
use Config;
use File::Basename qw(dirname);
use File::Copy     qw(copy);
use File::Path     qw(make_path);
use File::Spec;
use File::Temp         qw(tempdir);
use ExtUtils::Manifest qw(manicheck filecheck);
use Test2::V0;

BEGIN {
    require File::Basename;
    require File::Spec;
    my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), '..', '..' );
    skip_all('repository checkout required') if !-e File::Spec->catfile( $root, '.git' );
}

my $make       = $Config{make} || 'make';
my @make_paths = map { File::Spec->catfile( $_, $make ) } File::Spec->path();
skip_all('make is missing; distribution checks need make') if !grep { -f && -x } @make_paths;

# Given the dist, when built outside the tree, then its manifest and tarball are complete.
my $source = File::Spec->rel2abs( dirname(__FILE__) . '/..' );
my $copy   = tempdir( 'fluidtwophase-dist-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', "$source/MANIFEST" or croak "cannot open MANIFEST: $!";
my @files = map {s/\s+\z//rx} <$manifest>;
close $manifest or croak "cannot close MANIFEST: $!";
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( scalar( grep { $_ eq $required } @files ), "$required is shipped" );
}
for my $file (@files) {
    my $target = "$copy/$file";
    make_path( dirname($target) );
    copy( "$source/$file", $target ) or croak "cannot copy $file: $!";
}

sub run_in_copy {
    my (@command) = @_;
    my $pid       = open my $child, '-|';
    croak "cannot fork: $!" if !defined $pid;
    if ( !$pid ) {
        chdir $copy or croak "cannot enter temporary copy: $!";
        open STDERR, '>&', \*STDOUT or croak "cannot redirect stderr: $!";
        exec @command or croak "cannot execute $command[0]: $!";
    }
    my $output = do { local $/ = undef; <$child> };
    close $child;
    is( $?, 0, join( q{ }, @command ) . ' succeeds' ) or diag $output;
    return $output;
}

# Bound all three commands together to less than one minute.
local $SIG{ALRM} = sub { croak 'distribution checks exceeded 45 seconds' };
alarm 45;
my $previous = File::Spec->rel2abs('.');
chdir $copy or croak "cannot enter temporary copy: $!";
is( [ manicheck() ], [], 'no listed distribution file is missing' );
is( [ filecheck() ], [], 'no distribution file is unlisted before make' );
chdir $previous or croak "cannot restore working directory: $!";
run_in_copy( $^X,   'Makefile.PL' );
run_in_copy( $make, 'distcheck' );
run_in_copy( $make, 'dist' );
my @tarballs = glob "$copy/Math-RiceMath-FluidTwophase-v0.1.2.tar.gz";
is( scalar @tarballs, 1, 'make dist creates one tarball outside the checkout' );
ok( -s $tarballs[0], 'distribution tarball is nonempty' ) if @tarballs;
alarm 0;
done_testing;
1;
