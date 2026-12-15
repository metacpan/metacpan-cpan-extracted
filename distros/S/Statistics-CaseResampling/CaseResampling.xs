#define PERL_NO_GET_CONTEXT     /* we want efficiency */
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include "ppport.h"

#include "mt.h"
#include "stats.h"
#include <math.h>
#include <stdlib.h>

#ifndef I32_MAX
#  define I32_MAX 2147483647
#endif

typedef struct mt * Statistics__CaseResampling__RdGen;

static I32
cs_av_len_i32(pTHX_ AV* av)
{
  IV len = (IV)av_len(av) + 1;
  if (len <= 0)
    return 0;
  if (len > (IV)I32_MAX)
    croak("Sample size exceeds maximum supported length");
  return (I32)len;
}

static void
cs_av_store_sv(pTHX_ AV* av, I32 idx, SV* elem)
{
  if (NULL == av_store(av, idx, elem))
    SvREFCNT_dec(elem);
}

void*
U32ArrayPtr (pTHX_ int n)
{
  SV * sv;
  if (n <= 0 || n > 10000000)
    croak("Invalid array size for U32ArrayPtr");
  sv = sv_2mortal( NEWSV( 0, n*sizeof(U32) ) );
  SvGROW(sv, n*sizeof(U32));
  return SvPVX(sv);
}

static int
cs_sv_to_double(pTHX_ SV* sv, double* out)
{
  if (sv == NULL)
    return 0;
  SvGETMAGIC(sv);
  if (!SvOK(sv))
    return 0;
  if (!SvIOK(sv) && !SvNOK(sv) && !SvAMAGIC(sv) && !looks_like_number(sv))
    return -1;
  *out = SvNV(sv);
  return 1;
}

static double
cs_require_double(pTHX_ SV* sv, const char* name)
{
  double val = 0.;
  int ok = cs_sv_to_double(aTHX_ sv, &val);
  if (ok == 0)
    croak("%s must be defined", name);
  if (ok < 0)
    croak("%s must be numeric", name);
  return val;
}

static I32
cs_require_runs(pTHX_ SV* sv)
{
  double d = cs_require_double(aTHX_ sv, "Number of resample runs");
  if (!CS_ISFINITE(d) || d < 1. || d > 100000000.)
    croak("Number of resample runs must be between 1 and 100000000");
  return (I32)d;
}

