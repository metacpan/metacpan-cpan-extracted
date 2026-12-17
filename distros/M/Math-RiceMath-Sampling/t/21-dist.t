package main;

use 5.020;
use strict;
use warnings;
use autodie    qw(open close chdir);
use Carp       qw(croak);
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    qw($Bin);

BEGIN {
    if ( !eval { require Test2::V0; Test2::V0->import; 1; } ) {
        print "1..0 # SKIP Test2::V0 is not installed\n";
        exit 0;
    }
}

plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

my $make  = 'make';
my @paths = File::Spec->path;
plan skip_all => "make is not installed ($make)"
    if !grep { -x File::Spec->catfile( $_, $make ) } @paths;

# Given the dist, when configured and packed, then all build products stay outside the tree.
my $dist = "$Bin/..";
is( system( $^X, '-c', "$dist/examples/example.pl" ),
    0, 'example syntax check needs no binding or C library' );
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( -f "$dist/$required", "distribution includes $required" );
}
my $temporary = tempdir( TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', "$dist/MANIFEST";
while ( my $path = <$manifest> ) {
    chomp $path;
    my ( $volume, $directories ) = File::Spec->splitpath($path);
    make_path( File::Spec->catdir( $temporary, $directories ) );
    copy( "$dist/$path", "$temporary/$path" ) or croak "copy $path: $!";
}
close $manifest;
my $original = getcwd;
chdir $temporary;
for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {

    # Capture child output so make diagnostics cannot be mistaken for TAP.
    open my $child, '-|', @{$command};
    my $output = do { local $/ = undef; <$child> };
    close $child;
    my $status = $?;
    is( $status, 0, "@{$command} succeeds" ) or diag $output;
    if ( $command->[-1] eq 'distcheck' ) {
        unlike(
            $output,
            qr/(?:not found|not in MANIFEST)/msx,
            'distcheck reports no missing files'
        );
    }
}
my @archives = glob '*.tar.gz';
is( \@archives, ['Math-RiceMath-Sampling-v0.1.2.tar.gz'], 'make dist produces the v0.1.2 tarball' );
ok( -s $archives[0], 'distribution tarball is nonempty' ) if @archives;
chdir $original;

done_testing;

1;
