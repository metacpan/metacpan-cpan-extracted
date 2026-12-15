#include "stats.h"
#include <math.h>

#ifndef M_PI
#  define M_PI 3.14159265358979323846264338327950288
#endif

#ifndef M_SQRT2
#  define M_SQRT2 1.41421356237309504880168872420969808
#endif

#ifndef M_LN2
#  define M_LN2 0.693147180559945309417232121458176568
#endif

#define CS_SQRT2PI  2.50662827463100050241576528481104525
#define CS_SQRTPI_2 0.886226925452758013649083741670572591

#if (defined(__STDC_VERSION__) && __STDC_VERSION__ >= 199901L) || (defined(_MSC_VER) && _MSC_VER >= 1800) || defined(__GNUC__) || defined(__clang__)
#  define CS_HAVE_C99_MATH 1
#else
#  define CS_HAVE_C99_MATH 0
#endif

#define SWAP(a,b) tmp=(a);(a)=(b);(b)=tmp;

static void
cs_heapsort(double* arr, U32 n)
{
  U32 start, end;
  double tmp;
  if (n <= 1)
    return;
  for (start = n / 2; start > 0; ) {
    U32 root;
    start--;
    root = start;
    while (2 * root + 1 < n) {
      U32 child = 2 * root + 1;
      if (child + 1 < n && arr[child] < arr[child + 1])
        child++;
      if (arr[root] >= arr[child])
        break;
      SWAP(arr[root], arr[child]);
      root = child;
    }
  }
  for (end = n - 1; end > 0; end--) {
    U32 root = 0;
    SWAP(arr[0], arr[end]);
    while (2 * root + 1 < end) {
      U32 child = 2 * root + 1;
      if (child + 1 < end && arr[child] < arr[child + 1])
        child++;
      if (arr[root] >= arr[child])
        break;
      SWAP(arr[root], arr[child]);
      root = child;
    }
  }
}

static U32
cs_partition(double* sample, U32 l, U32 ir)
{
  U32 mid = (l + ir) >> 1;
  U32 i, j;
  double a, tmp;

  SWAP(sample[mid], sample[l + 1]);
  if (sample[l] > sample[ir]) {
    SWAP(sample[l], sample[ir]);
  }
  if (sample[l + 1] > sample[ir]) {
    SWAP(sample[l + 1], sample[ir]);
  }
  if (sample[l] > sample[l + 1]) {
    SWAP(sample[l], sample[l + 1]);
  }

  i = l + 1;
  j = ir;
  a = sample[l + 1];
  while (1) {
    do i++; while (sample[i] < a);
    do j--; while (sample[j] > a);
    if (j < i)
      break;
    SWAP(sample[i], sample[j]);
  }
  sample[l + 1] = sample[j];
  sample[j] = a;
  return j;
}

static double
cs_select_nonan(double* sample, I32 n, U32 k) {
  U32 ir, j, l;
  double tmp;
  cs_u64 work = 0;
  cs_u64 limit;

  if (n <= 0)
    return 0.;
  if (k >= (U32)n)
    k = (U32)(n - 1);

  limit = (cs_u64)(U32)n * 6;
  l = 0;
  ir = (U32)(n - 1);
  while(1) {
    if (ir <= l+1) { 
      if (ir == l+1 && sample[ir] < sample[l]) {
	SWAP(sample[l], sample[ir]);
      }
      return sample[k];
    }
    else {
      work += (cs_u64)(ir - l + 1);
      if (work > limit) {
        cs_heapsort(sample + l, ir - l + 1);
        return sample[k];
      }
      j = cs_partition(sample, l, ir);
      if (j >= k)
        ir = j-1; 
      if (j <= k)
        l = j+1;
    }
  }
}

double
cs_select(double* sample, I32 n, U32 k) {
  U32 i;
  if (n <= 0)
    return 0.;
  /* Propagate NaN deterministically regardless of element permutation */
  for (i = 0; i < (U32)n; ++i) {
    if (CS_ISNAN(sample[i]))
      return sample[i];
  }
  return cs_select_nonan(sample, n, k);
}

static double
cs_min_slice(const double* sample, U32 start, U32 end)
{
  double m = sample[start];
  U32 i;
  for (i = start + 1; i < end; ++i) {
    if (sample[i] < m)
      m = sample[i];
  }
  return m;
}

double
cs_quantile(double* sample, I32 n, double p)
{
  double h, frac, val_lo, val_hi;
  U32 lo, hi;

  if (n <= 0)
    return 0.;
  if (CS_ISNAN(p))
    return p;
  if (p <= 0.0)
    p = 0.0;
  else if (p >= 1.0)
    p = 1.0;

  h = (double)(n - 1) * p;
  lo = (U32)floor(h);
  hi = (U32)ceil(h);
  if (lo >= (U32)n)
    lo = (U32)(n - 1);
  if (hi >= (U32)n)
    hi = (U32)(n - 1);
  frac = h - (double)lo;

  val_lo = cs_select(sample, n, lo);
  if (CS_ISNAN(val_lo) || lo == hi || frac == 0.0)
    return val_lo;

  /* Partition invariant of cs_select guarantees sample[lo+1..n-1] >= val_lo */
  val_hi = cs_min_slice(sample, lo + 1, (U32)n);
  if (val_lo == val_hi)
    return val_lo;
  return (1.0 - frac) * val_lo + frac * val_hi;
}