double
cs_mean_av(pTHX_ AV* sample)
{
  I32 i, n;
  SV** elem;
  double sum = 0.;
  double c = 0.;
  int has_nonfinite = 0;

  n = cs_av_len_i32(aTHX_ sample);
  if (n <= 0)
    croak("Cannot compute mean of empty sample");

  for (i = 0; i < n; ++i) {
    double x, t;
    CS_NEUMAIER_VOLATILE double t_store;
    int ok;
    if (NULL == (elem = av_fetch(sample, i, 0))) {
      croak("Could not fetch element from array");
    }
    ok = cs_sv_to_double(aTHX_ *elem, &x);
    if (ok == 0)
      croak("Undefined value in sample");
    if (ok < 0)
      croak("Non-numeric value in sample");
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

  /* All inputs were finite, but sum overflowed: use scaled incremental mean */
  {
    double m = 0.;
    for (i = 0; i < n; ++i) {
      double d = (double)(i + 1);
      double x;
      int ok;
      if (NULL == (elem = av_fetch(sample, i, 0))) {
        croak("Could not fetch element from array");
      }
      ok = cs_sv_to_double(aTHX_ *elem, &x);
      if (ok <= 0) {
        croak(ok == 0 ? "Undefined value in sample" : "Non-numeric value in sample");
      }
      m = m * ((double)i / d) + x / d;
    }
    return m;
  }
}

double
cs_stddev_av(pTHX_ double mean, AV* sample, int is_sample)
{
  I32 i, n;
  SV** elem;
  double scale = 0.;
  double ssq = 1.;
  int has_inf = 0;

  n = cs_av_len_i32(aTHX_ sample);
  if (n <= 0)
    return 0.;
  if (CS_ISNAN(mean))
    return mean;
  if (!CS_ISFINITE(mean))
    has_inf = 1;

  for (i = 0; i < n; ++i) {
    double val, d, ad;
    int ok;
    if (NULL == (elem = av_fetch(sample, i, 0))) {
      croak("Could not fetch element from array");
    }
    ok = cs_sv_to_double(aTHX_ *elem, &val);
    if (ok == 0)
      croak("Undefined value in sample");
    if (ok < 0)
      croak("Non-numeric value in sample");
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
avToCAry(pTHX_ AV* in, double** out, I32* n)
{
  I32 thisN;
  double* ary;
  SV** elem;
  I32 i;
  *out = NULL;
  thisN = cs_av_len_i32(aTHX_ in);
  if (thisN <= 0) {
    *n = 0;
    return;
  }
  *n = thisN;

  Newx(ary, thisN, double);
  *out = ary;
  for (i = 0; i < thisN; ++i) {
    int ok;
    if (NULL == (elem = av_fetch(in, i, 0))) {
      Safefree(ary);
      *out = NULL;
      croak("Could not fetch element from array");
    }
    ok = cs_sv_to_double(aTHX_ *elem, &ary[i]);
    if (ok <= 0) {
      Safefree(ary);
      *out = NULL;
      croak(ok == 0 ? "Undefined value in sample" : "Non-numeric value in sample");
    }
  }
}

void
cAryToAV(pTHX_ double* in, AV** out, I32 n)
{
  I32 i;
  *out = newAV();
  if (n == 0)
    return;

  av_extend(*out, n-1);

  for (i = 0; i < n; ++i) {
    cs_av_store_sv(aTHX_ *out, i, newSVnv(in[i]));
  }
}

struct mt*
get_rnd(pTHX)
{
  IV tmp;
  struct mt* rnd;
  SV* therndsv = get_sv("Statistics::CaseResampling::Rnd", 0);
  if (therndsv == NULL
      || !SvROK(therndsv)
      || !sv_derived_from(therndsv, "Statistics::CaseResampling::RdGen"))
  {
    croak("Random number generator not set up!");
  }
  tmp = SvIV((SV*)SvRV(therndsv));
  rnd = INT2PTR(struct mt*, tmp);
  if (rnd != NULL && rnd->auto_seeded && rnd->pid != (long)PerlProc_getpid()) {
    dSP;
    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    PUTBACK;
    call_pv("Statistics::CaseResampling::_reseed_default_rng", G_VOID | G_DISCARD);
    FREETMPS;
    LEAVE;
    therndsv = get_sv("Statistics::CaseResampling::Rnd", 0);
    if (therndsv == NULL
        || !SvROK(therndsv)
        || !sv_derived_from(therndsv, "Statistics::CaseResampling::RdGen"))
    {
      croak("Random number generator not set up!");
    }
    tmp = SvIV((SV*)SvRV(therndsv));
    rnd = INT2PTR(struct mt*, tmp);
  }
  return rnd;
}

static const char*
cs_ci_method_name(cs_ci_method_t m)
{
  switch (m) {
    case CS_CI_EXACT: return "exact";
    case CS_CI_PERCENTILE: return "percentile";
    case CS_CI_BCA: return "bca";
    case CS_CI_BCA_FALLBACK_PERCENTILE: return "bca_fallback_percentile";
    default: return "percentile";
  }
}

static HV*
cs_ci_to_hv(pTHX_ const cs_ci_t* ci)
{
  HV* hv = newHV();
  const char* mname = cs_ci_method_name(ci->method);
  hv_stores(hv, "estimate", newSVnv(ci->estimate));
  hv_stores(hv, "ci_low",   newSVnv(ci->ci_low));
  hv_stores(hv, "ci_high",  newSVnv(ci->ci_high));
  hv_stores(hv, "bias_z0",  newSVnv(ci->bias_z0));
  hv_stores(hv, "accel_a",  newSVnv(ci->accel_a));
  hv_stores(hv, "method",   newSVpv(mname, 0));
  return hv;
}

static cs_estimator_t
cs_parse_estimator(pTHX_ SV* sv)
{
  STRLEN len;
  const char* s;
  if (!SvOK(sv))
    croak("estimator must be defined");
  s = SvPV(sv, len);
  if (len == 4 && strEQ(s, "mean"))
    return CS_EST_MEAN;
  if (len == 6 && strEQ(s, "median"))
    return CS_EST_MEDIAN;
  if (len == 12 && strEQ(s, "trimmed_mean"))
    return CS_EST_TRIMMED_MEAN;
  croak("Invalid estimator '%s' (expected 'mean', 'median', or 'trimmed_mean')", s);
  return CS_EST_MEAN;
}

static int
cs_parse_ci_method(pTHX_ SV* sv)
{
  STRLEN len;
  const char* s;
  if (!SvOK(sv))
    croak("method must be defined");
  s = SvPV(sv, len);
  if (len == 4 && strEQ(s, "auto"))
    return -1;
  if (len == 5 && strEQ(s, "exact"))
    return CS_CI_EXACT;
  if (len == 10 && strEQ(s, "percentile"))
    return CS_CI_PERCENTILE;
  if (len == 3 && strEQ(s, "bca"))
    return CS_CI_BCA;
  croak("Invalid CI method '%s' (expected 'auto', 'exact', 'percentile', or 'bca')", s);
  return -1;
}

static double
cs_require_trim_frac(pTHX_ SV* sv)
{
  double t = cs_require_double(aTHX_ sv, "Trim fraction");
  if (!CS_ISFINITE(t) || t < 0.0 || t >= 0.5)
    croak("Trim fraction must be in [0, 0.5)");
  return t;
}


MODULE = Statistics::CaseResampling		PACKAGE = Statistics::CaseResampling
PROTOTYPES: DISABLE

INCLUDE: RdGen.xs.inc

MODULE = Statistics::CaseResampling		PACKAGE = Statistics::CaseResampling
PROTOTYPES: DISABLE

AV*
resample(sample)
    AV* sample
  PREINIT:
    I32 nelem;
    double* csample = NULL;
    double* destsample = NULL;
    struct mt* rnd;
  CODE:
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem != 0) {
      Newx(destsample, nelem, double);
      do_resample(csample, nelem, rnd, destsample);
      cAryToAV(aTHX_ destsample, &RETVAL, nelem);
      Safefree(destsample);
    }
    else
      RETVAL = newAV();
    Safefree(csample);
    sv_2mortal((SV*)RETVAL);
  OUTPUT: RETVAL


AV*
resample_medians(sample, runs_sv)
    AV* sample
    SV* runs_sv
  PREINIT:
    I32 runs, nelem, i_run;
    double* csample = NULL;
    double* destsample = NULL;
    struct mt* rnd;
  CODE:
    runs = cs_require_runs(aTHX_ runs_sv);
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    RETVAL = newAV();
    if (nelem != 0) {
      Newx(destsample, nelem, double);
      av_extend(RETVAL, runs-1);
      for (i_run = 0; i_run < runs; ++i_run) {
        do_resample(csample, nelem, rnd, destsample);
        cs_av_store_sv(aTHX_ RETVAL, i_run, newSVnv(cs_median(destsample, nelem)));
      }
      Safefree(destsample);
    }
    Safefree(csample);
    sv_2mortal((SV*)RETVAL);
  OUTPUT: RETVAL


AV*
resample_quantiles(sample, p_sv, runs_sv)
    AV* sample
    SV* p_sv
    SV* runs_sv
  PREINIT:
    double p;
    I32 runs, nelem, i_run;
    double* csample = NULL;
    double* destsample = NULL;
    struct mt* rnd;
  CODE:
    p = cs_require_double(aTHX_ p_sv, "Quantile probability p");
    if (!(p >= 0. && p <= 1.))
      croak("Quantile probability p must be in [0, 1]");
    runs = cs_require_runs(aTHX_ runs_sv);
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    RETVAL = newAV();
    if (nelem != 0) {
      Newx(destsample, nelem, double);
      av_extend(RETVAL, runs-1);
      for (i_run = 0; i_run < runs; ++i_run) {
        do_resample(csample, nelem, rnd, destsample);
        cs_av_store_sv(aTHX_ RETVAL, i_run, newSVnv(cs_quantile(destsample, nelem, p)));
      }
      Safefree(destsample);
    }
    Safefree(csample);
    sv_2mortal((SV*)RETVAL);
  OUTPUT: RETVAL


AV*
resample_means(sample, runs_sv)
    AV* sample
    SV* runs_sv
  PREINIT:
    I32 runs, nelem, i_run;
    double* csample = NULL;
    struct mt* rnd;
    int use_scale;
  CODE:
    runs = cs_require_runs(aTHX_ runs_sv);
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    RETVAL = newAV();
    if (nelem != 0) {
      use_scale = cs_mean_needs_scale(csample, nelem);
      av_extend(RETVAL, runs-1);
      for (i_run = 0; i_run < runs; ++i_run) {
        cs_av_store_sv(aTHX_ RETVAL, i_run,
                       newSVnv(cs_resample_mean(csample, nelem, rnd, use_scale)));
      }
    }
    Safefree(csample);
    sv_2mortal((SV*)RETVAL);
  OUTPUT: RETVAL


double
median(sample)
    AV* sample
  PREINIT:
    I32 nelem;
    double* csample = NULL;
  CODE:
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute median of empty sample");
    }
    RETVAL = cs_median(csample, nelem);
    Safefree(csample);
  OUTPUT: RETVAL

double
median_absolute_deviation(sample)
    AV* sample
  PREINIT:
    I32 nelem;
    double* csample = NULL;
  CODE:
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute median absolute deviation of empty sample");
    }
    {
      I32 i;
      const double med = cs_median(csample, nelem);
      if (CS_ISNAN(med)) {
        RETVAL = med;
      }
      else {
        for (i = 0; i < nelem; ++i)
          csample[i] = fabs(csample[i] - med);
        RETVAL = cs_median(csample, nelem);
      }
    }
    Safefree(csample);
  OUTPUT: RETVAL


