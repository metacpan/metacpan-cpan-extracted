#!/usr/bin/perl -w

# Tests for elementary math and statistical utility methods in Number::WithError

use strict;
use warnings;
use File::Basename ();
use File::Spec;
use lib ();
BEGIN {
    $| = 1;
    unless ( $ENV{HARNESS_ACTIVE} ) {
        my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), File::Spec->updir() );
        chdir $root or die "chdir($root): $!";
        lib->import(
            File::Spec->catdir( 'blib', 'lib' ),
            'lib',
        );
    }
}

use Test::More 0.88;
use Number::WithError qw(:all);

use constant EPS => 1e-8;
use constant PI  => 4 * atan2(1, 1);

sub numeq {
    my ($got, $exp) = @_;
    return 0 if !defined($got) || !defined($exp);
    return abs($got - $exp) < EPS;
}

# 1. Elementary math methods (float + Math::BigFloat)
{
    my $e = witherror(0, 0.1)->exp();
    isa_ok( $e, 'Number::WithError', 'exp(0)' );
    ok( numeq($e->{num}, 1), 'exp(0) == 1' );
    ok( numeq($e->{errors}[0], 0.1), 'exp(0 +/- 0.1) err == 0.1' );

    my $l10 = witherror(100, 10)->log10();
    ok( numeq($l10->{num}, 2), 'log10(100) == 2' );
    ok( numeq($l10->{errors}[0], 10 / (100 * log(10))), 'log10(100 +/- 10) err' );
    ok( !defined(witherror(0, 0.1)->log10()),  'log10(0) -> undef' );
    ok( !defined(witherror(-5, 0.1)->log10()), 'log10(-5) -> undef' );

    my $as = witherror(0.5, 0.1)->asin();
    ok( numeq($as->{num}, PI / 6), 'asin(0.5) == pi/6' );
    ok( numeq($as->{errors}[0], 0.1 / sqrt(1 - 0.25)), 'asin(0.5) err' );
    ok( !defined(witherror(1.5, 0.1)->asin()), 'asin(1.5) -> undef' );
    ok( !defined(witherror(1, 0.1)->asin()),   'asin(1 +/- 0.1) -> undef' );
    ok( numeq(witherror(1, 0)->asin()->{num}, PI / 2), 'asin(1 +/- 0) == pi/2' );

    my $ac = witherror(0.5, [0.2, 0.1])->acos();
    ok( numeq($ac->{num}, PI / 3), 'acos(0.5) == pi/3' );
    my $d_ac = 1 / sqrt(1 - 0.25);
    ok( numeq($ac->{errors}[0][0], 0.1 * $d_ac), 'acos swaps asym upper' );
    ok( numeq($ac->{errors}[0][1], 0.2 * $d_ac), 'acos swaps asym lower' );
    ok( !defined(witherror(-1.5, 0.1)->acos()), 'acos(-1.5) -> undef' );

    my $at = witherror(1, 0.2)->atan();
    ok( numeq($at->{num}, PI / 4), 'atan(1) == pi/4' );
    ok( numeq($at->{errors}[0], 0.2 / 2), 'atan(1 +/- 0.2) err == 0.1' );

    my $sh = witherror(0, 0.2)->sinh();
    ok( numeq($sh->{num}, 0), 'sinh(0) == 0' );
    ok( numeq($sh->{errors}[0], 0.2), 'sinh(0 +/- 0.2) err == 0.2' );

    my $ch = witherror(0, 0.2)->cosh();
    ok( numeq($ch->{num}, 1), 'cosh(0) == 1' );
    ok( numeq($ch->{errors}[0], 0), 'cosh(0 +/- 0.2) err == 0' );

    my $ch_neg = witherror(-1, [0.2, 0.1])->cosh();
    my $sinh_1 = (exp(1) - exp(-1)) / 2;
    ok( numeq($ch_neg->{errors}[0][0], 0.1 * $sinh_1), 'cosh(-1) swaps asym upper' );
    ok( numeq($ch_neg->{errors}[0][1], 0.2 * $sinh_1), 'cosh(-1) swaps asym lower' );

    my $th = witherror(0, 0.2)->tanh();
    ok( numeq($th->{num}, 0), 'tanh(0) == 0' );
    ok( numeq($th->{errors}[0], 0.2), 'tanh(0 +/- 0.2) err == 0.2' );

    # Math::BigFloat elementary functions
    my $be = witherror_big('1', '0.1')->exp();
    isa_ok( $be->{num}, 'Math::BigFloat', 'big exp()' );
    ok( numeq($be->{num}, exp(1)), 'big exp(1) value' );
    ok( numeq($be->{errors}[0], 0.1 * exp(1)), 'big exp(1) err' );

    my $bl10 = witherror_big('100', '10')->log10();
    isa_ok( $bl10->{num}, 'Math::BigFloat', 'big log10()' );
    ok( numeq($bl10->{num}, 2), 'big log10(100) value' );

    my $bat = witherror_big('1', '0.2')->atan();
    isa_ok( $bat->{num}, 'Math::BigFloat', 'big atan()' );
    ok( numeq($bat->{num}, PI / 4), 'big atan(1) value' );
}