void
cs_quantile_pair(
  double* sample, I32 n,
  double p_lo, double p_hi,
  double* q_lo_out, double* q_hi_out)
{
  U32 i, l, ir, split = 0, lo_lo, hi_lo, lo_hi, hi_hi;
  double h_lo, frac_lo, h_hi, frac_hi;
  double v_hi_lo, v_hi_hi = 0.0, v_lo_lo, v_lo_hi;
  double q_lo, q_hi;
  cs_u64 work = 0, limit;
  int have_hi_next = 0, has_split = 0, sorted = 0;

  if (n <= 0) {
    *q_lo_out = 0.0;
    *q_hi_out = 0.0;
    return;
  }
  if (CS_ISNAN(p_lo) || CS_ISNAN(p_hi)) {
    double nan_p = CS_ISNAN(p_lo) ? p_lo : p_hi;
    *q_lo_out = nan_p;
    *q_hi_out = nan_p;
    return;
  }
  for (i = 0; i < (U32)n; ++i) {
    if (CS_ISNAN(sample[i])) {
      *q_lo_out = sample[i];
      *q_hi_out = sample[i];
      return;
    }
  }

  if (p_lo <= 0.0) p_lo = 0.0;
  else if (p_lo >= 1.0) p_lo = 1.0;
  if (p_hi <= 0.0) p_hi = 0.0;
  else if (p_hi >= 1.0) p_hi = 1.0;

  if (p_lo > p_hi) {
    double tmp_p = p_lo;
    double* tmp_ptr = q_lo_out;
    p_lo = p_hi;
    p_hi = tmp_p;
    q_lo_out = q_hi_out;
    q_hi_out = tmp_ptr;
  }

  h_lo = (double)(n - 1) * p_lo;
  lo_lo = (U32)floor(h_lo);
  hi_lo = (U32)ceil(h_lo);
  if (lo_lo >= (U32)n) lo_lo = (U32)(n - 1);
  if (hi_lo >= (U32)n) hi_lo = (U32)(n - 1);
  frac_lo = h_lo - (double)lo_lo;

  h_hi = (double)(n - 1) * p_hi;
  lo_hi = (U32)floor(h_hi);
  hi_hi = (U32)ceil(h_hi);
  if (lo_hi >= (U32)n) lo_hi = (U32)(n - 1);
  if (hi_hi >= (U32)n) hi_hi = (U32)(n - 1);
  frac_hi = h_hi - (double)lo_hi;

  /* Share top-level partitioning until a pivot separates or meets [lo_lo, lo_hi] */
  limit = (cs_u64)(U32)n * 6;
  l = 0;
  ir = (U32)(n - 1);
  while (ir > l + 1) {
    U32 j;
    work += (cs_u64)(ir - l + 1);
    if (work > limit) {
      cs_heapsort(sample + l, ir - l + 1);
      sorted = 1;
      break;
    }
    j = cs_partition(sample, l, ir);
    if (lo_hi < j) {
      ir = j - 1;
    }
    else if (lo_lo > j) {
      l = j + 1;
    }
    else {
      split = j;
      has_split = 1;
      break;
    }
  }

  if (sorted || !has_split) {
    double tmp;
    if (!sorted && ir == l + 1 && sample[ir] < sample[l]) {
      SWAP(sample[l], sample[ir]);
    }
    v_lo_lo = sample[lo_lo];
    q_lo = (lo_lo == hi_lo || frac_lo == 0.0 || v_lo_lo == sample[hi_lo])
      ? v_lo_lo
      : (1.0 - frac_lo) * v_lo_lo + frac_lo * sample[hi_lo];
    v_hi_lo = sample[lo_hi];
    q_hi = (lo_hi == hi_hi || frac_hi == 0.0 || v_hi_lo == sample[hi_hi])
      ? v_hi_lo
      : (1.0 - frac_hi) * v_hi_lo + frac_hi * sample[hi_hi];
  }
  else {
    v_lo_lo = (lo_lo == split)
      ? sample[split]
      : cs_select_nonan(sample + l, (I32)(split - l), lo_lo - l);
    v_hi_lo = (lo_hi == split)
      ? sample[split]
      : cs_select_nonan(sample + split + 1, (I32)(ir - split), lo_hi - (split + 1));

    if (lo_hi == hi_hi || frac_hi == 0.0) {
      q_hi = v_hi_lo;
    }
    else {
      v_hi_hi = (hi_hi <= ir)
        ? cs_min_slice(sample, lo_hi + 1, ir + 1)
        : sample[ir + 1];
      have_hi_next = 1;
      q_hi = (v_hi_lo == v_hi_hi)
        ? v_hi_lo
        : (1.0 - frac_hi) * v_hi_lo + frac_hi * v_hi_hi;
    }

    if (lo_lo == hi_lo || frac_lo == 0.0) {
      q_lo = v_lo_lo;
    }
    else {
      if (lo_lo < split) {
        v_lo_hi = (hi_lo == split)
          ? sample[split]
          : cs_min_slice(sample, lo_lo + 1, split);
      }
      else if (lo_hi > split) {
        v_lo_hi = (hi_lo == lo_hi)
          ? v_hi_lo
          : cs_min_slice(sample, split + 1, lo_hi);
      }
      else {
        if (!have_hi_next) {
          v_hi_hi = (hi_lo <= ir)
            ? cs_min_slice(sample, split + 1, ir + 1)
            : sample[ir + 1];
        }
        v_lo_hi = v_hi_hi;
      }
      q_lo = (v_lo_lo == v_lo_hi)
        ? v_lo_lo
        : (1.0 - frac_lo) * v_lo_lo + frac_lo * v_lo_hi;
    }
  }

  *q_lo_out = q_lo;
  *q_hi_out = q_hi;
}

double
cs_median(double* sample, I32 n)
{
  return cs_quantile(sample, n, 0.5);
}

double
cs_median_exact(double* sample, I32 n)
{
  return cs_quantile(sample, n, 0.5);
}


double
cs_first_quartile(double* sample, I32 n)
{
  return cs_quantile(sample, n, 0.25);
}


double
cs_third_quartile(double* sample, I32 n)
{
  return cs_quantile(sample, n, 0.75);
}


double
cs_mean(double* sample, I32 n)
{
  I32 i;
  double sum = 0.;
  double c = 0.;
  int has_nonfinite = 0;

  if (n <= 0)
    return 0.;

  for (i = 0; i < n; ++i) {
    double x = sample[i];
    CS_NEUMAIER_VOLATILE double t_store;
    double t;
    if (!CS_ISFINITE(x))
      has_nonfinite = 1;
    t_store = sum + x;
    t = t_store;
    if (CS_ISFINITE(t)) {
      if (fabs(sum) >= fabs(x))
        c += (sum - t) + x;
      else
        c += (x - t) + sum;
    }
    sum = t;
  }

  if (CS_ISFINITE(sum)) {
    double total = sum + c;
    if (CS_ISFINITE(total))
      return total / (double)n;
  }

  if (has_nonfinite)
    return sum / (double)n;

  /* All inputs were finite, but sum overflowed: compute scaled incremental mean */
  {
    double m = 0.;
    for (i = 0; i < n; ++i) {
      double d = (double)(i + 1);
      m = m * ((double)i / d) + sample[i] / d;
    }
    return m;
  }
}

static uint32_t
cs_mt_next(struct mt *self)
{
  uint32_t y;
  if (self->mti >= N)
    mt_twist(self);
  y  = self->mt[self->mti++];
  y ^= y >> 11;
  y ^= (y << 7) & 0x9d2c5680UL;
  y ^= (y << 15) & 0xefc60000UL;
  y ^= y >> 18;
  return y;
}

static uint32_t
cs_mt_bounded(struct mt *self, uint32_t range)
{
  uint32_t x, l;
  cs_u64 m;
  if (range <= 1)
    return 0;
  x = cs_mt_next(self);
  m = (cs_u64)x * (cs_u64)range;
  l = (uint32_t)m;
  if (l < range) {
    uint32_t t = (uint32_t)(0u - range) % range;
    while (l < t) {
      x = cs_mt_next(self);
      m = (cs_u64)x * (cs_u64)range;
      l = (uint32_t)m;
    }
  }
  return (uint32_t)(m >> 32);
}

