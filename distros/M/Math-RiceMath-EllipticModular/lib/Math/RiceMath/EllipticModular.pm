package Math::RiceMath::EllipticModular;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);
use Math::RiceMath::EllipticModular::Error;
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::Complete qw(ellipk ellipe carlson_rf carlson_rd carlson_rc
    ellipf ellipe_incomplete carlson_rj carlson_rg ellippi ellippi_incomplete);

use Math::RiceMath::EllipticModular::Jacobi
    qw(jacobi_sn_cn_dn jacobi_sn jacobi_cn jacobi_dn jacobi_sn_cn_dn_any_m
    jacobi_sn_any_m jacobi_cn_any_m jacobi_dn_any_m jacobi_am jacobi_arcsn jacobi_arccn
    jacobi_arcdn jacobi_epsilon jacobi_zeta);
use Math::RiceMath::EllipticModular::JacobiComplex
    qw(jacobi_sn_cn_dn_complex jacobi_sn_complex jacobi_cn_complex jacobi_dn_complex);
use Math::RiceMath::EllipticModular::ModularGroup qw(reduce_tau);
use Math::RiceMath::EllipticModular::Eta          qw(dedekind_eta eisenstein_e2);

use Math::RiceMath::EllipticModular::Nome  qw(nome parameter_from_nome);
use Math::RiceMath::EllipticModular::Theta qw(theta1 theta2 theta3 theta4
    theta1_prime theta2_prime theta3_prime theta4_prime theta_tau);

use Math::RiceMath::EllipticModular::Modular
    qw(eisenstein_e4 eisenstein_e6 modular_discriminant klein_j
    weierstrass_g2 weierstrass_g3 weierstrass_p weierstrass_p_prime weierstrass_zeta weierstrass_sigma);

our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(eisenstein_e4 eisenstein_e6 modular_discriminant klein_j
    weierstrass_g2 weierstrass_g3 weierstrass_p weierstrass_p_prime weierstrass_zeta weierstrass_sigma
    Error Complex Complete ellipk ellipe carlson_rf carlson_rd carlson_rc
    ellipf ellipe_incomplete carlson_rj carlson_rg ellippi ellippi_incomplete
    jacobi_sn_cn_dn jacobi_sn jacobi_cn jacobi_dn jacobi_sn_cn_dn_any_m
    jacobi_sn_any_m jacobi_cn_any_m jacobi_dn_any_m jacobi_am jacobi_arcsn jacobi_arccn
    jacobi_arcdn jacobi_epsilon jacobi_zeta
    jacobi_sn_cn_dn_complex jacobi_sn_complex jacobi_cn_complex jacobi_dn_complex
    reduce_tau dedekind_eta eisenstein_e2 nome parameter_from_nome
    theta1 theta2 theta3 theta4 theta1_prime theta2_prime theta3_prime theta4_prime theta_tau);

sub Error    { return 'Math::RiceMath::EllipticModular::Error' }
sub Complex  { return 'Math::RiceMath::EllipticModular::Complex' }
sub Complete { return 'Math::RiceMath::EllipticModular::Complete' }

1;

__END__

=head1 NAME

Math::RiceMath::EllipticModular - Pure-Perl elliptic integrals, Jacobi, theta, modular and Weierstrass functions

=head1 VERSION

This document describes version v0.1.1.

=head1 SYNOPSIS

    use strict;
    use warnings;
    use Math::RiceMath::EllipticModular qw(ellipk jacobi_sn_cn_dn nome);

    printf "ellipk(0.5) = %.12f\n", ellipk(0.5);

    my ( $sn, $cn, $dn ) = jacobi_sn_cn_dn( 0.5, 0.5 );
    printf "sn, cn, dn = %.9f %.9f %.9f\n", $sn, $cn, $dn;

    printf "nome(0.5) = %.12f\n", nome(0.5);

    # Output:
    # ellipk(0.5) = 1.854074677301
    # sn, cn, dn = 0.470750474 0.882266395 0.942972426
    # nome(0.5) = 0.043213918264

=head1 DESCRIPTION

This library calculates a group of special math functions. They are called
elliptic functions, theta functions and modular functions. You give the
library a number. It gives back the value, or a clear error when the input is
not valid.

The module is pure Perl. It needs Perl 5.20 or newer. It has no runtime
dependency outside the Perl core. It works with ordinary Perl numbers (double
precision). It has no single-precision mode.

=head1 INSTALLATION