# 2. total_error(), combine_errors(), relative_error(), z_score(), within_sigma()
{
    is( witherror(5)->total_error(), 0, 'total_error with no errors -> 0' );
    ok( numeq(witherror(5, 3, 4)->total_error(), 5), 'total_error(3, 4) -> 5' );

    my $asym = witherror(10, [3, 6], 4);
    my $tot  = $asym->total_error();
    is( ref($tot), 'ARRAY', 'total_error with asym -> arrayref' );
    ok( numeq($tot->[0], 5), 'total_error asym upper' );
    ok( numeq($tot->[1], sqrt(36 + 16)), 'total_error asym lower' );

    my $comb = witherror(5, 3, 4)->combine_errors();
    isa_ok( $comb, 'Number::WithError', 'combine_errors()' );
    is( $comb->{num}, 5, 'combine_errors() preserves value' );
    is( scalar(@{$comb->{errors}}), 1, 'combine_errors() has 1 error' );
    ok( numeq($comb->{errors}[0], 5), 'combine_errors() error == 5' );

    is( witherror(0, 0.1)->relative_error(), undef, 'relative_error(0) -> undef' );
    ok( numeq(witherror(-20, 3, 4)->relative_error(), 0.25), 'relative_error(-20, 3, 4) == 0.25' );

    my $m1 = witherror(10, 3);
    my $m2 = witherror(15, 4);
    ok( numeq($m1->z_score($m2), -1), 'z_score(10+/-3, 15+/-4) == -1' );
    ok( numeq($m2->z_score($m1),  1), 'z_score(15+/-4, 10+/-3) == 1' );
    ok( $m1->within_sigma($m2),       'within_sigma default (1 sigma) true' );
    ok( !$m1->within_sigma(20, 1),    'within_sigma(20, 1) false' );
    ok( $m1->within_sigma(13, 1),     'within_sigma with scalar arg' );

    # Asymmetric z_score uses appropriate side
    my $am1 = witherror(10, [10, 1]);
    my $am2 = witherror(12, [1, 10]);
    # am1 < am2: diff = -2, uses am1 upper (10) and am2 lower (10) -> sigma = sqrt(200)
    ok( numeq($am1->z_score($am2), -2 / sqrt(200)), 'asymmetric z_score uses facing bounds' );

    is( witherror(5)->z_score(5), undef, 'z_score with zero combined error -> undef' );
    is( witherror(5)->within_sigma(5), undef, 'within_sigma with zero combined error -> undef' );
}