void
do_resample(double* original, I32 n, struct mt* rdgen, double* dest)
{
  I32 i;
  if (n <= 0)
    return;
  for (i = 0; i < n; ++i) {
    dest[i] = original[cs_mt_bounded(rdgen, (uint32_t)n)];
  }
}

int
cs_mean_needs_scale(const double* sample, I32 n)
{
  I32 i;
  for (i = 0; i < n; ++i) {
    double x = sample[i];
    if (CS_ISFINITE(x) && fabs(x) > 1e290)
      return 1;
  }
  return 0;
}

double
cs_resample_mean(const double* original, I32 n, struct mt* rdgen, int use_scale)
{
  /* Exact powers of two (2^-32 and 2^32) prevent sum overflow without rounding loss */
  const double scale = 2.3283064365386962890625e-10;
  const double inv_scale = 4294967296.0;
  I32 i;
  double sum = 0.;
  double c = 0.;

  if (n <= 0)
    return 0.;

  if (!use_scale) {
    for (i = 0; i < n; ++i) {
      double x = original[cs_mt_bounded(rdgen, (uint32_t)n)];
      CS_NEUMAIER_VOLATILE double t_store;
      double t;
      t_store = sum + x;
      t = t_store;
      if (CS_ISFINITE(t)) {
        if (fabs(sum) >= fabs(x))
          c += (sum - t) + x;
        else
          c += (x - t) + sum;
      }
      sum = t;
    }

    if (CS_ISFINITE(sum)) {
      double total = sum + c;
      if (CS_ISFINITE(total))
        return total / (double)n;
    }
    return sum / (double)n;
  }

  for (i = 0; i < n; ++i) {
    double x = original[cs_mt_bounded(rdgen, (uint32_t)n)] * scale;
    CS_NEUMAIER_VOLATILE double t_store;
    double t;
    t_store = sum + x;
    t = t_store;
    if (CS_ISFINITE(t)) {
      if (fabs(sum) >= fabs(x))
        c += (sum - t) + x;
      else
        c += (x - t) + sum;
    }
    sum = t;
  }

  if (CS_ISFINITE(sum)) {
    double total = sum + c;
    if (CS_ISFINITE(total))
      return (total / (double)n) * inv_scale;
  }
  return (sum / (double)n) * inv_scale;
}

static double
cs_erfc_impl(double x)
{
#if CS_HAVE_C99_MATH
  return erfc(x);
#else
  /* Fallback for pre-C99 compilers */
  if (x < 0.0)
    return 2.0 - cs_erfc_impl(-x);
  if (x > 27.0)
    return 0.0;
  {
    /* Abramowitz & Stegun 7.1.26 */
    const double t = 1.0 / (1.0 + 0.3275911 * x);
    const double poly = t * (0.254829592
      + t * (-0.284496736
      + t * (1.421413741
      + t * (-1.453152027
      + t * 1.061405429))));
    return poly * exp(-x * x);
  }
#endif
}

double
cs_approx_erf(double x)
{
#if CS_HAVE_C99_MATH
  return erf(x);
#else
  if (fabs(x) < 1e-4) {
    const double x2 = x * x;
    return (2.0 / sqrt(M_PI)) * x * (1.0 - x2 / 3.0 + x2 * x2 / 10.0);
  }
  return (x < 0.0) ? -(1.0 - cs_erfc_impl(-x)) : (1.0 - cs_erfc_impl(x));
#endif
}

double
cs_norm_cdf(double z)
{
  return 0.5 * cs_erfc_impl(-z / M_SQRT2);
}

