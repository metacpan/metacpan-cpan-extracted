#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <unicode/ucal.h>
#include <unicode/udat.h>
#include <unicode/uloc.h>
#include <unicode/ustring.h>
#include <float.h>
#include <math.h>
#include <string.h>

#define TZ_CAP      128
#define LOCALE_CAP  ULOC_FULLNAME_CAPACITY
#define OUT_CAP     128

/* 0001-01-01T00:00:00Z .. 9999-12-31T23:59:59Z */
#define EPOCH_MIN (-62135596800.0)
#define EPOCH_MAX (253402300799.0)

enum { F_DATE_NAME, F_WD_LONG, F_WD_SHORT, F_MO_LONG, F_MO_SHORT,
       F_RFC822, F_RFC3339, F_COUNT };

/* --- Per-interpreter cache (each thread owns its own ICU handles) --- */
#define MY_CXT_KEY "Time::ToHash::_guts" XS_VERSION

typedef struct {
    UDateFormat *df[F_COUNT];
    UCalendar   *cal;
    char         last_locale[LOCALE_CAP];
    char         last_tz[TZ_CAP];
} my_cxt_t;

START_MY_CXT

typedef struct {
    int  year, month, day, hour, minute, second, millis;
    int  has_offset;
    long offset;          /* seconds east of UTC */
} parsed_t;

/* --- Cache handling --- */

static void clear_cache(my_cxt_t *cxt) {
    int i;
    for (i = 0; i < F_COUNT; i++) {
        if (cxt->df[i]) udat_close(cxt->df[i]);
        cxt->df[i] = NULL;
    }
    if (cxt->cal) ucal_close(cxt->cal);
    cxt->cal = NULL;
    cxt->last_locale[0] = '\0';
    cxt->last_tz[0] = '\0';
}

static void cleanup_at_exit(pTHX_ void *unused) {
    dMY_CXT;
    PERL_UNUSED_ARG(unused);
    clear_cache(&MY_CXT);
}

/* Proleptic Gregorian calendar, so numeric fields match the input strings */
static UCalendar *open_calendar(const UChar *zone, const char *locale, UErrorCode *status) {
    UCalendar *cal = ucal_open(zone, -1, locale, UCAL_GREGORIAN, status);
    if (U_SUCCESS(*status)) ucal_setGregorianChange(cal, -DBL_MAX, status);
    return cal;
}

static UDateFormat *open_pattern(const char *pattern, const char *locale,
                                 const UChar *zone, UErrorCode *status) {
    UChar upat[64];
    u_uastrncpy(upat, pattern, 63);
    upat[63] = 0;
    return udat_open(UDAT_PATTERN, UDAT_PATTERN, locale, zone, -1, upat, -1, status);
}

/* Returns 1 on success, 0 for an unknown time zone or an ICU error */
static int prepare_cache(my_cxt_t *cxt, const char *tz, const char *locale) {
    UErrorCode status = U_ZERO_ERROR;
    UChar utz[TZ_CAP], canonical[TZ_CAP], utc[4], unknown[16];
    UCalendar *utc_cal = NULL;
    UBool is_system = 0;
    int32_t len;
    int i;

    if (cxt->cal && strcmp(cxt->last_tz, tz) == 0 && strcmp(cxt->last_locale, locale) == 0)
        return 1;

    u_strFromUTF8(utz, TZ_CAP, NULL, tz, -1, &status);
    if (U_FAILURE(status)) return 0;
    len = ucal_getCanonicalTimeZoneID(utz, -1, canonical, TZ_CAP, &is_system, &status);
    u_uastrcpy(unknown, "Etc/Unknown");
    if (U_FAILURE(status) || len <= 0 || u_strcmp(canonical, unknown) == 0) return 0;

    clear_cache(cxt);
    u_uastrcpy(utc, "UTC");
    status = U_ZERO_ERROR;

    cxt->cal = open_calendar(utz, locale, &status);
    utc_cal  = open_calendar(utc, "en_US", &status);

    cxt->df[F_DATE_NAME] = udat_open(UDAT_NONE, UDAT_MEDIUM, locale, utz, -1, NULL, 0, &status);
    cxt->df[F_WD_LONG]   = open_pattern("EEEE", locale, utz, &status);
    cxt->df[F_WD_SHORT]  = open_pattern("EE",   locale, utz, &status);
    cxt->df[F_MO_LONG]   = open_pattern("MMMM", locale, utz, &status);
    cxt->df[F_MO_SHORT]  = open_pattern("MMM",  locale, utz, &status);
    cxt->df[F_RFC822]    = open_pattern("EEE, dd MMM yyyy HH:mm:ss Z", "en_US", utz, &status);
    cxt->df[F_RFC3339]   = open_pattern("yyyy-MM-dd'T'HH:mm:ss'Z'", "en_US", utc, &status);

    /* Use the proleptic calendar wherever the locale is Gregorian anyway.
       Locales with another calendar (e.g. th_TH) keep it. */
    for (i = 0; U_SUCCESS(status) && i < F_COUNT; i++) {
        const char *type = ucal_getType(udat_getCalendar(cxt->df[i]), &status);
        if (U_SUCCESS(status) && strcmp(type, "gregorian") == 0)
            udat_setCalendar(cxt->df[i], i == F_RFC3339 ? utc_cal : cxt->cal);
    }

    if (utc_cal) ucal_close(utc_cal);
    if (U_FAILURE(status)) {
        clear_cache(cxt);
        return 0;
    }
    strcpy(cxt->last_tz, tz);           /* lengths are checked by the caller */
    strcpy(cxt->last_locale, locale);
    return 1;
}

