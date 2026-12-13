#
# GENERATED WITH PDL::PP from lib/PDL/GSL/Bspline.pd! Don't modify!
#
package PDL::GSL::Bspline;

our @EXPORT_OK = qw(bspline_fit bspline_linear_fit_meat1 bspline_linear_fit_meat2 bspline_linear_fit_meat3 );
our %EXPORT_TAGS = (Func=>\@EXPORT_OK);

use PDL::Core;
use PDL::Exporter;
use DynaLoader;


   
   our @ISA = ( 'PDL::Exporter','DynaLoader' );
   push @PDL::Core::PP, __PACKAGE__;
   bootstrap PDL::GSL::Bspline ;








#line 14 "lib/PDL/GSL/Bspline.pd"

=head1 NAME

PDL::GSL::Bspline - PDL interface to B-Spline routines in GSL

=head1 DESCRIPTION

This is an interface to the bspline package present in the GNU
Scientific Library. This module consists of a single high-level
routine C<bspline_fit>. A partial, but currently unusable interface to
the lower level functions is also present.

The function C<bspline_fit> fits a smoothing curve to a data set.
This is useful when minimal knowledge of the underlying model is
available.

=head1 SYNOPSIS

   use PDL;
   use PDL::GSL::Bspline;

=head1 FUNCTIONS

=head2 B<bspline_fit>

=for ref

Perform a linear least squares fit of the data C<$x> and C<$y>
to a b-spline specified by C<{OPTIONS}>.

Perform a linear least squares fit of the data C<$x> and C<$y>
to a b-spline specified by C<{OPTIONS}>. The results are returned
in the hash reference C<$result>. The I<breakpoints> or I<knots>
are spaced uniformly on the C<$x> data.

=for usage

 $result = bspline_fit($x,$y,{OPTIONS});

Options:

=for options

=over

=item k

The order of the polynomial for each segment is C<k-1>.
The default value of C<k> is C<4>.

=item ncoeffs

The number of coefficients to fit. The number of break points used
is C<ncoeffs + 2 - k>.

=item xout

A pdl of points at which to evaluate the fit function, and/or
derivative. If C<xout> is omitted, then C<x> is used.

=item yfit

If true, compute the fit data and return it in C<< $result->{yfit} >>.
The estimated error is returned in C<< $result->{yerr} >>. The default
value is C<1> (true).

=item yderiv

If true, compute the first derivative of the fit function and return it in
C<< $result->{yderiv} >>. The estimated error is returned in C<< $result->{yderiv_err} >>.
The default value is C<undef>.

=back

Example:

=for example

 use PDL;
 use PDL::GSL::Bspline;
 use PDL::GSL::RNG;
 my $rng = PDL::GSL::RNG->new('mt19937');
 $rng->set_seed(1);
 my $N = 500;
 my $x = zeroes($N)->xlinvals(0,15.0);
 my $y0 = cos($x) * exp(-0.1*$x);
 my $sigma = 0.1 * $y0;
 my $dy = $rng->ran_gaussian_var($sigma);
 my $y = $y0 + $dy;
 my $res = bspline_fit($x,$y, { yderiv => 1, ncoeffs => 12, k => 4 });
 wcols $x,$y0,$y,$res->{yfit},$res->{yerr},
   $res->{yderiv},$res->{yderiv_err}, "fitresult.dat";

=head1 SEE ALSO

L<PDL>

The GSL documentation is online at

  http://sources.redhat.com/gsl/ref/gsl-ref_toc.html

=head1 AUTHOR

All files in this module copyright (C) 2013 John Lapeyre.

This program is free software; you can redistribute it and/or modify it
under the terms of either: the GNU General Public License as published
by the Free Software Foundation; or the Artistic License.

See http://dev.perl.org/licenses/ for more information.

The GSL bspline code was written by Patrick Alken and Rhys Ulerich

=cut

sub bspline_fit {
    my ($x,$y,$iopts) = @_;
    my ($yfit,$yerr,$yderiv,$yderiv_err,$xout);
    my $opt = new PDL::Options(
        {
            ncoeffs => 12,
            k => 4,
            xout => undef,
            yfit => 1,
            yerr => 1,
            yderiv => undef,
            yderiv_err => undef
        }
        );
    $iopts = {} unless defined $iopts;
    my $opts = $opt->options($iopts);
    $xout = defined($opts->{xout}) ? $opts->{xout} : $x;
    $yfit = zeroes($xout) if $opts->{yfit};
    $yerr = zeroes($xout) if $opts->{yfit};
    $yderiv = ones($xout) if $opts->{yderiv};
    $yderiv_err = zeroes($xout) if $opts->{yderiv};
    my $k = $opts->{k};
    my $ncoeffs = $opts->{ncoeffs};
    if (defined $yfit) {
        if (defined $yderiv) {
            PDL::GSL::Bspline::bspline_linear_fit_meat2($x,$y,$x,
              $yfit,$yderiv,$yderiv_err,$yerr,$ncoeffs,$k);
        } else {
            PDL::GSL::Bspline::bspline_linear_fit_meat1($x,$y,$x,
              $yfit,$yerr,$ncoeffs,$k);
        }
    }
    else {
        if (defined $yderiv) {
            PDL::GSL::Bspline::bspline_linear_fit_meat3($x,$y,$x,
              $yderiv,$yderiv_err,$ncoeffs,$k);
        }
    }
    my %rh = ();
    $rh{yfit} = $yfit if defined $yfit;
    $rh{yerr} = $yerr if defined $yerr;
    $rh{yderiv} = $yderiv if defined $yderiv;
    $rh{yderiv_err} = $yderiv_err if defined $yderiv_err;
    \%rh;
}
#line 188 "lib/PDL/GSL/Bspline.pm"

*bspline_linear_fit_meat1 = \&PDL::GSL::Bspline::bspline_linear_fit_meat1;




*bspline_linear_fit_meat2 = \&PDL::GSL::Bspline::bspline_linear_fit_meat2;




*bspline_linear_fit_meat3 = \&PDL::GSL::Bspline::bspline_linear_fit_meat3;







# Exit with OK status

1;