double
cs_norm_ppf(double p)
{
  static const double a1 = -3.969683028665376e+01;
  static const double a2 =  2.209460984245205e+02;
  static const double a3 = -2.759285104469687e+02;
  static const double a4 =  1.383577518672690e+02;
  static const double a5 = -3.066479806614716e+01;
  static const double a6 =  2.506628277459239e+00;

  static const double b1 = -5.447609879822406e+01;
  static const double b2 =  1.615858368580409e+02;
  static const double b3 = -1.556989798598866e+02;
  static const double b4 =  6.680131188771972e+01;
  static const double b5 = -1.328068155288572e+01;

  static const double c1 = -7.784894002430293e-03;
  static const double c2 = -3.223964580411365e-01;
  static const double c3 = -2.400758277161838e+00;
  static const double c4 = -2.549732539343734e+00;
  static const double c5 =  4.374664141464968e+00;
  static const double c6 =  2.938163982698783e+00;

  static const double d1 =  7.784695709041462e-03;
  static const double d2 =  3.224671290700398e-01;
  static const double d3 =  2.445134137142996e+00;
  static const double d4 =  3.754408661907416e+00;

  const double p_low  = 0.02425;
  const double p_high = 1.0 - p_low;
  double q, r, z, e, u;

  if (CS_ISNAN(p))
    return p;
  if (p < 0.0 || p > 1.0)
    return log(-1.0); /* NaN */
  if (p == 0.0)
    return log(0.0);  /* -Inf */
  if (p == 1.0)
    return -log(0.0); /* +Inf */

  if (p < p_low) {
    q = sqrt(-2.0 * log(p));
    z = (((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6)
      / ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0);
  }
  else if (p <= p_high) {
    q = p - 0.5;
    r = q * q;
    z = (((((a1 * r + a2) * r + a3) * r + a4) * r + a5) * r + a6) * q
      / (((((b1 * r + b2) * r + b3) * r + b4) * r + b5) * r + 1.0);
  }
  else {
    q = sqrt(-2.0 * log(1.0 - p));
    z = -(((((c1 * q + c2) * q + c3) * q + c4) * q + c5) * q + c6)
       / ((((d1 * q + d2) * q + d3) * q + d4) * q + 1.0);
  }

  /* One Halley refinement step for full IEEE-754 double precision */
  if (p < 0.25)
    e = 0.5 * cs_erfc_impl(-z / M_SQRT2) - p;
  else if (p > 0.75)
    e = (1.0 - p) - 0.5 * cs_erfc_impl(z / M_SQRT2);
  else
    e = 0.5 * cs_approx_erf(z / M_SQRT2) - (p - 0.5);

  u = e * CS_SQRT2PI * exp(0.5 * z * z);
  if (CS_ISFINITE(u)) {
    double denom = 1.0 + 0.5 * z * u;
    if (denom != 0.0)
      z -= u / denom;
  }

  return z;
}

double
cs_approx_erf_inv(double x)
{
  double z;

  if (CS_ISNAN(x))
    return x;
  if (x <= -1.0 || x >= 1.0) {
    if (x == 1.0)
      return -log(0.0);
    if (x == -1.0)
      return log(0.0);
    return log(-1.0);
  }
  if (x == 0.0)
    return 0.0;

  if (x > 0.0)
    z = -cs_norm_ppf(0.5 * (1.0 - x)) / M_SQRT2;
  else
    z = cs_norm_ppf(0.5 * (1.0 + x)) / M_SQRT2;

  /* Halley step directly on erf(z) - x avoids 1 - x cancellation near 0 */
  if (fabs(x) < 0.5) {
    double e = cs_approx_erf(z) - x;
    double u = e * CS_SQRTPI_2 * exp(z * z);
    if (CS_ISFINITE(u)) {
      double denom = 1.0 + z * u;
      if (denom != 0.0)
        z -= u / denom;
    }
  }

  return z;
}

double
cs_alpha_to_nsigma(double alpha)
{
  if (CS_ISNAN(alpha))
    return alpha;
  if (alpha > 0.0 && alpha < 2.0)
    return -cs_norm_ppf(0.5 * alpha);
  if (alpha == 0.0)
    return -log(0.0);
  if (alpha == 2.0)
    return log(0.0);
  return log(-1.0);
}

double
cs_nsigma_to_alpha(double nsigma)
{
  return cs_erfc_impl(nsigma / M_SQRT2);
}

static double
cs_lgamma_impl(double x)
{
#if CS_HAVE_C99_MATH
  return lgamma(x);
#else
  /* 9-term Lanczos approximation (g = 7) for x > 0 */
  static const double c[9] = {
     0.99999999999980993,
     676.5203681218851,
    -1259.1392167224028,
     771.32342877765313,
    -176.61502916214059,
     12.507343278686905,
    -0.13857109526572012,
     9.9843695780195716e-6,
     1.5056327351493116e-7
  };
  double z, sum, t;
  int i;
  if (x < 0.5)
    return log(M_PI / sin(M_PI * x)) - cs_lgamma_impl(1.0 - x);
  z = x - 1.0;
  sum = c[0];
  for (i = 1; i < 9; ++i)
    sum += c[i] / (z + (double)i);
  t = z + 7.5;
  return 0.5 * log(2.0 * M_PI) + (z + 0.5) * log(t) - t + log(sum);
#endif
}

static double
cs_bca_adj_prob(double z0, double a, double z_val)
{
  double num = z0 + z_val;
  double denom = 1.0 - a * num;
  double p;
  if (denom <= 0.0)
    return (num < 0.0) ? 0.0 : 1.0;
  p = cs_norm_cdf(z0 + num / denom);
  if (p < 0.0) return 0.0;
  if (p > 1.0) return 1.0;
  return p;
}

void
cs_bca_confidence_limits_ex(
  double statistic,
  double* boot, I32 n_boot,
  double* jack, I32 n_jack,
  double confidence,
  cs_ci_t* out)
{
  I32 i, n_less = 0, n_eq = 0;
  double p0, z0, jack_mean, max_d = 0.0, a = 0.0;
  double alpha, z_lo, z_hi, p_lo, p_hi;
  double s2 = 0.0, s3 = 0.0;

  out->estimate = statistic;
  out->bias_z0 = 0.0;
  out->accel_a = 0.0;
  out->method = CS_CI_BCA;

  if (CS_ISNAN(statistic)) {
    out->ci_low = statistic;
    out->ci_high = statistic;
    return;
  }
  for (i = 0; i < n_boot; ++i) {
    if (CS_ISNAN(boot[i])) {
      out->ci_low = boot[i];
      out->ci_high = boot[i];
      return;
    }
    if (boot[i] < statistic)
      n_less++;
    else if (boot[i] == statistic)
      n_eq++;
  }
  for (i = 0; i < n_jack; ++i) {
    if (CS_ISNAN(jack[i])) {
      out->ci_low = jack[i];
      out->ci_high = jack[i];
      return;
    }
  }

  /* Bias-correction factor z0 (with mid-p tie handling and boundary clamping) */
  if (n_boot <= 1) {
    p0 = 0.5;
  }
  else {
    double min_p = 0.5 / (double)n_boot;
    p0 = ((double)n_less + 0.5 * (double)n_eq) / (double)n_boot;
    if (p0 < min_p)
      p0 = min_p;
    else if (p0 > 1.0 - min_p)
      p0 = 1.0 - min_p;
  }
  z0 = cs_norm_ppf(p0);

  /* Acceleration factor a from jackknife leave-one-out replicates */
  if (n_jack >= 2) {
    jack_mean = cs_mean(jack, n_jack);
    for (i = 0; i < n_jack; ++i) {
      double ad = fabs(jack_mean - jack[i]);
      if (ad > max_d)
        max_d = ad;
    }
    if (max_d > 0.0 && CS_ISFINITE(max_d)) {
      for (i = 0; i < n_jack; ++i) {
        double d = (jack_mean - jack[i]) / max_d;
        double d2 = d * d;
        s2 += d2;
        s3 += d2 * d;
      }
    }
  }

  alpha = 1.0 - confidence;

  /* Degeneracy guard: fall back cleanly to percentile bootstrap if jackknife collapses */
  if (n_jack < 2 || max_d == 0.0 || !CS_ISFINITE(max_d) || s2 < 1e-15 || !CS_ISFINITE(z0)) {
    out->bias_z0 = 0.0;
    out->accel_a = 0.0;
    out->method = CS_CI_BCA_FALLBACK_PERCENTILE;
    cs_quantile_pair(boot, n_boot, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ci_low, &out->ci_high);
    return;
  }

  a = s3 / (6.0 * s2 * sqrt(s2));
  out->bias_z0 = z0;
  out->accel_a = a;
  out->method = CS_CI_BCA;

  z_lo = cs_norm_ppf(0.5 * alpha);
  z_hi = -z_lo;

  p_lo = cs_bca_adj_prob(z0, a, z_lo);
  p_hi = cs_bca_adj_prob(z0, a, z_hi);
  if (p_lo > p_hi) {
    double tmp = p_lo;
    p_lo = p_hi;
    p_hi = tmp;
  }

  cs_quantile_pair(boot, n_boot, p_lo, p_hi, &out->ci_low, &out->ci_high);
}

void
cs_bca_confidence_limits(
  double statistic,
  double* boot, I32 n_boot,
  double* jack, I32 n_jack,
  double confidence,
  double* lower_out, double* upper_out)
{
  cs_ci_t ci;
  cs_bca_confidence_limits_ex(statistic, boot, n_boot, jack, n_jack, confidence, &ci);
  *lower_out = ci.ci_low;
  *upper_out = ci.ci_high;
}

void
cs_median_exact_confidence_limits(
  double* sample, I32 n,
  double confidence,
  double* lower_out, double* median_out, double* upper_out)
{
  I32 m, k;
  double p, cov;
  U32 lower_idx, upper_idx;

  *median_out = cs_median_exact(sample, n);
  if (n <= 0 || CS_ISNAN(*median_out)) {
    *lower_out = *median_out;
    *upper_out = *median_out;
    return;
  }
  if (n == 1) {
    *lower_out = sample[0];
    *upper_out = sample[0];
    return;
  }

  /*
   * Exact distribution-free confidence interval via Binomial(n, 0.5):
   * P(X_(k) <= med <= X_(n-k+1)) = sum_{j=k}^{n-k} C(n,j) / 2^n.
   * Walk outward symmetrically from the mode m = floor(n/2).
   */
  m = n / 2;
  p = exp(
    cs_lgamma_impl((double)n + 1.0)
    - cs_lgamma_impl((double)m + 1.0)
    - cs_lgamma_impl((double)(n - m) + 1.0)
    - (double)n * M_LN2
  );

  k = m;
  if (n & 1)
    cov = 2.0 * p;
  else
    cov = p;

  while (k > 1 && cov < confidence - 1e-14) {
    p *= (double)k / (double)(n - k + 1);
    k--;
    cov += 2.0 * p;
  }

  lower_idx = (U32)(k - 1);
  upper_idx = (U32)(n - k);

  *lower_out = cs_select(sample, n, lower_idx);
  *upper_out = cs_select(sample, n, upper_idx);
}

double
cs_stddev(const double* sample, I32 n, double mean, int is_sample)
{
  I32 i;
  double scale = 0.;
  double ssq = 1.;
  int has_inf = 0;

  if (n <= 0 || (is_sample && n < 2))
    return 0.;
  if (CS_ISNAN(mean))
    return mean;
  if (!CS_ISFINITE(mean))
    has_inf = 1;

  for (i = 0; i < n; ++i) {
    double val = sample[i];
    double d, ad;
    if (CS_ISNAN(val))
      return val;
    d = val - mean;
    if (CS_ISNAN(d))
      return d;
    if (!CS_ISFINITE(d)) {
      has_inf = 1;
      continue;
    }
    ad = fabs(d);
    if (ad > 0.) {
      if (scale < ad) {
        double r = scale / ad;
        ssq = 1. + ssq * r * r;
        scale = ad;
      }
      else {
        double r = ad / scale;
        ssq += r * r;
      }
    }
  }

  if (has_inf)
    return HUGE_VAL;
  if (scale == 0.)
    return 0.;
  return scale * sqrt(ssq / (double)(is_sample ? n - 1 : n));
}

void
cs_mean_bca_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, struct mt* rnd,
  double* lower_out, double* mean_out, double* upper_out)
{
  double m;
  double *boot = NULL, *jack = NULL;
  I32 i;
  int use_scale;

  m = cs_mean(sample, n);
  *mean_out = m;
  if (n <= 0 || CS_ISNAN(m)) {
    *lower_out = m;
    *upper_out = m;
    return;
  }

  use_scale = cs_mean_needs_scale(sample, n);
  Newx(boot, runs, double);
  Newx(jack, n, double);

  for (i = 0; i < runs; ++i) {
    boot[i] = cs_resample_mean(sample, n, rnd, use_scale);
  }

  /* Leave-one-out deviations centered around m (shift/scale invariant for a) */
  if (n == 1) {
    jack[0] = 0.0;
  }
  else {
    int overflow = 0;
    for (i = 0; i < n; ++i) {
      double d = m - sample[i];
      if (!CS_ISFINITE(d) && CS_ISFINITE(m) && CS_ISFINITE(sample[i])) {
        overflow = 1;
        break;
      }
      jack[i] = d;
    }
    if (overflow) {
      for (i = 0; i < n; ++i)
        jack[i] = 0.5 * m - 0.5 * sample[i];
    }
  }

  cs_bca_confidence_limits(m, boot, runs, jack, n, confidence, lower_out, upper_out);

  Safefree(jack);
  Safefree(boot);
}

