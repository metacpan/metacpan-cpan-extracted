package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture             qw(read_rows num check_error check_value);
use Math::RiceMath::Gum qw(
    type_a_evaluation type_a_covariance_of_means type_a_correlation mc_summary
    gum_validation mc_multivariate_summary mc_coverage_region_factor
);

my $ROUND = Math::RiceMath::Gum::Combine->can('_round');
our $EPS;
my %FIELD = (
    mean       => 'mean',
    u          => 'standard_uncertainty',
    sym_low    => 'symmetric_low',
    sym_high   => 'symmetric_high',
    short_low  => 'shortest_low',
    short_high => 'shortest_high',
);

sub numbers {
    my ($s) = @_;
    return [ map { $ROUND->( num($_) ) } grep { $_ ne q{-} } split /,/x, $s ];
}

sub raw {
    my ($s) = @_;
    return [ map { num($_) } grep { $_ ne q{-} } split /,/x, $s ];
}

# Compares a list of results with the columns o and xref of a data row (scales, k).
sub compare {
    my ( $got, $o, $x, $scale, $k ) = @_;
    my ( @o, @x, @s ) = ( @{ raw($o) } );
    @x = @{ raw($x) };
    @s = @{ raw($scale) };
    return 'length' if @{$got} != @o;
    for my $i ( 0 .. $#o ) {
        my $bound = $k * $EPS * $s[$i];
        for my $want ( $o[$i], $x[$i] // $o[$i] ) {
            return "got $got->[$i], want $want" if !( abs( $got->[$i] - $want ) <= $bound );
        }
    }
    return;
}

sub outcome {
    my ( $want, $got, $err ) = @_;
    return check_error( $want, $err ) if $want ne q{-};
    return "unexpected error $err"    if $err ne q{};
    return $got->();
}

sub golden {
    my ( $m, $a, $b ) = @_;
    return [ map { $ROUND->( $a + $b * cube( frac( $_ * 0.6180339887498949 ) ) ) } 1 .. $m ];
}

sub frac { my ($x) = @_; return $x - int $x }

sub cube { my ($w) = @_; return ( $w * $w ) * $w }

sub summary_row {
    my ($row) = @_;
    my ( $group, $field ) = split m{/}x, $row->{variant};
    my $args = numbers( $row->{args} );
    my ( $values, $p )
        = $group =~ /^g(\d+)$/x
        ? ( golden( $1, $args->[1], $args->[2] ), $args->[3] )
        : ( [ @{$args}[ 0 .. $row->{n} - 1 ] ], $args->[ $row->{n} ] );
    my $s = eval { mc_summary( $values, $p ) };
    my $e = $@;
    return outcome( $row->{error}, sub { check_value( $row, $s->{ $FIELD{$field} }, $EPS ) }, $e );
}

sub type_a_row {
    my ($f) = @_;
    my ( $x, $y ) = ( numbers( $f->{x} ), numbers( $f->{y} ) );
    my $fn  = Math::RiceMath::Gum->can( $f->{function} );
    my $got = eval {
        $f->{function} eq 'type_a_evaluation'
            ? do {
            my $t = $fn->($x);
            [ @{$t}{qw(mean standard_deviation standard_uncertainty degrees_of_freedom)} ];
            }
            : [ $fn->( $x, $y ) ];
    };
    my $e = $@;
    return outcome( $f->{error},
        sub { compare( $got, $f->{o}, $f->{xref}, $f->{scale}, $f->{k} ) }, $e );
}

sub validation_row {
    my ($f) = @_;
    my @a   = map { $ROUND->( num($_) ) } split /,/x, $f->{args};
    my $r   = eval { gum_validation( @a[ 0 .. 4 ], int $a[5] ) };
    my $e   = $@;
    my $got = sub { return [ $f->{field} eq 'passed' ? $r->{passed} : $r->{ $f->{field} } ] };
    return outcome( $f->{error},
        sub { compare( $got->(), $f->{o}, $f->{x}, $f->{scale}, $f->{k} ) }, $e );
}