double
first_quartile(sample)
    AV* sample
  PREINIT:
    I32 nelem;
    double* csample = NULL;
  CODE:
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute first quartile of empty sample");
    }
    RETVAL = cs_first_quartile(csample, nelem);
    Safefree(csample);
  OUTPUT: RETVAL


double
third_quartile(sample)
    AV* sample
  PREINIT:
    I32 nelem;
    double* csample = NULL;
  CODE:
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute third quartile of empty sample");
    }
    RETVAL = cs_third_quartile(csample, nelem);
    Safefree(csample);
  OUTPUT: RETVAL


double
mean(sample)
    AV* sample
  CODE:
    RETVAL = cs_mean_av(aTHX_ sample);
  OUTPUT: RETVAL


double
sample_standard_deviation(...)
  PREINIT:
    AV* sample = NULL;
    double mean_val = 0.;
    I32 n;
  CODE:
    if (items == 1) {
      SV* arg = ST(0);
      if (!SvROK(arg) || SvTYPE(SvRV(arg)) != SVt_PVAV)
        croak("sample_standard_deviation: argument must be an array reference");
      sample = (AV*)SvRV(arg);
      n = cs_av_len_i32(aTHX_ sample);
      if (n < 2)
        croak("Sample standard deviation requires at least 2 data points");
      mean_val = cs_mean_av(aTHX_ sample);
    }
    else if (items == 2) {
      SV* arg = ST(1);
      int ok;
      if (!SvROK(arg) || SvTYPE(SvRV(arg)) != SVt_PVAV)
        croak("sample_standard_deviation: second argument must be an array reference");
      ok = cs_sv_to_double(aTHX_ ST(0), &mean_val);
      if (ok <= 0)
        croak(ok == 0 ? "Undefined mean value" : "Non-numeric mean value");
      sample = (AV*)SvRV(arg);
      n = cs_av_len_i32(aTHX_ sample);
      if (n < 2)
        croak("Sample standard deviation requires at least 2 data points");
    }
    else {
      croak("Usage: sample_standard_deviation([$mean,] \\@sample)");
    }
    RETVAL = cs_stddev_av(aTHX_ mean_val, sample, 1);
  OUTPUT: RETVAL


