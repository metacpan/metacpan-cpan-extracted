package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find ();
use File::Spec ();
use File::Temp qw(tempdir);
use FindBin    ();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $FindBin::Bin, File::Spec->updir, File::Spec->updir, '.git' );
my $make      = 'make';
my @path      = File::Spec->path;
my $available = grep { -x File::Spec->catfile( $_, $make ) } @path;
plan skip_all => 'make is not installed; distribution checks require make' if !$available;

# Bound packaging checks, to less than one minute.
local $SIG{ALRM} = sub { croak 'distribution checks exceeded 50 seconds' };
alarm 50;
my $source = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $temp   = tempdir( CLEANUP => 1, TMPDIR => 1 );
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $temp, $relative );
            if ( -d $File::Find::name ) {
                if ( !-d $target ) { mkdir $target or croak "mkdir $target: $!" }
            }
            else { copy( $File::Find::name, $target ) or croak "copy $relative: $!" }
        },
    },
    $source
);

my $original = getcwd();
chdir $temp or croak "chdir temporary dist: $!";
for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
    ok( -f $required, "distribution includes $required" );
}

sub command_ok {
    my ( $label, @command ) = @_;
    open my $pipe, '-|', @command or croak "start $label: $!";
    my @output  = <$pipe>;
    my $success = close $pipe;
    ok( $success, $label ) or diag @output;
    return;
}

command_ok( 'perl Makefile.PL', $^X,   'Makefile.PL' );
command_ok( 'make distcheck',   $make, 'distcheck' );
command_ok( 'make dist',        $make, 'dist' );
my @archives = glob 'Math-RiceMath-Cosmo-*.tar.gz';
is( \@archives, ['Math-RiceMath-Cosmo-v0.1.2.tar.gz'], 'make dist creates the v0.1.2 tarball' );
ok( -s $archives[0], 'the distribution tarball is nonempty' ) if @archives;
chdir $original or croak "restore directory: $!";
alarm 0;

done_testing;

1;
