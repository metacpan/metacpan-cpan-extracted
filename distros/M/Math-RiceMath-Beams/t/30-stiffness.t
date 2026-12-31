#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Beams qw(stiffness_solve stiffness_at stiffness_at_f32 stiffness_solve_f32);
use Math::RiceMath::Beams::FFI ();

# The reference file of the Rust test tests/stiffness.rs, with the same tolerances.
my $path = "$Bin/../../tests/data/stiffness.tsv";
plan( skip_all => "reference file not found (repository checkout required): $path" ) if !-f $path;
plan( skip_all => 'C library not installed: set RICEMATH_BEAMS_LIB' )
    if !eval { Math::RiceMath::Beams::FFI::find_library(); 1 };
open my $file, '<', $path or croak "Cannot read $path: $OS_ERROR";
chomp( my @lines = <$file> );
close $file or croak "Cannot close $path: $OS_ERROR";

my %node   = ( F => 0, P => 1, X => 2 );
my %kind   = ( P => 0, C => 1, D => 2 );
my @fields = qw(shear moment slope deflection);

sub span_of {
    my ($text) = @_;
    my ( $length, $e, $i, $list ) = split /:/xms, $text;
    my @loads;
    for my $item ( split /[|]/xms, $list ) {
        my ( $type, @args ) = split /,/xms, $item;
        push @loads, { kind => $kind{$type}, args => \@args };
    }
    return { length => $length, e => $e, i => $i, loads => \@loads };
}

# Given the mpmath values, when each case is solved, then all values agree.
for my $precision ( [ \&stiffness_at, 1e-12, 'f64' ], [ \&stiffness_at_f32, 2e-4, 'f32' ] ) {
    my ( $at, $tolerance, $label ) = @{$precision};
    my ( $cases, $values ) = ( 0, 0 );
    for my $line ( grep {/\AC\t/xms} @lines ) {
        my ( undef, $name, $codes, $text ) = split /\t/xms, $line;
        my @supports = map  { $node{$_} // 2 } split //xms, $codes;
        my @spans    = map  { span_of($_) } split /;/xms, $text;
        my @rows     = grep { $_->[0] eq 'V' && $_->[1] eq $name } map { [ split /\t/xms ] } @lines;
        my @scale    = (0) x 4;
        for my $row (@rows) {
            for my $j ( 0 .. 3 ) {
                $scale[$j] = abs $row->[ 4 + $j ] if abs $row->[ 4 + $j ] > $scale[$j];
            }
        }
        my @bad;
        for my $row (@rows) {
            my $got = $at->( \@spans, \@supports, $row->[2], $row->[3] );
            for my $j ( 0 .. 3 ) {
                push @bad, "@{$row} $fields[$j] $got->{$fields[$j]}"
                    if abs( $got->{ $fields[$j] } - $row->[ 4 + $j ] ) > $tolerance * $scale[$j];
            }
        }
        is( \@bad, [], "$label $name" );
        $cases++;
        $values += @rows;
    }
    is( [ $cases, $values ], [ 6, 75 ], "$label counts" );
}

# Given two equal spans with w, when solved, then the middle moment is -w L^2 / 8.
my $span = { length => 4, e => 1, i => 1, loads => [ { kind => 2, args => [ 0, 4, 3, 3 ] } ] };
for my $solve ( \&stiffness_solve, \&stiffness_solve_f32 ) {
    my $out = $solve->( [ $span, $span ], [ 1, 1, 1 ] );
    is( scalar @{$out}, 2, 'one solution per span' );
    ok( abs( $out->[0]{moment_b} + 6 ) < 1e-5,                      'middle moment' );
    ok( abs( $out->[0]{force_b} + $out->[1]{force_a} - 15 ) < 1e-5, 'middle reaction' );
}

# Given one bad input, when solved, then the error names it, in the order of the Rust checks.
my $free = { length => 4, e => 1, i => 1 };
for my $case (
    [ 'spans',    sub { return stiffness_solve( [],                            [2] ) } ],
    [ 'spans',    sub { return stiffness_solve( [ { %{$free}, length => 0 } ], [ 2, 0 ] ) } ],    ## no critic (ValuesAndExpressions::ProhibitCommaSeparatedStatements) -- call arguments, not statements
    [ 'supports', sub { return stiffness_solve( [$free],                       [ 0, 0 ] ) } ],
    [ 'supports', sub { return stiffness_solve( [$free],                       [ 9, 9 ] ) } ],
    [ 'span',     sub { return stiffness_at( [$free], [ 1, 1 ], 1, 0 ) } ],
    [ 'x',        sub { return stiffness_at( [$free], [ 1, 1 ], 0, 4.5 ) } ],
    )
{
    my ( $field, $call ) = @{$case};
    my $error = dies { $call->() };
    isa_ok( $error, ['Math::RiceMath::Beams::Error::InvalidInput'] );
    like( "$error", qr/\b$field\b/xms, "error names $field" );
}
isa_ok( dies { stiffness_solve( [$free], [2] ) },
    ['Math::RiceMath::Beams::Error::LengthMismatch'] );
done_testing;
