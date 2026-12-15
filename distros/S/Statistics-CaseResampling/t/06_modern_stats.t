use strict;
use warnings;
use Test::More;
use Statistics::CaseResampling ':all';

my $nan = 9**9**9 - 9**9**9;

sub is_nan {
  my ($x) = @_;
  return defined($x) && $x != $x;
}

sub is_close {
  my ($got, $exp, $tol, $name) = @_;
  $tol = 1e-12 unless defined $tol;
  my $diff = abs($got - $exp);
  my $scale = abs($exp) > 1 ? abs($exp) : 1;
  ok($diff <= $tol * $scale, "$name (got=$got, exp=$exp)");
}

# 1. trimmed_mean()
{
  my $s = [1, 2, 3, 4, 5, 6, 7, 8, 9, 100];
  is_close(trimmed_mean($s, 0.0), mean($s), 1e-12, 'trimmed_mean trim=0 matches mean');
  is_close(trimmed_mean($s, 0.1), (2+3+4+5+6+7+8+9)/8, 1e-12, 'trimmed_mean trim=0.1 drops 1 from each tail');
  is_close(trimmed_mean([100, 1, 2, 3, 4, 5, 6, 7, 8, 9], 0.1), 5.5, 1e-12, 'trimmed_mean invariant to input order');
  is_close(trimmed_mean([1..20]), 10.5, 1e-12, 'trimmed_mean default trim=0.05 on 1..20');
  is_close(trimmed_mean([5], 0.49), 5.0, 1e-12, 'trimmed_mean n=1 keeps single element');

  # Shift invariance at 1e12
  my $offset = 1e12;
  my $shifted = [map { $offset + $_ } @$s];
  is_close(trimmed_mean($shifted, 0.1) - $offset, 5.5, 1e-6, 'trimmed_mean shift-invariant at 1e12');

  ok(is_nan(trimmed_mean([1, $nan, 3, 4], 0.1)), 'trimmed_mean propagates NaN');

  eval { trimmed_mean([], 0.05) };
  ok($@, 'trimmed_mean rejects empty sample');
  eval { trimmed_mean([1..5], 0.5) };
  ok($@, 'trimmed_mean rejects trim >= 0.5');
  eval { trimmed_mean([1..5], -0.1) };
  ok($@, 'trimmed_mean rejects trim < 0');
  eval { trimmed_mean([1, undef, 3], 0.05) };
  ok($@, 'trimmed_mean rejects undef element');
}

# 2. quantiles()
{
  my $s = [42, 7, 19, 3, 99, 12, 55, 1, 28, 64];
  my @probs = (0.0, 0.05, 0.25, 0.5, 0.75, 0.95, 1.0);
  my $qs = quantiles($s, \@probs);
  is(scalar(@$qs), scalar(@probs), 'quantiles returns one value per probability');
  for my $i (0 .. $#probs) {
    is_close($qs->[$i], quantile($s, $probs[$i]), 1e-13, "quantiles matches quantile() at p=$probs[$i]");
  }
  is_deeply(quantiles($s, []), [], 'quantiles with empty probs returns []');

  my $nq = quantiles([1, $nan, 3], [0.25, 0.75]);
  ok(is_nan($nq->[0]) && is_nan($nq->[1]), 'quantiles propagates NaN');

  eval { quantiles([], [0.5]) };
  ok($@, 'quantiles rejects empty sample');
  eval { quantiles($s, [-0.1]) };
  ok($@, 'quantiles rejects p < 0');
  eval { quantiles($s, [1.1]) };
  ok($@, 'quantiles rejects p > 1');
  eval { quantiles($s, [$nan]) };
  ok($@, 'quantiles rejects NaN prob');
}

