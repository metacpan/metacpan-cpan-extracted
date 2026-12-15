package Math::RiceMath::EllipticModular::Jacobi;
use 5.020;
use strict;
use warnings;
use Exporter                                  qw(import);
use POSIX                                     qw(asin sinh cosh atan ldexp);
use Math::RiceMath::EllipticModular::Complete qw(ellipf ellipe_incomplete ellipe ellipk);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(jacobi_sn_cn_dn jacobi_sn jacobi_cn jacobi_dn jacobi_sn_cn_dn_any_m
    jacobi_sn_any_m jacobi_cn_any_m jacobi_dn_any_m jacobi_am jacobi_arcsn jacobi_arccn
    jacobi_arcdn jacobi_epsilon jacobi_zeta);
my $INF = 9**9**9;
my $E   = 'Math::RiceMath::EllipticModular::Error';

sub _finite {
    my ( $name, $v ) = @_;
    return 1 if $v == $v && $v != $INF && $v != -$INF;
    return "${E}::InvalidInput"->throw( name => $name, reason => 'must be finite' );
}

sub _range {
    my ( $name, $v, $lo, $hi ) = @_;
    return 1 if $v >= $lo && $v <= $hi;
    return "${E}::InvalidInput"->throw(
        name   => $name,
        reason => 'outside the domain of the function'
    );
}

sub _values {
    my ( $u, $m ) = @_;
    _finite( 'm', $m );
    _range( 'm', $m, 0, 1 );
    _finite( 'u', $u );
    if ( $m == 1 ) {
        my $am = atan( sinh($u) );
        my $cn = 1 / cosh($u);
        return ( sin($am), $cn, $cn, $am );
    }
    my ( @mean, @c );
    ( $mean[0], $c[0] ) = ( 1, sqrt($m) );
    my $geom = sqrt( 1 - $m );
    my $n    = 0;
    while ( abs( $c[$n] ) > 2**-52 * $mean[$n] ) {
        $n++;
        "${E}::NoConvergence"->throw( reason => 'the descending Landen transformation' )
            if $n == 30;
        $mean[$n] = ( $mean[ $n - 1 ] + $geom ) * 0.5;
        $c[$n]    = ( $c[ $n - 1 ] * $c[ $n - 1 ] ) / ( 4 * $mean[$n] );
        $geom     = sqrt( $mean[ $n - 1 ] * $geom );
    }
    my $phi = ldexp( $u * $mean[$n], $n );
    for ( my $j = $n; $j >= 1; $j-- ) {
        $phi = ( $phi + asin( $c[$j] / $mean[$j] * sin($phi) ) ) * 0.5;
    }
    my ( $sn, $cn ) = ( sin($phi), cos($phi) );
    return ( $sn, $cn, sqrt( ( 1 - $m ) + $m * $cn * $cn ), $phi );
}
sub jacobi_sn_cn_dn { my ( $u, $m ) = @_; return ( _values( $u, $m ) )[ 0 .. 2 ] }
sub jacobi_sn       { my ( $u, $m ) = @_; return ( _values( $u, $m ) )[0] }
sub jacobi_cn       { my ( $u, $m ) = @_; return ( _values( $u, $m ) )[1] }
sub jacobi_dn       { my ( $u, $m ) = @_; return ( _values( $u, $m ) )[2] }
sub jacobi_am       { my ( $u, $m ) = @_; return ( _values( $u, $m ) )[3] }

sub jacobi_sn_cn_dn_any_m {
    my ( $u, $m ) = @_;
    _finite( 'm', $m );
    _finite( 'u', $u );
    if ( $m > 1 ) {
        my $r = sqrt($m);
        my ( $s, $c, $d ) = jacobi_sn_cn_dn( $u * $r, 1 / $m );
        return ( $s / $r, $d, $c );
    }
    if ( $m < 0 ) {
        my $n = 1 - $m;
        my $r = sqrt($n);
        my ( $s, $c, $d ) = jacobi_sn_cn_dn( $u * $r, -$m / $n );
        return ( $s / ( $d * $r ), $c / $d, 1 / $d );
    }
    return jacobi_sn_cn_dn( $u, $m );
}
sub jacobi_sn_any_m { my ( $u, $m ) = @_; return ( jacobi_sn_cn_dn_any_m( $u, $m ) )[0] }
sub jacobi_cn_any_m { my ( $u, $m ) = @_; return ( jacobi_sn_cn_dn_any_m( $u, $m ) )[1] }
sub jacobi_dn_any_m { my ( $u, $m ) = @_; return ( jacobi_sn_cn_dn_any_m( $u, $m ) )[2] }

