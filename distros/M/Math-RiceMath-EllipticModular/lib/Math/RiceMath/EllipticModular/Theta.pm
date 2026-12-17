package Math::RiceMath::EllipticModular::Theta;
use 5.020;
use strict;
use warnings;
## no critic (Subroutines::ProtectPrivateSubs) -- share the existing port validation and rounding helpers
use Exporter qw(import);
use POSIX    qw(floor);
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::Complete ();
our $VERSION = 'v0.1.2';
our @EXPORT_OK
    = qw(theta1 theta2 theta3 theta4 theta1_prime theta2_prime theta3_prime theta4_prime theta_tau);
my $C  = 'Math::RiceMath::EllipticModular::Complex';
my $E  = 'Math::RiceMath::EllipticModular::Error';
my $PI = 4 * atan2 1, 1;

sub _finite {
    my ( $name, $z ) = @_;
    return $z->is_finite
        || "${E}::InvalidInput"->throw( name => $name, reason => 'must be finite' );
}

sub _value {
    my ($z) = @_;
    return $z if $z->is_finite;
    return "${E}::NoValue"->throw( reason => 'the result is not a finite value of the type' );
}
sub _odd { my ($v) = @_; return $v - 2 * floor( $v * 0.5 ) != 0; }

sub _check {
    my ( $z, $q ) = @_;
    _finite( 'q', $q );
    my $r = $q->abs;
    "${E}::InvalidInput"->throw( name => 'q', reason => 'modulus must be less than one' )
        if $r >= 1;
    _finite( 'z', $z );
    "${E}::Unsupported"->throw( name => 'q', reason => 'modulus exceeds THETA_Q_MAX' ) if $r > 0.6;
    return $r;
}

sub _series {
    my ( $n, $w, $l, $derivative ) = @_;
    my $sum   = $C->from_real( $n <= 2 ? 0 : 1 );
    my $prime = $C->zero;
    for my $term ( 0 .. 199 ) {
        my $j  = $n <= 2 ? $term    : $term + 1;
        my $h  = $n <= 2 ? $j + 0.5 : $j;
        my $e  = $l->scale( $h * $h );
        my $iw = $C->new( 0, 2 * $h )->mul($w);
        my ( $a, $b ) = ( $e->add($iw)->exp, $e->sub($iw)->exp );
        my ( $v, $d )
            = $n == 1
            ? ( $a->sub($b)->mul( $C->new( 0, -1 ) ), $a->add($b)->scale( 2 * $h ) )
            : ( $a->add($b), $a->sub($b)->mul( $C->new( 0, 2 * $h ) ) );
        if ( ( $n == 1 || $n == 4 ) && $j % 2 != 0 ) { $v = $v->neg; $d = $d->neg; }
        $prime = $prime->add($d);
        $sum   = $sum->add($v);
        my $weight = $derivative ? log( 1 + 2 * $h ) : 0;
        return ( $sum, $prime ) if $j >= 1 && -$l->re * $j * ( $j - 1 ) >= 57 * log(2) + $weight;
    }
    return "${E}::NoConvergence"->throw( reason => 'theta series did not converge in 200 terms' );
}