double
population_standard_deviation(...)
  PREINIT:
    AV* sample = NULL;
    double mean_val = 0.;
    I32 n;
  CODE:
    if (items == 1) {
      SV* arg = ST(0);
      if (!SvROK(arg) || SvTYPE(SvRV(arg)) != SVt_PVAV)
        croak("population_standard_deviation: argument must be an array reference");
      sample = (AV*)SvRV(arg);
      n = cs_av_len_i32(aTHX_ sample);
      if (n < 1)
        croak("Population standard deviation requires at least 1 data point");
      mean_val = cs_mean_av(aTHX_ sample);
    }
    else if (items == 2) {
      SV* arg = ST(1);
      int ok;
      if (!SvROK(arg) || SvTYPE(SvRV(arg)) != SVt_PVAV)
        croak("population_standard_deviation: second argument must be an array reference");
      ok = cs_sv_to_double(aTHX_ ST(0), &mean_val);
      if (ok <= 0)
        croak(ok == 0 ? "Undefined mean value" : "Non-numeric mean value");
      sample = (AV*)SvRV(arg);
      n = cs_av_len_i32(aTHX_ sample);
      if (n < 1)
        croak("Population standard deviation requires at least 1 data point");
    }
    else {
      croak("Usage: population_standard_deviation([$mean,] \\@sample)");
    }
    RETVAL = cs_stddev_av(aTHX_ mean_val, sample, 0);
  OUTPUT: RETVAL


double
quantile(sample, p_sv)
    AV* sample
    SV* p_sv
  PREINIT:
    I32 nelem;
    double p;
    double* csample = NULL;
  CODE:
    p = cs_require_double(aTHX_ p_sv, "Quantile probability p");
    if (!(p >= 0. && p <= 1.)) {
      croak("Quantile probability p must be in [0, 1]");
    }
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute quantile of empty sample");
    }
    RETVAL = cs_quantile(csample, nelem, p);
    Safefree(csample);
  OUTPUT: RETVAL


double
select_kth(sample, kth_sv)
    AV* sample
    SV* kth_sv
  PREINIT:
    I32 nelem;
    I32 kth;
    double kth_d;
    double* csample = NULL;
  CODE:
    kth_d = cs_require_double(aTHX_ kth_sv, "kth");
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (!CS_ISFINITE(kth_d) || kth_d < 1. || kth_d > (double)nelem) {
      Safefree(csample);
      kth = CS_ISFINITE(kth_d) ? (I32)kth_d : 0;
      croak("Can't select %ith smallest element from a list of %i elements", (int)kth, (int)nelem);
    }
    kth = (I32)kth_d;
    RETVAL = cs_select(csample, nelem, kth-1);
    Safefree(csample);
  OUTPUT: RETVAL


