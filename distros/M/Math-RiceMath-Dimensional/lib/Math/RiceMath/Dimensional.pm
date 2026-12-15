package Math::RiceMath::Dimensional;

use 5.020;
use strict;
use warnings;
use Exporter qw(import);

use Math::RiceMath::Dimensional::Error;
use Math::RiceMath::Dimensional::Dimension;
use Math::RiceMath::Dimensional::Rational;
use Math::RiceMath::Dimensional::Catalog;
use Math::RiceMath::Dimensional::Convection;
use Math::RiceMath::Dimensional::Flow;
use Math::RiceMath::Dimensional::Forces;
use Math::RiceMath::Dimensional::Heat;
use Math::RiceMath::Dimensional::Mass;

use Math::RiceMath::Dimensional::Matrix;
use Math::RiceMath::Dimensional::Notation;
use Math::RiceMath::Dimensional::Nullspace;
use Math::RiceMath::Dimensional::Pi;
our $VERSION   = 'v0.1.1';
our @EXPORT_OK = qw(
    Math::RiceMath::Dimensional::Pi
    Math::RiceMath::Dimensional::Nullspace
    Math::RiceMath::Dimensional::Notation
    Math::RiceMath::Dimensional::Matrix
    Math::RiceMath::Dimensional::Error
    Math::RiceMath::Dimensional::Dimension
    Math::RiceMath::Dimensional::Rational
    Math::RiceMath::Dimensional::Catalog
    Math::RiceMath::Dimensional::Convection
    Math::RiceMath::Dimensional::Flow
    Math::RiceMath::Dimensional::Forces
    Math::RiceMath::Dimensional::Heat
    Math::RiceMath::Dimensional::Mass
);

1;

__END__

=encoding utf8

=head1 NAME

Math::RiceMath::Dimensional - Dimensionless numbers and exact dimensional analysis

=head1 VERSION

Version v0.1.1.

=head1 SYNOPSIS

 use strict;
 use warnings;
 use Math::RiceMath::Dimensional ();
 use Math::RiceMath::Dimensional::Flow qw(reynolds);
 use Math::RiceMath::Dimensional::Heat qw(prandtl);

 # Test numbers only.
 printf "Re: %.6g\n", reynolds(2, 3, 4, 2);
 printf "Pr: %.6g\n", prandtl(2, 3, 4);

=head1 DESCRIPTION

This library calculates named dimensionless numbers. It also finds exact matrix ranks, integer nullspace vectors and Buckingham pi groups. It can read and write dimension text and match a model measurement to a prototype measurement. It is pure Perl. It has no runtime dependency outside the Perl core. Use one coherent unit system, such as SI. The library supplies no unit conversion factors, material properties or correlations.

=head1 INSTALLATION

Use Perl 5.20 or later. Install with C<cpanm Math::RiceMath::Dimensional>.

=head1 EXPORTS

Nothing is exported by default. Use C<use Math::RiceMath::Dimensional::Flow qw(reynolds mach);> for optional function imports. Each function module lists its optional imports in C<@EXPORT_OK>. The root C<@EXPORT_OK> lists the submodule names documented below. It does not provide function aliases. Load the root with an empty import list, as the SYNOPSIS shows. Use class methods for Dimension and Rational objects.

=head1 FUNCTIONS

All array arguments are array references. Indices start at zero. The examples below use imports from the module named in the call form. C<InvalidInput> and C<NoValue> mean the full error classes in L</ERRORS>. Each float function returns a Perl number. It throws C<InvalidInput> for an invalid domain or C<NoValue> for a nonfinite result. Their results are dimensionless. Zero numerator factors give zero. Float inputs must be finite. Input rule P means greater than zero. N means zero or greater. F permits any sign. Each rule also requires a finite Perl number. Matrix examples use this setup:

 my $D = 'Math::RiceMath::Dimensional::Dimension';
 my @vars = map { $D->named($_) } qw(LENGTH TIME SPEED);
 my @out = (0) x 16;
 my $R = 'Math::RiceMath::Dimensional::Rational';
 my @group = map { $R->from_int($_) } (1, -1, -1);

=head2 Math::RiceMath::Dimensional::Pi

Build exact pi groups and evaluate similarity calculations. See L<Math::RiceMath::Dimensional::Pi>.

=head2 Math::RiceMath::Dimensional::Nullspace

Build primitive integer vectors whose dimensions cancel. See L<Math::RiceMath::Dimensional::Nullspace>.

