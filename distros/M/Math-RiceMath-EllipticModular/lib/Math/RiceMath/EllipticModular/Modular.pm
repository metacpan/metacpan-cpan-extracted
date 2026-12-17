package Math::RiceMath::EllipticModular::Modular;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use POSIX    qw(round fma);
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::ModularGroup qw(reduce_tau check_finite_c value_c);
use Math::RiceMath::EllipticModular::Eta          qw(eisenstein_e2);
use Math::RiceMath::EllipticModular::Theta        qw(theta1 theta2 theta3 theta4 theta1_prime);
our $VERSION   = 'v0.1.2';
our @EXPORT_OK = qw(eisenstein_e4 eisenstein_e6 modular_discriminant klein_j
    weierstrass_g2 weierstrass_g3 weierstrass_p weierstrass_p_prime weierstrass_zeta weierstrass_sigma);
my $C   = "Math::RiceMath::EllipticModular::Complex";
my $E   = "Math::RiceMath::EllipticModular::Error";
my $PI  = 4 * atan2( 1, 1 );
my $EPS = 2**-52;
sub _nome { my ( $t, $factor ) = @_; return $C->new( -$factor * $t->im, $factor * $t->re )->exp; }

sub _series {
    my ( $q, $k, $c ) = @_;
    my ( $sum, $qn, $an, $aq ) = ( $C->one, $C->one, 1, $q->abs );
    for my $n ( 1 .. 64 ) {
        $qn = $qn->mul($q);
        $an *= $aq;
        my $sigma = 0;
        for my $d ( 1 .. $n ) {
            if ( $n % $d == 0 ) {
                use integer;
                my $power = 1;
                $power *= $d for 1 .. ( $k - 1 );
                $sigma += $power;
            }
        }
        $sum = $sum->add( $qn->scale( $c * $sigma ) );
        my $nk = 1;
        $nk *= $n for 1 .. $k;
        return $sum if $an * $nk * 1024 <= $EPS;
    }
    return "${E}::NoConvergence"->throw( reason => "the Eisenstein series at the reduced point" );
}

sub _product {
    my ($q) = @_;
    my ( $p, $qn ) = ( $C->one, $C->one );
    for ( 1 .. 64 ) {
        $qn = $qn->mul($q);
        $p  = $p->mul( $C->one->sub($qn) );
        if ( $qn->abs <= $EPS / 64 ) {
            my $p2  = $p->mul($p);
            my $p4  = $p2->mul($p2);
            my $p8  = $p4->mul($p4);
            my $p16 = $p8->mul($p8);
            return $q->mul( $p16->mul($p8) );
        }
    }
    return
        "${E}::NoConvergence"->throw( reason => "the discriminant product at the reduced point" );
}

sub _modular {
    my ( $tau, $k ) = @_;
    my $r = reduce_tau($tau);
    my $q = _nome( $r->tau, 2 * $PI );
    if ( $k == 0 ) {
        my $e4 = _series( $q, 4, 240 );
        return value_c( $e4->mul($e4)->mul($e4)->div( _product($q) ) );
    }
    my $s  = $r->automorphy_factor($tau);
    my $s2 = $s->mul($s);
    my $s4 = $s2->mul($s2);
    return value_c( _series( $q, 4,  240 )->div($s4) )                       if $k == 4;
    return value_c( _series( $q, 6, -504 )->div( $s2->mul($s2)->mul($s2) ) ) if $k == 6;
    return value_c( _product($q)->div( $s4->mul($s4)->mul($s4) ) );
}
sub eisenstein_e4        { my ($tau) = @_; return _modular( $tau, 4 ); }
sub eisenstein_e6        { my ($tau) = @_; return _modular( $tau, 6 ); }
sub modular_discriminant { my ($tau) = @_; return _modular( $tau, 12 ); }
sub klein_j              { my ($tau) = @_; return _modular( $tau, 0 ); }

sub weierstrass_g2 {
    my ($tau) = @_;
    my $pi2 = $PI * $PI;
    return value_c( eisenstein_e4($tau)->scale( 4 * $pi2 * $pi2 / 3 ) );
}

sub weierstrass_g3 {
    my ($tau) = @_;
    my $pi2 = $PI * $PI;
    return value_c( eisenstein_e6($tau)->scale( 8 * $pi2 * $pi2 * $pi2 / 27 ) );
}

sub _pole {
    my ( $z, $tau ) = @_;
    my $n = round( $z->im / $tau->im );
    my $x = fma( -$n, $tau->re, $z->re );
    return fma( -$n, $tau->im, $z->im ) == 0 && $x == round($x);
}

