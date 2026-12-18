package main;
use strict;
use warnings;
use Carp       qw(croak);
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Archive::Tar;
use ExtUtils::Manifest qw(manicheck filecheck);
require Test2::V0;    # Runtime load keeps perl -c independent of test dependencies.
Test2::V0->import;

# Skip when the tests run from an unpacked tarball.
if ( !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    plan( skip_all => 'repository checkout required' );
}

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan( skip_all => 'make is not installed; distribution build requires make' ) if !$make;

# Given the distribution, when built outside the tree, then no build artifact enters it.
my $source = File::Spec->rel2abs( File::Spec->catdir( $Bin, q{..} ) );
my $temp   = tempdir( TMPDIR => 1, CLEANUP => 1 );
open my $manifest, '<', File::Spec->catfile( $source, 'MANIFEST' )
    or croak "Cannot read MANIFEST: $!";
my @files = <$manifest>;
close $manifest or croak "Cannot close MANIFEST: $!";
chomp @files;
for my $file (@files) {
    my ( $volume, $dir ) = File::Spec->splitpath($file);
    make_path( File::Spec->catdir( $temp, $dir ) );
    copy( File::Spec->catfile( $source, $file ), File::Spec->catfile( $temp, $file ) )
        or croak "Cannot copy $file: $!";
}
my $original = getcwd();
chdir $temp or croak "Cannot enter temporary distribution: $!";
local $SIG{ALRM} = sub { croak 'Distribution test exceeded 50 seconds' };
alarm 50;

is( [ manicheck() ], [], 'no manifest entry is missing' );
is( [ filecheck() ], [], 'no unlisted source file remains' );

# Given the copy, when Makefile.PL and make distcheck run, then both succeed with a complete manifest.
for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {
    open my $run, '-|', @{$command} or croak "Cannot run @{$command}: $!";
    my $output  = do { local $/ = undef; <$run> };
    my $success = close $run;
    ok( $success, "@{$command} succeeds" );
    diag($output) if !$success;
}

# Given make dist, when the tarball is read, then it contains the example and both checks.
my @archives = glob 'Math-RiceMath-Ode-v0.1.2.tar.gz';
is( scalar @archives, 1, 'one distribution tarball was built' );
if (@archives) {
    my $tar = Archive::Tar->new( $archives[0], 1 );
    ok( $tar, 'tarball can be read' );
    if ($tar) {
        my ($prefix) = $archives[0] =~ /\A(.*)[.]tar[.]gz\z/msx;
        for my $file ( 'examples/example.pl', 't/20-docs.t', 't/21-dist.t' ) {
            ok( scalar $tar->contains_file("$prefix/$file"), "$file is packaged" );
        }
    }
}
alarm 0;
chdir $original or croak "Cannot restore working directory: $!";
done_testing();
1;