=head2 Math::RiceMath::Dimensional::Notation

Read and write dimension text. See L<Math::RiceMath::Dimensional::Notation>.

=head2 Math::RiceMath::Dimensional::Matrix

Calculate exact rank, product dimensions and reduced echelon forms. C<Math::RiceMath::Dimensional::Matrix::Echelon-E<gt>new($vars)> uses the limits of C<rank>. Its C<rank> and C<variables> methods return counts. C<pivots> returns an array reference of pivot indices. C<entry($row,$column)> returns a Rational, or zero outside the matrix. See L<Math::RiceMath::Dimensional::Matrix>.

=head2 Math::RiceMath::Dimensional::Error

Catch typed errors. The methods are described in L</ERRORS>. See L<Math::RiceMath::Dimensional::Error>.

=head2 Math::RiceMath::Dimensional::Dimension

Store seven integer base powers in M, L, T, I, temperature, amount and luminous intensity order. Call C<< $D->new(0,1,0,0,0,0,0) >> to make a length. Use seven i32 powers. C<product>, C<quotient> and C<power> return Dimension objects and throw C<NoValue> on i32 overflow. C<named> accepts a name from C<names>. C<is_dimensionless> and C<equals> return booleans. See L<Math::RiceMath::Dimensional::Dimension>.

=head2 Math::RiceMath::Dimensional::Rational

Store reduced exact fractions with positive denominators and i64 parts. Call C<< $R->new(1,2) >> to make one half. C<from_int> accepts an i64 integer. C<zero> and C<one> construct constants. C<numer> and C<denom> return integer parts. C<is_zero>, C<is_integer> and C<equals> return booleans. C<to_string> returns integer text or C<p/q>. C<checked_add>, C<checked_sub>, C<checked_mul>, C<checked_div> and C<checked_neg> return Rational objects. A zero divisor throws C<InvalidInput>. An out-of-range reduced result throws C<NoValue>. C<sub_mul($factor,$pivot)> computes self minus factor times pivot with checked i128 intermediate values. See L<Math::RiceMath::Dimensional::Rational>.

=head2 Math::RiceMath::Dimensional::Catalog

Look up definitions and factor dimensions. Number hashes have C<symbol>, C<name>, C<function>, C<definition>, C<denominator> and C<factors>. Factor hashes have C<name>, C<exponent> and C<dimension>. Divide factor powers by the Number denominator. See L<Math::RiceMath::Dimensional::Catalog>.

=head2 Math::RiceMath::Dimensional::Convection

Calculate dimensionless numbers for motion caused by heating. See L<Math::RiceMath::Dimensional::Convection>.

=head2 Math::RiceMath::Dimensional::Flow

Calculate dimensionless numbers for fluid motion. See L<Math::RiceMath::Dimensional::Flow>.

=head2 Math::RiceMath::Dimensional::Forces

Calculate dimensionless numbers for forces and motion. See L<Math::RiceMath::Dimensional::Forces>.

=head2 Math::RiceMath::Dimensional::Heat

Calculate dimensionless numbers for heat transfer. See L<Math::RiceMath::Dimensional::Heat>.

=head2 Math::RiceMath::Dimensional::Mass

Calculate dimensionless numbers for substance transfer and reaction. See L<Math::RiceMath::Dimensional::Mass>.

=head2 reynolds

