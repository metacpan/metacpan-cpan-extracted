package Math::RiceMath::Gum::Summary;

use strict;
use warnings;

our $VERSION = 'v0.1.2';

use Math::RiceMath::Gum::Error;
use Math::RiceMath::Gum::Combine;
use Exporter 'import';
our @EXPORT_OK = qw(
    type_a_evaluation type_a_covariance_of_means type_a_correlation mc_summary
    gum_validation mc_multivariate_summary mc_coverage_region_factor
);

my $INF   = 9**9**9;
my $LIMIT = 4_294_967_295;

my ( $ROUND, $BAD, $VALUE, $FINITE, $CHECK_LEN )
    = map { Math::RiceMath::Gum::Combine->can($_) } qw(_round _bad _value _all_finite _check_len);

sub _r     { my ($v) = @_; return $ROUND->($v) }
sub _value { my ($v) = @_; return $VALUE->($v) }
sub _bad   { my ( $n, $t ) = @_; return $BAD->( $n, $t ) }

sub _few { return _bad( 'values', 'too few values for p' ) }

sub _sum {
    my ($list) = @_;
    my ( $sum, $comp ) = ( 0, 0 );
    for my $v ( @{$list} ) {
        my $next = _r( $sum + $v );
        my $lost
            = abs $sum >= abs $v ? _r( _r( $sum - $next ) + $v ) : _r( _r( $v - $next ) + $sum );
        ( $comp, $sum ) = ( _r( $comp + $lost ), $next );
    }
    return _r( $sum + $comp );
}

sub _count {
    my ( $name, $x ) = @_;
    _bad( $name, 'too many observations' )              if @{$x} > $LIMIT;
    _bad( $name, 'at least two observations required' ) if @{$x} < 2;
    $FINITE->( $name, $x );
    return scalar @{$x};
}

sub _paired {
    my ( $x, $y ) = @_;
    my $n = _count( 'x', $x );
    $CHECK_LEN->( 'y', $y, $n );
    $FINITE->( 'y', $y );
    return $n;
}

sub _mean { my ( $x, $n ) = @_; return _value( _r( _sum($x) / _r($n) ) ) }

sub _sumsq {
    my ( $x, $mean ) = @_;
    return _sum( [ map { _r( _r( $_ - $mean ) * _r( $_ - $mean ) ) } @{$x} ] );
}

sub _evaluate {
    my ( $x, $n ) = @_;
    my $mean = _mean( $x, $n );
    my $sq   = _sumsq( $x, $mean );
    my $sd   = _value( sqrt _r( $sq / _r( $n - 1 ) ) );
    return Math::RiceMath::Gum::Summary::TypeA->new(
        mean                 => $mean,
        standard_deviation   => $sd,
        standard_uncertainty => _value( _r( $sd / _r( sqrt _r($n) ) ) ),
        degrees_of_freedom   => _r( $n - 1 ),
    );
}

sub _cov {
    my ( $x, $y, $mx, $my, $n ) = @_;
    my @p = map { _r( _r( $x->[$_] - $mx ) * _r( $y->[$_] - $my ) ) } 0 .. $n - 1;
    return _value( _r( _sum( \@p ) / _r( _r($n) * _r( $n - 1 ) ) ) );
}

sub type_a_evaluation {
    my ($values) = @_;
    return _evaluate( $values, _count( 'values', $values ) );
}

sub type_a_covariance_of_means {
    my ( $x, $y ) = @_;
    my $n = _paired( $x, $y );
    return _cov( $x, $y, _mean( $x, $n ), _mean( $y, $n ), $n );
}

sub type_a_correlation {
    my ( $x, $y ) = @_;
    my $n = _paired( $x, $y );
    my ( $ea, $eb ) = ( _evaluate( $x, $n ), _evaluate( $y, $n ) );
    Math::RiceMath::Gum::Error::NoValue->throw('a mean has zero uncertainty')
        if $ea->{standard_uncertainty} <= 0 || $eb->{standard_uncertainty} <= 0;
    my $den = _r( $ea->{standard_uncertainty} * $eb->{standard_uncertainty} );
    my $r   = _value( _r( _cov( $x, $y, $ea->{mean}, $eb->{mean}, $n ) / $den ) );
    return $r < -1 ? -1 : $r > 1 ? 1 : $r;
}

sub _floor32 {
    my ($v) = @_;
    return if $v != $v || $v < 0 || $v >= $LIMIT + 1;
    return int $v;
}

sub _prob {
    my ($p) = @_;
    return _bad( 'p', 'must be finite and in (0, 1)' ) if !( $p == $p && $p > 0 && $p < 1 );
    return 1;
}