# 3. square(), atan2(), hypot(), interval(), weighted_mean(), chi2(), reduced_chi2()
{
    # square()
    my $sq = witherror(3, 0.1)->square();
    isa_ok( $sq, 'Number::WithError', 'square()' );
    ok( numeq($sq->{num}, 9), 'square(3) == 9' );
    ok( numeq($sq->{errors}[0], 0.6), 'square(3 +/- 0.1) err == 0.6 (2*3*0.1)' );

    my $sq_neg = witherror(-3, [0.2, 0.1])->square();
    is_deeply( $sq_neg->{errors}[0], [0.6, 1.2], 'square(-3) swaps asym bounds' );

    # atan2()
    my $y = witherror(1, 0.1);
    my $x = witherror(1, 0.1);
    my $a_m = $y->atan2($x);
    my $a_o = atan2($y, $x);
    ok( numeq($a_m->{num}, PI / 4), 'atan2(1, 1) == pi/4' );
    ok( numeq($a_m->{errors}[0], sqrt(0.5 * 0.1**2)), 'atan2(1+/-0.1, 1+/-0.1) err' );
    ok( numeq($a_o->{num}, PI / 4), 'overload atan2(obj, obj)' );

    my $a_s1 = atan2($y, 1);
    ok( numeq($a_s1->{num}, PI / 4), 'overload atan2(obj, scalar)' );
    my $a_s2 = atan2(1, $x);
    ok( numeq($a_s2->{num}, PI / 4), 'overload atan2(scalar, obj)' );

    my $a_asym = atan2(witherror(1, [0.2, 0.1]), witherror(1, [0.2, 0.1]));
    # dy = +0.5, dx = -0.5 -> upper uses (0.2, 0.1), lower uses (0.1, 0.2)
    ok( numeq($a_asym->{errors}[0][0], sqrt(0.01 + 0.0025)), 'atan2 asym upper' );
    ok( numeq($a_asym->{errors}[0][1], sqrt(0.0025 + 0.01)), 'atan2 asym lower' );

    ok( !defined(atan2(witherror(0, 0.1), witherror(0, 0.1))), 'atan2(0, 0) -> undef' );
    ok( !defined(witherror(1, 0.1)->atan2('invalid')),        'atan2 invalid -> undef' );

    my $ba = atan2(witherror_big('1', '0.1'), witherror_big('1', '0.1'));
    isa_ok( $ba->{num}, 'Math::BigFloat', 'big atan2()' );
    ok( numeq($ba->{num}, PI / 4), 'big atan2(1, 1) value' );

    # hypot()
    my $h = witherror(3, 0.3)->hypot(witherror(4, 0.4));
    ok( numeq($h->{num}, 5), 'hypot(3, 4) == 5' );
    ok( numeq($h->{errors}[0], sqrt((0.6*0.3)**2 + (0.8*0.4)**2)), 'hypot(3, 4) err' );

    my $hh = witherror(3e200, 3e199)->hypot(witherror(4e200, 4e199));
    ok( numeq($hh->{num} / 1e200, 5), 'hypot(3e200, 4e200) avoids overflow' );
    ok( !defined(witherror(0, 0.1)->hypot(0)), 'hypot(0+/-0.1, 0) -> undef' );
    ok( numeq(witherror(0, 0)->hypot(0)->{num}, 0), 'hypot(0+/-0, 0) == 0' );

    # interval()
    my ($lo1, $hi1) = witherror(10, [2, 1])->interval();
    ok( numeq($lo1, 9),  'interval() lower' );
    ok( numeq($hi1, 12), 'interval() upper' );
    my ($lo2, $hi2) = witherror(10, [2, 1])->interval(2);
    ok( numeq($lo2, 8),  'interval(2) lower' );
    ok( numeq($hi2, 14), 'interval(2) upper' );

    # weighted_mean(), chi2(), reduced_chi2()
    my $wm1 = Number::WithError->weighted_mean(witherror(10, 2), witherror(14, 2));
    isa_ok( $wm1, 'Number::WithError', 'weighted_mean()' );
    ok( numeq($wm1->{num}, 12), 'weighted_mean equal errors' );
    ok( numeq($wm1->{errors}[0], sqrt(2)), 'weighted_mean equal errors sigma' );

    my $wm2 = Number::WithError->weighted_mean(witherror(10, 1), witherror(20, 2));
    # w1 = 1, w2 = 0.25 => mean = (10 + 5)/1.25 = 12, err = 1/sqrt(1.25)
    ok( numeq($wm2->{num}, 12), 'weighted_mean unequal errors' );
    ok( numeq($wm2->{errors}[0], 1 / sqrt(1.25)), 'weighted_mean unequal errors sigma' );

    my $wm_asym = Number::WithError->weighted_mean(witherror(10, [1, 3]), witherror(14, 2));
    ok( numeq($wm_asym->{num}, 12), 'weighted_mean asym uses average (1+3)/2 = 2' );

    ok( !defined(Number::WithError->weighted_mean()), 'weighted_mean() empty -> undef' );
    ok( !defined(Number::WithError->weighted_mean(witherror(5, 0))), 'weighted_mean zero err -> undef' );
    ok( !defined(Number::WithError->weighted_mean('invalid')), 'weighted_mean invalid -> undef' );

    my $c2 = Number::WithError->chi2(witherror(10, 2), witherror(14, 2));
    # mean=12, pulls = (-1)^2 + (+1)^2 = 2
    ok( numeq($c2, 2), 'chi2 == 2' );
    ok( numeq(Number::WithError->reduced_chi2(witherror(10, 2), witherror(14, 2)), 2), 'reduced_chi2 == 2' );
    ok( !defined(Number::WithError->chi2(witherror(10, 2))), 'chi2 with 1 element -> undef' );
    ok( !defined(Number::WithError->reduced_chi2(witherror(10, 2))), 'reduced_chi2 with 1 element -> undef' );

    my $wmb = Number::WithError->weighted_mean(witherror_big('10', '2'), witherror_big('14', '2'));
    isa_ok( $wmb->{num}, 'Math::BigFloat', 'weighted_mean BigFloat' );
    ok( numeq($wmb->{num}, 12), 'weighted_mean BigFloat value' );
}

done_testing();
