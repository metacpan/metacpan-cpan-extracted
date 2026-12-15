package Math::RiceMath::Gum::StudentT;
use strict;
use warnings;
use POSIX qw(fma lgamma log1p);
use Math::RiceMath::Gum::Combine;
use Exporter 'import';
our @EXPORT_OK = qw(student_t_cdf student_t_quantile);
our $VERSION   = 'v0.1.1';
my ( $ROUND, $BAD, $VALUE, $FINITE, $EPS )
    = map { Math::RiceMath::Gum::Combine->can($_) } qw(_round _bad _value _finite _epsilon);
my $INF = 9**9**9;
my $PI  = atan2( 0, -1 );

sub _ln { my ($v) = @_; return $v > 0 ? log $v : $v == 0 ? -$INF : $INF - $INF }

sub _log_beta {
    my ($a) = @_;
    return lgamma($a) + lgamma(0.5) - lgamma( $a + 0.5 ) if $a < 16;
    my $r = 1 / $a;
    my $s = $r * $r;
    my $l = $r * (
        -0.125 + $s * (
            1 / 192
                + $s
                * ( -1 / 640 + $s * ( 17 / 14_336 + $s * ( -31 / 18_432 + $s * 691 / 180_224 ) ) )
        )
    );
    return 0.5 * log($PI) - ( 0.5 * _ln($a) + $l );
}

# Compensated pairs [high, low] keep 1 - x accurate in the large-shape fraction.
sub _add {
    my ( $p, $q ) = @_;
    my $s = $p->[0] + $q->[0];
    my $v = $s - $p->[0];
    my $e = ( $p->[0] - ( $s - $v ) ) + ( $q->[0] - $v ) + $p->[1] + $q->[1];
    return [ $s + $e, $e - ( ( $s + $e ) - $s ) ];
}
sub _neg { my ($p) = @_; return [ -$p->[0], -$p->[1] ] }
sub _sub { my ( $p, $q ) = @_; return _add( $p, _neg($q) ) }

sub _mul {
    my ( $p, $q ) = @_;
    my $m = $p->[0] * $q->[0];
    my $e = fma( $p->[0], $q->[0], -$m ) + $p->[0] * $q->[1] + $p->[1] * $q->[0];
    return [ $m + $e, $e - ( ( $m + $e ) - $m ) ];
}

sub _div {
    my ( $p, $q ) = @_;
    my $d = $p->[0] / $q->[0];
    my $r = _sub( $p, _mul( $q, [ $d, 0 ] ) );
    return _add( [ $d, 0 ], [ ( $r->[0] + $r->[1] ) / $q->[0], 0 ] );
}

sub _fraction {
    my ( $a0, $b0, $x0, $y0 ) = @_;
    my $one = [ 1, 0 ];
    my ( $a, $b ) = ( [ $a0, 0 ], [ $b0, 0 ] );
    my $x = $x0 > 0.5 ? _sub( $one, [ $y0, 0 ] ) : [ $x0, 0 ];
    my $c = $one;
    my $d = _div( $one, _sub( $one, _div( _mul( _add( $a, $b ), $x ), _add( $a, $one ) ) ) );
    my $h = $d;

    for my $n ( 1 .. 1000 ) {
        my $m         = [ $n, 0 ];
        my $twice     = _add( $m, $m );
        my $even_term = _div( _mul( _mul( $m, _sub( $b, $m ) ), $x ),
            _mul( _sub( _add( $a, $twice ), $one ), _add( $a, $twice ) ) );
        my $odd_term = _div(
            _neg( _mul( _mul( _add( $a, $m ), _add( _add( $a, $b ), $m ) ), $x ) ),
            _mul( _add( $a, $twice ), _add( _add( $a, $twice ), $one ) )
        );
        for my $coefficient ( $even_term, $odd_term ) {
            $d = _div( $one, _add( $one, _mul( $coefficient, $d ) ) );
            $c = _add( $one, _div( $coefficient, $c ) );
            $h = _mul( $h, _mul( $d, $c ) );
        }
        return $h->[0] if abs( _sub( _mul( $d, $c ), $one )->[0] ) <= 2**-52;
    }
    return Math::RiceMath::Gum::Error::NoConvergence->throw('incomplete beta fraction');
}