void
cs_mean_studentized_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, struct mt* rnd,
  double* lower_out, double* mean_out, double* upper_out)
{
  double m, se, alpha, t_lo, t_hi;
  double *tvals = NULL, *dest = NULL;
  I32 i;

  m = cs_mean(sample, n);
  *mean_out = m;
  if (n < 2 || CS_ISNAN(m)) {
    *lower_out = m;
    *upper_out = m;
    return;
  }

  se = cs_stddev(sample, n, m, 1) / sqrt((double)n);
  if (CS_ISNAN(se)) {
    *lower_out = se;
    *upper_out = se;
    return;
  }
  if (se == 0.0) {
    *lower_out = m;
    *upper_out = m;
    return;
  }
  if (!CS_ISFINITE(se)) {
    *lower_out = -HUGE_VAL;
    *upper_out = HUGE_VAL;
    return;
  }

  Newx(tvals, runs, double);
  Newx(dest, n, double);

  for (i = 0; i < runs; ++i) {
    double bm, bse;
    do_resample(sample, n, rnd, dest);
    bm = cs_mean(dest, n);
    bse = cs_stddev(dest, n, bm, 1) / sqrt((double)n);
    if (CS_ISNAN(bm) || CS_ISNAN(bse))
      tvals[i] = log(-1.0);
    else if (bse > 0.0)
      tvals[i] = (bm - m) / bse;
    else if (bm == m)
      tvals[i] = 0.0;
    else
      tvals[i] = (bm > m) ? HUGE_VAL : -HUGE_VAL;
  }

  alpha = 1.0 - confidence;
  cs_quantile_pair(tvals, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &t_lo, &t_hi);

  *lower_out = m - t_hi * se;
  *upper_out = m - t_lo * se;

  Safefree(dest);
  Safefree(tvals);
}

static double
cs_mean_const(const double* sample, I32 n)
{
  I32 i;
  double sum = 0.;
  double c = 0.;
  int has_nonfinite = 0;

  if (n <= 0)
    return 0.;

  for (i = 0; i < n; ++i) {
    double x = sample[i];
    CS_NEUMAIER_VOLATILE double t_store;
    double t;
    if (CS_ISNAN(x))
      return x;
    if (!CS_ISFINITE(x))
      has_nonfinite = 1;
    t_store = sum + x;
    t = t_store;
    if (CS_ISFINITE(t)) {
      if (fabs(sum) >= fabs(x))
        c += (sum - t) + x;
      else
        c += (x - t) + sum;
    }
    sum = t;
  }

  if (CS_ISFINITE(sum)) {
    double total = sum + c;
    if (CS_ISFINITE(total))
      return total / (double)n;
  }
  if (has_nonfinite)
    return sum / (double)n;

  {
    double m = 0.;
    for (i = 0; i < n; ++i) {
      double d = (double)(i + 1);
      m = m * ((double)i / d) + sample[i] / d;
    }
    return m;
  }
}

