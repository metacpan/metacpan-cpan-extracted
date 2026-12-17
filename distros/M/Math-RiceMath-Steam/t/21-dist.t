package main;

use strict;
use warnings;
use Test2::V0;
use Carp               qw(croak);
use Cwd                qw(getcwd);
use FindBin            qw($Bin);
use File::Copy         qw(copy);
use File::Find         ();
use File::Path         qw(make_path);
use File::Spec         ();
use File::Temp         qw(tempdir);
use ExtUtils::Manifest ();

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git";

my ($make) = grep { -f $_ && -x _ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path;
plan skip_all => 'make is not installed; distribution check needs make' if !$make;

# Given the dist sources, when packaging, then all artifacts stay outside the tree.
my $source    = File::Spec->rel2abs("$Bin/..");
my $temporary = tempdir( TMPDIR => 1, CLEANUP => 1 );
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $_, $source );
            my $target   = File::Spec->catfile( $temporary, $relative );
            if   ( -d $_ ) { make_path($target); }
            else           { copy( $_, $target ) or croak "copy $relative: $!"; }
        },
    },
    $source
);
my $original = getcwd();
chdir $temporary or croak "chdir temporary copy: $!";
my ( $missing, $extra ) = ExtUtils::Manifest::fullcheck();
is( $missing, [], 'MANIFEST has no missing files' );
is( $extra,   [], 'MANIFEST includes every source file' );
my $manifest = ExtUtils::Manifest::maniread();
ok( exists $manifest->{$_}, "distribution includes $_" )
    for qw(examples/example.pl t/20-docs.t t/21-dist.t);

# A stalled build must not turn this packaging check into a long-running test.
local $SIG{ALRM} = sub { croak 'distribution check exceeded 55 seconds'; };
alarm 55;
is( system( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL succeeds in temporary copy' );
is( system( $make, 'distcheck' ),   0, 'make distcheck succeeds' );
is( system( $make, 'dist' ),        0, 'make dist succeeds' );
my @archives = glob 'Math-RiceMath-Steam-v0.1.2.tar.gz';
is( scalar @archives, 1, 'one dist tarball was made' );
ok( @archives && -s $archives[0], 'dist tarball is nonempty' );
alarm 0;
chdir $original or croak "restore directory: $!";
done_testing;

1;