Install the module from CPAN with this command:

    cpanm Math::RiceMath::EllipticModular

It needs Perl 5.20 or newer. To build from a checkout, run C<perl Makefile.PL>,
C<make>, C<make test> and C<make install> in the C<perl> directory. The tests
need Test2::V0. The module itself does not need it.

=head1 EXPORTS

Nothing is exported by default. Name each function that you want in the import
line. All names in C<@EXPORT_OK> can be imported:

    use Math::RiceMath::EllipticModular qw(ellipk);

=head1 FUNCTIONS

Arguments are in call order. Real values are Perl numbers. Complex values are
C<Math::RiceMath::EllipticModular::Complex> objects. Make one with
C<< $class->new($re, $im) >>, where C<$class> is
C<< Math::RiceMath::EllipticModular->Complex >>. Read it with C<< ->re >> and
C<< ->im >>. Tuple results are Perl lists: call them in list context. The
parameter is B<m = k squared>, not the modulus k. Angles are in radians. All
numeric inputs must be finite.

=head2 Error

Gives the class name of the base error class, C<Math::RiceMath::EllipticModular::Error>.
Call it as C<< Math::RiceMath::EllipticModular->Error >>. It takes no input and throws no error.

=head2 Complex

Gives the class name of the complex number class, C<Math::RiceMath::EllipticModular::Complex>.
Call it as C<< Math::RiceMath::EllipticModular->Complex >>. It takes no input and throws no error.

=head2 Complete

Gives the class name of the module with the complete and incomplete integrals,
C<Math::RiceMath::EllipticModular::Complete>. It takes no input and throws no error.

=head2 eisenstein_e4

Tells you the Eisenstein series E4 at C<tau>. You need it when you build the j-invariant or the shape of a lattice.

Call form:

    my $v = eisenstein_e4($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object: Eisenstein E4.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)> after a reduction of C<tau>.

