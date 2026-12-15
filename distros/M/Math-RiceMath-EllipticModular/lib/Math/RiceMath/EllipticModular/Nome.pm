package Math::RiceMath::EllipticModular::Nome;
use 5.020;
use strict;
use warnings;
## no critic (Subroutines::ProtectPrivateSubs) -- share the existing port validation and rounding helpers
use Exporter                                  qw(import);
use Math::RiceMath::EllipticModular::Complete ();
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(nome parameter_from_nome);
my $PI = 4 * atan2 1, 1;

sub _agm {
    my ( $arithmetic, $geometric ) = @_;
    for ( 1 .. 40 ) {
        my $next = ( $arithmetic + $geometric ) * 0.5;
        return $next if abs( $arithmetic - $geometric ) <= 2**-52 * $arithmetic;
        $geometric  = sqrt( $arithmetic * $geometric );
        $arithmetic = $next;
    }
    return Math::RiceMath::EllipticModular::Complete::_no_conv('the arithmetic-geometric mean');
}

sub nome {
    my ($m) = @_;
    Math::RiceMath::EllipticModular::Complete::_finite_or_bad( 'm', $m );
    Math::RiceMath::EllipticModular::Complete::_range( 'm', $m, 0, 1 );
    return $m if $m == 0 || $m == 1;
    if ( $m <= 0.5 ) {
        my $kp  = sqrt( 1 - $m );
        my $r   = sqrt($kp);
        my $lam = $m / ( 2 * ( 1 + $kp ) * ( ( 1 + $r ) * ( 1 + $r ) ) );
        my $l2  = $lam * $lam;
        my $l4  = $l2 * $l2;
        return $lam * ( 1 + $l4 * ( 2 + $l4 * ( 15 + $l4 * ( 150 + $l4 * 1707 ) ) ) );
    }
    my $g1 = _agm( 1, sqrt( 1 - $m ) );
    my $g2 = _agm( 1, sqrt($m) );
    return Math::RiceMath::EllipticModular::Complete::_value( exp( -$PI * $g1 / $g2 ) );
}

sub parameter_from_nome {
    my ($q) = @_;
    Math::RiceMath::EllipticModular::Complete::_finite_or_bad( 'q', $q );
    Math::RiceMath::EllipticModular::Complete::_range( 'q', $q, 0, 1 );
    return 0 if $q == 0;
    return 1 if $q >= 0.9;
    my ( $p, $t2, $t3, $s2, $s3 ) = ( $q, 1, 1, 1, 1 );
    my $q2 = $q * $q;
    for ( 1 .. 60 ) {
        $t3 *= $p;
        $t2 = $t2 * $p * $q;
        $s2 += $t2;
        $s3 += 2 * $t3;
        if ( $t3 < 2**-52 / 8 ) {
            my $r  = $s2 / $s3;
            my $r2 = $r * $r;
            return Math::RiceMath::EllipticModular::Complete::_value( 16 * $q * ( $r2 * $r2 ) );
        }
        $p *= $q2;
    }
    return Math::RiceMath::EllipticModular::Complete::_no_conv(
        'the theta-null sums of the parameter');
}
1;
__END__
=head1 NAME

Math::RiceMath::EllipticModular::Nome - Real elliptic nome and inverse

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::Nome qw(nome parameter_from_nome);
    my $q = nome(0.5);

=head1 DESCRIPTION

This module is part of L<Math::RiceMath::EllipticModular>. Read that page for the full list of functions, errors and number rules.

=head1 FUNCTIONS

=head2 nome

C<nome(m)> returns the real nome for finite C<m> in [0, 1]. Endpoints are exact.

=head2 parameter_from_nome

C<parameter_from_nome(q)> returns the parameter for finite C<q> in [0, 1].
At C<q E<gt>= 0.9> it rounds to 1. Invalid inputs throw C<InvalidInput>;
iteration failure throws C<NoConvergence>, and nonfinite results throw C<NoValue>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
