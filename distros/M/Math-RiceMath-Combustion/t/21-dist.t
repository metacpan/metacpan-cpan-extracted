package main;
use 5.020;
use strict;
use warnings;
use Carp qw(croak);
use autodie;
use English qw(-no_match_vars);
require Test2::V0;
Test2::V0->import();
use FindBin qw($Bin);
use File::Spec;
use File::Temp         qw(tempdir);
use File::Find         qw(find);
use File::Path         qw(make_path);
use File::Copy         qw(copy);
use Cwd                qw(getcwd);
use ExtUtils::Manifest qw(manicheck filecheck);
use Archive::Tar;

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;

# Given a tree outside a git clone, skip: the repository files are not there.
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );
plan( skip_all => 'make is not installed; cannot check the distribution' ) if !$make;

# Given the dist, when built in a temporary copy, then no build file enters the checkout.
my $source    = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $temporary = tempdir( CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $temporary, $relative );
            if ( -d $File::Find::name ) { make_path($target); }
            else { copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!"; }
            return;
        },
    },
    $source
);
my $original = getcwd();
chdir $temporary or croak "Cannot enter temporary distribution: $!";
is( [ manicheck() ], [], 'every MANIFEST file exists' );
is( [ filecheck() ], [], 'MANIFEST includes every distribution file' );
ok( -f 'examples/example.pl', 'distribution includes the checked example' );
is( system( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL succeeds' );
is( system( $make, 'distcheck' ),   0, 'make distcheck succeeds' );
is( system( $make, 'dist' ),        0, 'make dist succeeds' );
my @archives = glob 'Math-RiceMath-Combustion-v0.1.2.tar.gz';
is( scalar @archives, 1, 'one distribution tarball was built' );

if (@archives) {
    my $archive = Archive::Tar->new( $archives[0], 1 );
    ok( $archive, 'distribution tarball can be read' );
    my @files = $archive->list_files;
    for my $path (qw(examples/example.pl t/20-docs.t t/21-dist.t t/22-page-examples.t)) {
        ok( scalar( grep {m{ /\Q$path\E\z }xms} @files ), "tarball includes $path" );
    }
}
chdir $original or croak "Cannot restore working directory: $!";
done_testing();

1;