double
cs_trimmed_mean_sorted(const double* sorted, I32 n, double trim_frac)
{
  I32 i, k;
  if (n <= 0)
    return 0.;
  for (i = 0; i < n; ++i) {
    if (CS_ISNAN(sorted[i]))
      return sorted[i];
  }
  k = (I32)floor((double)n * trim_frac);
  if (k < 0)
    k = 0;
  if (2 * k >= n)
    k = (n - 1) / 2;
  return cs_mean_const(sorted + k, n - 2 * k);
}

double
cs_trimmed_mean(double* sample, I32 n, double trim_frac)
{
  I32 i, k;
  if (n <= 0)
    return 0.;
  for (i = 0; i < n; ++i) {
    if (CS_ISNAN(sample[i]))
      return sample[i];
  }
  k = (I32)floor((double)n * trim_frac);
  if (k < 0)
    k = 0;
  if (2 * k >= n)
    k = (n - 1) / 2;
  if (k == 0)
    return cs_mean_const(sample, n);
  cs_heapsort(sample, (U32)n);
  return cs_mean_const(sample + k, n - 2 * k);
}

void
cs_quantiles(
  double* sample, I32 n,
  const double* probs, I32 n_probs,
  double* out_quantiles)
{
  I32 i, j;
  if (n <= 0 || n_probs <= 0)
    return;
  for (i = 0; i < n; ++i) {
    if (CS_ISNAN(sample[i])) {
      for (j = 0; j < n_probs; ++j)
        out_quantiles[j] = sample[i];
      return;
    }
  }
  cs_heapsort(sample, (U32)n);
  for (j = 0; j < n_probs; ++j) {
    double p = probs[j];
    double h, frac;
    I32 lo, hi;
    if (CS_ISNAN(p)) {
      out_quantiles[j] = p;
      continue;
    }
    if (p <= 0.0) {
      out_quantiles[j] = sample[0];
      continue;
    }
    if (p >= 1.0) {
      out_quantiles[j] = sample[n - 1];
      continue;
    }
    h = p * (double)(n - 1);
    lo = (I32)floor(h);
    hi = (I32)ceil(h);
    if (lo < 0) lo = 0;
    if (hi >= n) hi = n - 1;
    frac = h - (double)lo;
    if (lo == hi || frac == 0.0)
      out_quantiles[j] = sample[lo];
    else
      out_quantiles[j] = sample[lo] + frac * (sample[hi] - sample[lo]);
  }
}

void
cs_trimmed_mean_percentile_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, double trim_frac, struct mt* rnd,
  cs_ci_t* out)
{
  double *sorted = NULL, *work = NULL, *boot = NULL;
  double est, alpha;
  I32 i;

  out->bias_z0 = 0.0;
  out->accel_a = 0.0;
  out->method = CS_CI_PERCENTILE;

  if (n <= 0) {
    out->estimate = 0.0;
    out->ci_low = 0.0;
    out->ci_high = 0.0;
    return;
  }

  Newx(sorted, n, double);
  Copy(sample, sorted, n, double);
  cs_heapsort(sorted, (U32)n);
  est = cs_trimmed_mean_sorted(sorted, n, trim_frac);
  out->estimate = est;

  if (CS_ISNAN(est) || n == 1) {
    out->ci_low = est;
    out->ci_high = est;
    Safefree(sorted);
    return;
  }

  Newx(work, n, double);
  Newx(boot, runs, double);
  for (i = 0; i < runs; ++i) {
    do_resample(sorted, n, rnd, work);
    boot[i] = cs_trimmed_mean(work, n, trim_frac);
  }
  alpha = 1.0 - confidence;
  cs_quantile_pair(boot, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ci_low, &out->ci_high);

  Safefree(boot);
  Safefree(work);
  Safefree(sorted);
}

void
cs_trimmed_mean_bca_confidence_limits(
  double* sample, I32 n,
  double confidence, I32 runs, double trim_frac, struct mt* rnd,
  cs_ci_t* out)
{
  double *sorted = NULL, *work = NULL, *boot = NULL, *jack = NULL;
  double est;
  I32 i;

  out->bias_z0 = 0.0;
  out->accel_a = 0.0;
  out->method = CS_CI_BCA;

  if (n <= 0) {
    out->estimate = 0.0;
    out->ci_low = 0.0;
    out->ci_high = 0.0;
    return;
  }

  Newx(sorted, n, double);
  Copy(sample, sorted, n, double);
  cs_heapsort(sorted, (U32)n);
  est = cs_trimmed_mean_sorted(sorted, n, trim_frac);
  out->estimate = est;

  if (CS_ISNAN(est)) {
    out->ci_low = est;
    out->ci_high = est;
    Safefree(sorted);
    return;
  }
  if (n == 1) {
    out->ci_low = est;
    out->ci_high = est;
    out->method = CS_CI_BCA_FALLBACK_PERCENTILE;
    Safefree(sorted);
    return;
  }

  Newx(work, n, double);
  Newx(boot, runs, double);
  Newx(jack, n, double);

  for (i = 0; i < runs; ++i) {
    do_resample(sorted, n, rnd, work);
    boot[i] = cs_trimmed_mean(work, n, trim_frac);
  }

  {
    I32 n1 = n - 1;
    I32 k1 = (I32)floor((double)n1 * trim_frac);
    I32 m1;
    double pivot = sorted[n / 2];
    if (k1 < 0) k1 = 0;
    if (2 * k1 >= n1) k1 = (n1 - 1) / 2;
    m1 = n1 - 2 * k1;

    if (CS_ISFINITE(sorted[0]) && CS_ISFINITE(sorted[n - 1]) && CS_ISFINITE(pivot)) {
      double s_mid = 0.0, c_mid = 0.0;
      double s_left = 0.0, c_left = 0.0;
      double s_right = 0.0, c_right = 0.0;
      double d_mid, d_left, d_right;

      for (i = k1; i <= n - k1 - 1; ++i) {
        double x = sorted[i] - pivot;
        CS_NEUMAIER_VOLATILE double ts = s_mid + x;
        double t = ts;
        if (fabs(s_mid) >= fabs(x)) c_mid += (s_mid - t) + x;
        else                        c_mid += (x - t) + s_mid;
        s_mid = t;
      }
      d_mid = s_mid + c_mid;

      for (i = k1 + 1; i <= n - k1 - 1; ++i) {
        double x = sorted[i] - pivot;
        CS_NEUMAIER_VOLATILE double ts = s_left + x;
        double t = ts;
        if (fabs(s_left) >= fabs(x)) c_left += (s_left - t) + x;
        else                         c_left += (x - t) + s_left;
        s_left = t;
      }
      d_left = s_left + c_left;

      for (i = k1; i <= n - k1 - 2; ++i) {
        double x = sorted[i] - pivot;
        CS_NEUMAIER_VOLATILE double ts = s_right + x;
        double t = ts;
        if (fabs(s_right) >= fabs(x)) c_right += (s_right - t) + x;
        else                          c_right += (x - t) + s_right;
        s_right = t;
      }
      d_right = s_right + c_right;

      if (CS_ISFINITE(d_mid) && CS_ISFINITE(d_left) && CS_ISFINITE(d_right)) {
        I32 j;
        for (j = 0; j < n; ++j) {
          if (j < k1)
            jack[j] = d_left / (double)m1;
          else if (j >= n - k1)
            jack[j] = d_right / (double)m1;
          else
            jack[j] = (d_mid - (sorted[j] - pivot)) / (double)m1;
        }
      }
      else {
        I32 j;
        for (j = 0; j < n; ++j) {
          I32 p;
          for (p = 0; p < n1; ++p)
            work[p] = (p < j) ? sorted[p] : sorted[p + 1];
          jack[j] = cs_trimmed_mean_sorted(work, n1, trim_frac);
        }
      }
    }
    else {
      I32 j;
      for (j = 0; j < n; ++j) {
        I32 p;
        for (p = 0; p < n1; ++p)
          work[p] = (p < j) ? sorted[p] : sorted[p + 1];
        jack[j] = cs_trimmed_mean_sorted(work, n1, trim_frac);
      }
    }
  }

  cs_bca_confidence_limits_ex(est, boot, runs, jack, n, confidence, out);

  Safefree(jack);
  Safefree(boot);
  Safefree(work);
  Safefree(sorted);
}