void
median_simple_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs, nelem, i_run;
    double *csample = NULL, *destsample = NULL, *medians = NULL;
    struct mt* rnd;
    double confidence;
    double median   = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
    double alpha, q_lo, q_hi;
  PPCODE:
    if (items == 2)
      runs = 1000;
    else if (items == 3)
      runs = cs_require_runs(aTHX_ ST(2));
    else {
      croak("Usage: ($lower, $median, $upper) = median_simple_confidence_limits(\\@sample, $confidence, [$nruns]);");
    }
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    alpha = 1. - confidence;
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    median = cs_median(csample, nelem);
    if (CS_ISNAN(median)) {
      lower_ci = median;
      upper_ci = median;
    }
    else {
      Newx(medians, runs, double);
      Newx(destsample, nelem, double);
      for (i_run = 0; i_run < runs; ++i_run) {
        do_resample(csample, nelem, rnd, destsample);
        medians[i_run] = cs_median(destsample, nelem);
      }
      Safefree(destsample);
      cs_quantile_pair(medians, runs, 0.5 * alpha, 1. - 0.5 * alpha, &q_lo, &q_hi);
      lower_ci = 2.*median - q_hi;
      upper_ci = 2.*median - q_lo;
      Safefree(medians);
    }
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(median);
    mPUSHn(upper_ci);


void
simple_confidence_limits_from_samples(statistic_sv, statistics, confidence_sv)
    SV* statistic_sv
    AV* statistics
    SV* confidence_sv
  ALIAS:
    basic_confidence_limits_from_samples = 1
  PREINIT:
    I32 nelem;
    double *cstatistics = NULL;
    double statistic, confidence;
    double lower_ci = 0.;
    double upper_ci = 0.;
    double alpha, q_lo, q_hi;
  PPCODE:
    PERL_UNUSED_VAR(ix);
    statistic = cs_require_double(aTHX_ statistic_sv, "Statistic");
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    alpha = 1. - confidence;
    avToCAry(aTHX_ statistics, &cstatistics, &nelem);
    if (nelem == 0) {
      Safefree(cstatistics);
      croak("Cannot compute confidence limits from empty sample");
    }
    cs_quantile_pair(cstatistics, nelem, 0.5 * alpha, 1. - 0.5 * alpha, &q_lo, &q_hi);
    lower_ci = 2.*statistic - q_hi;
    upper_ci = 2.*statistic - q_lo;
    Safefree(cstatistics);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(statistic);
    mPUSHn(upper_ci);


void
percentile_confidence_limits_from_samples(statistic_sv, statistics, confidence_sv)
    SV* statistic_sv
    AV* statistics
    SV* confidence_sv
  PREINIT:
    I32 nelem;
    double *cstatistics = NULL;
    double statistic, confidence;
    double lower_ci = 0.;
    double upper_ci = 0.;
    double alpha;
  PPCODE:
    statistic = cs_require_double(aTHX_ statistic_sv, "Statistic");
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    alpha = 1. - confidence;
    avToCAry(aTHX_ statistics, &cstatistics, &nelem);
    if (nelem == 0) {
      Safefree(cstatistics);
      croak("Cannot compute confidence limits from empty sample");
    }
    cs_quantile_pair(cstatistics, nelem, 0.5 * alpha, 1. - 0.5 * alpha, &lower_ci, &upper_ci);
    Safefree(cstatistics);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(statistic);
    mPUSHn(upper_ci);


void
bca_confidence_limits_from_samples(statistic_sv, statistics, jackknife, confidence_sv)
    SV* statistic_sv
    AV* statistics
    AV* jackknife
    SV* confidence_sv
  PREINIT:
    I32 n_boot, n_jack;
    double *cboot = NULL, *cjack = NULL;
    double statistic, confidence;
    double lower_ci = 0.;
    double upper_ci = 0.;
  PPCODE:
    statistic = cs_require_double(aTHX_ statistic_sv, "Statistic");
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    if (av_len(statistics) < 0) {
      croak("Cannot compute BCa confidence limits from empty bootstrap sample");
    }
    if (av_len(jackknife) < 0) {
      croak("Cannot compute BCa confidence limits from empty jackknife sample");
    }
    ENTER;
    avToCAry(aTHX_ statistics, &cboot, &n_boot);
    SAVEFREEPV(cboot);
    avToCAry(aTHX_ jackknife, &cjack, &n_jack);
    SAVEFREEPV(cjack);
    cs_bca_confidence_limits(statistic, cboot, n_boot, cjack, n_jack, confidence, &lower_ci, &upper_ci);
    LEAVE;
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(statistic);
    mPUSHn(upper_ci);


void
median_percentile_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs, nelem, i_run;
    double *csample = NULL, *destsample = NULL, *medians = NULL;
    struct mt* rnd;
    double confidence;
    double median   = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
    double alpha;
  PPCODE:
    if (items == 2)
      runs = 1000;
    else if (items == 3)
      runs = cs_require_runs(aTHX_ ST(2));
    else {
      croak("Usage: ($lower, $median, $upper) = median_percentile_confidence_limits(\\@sample, $confidence, [$nruns]);");
    }
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    alpha = 1. - confidence;
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    median = cs_median_exact(csample, nelem);
    if (CS_ISNAN(median)) {
      lower_ci = median;
      upper_ci = median;
    }
    else {
      Newx(medians, runs, double);
      Newx(destsample, nelem, double);
      for (i_run = 0; i_run < runs; ++i_run) {
        do_resample(csample, nelem, rnd, destsample);
        medians[i_run] = cs_median_exact(destsample, nelem);
      }
      Safefree(destsample);
      cs_quantile_pair(medians, runs, 0.5 * alpha, 1. - 0.5 * alpha, &lower_ci, &upper_ci);
      Safefree(medians);
    }
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(median);
    mPUSHn(upper_ci);