sub _inverse {
    my ( $x, $m, $kind ) = @_;
    _finite( 'x', $x );
    _range( 'x', $x, -1, 1 ) if $kind != 2;
    _finite( 'm', $m );
    _range( 'm', $m, 0, 1 );
    return asin($x)                                                                  if $kind == 0;
    return atan2( sqrt( ( 1 - $x ) * ( 1 + $x ) ), $x )                              if $kind == 1;
    "${E}::InvalidInput"->throw( name => 'm', reason => 'm must be greater than 0' ) if $m <= 0;
    _range( 'x', $x, sqrt( 1 - $m ), 1 );
    my $s = sqrt( ( 1 - $x ) * ( 1 + $x ) / $m );
    return asin( $s < 1 ? $s : 1 );
}
sub jacobi_arcsn   { my ( $x, $m ) = @_; return ellipf( _inverse( $x, $m, 0 ), $m ) }
sub jacobi_arccn   { my ( $x, $m ) = @_; return ellipf( _inverse( $x, $m, 1 ), $m ) }
sub jacobi_arcdn   { my ( $x, $m ) = @_; return ellipf( _inverse( $x, $m, 2 ), $m ) }
sub jacobi_epsilon { my ( $u, $m ) = @_; return ellipe_incomplete( jacobi_am( $u, $m ), $m ) }

sub jacobi_zeta {
    my ( $u, $m ) = @_;
    my $eps = jacobi_epsilon( $u, $m );
    return $eps if $m == 1;
    my $ratio = ellipe($m) / ellipk($m);
    return $eps - $u * $ratio;
}
1;
__END__

=head1 NAME

Math::RiceMath::EllipticModular::Jacobi - Real Jacobi elliptic functions

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Jacobi qw(jacobi_sn_cn_dn);
    my ($sn, $cn, $dn) = jacobi_sn_cn_dn(0.3, 0.5);

=head1 DESCRIPTION

Pure-Perl port of C<src/jacobi.rs>, preserving operation order. The parameter
is C<m = k**2>. Standard functions require finite C<u> and C<0 E<lt>= m E<lt>= 1>;
C<_any_m> functions accept every finite parameter. Invalid inputs throw
C<Math::RiceMath::EllipticModular::Error::InvalidInput>, singular inverse values
throw C<NoValue>, and a failed Landen iteration throws C<NoConvergence>.

=head1 FUNCTIONS

=head2 jacobi_sn_cn_dn, jacobi_sn, jacobi_cn, jacobi_dn

C<jacobi_sn_cn_dn(u, m)> returns the list C<(sn, cn, dn)> using descending Landen
iteration. C<jacobi_sn(u, m)>, C<jacobi_cn(u, m)> and C<jacobi_dn(u, m)> select
one component. C<m> is checked before C<u>.

=head2 jacobi_sn_cn_dn_any_m, jacobi_sn_any_m, jacobi_cn_any_m, jacobi_dn_any_m

C<jacobi_sn_cn_dn_any_m(u, m)> returns the list C<(sn, cn, dn)> using reciprocal
and imaginary modulus transformations. C<jacobi_sn_any_m(u, m)>,
C<jacobi_cn_any_m(u, m)> and C<jacobi_dn_any_m(u, m)> select one component.

=head2 jacobi_am

C<jacobi_am(u, m)> returns the continuous amplitude in radians.

=head2 jacobi_arcsn, jacobi_arccn, jacobi_arcdn

C<jacobi_arcsn(x, m)> and C<jacobi_arccn(x, m)> require C<x> in C<[-1, 1]>
and return the principal inverses in C<[-K, K]> and C<[0, 2K]> respectively.
C<jacobi_arcdn(x, m)> requires C<m E<gt> 0> and C<sqrt(1-m) E<lt>= x E<lt>= 1>,
and returns the inverse in C<[0, K]>. Nonfinite C<x> is checked first.

=head2 jacobi_epsilon, jacobi_zeta

C<jacobi_epsilon(u, m)> is C<E(am(u|m)|m)>.
C<jacobi_zeta(u, m)> subtracts C<u E(m)/K(m)>; at C<m = 1> this ratio is zero.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
