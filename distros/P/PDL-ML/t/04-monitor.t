use 5.016;
use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Monitor qw(
    js_divergence
    psi
    ks_statistic
    check_drift
    slice_metrics
);

# js_divergence
is(js_divergence(pdl([0.5, 0.5]), pdl([0.5, 0.5])), 0, 'identical distributions have 0 JS divergence');
my $js_disjoint = js_divergence(pdl([1, 0]), pdl([0, 1]));
ok(abs($js_disjoint - 1.0) < 1e-9, 'disjoint distributions have base-2 JS divergence 1.0');
my $js_e = js_divergence(pdl([2, 0]), pdl([0, 2]), base => 'e');
ok(abs($js_e - log(2)) < 1e-9, 'base-e JS divergence auto-normalizes and equals ln(2)');

ok(!eval { js_divergence(pdl([]), pdl([])); 1 }, 'js_divergence croaks on empty');
ok(!eval { js_divergence(pdl([1, 2]), pdl([1])); 1 }, 'js_divergence croaks on length mismatch');
ok(!eval { js_divergence(pdl([-1, 2]), pdl([1, 1])); 1 }, 'js_divergence croaks on negative');
ok(!eval { js_divergence(pdl([0, 0]), pdl([1, 1])); 1 }, 'js_divergence croaks on zero-sum');

my $bad = pdl([1.0, 2.0])->setbadat(0);
ok(!eval { js_divergence($bad, pdl([1, 1])); 1 }, 'js_divergence croaks on BAD');

# psi
my $base = sequence(100);
my $same = sequence(100);
ok(psi($base, $same) < 1e-9, 'identical samples have ~0 PSI');

my $shifted = sequence(100) + 50;
ok(psi($base, $shifted) > 0.5, 'shifted distribution has high PSI');

# Constant expected
is(psi(pdl([5, 5, 5]), pdl([5, 5, 5])), 0, 'constant expected == constant actual gives PSI 0');
ok(psi(pdl([5, 5, 5]), pdl([5, 6, 7])) > 0.5, 'constant expected != actual gives positive PSI');

# Low-cardinality non-constant feature
my $bin_exp = pdl([0, 0, 0, 0, 0, 1, 1, 1, 1, 1]);
my $bin_act = pdl([0, 1, 1, 1, 1, 1, 1, 1, 1, 1]);
ok(psi($bin_exp, $bin_act, bins => 10) > 0.1, 'low-cardinality binary feature falls back to distinct bins');

ok(!eval { psi($base, $same, bins => 0); 1 }, 'psi croaks on bins < 1');
ok(!eval { psi($base, $same, eps => 0); 1 }, 'psi croaks on eps <= 0');

# ks_statistic
is(ks_statistic($base, $same), 0, 'identical samples have KS 0');
is(ks_statistic(pdl([1, 2, 3]), pdl([10, 11, 12])), 1, 'disjoint samples have KS 1');

# check_drift
my $no_drift = check_drift($base, $same);
is($no_drift->{drifted}, 0, 'no drift on identical data');
my $yes_drift = check_drift($base, $shifted, threshold => 0.2, ks_threshold => 0.1);
is($yes_drift->{drifted}, 1, 'drift detected on shifted data');
ok(!eval { check_drift($base, $shifted, threshold => 0.2, psi_threshold => 0.2); 1 },
    'check_drift croaks when both threshold and psi_threshold are passed');

# slice_metrics
my $y_true = [1, 1, 0, 0, 1, 1, 0, 0];
my $y_pred = [1, 1, 0, 0, 1, 0, 1, 0];
my $groups = ['A', 'A', 'A', 'A', 'B', 'B', 'B', 'B'];
my $sm = slice_metrics($y_true, $y_pred, $groups);
is($sm->{groups}{A}{accuracy}, 1, 'group A accuracy is 1');
is($sm->{groups}{A}{tpr}, 1, 'group A TPR is 1');
is($sm->{groups}{A}{fpr}, 0, 'group A FPR is 0');
is($sm->{groups}{B}{tpr}, 0.5, 'group B TPR is 0.5');
is($sm->{groups}{B}{fpr}, 0.5, 'group B FPR is 0.5');
is($sm->{demographic_parity_diff}, 0, 'demographic parity diff is 0');
is($sm->{equalized_odds_diff}, 0.5, 'equalized odds diff is 0.5');

# Zero denominator handling
my $sm_zero = slice_metrics([0, 0, 1, 1], [0, 1, 1, 1], ['A', 'A', 'B', 'B']);
ok(!defined $sm_zero->{groups}{A}{tpr}, 'group A TPR is undef when no positives');
ok(!defined $sm_zero->{groups}{B}{fpr}, 'group B FPR is undef when no negatives');
is($sm_zero->{demographic_parity_diff}, 0.5, 'demographic parity diff computed despite undef TPR/FPR');
ok(!defined $sm_zero->{equalized_odds_diff}, 'equalized odds diff is undef when <2 valid groups for TPR and FPR');

done_testing;
