package Math::RiceMath::Algebras::Dual;
use 5.020;
use strict;
use warnings;
use Exporter                        qw(import);
use POSIX                           ();
use Math::RiceMath::Algebras::Error qw(invalid no_value);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(dual_sin dual_cos dual_tan dual_sinh dual_cosh dual_tanh dual_atan
    dual_sqrt dual_powf dual_asin dual_acos dual_asinh dual_acosh dual_atanh dual_exp_m1
    dual_ln_1p);

my $BIG  = 2**26;    # 1 / sqrt(epsilon) of f64
my $LN2  = log 2;
my $NOFT = 'the result or an intermediate value does not fit the scalar type';

sub _fin { my ($v) = @_; return ( $v - $v ) == 0 ? 1 : 0 }

# A finite value, else NoValue.
sub _real {
    my ($v) = @_;
    return $v if _fin($v);
    return no_value($NOFT)->throw;
}

# A finite quotient; a zero divisor has no value.
sub _quot {
    my ( $x, $y ) = @_;
    return no_value($NOFT)->throw if $y == 0;
    return _real( $x / $y );
}

sub _pair {
    my ( $v, $d ) = @_;
    return [ _real($v), _real($d) ];
}

sub _coef {
    my ($x) = @_;
    invalid( 'x', 'the length must be 2' )->throw if ref $x ne 'ARRAY' || @{$x} != 2;
    invalid( 'x', 'a coefficient is NaN or infinite' )->throw
        if !_fin( $x->[0] ) || !_fin( $x->[1] );
    return @{$x};
}

sub _positive {
    my ($a) = @_;
    return $a if $a > 0;
    return no_value('the derivative does not exist or the power is not real')->throw;
}

sub dual_sin {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    return _pair( sin $a, _real( $b * cos $a ) );
}

sub dual_cos {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    return _pair( cos $a, -_real( $b * sin $a ) );
}

sub dual_tan {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $t = _real( POSIX::tan($a) );
    return _pair( $t, _real( $b * _real( 1 + _real( $t * $t ) ) ) );
}

sub dual_sinh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    return _pair( _real( POSIX::sinh($a) ), _real( $b * _real( POSIX::cosh($a) ) ) );
}

sub dual_cosh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    return _pair( _real( POSIX::cosh($a) ), _real( $b * _real( POSIX::sinh($a) ) ) );
}

sub dual_tanh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $h = _quot( 1, POSIX::cosh($a) );
    return _pair( _real( POSIX::tanh($a) ), _real( $b * _real( $h * $h ) ) );
}

sub dual_atan {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $d;
    if ( abs $a <= 1 ) {
        $d = _quot( 1, _real( 1 + _real( $a * $a ) ) );
    }
    else {
        my $sq = _real( _quot( 1, $a )**2 );
        $d = _quot( $sq, _real( 1 + $sq ) );
    }
    return _pair( _real( atan2 $a, 1 ), _real( $b * $d ) );
}

sub dual_sqrt {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    _positive($a);
    my $s = _real( sqrt $a );
    return _pair( $s, _quot( $b, 2 * $s ) );
}

sub dual_powf {
    my ( $x, $p ) = @_;
    my ( $a, $b ) = _coef($x);
    invalid( 'p', 'must be finite' )->throw if !defined $p || !_fin($p);
    _positive($a);
    my $v = _real( $a**$p );
    return _pair( $v, _real( $b * _real( $p * _quot( $v, $a ) ) ) );
}

sub _root {
    my ($a) = @_;
    _positive( _real( 1 - abs $a ) );
    return _real( sqrt _real( _real( 1 - $a ) * _real( 1 + $a ) ) );
}

sub dual_asin {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $r = _root($a);
    return _pair( _real( atan2 $a, $r ), _quot( $b, $r ) );
}

sub dual_acos {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $r = _root($a);
    return _pair( _real( atan2 $r, $a ), -_quot( $b, $r ) );
}

sub dual_asinh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $t = abs $a;
    my $h = _real( POSIX::hypot( 1, $t ) );
    my $v
        = $t > $BIG
        ? _real( _real( log $t ) + $LN2 )
        : _real( POSIX::log1p( _real( $t + _real( $t * _quot( $t, _real( 1 + $h ) ) ) ) ) );
    $v = $t <= 0 ? $a : $a < 0 ? -$v : $v;
    return _pair( $v, _quot( $b, $h ) );
}

sub dual_acosh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    _positive( _real( $a - 1 ) );
    my ( $v, $d );
    if ( $a > $BIG ) {
        $v = _real( _real( log $a ) + $LN2 );
        $d = _quot( _quot( $b, $a ), _root( _quot( 1, $a ) ) );
    }
    else {
        my $u = $a - 1;
        my $r = _real( ( sqrt $u ) * sqrt _real( $a + 1 ) );
        ( $v, $d ) = ( _real( POSIX::log1p( _real( $u + $r ) ) ), _quot( $b, $r ) );
    }
    return _pair( $v, $d );
}

sub dual_atanh {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $t = abs $a;
    _positive( _real( 1 - $t ) );
    my $d = _quot( _quot( $b, _real( 1 + $t ) ), 1 - $t );
    return _pair( _real( POSIX::atanh($a) ), $d );
}

sub dual_exp_m1 {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    return _pair( _real( POSIX::expm1($a) ), _real( $b * _real( exp $a ) ) );
}

sub dual_ln_1p {
    my ($x) = @_;
    my ( $a, $b ) = _coef($x);
    my $d = _positive( _real( 1 + $a ) );
    return _pair( _real( POSIX::log1p($a) ), _quot( $b, $d ) );
}
1;
__END__

=head1 NAME

Math::RiceMath::Algebras::Dual - elementary functions of dual numbers

=head1 SYNOPSIS

    use Math::RiceMath::Algebras::Dual qw(dual_sin); my ( $s, $d ) = @{ dual_sin( [ 0, 1 ] ) };

=head1 DESCRIPTION

A dual number C<a + b e> with C<e**2 = 0> is the array reference C<[a, b]>. Each function returns a new array reference C<[f(a), b f'(a)]> and follows the operation order of the Rust module. The functions are C<dual_sin>, C<dual_cos>, C<dual_tan>, C<dual_sinh>, C<dual_cosh>, C<dual_tanh>, C<dual_atan>, C<dual_sqrt>, C<dual_asin>, C<dual_acos>, C<dual_asinh>, C<dual_acosh>, C<dual_atanh>, C<dual_exp_m1>, C<dual_ln_1p> (argument C<x>) and C<dual_powf(x, p)>. A NaN or infinite coefficient, or a NaN or infinite C<p>, throws C<InvalidInput> with the name C<x> or C<p>. A result or intermediate value that is not finite, a value outside the domain (C<dual_sqrt> and C<dual_powf> need C<a E<gt> 0>; C<dual_asin>, C<dual_acos> and C<dual_atanh> need C<|a| E<lt> 1>; C<dual_acosh> needs C<a E<gt> 1>; C<dual_ln_1p> needs C<a E<gt> -1>) throws C<NoValue>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>.

=head1 LICENSE

Copyright Kevin J. Rice. Licensed under MIT OR Apache-2.0, at your option.

=cut