# 3. trimmed_mean_percentile_confidence_limits & trimmed_mean_bca_confidence_limits
with_seed(10601, sub {
  my $s = [1, 2, 3, 4, 5, 6, 7, 8, 9, 100];
  my ($lp, $ep, $up) = trimmed_mean_percentile_confidence_limits($s, 0.95, 1000, 0.1);
  is_close($ep, 5.5, 1e-12, 'trimmed_mean_percentile returns exact trimmed mean');
  cmp_ok($lp, '<=', $ep, 'trimmed_mean_percentile lower <= est');
  cmp_ok($ep, '<=', $up, 'trimmed_mean_percentile est <= upper');

  my ($lb, $eb, $ub) = trimmed_mean_bca_confidence_limits($s, 0.95, 1000, 0.1);
  is_close($eb, 5.5, 1e-12, 'trimmed_mean_bca returns exact trimmed mean');
  cmp_ok($lb, '<=', $eb, 'trimmed_mean_bca lower <= est');
  cmp_ok($eb, '<=', $ub, 'trimmed_mean_bca est <= upper');

  # Shift invariance at 1e12
  my $offset = 1e12;
  my $shifted = [map { $offset + $_ } @$s];
  my ($lb0, $eb0, $ub0) = with_seed(777, sub { trimmed_mean_bca_confidence_limits($s, 0.95, 500, 0.1) });
  my ($lb1, $eb1, $ub1) = with_seed(777, sub { trimmed_mean_bca_confidence_limits($shifted, 0.95, 500, 0.1) });
  is_close($lb1 - $offset, $lb0, 5e-4, 'trimmed_mean_bca lower shift-invariant at 1e12');
  is_close($eb1 - $offset, $eb0, 5e-4, 'trimmed_mean_bca est shift-invariant at 1e12');
  is_close($ub1 - $offset, $ub0, 5e-4, 'trimmed_mean_bca upper shift-invariant at 1e12');

  # Constant and n=1
  my ($lc, $ec, $uc) = trimmed_mean_bca_confidence_limits([7, 7, 7, 7], 0.95, 100, 0.1);
  is($lc, 7, 'trimmed_mean_bca constant lower == 7');
  is($ec, 7, 'trimmed_mean_bca constant est == 7');
  is($uc, 7, 'trimmed_mean_bca constant upper == 7');

  my ($l1, $e1, $u1) = trimmed_mean_bca_confidence_limits([9], 0.95, 100, 0.1);
  is($l1, 9, 'trimmed_mean_bca n=1 lower == 9');
  is($e1, 9, 'trimmed_mean_bca n=1 est == 9');
  is($u1, 9, 'trimmed_mean_bca n=1 upper == 9');

  my ($ln, $en, $un) = trimmed_mean_bca_confidence_limits([1, $nan, 3, 4], 0.95, 100, 0.1);
  ok(is_nan($ln) && is_nan($en) && is_nan($un), 'trimmed_mean_bca propagates NaN');
});

# 4. bootstrap_ci() & Golden Vector 1 (Quantized / Tied BCa Fallback)
with_seed(42, sub {
  # Golden Vector 1: quantized/tied median sample forces jackknife variance to 0
  my $quantized = [10, 10, 10, 10, 10, 10, 10, 10, 11, 12];
  my $res = bootstrap_ci($quantized, {
    estimator  => 'median',
    method     => 'bca',
    confidence => 0.95,
    resamples  => 2000,
  });
  is($res->{method}, 'bca_fallback_percentile', 'Golden Vector 1: quantized BCa falls back to percentile');
  is($res->{estimate}, 10, 'Golden Vector 1: median estimate is 10');
  cmp_ok($res->{ci_low}, '>=', 10.0, 'Golden Vector 1: finite ci_low >= 10.0');
  cmp_ok($res->{ci_high}, '<=', 12.0, 'Golden Vector 1: finite ci_high <= 12.0');
  cmp_ok($res->{ci_low}, '<=', $res->{ci_high}, 'Golden Vector 1: ci_low <= ci_high');

  # median + auto uses exact binomial CI
  my $med_auto = bootstrap_ci([1..20], { estimator => 'median', method => 'auto', confidence => 0.95 });
  is($med_auto->{method}, 'exact', 'bootstrap_ci median + auto selects exact');
  my ($el, $em, $eu) = median_exact_confidence_limits([1..20], 0.95);
  is_close($med_auto->{ci_low}, $el, 1e-13, 'bootstrap_ci median auto ci_low matches exact');
  is_close($med_auto->{estimate}, $em, 1e-13, 'bootstrap_ci median auto estimate matches exact');
  is_close($med_auto->{ci_high}, $eu, 1e-13, 'bootstrap_ci median auto ci_high matches exact');

  # mean + auto and trimmed_mean + auto
  my $mean_auto = bootstrap_ci([1, 2, 4, 7, 11, 16, 22, 29], {
    estimator => 'mean',
    resamples => 1000,
  });
  is($mean_auto->{method}, 'bca', 'bootstrap_ci mean + auto selects bca');
  cmp_ok($mean_auto->{ci_low}, '<=', $mean_auto->{estimate}, 'mean ci_low <= estimate');
  cmp_ok($mean_auto->{estimate}, '<=', $mean_auto->{ci_high}, 'mean estimate <= ci_high');

  my $tm_auto = bootstrap_ci([1, 2, 4, 7, 11, 16, 22, 29, 37, 200], {
    estimator => 'trimmed_mean',
    trim      => 0.1,
    resamples => 1000,
  });
  is($tm_auto->{method}, 'bca', 'bootstrap_ci trimmed_mean + auto selects bca');
  cmp_ok($tm_auto->{ci_low}, '<=', $tm_auto->{estimate}, 'trimmed_mean ci_low <= estimate');
  cmp_ok($tm_auto->{estimate}, '<=', $tm_auto->{ci_high}, 'trimmed_mean estimate <= ci_high');

  eval { bootstrap_ci([1..5], { estimator => 'mode' }) };
  ok($@, 'bootstrap_ci rejects unknown estimator');
  eval { bootstrap_ci([1..5], { method => 'bogus' }) };
  ok($@, 'bootstrap_ci rejects unknown method');
  eval { bootstrap_ci([1..5], { estimator => 'mean', method => 'exact' }) };
  ok($@, 'bootstrap_ci rejects exact method for mean');
});

