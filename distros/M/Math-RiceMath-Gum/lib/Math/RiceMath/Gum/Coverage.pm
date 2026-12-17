package Math::RiceMath::Gum::Coverage;
use strict;
use warnings;
use POSIX qw(erfc lgamma);
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Normal;
use Math::RiceMath::Gum::StudentT;
use Exporter 'import';
our @EXPORT_OK = qw(
    coverage_factor_trapezoidal coverage_probability_trapezoidal coverage_factor_arcsine
    coverage_factor expanded_uncertainty coverage_probability
    coverage_region_probability coverage_region_factor
);
our $VERSION = 'v0.1.2';
my ( $R, $BAD, $VALUE, $FINITE, $EPS )
    = map { Math::RiceMath::Gum::Combine->can($_) } qw(_round _bad _value _finite _epsilon);
my $INF = 9**9**9;

sub _ln  { my ($v) = @_; return $R->( $v > 0 ? log $v : $v == 0 ? -$INF : $INF - $INF ) }
sub _lg  { my ($v) = @_; return $R->( lgamma($v) ) }
sub _sq  { my ($v) = @_; return $R->( sqrt $v ) }
sub _mul { my ( $x, $y ) = @_; return $R->( $x * $y ) }
sub _add { my ( $x, $y ) = @_; return $R->( $x + $y ) }
sub _sub { my ( $x, $y ) = @_; return $R->( $x - $y ) }
sub _div { my ( $x, $y ) = @_; return $R->( $x / $y ) }

sub _check_p {
    my ($p) = @_;
    $BAD->( 'p', 'must be finite and strictly between 0 and 1' )
        if !$FINITE->($p) || $p <= 0 || $p >= 1;
    return;
}

sub _check_k {
    my ($k) = @_;
    $BAD->( 'k', 'must be nonnegative and not NaN' ) if $k != $k || $k < 0;
    return;
}

sub _check_beta {
    my ($beta) = @_;
    $BAD->( 'beta', 'must be finite and between 0 and 1 inclusive' )
        if !$FINITE->($beta) || $beta < 0 || $beta > 1;
    return;
}

sub _check_nu {
    my ($nu) = @_;
    $BAD->( 'nu', 'must be positive; positive infinity is allowed' ) if $nu != $nu || $nu <= 0;
    return;
}

sub _check_m {
    my ($m) = @_;
    $BAD->( 'm', 'must be in 1..=100' ) if $m < 1 || $m > 100;
    return;
}

sub coverage_factor_trapezoidal {
    my ( $p, $beta ) = @_;
    _check_p($p);
    _check_beta($beta);
    my $b2      = _mul( $beta, $beta );
    my $u       = _sq( _div( _add( 1, $b2 ), 6 ) );
    my $central = _mul( $p, _mul( _add( 1, $beta ), 0.5 ) );
    return _div( $central, $u ) if $central <= $beta;
    my $q    = _sub( 1, $p );
    my $tail = _sq( _mul( _mul( $q, _sub( 1, $beta ) ), _add( 1, $beta ) ) );
    return _div( _div( _add( $p, _mul( $q, $b2 ) ), _add( 1, $tail ) ), $u );
}

sub coverage_probability_trapezoidal {
    my ( $k, $beta ) = @_;
    _check_k($k);
    _check_beta($beta);
    my $x = _mul( $k, _sq( _div( _add( 1, _mul( $beta, $beta ) ), 6 ) ) );
    return 1                                       if $x >= 1;
    return _div( _mul( 2, $x ), _add( 1, $beta ) ) if $x <= $beta;
    my $sum = _add( _add( _sub( $x, $beta ), _mul( $x, _sub( 1, $x ) ) ),
        _mul( $beta, _sub( 1, $beta ) ) );
    return _div( $sum, _mul( _sub( 1, $beta ), _add( 1, $beta ) ) );
}

sub coverage_factor_arcsine {
    my ($p) = @_;
    _check_p($p);
    return _mul( _sq(2), $R->( sin _mul( $p, _mul( $R->( atan2( 0, -1 ) ), 0.5 ) ) ) );
}

sub coverage_factor {
    my ( $p, $nu ) = @_;
    _check_p($p);
    _check_nu($nu);
    my $q = _mul( _sub( 1, $p ), 0.5 );
    my $quantile
        = $FINITE->($nu)
        ? Math::RiceMath::Gum::StudentT::student_t_quantile( $q, $nu )
        : Math::RiceMath::Gum::Normal::normal_quantile($q);
    return $VALUE->( -$quantile );
}

sub expanded_uncertainty {
    my ( $u_c, $p, $nu ) = @_;
    $BAD->( 'u_c', 'must be finite and nonnegative' ) if !$FINITE->($u_c) || $u_c < 0;
    return $VALUE->( _mul( coverage_factor( $p, $nu ), $u_c ) );
}