sub _counts {
    my ( $m, $p ) = @_;
    my $q = _floor32( $p * $m + 0.5 );
    _few() if !defined $q || $q < 1 || $q > $m;
    my $gap = $m - $q;
    my $r   = $gap % 2 == 0 ? $gap / 2 : ( $gap + 1 ) / 2;
    _few() if $r < 1 || $r + $q > $m;
    return ( $q, $r );
}

sub _at {
    my ( $v, $i ) = @_;
    return $i >= 1 && $i <= @{$v} ? $v->[ $i - 1 ] : _few();
}

sub _shortest {
    my ( $v, $q, $m ) = @_;
    my ( $best, $bw ) = ( 1, _r( _at( $v, 1 + $q ) - _at( $v, 1 ) ) );
    for my $s ( 2 .. $m - $q ) {
        my $w = _r( _at( $v, $s + $q ) - _at( $v, $s ) );
        ( $best, $bw ) = ( $s, $w ) if $w < $bw;
    }
    return ( _at( $v, $best ), _at( $v, $best + $q ) );
}

sub mc_summary {
    my ( $values, $p ) = @_;
    $FINITE->( 'values', $values );
    _prob($p);
    my $m = @{$values};
    _bad( 'values', 'too many values' ) if $m > $LIMIT;
    my ( $q, $r ) = _counts( $m, $p );
    @{$values} = sort { $a <=> $b } @{$values};
    my $mean = _mean( $values, $m );
    my $sq   = _sumsq( $values, $mean );
    my $u    = _value( sqrt _r( $sq / _r( $m - 1 ) ) );
    my ( $sl, $sh ) = _shortest( $values, $q, $m );
    return Math::RiceMath::Gum::Summary::McSummary->new(
        mean                 => $mean,
        standard_uncertainty => $u,
        symmetric_low        => _at( $values, $r ),
        symmetric_high       => _at( $values, $r + $q ),
        shortest_low         => $sl,
        shortest_high        => $sh,
    );
}

sub _tolerance {
    my ( $u, $digits ) = @_;
    my ($exp) = sprintf( '%.*e', $digits - 1, $u ) =~ /e([-+]\d+)$/x;
    return _r( 0.5 * 10**( $exp - ( $digits - 1 ) ) );
}

sub gum_validation {    ## no critic (Subroutines::ProhibitManyArgs) -- Rust signature
    my ( $y, $ue, $low, $high, $u_mc, $digits ) = @_;
    my @check = (
        [ $y == $y       && abs $y != $INF, 'y' ],
        [ $ue == $ue     && abs $ue != $INF && $ue >= 0, 'u_expanded' ],
        [ $low == $low   && abs $low != $INF, 'low' ],
        [ $high == $high && abs $high != $INF && $high >= $low, 'high' ],
        [ $u_mc == $u_mc && abs $u_mc != $INF && $u_mc > 0, 'u_mc' ],
        [ $digits >= 1   && $digits <= 6, 'significant_digits' ],
    );
    for my $c (@check) { _bad( $c->[1], 'outside the argument domain' ) if !$c->[0] }
    my $delta = _tolerance( $u_mc, $digits );
    my $dl    = _value( abs _r( _r( $y - $ue ) - $low ) );
    my $dh    = _value( abs _r( _r( $y + $ue ) - $high ) );
    return Math::RiceMath::Gum::Summary::GumValidation->new(
        d_low  => $dl,
        d_high => $dh,
        delta  => $delta,
        passed => $dl <= $delta && $dh <= $delta ? 1 : 0,
    );
}

sub _shape {
    my ( $values, $m ) = @_;
    $FINITE->( 'values', $values );
    _bad( 'm', 'must be positive and divide values.len()' ) if $m == 0 || @{$values} % $m;
    my $n = @{$values} / $m;
    _bad( 'values', 'too many trials' )              if $n > $LIMIT;
    _bad( 'values', 'at least two trials required' ) if $n < 2;
    return ( $n, $m * $m );
}

sub mc_multivariate_summary {
    my ( $values, $m, $estimate, $covariance ) = @_;
    my ( $n, $mm ) = _shape( $values, $m );
    $CHECK_LEN->( 'estimate',   $estimate,   $m );
    $CHECK_LEN->( 'covariance', $covariance, $mm );
    my @rows = map { [ @{$values}[ $_ * $m .. $_ * $m + $m - 1 ] ] } 0 .. $n - 1;
    for my $i ( 0 .. $m - 1 ) {
        $estimate->[$i] = _mean( [ map { $_->[$i] } @rows ], $n );
    }
    for my $ij ( 0 .. $mm - 1 ) {
        my ( $i, $j ) = ( int( $ij / $m ), $ij % $m );
        my @p = map { _r( _r( $_->[$i] - $estimate->[$i] ) * _r( $_->[$j] - $estimate->[$j] ) ) }
            @rows;
        $covariance->[$ij] = _value( _r( _sum( \@p ) / _r( $n - 1 ) ) );
    }
    return;
}

