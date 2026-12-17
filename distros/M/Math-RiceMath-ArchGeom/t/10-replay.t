#!/usr/bin/env perl
use strict;
use warnings;
use FindBin qw($RealBin);
use Carp    qw(croak);
use Test2::V0;
use lib "$RealBin/lib";
use Replay ();

plan( skip_all => 'repository Rust fixture results required' )
    if !-e "$RealBin/../../.git" && !defined $ENV{RICEMATH_ARCH_GEOM_RESULTS};

my $path = $ENV{RICEMATH_ARCH_GEOM_RESULTS}
    // croak 'RICEMATH_ARCH_GEOM_RESULTS must name the Rust fixture results';

# Given Rust records, when public Perl subs run, then bits, status and field agree.
my $report = Replay::replay($path);
note($_) for @{ $report->{messages} };
note("Replayed $report->{count} R lines; $report->{differences} differences");
is( $report->{differences}, 0, 'every R record preserves status, bits and detail field' );

# Given the trailer, when counted, then all records and both precisions are present.
is( $report->{count}, $report->{end}, 'R count equals END' );
for my $name ( Replay::names() ) {
    for my $precision (qw(f64 f32)) {
        ok( $report->{seen}{"$precision:$name"}, "$precision $name has a line" );
    }
}

# Given a real R record, when bits, status or field differ, then replay detects each.
open my $source, '<', $path or croak "Cannot read Rust results: $!";
my $first = <$source>;
close $source or croak "Cannot close Rust results: $!";
chomp $first;
my @original = split /\t/xms, $first;
for my $column ( 5, 6, 7 ) {
    my @changed = @original;
    $changed[$column] = $column == 6 ? $changed[$column] + 1 : $changed[$column] . 'x';
    my $sample = { count => 0, differences => 0, messages => [], seen => {} };
    Replay::check_record( $sample, join "\t", @changed );
    is( $sample->{differences}, 1, "detect changed column $column" );
    Replay::check_record( $sample, join "\t", @changed ) for 1 .. 11;
    is( scalar @{ $sample->{messages} }, 10, 'only first ten differences reported' );
    is( $sample->{count},                12, 'count continues after ten differences' );
}

# Given malformed metadata, when parsed, then it is rejected before dispatch.
for my $change ( [ 0, 'X' ], [ 1, 'f16' ], [ 2, scalar Replay::names() ], [ 6, 'x' ] ) {
    my @changed = @original;
    $changed[ $change->[0] ] = $change->[1];
    like( dies { Replay::check_record( {}, join "\t", @changed ) },
        qr/Invalid/xms, 'reject malformed metadata' );
}
like( dies { Replay::check_record( {}, 'R' ) }, qr/eight[ ]columns/xms,
    'reject incomplete record' );

# Given native result bits, when packed in either precision, then they round trip.
my ($hex) = split /,/xms, $original[5];
is( Replay::to_bits( Replay::from_bits($hex) ), $hex, 'f64 bit round trip' );
my $narrow = Replay::to_bits( Replay::from_bits($hex), 'f32' );
is( Replay::to_bits( Replay::from_bits( $narrow, 'f32' ), 'f32' ), $narrow, 'f32 bit round trip' );
like(
    dies { Replay::from_bits('invalid') },
    qr/Invalid[ ]floating-point[ ]bits/xms,
    'reject malformed bits'
);

# Given no results variable, when this test runs, then it fails naming the variable.
{
    local $ENV{RICEMATH_ARCH_GEOM_RESULTS} = undef;
    open my $child, '-|', $^X, '-e',
        'open STDERR, ">&STDOUT" or die $!; exec @ARGV;',
        $^X, "-I$RealBin/../lib", "$RealBin/10-replay.t"
        or croak "Cannot start missing-variable check: $!";
    my $output  = do { local $/ = undef; <$child> };
    my $success = close $child;
    ok( !$success, 'unset results variable fails' );
    like( $output, qr/RICEMATH_ARCH_GEOM_RESULTS/xms, 'failure names results variable' );
}
done_testing();
