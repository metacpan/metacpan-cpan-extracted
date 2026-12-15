package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture             qw(read_rows num check_error check_value);
use Math::RiceMath::Gum qw(
    student_t_cdf student_t_quantile coverage_factor_trapezoidal
    coverage_probability_trapezoidal coverage_factor_arcsine coverage_factor
    expanded_uncertainty coverage_probability coverage_region_probability coverage_region_factor
);

my $ROUND  = Math::RiceMath::Gum::Combine->can('_round');
my %wanted = map { $_ => 1 } qw(
    student_t_cdf student_t_quantile coverage_factor_trapezoidal
    coverage_probability_trapezoidal coverage_factor_arcsine coverage_factor
    expanded_uncertainty coverage_probability coverage_region_probability coverage_region_factor
);

sub call_fn {
    my ( $fn, @args ) = @_;
    return Math::RiceMath::Gum->can($fn)->(@args);
}

# values.tsv rows: columns function, args, error, o, scale, k, x.
sub values_row {
    my ( $row, $eps ) = @_;
    my @args = map { $ROUND->( num($_) ) } split /,/x, $row->{args};
    my $y    = eval { call_fn( $row->{function}, @args ) };
    my $e    = $@;
    return
          $row->{error} ne q{-} ? check_error( $row->{error}, $e )
        : $e ne q{}             ? "unexpected error $e"
        :                         check_value( $row, $y, $eps );
}

# Data files with the columns function, arg, second, error, o, x, scale, k.
sub data_row {
    my ( $row, $eps ) = @_;
    my @args = ( $ROUND->( num( $row->{arg} ) ), $row->{second} );
    $args[1] = $ROUND->( num( $args[1] ) ) if $row->{function} !~ /region/x;
    pop @args if $row->{function} eq 'coverage_factor_arcsine';
    my $y = eval { call_fn( $row->{function}, @args ) };
    my $e = $@;
    return check_error( $row->{error}, $e ) if $row->{error} ne q{-};
    return "unexpected error $e"            if $e ne q{};
    my $o     = num( $row->{o} );
    my $x     = num( $row->{x} );
    my $bound = num( $row->{k} ) * $eps * num( $row->{scale} );
    my $slack = $row->{function} =~ /region/x ? abs( $x - $o ) : 0;
    return "O: got $y, oracle $o" if !( abs( $y - $o ) <= $bound );
    return "X: got $y, x $x"      if !( abs( $y - $x ) <= $bound + $slack );
    return;
}

my $cols  = [qw(function arg second error o x scale k)];
my $total = 0;
for my $case ( [ 64, q{}, 2**-52, 712, 90, 118 ], [ 32, '_f32', 2**-23, 700, 90, 118 ] ) {
    my ( $bits, $sfx, $eps, @count ) = @{$case};
    local $Math::RiceMath::Gum::Combine::PRECISION = $bits;
    my ( @fail, @rows );
    for my $row ( @{ read_rows( "$Bin/fixtures/values" . ( $sfx ? '_f32' : q{} ) . '.tsv' ) } ) {
        next if !$wanted{ $row->{function} };
        push @rows, $row;
        my $why = values_row( $row, 2**( 1 - $bits + ( $bits == 64 ? 11 : 8 ) ) );
        push @fail, "$row->{function} $row->{args}: $why" if $why;
    }
    is( \@fail,       [],        "values$sfx.tsv: every row and error class passes" );
    is( scalar @rows, $count[0], "values$sfx.tsv: rows replayed" );
    $total += @rows;
    for my $file ( [ 'coverage_shapes', $count[1] ], [ 'coverage_region', $count[2] ] ) {
        my $rows = read_rows( "$Bin/fixtures/$file->[0]$sfx.tsv", $cols );
        @fail = ();
        for my $row ( @{$rows} ) {
            my $why = data_row( $row, $eps );
            push @fail, "$row->{function} $row->{arg}: $why" if $why;
        }
        is( \@fail,          [],         "$file->[0]$sfx.tsv: every row and error class passes" );
        is( scalar @{$rows}, $file->[1], "$file->[0]$sfx.tsv: rows replayed" );
        $total += @{$rows};
    }
}
diag("rows replayed: $total");

my $INVALID = 'Math::RiceMath::Gum::Error::InvalidInput';
my $INF     = 9**9**9;
is( student_t_cdf( -$INF, 5 ), 0,   'student_t_cdf: negative infinity' );
is( student_t_cdf( 0,     5 ), 0.5, 'student_t_cdf: zero' );
is( student_t_quantile( 0.5, 3 ), 0, 'student_t_quantile: median' );
isa_ok( dies { student_t_quantile( 0.5, $INF ) }, [$INVALID], 'student_t_quantile: infinite nu' );
is( coverage_factor_trapezoidal( 0.5, 1 ),
    0.5 * sqrt(3),
    'trapezoidal factor: beta 1 is rectangular'
);
is( coverage_probability_trapezoidal( $INF, 0.5 ), 1, 'trapezoidal probability: infinite k' );
isa_ok( dies { coverage_factor_arcsine(1) }, [$INVALID], 'arcsine factor: p of 1' );
is( coverage_factor( 0.95, $INF ), 1.959_963_984_540_054,
    'coverage_factor: infinite nu is normal' );
is( expanded_uncertainty( 0, 0.95, 2 ),  0, 'expanded_uncertainty: zero uncertainty' );
is( coverage_probability( 0, 5 ),        0, 'coverage_probability: zero factor' );
is( coverage_region_probability( 0, 3 ), 0, 'coverage_region_probability: zero radius' );
isa_ok( dies { coverage_region_factor( 0.5, 101 ) },
    [$INVALID], 'coverage_region_factor: m above 100' );
done_testing;
1;
