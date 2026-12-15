package main;

use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture                      qw(read_rows num check_error check_value);
use Math::RiceMath::Gum          qw(combined_standard_uncertainty);
use Math::RiceMath::Gum::Combine qw(
    combined_standard_uncertainty_correlated
    combined_standard_uncertainty_covariance output_covariance output_correlation
);
use Math::RiceMath::Gum::Scalar;

my $root  = $Bin;
my $EPS   = 2.220446049250313e-16;
my $EPS32 = 1.1920928955078125e-07;

sub fixture { my @parts = @_; return File::Spec->catfile( $root, 'fixtures', @parts ) }

sub split_args {
    my ($text) = @_;
    return $text eq q{-} ? [] : [
        map {
            $Math::RiceMath::Gum::Combine::PRECISION == 32
                ? unpack( 'f', pack( 'f', num($_) ) )
                : num($_)
        } split /,/x,
        $text
    ];
}

# Calls one function with the arguments of a values row.
sub call_values {
    my ( $row, $a ) = @_;
    my $n    = $row->{n} eq q{-} ? 0 : $row->{n};
    my @c    = @{$a}[ 0 .. $n - 1 ];
    my @rest = @{$a}[ $n .. $#{$a} ];
    my $f    = $row->{function};
    return combined_standard_uncertainty( \@c, \@rest ) if $f eq 'combined_standard_uncertainty';
    return combined_standard_uncertainty_covariance( \@c, \@rest )
        if $f eq 'combined_standard_uncertainty_covariance';
    my $u_end = 2 * $n > @{$a} ? scalar @{$a} : 2 * $n;
    return combined_standard_uncertainty_correlated(
        \@c,
        [ @{$a}[ $n .. $u_end - 1 ] ],
        [ @{$a}[ $u_end .. $#{$a} ] ]
    );
}

# Replays both precisions, including overflow and negative-variance errors.
sub replay_values {
    my ( $file, $eps, $is32 ) = @_;
    local $Math::RiceMath::Gum::Combine::PRECISION = $is32 ? 32 : 64;
    my ( $rows, @fail ) = (0);
    for my $row ( @{ read_rows( fixture($file) ) } ) {
        next if $row->{function} !~ /^combined_standard_uncertainty/x;
        $rows++;
        my $y   = eval { call_values( $row, split_args( $row->{args} ) ) };
        my $err = $@;
        my $why
            = $row->{error} ne q{-} ? check_error( $row->{error}, $err )
            : $err ne q{}           ? "unexpected error $err"
            :                         check_value( $row, $y, $eps );
        push @fail, "$row->{function} $row->{variant} $row->{args}: $why" if $why;
    }
    return ( $rows, \@fail );
}

# Replays a headerless multivariate file.
sub replay_mv {
    my ( $file, $eps, $is32 ) = @_;
    local $Math::RiceMath::Gum::Combine::PRECISION = $is32 ? 32 : 64;
    my ( $rows, @fail ) = (0);
    my @cols = qw(function n args error o scale k x);
    for my $row ( @{ read_rows( fixture($file), \@cols ) } ) {
        my ( $entry, $m, @a ) = @{ split_args( $row->{args} ) };
        my $n       = $row->{n};
        my @out     = (0) x ( $m * $m );
        my $success = eval {
            $row->{function} eq 'output_covariance'
                ? output_covariance( [ @a[ 0 .. $n - 1 ] ], $m, [ @a[ $n .. $#a ] ], \@out )
                : output_correlation( \@a, $m, \@out );
            1;
        };
        my $err = $success ? q{} : $@;
        $rows++;
        my $why
            = $row->{error} ne q{-} ? check_error( $row->{error}, $err )
            : $err ne q{}           ? "unexpected error $err"
            :                         check_value( { %{$row}, unit => 'eps' }, $out[$entry], $eps );
        push @fail, "$row->{function} $row->{args}: $why" if $why;
    }
    return ( $rows, \@fail );
}

my $total = 0;
{
    local $Math::RiceMath::Gum::Combine::PRECISION = 32;
    is( split_args('0.1'),
        [ unpack( 'f', pack( 'f', 0.1 ) ) ],
        'f32 replay rounds arguments before calling the function, like Rust'
    );
}
for my $case ( [ 'values.tsv', $EPS, 0 ], [ 'values_f32.tsv', $EPS32, 1 ] ) {
    my ( $rows, $fail ) = replay_values( @{$case} );
    is( $fail, [], "$case->[0]: every row of the 3 combined functions passes" );
    is( $rows, 87, "$case->[0]: all 87 rows replayed" );
    $total += $rows;
}
for my $case ( [ 'multivariate.tsv', $EPS, 0 ], [ 'multivariate_f32.tsv', $EPS32, 1 ] ) {
    my ( $rows, $fail ) = replay_mv( @{$case} );
    is( $fail, [], "$case->[0]: every row of the 2 output functions passes" );
    is( $rows, 26, "$case->[0]: all 26 rows replayed" );
    $total += $rows;
}
diag("rows replayed: $total");

# One edge input of the Rust unit tests per function.
is( combined_standard_uncertainty( [ 1, 1 ], [ 3, 4 ] ), 5,
    'combined_standard_uncertainty: 3-4-5' );
is( combined_standard_uncertainty( [ 0, 0 ], [ 1, 1 ] ), 0,
    'combined_standard_uncertainty: zeros' );
isa_ok(
    dies { combined_standard_uncertainty( [1e300], [1e300] ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'combined_standard_uncertainty: overflow is NoValue'
);
is( combined_standard_uncertainty_correlated( [ 1, 1 ], [ 3, 4 ], [ 1, 0, 0, 1 ] ),
    5, 'correlated: identity matrix' );
isa_ok(
    dies { combined_standard_uncertainty_correlated( [ 1, 1 ], [ 1, 1 ], [ 1, 2, 2, 1 ] ) },
    ['Math::RiceMath::Gum::Error::InvalidInput'],
    'correlated: entry above 1'
);
is( combined_standard_uncertainty_covariance( [ 1, 1 ], [ 4, 3, 3, 9 ] ),
    sqrt(19), 'covariance: 4 + 9 + 6' );
isa_ok(
    dies { combined_standard_uncertainty_covariance( [ 1, -1 ], [ 1, 2, 2, 1 ] ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'covariance: negative variance'
);
my @cov = (0);
output_covariance( [1], 1, [3], \@cov );
is( \@cov, [3], 'output_covariance: one output' );
isa_ok(
    dies { output_covariance( [1], 0, [3], \@cov ) },
    ['Math::RiceMath::Gum::Error::InvalidInput'],
    'output_covariance: m is 0'
);
my @cor = (0);
output_correlation( [4], 1, \@cor );
is( \@cor, [1], 'output_correlation: one output' );
isa_ok(
    dies { output_correlation( [0], 1, \@cor ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'output_correlation: zero variance'
);

my $err = dies { combined_standard_uncertainty( [], [] ) };
is( "$err", 'invalid input c: must hold at least one value', 'the error text is the Rust Display' );
my $y = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0]->powi(2) / $_[0][1] } )
    ->eval( [ map { Math::RiceMath::Gum::Scalar->constant($_) } 2, 4 ] );
is( $y->value, 1, 'Model and Scalar: P = V^2 / R' );

is( Math::RiceMath::Gum::combined_standard_uncertainty( [1], [2] ), 2, 'top-level export works' );
my $scalar = Math::RiceMath::Gum::Scalar->constant(4);
is( ( 2 - $scalar )->value, -2, 'reversed subtraction preserves Scalar class' );
is( $scalar->sqrt->value,    2, 'Scalar square root preserves class' );
my $mixed = Math::RiceMath::Gum::Model->new(
    eval => sub {
        my ( $a, $b ) = @{ $_[0] };
        return ( $a->exp + $b->ln - $a->sin * $b->cos ) / $a->sqrt + 2 * $b->powi(3) - ( -$a );
    }
);
my ( $a, $b ) = ( 0.7, 1.3 );
my $expected    = ( exp($a) + log($b) - sin($a) * cos($b) ) / sqrt($a) + 2 * $b**3 + $a;
my $mixed_value = $mixed->eval( [ map { Math::RiceMath::Gum::Scalar->constant($_) } $a, $b ] );
ok( abs( $mixed_value->value - $expected ) <= $EPS * abs($expected),
    'Rust Mixed model exercises every Scalar operation'
);
for my $kind (qw(NoValue NoConvergence)) {
    my $class = "Math::RiceMath::Gum::Error::$kind";
    my $error = dies { $class->throw('test reason') };
    isa_ok( $error, [ $class, 'Math::RiceMath::Gum::Error' ], "$kind hierarchy" );
    is( $error->kind,   $kind,         "$kind name" );
    is( $error->reason, 'test reason', "$kind reason" );
    my $prefix = $kind eq 'NoValue' ? 'no value' : 'no convergence';
    is( "$error", "$prefix: test reason", "$kind Display" );
}
my $bad = dies { combined_standard_uncertainty( [], [] ) };
is( $bad->name, 'c', 'InvalidInput field' );
ok( check_value( { o => 1, unit => 'eps', scale => 1, k => 1, x => '-' }, 2, $EPS ),
    'fixture helper rejects incorrect results' );
my @huge = (0);
output_covariance( [1e200], 1, [1e-200], \@huge );
ok( abs( $huge[0] / 1e200 - 1 ) <= 8 * $EPS, 'covariance product avoids intermediate overflow' );
my @zero = (0);
output_covariance( [ 1, -1 ], 1, [ 1, 1, 1, 1 ], \@zero );
is( $zero[0], 0, 'output covariance preserves exact cancellation' );
my $negative = Math::RiceMath::Gum::Scalar->constant(-1);
my $nan      = $negative->sqrt->value;
ok( $nan != $nan, 'out-of-domain Scalar sqrt returns NaN like Rust' );
is( Math::RiceMath::Gum::Scalar->constant(0)->ln->value,
    num('-inf'), 'Scalar ln zero is negative infinity' );
is( ( 1 / Math::RiceMath::Gum::Scalar->constant(0) )->value,
    num('inf'), 'Scalar division by zero is infinite' );
done_testing;

1;
