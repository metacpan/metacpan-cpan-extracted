#!/usr/bin/perl
use strict;
use warnings;

use Carp       qw(croak);
use FindBin    ();
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp qw(tempdir);
use Cwd        qw(getcwd);
use Config;
use Archive::Tar ();
use Test2::V0;

plan( skip_all => 'repository checkout required' ) if !-e "$FindBin::Bin/../../.git";

my $make = $Config{make} || 'make';
my @path = File::Spec->path;
plan skip_all => 'make is not installed'
    if !grep { -x File::Spec->catfile( $_, $make ) } @path;

# Given the distribution sources, when built outside the checkout, then the tree stays clean.
my $source      = File::Spec->rel2abs("$FindBin::Bin/..");
my $temporary   = tempdir( CLEANUP => 1, TMPDIR => 1 );
my $destination = "$temporary/perl";
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $source );
            my $target   = File::Spec->catfile( $destination, $relative );
            if ( -d $File::Find::name ) {
                make_path($target);
            }
            elsif ( -f $File::Find::name ) {
                copy( $File::Find::name, $target ) or croak "Cannot copy $relative: $!";
            }
            return;
        },
    },
    $source
);
my $original = getcwd();
chdir $destination or croak "Cannot enter temporary distribution: $!";
local $SIG{ALRM} = sub { croak "Distribution checks exceeded 50 seconds\n" };
alarm 50;
for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {
    open my $run, q{-|}, @{$command} or croak "Cannot run @{$command}: $!";
    my @output = <$run>;
    close $run;
    my $status = $?;
    is( $status, 0, "@{$command} succeeds in the temporary copy" ) or diag @output;
    if ( $command->[1] eq 'distcheck' ) {
        unlike(
            join( q{}, @output ),
            qr/(?:Not in MANIFEST|No such file)/xms,
            'distcheck reports no missing or unlisted files'
        );
    }
}
my @archives = glob 'Math-RiceMath-FluidParticles-v0.1.2.tar.gz';
is( scalar @archives, 1, 'make dist creates one tarball' );
if (@archives) {
    my $archive = Archive::Tar->new( $archives[0], 1 );
    for my $file (qw(examples/example.pl t/20-docs.t t/21-dist.t)) {
        ok( scalar( grep {m{ /\Q$file\E$ }xms} $archive->list_files ),
            "the tarball contains $file" );
    }
}
alarm 0;
chdir $original or croak "Cannot restore working directory: $!";
done_testing;