# The logarithm of the tail keeps the quantile iteration working below normal tail values.
sub _log_tail {
    my ( $t, $nu ) = @_;
    return -log 2 if $t <= 0;
    my $a         = $nu * 0.5;
    my $log_ratio = 2 * _ln($t) - _ln($nu);
    my $e         = exp( $log_ratio > 0 ? -$log_ratio : $log_ratio );
    my ( $lx, $ly )
        = $log_ratio > 0
        ? ( -$log_ratio - log1p($e), -log1p($e) )
        : ( -log1p($e), $log_ratio - log1p($e) );
    my ( $x, $y ) = ( exp($lx), exp($ly) );
    my $front = $a * $lx + 0.5 * $ly - _log_beta($a);
    my $beta_log
        = $x < ( $a + 1 ) / ( $a + 2.5 )
        ? $front + _ln( _fraction( $a, 0.5, $x, $y ) ) - _ln($a)
        : log1p( -exp( $front + _ln( _fraction( 0.5, $a, $y, $x ) ) + log 2 ) );
    return $beta_log - log 2;
}

sub _check_nu {
    my ($nu) = @_;
    $BAD->( 'nu', 'must be finite and positive' ) if !$FINITE->($nu) || $nu <= 0;
    return;
}

sub student_t_cdf {
    my ( $t, $nu ) = @_;
    $BAD->( 't', 'must not be NaN' ) if $t != $t;
    _check_nu($nu);
    return $VALUE->( $t < 0 ? 0 : 1 ) if !$FINITE->($t);
    my $tail = exp( _log_tail( abs($t), $nu ) );
    return $VALUE->( $t > 0 ? 1 - $tail : $tail );
}

sub _bracket {
    my ( $nu, $target ) = @_;
    my ( $lo, $hi )     = ( 0, 1 );
    my $max = $EPS->() > 2**-40 ? 3.4028234663852886e38 : 1.7976931348623157e308;
    while ( _log_tail( $hi, $nu ) > $target ) {
        ( $lo, $hi ) = ( $hi, $hi * 4 );
        next if $hi <= $max;
        $hi = $max;
        Math::RiceMath::Gum::Error::NoValue->throw('quantile overflows')
            if _log_tail( $hi, $nu ) > $target;
        last;
    }
    return ( $lo, $hi );
}

sub student_t_quantile {
    my ( $p, $nu ) = @_;
    $BAD->( 'p', 'must be finite and strictly between zero and one' )
        if !$FINITE->($p) || $p <= 0 || $p >= 1;
    _check_nu($nu);
    return $VALUE->(0) if $p == 0.5;
    my $q = $ROUND->( $p < 1 - $p ? $p : $ROUND->( 1 - $p ) );
    my ( $target, $lb ) = ( _ln($q), _log_beta( $nu * 0.5 ) );
    my ( $lo, $hi )     = _bracket( $nu, $target );
    my $t = $lo * 0.5 + $hi * 0.5;

    for ( 1 .. 200 ) {
        my $tail = _log_tail( $t, $nu );
        if   ( $tail > $target ) { $lo = $t }
        else                     { $hi = $t }
        my $density = -$lb - 0.5 * _ln($nu) - ( $nu * 0.5 + 0.5 ) * log1p( $t * $t / $nu );
        my $newton  = $t + ( $tail - $target ) * exp( $tail - $density );
        my $next    = $newton > $lo && $newton < $hi ? $newton : $lo * 0.5 + $hi * 0.5;
        return $VALUE->( $p < 0.5 ? -$next : $next ) if abs( $next - $t ) <= 4 * 2**-52 * $t;
        $t = $next;
    }
    return Math::RiceMath::Gum::Error::NoConvergence->throw('quantile iteration');
}
1;
__END__

=head1 NAME

Math::RiceMath::Gum::StudentT - the t distribution function and its quantile

=head1 SYNOPSIS

    use Math::RiceMath::Gum qw(student_t_cdf);
    my $p = student_t_cdf( 2.228_138_851_986, 10 );    # 0.975

=head1 DESCRIPTION

Port of the Rust module C<student_t>, in the same order of operations. See L<Math::RiceMath::Gum>.

=head1 FUNCTIONS

=head2 student_t_cdf( $t, $nu )

P(T <= t) for finite C<$nu> greater than 0. Throws C<InvalidInput> (name C<t> or C<nu>) or C<NoConvergence>.

=head2 student_t_quantile( $p, $nu )

The C<t> with P(T <= t) = C<$p>. Throws C<InvalidInput>, C<NoValue> or C<NoConvergence>.

=cut
