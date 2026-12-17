#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use English    qw( -no_match_vars );
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use File::Spec;
use File::Basename qw(dirname);
use FindBin        qw($Bin);
use Cwd            qw(abs_path getcwd);
use Carp           qw(croak);

# Outside a git clone the repository files are missing.
plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" || !-f "$Bin/../../Cargo.toml";

my $dist = abs_path("$Bin/..");

skip_all 'make is not installed' if !grep { -x File::Spec->catfile( $_, 'make' ) } File::Spec->path;

# Given a copy of the dist outside the tree, when built, then no file appears in the tree.
my $temp = tempdir( CLEANUP => 1 );
open my $manifest, q{<}, "$dist/MANIFEST" or croak "Cannot open MANIFEST: $OS_ERROR";
my @lines = <$manifest>;
chomp @lines;
my @files = grep {length} @lines;
close $manifest or croak "Cannot close MANIFEST: $OS_ERROR";
for my $name (@files) {
    make_path( dirname("$temp/$name") );
    copy( "$dist/$name", "$temp/$name" ) or croak "Cannot copy $name: $OS_ERROR";
}

my $start = getcwd();
chdir $temp or croak "Cannot enter $temp: $OS_ERROR";
my $perl = $EXECUTABLE_NAME;

# Run a command (list form), return its merged output; status is left in $CHILD_ERROR.
sub run {
    my (@command) = @_;
    my $pid       = open my $pipe, q{-|};
    croak "Cannot fork: $OS_ERROR" if !defined $pid;
    if ( !$pid ) {
        open STDERR, q{>&}, \*STDOUT or croak "Cannot dup STDERR: $OS_ERROR";
        exec @command or croak "Cannot run $command[0]: $OS_ERROR";
    }
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$pipe>;
    close $pipe;    ## no critic (InputOutput::RequireCheckedClose) -- status is read from CHILD_ERROR
    return $text // q{};
}

my $makefile = run( $perl, 'Makefile.PL' );
is $CHILD_ERROR, 0, 'perl Makefile.PL works' or diag $makefile;
my $check = run( 'make', 'distcheck' );
is $CHILD_ERROR, 0, 'make distcheck works' or diag $check;
unlike $check, qr/Not\ in\ MANIFEST|No\ such\ file/xms, 'distcheck finds no MANIFEST difference';
my $make = run( 'make', 'dist' );
is $CHILD_ERROR, 0, 'make dist works' or diag $make;
my @tarballs = glob 'Math-RiceMath-OptimSmall-v0.1.2.tar.gz';
is scalar @tarballs, 1, 'make dist writes one tarball';
chdir $start or croak "Cannot return to $start: $OS_ERROR";

done_testing;