Example:

    use Math::RiceMath::EllipticModular qw(eisenstein_e4);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = eisenstein_e4($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 1.103384897 +0.075558023i

=head2 eisenstein_e6

Tells you the Eisenstein series E6 at C<tau>. You need it next to E4 for the shape of a lattice.

Call form:

    my $v = eisenstein_e6($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object: Eisenstein E6.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)> after a reduction of C<tau>.

Example:

    use Math::RiceMath::EllipticModular qw(eisenstein_e6);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = eisenstein_e6($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.781840911 -0.161937104i

=head2 modular_discriminant

Tells you the modular discriminant at C<tau>. It is zero nowhere in the upper half plane, so you can divide by it.

Call form:

    my $v = modular_discriminant($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object: discriminant.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)> after a reduction of C<tau>.

Example:

    use Math::RiceMath::EllipticModular qw(modular_discriminant);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = modular_discriminant($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.000427879 +0.000305991i

=head2 klein_j

Tells you the Klein j-invariant at C<tau>. You need it to know if two lattices have the same shape: equal shapes give equal j.

Call form:

    my $v = klein_j($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object: Klein j.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)> after a reduction of C<tau>.

Example:

    use Math::RiceMath::EllipticModular qw(klein_j);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = klein_j($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 2352.654261183 -1038.509453250i

=head2 weierstrass_g2

Gives the lattice invariant g2 of the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_g2($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Eisenstein series E4 or E6 with a scale factor.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_g2);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_g2($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 143.306293222 +9.813384481i

=head2 weierstrass_g3

Gives the lattice invariant g3 of the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_g3($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Eisenstein series E4 or E6 with a scale factor.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_g3);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_g3($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 222.712119334 -46.128765036i

=head2 weierstrass_p

Gives the Weierstrass function p for the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_p($z, $tau);

Inputs:

C<z> - Complex object. point. Limits: both parts finite.

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Theta functions of the lattice.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_p);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_p($c->new(0.3, 0.1), $c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 8.572217737 -5.442989228i

=head2 weierstrass_p_prime

Gives the derivative of p with respect to z for the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_p_prime($z, $tau);

Inputs:

C<z> - Complex object. point. Limits: both parts finite.

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Theta functions of the lattice.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_p_prime);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_p_prime($c->new(0.3, 0.1), $c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => -31.140759444 +54.792512995i

=head2 weierstrass_zeta

Gives the Weierstrass zeta function for the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_zeta($z, $tau);

Inputs:

C<z> - Complex object. point. Limits: both parts finite.

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Theta functions of the lattice.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_zeta);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_zeta($c->new(0.3, 0.1), $c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 2.961035419 -1.070657982i

=head2 weierstrass_sigma

Gives the Weierstrass sigma function, scaled so that sigma(z) is close to z near 0 for the lattice with periods 1 and C<tau>.

Call form:

    my $v = weierstrass_sigma($z, $tau);

Inputs:

C<z> - Complex object. point. Limits: both parts finite.

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Theta functions of the lattice.

Example:

    use Math::RiceMath::EllipticModular qw(weierstrass_sigma);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = weierstrass_sigma($c->new(0.3, 0.1), $c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.300244257 +0.098041555i

=head2 ellipk

Gives the quarter length of the swing path for a pendulum, in a scaled form. You need it when a problem has an ellipse shape or a large swing. The answer is the complete elliptic integral of the first kind, K.

Call form:

    my $k = ellipk($m);

Inputs:

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, at most 1.

Returns: Number. Greater than 0. It is pi/2 when C<m> is 0.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. K(1) is infinite. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Arithmetic-geometric mean (AGM).

Example:

    use Math::RiceMath::EllipticModular qw(ellipk);
    printf "%.12f\n", ellipk(0.5);
    # => 1.854074677301

=head2 ellipe

Gives the arc length of an ellipse, in a scaled form. You need it when you must find how long the curve of an ellipse is. The answer is the complete elliptic integral of the second kind, E.

Call form:

    my $e = ellipe($m);

Inputs:

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, at most 1.

Returns: Number. It is pi/2 when C<m> is 0 and 1 when C<m> is 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: AGM with a running sum.

Example:

    use Math::RiceMath::EllipticModular qw(ellipe);
    printf "%.12f\n", ellipe(0.5);
    # => 1.350643881048

=head2 carlson_rf

Gives the Carlson symmetric integral RF. You need it as a building block for the other elliptic integrals.

Call form:

    my $v = carlson_rf($x, $y, $z);

Inputs:

C<x> - number. argument. Limits: finite, at least 0, see Errors.

C<y> - number. argument. Limits: finite, at least 0, see Errors.

C<z> - number. argument. Limits: finite, at least 0, see Errors.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Duplication (repeated averaging).

Example:

    use Math::RiceMath::EllipticModular qw(carlson_rf);
    printf "%.12f\n", carlson_rf(1, 2, 3);
    # => 0.726945935469

=head2 carlson_rd

Gives the Carlson symmetric integral RD. You need it as a building block for the other elliptic integrals.

Call form:

    my $v = carlson_rd($x, $y, $z);

Inputs:

C<x> - number. argument. Limits: finite, at least 0, see Errors.

C<y> - number. argument. Limits: finite, at least 0, see Errors.

C<z> - number. argument. Limits: finite, at least 0, see Errors.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Duplication (repeated averaging).

Example:

    use Math::RiceMath::EllipticModular qw(carlson_rd);
    printf "%.12f\n", carlson_rd(1, 2, 3);
    # => 0.290460281029

=head2 carlson_rc

Gives the Carlson degenerate integral RC. You need it when two of the three arguments of RF are equal.

Call form:

    my $v = carlson_rc($x, $y);

Inputs:

C<x> - number. argument. Limits: finite, at least 0.

C<y> - number. argument. Limits: finite, not 0; a negative y gives the principal value.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Duplication (repeated averaging).

Example:

    use Math::RiceMath::EllipticModular qw(carlson_rc);
    printf "%.12f\n", carlson_rc(1, 2);
    # => 0.785398163397

=head2 ellipf

Gives the incomplete elliptic integral of the first kind, F(phi given m). You need it for an arc of an ellipse that is not a full quarter.

Call form:

    my $v = ellipf($phi, $m);

Inputs:

C<phi> - number. amplitude angle. Limits: finite.

C<m> - number. parameter. Limits: finite, at most 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Carlson RF, with a shift by whole half turns.

Example:

    use Math::RiceMath::EllipticModular qw(ellipf);
    printf "%.12f\n", ellipf(0.5, 0.5);
    # => 0.510467135628

=head2 ellipe_incomplete

Gives the incomplete elliptic integral of the second kind, E(phi given m). You need it for the length of a part of an ellipse.

Call form:

    my $v = ellipe_incomplete($phi, $m);

Inputs:

C<phi> - number. amplitude angle. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, at most 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Carlson RF and RD.

Example:

    use Math::RiceMath::EllipticModular qw(ellipe_incomplete);
    printf "%.12f\n", ellipe_incomplete(0.5, 0.5);
    # => 0.489910959793

=head2 carlson_rj

Gives the Carlson symmetric integral RJ. You need it as a building block for the third-kind integrals.

Call form:

    my $v = carlson_rj($x, $y, $z, $p);

Inputs:

C<x> - number. argument. Limits: finite, at least 0, see Errors.

C<y> - number. argument. Limits: finite, at least 0, see Errors.

C<z> - number. argument. Limits: finite, at least 0, see Errors.

C<p> - number. argument. Limits: finite, not 0.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Duplication (repeated averaging).

Example:

    use Math::RiceMath::EllipticModular qw(carlson_rj);
    printf "%.12f\n", carlson_rj(1, 2, 3, 4);
    # => 0.239848099750

=head2 carlson_rg

Gives the Carlson symmetric integral RG. You need it as a building block for the other elliptic integrals.

Call form:

    my $v = carlson_rg($x, $y, $z);

Inputs:

C<x> - number. argument. Limits: finite, at least 0, see Errors.

C<y> - number. argument. Limits: finite, at least 0, see Errors.

C<z> - number. argument. Limits: finite, at least 0, see Errors.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: A sum of RF and RD terms.

Example:

    use Math::RiceMath::EllipticModular qw(carlson_rg);
    printf "%.12f\n", carlson_rg(1, 2, 3);
    # => 1.401847099991

=head2 ellippi

Gives the complete elliptic integral of the third kind, Pi(n given m).

Call form:

    my $v = ellippi($n, $m);

Inputs:

C<n> - number. characteristic. Limits: finite, n E<lt> 1.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, at most 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Carlson RF and RJ.

Example:

    use Math::RiceMath::EllipticModular qw(ellippi);
    printf "%.12f\n", ellippi(0.25, 0.5);
    # => 2.167619360767

=head2 ellippi_incomplete

Gives the incomplete elliptic integral of the third kind, Pi(n; phi given m).

Call form:

    my $v = ellippi_incomplete($n, $phi, $m);

Inputs:

C<n> - number. characteristic. Limits: finite.

C<phi> - number. amplitude angle. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, at most 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Carlson RF and RJ.

Example:

    use Math::RiceMath::EllipticModular qw(ellippi_incomplete);
    printf "%.12f\n", ellippi_incomplete(0.25, 0.5, 0.5);
    # => 0.521123122664

=head2 jacobi_sn_cn_dn

Gives the three Jacobi values for one input, in one call. You need it when you want more than one of sn, cn and dn, because it costs less than three calls.

Call form:

    my ($sn, $cn, $dn) = jacobi_sn_cn_dn($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: List of three numbers: sn, cn, dn. Call in list context.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: AGM descent (Landen steps), then a back-step.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn_cn_dn);
    my ($sn, $cn, $dn) = jacobi_sn_cn_dn(0.5, 0.5);
    printf "%.9f %.9f %.9f\n", $sn, $cn, $dn;
    # => 0.470750474 0.882266395 0.942972426

=head2 jacobi_sn

Tells you the sine-like Jacobi value. You need it when you track the position of a swinging pendulum.

Call form:

    my $v = jacobi_sn($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number: number sn(u given m), from -1 to 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: The same AGM descent as C<jacobi_sn_cn_dn>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn);
    printf "%.9f\n", jacobi_sn(0.5, 0.5);
    # => 0.470750474

=head2 jacobi_cn

Tells you the cosine-like Jacobi value. You need it when you want the other part of the swing, next to sn.

Call form:

    my $v = jacobi_cn($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number: number cn(u given m), from -1 to 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: The same AGM descent as C<jacobi_sn_cn_dn>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_cn);
    printf "%.9f\n", jacobi_cn(0.5, 0.5);
    # => 0.882266395

=head2 jacobi_dn

Tells you the third Jacobi value, dn. You need it when a formula asks for the rate of change of the angle.

Call form:

    my $v = jacobi_dn($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number: number dn(u given m), at most 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: The same AGM descent as C<jacobi_sn_cn_dn>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_dn);
    printf "%.9f\n", jacobi_dn(0.5, 0.5);
    # => 0.942972426

=head2 jacobi_sn_cn_dn_any_m

Gives sn, cn and dn for any finite C<m>, in one call.

Call form:

    my ($sn, $cn, $dn) = jacobi_sn_cn_dn_any_m($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k. Limits: any finite number.

Returns: List of three numbers: sn, cn, dn. Call in list context.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: A transformation of C<m> to the range 0 to 1.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn_cn_dn_any_m);
    my ($sn, $cn, $dn) = jacobi_sn_cn_dn_any_m(0.5, 1.5);
    printf "%.9f %.9f %.9f\n", $sn, $cn, $dn;
    # => 0.453527910 0.891242074 0.831545941

=head2 jacobi_sn_any_m

Gives the Jacobi function sn for any finite C<m>, also below 0 and above 1.

Call form:

    my $v = jacobi_sn_any_m($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k. Limits: any finite number.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: A transformation of C<m> to the range 0 to 1.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn_any_m);
    printf "%.9f\n", jacobi_sn_any_m(0.5, 1.5);
    # => 0.453527910

=head2 jacobi_cn_any_m

Gives the Jacobi function cn for any finite C<m>, also below 0 and above 1.

Call form:

    my $v = jacobi_cn_any_m($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k. Limits: any finite number.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: A transformation of C<m> to the range 0 to 1.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_cn_any_m);
    printf "%.9f\n", jacobi_cn_any_m(0.5, 1.5);
    # => 0.891242074

=head2 jacobi_dn_any_m

Gives the Jacobi function dn for any finite C<m>, also below 0 and above 1.

Call form:

    my $v = jacobi_dn_any_m($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k. Limits: any finite number.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: A transformation of C<m> to the range 0 to 1.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_dn_any_m);
    printf "%.9f\n", jacobi_dn_any_m(0.5, 1.5);
    # => 0.831545941

=head2 jacobi_am

Tells you the angle of the swing, in radians, that matches the input C<u>. You need it when you want an angle and not a position.

Call form:

    my $a = jacobi_am($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number: the amplitude, in radian. It keeps growing with C<u>.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Arc tangent of sn and cn, with the turns counted.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_am);
    printf "%.9f\n", jacobi_am(0.5, 0.5);
    # => 0.490141205

=head2 jacobi_arcsn

Gives the principal inverse of the Jacobi function sn. You need it to find C<u> from a known value.

Call form:

    my $u = jacobi_arcsn($x, $m);

Inputs:

C<x> - number. value of the function. Limits: x from -1 to 1.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number C<u> in the range [-K, K] (K is the complete integral ellipk(m)).

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Carlson RF.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_arcsn);
    printf "%.9f\n", jacobi_arcsn(0.5, 0.5);
    # => 0.535622733

=head2 jacobi_arccn

Gives the principal inverse of the Jacobi function cn. You need it to find C<u> from a known value.

Call form:

    my $u = jacobi_arccn($x, $m);

Inputs:

C<x> - number. value of the function. Limits: x from -1 to 1.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number C<u> in the range [0, 2K] (K is the complete integral ellipk(m)).

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Carlson RF.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_arccn);
    printf "%.9f\n", jacobi_arccn(0.5, 0.5);
    # => 1.142429058

=head2 jacobi_arcdn

Gives the principal inverse of the Jacobi function dn. You need it to find C<u> from a known value.

Call form:

    my $u = jacobi_arcdn($x, $m);

Inputs:

C<x> - number. value of the function. Limits: sqrt(1-m) E<lt>= x E<lt>= 1, and 0 E<lt> m E<lt>= 1.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number C<u> in the range [0, K] (K is the complete integral ellipk(m)).

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Carlson RF.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_arcdn);
    printf "%.9f\n", jacobi_arcdn(0.9, 0.5);
    # => 0.688792792

=head2 jacobi_epsilon

Gives E(am(u given m) given m), the Jacobi epsilon function.

Call form:

    my $v = jacobi_epsilon($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Carlson integrals with whole periods taken out.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_epsilon);
    printf "%.9f\n", jacobi_epsilon(0.5, 0.5);
    # => 0.480625146

=head2 jacobi_zeta

Gives the Jacobi zeta function Z(u given m).

Call form:

    my $v = jacobi_zeta($u, $m);

Inputs:

C<u> - number. argument of the Jacobi function. Limits: finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: epsilon(u) - E(m) u / K(m).

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_zeta);
    printf "%.9f\n", jacobi_zeta(0.5, 0.5);
    # => 0.116388501

=head2 jacobi_sn_cn_dn_complex

Gives the three Jacobi values for a complex input, in one call. You need it when your input has two parts, for example in a wave problem.

Call form:

    my ($sn, $cn, $dn) = jacobi_sn_cn_dn_complex($z, $m);

Inputs:

C<z> - Complex object. complex argument. Limits: both parts finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: List of three C<Complex> objects: sn, cn, dn.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: Addition formula over a real and an imaginary part.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn_cn_dn_complex);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my ($sn) = jacobi_sn_cn_dn_complex($c->new(0.5, 0.25), 0.5);
    printf "%.9f %+.9fi\n", $sn->re, $sn->im;
    # => 0.489963904 +0.209795505i

=head2 jacobi_sn_complex

Tells you the sine-like Jacobi value for a complex input. You need it when the input is a complex number and you want only sn.

Call form:

    my $v = jacobi_sn_complex($z, $m);

Inputs:

C<z> - Complex object. complex argument. Limits: both parts finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: The same method as C<jacobi_sn_cn_dn_complex>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_sn_complex);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = jacobi_sn_complex($c->new(0.5, 0.25), 0.5);
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.489963904 +0.209795505i

=head2 jacobi_cn_complex

Tells you the cosine-like Jacobi value for a complex input. You need it when the input is a complex number and you want only cn.

Call form:

    my $v = jacobi_cn_complex($z, $m);

Inputs:

C<z> - Complex object. complex argument. Limits: both parts finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: The same method as C<jacobi_sn_cn_dn_complex>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_cn_complex);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = jacobi_cn_complex($c->new(0.5, 0.25), 0.5);
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.903816538 -0.113731295i

