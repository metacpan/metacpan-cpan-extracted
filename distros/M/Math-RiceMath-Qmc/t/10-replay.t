package main;
use 5.020;
use strict;
use warnings;
use autodie;
use File::Spec;
use FindBin qw($Bin);
use Test2::V0;
use lib 'perl/t/lib', 't/lib';
use Replay;
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

my $path = $ENV{RICEMATH_QMC_RESULTS};
if ( !$path && !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    skip_all('repository checkout required for the fixture replay');
}
bail_out('RICEMATH_QMC_RESULTS must name the Rust fixture results file') if !$path;
my $names = Replay::names();
is( [ sort @{$names} ], Replay::catalog(), 'Replay table covers the wire catalog' );
## no critic (InputOutput::RequireBriefOpen) -- Stream the fixture rows without retaining the full file.
open my $stream, '<', $path;
my ( $count, $differences ) = ( 0, 0 );
my ( $end,   $first, $single );
my ( %seen,  %cache );
my $source;

while ( my $line = <$stream> ) {
    bail_out('Data after END') if defined $end;
    if ( $line =~ /\A END [ ] ([0-9]+) \n? \z/xms ) { $end = 0 + $1; next; }
    my $row = Replay::decode( $line, $names );
    $first  //= $row;
    $single //= $row
        if $row->{type} eq 'f32' && !$row->{status} && $row->{name} eq 'radical_inverse';
    $count++;
    $seen{ $row->{name} }++;
    my ($file) = split /:/xms, $row->{label};
    if ( !defined $source || $source ne $file ) { %cache = (); $source = $file; }

    # Match the existing replays: reuse successful identical calls within each fixture file.
    my $difference = Replay::difference( $row, \%cache );
    if ( defined $difference ) {
        $differences++;
        note($difference) if $differences <= 10;
    }
}
close $stream;
note("Perl replay: $count R lines, $differences differences");
is( $differences, 0,
    'Given Rust records, when public Perl subs run, then status, bits and field match' );
ok( $count > 0, 'At least one R line replayed' );
is( $count,              $end, 'Given the file, when counted, then the R count equals END' );
is( [ sort keys %seen ], [ sort @{$names} ], 'Every function has a replay line' );
if ($single) {
    my $bits  = Replay::slots( $single->{result} )->[0];
    my $value = Replay::float_value($bits);
    is( Replay::float_bits( Replay::single_value( Replay::single_bits($value) ) ),
        $bits, 'Single precision bit helpers preserve promoted wire results' );
}
if ($first) {
    for my $change ( [ result => '-' ], [ status => 1 ], [ field => 'changed' ] ) {
        my %changed = ( %{$first}, $change->[0] => $change->[1] );
        ok( defined Replay::difference( \%changed ), "Comparison rejects changed $change->[0]" );
    }
}
{
    local $ENV{RICEMATH_QMC_RESULTS} = undef;
    delete $ENV{RICEMATH_QMC_RESULTS};
    my $errors = gensym();
    my $pid    = open3( undef, my $output, $errors, $^X, "-I$Bin/../lib", __FILE__ );
    my $text   = do { local $/ = undef; <$output> };
    close $output;
    my $stderr = do { local $/ = undef; <$errors> };
    close $errors;
    waitpid $pid, 0;
    ok( $? != 0, 'Given the variable unset, when replay starts, then it fails' );
    like( $text . $stderr, qr/RICEMATH_QMC_RESULTS/xms, 'The failure names the variable' );
}
done_testing();
1;