Compares the tendency of a flow to keep moving with its resistance to flow. Call C<Math::RiceMath::Dimensional::Flow::reynolds($rho, $v, $l, $mu)>. Inputs: C<rho> P; C<v> N; C<l> P; C<mu> P. Example: C<< print reynolds(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 reynolds_kinematic

Compares the tendency of a flow to keep moving with its resistance to flow. Call C<Math::RiceMath::Dimensional::Flow::reynolds_kinematic($v, $l, $nu)>. Inputs: C<v> N; C<l> P; C<nu> P. Example: C<< print reynolds_kinematic(2.0, 3.0, 4.0), "\n"; >>.

=head2 mach

Compares the speed of a flow with the speed of sound. Call C<Math::RiceMath::Dimensional::Flow::mach($v, $c)>. Inputs: C<v> N; C<c> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print mach(2.0, 3.0), "\n"; >>.

=head2 froude

Compares flow motion with the effect of gravity. Call C<Math::RiceMath::Dimensional::Flow::froude($v, $g, $l)>. Inputs: C<v> N; C<g> P; C<l> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print froude(2.0, 3.0, 4.0), "\n"; >>.

=head2 euler

Compares a pressure difference with the effect of flow motion. Call C<Math::RiceMath::Dimensional::Flow::euler($dp, $rho, $v)>. Inputs: C<dp> F; C<rho> P; C<v> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print euler(2.0, 3.0, 4.0), "\n"; >>.

=head2 strouhal

Compares the rate of a repeated motion with the time for flow to pass a length. Call C<Math::RiceMath::Dimensional::Forces::strouhal($f, $l, $v)>. Inputs: C<f> N; C<l> P; C<v> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print strouhal(2.0, 3.0, 4.0), "\n"; >>.

=head2 knudsen

Compares the distance a molecule travels between collisions with the size of a passage. Call C<Math::RiceMath::Dimensional::Forces::knudsen($lambda, $l)>. Inputs: C<lambda> P; C<l> P. Example: C<< print knudsen(2.0, 3.0), "\n"; >>.

=head2 weber

Compares flow motion with the force that holds a liquid surface together. Call C<Math::RiceMath::Dimensional::Forces::weber($rho, $v, $l, $sigma)>. Inputs: C<rho> P; C<v> N; C<l> P; C<sigma> P. Example: C<< print weber(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 capillary

Compares resistance to flow with the force that holds a liquid surface together. Call C<Math::RiceMath::Dimensional::Forces::capillary($mu, $v, $sigma)>. Inputs: C<mu> P; C<v> N; C<sigma> P. Example: C<< print capillary(2.0, 3.0, 4.0), "\n"; >>.

=head2 bond

Compares the effect of gravity with the force that holds a liquid surface together. Call C<Math::RiceMath::Dimensional::Forces::bond($drho, $g, $l, $sigma)>. Inputs: C<drho> F; C<g> P; C<l> P; C<sigma> P. Example: C<< print bond(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 archimedes

Compares the force from a density difference with resistance to flow. Call C<Math::RiceMath::Dimensional::Forces::archimedes($rho, $drho, $g, $l, $mu)>. Inputs: C<rho> P; C<drho> F; C<g> P; C<l> P; C<mu> P. Example: C<< print archimedes(2.0, 3.0, 4.0, 2.0, 5.0), "\n"; >>.

=head2 galilei

Compares the effect of gravity with resistance to flow. Call C<Math::RiceMath::Dimensional::Forces::galilei($g, $l, $nu)>. Inputs: C<g> P; C<l> P; C<nu> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print galilei(2.0, 3.0, 4.0), "\n"; >>.

=head2 morton

Combines the effects of gravity, resistance to flow and liquid surface forces. Call C<Math::RiceMath::Dimensional::Forces::morton($g, $mu, $drho, $rho, $sigma)>. Inputs: C<g> P; C<mu> N; C<drho> F; C<rho> P; C<sigma> P. Example: C<< print morton(2.0, 3.0, 4.0, 2.0, 5.0), "\n"; >>.

=head2 ohnesorge

Compares resistance to flow with motion and liquid surface forces. Call C<Math::RiceMath::Dimensional::Forces::ohnesorge($mu, $rho, $sigma, $l)>. Inputs: C<mu> N; C<rho> P; C<sigma> P; C<l> P. Example: C<< print ohnesorge(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 dean

Measures the effect of a bend on flow in a curved pipe. Call C<Math::RiceMath::Dimensional::Forces::dean($rho, $v, $d, $mu, $dc)>. Inputs: C<rho> P; C<v> N; C<d> P; C<mu> P; C<dc> P. Example: C<< print dean(2.0, 3.0, 4.0, 2.0, 5.0), "\n"; >>.

=head2 rossby

Compares flow motion with the turning effect of rotation. Call C<Math::RiceMath::Dimensional::Forces::rossby($v, $f, $l)>. Inputs: C<v> N; C<f> P; C<l> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print rossby(2.0, 3.0, 4.0), "\n"; >>.

=head2 ekman

Compares resistance to flow with the turning effect of rotation. Call C<Math::RiceMath::Dimensional::Forces::ekman($nu, $f, $l)>. Inputs: C<nu> N; C<f> P; C<l> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print ekman(2.0, 3.0, 4.0), "\n"; >>.

=head2 cauchy

Compares flow motion with resistance to compression. Call C<Math::RiceMath::Dimensional::Forces::cauchy($rho, $v, $k_bulk)>. Inputs: C<rho> P; C<v> N; C<k_bulk> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print cauchy(2.0, 3.0, 4.0), "\n"; >>.

=head2 stokes_number

Compares the time a particle needs to adjust its speed with the time for flow to pass an object. Call C<Math::RiceMath::Dimensional::Forces::stokes_number($tau, $v, $l)>. Inputs: C<tau> N; C<v> N; C<l> P. Example: C<< print stokes_number(2.0, 3.0, 4.0), "\n"; >>.

=head2 hartmann

Compares magnetic effects with resistance to flow. Call C<Math::RiceMath::Dimensional::Forces::hartmann($b, $l, $sigma_e, $mu)>. Inputs: C<b> N; C<l> P; C<sigma_e> N; C<mu> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print hartmann(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 schmidt

Compares how fast motion spreads with how fast a substance spreads. Call C<Math::RiceMath::Dimensional::Mass::schmidt($nu, $d)>. Inputs: C<nu> P; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print schmidt(2.0, 3.0), "\n"; >>.

=head2 sherwood

Compares substance transfer at a boundary with spreading by diffusion. Call C<Math::RiceMath::Dimensional::Mass::sherwood($hm, $l, $d)>. Inputs: C<hm> N; C<l> P; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print sherwood(2.0, 3.0, 4.0), "\n"; >>.

=head2 lewis

Compares how fast heat spreads with how fast a substance spreads. Call C<Math::RiceMath::Dimensional::Mass::lewis($alpha, $d)>. Inputs: C<alpha> P; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print lewis(2.0, 3.0), "\n"; >>.

=head2 mass_peclet

Compares transport by moving fluid with spreading of a substance by diffusion. Call C<Math::RiceMath::Dimensional::Mass::mass_peclet($v, $l, $d)>. Inputs: C<v> N; C<l> P; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print mass_peclet(2.0, 3.0, 4.0), "\n"; >>.

=head2 damkohler

Compares the rate of a first-order reaction with transport by moving fluid. Call C<Math::RiceMath::Dimensional::Mass::damkohler($k, $l, $v)>. Inputs: C<k> N; C<l> P; C<v> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print damkohler(2.0, 3.0, 4.0), "\n"; >>.

=head2 thiele_modulus

Compares a first-order reaction with spreading inside a material. Call C<Math::RiceMath::Dimensional::Mass::thiele_modulus($l, $k, $d)>. Inputs: C<l> N; C<k> N; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print thiele_modulus(2.0, 3.0, 4.0), "\n"; >>.

=head2 mass_stanton

Compares substance transfer at a boundary with transport by moving fluid. Call C<Math::RiceMath::Dimensional::Mass::mass_stanton($hm, $v)>. Inputs: C<hm> N; C<v> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print mass_stanton(2.0, 3.0), "\n"; >>.

=head2 mass_biot

Compares substance transfer at a boundary with spreading inside a solid. Call C<Math::RiceMath::Dimensional::Mass::mass_biot($hm, $l, $d)>. Inputs: C<hm> N; C<l> P; C<d> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print mass_biot(2.0, 3.0, 4.0), "\n"; >>.

=head2 prandtl

Compares how fast motion spreads with how fast heat spreads. Call C<Math::RiceMath::Dimensional::Heat::prandtl($cp, $mu, $k)>. Inputs: C<cp> P; C<mu> P; C<k> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print prandtl(2.0, 3.0, 4.0), "\n"; >>.

=head2 nusselt

Compares heat transfer at a surface with conduction through the fluid. Call C<Math::RiceMath::Dimensional::Heat::nusselt($h, $l, $k)>. Inputs: C<h> N; C<l> P; C<k> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print nusselt(2.0, 3.0, 4.0), "\n"; >>.

=head2 biot

Compares heat transfer at a surface with conduction inside a solid. Call C<Math::RiceMath::Dimensional::Heat::biot($h, $l, $k)>. Inputs: C<h> N; C<l> P; C<k> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print biot(2.0, 3.0, 4.0), "\n"; >>.

=head2 peclet

Compares heat carried by moving fluid with heat spreading by diffusion. Call C<Math::RiceMath::Dimensional::Heat::peclet($v, $l, $alpha)>. Inputs: C<v> N; C<l> P; C<alpha> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print peclet(2.0, 3.0, 4.0), "\n"; >>.

=head2 stanton

Compares heat transfer at a surface with the heat carried by a flow. Call C<Math::RiceMath::Dimensional::Heat::stanton($h, $rho, $v, $cp)>. Inputs: C<h> N; C<rho> P; C<v> P; C<cp> P. Example: C<< print stanton(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 fourier

Compares elapsed time with the time for heat to spread across a length. Call C<Math::RiceMath::Dimensional::Heat::fourier($alpha, $t, $l)>. Inputs: C<alpha> P; C<t> N; C<l> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print fourier(2.0, 3.0, 4.0), "\n"; >>.

=head2 jakob

Compares heat from a temperature change with heat needed for vaporization. Call C<Math::RiceMath::Dimensional::Heat::jakob($cp, $dt, $h_fg)>. Inputs: C<cp> P; C<dt> F; C<h_fg> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print jakob(2.0, 3.0, 4.0), "\n"; >>.

=head2 stefan

Compares heat from a temperature change with heat needed for melting. Call C<Math::RiceMath::Dimensional::Heat::stefan($cp, $dt, $l_f)>. Inputs: C<cp> P; C<dt> F; C<l_f> P. Returns a number. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print stefan(2.0, 3.0, 4.0), "\n"; >>.

=head2 graetz

Compares heat carried along a passage with heat spreading across it. Call C<Math::RiceMath::Dimensional::Heat::graetz($v, $d, $x, $alpha)>. Inputs: C<v> N; C<d> P; C<x> P; C<alpha> P. Example: C<< print graetz(2.0, 3.0, 4.0, 2.0), "\n"; >>.

=head2 boiling

Compares heat supplied at a surface with heat needed to vaporize the flowing mass. Call C<Math::RiceMath::Dimensional::Heat::boiling($q, $mass_flux, $h_fg)>. Inputs: C<q> finite, 0 or greater; C<mass_flux> P; C<h_fg> P. Example: C<< print boiling(2.0, 3.0, 4.0), "\n"; >>.

=head2 grashof

Compares motion caused by a temperature-related density change with resistance to flow. Call C<Math::RiceMath::Dimensional::Convection::grashof($g, $beta, $dt, $l, $nu)>. Inputs: C<g> P; C<beta> F; C<dt> F; C<l> P; C<nu> P. Example: C<< print grashof(2.0, 3.0, 4.0, 2.0, 5.0), "\n"; >>.

=head2 rayleigh

Compares motion caused by heating with the spreading of both heat and motion. Call C<Math::RiceMath::Dimensional::Convection::rayleigh($g, $beta, $dt, $l, $nu, $alpha)>. Inputs: C<g> P; C<beta> F; C<dt> F; C<l> P; C<nu> P; C<alpha> P. Example: C<< print rayleigh(2.0, 3.0, 4.0, 2.0, 5.0, 6.0), "\n"; >>.

=head2 richardson

Compares motion caused by heating with motion supplied by a flow. Call C<Math::RiceMath::Dimensional::Convection::richardson($g, $beta, $dt, $l, $v)>. Inputs: C<g> P; C<beta> F; C<dt> F; C<l> P; C<v> P. Example: C<< print richardson(2.0, 3.0, 4.0, 2.0, 5.0), "\n"; >>.

=head2 eckert

Compares energy of flow motion with heat from a temperature difference. Call C<Math::RiceMath::Dimensional::Convection::eckert($v, $cp, $dt)>. Inputs: C<v> N; C<cp> P; C<dt> F and not zero. Example: C<< print eckert(2.0, 3.0, 4.0), "\n"; >>.

=head2 rank

Counts the independent measurement kinds in a list. Call C<Math::RiceMath::Dimensional::Matrix::rank($vars)>. 1 to 16 Dimension objects, each base power within +/-16. Returns an integer from 0 to 7. Throws C<InvalidInput> for invalid variables. Example: C<< print rank(\@vars), "\n"; >>.

=head2 product_dimension

Finds which units remain in a product of powered quantities. Call C<Math::RiceMath::Dimensional::Matrix::product_dimension($vars, $exponents)>. Matrix limits are as for rank. Supply one i64 power per variable. Returns a Dimension. Throws C<InvalidInput> for invalid variables or mismatched lengths, or C<NoValue> for i32 result overflow. Example: C<< my $d = product_dimension(\@vars, [1,-1,1]); >>.

=head2 nullspace_basis

Finds independent ways to combine measurements so their units cancel. Call C<Math::RiceMath::Dimensional::Nullspace::nullspace_basis($vars, $out)>. Matrix limits are as for rank. The output needs n minus rank slots. Returns the number of primitive integer rows written. Each row has 16 entries, zero padding and a positive free entry. Rows follow free-column order. Later output slots stay unchanged. Throws C<InvalidInput> for invalid variables or short output, or C<NoValue> for integer overflow. Example: C<< my $n = nullspace_basis(\@vars, \@out); >>.

=head2 default_repeating

Chooses measurements that can cancel the units of the others. Call C<Math::RiceMath::Dimensional::Pi::default_repeating($vars, $out)>. Matrix limits are as for rank. The output needs rank slots. Writes pivot indices in input order. Returns rank. Later slots stay unchanged. Throws C<InvalidInput> for invalid variables or short output. Example: C<< my $n = default_repeating(\@vars, \@out); >>.

=head2 repeating_by_preference

Chooses measurements that can cancel the units of the others in your preferred order. Call C<Math::RiceMath::Dimensional::Pi::repeating_by_preference($vars, $order, $out)>. Matrix limits are as for rank. The order must be a permutation of all variable indices. The output needs rank slots. Writes original indices in preference order and returns rank. Later slots stay unchanged. Throws C<InvalidInput> for invalid variables, invalid order or short output. Example: C<< my $n = repeating_by_preference(\@vars, [2,1,0], \@out); >>.

=head2 is_repeating_set

Checks whether your chosen measurements can cancel all the other units. Call C<Math::RiceMath::Dimensional::Pi::is_repeating_set($vars, $repeating)>. Matrix limits are as for rank. Supply distinct in-range indices. Returns true for rank independent variables and false for a short or dependent set. Throws C<InvalidInput> for invalid variables or duplicate or out-of-range indices. Example: C<< print is_repeating_set(\@vars, [0,1]) ? "yes\n" : "no\n"; >>.

=head2 pi_groups

Builds combinations of measurements whose units cancel. Call C<Math::RiceMath::Dimensional::Pi::pi_groups($vars, $repeating, $out)>. Matrix limits are as for rank. Supply exactly rank distinct independent indices. The output needs n minus rank slots. Returns the number of Rational rows written. Each row has 16 entries. Its nonrepeating power is one. Padding is zero. Rows follow nonrepeating input order. Later slots stay unchanged. Throws C<InvalidInput> for invalid variables, indices or output capacity, or C<NoValue> for exact overflow. Example: C<< my $n = pi_groups(\@vars, [0,1], \@out); >>.

=head2 pi_value

Calculates the value of a combination whose units cancel. Call C<Math::RiceMath::Dimensional::Pi::pi_value($group, $values)>. Supply 1 to 16 Rational powers within +/-16, with reduced denominators 1 or 2. Values must be positive and finite, with one value per power. Returns a number from a scaled product of powers. Throws C<InvalidInput> for invalid powers, values or lengths, or C<NoValue> for a nonfinite result. Example: C<< print pi_value(\@group, [8,2,4]), "\n"; >>.

=head2 prototype_value

Finds a measurement for a full-size system that keeps the same comparison number as a model. Call C<Math::RiceMath::Dimensional::Pi::prototype_value($group, $model, $prototype, $unknown)>. The group has the same limits as pi_value. Model and prototype arrays must each have one positive finite value per power. The unknown index must have power 1 or -1. Its prototype placeholder must be positive and finite but is unused. Returns the unknown prototype value that preserves the model group. Throws C<InvalidInput> for a domain error or C<NoValue> for a nonfinite result. Example: C<< print prototype_value(\@group, [8,2,4], [8,1,8], 1), "\n"; >>.

=head2 format_dimension

Writes the kind of measurement as short text. Call C<Math::RiceMath::Dimensional::Notation::format_dimension($dimension, $buf)>. Supply a Dimension with i32 powers and an array with enough space for the UTF-8 bytes. Returns dimension text and writes byte integers into the array. Throws C<InvalidInput> named buf for short capacity. Example: C<< my @buf = (0) x 64; print format_dimension($vars[2], \@buf), "\n"; >>.

=head2 parse_dimension

Reads a kind of measurement from short text. Call C<Math::RiceMath::Dimensional::Notation::parse_dimension($text)>. Accepts 1 alone or symbols M L T I, temperature, N and J. Use Theta or the Greek capital theta for temperature. Powers after ^ are signed decimal i32 integers. Spaces, * and the middle dot separate tokens. Returns a Dimension. Repeated powers are added. Throws C<InvalidInput> named text for bad grammar or an out-of-range individual power, or C<NoValue> for an i32 sum overflow. Example: C<< my $d = parse_dimension("M L^-1 T^-2"); >>.

=head2 catalog

Lists the named comparison numbers that have stored definitions. Call C<Math::RiceMath::Dimensional::Catalog::catalog()>. Takes no arguments. Returns 23 Number definitions in list context, or their count in scalar context. Reynolds has two calculation forms. Throws no errors. Example: C<< my @numbers = catalog(); print scalar(@numbers), "\n"; >>.

=head2 find

Looks up the meaning of a named comparison number. Call C<Math::RiceMath::Dimensional::Catalog::find($symbol)>. Accepts an exact catalog symbol string. Case and spaces matter. Returns a Number object. Throws C<InvalidInput> named symbol if no entry matches. Example: C<< print find("Re")->{name}, "\n"; >>.

=head1 ERRORS

Fallible functions throw objects. Catch them with C<eval>. Save C<$@> at once. Check C<ref($error)> before C<< $error->isa(...) >>. Both variants inherit from L<Math::RiceMath::Dimensional::Error>. String conversion gives the message. C<Math::RiceMath::Dimensional::Error::InvalidInput> reports the first invalid argument in call order. C<kind> returns C<InvalidInput>. C<name> names the argument. C<reason> explains its rule. A zero rational divisor uses C<divisor>. C<Math::RiceMath::Dimensional::Error::NoValue> reports a nonfinite result or an integer overflow. C<kind> returns C<NoValue>. C<reason> explains the failure. C<name> is undefined. Both classes provide C<message>, C<kind>, C<name> and C<reason> accessors. Their fields have the same names. C<new(%fields)> constructs an error object. C<throw(%fields)> throws it. The variants set their own kind and message.

=head1 NUMBER TYPES AND ACCURACY

Numeric functions use Perl numbers, with double precision and no separate single-precision API. Use coherent units. Dimension objects store seven integer powers, not measured quantities. Rational objects store exact reduced fractions with positive denominators and i64 parts. Their arithmetic uses core C<Math::BigInt>. Reduced echelon forms and matrix calculations use exact fractions. Use integer inputs for integer APIs. Dimension arithmetic checks i32 result limits. C<to_string> returns an integer string or C<p/q>. Dimension text uses base order. C<format_dimension> returns text and writes UTF-8 byte integers into its buffer. C<parse_dimension> accepts a Perl string. Tests compare numeric results with independent reference values at each row's allowed error. Exact fraction and dimension results must be equal. The Rust validation report is not a Perl accuracy bound. No same-bit result across Perl platforms is promised. Scaled products avoid intermediate overflow and underflow. A result that is not finite throws C<NoValue>.

=head1 SEE ALSO

L<Math::RiceMath::Dimensional::Dimension>, L<Math::RiceMath::Dimensional::Rational>, L<Math::RiceMath::Dimensional::Matrix>, L<Math::RiceMath::Dimensional::Nullspace>, L<Math::RiceMath::Dimensional::Pi>, L<Math::RiceMath::Dimensional::Notation>, L<Math::RiceMath::Dimensional::Catalog>, L<Math::RiceMath::Dimensional::Flow>, L<Math::RiceMath::Dimensional::Forces>, L<Math::RiceMath::Dimensional::Heat>, L<Math::RiceMath::Dimensional::Convection>, L<Math::RiceMath::Dimensional::Mass> and L<Math::RiceMath::Dimensional::Error>. See also L<Math::RiceMath>, L<Perl guide|https://github.com/ricemath/ricemath-dimensional/blob/HEAD/docs/perl.md> and L<ricemath.com|https://ricemath.com/>.

=head1 SUPPORT

Report issues at L<GitHub|https://github.com/ricemath/ricemath-dimensional/issues>. Read the published module at L<MetaCPAN|https://metacpan.org/pod/Math::RiceMath::Dimensional>.

=head1 AUTHOR

Kevin J. Rice E<lt>info@ricemath.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Kevin J. Rice. Licensed under MIT OR Apache-2.0. See the distribution's LICENSE file. L<justanyone.com|https://justanyone.com> is the author's home page.

=cut