void
median_exact_confidence_limits(sample, confidence_sv)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 nelem;
    double *csample = NULL;
    double confidence;
    double median   = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
  PPCODE:
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    cs_median_exact_confidence_limits(csample, nelem, confidence, &lower_ci, &median, &upper_ci);
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(median);
    mPUSHn(upper_ci);


void
mean_percentile_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs, nelem, i_run;
    double *csample = NULL, *means = NULL;
    struct mt* rnd;
    double confidence;
    double mean_val = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
    double alpha;
    int use_scale;
  PPCODE:
    if (items == 2)
      runs = 1000;
    else if (items == 3)
      runs = cs_require_runs(aTHX_ ST(2));
    else {
      croak("Usage: ($lower, $mean, $upper) = mean_percentile_confidence_limits(\\@sample, $confidence, [$nruns]);");
    }
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    alpha = 1. - confidence;
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    mean_val = cs_mean(csample, nelem);
    if (CS_ISNAN(mean_val)) {
      lower_ci = mean_val;
      upper_ci = mean_val;
    }
    else {
      use_scale = cs_mean_needs_scale(csample, nelem);
      Newx(means, runs, double);
      for (i_run = 0; i_run < runs; ++i_run) {
        means[i_run] = cs_resample_mean(csample, nelem, rnd, use_scale);
      }
      cs_quantile_pair(means, runs, 0.5 * alpha, 1. - 0.5 * alpha, &lower_ci, &upper_ci);
      Safefree(means);
    }
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(mean_val);
    mPUSHn(upper_ci);


void
mean_bca_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs, nelem;
    double *csample = NULL;
    struct mt* rnd;
    double confidence;
    double mean_val = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
  PPCODE:
    if (items == 2)
      runs = 1000;
    else if (items == 3)
      runs = cs_require_runs(aTHX_ ST(2));
    else {
      croak("Usage: ($lower, $mean, $upper) = mean_bca_confidence_limits(\\@sample, $confidence, [$nruns]);");
    }
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    cs_mean_bca_confidence_limits(csample, nelem, confidence, runs, rnd, &lower_ci, &mean_val, &upper_ci);
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(mean_val);
    mPUSHn(upper_ci);


void
mean_studentized_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs, nelem;
    double *csample = NULL;
    struct mt* rnd;
    double confidence;
    double mean_val = 0.;
    double lower_ci = 0.;
    double upper_ci = 0.;
  PPCODE:
    if (items == 2)
      runs = 1000;
    else if (items == 3)
      runs = cs_require_runs(aTHX_ ST(2));
    else {
      croak("Usage: ($lower, $mean, $upper) = mean_studentized_confidence_limits(\\@sample, $confidence, [$nruns]);");
    }
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.)) {
      croak("Confidence level has to be in (0, 1)");
    }
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem < 2) {
      Safefree(csample);
      croak("Studentized bootstrap confidence limits require at least 2 data points");
    }
    cs_mean_studentized_confidence_limits(csample, nelem, confidence, runs, rnd, &lower_ci, &mean_val, &upper_ci);
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(lower_ci);
    mPUSHn(mean_val);
    mPUSHn(upper_ci);


double
approx_erf(x_sv)
    SV* x_sv
  CODE:
    RETVAL = cs_approx_erf(cs_require_double(aTHX_ x_sv, "x"));
  OUTPUT: RETVAL


double
approx_erf_inv(x_sv)
    SV* x_sv
  PREINIT:
    double x;
  CODE:
    x = cs_require_double(aTHX_ x_sv, "x");
    if (!(x > -1. && x < 1.))
      croak("The inverse error function is defined in (-1, 1). %f is outside that range", x);
    RETVAL = cs_approx_erf_inv(x);
  OUTPUT: RETVAL


double
alpha_to_nsigma(x_sv)
    SV* x_sv
  PREINIT:
    double x;
  CODE:
    x = cs_require_double(aTHX_ x_sv, "alpha");
    if (!(x > 0. && x <= 1.))
      croak("alpha must be in (0, 1]; got %f", x);
    RETVAL = cs_alpha_to_nsigma(x);
  OUTPUT: RETVAL


double
nsigma_to_alpha(x_sv)
    SV* x_sv
  PREINIT:
    double x;
  CODE:
    x = cs_require_double(aTHX_ x_sv, "nsigma");
    if (!(x >= 0.))
      croak("nsigma must be >= 0; got %f", x);
    RETVAL = cs_nsigma_to_alpha(x);
  OUTPUT: RETVAL


