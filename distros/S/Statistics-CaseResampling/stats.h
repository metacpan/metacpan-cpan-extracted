#ifndef _S_CS_STATS_H_
#define _S_CS_STATS_H_
#ifdef _MSC_VER
#  define _USE_MATH_DEFINES
#endif

#include "EXTERN.h"
#include "perl.h"

#include "mt.h"
#include <float.h>

#define SWAP(a,b) tmp=(a);(a)=(b);(b)=tmp;

/*
 * On x87 / extended-precision platforms (FLT_EVAL_METHOD != 0),
 * force the Neumaier running sum `t = sum + x` to round to binary64
 * before computing the compensation term so spill-time rounding is
 * never lost.
 */
#if (defined(FLT_EVAL_METHOD) && FLT_EVAL_METHOD != 0) || defined(__i386__) || defined(_M_IX86)
#  define CS_NEUMAIER_VOLATILE volatile
#else
#  define CS_NEUMAIER_VOLATILE
#endif

#define CS_ISNAN(x) ((x) != (x))
#define CS_ISFINITE(x) (!CS_ISNAN(x) && !CS_ISNAN((x) - (x)))

/* O(n) selection algorithm selecting the kth value from the sample of size n */
double cs_select(double* sample, I32 n, U32 k);

/* O(n) quantile using Hyndman-Fan type 7 linear interpolation */
double cs_quantile(double* sample, I32 n, double p);

/* Two-endpoint O(n) quantiles with single NaN pass and partitioned subrange reuse */
void cs_quantile_pair(double* sample, I32 n, double p_lo, double p_hi,
                      double* q_lo_out, double* q_hi_out);

/* fast median in O(n) using selection (median == second quartile; legacy even-n behavior) */
double cs_median(double* sample, I32 n);

/* exact O(n) median averaging the two middle elements when n is even */
double cs_median_exact(double* sample, I32 n);

/* fast first quartile (25%) in O(n) using selection */
double cs_first_quartile(double* sample, I32 n);

/* fast third quartile (75%) in O(n) using selection */
double cs_third_quartile(double* sample, I32 n);

/* run-of-the-mill mean */
double cs_mean(double* sample, I32 n);

/* Return 1 if scaled resampling is needed to avoid sum overflow in cs_resample_mean */
int cs_mean_needs_scale(const double* sample, I32 n);

/* Fused single-pass bootstrap resample + Neumaier compensated mean without scratch copy */
double cs_resample_mean(const double* original, I32 n, struct mt* rdgen, int use_scale);

/* resample the sample into the provided destination array (doesn't malloc for you!) */
void do_resample(double* original, I32 n, struct mt* rdgen, double* dest);

/* an unoptimized quicksort implementation. Currently not used */
/* void cs_sort(double arr[], I32 beg, I32 end); */

/* median using the unoptimized quicksort. Currently not used */
/* double cs_median(double* sample, I32 n)  */


/* error function and inverse */
double cs_approx_erf(double x);
double cs_approx_erf_inv(double x);

/* standard normal CDF and inverse CDF (quantile) */
double cs_norm_cdf(double z);
double cs_norm_ppf(double p);

/* calculate the no. of std. dev. nsigma
 * from alpha, where alpha = 1 - P
 * and P is the probability that measurements
 * from a Gaussian are within mean +/- n*sigma.
 */
double cs_alpha_to_nsigma(double alpha);

/* inverse of cs_alpha_to_nsigma:
 * Calculate the probability that a measurement will be
 * outside the bounds of n*sigma around the mean.
 */
double cs_nsigma_to_alpha(double nsigma);

/* BCa bootstrap confidence limits */
void cs_bca_confidence_limits(
  double statistic,
  double* boot, I32 n_boot,
  double* jack, I32 n_jack,
  double confidence,
  double* lower_out, double* upper_out
);

/* Distribution-free exact binomial confidence limits for the median */
void cs_median_exact_confidence_limits(
  double* sample, I32 n,
  double confidence,
  double* lower_out, double* median_out, double* upper_out
);

/* Scaled single-pass sample/population standard deviation on a C array */
double cs_stddev(const double* sample, I32 n, double mean, int is_sample);

/* All-in-C BCa bootstrap confidence limits for the mean */
void cs_mean_bca_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, struct mt* rnd,
  double* lower_out, double* mean_out, double* upper_out
);

/* All-in-C studentized (bootstrap-t) confidence limits for the mean */
void cs_mean_studentized_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, struct mt* rnd,
  double* lower_out, double* mean_out, double* upper_out
);

typedef enum {
  CS_EST_MEAN = 0,
  CS_EST_MEDIAN = 1,
  CS_EST_TRIMMED_MEAN = 2
} cs_estimator_t;

typedef enum {
  CS_CI_EXACT = 0,
  CS_CI_PERCENTILE = 1,
  CS_CI_BCA = 2,
  CS_CI_BCA_FALLBACK_PERCENTILE = 3
} cs_ci_method_t;

typedef struct {
  double estimate;
  double ci_low;
  double ci_high;
  double bias_z0;
  double accel_a;
  cs_ci_method_t method;
} cs_ci_t;

typedef struct {
  cs_ci_t ratio_ci;
  cs_ci_t diff_ci;
} cs_compare_ci_t;

double cs_trimmed_mean_sorted(const double* sorted, I32 n, double trim_frac);
double cs_trimmed_mean(double* sample, I32 n, double trim_frac);

void cs_quantiles(
  double* sample, I32 n,
  const double* probs, I32 n_probs,
  double* out_quantiles
);

void cs_bca_confidence_limits_ex(
  double statistic,
  double* boot, I32 n_boot,
  double* jack, I32 n_jack,
  double confidence,
  cs_ci_t* out
);

void cs_trimmed_mean_percentile_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, double trim_frac, struct mt* rnd,
  cs_ci_t* out
);

void cs_trimmed_mean_bca_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, double trim_frac, struct mt* rnd,
  cs_ci_t* out
);

void cs_bootstrap_ci(
  double* sample, I32 n,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  int method_pref,
  struct mt* rnd,
  cs_ci_t* out
);

void cs_compare_bootstrap_unpaired(
  double* a, I32 n_a,
  double* b, I32 n_b,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  struct mt* rnd,
  cs_compare_ci_t* out
);

void cs_compare_bootstrap_paired(
  double* a, double* b, I32 n,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  struct mt* rnd,
  cs_compare_ci_t* out
);

#endif