sub coverage_probability {
    my ( $k, $nu ) = @_;
    _check_k($k);
    _check_nu($nu);
    my $tail
        = $FINITE->($nu)
        ? Math::RiceMath::Gum::StudentT::student_t_cdf( -$k, $nu )
        : Math::RiceMath::Gum::Normal::normal_cdf( -$k );
    return $VALUE->( _sub( 1, _mul( 2, $tail ) ) );
}

sub _term {
    my ( $h, $ln_h, $j ) = @_;
    return $R->( exp( _sub( _add( -$h, _mul( $j, $ln_h ) ), _lg( _add( $j, 1 ) ) ) ) );
}

sub _region_tail {
    my ( $h, $m ) = @_;
    my $ln_h = _ln($h);
    my $sum  = 0;
    if ( $m % 2 == 0 ) {
        $sum = _add( $sum, _term( $h, $ln_h, $_ ) ) for reverse 0 .. $m / 2 - 1;
    }
    else {
        $sum = _add( $sum, _term( $h, $ln_h, $_ - 0.5 ) ) for reverse 1 .. ( $m - 1 ) / 2;
        $sum = _add( $sum, $R->( erfc( _sq($h) ) ) );
    }
    return $sum;
}

sub coverage_region_probability {
    my ( $k, $m ) = @_;
    _check_k($k);
    _check_m($m);
    return 0 if $k == 0;
    return 1 if !$FINITE->($k);
    return $VALUE->( _sub( 1, _region_tail( _mul( _mul( $k, $k ), 0.5 ), $m ) ) );
}

sub _region_bracket {
    my ( $q, $m ) = @_;
    my ( $lo, $hi, $doublings ) = ( 0, 1, 0 );
    while ( _region_tail( _mul( _mul( $hi, $hi ), 0.5 ), $m ) > $q ) {
        ( $lo, $hi ) = ( $hi, _mul( $hi, 2 ) );
        Math::RiceMath::Gum::Error::NoConvergence->throw('coverage region factor bracket')
            if ++$doublings > 200 || !$FINITE->($hi);
    }
    return ( $lo, $hi );
}

sub coverage_region_factor {
    my ( $p, $m ) = @_;
    _check_p($p);
    _check_m($m);
    my $q       = _sub( 1, $p );
    my $mf      = $R->($m);
    my $ln2     = _ln(2);
    my $ln_norm = _sub( _mul( $ln2, _sub( 1, _mul( $mf, 0.5 ) ) ), _lg( _mul( $mf, 0.5 ) ) );
    my ( $lo, $hi ) = _region_bracket( $q, $m );
    my $x   = _mul( _add( $lo, $hi ), 0.5 );
    my $eps = $EPS->();

    for my $step ( 0 .. 199 ) {
        my $h = _mul( _mul( $x, $x ), 0.5 );
        my $f = _sub( _region_tail( $h, $m ), $q );
        if   ( $f > 0 ) { $lo = $x }
        else            { $hi = $x }
        my $density = $R->(
            exp( _sub( _add( _add( $ln_norm, $ln2 ), _mul( _sub( $mf, 1 ), _ln($x) ) ), $h ) ) );
        my $newton = _add( $x, _div( $f, $density ) );
        my $next
            = $step % 3 == 2 || !( $newton > $lo && $newton < $hi )
            ? _mul( _add( $lo, $hi ), 0.5 )
            : $newton;
        my $done = abs( _sub( $next, $x ) ) <= _mul( _mul( 2, $eps ), $next )
            || _sub( $hi, $lo ) <= _mul( $eps, $hi );
        $x = $next;
        return $VALUE->($x) if $done || $f == 0;
    }
    return Math::RiceMath::Gum::Error::NoConvergence->throw('coverage region factor iteration');
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::Coverage - coverage factors, probabilities and expanded uncertainty

=head1 SYNOPSIS

    use Math::RiceMath::Gum qw(coverage_factor);
    my $k = coverage_factor( 0.95, 10 );

=head1 DESCRIPTION

Port of the Rust module C<coverage>, in the same order of operations. See L<Math::RiceMath::Gum>.

=head1 FUNCTIONS

=head2 coverage_factor_trapezoidal( $p, $beta )

The factor for probability C<$p> of a symmetric trapezoidal distribution.

=head2 coverage_probability_trapezoidal( $k, $beta )

The probability for factor C<$k> of a symmetric trapezoidal distribution.

=head2 coverage_factor_arcsine( $p )

The factor for probability C<$p> of an arcsine distribution.

=head2 coverage_factor( $p, $nu )

The two-sided factor of the t distribution; infinite C<$nu> is the normal distribution.

=head2 expanded_uncertainty( $u_c, $p, $nu )

C<coverage_factor> times C<$u_c>.

=head2 coverage_probability( $k, $nu )

The two-sided probability for factor C<$k>.

=head2 coverage_region_probability( $k, $m )

The probability of the region of radius C<$k> for C<$m> outputs.

=head2 coverage_region_factor( $p, $m )

The radius for probability C<$p> and C<$m> outputs.

=cut