double
trimmed_mean(sample, ...)
    AV* sample
  PREINIT:
    I32 nelem;
    double trim_frac = 0.05;
    double* csample = NULL;
  CODE:
    if (items == 2)
      trim_frac = cs_require_trim_frac(aTHX_ ST(1));
    else if (items != 1)
      croak("Usage: trimmed_mean(\\@sample, [$trim_frac])");
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute trimmed mean of empty sample");
    }
    RETVAL = cs_trimmed_mean(csample, nelem, trim_frac);
    Safefree(csample);
  OUTPUT: RETVAL


AV*
quantiles(sample, probs)
    AV* sample
    AV* probs
  PREINIT:
    I32 nelem, nprobs, i;
    double *csample = NULL, *cprobs = NULL, *cout = NULL;
  CODE:
    if (cs_av_len_i32(aTHX_ sample) == 0)
      croak("Cannot compute quantiles of empty sample");
    nprobs = cs_av_len_i32(aTHX_ probs);
    if (nprobs == 0) {
      RETVAL = newAV();
      sv_2mortal((SV*)RETVAL);
    }
    else {
      ENTER;
      avToCAry(aTHX_ sample, &csample, &nelem);
      SAVEFREEPV(csample);
      avToCAry(aTHX_ probs, &cprobs, &nprobs);
      SAVEFREEPV(cprobs);
      for (i = 0; i < nprobs; ++i) {
        if (!(cprobs[i] >= 0.0 && cprobs[i] <= 1.0))
          croak("Quantile probability p must be in [0, 1]");
      }
      Newx(cout, nprobs, double);
      SAVEFREEPV(cout);
      cs_quantiles(csample, nelem, cprobs, nprobs, cout);
      cAryToAV(aTHX_ cout, &RETVAL, nprobs);
      sv_2mortal((SV*)RETVAL);
      LEAVE;
    }
  OUTPUT: RETVAL


void
trimmed_mean_percentile_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs = 1000, nelem;
    double trim_frac = 0.05;
    double *csample = NULL;
    struct mt* rnd;
    double confidence;
    cs_ci_t ci;
  PPCODE:
    if (items < 2 || items > 4)
      croak("Usage: ($lower, $est, $upper) = trimmed_mean_percentile_confidence_limits(\\@sample, $confidence, [$nruns, [$trim_frac]]);");
    if (items >= 3 && SvOK(ST(2)))
      runs = cs_require_runs(aTHX_ ST(2));
    if (items >= 4 && SvOK(ST(3)))
      trim_frac = cs_require_trim_frac(aTHX_ ST(3));
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.))
      croak("Confidence level has to be in (0, 1)");
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    cs_trimmed_mean_percentile_confidence_limits(csample, nelem, confidence, runs, trim_frac, rnd, &ci);
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(ci.ci_low);
    mPUSHn(ci.estimate);
    mPUSHn(ci.ci_high);


void
trimmed_mean_bca_confidence_limits(sample, confidence_sv, ...)
    AV* sample
    SV* confidence_sv
  PREINIT:
    I32 runs = 1000, nelem;
    double trim_frac = 0.05;
    double *csample = NULL;
    struct mt* rnd;
    double confidence;
    cs_ci_t ci;
  PPCODE:
    if (items < 2 || items > 4)
      croak("Usage: ($lower, $est, $upper) = trimmed_mean_bca_confidence_limits(\\@sample, $confidence, [$nruns, [$trim_frac]]);");
    if (items >= 3 && SvOK(ST(2)))
      runs = cs_require_runs(aTHX_ ST(2));
    if (items >= 4 && SvOK(ST(3)))
      trim_frac = cs_require_trim_frac(aTHX_ ST(3));
    confidence = cs_require_double(aTHX_ confidence_sv, "Confidence level");
    if (!(confidence > 0. && confidence < 1.))
      croak("Confidence level has to be in (0, 1)");
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    cs_trimmed_mean_bca_confidence_limits(csample, nelem, confidence, runs, trim_frac, rnd, &ci);
    Safefree(csample);
    EXTEND(SP, 3);
    mPUSHn(ci.ci_low);
    mPUSHn(ci.estimate);
    mPUSHn(ci.ci_high);