# 5. compare_samples_bootstrap() & Golden Vector 6 (Paired Drift Cancellation)
with_seed(10602, sub {
  # Unpaired comparison
  my @a = (10.0, 10.2, 9.8, 10.1, 9.9, 10.0, 10.1, 9.9);
  my @b = (20.0, 20.4, 19.6, 20.2, 19.8, 20.0, 20.2, 19.8);
  my $cmp = compare_samples_bootstrap(\@a, \@b, {
    estimator  => 'median',
    resamples  => 1000,
    confidence => 0.95,
  });
  is_close($cmp->{diff}{estimate}, 10.0, 1e-12, 'unpaired diff estimate == 10');
  cmp_ok($cmp->{diff}{ci_low}, '<=', 10.0, 'unpaired diff ci_low <= 10');
  cmp_ok($cmp->{diff}{ci_high}, '>=', 10.0, 'unpaired diff ci_high >= 10');
  is_close($cmp->{ratio}{estimate}, 2.0, 1e-12, 'unpaired ratio estimate == 2');
  cmp_ok($cmp->{ratio}{ci_low}, '<=', 2.0, 'unpaired ratio ci_low <= 2');
  cmp_ok($cmp->{ratio}{ci_high}, '>=', 2.0, 'unpaired ratio ci_high >= 2');

  # Golden Vector 6: Paired interleaved drift cancellation
  my (@drift_a, @drift_b);
  for my $i (0 .. 29) {
    my $eps = ($i % 2 == 0) ? 0.02 : -0.02;
    push @drift_a, 10.0 + 0.5 * $i + $eps;
    push @drift_b, 11.0 + 0.5 * $i + $eps;
  }
  my $unpaired = compare_samples_bootstrap(\@drift_a, \@drift_b, {
    estimator => 'mean',
    paired    => 0,
    resamples => 1000,
  });
  my $paired = compare_samples_bootstrap(\@drift_a, \@drift_b, {
    estimator => 'mean',
    paired    => 1,
    resamples => 1000,
  });
  my $w_unpaired = $unpaired->{diff}{ci_high} - $unpaired->{diff}{ci_low};
  my $w_paired   = $paired->{diff}{ci_high}   - $paired->{diff}{ci_low};
  is_close($paired->{diff}{estimate}, 1.0, 1e-12, 'Golden Vector 6: paired diff estimate == 1.0');
  cmp_ok($w_paired, '<', 0.2 * $w_unpaired, "Golden Vector 6: paired CI width ($w_paired) << unpaired ($w_unpaired)");

  # Zero denominator safety
  my $z = compare_samples_bootstrap([0, 0, 0, 0], [1, 1, 1, 1], { resamples => 100 });
  ok(!is_nan($z->{ratio}{estimate}), 'zero-denominator ratio does not produce NaN');

  eval { compare_samples_bootstrap([1, 2], [1, 2, 3], { paired => 1 }) };
  ok($@, 'paired comparison rejects unequal sample lengths');
  eval { compare_samples_bootstrap([], [1, 2]) };
  ok($@, 'compare_samples_bootstrap rejects empty sample');
});

done_testing();