/* --- Parsing --- */

static int digits(const char **p, const char *end, int count, int *out) {
    int v = 0;
    while (count--) {
        if (*p >= end || **p < '0' || **p > '9') return 0;
        v = v * 10 + (*(*p)++ - '0');
    }
    *out = v;
    return 1;
}

static int expect(const char **p, const char *end, char c) {
    if (*p >= end || **p != c) return 0;
    (*p)++;
    return 1;
}

static int days_in_month(int y, int m) {
    static const int len[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    if (m == 2 && y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) return 29;
    return len[m - 1];
}

/* YYYY-MM-DD[(T| )HH:MM[:SS[.fff]][Z|+HH[[:]MM]]] - the whole string must match */
static int parse_datetime(const char *p, const char *end, parsed_t *t) {
    memset(t, 0, sizeof(*t));
    if (!digits(&p, end, 4, &t->year)  || !expect(&p, end, '-') ||
        !digits(&p, end, 2, &t->month) || !expect(&p, end, '-') ||
        !digits(&p, end, 2, &t->day)) return 0;
    if (t->year < 1 || t->month < 1 || t->month > 12 ||
        t->day < 1 || t->day > days_in_month(t->year, t->month)) return 0;
    if (p == end) return 1;

    if (*p != 'T' && *p != ' ') return 0;
    p++;
    if (!digits(&p, end, 2, &t->hour) || !expect(&p, end, ':') ||
        !digits(&p, end, 2, &t->minute)) return 0;
    if (p < end && *p == ':') {
        p++;
        if (!digits(&p, end, 2, &t->second)) return 0;
        if (p < end && *p == '.') {
            int scale = 100, seen = 0;
            for (p++; p < end && *p >= '0' && *p <= '9'; p++, seen++, scale /= 10)
                t->millis += (*p - '0') * scale;
            if (!seen) return 0;
        }
    }
    if (t->hour > 23 || t->minute > 59 || t->second > 59) return 0;

    if (p < end && *p == 'Z') {
        t->has_offset = 1;
        p++;
    } else if (p < end && (*p == '+' || *p == '-')) {
        int sign = *p++ == '-' ? -1 : 1, oh, om = 0;
        if (!digits(&p, end, 2, &oh)) return 0;
        if (p < end) {
            if (*p == ':') p++;
            if (!digits(&p, end, 2, &om)) return 0;
        }
        if (oh > 23 || om > 59) return 0;
        t->has_offset = 1;
        t->offset = sign * (oh * 3600L + om * 60L);
    }
    return p == end;
}

/* Integer or decimal epoch given as a string */
static int parse_epoch(const char *p, const char *end, double *out) {
    double v = 0, scale = 0.1;
    int neg = 0, n = 0;
    if (p < end && *p == '-') { neg = 1; p++; }
    for (; p < end && *p >= '0' && *p <= '9'; p++, n++) v = v * 10 + (*p - '0');
    if (!n || n > 12) return 0;
    if (p < end && *p == '.') {
        for (p++, n = 0; p < end && *p >= '0' && *p <= '9'; p++, n++, scale /= 10)
            v += (*p - '0') * scale;
        if (!n) return 0;
    }
    *out = neg ? -v : v;
    return p == end;
}

/* Days since 1970-01-01 in the proleptic Gregorian calendar */
static double days_from_civil(int y, int m, int d) {
    int era, yoe, doy, doe;
    y -= m <= 2;
    era = (y >= 0 ? y : y - 399) / 400;
    yoe = y - era * 400;
    doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
    doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097.0 + doe - 719468;
}

/* --- Output --- */

static void store(pTHX_ HV *hv, SV *prefix, const char *key, SV *value) {
    SV *k = prefix ? newSVsv(prefix) : newSVpvs("");
    sv_catpv(k, key);
    if (!hv_store_ent(hv, k, value, 0)) SvREFCNT_dec(value);
    SvREFCNT_dec(k);
}

/* Character string (UTF-8 flag set when needed), or empty on failure */
static SV *format_with_df(pTHX_ const UDateFormat *df, UDate date) {
    UErrorCode status = U_ZERO_ERROR;
    UChar wide[OUT_CAP];
    char utf8[OUT_CAP * 3 + 1];
    int32_t wlen, len = 0;
    SV *sv;

    wlen = udat_format(df, date, wide, OUT_CAP, NULL, &status);
    if (U_FAILURE(status)) return newSVpvs("");
    u_strToUTF8(utf8, (int32_t)sizeof(utf8), &len, wide, wlen, &status);
    if (U_FAILURE(status)) return newSVpvs("");
    sv = newSVpvn(utf8, len);
    sv_utf8_decode(sv);
    return sv;
}

/* Optional string argument: undef or missing selects the default */
static const char *opt_string(pTHX_ SV *sv, const char *fallback, STRLEN cap) {
    const char *s;
    STRLEN len;
    if (!sv) return fallback;
    SvGETMAGIC(sv);
    if (!SvOK(sv)) return fallback;
    s = SvPV_nomg_const(sv, len);
    if (len == 0) return fallback;
    if (len >= cap || strlen(s) != len) return NULL;
    return s;
}

MODULE = Time::ToHash     PACKAGE = Time::ToHash

PROTOTYPES: DISABLE

BOOT:
{
    MY_CXT_INIT;
    memset(&MY_CXT, 0, sizeof(my_cxt_t));
    call_atexit(cleanup_at_exit, NULL);
}

#ifdef USE_ITHREADS

void
CLONE(...)
    CODE:
        MY_CXT_CLONE;
        /* drop the copied pointers; they belong to the parent thread */
        memset(&MY_CXT, 0, sizeof(my_cxt_t));

#endif

SV*
format_datetime(input_sv, tz_sv = NULL, locale_sv = NULL, prefix_sv = NULL)
    SV* input_sv
    SV* tz_sv
    SV* locale_sv
    SV* prefix_sv
    PREINIT:
        dMY_CXT;
        UErrorCode status = U_ZERO_ERROR;
        const char *tz, *locale;
        parsed_t t;
        double epoch = 0, millis;
        int wall_clock = 0;
        SV *prefix = NULL;
        HV *rh;
        char buf[64];
        int y, m, d, h, min, s;
    CODE:
        SvGETMAGIC(input_sv);
        if (!SvOK(input_sv)) XSRETURN_UNDEF;

        /* 1. Input: the string form wins over any cached numeric value */
        if (SvPOK(input_sv) || SvROK(input_sv)) {
            STRLEN len;
            const char *in = SvPV_nomg_const(input_sv, len);
            if (parse_epoch(in, in + len, &epoch)) {
                millis = floor(epoch * 1000.0);
            } else if (parse_datetime(in, in + len, &t)) {
                if (t.has_offset) {
                    millis = (days_from_civil(t.year, t.month, t.day) * 86400.0
                              + t.hour * 3600 + t.minute * 60 + t.second - t.offset) * 1000.0
                             + t.millis;
                } else {
                    wall_clock = 1;   /* needs the target zone */
                    millis = 0;
                }
            } else {
                XSRETURN_UNDEF;
            }
        } else {
            millis = floor((double)SvNV_nomg(input_sv) * 1000.0);
        }
        /* written so that NaN is rejected too */
        if (!wall_clock && !(millis >= EPOCH_MIN * 1000.0 && millis < (EPOCH_MAX + 1) * 1000.0))
            XSRETURN_UNDEF;

        /* 2. Arguments and cache */
        tz     = opt_string(aTHX_ tz_sv, "UTC", TZ_CAP);
        locale = opt_string(aTHX_ locale_sv, "de_DE", LOCALE_CAP);
        if (!tz || !locale) XSRETURN_UNDEF;
        if (!prepare_cache(&MY_CXT, tz, locale)) XSRETURN_UNDEF;
        if (prefix_sv) {
            SvGETMAGIC(prefix_sv);
            if (SvOK(prefix_sv)) prefix = prefix_sv;
        }

        /* 3. Calendar fields */
        if (wall_clock) {
            ucal_clear(MY_CXT.cal);
            ucal_setDateTime(MY_CXT.cal, t.year, t.month - 1, t.day,
                             t.hour, t.minute, t.second, &status);
            millis = ucal_getMillis(MY_CXT.cal, &status) + t.millis;
        } else {
            ucal_setMillis(MY_CXT.cal, millis, &status);
        }
        y   = ucal_get(MY_CXT.cal, UCAL_EXTENDED_YEAR, &status);
        m   = ucal_get(MY_CXT.cal, UCAL_MONTH, &status) + 1;
        d   = ucal_get(MY_CXT.cal, UCAL_DAY_OF_MONTH, &status);
        h   = ucal_get(MY_CXT.cal, UCAL_HOUR_OF_DAY, &status);
        min = ucal_get(MY_CXT.cal, UCAL_MINUTE, &status);
        s   = ucal_get(MY_CXT.cal, UCAL_SECOND, &status);
        if (U_FAILURE(status) || y < 1 || y > 9999) XSRETURN_UNDEF;

        rh = newHV();
        store(aTHX_ rh, prefix, "year",    newSViv(y));
        store(aTHX_ rh, prefix, "month",   newSViv(m));
        store(aTHX_ rh, prefix, "day",     newSViv(d));
        store(aTHX_ rh, prefix, "hour",    newSViv(h));
        store(aTHX_ rh, prefix, "minute",  newSViv(min));
        store(aTHX_ rh, prefix, "second",  newSViv(s));
        store(aTHX_ rh, prefix, "dow_iso",
              newSViv((ucal_get(MY_CXT.cal, UCAL_DAY_OF_WEEK, &status) + 5) % 7 + 1));
        store(aTHX_ rh, prefix, "doy",
              newSViv(ucal_get(MY_CXT.cal, UCAL_DAY_OF_YEAR, &status)));
        store(aTHX_ rh, prefix, "epoch",   newSViv((IV)floor(millis / 1000.0)));

        snprintf(buf, sizeof(buf), "%04d-%02d-%02d", y, m, d);
        store(aTHX_ rh, prefix, "date",     newSVpv(buf, 0));
        snprintf(buf, sizeof(buf), "%02d:%02d:%02d", h, min, s);
        store(aTHX_ rh, prefix, "time",     newSVpv(buf, 0));
        snprintf(buf, sizeof(buf), "%02d:%02d", h, min);
        store(aTHX_ rh, prefix, "time_hm",  newSVpv(buf, 0));
        snprintf(buf, sizeof(buf), "%04d-%02d-%02d %02d:%02d:%02d", y, m, d, h, min, s);
        store(aTHX_ rh, prefix, "datetime", newSVpv(buf, 0));
        snprintf(buf, sizeof(buf), "%04d%02d%02dT%02d%02d%02d", y, m, d, h, min, s);
        store(aTHX_ rh, prefix, "iso8601_basic", newSVpv(buf, 0));
        store(aTHX_ rh, prefix, "rfc5545",       newSVpv(buf, 0));

        store(aTHX_ rh, prefix, "date_name",
              format_with_df(aTHX_ MY_CXT.df[F_DATE_NAME], millis));
        store(aTHX_ rh, prefix, "weekday_long",
              format_with_df(aTHX_ MY_CXT.df[F_WD_LONG], millis));
        store(aTHX_ rh, prefix, "weekday_short",
              format_with_df(aTHX_ MY_CXT.df[F_WD_SHORT], millis));
        store(aTHX_ rh, prefix, "month_long",
              format_with_df(aTHX_ MY_CXT.df[F_MO_LONG], millis));
        store(aTHX_ rh, prefix, "month_short",
              format_with_df(aTHX_ MY_CXT.df[F_MO_SHORT], millis));
        store(aTHX_ rh, prefix, "rfc822",
              format_with_df(aTHX_ MY_CXT.df[F_RFC822], millis));
        store(aTHX_ rh, prefix, "rfc3339",
              format_with_df(aTHX_ MY_CXT.df[F_RFC3339], millis));

        RETVAL = newRV_noinc((SV*)rh);
    OUTPUT:
        RETVAL