SV*
bootstrap_ci(sample, ...)
    AV* sample
  PREINIT:
    I32 runs = 10000, nelem;
    double confidence = 0.95;
    double trim_frac = 0.05;
    cs_estimator_t estimator = CS_EST_MEAN;
    int method_pref = -1;
    double* csample = NULL;
    struct mt* rnd;
    cs_ci_t ci;
    HV* out_hv;
  CODE:
    if (items > 2)
      croak("%s", "Usage: bootstrap_ci(\\@sample, [\\%opts])");
    if (items == 2 && SvOK(ST(1))) {
      HV* opts;
      SV** val;
      if (!SvROK(ST(1)) || SvTYPE(SvRV(ST(1))) != SVt_PVHV)
        croak("bootstrap_ci: second argument must be a hash reference");
      opts = (HV*)SvRV(ST(1));
      if ((val = hv_fetchs(opts, "estimator", 0)) != NULL)
        estimator = cs_parse_estimator(aTHX_ *val);
      if ((val = hv_fetchs(opts, "method", 0)) != NULL)
        method_pref = cs_parse_ci_method(aTHX_ *val);
      if ((val = hv_fetchs(opts, "confidence", 0)) != NULL) {
        confidence = cs_require_double(aTHX_ *val, "Confidence level");
        if (!(confidence > 0. && confidence < 1.))
          croak("Confidence level has to be in (0, 1)");
      }
      if ((val = hv_fetchs(opts, "resamples", 0)) != NULL)
        runs = cs_require_runs(aTHX_ *val);
      if ((val = hv_fetchs(opts, "trim", 0)) != NULL)
        trim_frac = cs_require_trim_frac(aTHX_ *val);
    }
    if (method_pref == CS_CI_EXACT && estimator != CS_EST_MEDIAN)
      croak("Exact binomial confidence limits are only supported for estimator => 'median'");
    rnd = get_rnd(aTHX);
    avToCAry(aTHX_ sample, &csample, &nelem);
    if (nelem == 0) {
      Safefree(csample);
      croak("Cannot compute confidence limits of empty sample");
    }
    cs_bootstrap_ci(csample, nelem, runs, confidence, estimator, trim_frac, method_pref, rnd, &ci);
    Safefree(csample);
    out_hv = cs_ci_to_hv(aTHX_ &ci);
    RETVAL = newRV_noinc((SV*)out_hv);
  OUTPUT: RETVAL


SV*
compare_samples_bootstrap(a_av, b_av, ...)
    AV* a_av
    AV* b_av
  PREINIT:
    I32 runs = 10000, n_a, n_b;
    double confidence = 0.95;
    double trim_frac = 0.05;
    cs_estimator_t estimator = CS_EST_MEDIAN;
    int paired = 0;
    double *ca = NULL, *cb = NULL;
    struct mt* rnd;
    cs_compare_ci_t cmp;
    HV *out_hv, *diff_hv, *ratio_hv;
  CODE:
    if (items > 3)
      croak("%s", "Usage: compare_samples_bootstrap(\\@a, \\@b, [\\%opts])");
    if (items == 3 && SvOK(ST(2))) {
      HV* opts;
      SV** val;
      if (!SvROK(ST(2)) || SvTYPE(SvRV(ST(2))) != SVt_PVHV)
        croak("compare_samples_bootstrap: third argument must be a hash reference");
      opts = (HV*)SvRV(ST(2));
      if ((val = hv_fetchs(opts, "estimator", 0)) != NULL)
        estimator = cs_parse_estimator(aTHX_ *val);
      if ((val = hv_fetchs(opts, "paired", 0)) != NULL)
        paired = SvTRUE(*val) ? 1 : 0;
      if ((val = hv_fetchs(opts, "confidence", 0)) != NULL) {
        confidence = cs_require_double(aTHX_ *val, "Confidence level");
        if (!(confidence > 0. && confidence < 1.))
          croak("Confidence level has to be in (0, 1)");
      }
      if ((val = hv_fetchs(opts, "resamples", 0)) != NULL)
        runs = cs_require_runs(aTHX_ *val);
      if ((val = hv_fetchs(opts, "trim", 0)) != NULL)
        trim_frac = cs_require_trim_frac(aTHX_ *val);
    }
    rnd = get_rnd(aTHX);
    ENTER;
    avToCAry(aTHX_ a_av, &ca, &n_a);
    SAVEFREEPV(ca);
    avToCAry(aTHX_ b_av, &cb, &n_b);
    SAVEFREEPV(cb);
    if (n_a == 0 || n_b == 0)
      croak("Cannot compare empty sample(s)");
    if (paired && n_a != n_b)
      croak("Paired comparison requires samples of equal length (got %d and %d)", (int)n_a, (int)n_b);
    if (paired)
      cs_compare_bootstrap_paired(ca, cb, n_a, runs, confidence, estimator, trim_frac, rnd, &cmp);
    else
      cs_compare_bootstrap_unpaired(ca, n_a, cb, n_b, runs, confidence, estimator, trim_frac, rnd, &cmp);
    LEAVE;
    diff_hv = cs_ci_to_hv(aTHX_ &cmp.diff_ci);
    ratio_hv = cs_ci_to_hv(aTHX_ &cmp.ratio_ci);
    out_hv = newHV();
    hv_stores(out_hv, "diff",  newRV_noinc((SV*)diff_hv));
    hv_stores(out_hv, "ratio", newRV_noinc((SV*)ratio_hv));
    RETVAL = newRV_noinc((SV*)out_hv);
  OUTPUT: RETVAL