void
cs_bootstrap_ci(
  double* sample, I32 n,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  int method_pref,
  struct mt* rnd,
  cs_ci_t* out)
{
  int eff_method = method_pref;
  double alpha = 1.0 - confidence;

  out->estimate = 0.0;
  out->ci_low = 0.0;
  out->ci_high = 0.0;
  out->bias_z0 = 0.0;
  out->accel_a = 0.0;

  if (n <= 0) {
    out->method = CS_CI_PERCENTILE;
    return;
  }

  if (eff_method < 0) {
    eff_method = (estimator == CS_EST_MEDIAN) ? CS_CI_EXACT : CS_CI_BCA;
  }

  if (estimator == CS_EST_MEDIAN) {
    if (eff_method == CS_CI_EXACT) {
      out->method = CS_CI_EXACT;
      cs_median_exact_confidence_limits(sample, n, confidence, &out->ci_low, &out->estimate, &out->ci_high);
      return;
    }
    else if (eff_method == CS_CI_PERCENTILE) {
      double *work = NULL, *boot = NULL;
      I32 i;
      double med = cs_median_exact(sample, n);
      out->estimate = med;
      out->method = CS_CI_PERCENTILE;
      if (CS_ISNAN(med) || n == 1) {
        out->ci_low = med;
        out->ci_high = med;
        return;
      }
      Newx(work, n, double);
      Newx(boot, runs, double);
      for (i = 0; i < runs; ++i) {
        do_resample(sample, n, rnd, work);
        boot[i] = cs_median_exact(work, n);
      }
      cs_quantile_pair(boot, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ci_low, &out->ci_high);
      Safefree(boot);
      Safefree(work);
      return;
    }
    else {
      /* CS_CI_BCA for median: compute boot medians + exact O(n) sorted LOO jackknife */
      double *sorted = NULL, *work = NULL, *boot = NULL, *jack = NULL;
      I32 i;
      double med;
      Newx(sorted, n, double);
      Copy(sample, sorted, n, double);
      cs_heapsort(sorted, (U32)n);
      med = (n & 1) ? sorted[n / 2] : 0.5 * (sorted[n / 2 - 1] + sorted[n / 2]);
      for (i = 0; i < n; ++i) {
        if (CS_ISNAN(sorted[i])) { med = sorted[i]; break; }
      }
      out->estimate = med;
      if (CS_ISNAN(med)) {
        out->ci_low = med;
        out->ci_high = med;
        out->method = CS_CI_BCA;
        Safefree(sorted);
        return;
      }
      if (n == 1) {
        out->ci_low = med;
        out->ci_high = med;
        out->method = CS_CI_BCA_FALLBACK_PERCENTILE;
        Safefree(sorted);
        return;
      }
      Newx(work, n, double);
      Newx(boot, runs, double);
      Newx(jack, n, double);
      for (i = 0; i < runs; ++i) {
        do_resample(sorted, n, rnd, work);
        boot[i] = cs_median_exact(work, n);
      }
      {
        I32 n1 = n - 1;
        I32 idx0 = (n1 - 1) / 2;
        I32 idx1 = n1 / 2;
        for (i = 0; i < n; ++i) {
          double v0 = (idx0 < i) ? sorted[idx0] : sorted[idx0 + 1];
          double v1 = (idx1 < i) ? sorted[idx1] : sorted[idx1 + 1];
          jack[i] = 0.5 * (v0 + v1);
        }
      }
      cs_bca_confidence_limits_ex(med, boot, runs, jack, n, confidence, out);
      Safefree(jack);
      Safefree(boot);
      Safefree(work);
      Safefree(sorted);
      return;
    }
  }
  else if (estimator == CS_EST_TRIMMED_MEAN) {
    if (eff_method == CS_CI_PERCENTILE)
      cs_trimmed_mean_percentile_confidence_limits(sample, n, confidence, runs, trim_frac, rnd, out);
    else
      cs_trimmed_mean_bca_confidence_limits(sample, n, confidence, runs, trim_frac, rnd, out);
    return;
  }
  else {
    /* CS_EST_MEAN */
    double m = cs_mean(sample, n);
    out->estimate = m;
    if (CS_ISNAN(m) || n == 1) {
      out->ci_low = m;
      out->ci_high = m;
      out->method = (eff_method == CS_CI_PERCENTILE) ? CS_CI_PERCENTILE : CS_CI_BCA_FALLBACK_PERCENTILE;
      return;
    }
    if (eff_method == CS_CI_PERCENTILE) {
      double *boot = NULL;
      I32 i;
      int use_scale = cs_mean_needs_scale(sample, n);
      out->method = CS_CI_PERCENTILE;
      Newx(boot, runs, double);
      for (i = 0; i < runs; ++i)
        boot[i] = cs_resample_mean(sample, n, rnd, use_scale);
      cs_quantile_pair(boot, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ci_low, &out->ci_high);
      Safefree(boot);
      return;
    }
    else {
      double *boot = NULL, *jack = NULL;
      I32 i;
      int use_scale = cs_mean_needs_scale(sample, n);
      int overflow = 0;
      Newx(boot, runs, double);
      Newx(jack, n, double);
      for (i = 0; i < runs; ++i)
        boot[i] = cs_resample_mean(sample, n, rnd, use_scale);
      for (i = 0; i < n; ++i) {
        double d = m - sample[i];
        if (!CS_ISFINITE(d) && CS_ISFINITE(m) && CS_ISFINITE(sample[i])) {
          overflow = 1;
          break;
        }
        jack[i] = d;
      }
      if (overflow) {
        for (i = 0; i < n; ++i)
          jack[i] = 0.5 * m - 0.5 * sample[i];
      }
      cs_bca_confidence_limits_ex(m, boot, runs, jack, n, confidence, out);
      Safefree(jack);
      Safefree(boot);
      return;
    }
  }
}

