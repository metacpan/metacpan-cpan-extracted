use strict;
use warnings;
use PDL::LiteF;
use PDL::MatrixOps;
use PDL::Opt::QP;
use Test::More;
use Test::Exception;
use Test::PDL;

my $mu   = pdl(q[ 0.0427 0.0015 0.0285 ])->transpose;    # [ n x 1 ]
my $mu_0 = 0.0427;
my $dmat = pdl q[ 0.0100 0.0018 0.0011 ;
                  0.0018 0.0109 0.0026 ;
                  0.0011 0.0026 0.0199 ];
my $dvec = zeros(3);

# mu' * x = mu_0
# 1'  * x = 1    (sum(x) = 1)
my $amat = $mu->glue( 0, ones( 1, 3 ) );
my $avec = pdl( $mu_0, 1 );

{
    # diag "n    = ", $mu->nelem;
    # diag "dmat = ", $dmat;
    # diag "dvec = ", $dvec;
    # diag "amat = ", $amat;
    # diag "avec = ", $avec;

    my $sol = qp( $dmat, $dvec, A_eq => $amat, a_eq => $avec );
    is_pdl $sol->{x}, pdl([ 0.82745456, -0.090746123, 0.26329157 ]), {atol=>1e-8};
}

{
    my $bmat = identity(3);
    my $bvec = zeros(3);

    # diag "n    = ", $mu->nelem;
    # diag "dmat = ", $dmat;
    # diag "dvec = ", $dvec;
    # diag "amat'= ", $amat->transpose;
    # diag "avec = ", $avec;
    # diag "bmat'= ", $bmat->transpose;
    # diag "bvec = ", $bvec;

    my $sol = qp(
        $dmat, $dvec,
        A_eq  => $amat,
        a_eq  => $avec,
        A_neq => $bmat,
        a_neq => $bvec
    );
    is_pdl $sol->{x}, pdl([ 1, 0, 0 ]), {atol=>1e-8};
}

{
    my $bmat = identity(3);
    my $bvec = zeros(3);

    $dmat = $dmat->glue( 2, $dmat );
    $dvec = $dvec->glue( 1, $dvec );
    $amat = $amat->glue( 2, $amat );
    $avec = $avec->glue( 1, $avec );
    $bmat = $bmat->glue( 2, $bmat );
    $bvec = $bvec->glue( 1, $bvec );

    # diag "n    = ", $mu->nelem;
    # diag "dmat = ", $dmat;
    # diag "dvec = ", $dvec;
    # diag "amat'= ", $amat->transpose;
    # diag "avec = ", $avec;
    # diag "bmat'= ", $bmat->transpose;
    # diag "bvec = ", $bvec;

    my $sol = qp(
        $dmat, $dvec,
        A_eq  => $amat,
        a_eq  => $avec,
        A_neq => $bmat,
        a_neq => $bvec
    );
    is_pdl $sol->{x}, pdl('1 0 0; 1 0 0'), {atol=>1e-8};
}

{
  my $D_bad = pdl('-1 0; 0 1');
  eval { qp($D_bad, zeroes(2), A_eq=>identity(2), a_eq=>zeroes(2), A_neq=>identity(2), a_neq=>zeroes(2)) };
  like($@, qr/not positive definite/, 'croaks when Dmat is not positive definite');

  my $D_ok  = identity(2);
  my $A_eq  = pdl('1;1');
  my $a_eq  = pdl('[5]');
  my $A_neq = pdl('-1;-1'); # -x1 - x2 >= -2  => x1 + x2 <= 2 (conflicts with x1 + x2 = 5)
  my $a_neq = pdl('[-2]');
  eval { qp($D_ok, zeroes(2), A_eq => $A_eq, a_eq => $a_eq, A_neq => $A_neq, a_neq => $a_neq) };
  like($@, qr/inconsistent/, 'croaks when constraints are inconsistent');
}

{
  # both [6, 2]
  my $X_pos = pdl('2.2 3.1; 3.0 2.8; 3.5 3.8; 2.8 3.9; 4.0 3.2; 2.5 2.4')->t;
  my $X_neg = pdl('0.8 1.2; 1.2 0.7; 1.8 1.4; 0.5 1.8; 1.5 2.0; 1.0 1.5')->t;

  my $X = $X_pos->append($X_neg);        # [12, 2]
  my $y = ones(6,1)->append(-ones(6,1)); # [12, 1]

  my $Dmat  = pdl('1 0 0; 0 1 0; 0 0 1e-6');
  my $dvec  = zeroes(3);
  my $A_neq = ($X * $y)->glue(1, $y);    # [12, 3]
  my $a_neq = ones(12);

  my $res = qp($Dmat, $dvec,
    A_neq => $A_neq,
    a_neq => $a_neq,
  );

  # Exact SVM solution: w1 = 5/3, w2 = 5/6, b = -31/6, crval = 1.736124
  my $expected_x = pdl(5/3, 5/6, -31/6);
  is_pdl($res->{x}, $expected_x,
    { atol => 1e-4, test_name => 'qp SVM weights and bias match exact solution [5/3, 5/6, -31/6]' });
  is_pdl($res->{crval}, pdl(1.736124),
    { atol => 1e-4, test_name => 'qp SVM objective crval matches' });
  is($res->{nact}->sclr, 3, 'three support vectors active at margin');
}

done_testing;