=head2 jacobi_dn_complex

Tells you the third Jacobi value for a complex input. You need it when the input is a complex number and you want only dn.

Call form:

    my $v = jacobi_dn_complex($z, $m);

Inputs:

C<z> - Complex object. complex argument. Limits: both parts finite.

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: The same method as C<jacobi_sn_cn_dn_complex>.

Example:

    use Math::RiceMath::EllipticModular qw(jacobi_dn_complex);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = jacobi_dn_complex($c->new(0.5, 0.25), 0.5);
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.951259143 -0.054029559i

=head2 reduce_tau

Moves C<tau> to the point of the same family that is easiest to use. You need it when you want the small, standard point for C<tau> and the matrix that gets there.

Call form:

    my $r = reduce_tau($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Math::RiceMath::EllipticModular::ModularGroup::Reduced> object. Accessors: C<tau> (a C<Complex> object), C<a>, C<b>, C<c>, C<d> (whole numbers) and C<eta_root> (whole number, 0 to 23).

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value. The point is too far from the origin for exact whole-number steps. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: Shifts and inverts C<tau> until it lies in the fundamental domain.

Example:

    use Math::RiceMath::EllipticModular qw(reduce_tau);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $r = reduce_tau($c->new(2.25, 1));
    printf "%d %d %d %d %d\n", $r->a, $r->b, $r->c, $r->d, $r->eta_root;
    printf "%.6f %+.6fi\n", $r->tau->re, $r->tau->im;
    # => 1 -2 0 1 22
    # => 0.250000 +1.000000i

=head2 dedekind_eta

Tells you the Dedekind eta value at C<tau>. You need it when a number problem or a string model asks for eta.

Call form:

    my $v = dedekind_eta($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object: Dedekind eta.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)> after a reduction of C<tau>.

Example:

    use Math::RiceMath::EllipticModular qw(dedekind_eta);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = dedekind_eta($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.729844359 +0.018883193i

=head2 eisenstein_e2

Gives the quasi-modular Eisenstein series E2.

Call form:

    my $v = eisenstein_e2($tau);

Inputs:

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Series in C<q = exp(2 pi i tau)>.

Example:

    use Math::RiceMath::EllipticModular qw(eisenstein_e2);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $v = eisenstein_e2($c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $v->re, $v->im;
    # => 0.989674054 -0.007517033i

=head2 nome

Turns the parameter C<m> into the nome C<q>. You need it when you know C<m> and must call a theta function.

Call form:

    my $q = nome($m);

Inputs:

C<m> - number. parameter m = k*k, not the modulus k. Limits: finite, 0 to 1.

Returns: Number C<q> from 0 to 1. The ends 0 and 1 give 0 and 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits.

Method: Series for m up to one half, and the complementary parameter above that.

Example:

    use Math::RiceMath::EllipticModular qw(nome);
    printf "%.12f\n", nome(0.5);
    # => 0.043213918264

=head2 parameter_from_nome

Turns the nome C<q> back into the parameter C<m>. You need it when you know C<q> and must call a Jacobi function.

Call form:

    my $m = parameter_from_nome($q);

Inputs:

C<q> - number. nome. Limits: finite, 0 to 1.

Returns: Number C<m> from 0 to 1. A C<q> of 0.9 or more rounds to 1.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<NoConvergence>: the iteration did not settle. Change the input slightly.

Method: Ratio of theta series, then Newton steps.

Example:

    use Math::RiceMath::EllipticModular qw(parameter_from_nome);
    printf "%.12f\n", parameter_from_nome(0.043213918264);
    # => 0.500000000002

=head2 theta1

Tells you the value of the theta function number 1 at the point C<z>. You need it when a formula for heat flow, a wave or a number problem asks for theta 1.

Call form:

    my $t = theta1($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Power series in the nome C<q>.

Example:

    use Math::RiceMath::EllipticModular qw(theta1);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta1($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 0.353519332 +0.117863604i

=head2 theta2

Tells you the value of the theta function number 2 at the point C<z>. You need it when a formula for heat flow, a wave or a number problem asks for theta 2.

Call form:

    my $t = theta2($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Power series in the nome C<q>.

Example:

    use Math::RiceMath::EllipticModular qw(theta2);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta2($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 1.318908313 -0.052397308i

=head2 theta3

Tells you the value of the theta function number 3 at the point C<z>. You need it when a formula for heat flow, a wave or a number problem asks for theta 3.

Call form:

    my $t = theta3($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Power series in the nome C<q>.

Example:

    use Math::RiceMath::EllipticModular qw(theta3);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta3($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 1.338012245 -0.046698857i

=head2 theta4

Tells you the value of the theta function number 4 at the point C<z>. You need it when a formula for heat flow, a wave or a number problem asks for theta 4.

Call form:

    my $t = theta4($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Power series in the nome C<q>.

Example:

    use Math::RiceMath::EllipticModular qw(theta4);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta4($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 0.664494858 +0.044248699i

=head2 theta1_prime

Gives the derivative of theta1 with respect to z.

Call form:

    my $t = theta1_prime($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Term-by-term derivative of the power series.

Example:

    use Math::RiceMath::EllipticModular qw(theta1_prime);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta1_prime($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 1.179882000 -0.001528660i

=head2 theta2_prime

Gives the derivative of theta2 with respect to z.

Call form:

    my $t = theta2_prime($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Term-by-term derivative of the power series.

Example:

    use Math::RiceMath::EllipticModular qw(theta2_prime);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta2_prime($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => -0.529134108 -0.158384290i

=head2 theta3_prime

Gives the derivative of theta3 with respect to z.

Call form:

    my $t = theta3_prime($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Term-by-term derivative of the power series.

Example:

    use Math::RiceMath::EllipticModular qw(theta3_prime);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta3_prime($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => -0.473682808 -0.134840073i

=head2 theta4_prime

Gives the derivative of theta4 with respect to z.

Call form:

    my $t = theta4_prime($z, $q);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<q> - Complex object. nome. Limits: both parts finite; abs(q) E<lt>= 0.6.

Returns: A C<Complex> object.

Errors: C<InvalidInput>: an input is not finite, or is outside the limits above. Give a number inside the limits. C<Unsupported>: the input is valid but beyond a limit of this port. Use a smaller value.

Method: Term-by-term derivative of the power series.

Example:

    use Math::RiceMath::EllipticModular qw(theta4_prime);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = theta4_prime($c->new(0.3, 0.1), $c->new(0.2, 0));
    printf "%.9f %+.9fi\n", $t->re, $t->im;
    # => 0.447888204 +0.131029787i

=head2 theta_tau

Gives all four theta values for a C<tau>, also when the nome is large.

Call form:

    my ($t1, $t2, $t3, $t4) = theta_tau($z, $tau);

Inputs:

C<z> - Complex object. angle variable. Limits: both parts finite.

C<tau> - Complex object. point in the upper half plane. Limits: both parts finite; im E<gt> 0.

Returns: List of four C<Complex> objects: theta1 to theta4.

Errors: C<InvalidInput>: C<tau> is not finite, or its imaginary part is 0 or less. Give a C<tau> with im E<gt> 0. C<NoValue>: the result is a pole or is not finite. Move the input away from the pole.

Method: Modular transformations, then the nome series.

Example:

    use Math::RiceMath::EllipticModular qw(theta_tau);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my ($t1) = theta_tau($c->new(0.3, 0.1), $c->new(0.1, 1.2));
    printf "%.9f %+.9fi\n", $t1->re, $t1->im;
    # => 0.224686337 +0.092225848i

=head2 Reduced::automorphy_factor

Gives the number C<c * tau + d> for the matrix of a reduction. You need it when you must undo or check a reduction by hand.

Call form:

    my $f = $r->automorphy_factor($tau);

Inputs:

C<tau> - Complex object. the original point given to C<reduce_tau>. Limits: both parts finite.

Returns: A C<Complex> object: c*tau + d.

Errors: No error for a finite C<tau>.

Method: Computes c*tau + d with one rounding in the real part.

Example:

    use Math::RiceMath::EllipticModular qw(reduce_tau);
    my $c = Math::RiceMath::EllipticModular->Complex;
    my $t = $c->new(2.25, 1);
    my $f = reduce_tau($t)->automorphy_factor($t);
    printf "%.6f %+.6fi\n", $f->re, $f->im;
    # => 1.000000 +0.000000i



=head1 ERRORS

Each failure throws an object that derives from
C<Math::RiceMath::EllipticModular::Error>. Catch it with C<eval>. Save C<$@> at
once, before another C<eval> can change it. Use C<< ->isa($error_class) >> to
tell a library error from another exception.

The object has these methods: C<kind> (the variant name), C<message> (the
display text, also the string value), C<name> (the input that failed, where one
applies), C<reason> (the cause, in words), C<to_string> (the same as
C<message>) and C<is_error> (true for an object of this class).

=over 4

=item C<Math::RiceMath::EllipticModular::Error::InvalidInput>

Thrown when an input is not finite or is outside the domain, for example
m E<gt> 1 for K.

=item C<Math::RiceMath::EllipticModular::Error::Unsupported>

Thrown for a valid domain beyond a supported limit, for example
0.6 E<lt> abs(q) E<lt> 1 in the nome-based theta functions.

=item C<Math::RiceMath::EllipticModular::Error::NoValue>

Thrown for a pole or a result that is not finite, for example K(1).

=item C<Math::RiceMath::EllipticModular::Error::NoConvergence>

Thrown when an iteration reaches its limit before its stop rule is met.

=back

Example:

    my $error = Math::RiceMath::EllipticModular->Error;
    my $ok    = eval { ellipk(2); 1 };
    if ( !$ok && ref $@ && $@->isa($error) ) {
        printf "error kind %s: %s\n", $@->kind, $@->message;
    }

=head1 NUMBER TYPES AND ACCURACY

Real values are Perl numbers: double precision on a normal Perl. Complex values
are C<Complex> objects with a real and an imaginary part. C<reduce_tau> gives
whole numbers C<a>, C<b>, C<c>, C<d> and C<eta_root>. This module has no
single-precision mode.

The Perl tests compare each function with stored reference values. They use the
same values and tolerances as the Rust library. The largest error is set by
those tolerances. Perl uses its own C<sin>, C<cos>, C<exp> and C<atan2>, so a
result can differ in the last digits between platforms.

=head1 SEE ALSO

L<Math::RiceMath::EllipticModular::Complete>,
L<Math::RiceMath::EllipticModular::Complex>,
L<Math::RiceMath::EllipticModular::Error>,
L<Math::RiceMath::EllipticModular::Eta>,
L<Math::RiceMath::EllipticModular::Jacobi>,
L<Math::RiceMath::EllipticModular::JacobiComplex>,
L<Math::RiceMath::EllipticModular::Modular>,
L<Math::RiceMath::EllipticModular::ModularGroup>,
L<Math::RiceMath::EllipticModular::Nome>,
L<Math::RiceMath::EllipticModular::Theta>,
L<Math::RiceMath>.

L<https://github.com/ricemath/ricemath-elliptic-modular/blob/HEAD/docs/perl.md>

L<https://ricemath.com/>

=head1 SUPPORT

Report bugs at L<https://github.com/ricemath/ricemath-elliptic-modular/issues>.
Read this documentation online at
L<https://metacpan.org/pod/Math::RiceMath::EllipticModular>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright Kevin J. Rice. See L<https://justanyone.com>.

Licensed under MIT OR Apache-2.0, at your option.

=cut