static double
cs_eval_est(double* buf, I32 n, cs_estimator_t est, double trim_frac)
{
  if (est == CS_EST_MEDIAN)
    return cs_median_exact(buf, n);
  if (est == CS_EST_TRIMMED_MEAN)
    return cs_trimmed_mean(buf, n, trim_frac);
  return cs_mean(buf, n);
}

static double
cs_safe_ratio(double num, double den)
{
  if (CS_ISNAN(num) || CS_ISNAN(den))
    return log(-1.0);
  if (den != 0.0)
    return num / den;
  if (num == 0.0)
    return 1.0;
  return (num > 0.0) ? HUGE_VAL : -HUGE_VAL;
}

static void
do_resample_paired(
  const double* a, const double* b, I32 n,
  struct mt* rdgen, double* dest_a, double* dest_b)
{
  I32 i;
  for (i = 0; i < n; ++i) {
    uint32_t idx = cs_mt_bounded(rdgen, (uint32_t)n);
    dest_a[i] = a[idx];
    dest_b[i] = b[idx];
  }
}

void
cs_compare_bootstrap_unpaired(
  double* a, I32 n_a,
  double* b, I32 n_b,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  struct mt* rnd,
  cs_compare_ci_t* out)
{
  double *work_a = NULL, *work_b = NULL, *diffs = NULL, *ratios = NULL;
  double est_a, est_b, alpha;
  I32 i;

  out->diff_ci.bias_z0 = 0.0;
  out->diff_ci.accel_a = 0.0;
  out->diff_ci.method = CS_CI_PERCENTILE;
  out->ratio_ci.bias_z0 = 0.0;
  out->ratio_ci.accel_a = 0.0;
  out->ratio_ci.method = CS_CI_PERCENTILE;

  Newx(work_a, n_a, double);
  Newx(work_b, n_b, double);
  Copy(a, work_a, n_a, double);
  Copy(b, work_b, n_b, double);
  est_a = cs_eval_est(work_a, n_a, estimator, trim_frac);
  est_b = cs_eval_est(work_b, n_b, estimator, trim_frac);

  out->diff_ci.estimate = est_b - est_a;
  out->ratio_ci.estimate = cs_safe_ratio(est_b, est_a);

  if (CS_ISNAN(est_a) || CS_ISNAN(est_b)) {
    double nan_v = CS_ISNAN(est_a) ? est_a : est_b;
    out->diff_ci.ci_low = nan_v;
    out->diff_ci.ci_high = nan_v;
    out->ratio_ci.ci_low = nan_v;
    out->ratio_ci.ci_high = nan_v;
    Safefree(work_b);
    Safefree(work_a);
    return;
  }

  Newx(diffs, runs, double);
  Newx(ratios, runs, double);
  for (i = 0; i < runs; ++i) {
    double ba, bb;
    do_resample(a, n_a, rnd, work_a);
    do_resample(b, n_b, rnd, work_b);
    ba = cs_eval_est(work_a, n_a, estimator, trim_frac);
    bb = cs_eval_est(work_b, n_b, estimator, trim_frac);
    diffs[i] = bb - ba;
    ratios[i] = cs_safe_ratio(bb, ba);
  }

  alpha = 1.0 - confidence;
  cs_quantile_pair(diffs, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->diff_ci.ci_low, &out->diff_ci.ci_high);
  cs_quantile_pair(ratios, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ratio_ci.ci_low, &out->ratio_ci.ci_high);

  Safefree(ratios);
  Safefree(diffs);
  Safefree(work_b);
  Safefree(work_a);
}

void
cs_compare_bootstrap_paired(
  double* a, double* b, I32 n,
  I32 runs, double confidence,
  cs_estimator_t estimator, double trim_frac,
  struct mt* rnd,
  cs_compare_ci_t* out)
{
  double *work_a = NULL, *work_b = NULL, *diffs = NULL, *ratios = NULL;
  double est_a, est_b, alpha;
  I32 i;

  out->diff_ci.bias_z0 = 0.0;
  out->diff_ci.accel_a = 0.0;
  out->diff_ci.method = CS_CI_PERCENTILE;
  out->ratio_ci.bias_z0 = 0.0;
  out->ratio_ci.accel_a = 0.0;
  out->ratio_ci.method = CS_CI_PERCENTILE;

  Newx(work_a, n, double);
  Newx(work_b, n, double);
  Copy(a, work_a, n, double);
  Copy(b, work_b, n, double);
  est_a = cs_eval_est(work_a, n, estimator, trim_frac);
  est_b = cs_eval_est(work_b, n, estimator, trim_frac);

  out->diff_ci.estimate = est_b - est_a;
  out->ratio_ci.estimate = cs_safe_ratio(est_b, est_a);

  if (CS_ISNAN(est_a) || CS_ISNAN(est_b)) {
    double nan_v = CS_ISNAN(est_a) ? est_a : est_b;
    out->diff_ci.ci_low = nan_v;
    out->diff_ci.ci_high = nan_v;
    out->ratio_ci.ci_low = nan_v;
    out->ratio_ci.ci_high = nan_v;
    Safefree(work_b);
    Safefree(work_a);
    return;
  }

  Newx(diffs, runs, double);
  Newx(ratios, runs, double);
  for (i = 0; i < runs; ++i) {
    double ba, bb;
    do_resample_paired(a, b, n, rnd, work_a, work_b);
    ba = cs_eval_est(work_a, n, estimator, trim_frac);
    bb = cs_eval_est(work_b, n, estimator, trim_frac);
    diffs[i] = bb - ba;
    ratios[i] = cs_safe_ratio(bb, ba);
  }

  alpha = 1.0 - confidence;
  cs_quantile_pair(diffs, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->diff_ci.ci_low, &out->diff_ci.ci_high);
  cs_quantile_pair(ratios, runs, 0.5 * alpha, 1.0 - 0.5 * alpha, &out->ratio_ci.ci_low, &out->ratio_ci.ci_high);

  Safefree(ratios);
  Safefree(diffs);
  Safefree(work_b);
  Safefree(work_a);
}