sub pick { my ( $v, $col ) = @_; my @p = split /[|]/x, $v, -1; return $p[$col] // $v }

sub multivariate_case {
    my ( $c, $col ) = @_;
    my %f = map { ( $_ => pick( $c->{$_}, $col ) ) } keys %{$c};
    my ( $y, $est, $cov, $m )
        = ( numbers( $f{values} ), numbers( $f{estimate} ), numbers( $f{covariance} ), $f{m} );
    my $got = eval {
        my @g;
        if ( $f{function} eq 'mc_multivariate_summary' ) {
            my ( $mean, $var ) = ( [ @{$est} ], [ @{$cov} ] );
            mc_multivariate_summary( $y, $m, $mean, $var );
            push @g, @{$mean}, @{$var};
        }
        my $work = [ ( 9**9**9 - 9**9**9 ) x $f{work} ];
        push @g, mc_coverage_region_factor( $y, $m, $est, $cov, $_, $work )
            for @{ numbers( $f{p} ) };
        \@g;
    };
    my $e = $@;
    return outcome( $f{error}, sub { compare( $got, $f{o}, $f{xref}, $f{scale}, $f{k} ) }, $e );
}

sub cases_of {
    my ($r) = @_;
    return map { [ $r, $_ ] } 0 .. ( split /[|]/x, $r->{m} ) - 1;
}

sub replay {
    my ( $label, $rows, $code ) = @_;
    my @fail = grep {defined} map { $code->($_) } @{$rows};
    is( \@fail, [], "$label: every row and error class passes" );
    return scalar @{$rows};
}

my $total = 0;
for my $case ( [ 64, q{}, 2**-52, 64, 8, 39 ], [ 32, '_f32', 2**-23, 64, 8, 39 ] ) {
    my ( $bits, $sfx, $eps, @count ) = @{$case};
    local $Math::RiceMath::Gum::Combine::PRECISION = $bits;
    local $EPS                                     = $eps;
    my $vals = read_rows("$Bin/fixtures/values$sfx.tsv");
    $total += replay(
        "values$sfx.tsv mc_summary",
        [ grep { $_->{function} eq 'mc_summary' } @{$vals} ],
        \&summary_row
    );
    my $ta = read_rows("$Bin/fixtures/type_a$sfx.tsv");
    $total += replay( "type_a$sfx.tsv", $ta, \&type_a_row );
    my $gv = read_rows( "$Bin/fixtures/gum_validation$sfx.tsv",
        [qw(function field args error o scale k x)] );
    $total += replay( "gum_validation$sfx.tsv", $gv, \&validation_row );
    my $mv    = read_rows("$Bin/fixtures/mc_multivariate$sfx.tsv");
    my @cases = map { cases_of($_) } @{$mv};
    $total += replay( "mc_multivariate$sfx.tsv", \@cases, sub { multivariate_case( @{ $_[0] } ) } );
}
diag("rows replayed: $total");

my $INVALID = 'Math::RiceMath::Gum::Error::InvalidInput';
isa_ok( dies { type_a_evaluation( [1] ) }, [$INVALID], 'type_a_evaluation: one value' );
is( type_a_evaluation( [ 7, 7, 7 ] )->{standard_deviation},
    0, 'type_a_evaluation: constant values' );
isa_ok(
    dies { type_a_correlation( [ 1, 1 ], [ 1, 2 ] ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'type_a_correlation: zero uncertainty'
);
isa_ok( dies { type_a_covariance_of_means( [ 1, 2 ], [1] ) },
    [$INVALID], 'type_a_covariance_of_means: length' );
my @c = (2.5) x 50;
is( mc_summary( \@c, 0.95 )->{shortest_low}, 2.5, 'mc_summary: constant values' );
isa_ok( dies { mc_summary( [ 1, 2, 3 ], 0.95 ) }, [$INVALID], 'mc_summary: too few values' );
ok( gum_validation( 10, 0.5, 9.5, 10.5, 0.25, 3 )->{passed}, 'gum_validation: exact interval' );
isa_ok( dies { mc_multivariate_summary( [ 1, 2, 3 ], 2, [ 0, 0 ], [ 0, 0, 0, 0 ] ) },
    [$INVALID], 'mc_multivariate_summary: bad m' );
isa_ok(
    dies { mc_coverage_region_factor( [ 1, 2, 3, 4 ], 1, [0], [-1], 0.5, [ 0 .. 4 ] ) },
    ['Math::RiceMath::Gum::Error::NoValue'],
    'mc_coverage_region_factor: not positive definite'
);
done_testing;
1;