sub _cholesky {
    my ( $cov, $m ) = @_;
    my @l;
    for my $i ( 0 .. $m - 1 ) {
        for my $j ( 0 .. $i ) {
            my $sum = _sum( [ map { _r( $l[ $i * $m + $_ ] * $l[ $j * $m + $_ ] ) } 0 .. $j - 1 ] );
            my $piv = _value( _r( $cov->[ $i * $m + $j ] - $sum ) );
            Math::RiceMath::Gum::Error::NoValue->throw('covariance is not positive definite')
                if $i == $j && $piv <= 0;
            $l[ $i * $m + $j ]
                = _value( $i == $j ? _r( sqrt $piv ) : _r( $piv / $l[ $j * $m + $j ] ) );
        }
    }
    return \@l;
}

sub _distance {
    my ( $row, $est, $l, $m ) = @_;
    my ( $sq, @z ) = (0);
    for my $i ( 0 .. $m - 1 ) {
        my $sum = _sum( [ map { _r( $l->[ $i * $m + $_ ] * $z[$_] ) } 0 .. $i - 1 ] );
        $z[$i] = _value( _r( _r( _r( $row->[$i] - $est->[$i] ) - $sum ) / $l->[ $i * $m + $i ] ) );
        $sq = _r( $sq + _r( $z[$i] * $z[$i] ) );
    }
    return _value($sq);
}

sub mc_coverage_region_factor {    ## no critic (Subroutines::ProhibitManyArgs) -- Rust signature
    my ( $values, $m, $estimate, $covariance, $p, $work ) = @_;
    my ( $n, $mm ) = _shape( $values, $m );
    for my $c ( [ 'estimate', $estimate, $m ], [ 'covariance', $covariance, $mm ] ) {
        $CHECK_LEN->( @{$c} );
        $FINITE->( $c->[0], $c->[1] );
    }
    _prob($p);
    $CHECK_LEN->( 'work', $work, $mm + $n );
    my $q = _floor32( $p * $n + 0.5 );
    _few() if !defined $q || $q < 1 || $q > $n;
    my $l = _cholesky( $covariance, $m );
    my @d = map { _distance( [ @{$values}[ $_ * $m .. $_ * $m + $m - 1 ] ], $estimate, $l, $m ) }
        0 .. $n - 1;
    @d = sort { $a <=> $b } @d;
    return _value( _r( sqrt _at( \@d, $q ) ) );
}

package Math::RiceMath::Gum::Summary::TypeA;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust struct in its module

sub new { my ( $class, %arg ) = @_; return bless {%arg}, $class }

package Math::RiceMath::Gum::Summary::McSummary;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust struct in its module
use parent -norequire, 'Math::RiceMath::Gum::Summary::TypeA';

package Math::RiceMath::Gum::Summary::GumValidation;    ## no critic (Modules::ProhibitMultiplePackages) -- Rust struct in its module
use parent -norequire, 'Math::RiceMath::Gum::Summary::TypeA';

1;

__END__

=head1 NAME

Math::RiceMath::Gum::Summary - Type A evaluation and Monte Carlo summaries

=head1 SYNOPSIS

    use Math::RiceMath::Gum::Summary qw(type_a_evaluation);
    my $t = type_a_evaluation( [ 1, 2, 3 ] );    # hash fields mean, standard_deviation, ...

=head1 DESCRIPTION

The port of C<src/summary.rs>, with the same operation order. Results are hash based objects of
the classes C<TypeA>, C<McSummary> and C<GumValidation> (field names as in Rust, C<new>).
Errors are C<Math::RiceMath::Gum::Error> objects.

=head1 FUNCTIONS

=head2 type_a_evaluation($values)

Type A evaluation of a sample.

=head2 type_a_covariance_of_means($x, $y)

Covariance of the means of two samples.

=head2 type_a_correlation($x, $y)

Correlation of two samples.

=head2 mc_summary($values, $p)

Sorts C<$values> in place.

=head2 gum_validation($y, $u_expanded, $low, $high, $u_mc, $significant_digits)

Validation of the GUM result against the Monte Carlo result.

=head2 mc_multivariate_summary($values, $m, $estimate, $covariance)

Writes C<$estimate> and C<$covariance>.

=head2 mc_coverage_region_factor($values, $m, $estimate, $covariance, $p, $work)

Coverage factor of the multivariate region.

=head2 new

Constructor of each class.

=cut
