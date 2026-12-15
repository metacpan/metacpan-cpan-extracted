package Math::RiceMath::Gum::Normal;
use strict;
use warnings;
use POSIX qw(erfc);
use Math::RiceMath::Gum::Combine;
use Math::RiceMath::Gum::Scalar;
my $DIVIDE = Math::RiceMath::Gum::Scalar->can('_divide');
use Exporter 'import';
our @EXPORT_OK = qw(normal_cdf normal_quantile);
my ( $ROUND, $BAD, $VALUE, $FINITE, $EPS )
    = map { Math::RiceMath::Gum::Combine->can($_) } qw(_round _bad _value _finite _epsilon);
our $VERSION = 'v0.1.1';
sub _r { my ($v) = @_; return $ROUND->($v) }

sub normal_cdf {
    my ($z) = @_;
    $BAD->( 'z', 'must not be NaN' ) if $z != $z;
    return $VALUE->( 0.5 * _r( erfc( _r( -$z * _r( sqrt(0.5) ) ) ) ) );
}

sub normal_quantile {
    my ($p) = @_;
    $BAD->( 'p', 'must be finite and strictly between 0 and 1' )
        if !$FINITE->($p) || $p <= 0 || $p >= 1;
    return 0 if $p == 0.5;
    my $upper = $p > 0.5;
    my $q     = $upper ? _r( 1 - $p ) : $p;
    my $log_q = _r( log $q );
    my ( $lo, $hi ) = ( -_r( sqrt( _r( -2 * $log_q ) ) ), 0 );
    my $x              = _r( $lo * 0.5 );
    my $density_factor = _r( 1 / _r( sqrt( _r( 2 * _r( atan2( 0, -1 ) ) ) ) ) );
    my $tol            = 4 * $EPS->();

    for ( 1 .. 100 ) {
        my $cdf      = normal_cdf($x);
        my $residual = $cdf > 0 ? _r( log $cdf ) - $log_q : -( 9**9**9 );
        $residual = _r($residual);
        if   ( $residual < 0 ) { $lo = $x }
        else                   { $hi = $x }
        my $density = _r( _r( exp( _r( _r( -0.5 * $x ) * $x ) ) ) * $density_factor );
        my $step    = _r( $residual * _r( $DIVIDE->( $cdf, $density ) ) );
        return $upper ? -$x : $x if $step == $step && abs($step) <= _r( $tol * abs($x) );
        my $next = _r( $x - $step );
        $next = _r( $lo + _r( _r( $hi - $lo ) * 0.5 ) )
            if $next != $next || $next <= $lo || $next >= $hi;
        return $upper ? -$next : $next if abs( _r( $next - $x ) ) <= _r( $tol * abs($x) );
        $x = $next;
    }
    return Math::RiceMath::Gum::Error::NoConvergence->throw(
        'normal quantile did not converge in 100 steps');
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::Normal - standard normal probabilities and quantiles See L<Math::RiceMath::Gum>.

=cut