sub _weierstrass {
    my ( $z, $tau, $derivative ) = @_;
    my $r = reduce_tau($tau);
    check_finite_c( "z", $z );
    my $s = $r->automorphy_factor($tau);
    my $w = value_c( $z->div($s) );
    $w = $w->sub( $r->tau->scale( round( $w->im / $r->tau->im ) ) );
    $w = $C->new( $w->re - round( $w->re ), $w->im );
    my $q = _nome( $r->tau, $PI );
    my $v = $w->scale($PI);
    my $a = theta1( $v, $q );
    "${E}::NoValue"->throw( reason => "a pole of the Weierstrass function" )
        if $a->eq_exact( $C->zero ) || _pole( $z, $tau );
    my $t2  = theta2( $C->zero, $q );
    my $t3  = theta3( $C->zero, $q );
    my $d   = theta4( $v, $q );
    my $pi2 = $PI * $PI;
    my $s2  = $s->mul($s);

    if ($derivative) {
        my $p = $t2->mul($t3)->mul( theta4( $C->zero, $q ) );
        return value_c( $p->mul($p)
                ->mul( theta2( $v, $q ) )
                ->mul( theta3( $v, $q ) )
                ->mul($d)
                ->div( $a->mul($a)->mul($a) )->scale( -2 * $pi2 * $PI )->div( $s2->mul($s) ) );
    }
    my $ratio = $t2->mul($t3)->mul($d)->div($a);
    my $t22   = $t2->mul($t2);
    my $t32   = $t3->mul($t3);
    return value_c(
        $ratio->mul($ratio)->sub( $t22->mul($t22)->add( $t32->mul($t32) )->scale( 1 / 3 ) )
            ->scale($pi2)
            ->div($s2) );
}
sub weierstrass_p       { my ( $z, $tau ) = @_; return _weierstrass( $z, $tau, 0 ); }
sub weierstrass_p_prime { my ( $z, $tau ) = @_; return _weierstrass( $z, $tau, 1 ); }

sub _zeta_sigma {
    my ( $z, $tau, $sigma ) = @_;
    my $r = reduce_tau($tau);
    check_finite_c( "z", $z );
    if ( _pole( $z, $tau ) ) {
        return $C->zero if $sigma;
        return "${E}::NoValue"->throw( reason => "a pole of the Weierstrass zeta function" );
    }
    my $s = $r->automorphy_factor($tau);
    my $w = value_c( $z->div($s) );
    my $q = _nome( $r->tau, $PI );
    my $e = eisenstein_e2( $r->tau )->scale( $PI * $PI / 3 );
    my $v = $w->scale($PI);
    my $a = theta1( $v, $q );
    if ($sigma) {
        my $d = theta1_prime( $C->zero, $q )->scale($PI);
        return value_c( $s->mul( $e->mul($w)->mul($w)->scale(0.5)->exp )->mul($a)->div($d) );
    }
    my $d = theta1_prime( $v, $q );
    return value_c( $e->mul($w)->add( $d->div($a)->scale($PI) )->div($s) );
}
sub weierstrass_zeta  { my ( $z, $tau ) = @_; return _zeta_sigma( $z, $tau, 0 ); }
sub weierstrass_sigma { my ( $z, $tau ) = @_; return _zeta_sigma( $z, $tau, 1 ); }
1;
__END__
=head1 NAME

Math::RiceMath::EllipticModular::Modular - Modular forms and Weierstrass functions

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Modular qw(klein_j weierstrass_p);

=head1 DESCRIPTION

This module is part of L<Math::RiceMath::EllipticModular>. Read that page for the full list of functions, errors and number rules.

=head1 FUNCTIONS

=head2 eisenstein_e4

C<eisenstein_e4(tau)> returns the normalized weight-4 series, C<1 + 240 sum sigma_3(n) q^n>.

=head2 eisenstein_e6

C<eisenstein_e6(tau)> returns the normalized weight-6 series, C<1 - 504 sum sigma_5(n) q^n>.

=head2 modular_discriminant

C<modular_discriminant(tau)> returns C<q prod (1-q^n)^24>, evaluated without cancellation.

=head2 klein_j

C<klein_j(tau)> returns C<E4^3 / Delta>, normalized to 1728 at C<tau = i>.

=head2 weierstrass_g2

C<weierstrass_g2(tau)> returns C<(4 pi^4 / 3) E4>.

=head2 weierstrass_g3

C<weierstrass_g3(tau)> returns C<(8 pi^6 / 27) E6>.

=head2 weierstrass_p

C<weierstrass_p(z, tau)> returns the even elliptic function of periods 1 and C<tau>.

=head2 weierstrass_p_prime

C<weierstrass_p_prime(z, tau)> returns its derivative with respect to C<z>.

=head2 weierstrass_zeta

C<weierstrass_zeta(z, tau)> returns the quasi-periodic zeta function.

=head2 weierstrass_sigma

C<weierstrass_sigma(z, tau)> returns sigma normalized by C<sigma(z) ~ z> at zero.
Lattice points are exact zeros.

=head1 INPUTS AND ERRORS

All inputs are Complex objects. The lattice is C<Z + Z tau>; finite C<tau>
requires positive imaginary part. Modular series use C<q = exp(2 pi i tau)>.
Nonfinite inputs throw C<InvalidInput>. Reduction limits throw C<Unsupported>,
iteration limits throw C<NoConvergence>, and nonfinite results throw C<NoValue>.
The functions p, p_prime and zeta throw C<NoValue> at lattice poles.
No function exports by default. Operations follow the Rust double implementation.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