sub _theta {
    my ( $n, $z, $q, $derivative, $factor ) = @_;
    if ( !defined $factor ) {
        my $r = _check( $z, $q );
        return $C->from_real( $derivative || $n <= 2 ? 0 : 1 ) if $r == 0;
    }
    my $l  = defined $factor ? $q : $q->ln;
    my $k  = Math::RiceMath::EllipticModular::Complete::_round( $z->im / -$l->re );
    my $w  = $z->add( $C->new( 0, $k )->mul($l) );
    my $n1 = Math::RiceMath::EllipticModular::Complete::_round( $w->re / $PI );
    $w = $C->new( $w->re - $n1 * $PI, $w->im );
    my ( $sum, $prime ) = _series( $n, $w, $l, $derivative );
    my $f
        = ( $factor // $C->zero )
        ->add( $l->scale( -$k * $k ) )
        ->sub( $C->new( 0, 2 * $k )->mul($w) )->exp;
    $sum = $prime->sub( $C->new( 0, 2 * $k )->mul($sum) ) if $derivative;
    $sum = $sum->neg
        if ( ( $n == 1 || $n == 4 ) && _odd($k) ) != ( ( $n == 1 || $n == 2 ) && _odd($n1) );
    return _value( $f->mul($sum) );
}
sub theta1       { my ( $z, $q ) = @_; return _theta( 1, $z, $q, 0 ); }
sub theta2       { my ( $z, $q ) = @_; return _theta( 2, $z, $q, 0 ); }
sub theta3       { my ( $z, $q ) = @_; return _theta( 3, $z, $q, 0 ); }
sub theta4       { my ( $z, $q ) = @_; return _theta( 4, $z, $q, 0 ); }
sub theta1_prime { my ( $z, $q ) = @_; return _theta( 1, $z, $q, 1 ); }
sub theta2_prime { my ( $z, $q ) = @_; return _theta( 2, $z, $q, 1 ); }
sub theta3_prime { my ( $z, $q ) = @_; return _theta( 3, $z, $q, 1 ); }
sub theta4_prime { my ( $z, $q ) = @_; return _theta( 4, $z, $q, 1 ); }

sub theta_tau {
    my ( $z, $tau ) = @_;
    _finite( 'tau', $tau );
    "${E}::InvalidInput"->throw( name => 'tau', reason => 'imaginary part must be positive' )
        if $tau->im <= 0;
    _finite( 'z', $z );
    my @orders  = ( 1, 2, 3, 4 );
    my @factors = map { $C->zero } @orders;
    my $i       = $C->i;
    for ( 1 .. 64 ) {
        my $shift = Math::RiceMath::EllipticModular::Complete::_round( $tau->re );
        $tau = $C->new( $tau->re - $shift, $tau->im );
        my $residue = $shift - 8 * floor( $shift / 8 );
        for my $j ( 0 .. 3 ) {
            if ( $orders[$j] <= 2 ) {
                $factors[$j] = $factors[$j]->add( $i->scale( $PI * $residue / 4 ) );
            }
            elsif ( _odd($shift) ) { $orders[$j] = 7 - $orders[$j]; }
        }
        return
            map { _theta( $orders[$_], $z, $i->mul( $tau->scale($PI) ), 0, $factors[$_] ) } 0 .. 3
            if $tau->im >= 0.17;
        my $common = $i->neg->mul($tau)->ln->scale(0.5)
            ->neg->sub( $i->mul( $z->div($tau) )->mul( $z->scale( 1 / $PI ) ) );
        for my $j ( 0 .. 3 ) {
            $factors[$j] = $factors[$j]->add($common);
            if    ( $orders[$j] == 1 ) { $factors[$j] = $factors[$j]->add( $i->scale( $PI / 2 ) ); }
            elsif ( $orders[$j] == 2 || $orders[$j] == 4 ) { $orders[$j] = 6 - $orders[$j]; }
        }
        $z   = $z->div($tau);
        $tau = $C->one->neg->div($tau);
        _value($_) for ( $z, $tau, @factors );
    }
    return
        "${E}::Unsupported"->throw( name => 'tau', reason => 'theta reduction exceeded 64 steps' );
}
1;
__END__
=head1 NAME

Math::RiceMath::EllipticModular::Theta - Jacobi theta functions and derivatives

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Theta qw(theta3 theta_tau);

=head1 DESCRIPTION

This module is part of L<Math::RiceMath::EllipticModular>. Read that page for the full list of functions, errors and number rules.

=head1 FUNCTIONS

=head2 theta1, theta2, theta3, theta4

C<thetaN(z, q)> uses finite complex arguments and the principal nome branch,
C<q = exp(i pi tau)>. Requires C<|q| E<lt>= 0.6>.

=head2 theta1_prime, theta2_prime, theta3_prime, theta4_prime

C<thetaN_prime(z, q)> differentiates with respect to C<z>, with the same limits.

=head2 theta_tau

C<theta_tau(z, tau)> returns theta1 through theta4 as a list. Finite complex
C<tau> must have positive imaginary part. Modular transformations preserve the
continuous root C<exp(i pi tau / 4)> and support nomes above 0.6.
Invalid inputs throw C<InvalidInput>, unsupported nomes or reduction limits
throw C<Unsupported>, nonfinite results throw C<NoValue>, and series failure
throws C<NoConvergence>. Input checks follow the Rust order.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
