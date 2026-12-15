package Math::RiceMath::EllipticModular::JacobiComplex;
use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::Jacobi       qw(jacobi_sn_cn_dn);
use Math::RiceMath::EllipticModular::ModularGroup qw(check_finite_c value_c);
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(jacobi_sn_cn_dn_complex jacobi_sn_complex jacobi_cn_complex jacobi_dn_complex);
my $INF = 9**9**9;
my $E   = 'Math::RiceMath::EllipticModular::Error';
my $C   = 'Math::RiceMath::EllipticModular::Complex';

sub _check_m {
    my ($m) = @_;
    "${E}::InvalidInput"->throw( name => 'm', reason => 'must be finite' )
        if $m != $m || $m == $INF || $m == -$INF;
    "${E}::InvalidInput"->throw( name => 'm', reason => 'outside the domain of the function' )
        if $m < 0 || $m > 1;
    return 1;
}

sub jacobi_sn_cn_dn_complex {
    my ( $z, $m ) = @_;
    _check_m($m);
    check_finite_c( 'z', $z );
    my ( $s,  $c,  $d )  = jacobi_sn_cn_dn( $z->re, $m );
    my ( $s1, $c1, $d1 ) = jacobi_sn_cn_dn( $z->im, 1 - $m );
    my $den = $c1 * $c1 + $m * ( $s * $s ) * ( $s1 * $s1 );
    "${E}::NoValue"->throw( reason => 'a pole of the complex Jacobi functions' ) if $den == 0;
    my $sn = value_c( $C->new( $s * $d1 / $den,       $c * $d * $s1 * $c1 / $den ) );
    my $cn = value_c( $C->new( $c * $c1 / $den,       -( $s * $d * $s1 * $d1 ) / $den ) );
    my $dn = value_c( $C->new( $d * $c1 * $d1 / $den, -( $m * $s * $c * $s1 ) / $den ) );
    return ( $sn, $cn, $dn );
}

sub jacobi_sn_complex { my ( $z, $m ) = @_; return ( jacobi_sn_cn_dn_complex( $z, $m ) )[0] }
sub jacobi_cn_complex { my ( $z, $m ) = @_; return ( jacobi_sn_cn_dn_complex( $z, $m ) )[1] }
sub jacobi_dn_complex { my ( $z, $m ) = @_; return ( jacobi_sn_cn_dn_complex( $z, $m ) )[2] }

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular::JacobiComplex - Jacobi functions of a complex argument

=head1 SYNOPSIS

    use Math::RiceMath::EllipticModular::JacobiComplex qw(jacobi_sn_complex);
    my $sn = jacobi_sn_complex( Math::RiceMath::EllipticModular::Complex->new( 0.5, 0.2 ), 0.3 );

=head1 DESCRIPTION

Port of the Rust C<jacobi_complex> module: the addition formulas with the real functions at
C<Re z> with parameter C<m> and at C<Im z> with C<1 - m>. C<m> must be finite in C<[0, 1]>
and is checked before C<z>.

=head1 FUNCTIONS

=head2 jacobi_sn_cn_dn_complex

C<jacobi_sn_cn_dn_complex($z, $m)> gives the list C<(sn, cn, dn)> of C<Complex> values.
Errors: C<InvalidInput> (C<m> or C<z>), C<NoValue> (a pole or a value not finite),
C<NoConvergence>.

=head2 jacobi_sn_complex

C<jacobi_sn_complex($z, $m)> gives C<sn>.

=head2 jacobi_cn_complex

C<jacobi_cn_complex($z, $m)> gives C<cn>.

=head2 jacobi_dn_complex

C<jacobi_dn_complex($z, $m)> gives C<dn>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 LICENSE

Copyright Kevin J. Rice.

Licensed under MIT OR Apache-2.0, at your option.

=cut
