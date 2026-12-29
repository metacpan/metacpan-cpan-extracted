#
# GENERATED WITH PDL::PP from qp.pd! Don't modify!
#
package PDL::Opt::QP;

our @EXPORT_OK = qw(qpgen2 qp_orig qp );
our %EXPORT_TAGS = (Func=>\@EXPORT_OK);

use PDL::Core;
use PDL::Exporter;
use DynaLoader;


   our $VERSION = '0.291';
   our @ISA = ( 'PDL::Exporter','DynaLoader' );
   push @PDL::Core::PP, __PACKAGE__;
   bootstrap PDL::Opt::QP $VERSION;








#line 19 "qp.pd"

use strict;
use warnings;
use Carp;

# ABSTRACT: Quadratic programming solver for PDL

=head1 NAME

PDL::Opt::QP - Quadratic programming solver for PDL

=head1 SYNOPSIS

  use PDL;
  use PDL::Opt::QP;

  # Solve the portfolio optimization problem:
  #   minimize    0.5 * x' D x - d' x
  #   subject to  A_eq x  =  a_eq
  #               A_neq x >= a_neq

  my $mu   = pdl('0.05 0.04 0.06');  # mean returns
  my $Dmat = pdl('0.01  0.002 0.001;
                  0.002 0.01  0.003;
                  0.001 0.003 0.01'); # covariance matrix

  my $dvec  = zeroes(3);
  my $A_eq  = ones(1, 3)->glue(0, $mu); # sum(x) = 1, mu' x = 0.052
  my $a_eq  = pdl('1 0.052');
  my $A_neq = identity(3);              # x_i >= 0 (no short-selling)
  my $a_neq = zeroes(3);

  # covariance matrix
  my $Dmat  = pdl('0.01  0.002 0.001;
                   0.002 0.01  0.003;
                   0.001 0.003 0.01'); # shape (3, 3)
  my $dvec  = zeroes(3);               # shape (3)
  # col 2 is mu, mean returns
  my $A_eq  = pdl('1 0.05;
                   1 0.04;
                   1 0.06');           # shape (2, 3): m=2 constraints, n=3 vars
  my $a_eq  = pdl('1 0.052');          # shape (2)
  my $A_neq = identity(3);             # shape (3, 3): p=3 constraints, n=3 vars
  my $a_neq = zeroes(3);               # shape (3)

  my $res = qp( $Dmat, $dvec,
    A_eq  => $A_eq,
    a_eq  => $a_eq,
    A_neq => $A_neq,
    a_neq => $a_neq,
  );

  print "Optimal weights: ", $res->{x}, "\n";
  print "Minimum variance: ", 2 * $res->{crval}, "\n";

=head1 DESCRIPTION

This routine uses Goldfarb/Idnani algorithm to solve the
following minimization problem:

           minimize  f(x) = 0.5 * x' D x  -  d' x
              x

    optionally constrained by:

            Aeq'  x  = a_eq
            Aneq  x >= b_neq

PDL data objects conventionally have the 0-th index be number of
columns. The documentation of this module refers to C<[m x n]> to mean
C<m> I<rows>, because it is following the maths (and Fortran)
convention. The data sent and returned will still be ordered C<cols,rows>,
being transposed under the hood.

=cut
#line 103 "QP.pm"


=head1 FUNCTIONS

=cut






=head2 qpgen2

=for sig

 Signature: (dmat(m,m); dvec(m);
        [o]sol(m); [o]lagr(q); [o]crval();
        amat(m,q); bvec(q); int meq();
        int [o]iact(q); int [o]nact();
        int [o]iter(s=2);
        int [o]ierr();
        [t]work(z=CALC(2*$SIZE(m) + PDLMAX($SIZE(m),$SIZE(q))*(PDLMAX($SIZE(m),$SIZE(q))+5)/2 + 2*$SIZE(q) + 1));
    )
 Types: (double)

=for usage

 ($sol, $lagr, $crval, $iact, $nact, $iter, $ierr) = qpgen2($dmat, $dvec, $amat, $bvec, $meq);
 qpgen2($dmat, $dvec, $sol, $lagr, $crval, $amat, $bvec, $meq, $iact, $nact, $iter, $ierr);    # all arguments given
 ($sol, $lagr, $crval, $iact, $nact, $iter, $ierr) = $dmat->qpgen2($dvec, $amat, $bvec, $meq); # method call
 $dmat->qpgen2($dvec, $sol, $lagr, $crval, $amat, $bvec, $meq, $iact, $nact, $iter, $ierr);

=for ref

This routine solves the quadratic programming optimization problem

           minimize  f(x) = 0.5 x' D x  -  d' x
              x

optionally constrained by:

            Aeq'  x  = a_eq
            Aneq  x >= b_neq

Crucially, while you can see the dims are (excerpted)

  dmat(m,m); dvec(m); amat(m,q); bvec(q)

That dimension-ordering is for Fortran code, so the C<m> index is the
number of I<rows>, and the number of constraints C<q> is the number
of columns.

=pod

Broadcasts over its inputs.

=for bad

C<qpgen2> ignores the bad-value flag of the input ndarrays.
It will set the bad-value flag of all output ndarrays if the flag is set for any of the input ndarrays.

=cut




*qpgen2 = \&PDL::qpgen2;





#line 184 "qp.pd"

=head2 qp_orig

=for ref

Legacy interface to solve a quadratic programming problem using the
Goldfarb/Idnani dual active-set algorithm.

=for usage

  $res = qp_orig($Dmat, $dvec, $Amat, $avec, $meq);

=for example

  use PDL;
  use PDL::Opt::QP;

  # dims in comments are [rows x cols]
  my $Dmat  = pdl('2 0; 0 2');      # [n x n] positive-definite matrix
  my $dvec  = pdl('4 6');           # [n] linear objective vector
  my $A_eq  = pdl('1;1');           # [n x m] equality constraint matrix (m=1)
  my $a_eq  = pdl('1');             # [m] equality RHS
  my $A_neq = pdl('1 0; 0 1');      # [n x p] inequality constraint matrix (p=2)
  my $a_neq = pdl('0 0');           # [p] inequality RHS
  my $Amat = $A_eq->append($A_neq); # add columns
  my $avec = $a_eq->append($a_neq);
  my $meq  = 1;                     # number of equality constraints

  my $res = qp_orig($Dmat, $dvec, $Amat, $avec, $meq);
  print "Solution: ", $res->{x}, "\n";
  print "Objective value: ", $res->{crval}, "\n";

=for bad

C<qp_orig> ignores the bad-value flag of the input ndarrays during computation.
If any input ndarray has its bad-value flag set, the flag will be set on
all output ndarrays in the returned hashref.

Legacy/high-level wrapper around L</qpgen2> that validates dimensions, copies
inputs to prevent in-place mutation, transposes C<$Amat> into column-major
constraint order, and croaks on solver errors.

Minimizes the quadratic objective function:

  f(x) = 0.5 * x' D x - d' x

subject to linear constraints:

  Aeq  x =  a_eq   (first $meq rows of $Amat / elements of $avec)
  Aneq x >= b_neq  (remaining rows of $Amat / elements of $avec)

=over 4

=item Arguments

=over 4

=item C<$Dmat>

Symmetric positive-definite matrix of shape C<(n, n)>.

=item C<$dvec>

Linear term vector with C<n> elements.

=item C<$Amat>

Constraint matrix of shape C<(q, n)>, where C<q> is the number of constraints
and each row represents one constraint. Equality constraints must appear in
the first C<$meq> rows.

=item C<$avec>

Right-hand side constraint values with C<q> elements. If passed as a null
ndarray (C<< $avec->isnull >>), it defaults to C<zeros(1, $q)>.

=item C<$meq>

Integer (or scalar ndarray) specifying how many of the first rows in C<$Amat>
are treated as equality constraints (C<< 0 <= $meq <= q >>).

=back

=item Returns

A hash reference containing the solver outputs from L</qpgen2> (croaks via
C<Carp::croak> if dimensions are incompatible or if C<ierr> is non-zero):

=over 4

=item C<x>

Optimal solution vector of shape C<(n)>.

=item C<lagr>

Vector of Lagrange multipliers of shape C<(q)>.

=item C<crval>

Scalar ndarray holding the optimal value of the objective function at C<x>.

=item C<iact>

Integer ndarray of shape C<(q)> listing the indices of active constraints.

=item C<nact>

Integer scalar ndarray giving the total count of active constraints.

=item C<iter>

2-element integer ndarray recording the number of main and constraint-deletion iterations.

=item C<ierr>

Integer status flag (always C<0> when returned, as non-zero values trigger C<croak>).

=back

=back

=cut

sub qp_orig {
  my ($Dmat, $dvec, $Amat, $avec, $meq) = @_;

  my $n = pdl $Dmat->dim(1);    # D is an [n x n] matrix
  my $q = pdl $Amat->dim(0);    # A is an [n x q] matrix

  if( $avec->isnull ){ $avec = zeros(1,$q); }

  croak("Dmat is not square!")
    if $n != $Dmat->dim(0);               # Check D is [n x n]
  croak("Dmat and dvec are incompatible!")
    if $n != $dvec->nelem;                # Check d is [n]
  croak("Amat and dvec are incompatible!")
    if $n != $Amat->dim(1);               # Check A is [n x _]
  croak("Amat and avec are incompatible!")
    if $q != $avec->nelem;                # Check A is [_ x q]
  croak("Value of meq is invalid!")
    if ($meq > $q) || ($meq < 0 );

  #  Pars => 'dmat(m,m); dvec(m);
  #      [o]sol(m); [o]lagr(q); [o]crval();
  #      amat(m,q); bvec(q); int meq();
  #      int [o]iact(q); int [o]nact();
  #      int [o]iter(s=2); [t] work(z); int [o]ierr();

  my ( $sol, $lagr, $crval, $iact, $nact, $iter, $ierr ) = qpgen2(
                   $Dmat->transpose->copy, $dvec->copy,
                   $Amat->transpose->copy, $avec->copy,
                   $meq,
        );

  croak "qp: constraints are inconsistent, no solution! (ierr=$ierr)"
      if ($ierr == 1)->any;
  croak "qp: matrix D in quadratic function is not positive definite! (ierr=$ierr)"
      if ($ierr == 2)->any;
  croak "qp: some problem with minimization (ierr=$ierr)" if $ierr->any;

  return {
    x     => $sol,
    lagr  => $lagr,
    crval => $crval,
    iact  => $iact,
    nact  => $nact,
    iter  => $iter,
    ierr  => $ierr,
  };

}

#line 360 "qp.pd"

=head2 qp

=for ref

Solve one or more quadratic programming problems using the Goldfarb/Idnani
dual active-set algorithm.

=for usage

  $res = qp($Dmat, $dvec, %args);

=for example

  use PDL;
  use PDL::Opt::QP;

  # dims in comments are [rows x cols]
  my $Dmat  = pdl('2 0; 0 2');      # [n x n] positive-definite matrix
  my $dvec  = pdl('4 6');           # [n] linear objective vector
  my $A_eq  = pdl('1;1');           # [n x m] equality constraint matrix (m=1)
  my $a_eq  = pdl('1');             # [m] equality RHS
  my $A_neq = pdl('1 0; 0 1');      # [n x p] inequality constraint matrix (p=2)
  my $a_neq = pdl('0 0');           # [p] inequality RHS

  my $res = qp($Dmat, $dvec,
    A_eq  => $A_eq,
    a_eq  => $a_eq,
    A_neq => $A_neq,
    a_neq => $a_neq,
  );

  print "Solution: ", $res->{x}, "\n";
  print "Objective value: ", $res->{crval}, "\n";

=for bad

C<qp> ignores the bad-value flag of the input ndarrays during computation.
If any input ndarray has its bad-value flag set, the flag will be set on
all output ndarrays in the returned hashref.

Minimizes the quadratic objective function:

  f(x) = 0.5 * x' D x - d' x

subject to optional linear equality and inequality constraints:

  A_eq  x =  a_eq
  A_neq x >= a_neq

Supports solving C<s> stacked problems simultaneously via PDL broadcasting
when inputs include an additional dimension of size C<s>. All inputs are
copied internally before calling L</qpgen2>, and dimension mismatches
or non-zero solver error flags trigger C<Carp::croak>.

=over 4

=item Arguments

=over 4

=item C<$Dmat>

Symmetric positive-definite matrix of shape C<(n, n)>.

=item C<$dvec>

Linear term vector of shape C<(n)>.

=item C<%args>

Optional named constraint parameters:

=over 4

=item C<A_eq>

Equality constraint matrix of shape C<(m, n)>, where C<m> is the
number of equality constraints (each PDL column is one constraint).
Defaults to C<zeroes(0, $n)>.

=item C<a_eq>

Equality right-hand side vector of shape C<(m)>. Defaults to C<zeroes($m)>.

=item C<A_neq>

Inequality constraint matrix of shape C<(p, n)>, where C<p> is the
number of inequality constraints (each row is one constraint).
Defaults to C<zeroes(0, $n)>.

=item C<a_neq>

Inequality right-hand side vector of shape C<(p)>.
Defaults to C<zeroes($p)>.

=back

=back

=item Returns

A hash reference containing the solver outputs from L</qpgen2> (croaks if
dimensions are incompatible or if C<ierr> is non-zero):

=over 4

=item C<x>

Optimal solution vector of shape C<(n)>.

=item C<lagr>

Vector of Lagrange multipliers of shape C<(m+p)>.

=item C<crval>

Scalar ndarray holding the optimal value of the objective function at C<x>.

=item C<iact>

Integer ndarray of shape C<(m+p)> listing the indices of active constraints.

=item C<nact>

Integer scalar ndarray giving the total count of active constraints.

=item C<iter>

Integer ndarray of shape C<(2)> recording the number of main and constraint-deletion iterations.

=item C<ierr>

Integer status flag (always C<0> when returned, as non-zero values trigger C<croak>).

=back

=back

=cut

use constant { COL => 0, ROW => 1, STACK => 2 };
sub qp {
  my ($Dmat, $dvec, %args) = @_;

  my $n = pdl $Dmat->dim(ROW);    # D is an [n x n] matrix
  my $s = pdl $Dmat->dim(STACK);  # ... of $s stacked problems

  # Default handling for A_eq and A_neq
  my $A_eq  = exists $args{A_eq}  ? $args{A_eq}  : zeroes(0, $n);
  my $A_neq = exists $args{A_neq} ? $args{A_neq} : zeroes(0, $n);

  my $m = $A_eq->dim(COL);    # A_eq is an [n x m] matrix
  my $p = $A_neq->dim(COL);   # A_neq is an [n x p] matrix

  # Default handling for a_eq and a_neq
  my $a_eq  = exists $args{a_eq}  ? $args{a_eq}  : zeroes($m);
  my $a_neq = exists $args{a_neq} ? $args{a_neq} : zeroes($p);

  check_dimensions( 'Dmat', $Dmat, $n, $n, $s );
  check_dimensions( 'dvec', $dvec, $n, $s );
  check_dimensions( 'A_eq', $A_eq, $m, $n, $s );
  check_dimensions( 'a_eq', $a_eq, $m, $s );
  check_dimensions( 'A_neq', $A_neq, $p, $n, $s );
  check_dimensions( 'a_neq', $a_neq, $p, $s );

  # Combine _eq and _neq, use meq to specifiy number of equality constraints
  my $A = $A_eq->glue( 0, $A_neq );
  my $a = $a_eq->glue( 0, $a_neq );
  my $meq = $A_eq->dim(COL);

  #  Pars => 'dmat(m,m); dvec(m);
  #      [o]sol(m); [o]lagr(q); [o]crval();
  #      amat(m,q); bvec(q); int meq();
  #      int [o]iact(q); int [o]nact();
  #      int [o]iter(s=2); [t] work(z); int [io]ierr();

  my ( $sol, $lagr, $crval, $iact, $nact, $iter, $ierr ) = qpgen2(
                   $Dmat->transpose->copy, $dvec->copy,
                   $A->transpose->copy,    $a->copy,
                   $meq,
        );

  croak "qp: constraints are inconsistent, no solution! (ierr=$ierr)"
      if ($ierr == 1)->any;
  croak "qp: matrix D in quadratic function is not positive definite! (ierr=$ierr)"
      if ($ierr == 2)->any;
  croak "qp: some problem with minimization (ierr=$ierr)" if $ierr->any;

  return {
    x     => $sol,
    lagr  => $lagr,
    crval => $crval,
    iact  => $iact,
    nact  => $nact,
    iter  => $iter,
    ierr  => $ierr,
  };

}

sub check_dimensions {
    my ($name, $pdl, @dims) = @_;

    pop @dims if $dims[-1] == 1;    # remove last dim if a dimension of 1
    my $got      = $pdl->shape;
    my $expected = indx(@dims);

    croak( sprintf( "dimension check failed for %s (is %s)\nexpected [%s]\n%s",
            $name, $pdl->info, join(',',@dims), qp_usage() )
     ) unless ($got == $expected)->all;
}

sub qp_usage {
    return q{
     usage: qp( Dmat [n x n], dvec [n], A_eq  => [n x m], a_eq  => [m],
                                        A_neq => [n x p], a_neq => [p] )
        where A_eq and a_eq are the equality constraints
          and A_neq and a_neq are the inequality constraints (>=)
     All inputs can add one addition dimension to "stack" multiple
     Optimization problems. The returned solution (x) will have stack
     dimensions.
    };
}

#line 587 "qp.pd"

=head1 SEE ALSO

L<PDL>, L<PDL::Opt::NonLinear>

=head1 BUGS

Please report any bugs or suggestions at L<http://rt.cpan.org/>

=head1 AUTHOR

Mark Grimes, E<lt>mgrimes@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014 by Mark Grimes, E<lt>mgrimes@cpan.orgE<gt>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
#line 598 "QP.pm"

# Exit with OK status

1;
