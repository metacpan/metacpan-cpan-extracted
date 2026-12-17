package main;

use strict;
use warnings;

use Test2::V0;
use Carp       qw( croak );
use Config     qw( %Config );
use Cwd        qw( abs_path getcwd );
use English    qw( -no_match_vars );
use File::Temp qw( tempdir );
use FindBin    qw( $Bin );
use IPC::Open3 qw( open3 );
use Symbol     qw( gensym );

if ( !-e "$Bin/../../.git" ) {
    plan skip_all => 'repository checkout required';
}
my $make = $Config{make} || 'make';

sub find_program {
    my ($name) = @_;
    for my $dir ( split /:/xms, $ENV{PATH} // q{} ) {
        return "$dir/$name" if length $dir && -x "$dir/$name";
    }
    return;
}

# Runs a command in the current directory; returns the status and the output.
sub run {
    my @command = @_;
    my $err     = gensym;
    my $pid     = open3( my $in, my $out, $err, @command );
    close $in or croak "Cannot close input: $OS_ERROR";
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$out> };
    my $diag = do { local $INPUT_RECORD_SEPARATOR = undef; <$err> };
    waitpid $pid, 0;
    return ( $CHILD_ERROR, join q{}, grep {defined} $text, $diag );
}

if ( !find_program($make) ) {
    plan skip_all => "$make is not installed";
}

my $source = abs_path "$Bin/..";
my $start  = getcwd();
my $temp   = tempdir( CLEANUP => 1 );
my ( $status, $output ) = run( 'cp', '-R', $source, "$temp/perl" );
is $status, 0, 'perl/ is copied outside the tree' or diag $output;

chdir "$temp/perl" or croak "Cannot enter the copy: $OS_ERROR";
( $status, $output ) = run( $EXECUTABLE_NAME, 'Makefile.PL' );
is $status, 0, 'perl Makefile.PL works' or diag $output;
( $status, $output ) = run( $make, 'distcheck' );
is $status, 0, 'make distcheck works' or diag $output;
unlike $output, qr/^(?:Not[ ]in[ ]MANIFEST|No[ ]such[ ]file)/xms, 'distcheck finds no stray file';
( $status, $output ) = run( $make, 'dist' );
is $status, 0, 'make dist works' or diag $output;

my ($tarball) = glob 'Math-RiceMath-CubicEos-v0.1.2.tar.gz';
ok defined $tarball, 'make dist made a tarball';
SKIP: {
    skip 'tar is not installed', 2 if !find_program('tar') || !defined $tarball;
    ( $status, $output ) = run( 'tar', '-tzf', $tarball );
    is $status, 0, 'the tarball can be listed';
    like $output, qr{/examples/example[.]pl$}xms, 'the tarball holds the example';
}
chdir $start or croak "Cannot return to $start: $OS_ERROR";

done_testing;

1;
