use strict;
use warnings;
use Test::More;

use Meteorology::Palmer;

# Replicates Table 2 in Alley (1984):
# "The Palmer Drought Severity Index: limitations and assumptions"
# Journal of Climate and Applied Meteorology, 23, 1100-1109.

my $TOL = 0.01;

sub is_close {
    my ($got, $exp, $label, $tol) = @_;
    $tol = $TOL unless defined $tol;
    ok(abs($got - $exp) <= $tol, "$label (got=$got, exp=$exp)");
}

my $palmer = Meteorology::Palmer->new({
    AWC       => 6.0,
    TIMESCALE => 'month',
});

# [ z_index, x1, x2, x3, uaccum, pe ]
my @table = (
    [ -2.75,  0.00,  0.00, -4.75,  0.00,  0.00 ],
    [  0.36,  0.12,  0.00, -4.14,  0.51,  0.05 ],
    [ -0.51,  0.00, -0.17, -3.88,  0.15,  0.01 ],
    [  3.83,  1.28,  0.00, -2.21,  4.13,  0.45 ],
    [ -0.89,  0.85, -0.30, -2.27,  3.39,  0.40 ],
    [  1.15,  1.14,  0.00, -1.66,  4.69,  0.59 ],
    [ -0.34,  0.91, -0.11, -1.60,  4.50,  0.59 ],
    [ -1.41,  0.35, -0.57, -1.91,  3.24,  0.44 ],
    [ -2.89,  0.00, -1.48, -2.67,  0.50,  0.07 ],
    [  0.05,  0.02, -1.31, -2.38,  0.70,  0.11 ],
    [  4.12,  1.39,  0.00, -0.76,  4.97,  0.89 ],
    [  4.08,  2.61,  0.00,  2.61,  0.00,  1.00 ],
    [  1.88,  0.00,  0.00,  2.96,  0.00,  0.00 ],
);

my $prev_x1     = 0.0;
my $prev_x2     = 0.0;
my $prev_x3     = -4.27;
my $prev_uaccum = 0.0;

my @steps;

for my $t (0 .. $#table) {
    my ($z, $exp_x1, $exp_x2, $exp_x3, $exp_u, $exp_pe) = @{ $table[$t] };

    my $res = $palmer->accountings({
        Z_INDEX     => $z,
        PREV_X1     => $prev_x1,
        PREV_X2     => $prev_x2,
        PREV_X3     => $prev_x3,
        PREV_UACCUM => $prev_uaccum,
    });

    my ($x1, $x2, $x3, $uaccum, $pe) = @{$res}{qw(X1 X2 X3 UACCUM PROB_SPELL_END)};

    ok($x1 == $x1 && $x2 == $x2 && $x3 == $x3, "step $t ($z): X1/X2/X3 are finite");
    ok($uaccum == $uaccum && $pe == $pe,       "step $t ($z): UACCUM/Pe are finite");
    ok($pe >= 0.0 && $pe <= 1.0,               "step $t ($z): Pe in [0, 1]");

    is_close($x1,     $exp_x1, "step $t ($z): X1");
    is_close($x2,     $exp_x2, "step $t ($z): X2");
    is_close($x3,     $exp_x3, "step $t ($z): X3");
    is_close($uaccum, $exp_u,  "step $t ($z): UACCUM");
    is_close($pe,     $exp_pe, "step $t ($z): Pe");

    push @steps, $res;
    $prev_x1     = $x1;
    $prev_x2     = $x2;
    $prev_x3     = $x3;
    $prev_uaccum = $uaccum;
}

my $pdsi = $palmer->backtrack(\@steps);
is(scalar(@$pdsi), scalar(@table), 'backtrack() returns 13 monthly PDSI values');

done_testing;
