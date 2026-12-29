package PDL::Demos::Opt_QP;

use strict;
use warnings;
use PDL::Graphics::Simple; # hides demo cleanly if no 2D backend is available
use PDL::Opt::QP;
use PDL::Demos;

sub info { ('qp', 'Quadratic Programming (2D Support Vector Machine)') }

sub demo {
  return (
    [ comment => <<'EOF' ],
Welcome to the PDL::Opt::QP demo!

Quadratic programming (QP) minimizes a quadratic objective function subject
to linear equality and inequality constraints. Here we use PDL::Opt::QP to
train a linear Support Vector Machine (SVM) that finds the widest separating
"street" between two 2D classes of data points.
EOF

    [ act => <<'EOF' ],
use PDL;
use PDL::Opt::QP;
use PDL::Graphics::Simple;

# Two linearly separable 2D clusters: Class +1 (top-right) and Class -1 (bottom-left)
$X_pos = pdl('2.2 3.1; 3.0 2.8; 3.5 3.8; 2.8 3.9; 4.0 3.2; 2.5 2.4');
$X_neg = pdl('0.8 1.2; 1.2 0.7; 1.8 1.4; 0.5 1.8; 1.5 2.0; 1.0 1.5');

$X = $X_pos->glue(1, $X_neg);    # shape: [2, 12]
$y = ones(6)->glue(0, -ones(6)); # shape: [12] (+1 or -1)
EOF

    [ act => <<'EOF' ],
# Hard-margin linear SVM primal QP:
#   Minimize 0.5 * (w1^2 + w2^2) + eps * b^2
#   Subject to: y_i * (w . x_i + b) >= 1  for all i = 1..12
# Variables: [w1, w2, b] (n = 3)
$Dmat  = pdl('1 0 0; 0 1 0; 0 0 1e-6'); # tiny regularization on bias b for positive-definiteness
$dvec  = zeroes(3);

# Inequality constraints A_neq x >= a_neq with shape A_neq [p=12, n=3], a_neq [p=12]
$A_neq = ($X * $y->dummy(0))->glue(0, $y->dummy(0))->transpose;
$a_neq = ones(12);

$res = qp($Dmat, $dvec,
  A_neq => $A_neq,
  a_neq => $a_neq,
);

($w1, $w2, $b) = $res->{x}->list;
printf "Optimal weights: w = [%.3f, %.3f], bias b = %.3f\n", $w1, $w2, $b;
EOF

    [ act => <<'EOF' ],
# Compute decision boundary (w.x + b = 0) and margin curbs (w.x + b = +/- 1)
$x_line = xlinvals(0.2,4.3,20);
$y_up   = ( 1 - $b - $w1 * $x_line) / $w2;
$y_mid  = ( 0 - $b - $w1 * $x_line) / $w2;
$y_dn   = (-1 - $b - $w1 * $x_line) / $w2;

$w = pgswin();
$w->plot(
  with => 'points', key => 'Class +1', $X_pos->using(0,1),
  with => 'points', key => 'Class -1', $X_neg->using(0,1),
  with => 'lines', key => 'Decision Boundary', style => 1,  $x_line, $y_mid,
  with => 'lines', key => 'Margin (+1)',       style => 2,  $x_line, $y_up,
  with => 'lines', key => 'Margin (-1)',       style => 2,  $x_line, $y_dn,
  { title  => 'Linear SVM via PDL::Opt::QP',
    legend => 'cr',
    xlabel => 'Feature x1',
    ylabel => 'Feature x2',
    xrange => [0, 4.5],
    yrange => [0, 4.5] },
);
EOF
  );
}

sub done {'
  undef $w;
'}

1;
