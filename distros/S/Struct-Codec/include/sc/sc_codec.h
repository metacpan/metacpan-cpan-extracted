#ifndef SC_CODEC_H
#define SC_CODEC_H

/* sc_codec.h - the encoder and the decoder. Needs perl.h and sc_format.h.
 *
 * Encoder: only an SV with a refcount above one can be met twice, so only
 * those go into the seen table, keyed by address; a plain tree does no table
 * work. A referent is entered under its REF/OBJECT tag, a shared slot scalar
 * under its own tag. A reference SV in two slots is not tracked: it comes back
 * as two references to one referent.
 *
 * Decoder: every container and scalar is attached to its parent (or the
 * mortal root) before it is filled, so a croak frees everything through the
 * root. An ALIAS cannot be filled in place, so sc_dec_value returns the SV and
 * the parent swaps it in. "rule N" marks a check against lying input.
 */

/* ppport.h's definition, for 5.10.0 */
#ifndef HeUTF8
#  define HeUTF8(he) ((HeKLEN(he) == HEf_SVKEY) \
                      ? SvUTF8(HeKEY_sv(he)) : (U32)HeKUTF8(he))
#endif

#include "sc/sc_format.h"

#ifdef SvIsBOOL
#  define SC_HAVE_BOOL 1
#else
#  define SC_HAVE_BOOL 0
#endif

/* SVt_REGEXP (5.12) and the charset names (5.14) are enumerators, not macros */
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 12)
#  define SC_HAVE_REGEXP 1
#else
#  define SC_HAVE_REGEXP 0
#endif
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 14)
#  define SC_HAVE_CHARSET 1
#else
#  define SC_HAVE_CHARSET 0
#endif

/* before 5.12 a reference must be upgraded to SVt_RV, not SVt_IV */
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 12)
#  define SC_SVt_REF SVt_IV
#else
#  define SC_SVt_REF SVt_RV
#endif

#ifndef HvNAMEUTF8
#  define HvNAMEUTF8(hv) 0
#endif
#ifndef HvNAMELEN_get
#  define HvNAMELEN_get(hv) (HvNAME(hv) ? strlen(HvNAME(hv)) : 0)
#endif

#define SC_UV_BITS ((int)(sizeof(UV) * 8))

/* ---- floats on the wire ------------------------------------------------------
 * An IEEE-754 double, little-endian: a memcpy here, a swap on a big-endian host. */
typedef char sc_assert_double[(sizeof(double) == SC_NV_BYTES) ? 1 : -1];

#if defined(BYTEORDER) && (BYTEORDER == 0x4321 || BYTEORDER == 0x87654321)
#  define SC_BIG_ENDIAN 1
#else
#  define SC_BIG_ENDIAN 0
#endif

static void sc_nv_to_wire(NV nv, unsigned char *out) {
    double dv = (double)nv;
    memcpy(out, &dv, SC_NV_BYTES);
#if SC_BIG_ENDIAN
    {
        int i;
        for (i = 0; i < SC_NV_BYTES / 2; i++) {
            unsigned char t = out[i];
            out[i] = out[SC_NV_BYTES - 1 - i];
            out[SC_NV_BYTES - 1 - i] = t;
        }
    }
#endif
}

static NV sc_nv_from_wire(const unsigned char *in) {
    double dv;
#if SC_BIG_ENDIAN
    unsigned char tmp[SC_NV_BYTES];
    int i;
    for (i = 0; i < SC_NV_BYTES; i++) tmp[i] = in[SC_NV_BYTES - 1 - i];
    memcpy(&dv, tmp, SC_NV_BYTES);
#else
    memcpy(&dv, in, SC_NV_BYTES);
#endif
    return (NV)dv;
}

/* ---- an NV that a double cannot hold ------------------------------------------
 *
 * Written as decimal digits: the wide NV types (x87 extended, binary128,
 * double-double) cannot read each other's bytes, but all read digits. NV_DIG + 3
 * digits is the precision that reads back exactly (t/25-wide-nv.t checks).
 *
 * Out: my_snprintf with the precision written into the format, never "%.*":
 * perl hands a "Qg" format to quadmath_snprintf with one argument, so a "*"
 * reads garbage. Back: strtold or strtoflt128, not Atof, which is not
 * correctly rounded for long doubles before 5.30. The radix is always '.',
 * whatever the locale. None of this is compiled where NV is a double. */
#if defined(NVSIZE)
#  define SC_NV_WIDE (NVSIZE > 8)
#elif defined(USE_LONG_DOUBLE) || defined(USE_QUADMATH)
#  define SC_NV_WIDE 1
#else
#  define SC_NV_WIDE 0
#endif

#if SC_NV_WIDE

/* True when the 8-byte form would come back as a different number. A NaN
 * narrows harmlessly and has no portable decimal spelling. `volatile` forces a
 * real 64-bit store: x87 would otherwise compare in 80-bit registers. */
static int sc_nv_needs_str(NV nv) {
    volatile double dv;
    /* a long double build with no printf format for one (NVgf is "g")
     * cannot print it at all, so it keeps the 8-byte form */
    if (sizeof(NVgf) == 2) return 0;
    if (nv != nv) return 0;
    dv = (double)nv;
    return (NV)dv != nv;
}

/* "%.21Lg" or "%.36Qg": NV_DIG cannot be pasted into a literal, so print it in */
static void sc_nv_fmt(char *fmt, STRLEN cap) {
    my_snprintf(fmt, cap, "%s%d%s", "%.", (int)(NV_DIG + 3), NVgf);
}

/* Turn the locale's radix, which may be several bytes, into one '.'.
 * Returns the new length. */
static int sc_nv_radix(char *s, int n) {
    int i, j = 0;
    for (i = 0; i < n; i++) {
        char c = s[i];
        if (isDIGIT(c) || c == '-' || c == '+' || c == 'e' || c == 'E') continue;
        for (j = i + 1; j < n; j++) {
            c = s[j];
            if (isDIGIT(c) || c == '-' || c == '+' || c == 'e' || c == 'E') break;
        }
        s[i] = '.';
        if (j > i + 1) {
            Move(s + j, s + i + 1, n - j, char);
            n -= j - i - 1;
        }
        break;
    }
    s[n] = '\0';
    return n;
}

#else

#define sc_nv_needs_str(nv) (0)

#endif

/* The parser for the build (see above); Atof only where there is no wide
 * one, since a bare strtod would narrow. */
#if defined(USE_QUADMATH)
#  define SC_NV_FROM_STR(s) strtoflt128((s), (char **)NULL)
#elif defined(USE_LONG_DOUBLE) && defined(HAS_STRTOLD)
#  define SC_NV_FROM_STR(s) strtold((s), (char **)NULL)
#elif !SC_NV_WIDE && defined(HAS_STRTOD)
#  define SC_NV_FROM_STR(s) strtod((s), (char **)NULL)
#else
#  define SC_NV_FROM_STR(s) Atof(s)
#endif

/* ============================================================================
 * the encoder
 * ==========================================================================*/

typedef struct {
    SV     *sv;        /* tracked because its refcount is above one          */
    STRLEN  off;       /* the tag a REFP or ALIAS names                       */
    int     isref;     /* entered as a referent (under a REF tag) or as a slot */
} sc_seen;

/* isref while an object's FREEZE values are written: meeting it then is a cycle */
#define SC_SEEN_FREEZING 2

/* Everything the encoder allocates is a mortal - the output buffer, the seen
 * table - so a croak frees it with no destructor to register, which was most
 * of the cost of a small encode. */
#define SC_STRIP_POINTERS 1u   /* write a pointer object as undef */
#define SC_CANONICAL      2u   /* every hash's keys in order */

typedef struct {
    char    *buf;
    STRLEN   len;      /* bytes written, or that WOULD have been in a fixed buffer */
    STRLEN   cap;
    SV      *bufsv;    /* the SV `buf` points into, NULL for a fixed buffer  */
    int      fixed;    /* encode_to: never grow, keep counting past cap      */
    U32      flags;    /* SC_STRIP_POINTERS | SC_CANONICAL                   */
    sc_seen *seen;     /* open addressing keyed on the SV's address          */
    STRLEN   nseen;
    STRLEN   seen_cap; /* a power of two, 0 until the first shared SV        */
    int      depth;
    HV      *fz_stash; /* the last class asked for FREEZE, and the answer:   */
    CV      *fz_cv;    /* a structure's objects are mostly of one class       */
} sc_enc;

/* Room for n more bytes. A fixed buffer never grows: len keeps counting so
 * the caller learns the size, and writes past cap are dropped. */
static void sc_enc_grow(pTHX_ sc_enc *e, STRLEN n) {
    STRLEN want = e->len + n;
    if (want <= e->cap || e->fixed) return;
    if (!e->bufsv) {
        /* leaving the stack buffer: usually the only allocation */
        e->bufsv = sv_2mortal(newSV(want * 2 + 1));
        SvPOK_only(e->bufsv);
        memcpy(SvPVX(e->bufsv), e->buf, e->len);
        e->buf = SvPVX(e->bufsv);
    }
    else {
        e->buf = SvGROW(e->bufsv, want * 2 + 1);
    }
    e->cap = SvLEN(e->bufsv) - 1;
}

/* below this the encoder allocates nothing but the SV it returns */
#define SC_ENC_STACK 512

/* A function rather than a macro, so the capacity test is one branch and not
 * one per call site; the compiler inlines it. */
static void sc_put(pTHX_ sc_enc *e, unsigned char c) {
    sc_enc_grow(aTHX_ e, 1);
    if (e->len < e->cap) e->buf[e->len] = (char)c;
    e->len++;
}
#define SC_PUT(e, c) sc_put(aTHX_ (e), (unsigned char)(c))

static void sc_enc_bytes(pTHX_ sc_enc *e, const char *p, STRLEN n) {
    sc_enc_grow(aTHX_ e, n);
    if (e->len + n <= e->cap) memcpy(e->buf + e->len, p, n);
    else if (e->len < e->cap) memcpy(e->buf + e->len, p, e->cap - e->len);
    e->len += n;
}

static void sc_enc_varint(pTHX_ sc_enc *e, UV v) {
    while (v >= 0x80) { SC_PUT(e, (unsigned char)(v | 0x80)); v >>= 7; }
    SC_PUT(e, (unsigned char)v);
}

/* ---- canonical order ---------------------------------------------------------
 *
 * Keys are ordered by character, as perl's sort orders them. Two keys held
 * alike compare as bytes; a Latin-1 key against a UTF-8 one is walked a
 * character at a time. The order must be total, or qsort's output depends on
 * the order the hash held its keys in. */
typedef struct {
    const char *k;
    STRLEN      kl;
    int         utf8;
    HE         *he;
} sc_hkey;

/* One character of a UTF-8 key. UTF8SKIP knows perl's extended forms (7 bytes
 * after 0xFE, 13 after 0xFF, lead carrying no bits) for code points past
 * 0x7FFFFFFF, which must compare as one character each. */
static UV sc_utf8_next(const U8 **p, const U8 *end) {
    const U8 *s   = *p;
    STRLEN    len = UTF8SKIP(s), i;
    UV        c;
    if (len == 1) { *p = s + 1; return *s; }
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (len > (STRLEN)(end - s)) len = (STRLEN)(end - s); /* a key from perl is whole */
    c = *s & (0x7F >> len);                 /* the lead's bits: none for 7 or 13 */
    for (i = 1; i < len; i++) c = (c << 6) | (s[i] & 0x3F);
    *p = s + len;
    return c;
}

/* Two keys of one hash are never equal, but a comparator must still say 0 for
 * equal; the subtractions do that without an untakeable branch. */
static int sc_hkey_cmp(const void *a, const void *b) {
    const sc_hkey *x = (const sc_hkey *)a, *y = (const sc_hkey *)b;
    if (x->utf8 == y->utf8) {
        STRLEN n = x->kl < y->kl ? x->kl : y->kl;
        int    r = memcmp(x->k, y->k, n);     /* n may be 0: an empty key */
        if (r) return r;
        return (x->kl > y->kl) - (x->kl < y->kl);
    }
    {
        const U8 *p = (const U8 *)x->k, *pe = p + x->kl;
        const U8 *q = (const U8 *)y->k, *qe = q + y->kl;
        while (p < pe && q < qe) {
            UV c = x->utf8 ? sc_utf8_next(&p, pe) : *p++;
            UV d = y->utf8 ? sc_utf8_next(&q, qe) : *q++;
            if (c != d) return c < d ? -1 : 1;
        }
        return (p < pe) - (q < qe);
    }
}

/* A key or a class name: one varint of (len << 1 | utf8), then the bytes. */
static void sc_enc_key(pTHX_ sc_enc *e, const char *p, STRLEN n, int utf8) {
    sc_enc_varint(aTHX_ e, ((UV)n << 1) | (utf8 ? 1u : 0u));
    sc_enc_bytes(aTHX_ e, p, n);
}

static void sc_enc_str(pTHX_ sc_enc *e, const char *p, STRLEN n, int utf8) {
    if (n <= SC_SHORT_MAX) {
        SC_PUT(e, (utf8 ? SC_T_SHORT_UTF8 : SC_T_SHORT_BYTES) | (unsigned char)n);
    }
    else {
        SC_PUT(e, utf8 ? SC_T_UTF8 : SC_T_BYTES);
        sc_enc_varint(aTHX_ e, (UV)n);
    }
    sc_enc_bytes(aTHX_ e, p, n);
}

/* ---- the seen table: open addressing on the SV's address, mixed so
 * neighbouring arena slots spread out ---- */
static UV sc_addr_mix(const SV *sv) {
    UV h = PTR2UV(sv) >> 4;
    h ^= h >> 17; h *= (UV)0x9E3779B1u; h ^= h >> 13;
    return h;
}

static sc_seen *sc_seen_find(sc_enc *e, const SV *sv) {
    UV i, mask;
    if (!e->seen_cap) return NULL;
    mask = e->seen_cap - 1;
    for (i = sc_addr_mix(sv) & mask; e->seen[i].sv; i = (i + 1) & mask)
        if (e->seen[i].sv == sv) return &e->seen[i];
    return NULL;
}

static void sc_seen_put(pTHX_ sc_enc *e, SV *sv, STRLEN off, int isref);

/* The storage is a mortal SV's body; an outgrown table is left to its mortal. */
static void sc_seen_grow(pTHX_ sc_enc *e) {
    sc_seen *old = e->seen;
    STRLEN   oldcap = e->seen_cap, i;
    SV      *holder;
    e->seen_cap = oldcap ? oldcap * 2 : 8;
    holder  = sv_2mortal(newSV(e->seen_cap * sizeof(sc_seen)));
    e->seen = (sc_seen *)SvPVX(holder);
    memset(e->seen, 0, e->seen_cap * sizeof(sc_seen));
    e->nseen = 0;
    for (i = 0; i < oldcap; i++)
        if (old[i].sv) sc_seen_put(aTHX_ e, old[i].sv, old[i].off, old[i].isref);
}

static void sc_seen_put(pTHX_ sc_enc *e, SV *sv, STRLEN off, int isref) {
    UV i, mask;
    if ((e->nseen + 1) * 2 > e->seen_cap) sc_seen_grow(aTHX_ e);
    mask = e->seen_cap - 1;
    for (i = sc_addr_mix(sv) & mask; e->seen[i].sv; i = (i + 1) & mask) ;
    e->seen[i].sv    = sv;
    e->seen[i].off   = off;
    e->seen[i].isref = isref;
    e->nseen++;
}

/* Set TRACK on an earlier tag. A tag past a fixed buffer's cap was never
 * written, and that value is being refused anyway. */
static void sc_enc_track(sc_enc *e, STRLEN off) {
    if (off < e->cap) e->buf[off] = (char)((unsigned char)e->buf[off] | SC_TRACK);
}

static void sc_enc_croak_type(pTHX_ const char *what) {
    croak("Struct::Codec: cannot encode a %s", what);
}

/* By type, never by class: `bless {}, 'Regexp'` is an ordinary object. Before
 * 5.12 a regexp is a scalar with qr magic. */
static int sc_is_regexp(pTHX_ SV *sv) {
#if SC_HAVE_REGEXP
    PERL_UNUSED_CONTEXT;
    return SvTYPE(sv) == SVt_REGEXP;
#else
    return SvTYPE(sv) == SVt_PVMG && SvMAGICAL(sv) && mg_find(sv, PERL_MAGIC_qr) ? 1 : 0;
#endif
}

/* The tie magic on a container or scalar, or NULL. */
static MAGIC *sc_tie_magic(pTHX_ SV *sv) {
    if (!SvRMAGICAL(sv)) return NULL;
    if (SvTYPE(sv) == SVt_PVAV || SvTYPE(sv) == SVt_PVHV)
        return mg_find(sv, PERL_MAGIC_tied);
    return mg_find(sv, PERL_MAGIC_tiedscalar);
}

/* ---- pointer objects ------------------------------------------------------
 *
 * A blessed integer in a class whose DESTROY is an XSUB is the shape T_PTROBJ
 * gives a handle to a C struct: the integer is an address the DESTROY frees.
 * A copy would free memory it does not own, so the encoder refuses one (or
 * writes undef) and the decoder refuses to bless one. A Perl DESTROY cannot
 * free C memory itself, so a class whose DESTROY is Perl is ordinary data. */
#ifndef CvISXSUB
#  define CvISXSUB(cv) (CvXSUB(cv) != NULL)
#endif

/* True when the PV just spells the IV: before 5.36 printing an integer set a
 * public POK, so an address that was printed is still an address. */
static int sc_pv_spells_the_iv(pTHX_ SV *sv) {
    char buf[64];
    int blen;
    PERL_UNUSED_CONTEXT;
    blen = SvIsUV(sv) ? my_snprintf(buf, sizeof(buf), "%" UVuf, SvUVX(sv))
                          : my_snprintf(buf, sizeof(buf), "%" IVdf, SvIVX(sv));
    return (STRLEN)blen == SvCUR(sv) && memEQ(SvPVX_const(sv), buf, (STRLEN)blen);
}

/* Tests what will be written, as the decoder does: a public IOK goes out as
 * an integer even with a float cached beside it. */
static int sc_is_pointer_obj(pTHX_ SV *sv, HV *stash) {
    GV *gv;
    if (SvTYPE(sv) >= SVt_PVAV || SvTYPE(sv) == SVt_PVGV) return 0;
    if (!SvIOK(sv)) return 0;
    if (SvPOK(sv) && !sc_pv_spells_the_iv(aTHX_ sv)) return 0;
    gv = gv_fetchmeth(stash, "DESTROY", 7, 0);
    if (!gv) return 0;
    return CvISXSUB(GvCV(gv)) != 0;
}

static void sc_enc_value(pTHX_ sc_enc *e, SV *sv);
static void sc_enc_body(pTHX_ sc_enc *e, SV *sv);

/* ---- the kinds that are not data: written from what perl knows, never read
 * through (a tied hash is not iterated, which would call FETCH) ---- */

/* The tie object, as a value. Only XS can tie without one. */
static void sc_enc_tie(pTHX_ sc_enc *e, MAGIC *mg, unsigned char tag,
                       const char *what)
{
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (!mg->mg_obj) {
        croak("Struct::Codec: cannot encode a tied %s with no object", what); /* # uncoverable statement */
    }
    SC_PUT(e, tag);
    sc_enc_value(aTHX_ e, mg->mg_obj);
}

#if SC_HAVE_REGEXP
/* The flag letters as re::regexp_pattern spells them; sc_dec_regexp accepts
 * exactly this alphabet. */
static STRLEN sc_rx_flags(REGEXP *rx, char *out) {
    U32 fl = RX_EXTFLAGS(rx);
    STRLEN n = 0;
    if (fl & RXf_PMf_MULTILINE)  out[n++] = 'm';
    if (fl & RXf_PMf_SINGLELINE) out[n++] = 's';
    if (fl & RXf_PMf_FOLD)       out[n++] = 'i';
    if (fl & RXf_PMf_EXTENDED)   out[n++] = 'x';
#  ifdef RXf_PMf_EXTENDED_MORE
    if (fl & RXf_PMf_EXTENDED_MORE) out[n++] = 'x';
#  endif
#  ifdef RXf_PMf_NOCAPTURE
    if (fl & RXf_PMf_NOCAPTURE)  out[n++] = 'n';
#  endif
    if (fl & RXf_PMf_KEEPCOPY)   out[n++] = 'p';
#  if SC_HAVE_CHARSET
    switch (get_regex_charset(fl)) {
    case REGEX_LOCALE_CHARSET:           out[n++] = 'l'; break;
    case REGEX_UNICODE_CHARSET:          out[n++] = 'u'; break;
    case REGEX_ASCII_RESTRICTED_CHARSET: out[n++] = 'a'; break;
    case REGEX_ASCII_MORE_RESTRICTED_CHARSET:
        out[n++] = 'a'; out[n++] = 'a'; break;
    default: break;
    }
#  endif
    return n;
}
#endif

static void sc_enc_regexp(pTHX_ sc_enc *e, SV *rv) {
#if SC_HAVE_REGEXP
    REGEXP *rx = SvRX(rv);
    char flags[16];
    STRLEN nf;
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (!rx) sc_enc_croak_type(aTHX_ "Regexp with no pattern"); /* a real regexp has one */
    nf = sc_rx_flags(rx, flags);
    SC_PUT(e, SC_T_REGEXP);
    sc_enc_key(aTHX_ e, RX_PRECOMP(rx), (STRLEN)RX_PRELEN(rx), RX_UTF8(rx) ? 1 : 0);
    sc_enc_key(aTHX_ e, flags, nf, 0);
#else
    (void)e; (void)rv;
    croak("Struct::Codec: a regexp needs perl 5.12 or later");
#endif
}

/* "Package::name" for a glob, as a mortal, or NULL when its package has been
 * deleted or undefined. */
static SV *sc_gv_name(pTHX_ GV *gv, int *utf8) {
    HV *stash = GvSTASH(gv);
    const char *hn;
    SV *name;
    int hu;
    if (!stash) return NULL;
    hn = HvNAME(stash);
    if (!hn) return NULL;
    hu = HvNAMEUTF8(stash);
    name = sv_2mortal(newSVpvn(hn, (STRLEN)HvNAMELEN_get(stash)));
    if (hu) SvUTF8_on(name);
    sv_catpvs(name, "::");
    {
        SV *tail = sv_2mortal(newSVpvn(GvNAME(gv), (STRLEN)GvNAMELEN(gv)));
#ifdef GvNAMEUTF8
        if (GvNAMEUTF8(gv)) SvUTF8_on(tail);
#endif
        sv_catsv(name, tail);
    }
    *utf8 = SvUTF8(name) ? 1 : 0;
    return name;
}

/* A named sub is its name; any other is its B::Deparse source, refused if it
 * captured a lexical. A lexical sub's name finds nothing from outside (or a
 * package sub of the same name), so it goes the anonymous way, and its CvGV
 * is not touched, since that would create the glob. */
#ifdef CvLEXICAL
#  define SC_CV_LEXICAL(cv) CvLEXICAL(cv)
#else
#  define SC_CV_LEXICAL(cv) 0
#endif

static void sc_enc_code(pTHX_ sc_enc *e, CV *cv) {
    SV *src;

    if (!CvANON(cv) && !SC_CV_LEXICAL(cv)) {
        int utf8 = 0;
        SV *name = sc_gv_name(aTHX_ CvGV(cv), &utf8);
        /* its package is gone: deparsing it would put it in the wrong one */
        if (!name)
            croak("Struct::Codec: cannot encode a named sub whose package no longer exists");
        SC_PUT(e, SC_T_CODE_NAME);
        sc_enc_key(aTHX_ e, SvPVX(name), SvCUR(name), utf8);
        return;
    }
    if (CvISXSUB(cv)) sc_enc_croak_type(aTHX_ "anonymous XSUB");
    if (CvCLONED(cv)) croak("Struct::Codec: cannot encode a closure: "
                            "it captured a lexical that would not come with it");

    {
        dSP;
        ENTER;
        SAVETMPS;
        load_module(PERL_LOADMOD_NOIMPORT, newSVpvs("B::Deparse"), NULL);
        /* load_module runs perl and can reallocate the stack */
        SPAGAIN;
        PUSHMARK(SP);
        XPUSHs(sv_2mortal(newSVpvs("B::Deparse")));
        PUTBACK;
        (void)call_method("new", G_SCALAR);
        SPAGAIN;
        {
            SV *deparser = POPs;
            PUSHMARK(SP);
            XPUSHs(deparser);
            XPUSHs(sv_2mortal(newRV_inc((SV *)cv)));
            PUTBACK;
            (void)call_method("coderef2text", G_SCALAR);
            SPAGAIN;
            src = newSVsv(POPs);            /* outlives this scope's FREETMPS */
            PUTBACK;
        }
        FREETMPS;
        LEAVE;
        sv_2mortal(src);
    }
    SC_PUT(e, SC_T_CODE_SRC);
    sc_enc_key(aTHX_ e, SvPVX(src), SvCUR(src), SvUTF8(src) ? 1 : 0);
}

/* A glob its name finds again (compared by GP, so a copy of *STDOUT counts)
 * is its name; any other is its open descriptor. */
static void sc_enc_glob(pTHX_ sc_enc *e, GV *gv) {
    int utf8 = 0;
    SV *name = sc_gv_name(aTHX_ gv, &utf8);
    IO *io;
    if (name) {
        GV *found = gv_fetchpvn_flags(SvPVX(name), SvCUR(name),
                                      utf8 ? SVf_UTF8 : 0, SVt_PVGV);
        if (found && GvGP(found) == GvGP(gv)) {
            SC_PUT(e, SC_T_GLOB);
            sc_enc_key(aTHX_ e, SvPVX(name), SvCUR(name), utf8);
            return;
        }
    }
    io = GvIO(gv);
    if (io && IoIFP(io) && PerlIO_fileno(IoIFP(io)) >= 0) {
        SC_PUT(e, SC_T_FD_GLOB);
        SC_PUT(e, IoTYPE(io));
        sc_enc_varint(aTHX_ e, (UV)PerlIO_fileno(IoIFP(io)));
        return;
    }
    sc_enc_croak_type(aTHX_ "GLOB that has no name and no open filehandle");
}

static void sc_enc_io(pTHX_ sc_enc *e, IO *io) {
    if (!IoIFP(io) || PerlIO_fileno(IoIFP(io)) < 0)
        sc_enc_croak_type(aTHX_ "IO that is not open");
    SC_PUT(e, SC_T_FD_IO);
    SC_PUT(e, IoTYPE(io));
    sc_enc_varint(aTHX_ e, (UV)PerlIO_fileno(IoIFP(io)));
}

/* A format is the name of its glob. CvGV is never NULL: perl points an
 * orphaned format at __ANON__. */
static void sc_enc_format(pTHX_ sc_enc *e, CV *fm) {
    int utf8 = 0;
    SV *name = sc_gv_name(aTHX_ CvGV(fm), &utf8);
    if (!name) sc_enc_croak_type(aTHX_ "FORMAT with no name");
    SC_PUT(e, SC_T_FORMAT);
    sc_enc_key(aTHX_ e, SvPVX(name), SvCUR(name), utf8);
}

/* ---- FREEZE: $obj->FREEZE('Struct::Codec') in list context -------------------
 * Found as `can` finds it. AUTOLOAD alone does not count; a declared
 * `sub FREEZE;` does, and its call reaches AUTOLOAD. */
#ifndef G_LIST
#  define G_LIST G_ARRAY
#endif

/* The last class's answer is cached: a lookup per object cost a tenth of the
 * encode. Forgotten whenever FREEZE runs, since Perl code may change it. */
static CV *sc_freeze_cv(pTHX_ sc_enc *e, HV *stash) {
    GV *gv;
    if (stash == e->fz_stash) return e->fz_cv;
    gv = gv_fetchmeth(stash, "FREEZE", 6, 0);
    e->fz_stash = stash;
    e->fz_cv    = gv ? GvCV(gv) : NULL;
    return e->fz_cv;
}

/* An object met again while its FREEZE values are being written. */
static void sc_enc_croak_cycle(pTHX_ SV *obj) {
    HV *stash = SvSTASH(obj);
    croak("Struct::Codec: cannot encode a %.*s object whose FREEZE values refer back"
          " to it: THAW could not rebuild the cycle",
          (int)HvNAMELEN_get(stash), HvNAME(stash));
}

/* FREEZE's values are kept in an AV made outside its scope, alive until the
 * encode ends: the seen table is keyed by address, and a freed value's address
 * could be reused by an unrelated SV the table would mistake for it. */
static void sc_enc_frozen(pTHX_ sc_enc *e, SV *obj, const char *nm, STRLEN nl,
                          int nu, CV *freeze, STRLEN tag_off)
{
    AV *vals = (AV *)sv_2mortal((SV *)newAV());
    SSize_t n, i;
    {
        dSP;
        int count;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 2);
        PUSHs(sv_2mortal(newRV_inc(obj)));
        PUSHs(sv_2mortal(newSVpvs("Struct::Codec")));
        PUTBACK;
        count = call_sv((SV *)freeze, G_LIST);
        SPAGAIN;
        if (count > 0) av_extend(vals, count - 1);
        for (i = 0; i < count; i++)
            av_push(vals, SvREFCNT_inc_simple_NN(SP[i - count + 1]));
        SP -= count;
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    e->fz_stash = NULL;
    SC_PUT(e, SC_T_FROZEN);
    sc_enc_key(aTHX_ e, nm, nl, nu);
    /* entered whatever its refcount: FREEZE may have made new references */
    sc_seen_put(aTHX_ e, obj, tag_off, SC_SEEN_FREEZING);
    n = av_len(vals) + 1;
    sc_enc_varint(aTHX_ e, (UV)n);
    for (i = 0; i < n; i++) sc_enc_value(aTHX_ e, AvARRAY(vals)[i]);
    sc_seen_find(e, obj)->isref = 1;
}

/* The thing behind a reference. The caller has already entered it in the
 * seen table, so a scalar goes straight to its body. */
static void sc_enc_referent(pTHX_ sc_enc *e, SV *rv) {
    MAGIC *tie;
    switch (SvTYPE(rv)) {
    case SVt_PVAV: {
        AV *av = (AV *)rv;
        SSize_t n, i;
        if ((tie = sc_tie_magic(aTHX_ rv))) {
            sc_enc_tie(aTHX_ e, tie, SC_T_TIED_ARRAY, "ARRAY");
            return;
        }
        n = av_len(av) + 1;
        SC_PUT(e, SC_T_ARRAY);
        sc_enc_varint(aTHX_ e, (UV)n);
        for (i = 0; i < n; i++) {
            SV **slot = av_fetch(av, i, 0);
            sc_enc_value(aTHX_ e, slot ? *slot : &PL_sv_undef);
        }
        return;
    }
    case SVt_PVHV: {
        HV *hv = (HV *)rv;
        HE *he;
        if ((tie = sc_tie_magic(aTHX_ rv))) {
            sc_enc_tie(aTHX_ e, tie, SC_T_TIED_HASH, "HASH");
            return;
        }
        /* HvUSEDKEYS, not hv_iterinit's count: that includes a restricted
         * hash's placeholders, which hv_iternext skips */
        SC_PUT(e, SC_T_HASH);
        hv_iterinit(hv);
        sc_enc_varint(aTHX_ e, (UV)HvUSEDKEYS(hv));
        if ((e->flags & SC_CANONICAL) && HvUSEDKEYS(hv) > 1) {
            /* keys gathered into a mortal and sorted; only the order changes */
            STRLEN   want = (STRLEN)HvUSEDKEYS(hv), got = 0, j;
            SV      *hold = sv_2mortal(newSV(want * sizeof(sc_hkey) + 1));
            sc_hkey *ks = (sc_hkey *)SvPVX(hold);
            while ((he = hv_iternext(hv))) {
                /*
                 # uncoverable branch true
                 # uncoverable condition left */
                if (got == want) break; /* HvUSEDKEYS counted these keys */
                ks[got].k    = HePV(he, ks[got].kl);
                ks[got].utf8 = HeUTF8(he) != 0;
                ks[got].he   = he;
                got++;
            }
            qsort(ks, got, sizeof *ks, sc_hkey_cmp);
            for (j = 0; j < got; j++) {
                sc_enc_key(aTHX_ e, ks[j].k, ks[j].kl, ks[j].utf8);
                sc_enc_value(aTHX_ e, HeVAL(ks[j].he));
            }
            return;
        }
        while ((he = hv_iternext(hv))) {
            STRLEN kl;
            const char *k = HePV(he, kl);
            sc_enc_key(aTHX_ e, k, kl, HeUTF8(he) != 0);
            sc_enc_value(aTHX_ e, HeVAL(he));
        }
        return;
    }
    case SVt_PVCV: sc_enc_code(aTHX_ e, (CV *)rv);   return;
    case SVt_PVGV: sc_enc_glob(aTHX_ e, (GV *)rv);   return;
    case SVt_PVIO: sc_enc_io(aTHX_ e, (IO *)rv);     return;
    case SVt_PVFM: sc_enc_format(aTHX_ e, (CV *)rv); return;
    default:
        if (sc_is_regexp(aTHX_ rv)) { sc_enc_regexp(aTHX_ e, rv); return; }
        sc_enc_body(aTHX_ e, rv);
        return;
    }
}

/* The value itself, after the slot has been checked for sharing. */
static void sc_enc_body(pTHX_ sc_enc *e, SV *sv) {
    MAGIC *tie;
    U32 fl;

    if (SvTYPE(sv) == SVt_PVGV) {
        /* a glob copied into a slot, `$x = *STDOUT` */
        int real = isGV_with_GP(sv);
        /*
         # uncoverable branch false
         # uncoverable condition right */
        if (real) { /* only XS makes a PVGV without a GP */
            sc_enc_glob(aTHX_ e, (GV *)sv);
            return;
        }
    }
    else if ((tie = sc_tie_magic(aTHX_ sv))) {
        /* before get magic, which would call FETCH */
        sc_enc_tie(aTHX_ e, tie, SC_T_TIED_SCALAR, "scalar");
        return;
    }

    SvGETMAGIC(sv);

    if (SvROK(sv)) {
        SV *rv = SvRV(sv);
        STRLEN tag_off = e->len;
        sc_seen *prev = sc_seen_find(e, rv);
        if (prev) {
            if (prev->isref == SC_SEEN_FREEZING) sc_enc_croak_cycle(aTHX_ rv);
            sc_enc_track(e, prev->off);
            SC_PUT(e, SC_T_REFP);
            sc_enc_varint(aTHX_ e, (UV)prev->off);
            return;
        }
        if (!SvOBJECT(rv)) {
            SC_PUT(e, SC_T_REF);
        }
        else {
            HV *stash = SvSTASH(rv);
            const char *nm = HvNAME(stash);
            STRLEN nl;
            int nu;
            CV *freeze;
            if (!nm) sc_enc_croak_type(aTHX_ "reference blessed into an anonymous stash");
            nl = (STRLEN)HvNAMELEN_get(stash);
            nu = HvNAMEUTF8(stash);
            if (sc_is_regexp(aTHX_ rv) && strEQ(nm, "Regexp")) {
                /* qr//'s own class is implied by the tag */
                SC_PUT(e, SC_T_REF);
            }
            else if ((freeze = sc_freeze_cv(aTHX_ e, stash))) {
                /* the class's say comes first, even for a pointer object */
                sc_enc_frozen(aTHX_ e, rv, nm, nl, nu, freeze, tag_off);
                return;
            }
            else if (sc_is_pointer_obj(aTHX_ rv, stash)) {
                /* never entered in the seen table, so every reference is dropped */
                if (e->flags & SC_STRIP_POINTERS) { SC_PUT(e, SC_T_UNDEF); return; }
                croak("Struct::Codec: cannot encode a %.*s object that holds a pointer"
                      " (strip_pointers => 1 drops it)", (int)nl, nm);
            }
            else {
                SC_PUT(e, SC_T_OBJECT);
                sc_enc_key(aTHX_ e, nm, nl, nu);
            }
        }
        /* the referent is tracked, under the REF tag; not an immortal */
        if (SvREFCNT(rv) > 1) {
            int imm = SvIMMORTAL(rv);
            if (!imm) sc_seen_put(aTHX_ e, rv, tag_off, 1);
        }
        sc_enc_referent(aTHX_ e, rv);
        return;
    }

    /* The PUBLIC flags decide the kind: string, then integer, then float. A
     * private flag is a cached conversion and may be lossy (1.5 with pIOK).
     * Only a value with no public flag - undef, or get magic before 5.18 -
     * falls back on its private ones. Booleans first: PL_sv_yes is also POK
     * and IOK. */
    fl = SvFLAGS(sv);
    if (!(fl & (SVf_POK | SVf_IOK | SVf_NOK)))     /* undef, or private flags only */
        fl |= (fl & (SVp_POK | SVp_IOK | SVp_NOK)) >> PRIVSHIFT;
#if SC_HAVE_BOOL
    if (SvIsBOOL(sv)) {
        int yes = SvTRUE_nomg_NN(sv);
        SC_PUT(e, yes ? SC_T_TRUE : SC_T_FALSE);
    }
    else
#endif
    if (fl & SVf_POK) {
        STRLEN n;
        const char *p = SvPV_nomg(sv, n);
        sc_enc_str(aTHX_ e, p, n, SvUTF8(sv) ? 1 : 0);
    }
    else if (fl & SVf_IOK) {
        if (SvIsUV(sv)) {
            UV u = SvUVX(sv);
            /* perl sets IsUV only past IV_MAX, but equal numbers must be equal bytes */
            /*
             # uncoverable branch true
             # uncoverable condition left */
            if (u <= (UV)SC_SMALL_MAX) SC_PUT(e, SC_T_SMALL_POS | (unsigned char)u); /* only XS */
            else { SC_PUT(e, SC_T_UV); sc_enc_varint(aTHX_ e, u); }
        }
        else {
            IV i = SvIVX(sv);
            if (i >= 0 && i <= SC_SMALL_MAX) SC_PUT(e, SC_T_SMALL_POS | (unsigned char)i);
            else if (i < 0 && i >= SC_SMALL_MIN) SC_PUT(e, SC_T_SMALL_NEG | (unsigned char)(i + 16));
            else if (i >= 0) { SC_PUT(e, SC_T_UV); sc_enc_varint(aTHX_ e, (UV)i); }
            else { SC_PUT(e, SC_T_NEG); sc_enc_varint(aTHX_ e, (UV)(-(i + 1))); }
        }
    }
    else if (fl & SVf_NOK) {
        NV nv = SvNVX(sv);
#if SC_NV_WIDE
        if (sc_nv_needs_str(nv)) {
            char buf[SC_NV_STR_MAX + 1];
            char fmt[16];
            int blen;
            sc_nv_fmt(fmt, sizeof(fmt));
            blen = my_snprintf(buf, sizeof(buf), fmt, nv);
            if (blen > 0 && blen <= SC_NV_STR_MAX) {
                blen = sc_nv_radix(buf, blen);
                SC_PUT(e, SC_T_NV_STR);
                sc_enc_varint(aTHX_ e, (UV)blen);
                sc_enc_bytes(aTHX_ e, buf, (STRLEN)blen);
                return;
            }
            /* only a formatter that failed gets here; the 8-byte form still works */
        }
#endif
        {
            unsigned char raw[SC_NV_BYTES];
            sc_nv_to_wire(nv, raw);
            SC_PUT(e, SC_T_NV);
            sc_enc_bytes(aTHX_ e, (const char *)raw, SC_NV_BYTES);
        }
    }
    else {
        SC_PUT(e, SC_T_UNDEF);
    }
}

/* A slot value: something in an array element, a hash value, or the root. */
static void sc_enc_value(pTHX_ sc_enc *e, SV *sv) {
    if (++e->depth > SC_DEPTH_MAX)
        croak("Struct::Codec: structure deeper than %d", SC_DEPTH_MAX);

    /* a scalar that can be met twice; not a reference SV, nor an immortal */
    if (SvREFCNT(sv) > 1) {
        int imm = SvIMMORTAL(sv);
        if (!imm && !SvROK(sv)) {
            sc_seen *prev = sc_seen_find(e, sv);
            if (prev) {
                if (prev->isref == SC_SEEN_FREEZING) sc_enc_croak_cycle(aTHX_ sv);
                sc_enc_track(e, prev->off);
                SC_PUT(e, SC_T_ALIAS);
                sc_enc_varint(aTHX_ e, (UV)prev->off);
                e->depth--;
                return;
            }
            sc_seen_put(aTHX_ e, sv, e->len, 0);
        }
    }

    sc_enc_body(aTHX_ e, sv);
    e->depth--;
}

static void sc_enc_run(pTHX_ sc_enc *e, SV *value) {
    SC_PUT(e, SC_MAGIC);
    SC_PUT(e, SC_VERSION);
    SC_PUT(e, SC_FLOAT);
    sc_enc_value(aTHX_ e, value);
}

/* An owned byte SV. A small value is encoded on the stack and copied once; a
 * large one is already in a mortal SV, returned with a reference added. */
static SV *sc_encode_flags(pTHX_ SV *value, U32 flags) {
    sc_enc e;
    char stack[SC_ENC_STACK];
    memset(&e, 0, sizeof e);
    e.buf = stack;
    e.cap = sizeof stack;
    e.flags = flags;
    sc_enc_run(aTHX_ &e, value);
    if (!e.bufsv) return newSVpvn(e.buf, e.len);
    SvCUR_set(e.bufsv, e.len);
    e.buf[e.len] = '\0';
    return SvREFCNT_inc_simple_NN(e.bufsv);
}

/* The ABI's encode: no options, so a pointer object is a croak. */
static SV *sc_encode(pTHX_ SV *value) {
    return sc_encode_flags(aTHX_ value, 0);
}

/* Into caller memory. See sc_abi.h for the contract. */
static STRLEN sc_encode_to(pTHX_ SV *value, char *buf, STRLEN cap, STRLEN *need) {
    sc_enc e;
    memset(&e, 0, sizeof e);
    e.buf = buf; e.cap = cap; e.fixed = 1;
    sc_enc_run(aTHX_ &e, value);
    if (need) *need = e.len;
    return e.len <= cap ? e.len : 0;
}

/* ============================================================================
 * the decoder
 * ==========================================================================*/

typedef struct {
    STRLEN off;
    SV    *sv;         /* borrowed; NULL while a FROZEN object's values decode */
    int    isref;      /* registered from a REF/OBJECT tag: sv is the RV     */
} sc_slot;

typedef struct {
    const unsigned char *base, *p, *end;
    sc_slot *tab;      /* tracked tags in offset order; a mortal SV's body    */
    STRLEN   ntab, tabcap;
    int      depth;
} sc_dec;

#define SC_OFF(d) ((UV)((d)->p - (d)->base))

static void sc_dec_croak(pTHX_ sc_dec *d, const char *why) {
    croak("Struct::Codec: %s at byte %" UVuf, why, SC_OFF(d));
}

/* rule 1: every read is bounds-checked before it happens */
#define SC_NEED(d, n)                                                      \
    do {                                                                   \
        if ((UV)((d)->end - (d)->p) < (UV)(n))                             \
            sc_dec_croak(aTHX_ (d), "truncated input");                    \
    } while (0)

/* rule 2: an integer wider than a UV is corrupt, not big */
static UV sc_dec_varint(pTHX_ sc_dec *d) {
    UV v = 0;
    int shift = 0, i;
    for (i = 0; i < SC_VARINT_MAX; i++) {
        unsigned char c;
        SC_NEED(d, 1);
        c = *d->p++;
        /*
         # uncoverable branch true class:ignore_covered_err
         # uncoverable condition left class:ignore_covered_err */
        if (shift >= SC_UV_BITS) /* only where a UV is 32 bits */
            sc_dec_croak(aTHX_ d, "integer too wide"); /* # uncoverable statement class:ignore_covered_err */
        if (shift > SC_UV_BITS - 7 && ((UV)(c & 0x7F) >> (SC_UV_BITS - shift)))
            sc_dec_croak(aTHX_ d, "integer too wide");
        v |= (UV)(c & 0x7F) << shift;
        if (!(c & 0x80)) return v;
        shift += 7;
    }
    sc_dec_croak(aTHX_ d, "integer too long");
    return 0; /* # uncoverable statement note:after a croak */
}

/* rule 7: only an offset that was registered, which means already decoded */
static sc_slot *sc_dec_lookup(pTHX_ sc_dec *d, UV off) {
    STRLEN lo = 0, hi = d->ntab;
    while (lo < hi) {
        STRLEN mid = lo + (hi - lo) / 2;
        if (d->tab[mid].off < off) lo = mid + 1;
        else hi = mid;
    }
    if (lo < d->ntab && d->tab[lo].off == off) {
        if (!d->tab[lo].sv) sc_dec_croak(aTHX_ d, "reference to an object that is not thawed yet");
        return &d->tab[lo];
    }
    sc_dec_croak(aTHX_ d, "reference to a value that was not tracked");
    return NULL; /* # uncoverable statement note:after a croak */
}

static void sc_dec_register(pTHX_ sc_dec *d, STRLEN off, SV *sv, int isref) {
    if (d->ntab == d->tabcap) {
        sc_slot *old = d->tab;
        SV *holder;
        d->tabcap = d->tabcap ? d->tabcap * 2 : 16;
        holder = sv_2mortal(newSV(d->tabcap * sizeof(sc_slot)));
        d->tab = (sc_slot *)SvPVX(holder);
        if (old) memcpy(d->tab, old, d->ntab * sizeof(sc_slot));
    }
    d->tab[d->ntab].off   = off;
    d->tab[d->ntab].sv    = sv;
    d->tab[d->ntab].isref = isref;
    d->ntab++;
}

/* A key or class name; *p points into the input, and the caller copies.
 * rule 4: UTF-8 is validated. A zero-length key DROPS the flag: perl reads
 * length 0 with UTF-8 as "find the end yourself", and hv_common then
 * overflows its buffer. */
static void sc_dec_key(pTHX_ sc_dec *d, const char **p, STRLEN *n, int *utf8) {
    UV v = sc_dec_varint(aTHX_ d);
    *utf8 = (int)(v & 1);
    v >>= 1;
    SC_NEED(d, v);
    *p = (const char *)d->p;
    *n = (STRLEN)v;
    if (!v) *utf8 = 0;
    else if (*utf8 && !is_utf8_string(d->p, (STRLEN)v))
        sc_dec_croak(aTHX_ d, "malformed UTF-8");
    d->p += v;
}

static void sc_dec_str_into(pTHX_ sc_dec *d, SV *into, STRLEN n, int utf8) {
    SC_NEED(d, n);
    if (utf8 && n && !is_utf8_string(d->p, n))
        sc_dec_croak(aTHX_ d, "malformed UTF-8");
    sv_setpvn(into, (const char *)d->p, n);
    if (utf8) SvUTF8_on(into);
    d->p += n;
}

static SV *sc_dec_value(pTHX_ sc_dec *d, SV *into);

/* A key as a mortal SV, flag and all. */
static SV *sc_dec_key_sv(pTHX_ sc_dec *d) {
    const char *p; STRLEN n; int utf8;
    SV *sv;
    sc_dec_key(aTHX_ d, &p, &n, &utf8);
    sv = sv_2mortal(newSVpvn(p, n));
    if (utf8) SvUTF8_on(sv);
    return sv;
}

/* ---- the kinds that are not data: each builder returns an owned, complete
 * SV or croaks having built nothing ---- */

static SV *sc_dec_regexp(pTHX_ sc_dec *d) {
#if SC_HAVE_REGEXP
    SV *pat = sc_dec_key_sv(aTHX_ d);
    const char *f; STRLEN nf, i; int fu;
    U32 fl = 0;
    int xs = 0, as = 0, charset = 0;
    REGEXP *rx;

    /* rule 12: only the encoder's flag letters, checked before compiling */
    sc_dec_key(aTHX_ d, &f, &nf, &fu);
    for (i = 0; i < nf; i++) {
        switch (f[i]) {
        case 'm': fl |= RXf_PMf_MULTILINE;  break;
        case 's': fl |= RXf_PMf_SINGLELINE; break;
        case 'i': fl |= RXf_PMf_FOLD;       break;
        case 'p': fl |= RXf_PMf_KEEPCOPY;   break;
        case 'x':
            if (!xs++) { fl |= RXf_PMf_EXTENDED; break; }
#  ifdef RXf_PMf_EXTENDED_MORE
            fl |= RXf_PMf_EXTENDED_MORE; break;
#  else
            sc_dec_croak(aTHX_ d, "regexp flag /xx needs a newer perl");
#  endif
        case 'n':
#  ifdef RXf_PMf_NOCAPTURE
            fl |= RXf_PMf_NOCAPTURE; break;
#  else
            sc_dec_croak(aTHX_ d, "regexp flag /n needs a newer perl");
#  endif
#  if SC_HAVE_CHARSET
        case 'l': charset = REGEX_LOCALE_CHARSET;  break;
        case 'u': charset = REGEX_UNICODE_CHARSET; break;
        case 'a': charset = as++ ? REGEX_ASCII_MORE_RESTRICTED_CHARSET
                                 : REGEX_ASCII_RESTRICTED_CHARSET; break;
#  endif
        default:
            sc_dec_croak(aTHX_ d, "unknown regexp flag");
        }
    }
#  if SC_HAVE_CHARSET
    if (charset) set_regex_charset(&fl, (regex_charset)charset);
#  endif
    /* Compiled from a string, so the engine refuses a (?{ }) block unless the
     * caller has `use re 'eval'`. Through an XSUB under G_EVAL, the clean way
     * to catch the engine's croak and add the byte. */
    {
        dSP;
        SV *msg = NULL, *r;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(pat);
        XPUSHs(sv_2mortal(newSVuv((UV)fl)));
        PUTBACK;
        (void)call_pv("Struct::Codec::_regcomp", G_SCALAR | G_EVAL);
        SPAGAIN;
        r = POPs;
        rx = SvROK(r) ? (REGEXP *)SvREFCNT_inc_simple_NN(SvRV(r)) : NULL;
        PUTBACK;
        if (!rx) {
            /* as a string: a __DIE__ handler may have made $@ an object */
            STRLEN ml;
            msg = newSVpvs("");
            sv_copypv(msg, ERRSV);
            ml = SvCUR(msg);
            if (ml && SvPVX(msg)[ml - 1] == '\n') SvCUR_set(msg, ml - 1);
        }
        FREETMPS;
        LEAVE;
        if (msg) {
            sv_2mortal(msg);
            croak("Struct::Codec: %" SVf " at byte %" UVuf, SVfARG(msg), SC_OFF(d));
        }
    }
    return (SV *)rx;
#else
    (void)d;
    croak("Struct::Codec: a regexp needs perl 5.12 or later");
    return NULL;
#endif
}

/* rule 13: a name finds a sub or format, never makes one. (Naming a glob
 * creates it, in perl too.) */
static SV *sc_dec_code_name(pTHX_ sc_dec *d) {
    SV *name = sc_dec_key_sv(aTHX_ d);
    GV *gv;
    CV *cv;
    if (!SvCUR(name)) sc_dec_croak(aTHX_ d, "empty sub name");
    gv = gv_fetchsv(name, 0, SVt_PVCV);
    cv = gv ? GvCV(gv) : NULL;
    if (!cv)
        croak("Struct::Codec: sub %" SVf " is not defined at byte %" UVuf,
              SVfARG(name), SC_OFF(d));
    return SvREFCNT_inc_simple_NN((SV *)cv);
}

/* The one place the decoder runs code from the stream. $Struct::Codec::Eval:
 * true evals "sub SOURCE", false refuses, a code ref is handed the source. */
static SV *sc_dec_code_src(pTHX_ sc_dec *d) {
    SV *src = sc_dec_key_sv(aTHX_ d);
    /* GV_ADD: a deleted variable reads as undef, and refuses */
    SV *ev  = get_sv("Struct::Codec::Eval", GV_ADD);
    SV *cv  = NULL, *msg = NULL;
    int allowed = SvTRUE(ev);
    int evaled  = 0;

    if (!allowed)
        sc_dec_croak(aTHX_ d, "a sub by source needs $Struct::Codec::Eval");
    {
        dSP;
        SV *r;
        ENTER;
        SAVETMPS;
        if (SvROK(ev) && SvTYPE(SvRV(ev)) == SVt_PVCV) {
            PUSHMARK(SP);
            XPUSHs(src);
            PUTBACK;
            (void)call_sv(ev, G_SCALAR);
        }
        else {
            SV *text = sv_2mortal(newSVpvs("sub "));
            sv_catsv(text, src);
            (void)eval_sv(text, G_SCALAR);
            evaled = 1;
        }
        SPAGAIN;
        r = POPs;
        if (SvROK(r) && SvTYPE(SvRV(r)) == SVt_PVCV)
            cv = SvREFCNT_inc_simple_NN(SvRV(r));
        PUTBACK;
        /* only our own eval's $@; a callback's may be stale */
        if (!cv && evaled) {
            msg = newSVsv(ERRSV);
        }
        FREETMPS;
        LEAVE;
    }
    if (msg) {
        sv_2mortal(msg);
        croak("Struct::Codec: %" SVf, SVfARG(msg));
    }
    if (!cv) sc_dec_croak(aTHX_ d, "the source did not produce a sub");
    return cv;
}

/* Borrowed: a glob in a stash is the stash's. */
static GV *sc_dec_glob_named(pTHX_ sc_dec *d) {
    SV *name = sc_dec_key_sv(aTHX_ d);
    GV *gv;
    if (!SvCUR(name)) sc_dec_croak(aTHX_ d, "empty glob name");
    gv = gv_fetchsv(name, GV_ADD, SVt_PVGV);
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (!gv) sc_dec_croak(aTHX_ d, "glob name is unusable"); /* GV_ADD always makes one */
    return gv;
}

/* A fresh glob, in no stash, holding a dup of the descriptor, so closing it
 * leaves the original open. Owned. */
static GV *sc_dec_fd_glob(pTHX_ sc_dec *d) {
    unsigned char type;
    UV fd;
    const char *how;
    char spec[32];
    GV *gv;

    SC_NEED(d, 1);
    type = *d->p++;
    fd = sc_dec_varint(aTHX_ d);
    if (fd > (UV)INT_MAX) sc_dec_croak(aTHX_ d, "descriptor too large");
    switch (type) {
    case '<': case '-': how = "<&";  break;    /* read; a pipe read from   */
    case '>': case '|': how = ">&";  break;    /* write; a pipe written to */
    case 'a':           how = ">>&"; break;
    case '+': case 's': case '#': how = "+<&"; break;
    default:  sc_dec_croak(aTHX_ d, "unknown filehandle mode"); how = "";
    }
    my_snprintf(spec, sizeof spec, "%s%d", how, (int)fd);

    gv = (GV *)newSV(0);
#if PERL_REVISION > 5 || (PERL_REVISION == 5 && PERL_VERSION >= 16)
    gv_init_pvn(gv, gv_stashpvs("Struct::Codec", GV_ADD), "FH", 2, 0);
#else
    gv_init(gv, gv_stashpvs("Struct::Codec", GV_ADD), "FH", 2, 0);
#endif
    if (!do_open(gv, spec, (I32)strlen(spec), FALSE, O_RDONLY, 0, NULL)) {
        int err = errno;
        SvREFCNT_dec((SV *)gv);
        croak("Struct::Codec: cannot reopen descriptor %d: %s at byte %" UVuf,
              (int)fd, Strerror(err), SC_OFF(d));
    }
    return gv;
}

/* The IO alone, which outlives the glob that opened it. Owned. */
static SV *sc_dec_fd_io(pTHX_ sc_dec *d) {
    GV *gv = sc_dec_fd_glob(aTHX_ d);
    SV *io = (SV *)GvIOp(gv);
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (!io) { SvREFCNT_dec((SV *)gv); sc_dec_croak(aTHX_ d, "descriptor opened no IO"); } /* do_open made one */
    SvREFCNT_inc_simple_void_NN(io);
    SvREFCNT_dec((SV *)gv);
    return io;
}

static SV *sc_dec_format(pTHX_ sc_dec *d) {
    SV *name = sc_dec_key_sv(aTHX_ d);
    GV *gv;
    CV *fm;
    if (!SvCUR(name)) sc_dec_croak(aTHX_ d, "empty format name");
    gv = gv_fetchsv(name, 0, SVt_PVFM);
    fm = gv ? GvFORM(gv) : NULL;
    if (!fm)
        croak("Struct::Codec: format %" SVf " is not defined at byte %" UVuf,
              SVfARG(name), SC_OFF(d));
    return SvREFCNT_inc_simple_NN((SV *)fm);
}

/* The tie object, decoded as any value so that sharing works; the magic takes
 * its own reference to the mortal it lands in. */
static SV *sc_dec_tie_obj(pTHX_ sc_dec *d) {
    SV *obj = sv_newmortal();
    SV *shared = sc_dec_value(aTHX_ d, obj);
    if (shared) obj = shared;
    if (!SvROK(obj)) sc_dec_croak(aTHX_ d, "tie object is not a reference");
    return obj;
}

/* rule 8: an ALIAS may put only a scalar in a slot; anything else there
 * corrupts the interpreter. */
static int sc_slot_safe(pTHX_ SV *sv) {
    if (SvTYPE(sv) >= SVt_PVAV || SvTYPE(sv) == SVt_PVGV) return 0;
    return !sc_is_regexp(aTHX_ sv);
}

/* An ALIAS answered with the SV that must replace the placeholder in slot i. */
static void sc_dec_swap_av(pTHX_ AV *av, SSize_t i, SV *shared) {
    SvREFCNT_inc_simple_void_NN(shared);
    (void)av_store(av, i, shared);
}

/* The thing behind a REF/OBJECT tag. Made, attached to `rv`, then filled
 * (rule 5), and blessed last (rule 10) so no DESTROY sees it half-built. */
static void sc_dec_referent(pTHX_ sc_dec *d, SV *rv, STRLEN tag_off, int track,
                            HV *stash)
{
    unsigned char t, kind;
    SV *target;
    int plain = 0, tied = 0;

    SC_NEED(d, 1);
    t = *d->p;
    kind = SC_KIND(t);
    switch (kind) {
    case SC_T_ARRAY: case SC_T_HASH:
        /* the REF tag carried the TRACK bit; one here is corrupt */
        if (t & SC_TRACK) sc_dec_croak(aTHX_ d, "tracked container tag");
        d->p++;
        target = kind == SC_T_ARRAY ? (SV *)newAV() : (SV *)newHV();
        plain = 1;
        break;
    case SC_T_TIED_ARRAY: case SC_T_TIED_HASH:
        if (t & SC_TRACK) sc_dec_croak(aTHX_ d, "tracked container tag");
        d->p++;
        target = kind == SC_T_TIED_ARRAY ? (SV *)newAV() : (SV *)newHV();
        tied = 1;
        break;
    case SC_T_REGEXP:  case SC_T_CODE_NAME: case SC_T_CODE_SRC:
    case SC_T_GLOB:    case SC_T_FD_GLOB:   case SC_T_FD_IO:
    case SC_T_FORMAT:
        if (t & SC_TRACK) sc_dec_croak(aTHX_ d, "tracked referent tag");
        d->p++;
        /* built complete, or a croak that built nothing */
        switch (kind) {
        case SC_T_REGEXP:    target = sc_dec_regexp(aTHX_ d);    break;
        case SC_T_CODE_NAME: target = sc_dec_code_name(aTHX_ d); break;
        case SC_T_CODE_SRC:  target = sc_dec_code_src(aTHX_ d);  break;
        case SC_T_GLOB:
            target = (SV *)sc_dec_glob_named(aTHX_ d);
            SvREFCNT_inc_simple_void_NN(target);
            break;
        case SC_T_FD_GLOB:   target = (SV *)sc_dec_fd_glob(aTHX_ d); break;
        case SC_T_FD_IO:     target = sc_dec_fd_io(aTHX_ d);     break;
        default:             target = sc_dec_format(aTHX_ d);    break;
        }
        /* qr// is blessed into Regexp, and the tag implied it */
        if (kind == SC_T_REGEXP && !stash) stash = gv_stashpvs("Regexp", GV_ADD);
        break;
    default:
        target = newSV(0);
    }
    /* attach: the RV owns the referent from here, so a croak below frees it */
    SvUPGRADE(rv, SC_SVt_REF);
    SvRV_set(rv, target);
    SvROK_on(rv);
    if (track) sc_dec_register(aTHX_ d, tag_off, rv, 1);

    if (tied) {
        /* registered above, so the tie object may refer back to it; sv_magic
         * calls nothing, not even TIEHASH */
        SV *obj = sc_dec_tie_obj(aTHX_ d);
        sv_magic(target, obj, PERL_MAGIC_tied, NULL, 0);
    }
    else if (!plain && SvTYPE(target) != SVt_NULL) {
        /* one of the kinds built complete above: nothing to fill */
    }
    else if (SvTYPE(target) == SVt_PVAV) {
        UV n = sc_dec_varint(aTHX_ d), i;
        SC_NEED(d, n);                          /* a value is at least one byte */
        if (n) av_extend((AV *)target, (SSize_t)n - 1);
        for (i = 0; i < n; i++) {
            SV *slot = newSV(0), *shared;
            av_push((AV *)target, slot);        /* attached before filled */
            shared = sc_dec_value(aTHX_ d, slot);
            if (shared) sc_dec_swap_av(aTHX_ (AV *)target, (SSize_t)i, shared);
        }
    }
    else if (SvTYPE(target) == SVt_PVHV) {
        UV n = sc_dec_varint(aTHX_ d), i;
        if (n > (UV)(d->end - d->p) / 2)        /* a key varint and a value tag */
            sc_dec_croak(aTHX_ d, "truncated input");
        for (i = 0; i < n; i++) {
            const char *k; STRLEN kl; int ku;
            SV **svp, *shared;
            UV before = HvTOTALKEYS((HV *)target);
            sc_dec_key(aTHX_ d, &k, &kl, &ku);
            /* One lvalue fetch makes the entry and its placeholder. rule 6: a
             * duplicate leaves the key count unchanged and is refused before
             * anything a later REFP may name is freed. */
            svp = (SV **)hv_common((HV *)target, NULL, k, (I32)kl,
                                   ku ? HVhek_UTF8 : 0,
                                   HV_FETCH_LVALUE | HV_FETCH_JUST_SV, NULL, 0);
            /*
             # uncoverable branch true
             # uncoverable condition left */
            if (!svp) sc_dec_croak(aTHX_ d, "duplicate hash key"); /* an lvalue fetch always has a slot */
            if (HvTOTALKEYS((HV *)target) == before)
                sc_dec_croak(aTHX_ d, "duplicate hash key");
            shared = sc_dec_value(aTHX_ d, *svp);
            if (shared) {
                SvREFCNT_inc_simple_void_NN(shared);
                (void)hv_common((HV *)target, NULL, k, (I32)kl,
                                ku ? HVhek_UTF8 : 0, HV_FETCH_ISSTORE, shared, 0);
            }
        }
    }
    else {
        SV *shared = sc_dec_value(aTHX_ d, target);
        if (shared) {
            SvREFCNT_inc_simple_void_NN(shared);
            SvRV_set(rv, shared);
            SvREFCNT_dec(target);
        }
    }

    /* a would-be pointer object is refused before the bless, so its DESTROY
     * never sees the integer */
    if (stash) {
        if (sc_is_pointer_obj(aTHX_ SvRV(rv), stash))
            croak("Struct::Codec: a %.*s object that holds a pointer at byte %" UVuf,
                  (int)HvNAMELEN_get(stash), HvNAME(stash), SC_OFF(d));
        sv_bless(rv, stash);
    }
}

/* Class->THAW('Struct::Codec', @values); the reference it returns goes in
 * `into`. THAW is looked up first, without creating the stash. The values'
 * AV lives until the decode ends, since the offset table points into it. A
 * tracked tag is registered with no SV until THAW returns, so a REFP to it
 * from inside its own values is refused. */
static void sc_dec_frozen(pTHX_ sc_dec *d, SV *into, STRLEN tag_off, int track) {
    SV *klass = sc_dec_key_sv(aTHX_ d);
    HV *stash;
    GV *gv;
    AV *args;
    SV *obj = NULL;
    STRLEN at = 0;
    UV n, i;

    if (!SvCUR(klass)) sc_dec_croak(aTHX_ d, "empty class name");
    stash = gv_stashsv(klass, 0);
    gv = stash ? gv_fetchmeth(stash, "THAW", 4, 0) : NULL;
    if (!gv)
        croak("Struct::Codec: %" SVf " has no THAW method at byte %" UVuf,
              SVfARG(klass), SC_OFF(d));
    if (track) {
        at = d->ntab;
        sc_dec_register(aTHX_ d, tag_off, NULL, 1);
    }

    n = sc_dec_varint(aTHX_ d);
    SC_NEED(d, n);                              /* a value is at least one byte */
    args = (AV *)sv_2mortal((SV *)newAV());
    if (n) av_extend(args, (SSize_t)n - 1);
    for (i = 0; i < n; i++) {
        SV *slot = newSV(0), *shared;
        av_push(args, slot);                    /* attached before filled */
        shared = sc_dec_value(aTHX_ d, slot);
        if (shared) sc_dec_swap_av(aTHX_ args, (SSize_t)i, shared);
    }

    {
        dSP;
        SV *r;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, (SSize_t)n + 2);
        PUSHs(klass);
        PUSHs(sv_2mortal(newSVpvs("Struct::Codec")));
        for (i = 0; i < n; i++) PUSHs(AvARRAY(args)[i]);
        PUTBACK;
        (void)call_sv((SV *)GvCV(gv), G_SCALAR);
        SPAGAIN;
        r = POPs;
        if (SvROK(r)) obj = newSVsv(r);         /* outlives the FREETMPS */
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    if (!obj)
        croak("Struct::Codec: %" SVf "->THAW did not return a reference at byte %" UVuf,
              SVfARG(klass), SC_OFF(d));
    sv_setsv(into, obj);
    SvREFCNT_dec(obj);
    if (track) d->tab[at].sv = into;
}

/* Fill `into`, already attached. Returns NULL, or for an ALIAS the SV the
 * caller must put in its place. */
static SV *sc_dec_value(pTHX_ sc_dec *d, SV *into) {
    unsigned char t, kind;
    STRLEN tag_off;
    int track;
    SV *shared = NULL;

    if (++d->depth > SC_DEPTH_MAX)               /* rule 3 */
        sc_dec_croak(aTHX_ d, "structure too deep");

    SC_NEED(d, 1);
    tag_off = (STRLEN)SC_OFF(d);
    t = *d->p++;
    kind  = SC_KIND(t);
    track = (t & SC_TRACK) ? 1 : 0;

    /* Register before filling: the table is binary-searched and must stay in
     * offset order, and a tied scalar's tie object (a higher offset) is
     * decoded inside it. REF, OBJECT and FROZEN register themselves. */
    if (track && kind != SC_T_REF && kind != SC_T_OBJECT && kind != SC_T_FROZEN)
        sc_dec_register(aTHX_ d, tag_off, into, 0);

    if (kind >= SC_T_SHORT_BYTES) {
        sc_dec_str_into(aTHX_ d, into, SC_SHORT_LEN(kind),
                        kind >= SC_T_SHORT_UTF8 ? 1 : 0);
    }
    else if (kind < 0x20) {
        sv_setiv(into, (kind & 0x10) ? (IV)(kind & 0x0F) - 16 : (IV)kind);
    }
    else switch (kind) {
    case SC_T_UV: {
        UV u = sc_dec_varint(aTHX_ d);
        if (u <= (UV)IV_MAX) sv_setiv(into, (IV)u); else sv_setuv(into, u);
        break;
    }
    case SC_T_NEG: {
        UV u = sc_dec_varint(aTHX_ d);
        if (u > (UV)IV_MAX) sc_dec_croak(aTHX_ d, "negative integer too wide");
        sv_setiv(into, -(IV)u - 1);
        break;
    }
    case SC_T_NV:
        SC_NEED(d, SC_NV_BYTES);
        sv_setnv(into, sc_nv_from_wire(d->p));
        d->p += SC_NV_BYTES;
        break;
    case SC_T_NV_STR: {
        /* A wide perl's decimal digits, read at this perl's width. Copied to
         * get a NUL; an over-long one is refused, not truncated. */
        UV n = sc_dec_varint(aTHX_ d);
        char buf[SC_NV_STR_MAX + 1];
        if (n > (UV)SC_NV_STR_MAX) sc_dec_croak(aTHX_ d, "float too long");
        SC_NEED(d, n);
        Copy(d->p, buf, (STRLEN)n, char);
        buf[n] = '\0';
        d->p += n;
        sv_setnv(into, SC_NV_FROM_STR(buf));
        break;
    }
    case SC_T_UNDEF: break;   /* `into` is always a fresh SV, which is undef */
    case SC_T_TRUE:  sv_setsv(into, &PL_sv_yes);   break;
    case SC_T_FALSE: sv_setsv(into, &PL_sv_no);    break;
    case SC_T_BYTES:
    case SC_T_UTF8: {
        UV n = sc_dec_varint(aTHX_ d);
        sc_dec_str_into(aTHX_ d, into, (STRLEN)n, kind == SC_T_UTF8);
        break;
    }
    case SC_T_REF:
        sc_dec_referent(aTHX_ d, into, tag_off, track, NULL);
        break;
    case SC_T_OBJECT: {
        const char *cn; STRLEN cl; int cu;
        HV *stash;
        sc_dec_key(aTHX_ d, &cn, &cl, &cu);
        if (!cl) sc_dec_croak(aTHX_ d, "empty class name");
        /* trusted contents: the stash is created if it does not exist */
#ifdef SVf_UTF8
        stash = gv_stashpvn(cn, cl, GV_ADD | (cu ? SVf_UTF8 : 0));
#else
        stash = gv_stashpvn(cn, cl, GV_ADD);
#endif
        sc_dec_referent(aTHX_ d, into, tag_off, track, stash);
        break;
    }
    case SC_T_FROZEN:
        sc_dec_frozen(aTHX_ d, into, tag_off, track);
        break;
    case SC_T_REFP: {
        sc_slot *s;
        if (track) sc_dec_croak(aTHX_ d, "tracked reference tag");
        s = sc_dec_lookup(aTHX_ d, sc_dec_varint(aTHX_ d));
        if (s->isref) {
            sv_setsv(into, s->sv);                /* a new RV to the same referent */
        }
        else {
            SV *r = newRV_inc(s->sv);             /* a reference TO that scalar */
            sv_setsv(into, r);
            SvREFCNT_dec(r);
        }
        break;
    }
    case SC_T_ALIAS: {
        sc_slot *s;
        if (track) sc_dec_croak(aTHX_ d, "tracked alias tag");
        s = sc_dec_lookup(aTHX_ d, sc_dec_varint(aTHX_ d));
        if (s->isref) {
            /* the slot IS the referent: rule 8, a scalar only */
            shared = SvRV(s->sv);
            if (!sc_slot_safe(aTHX_ shared))
                sc_dec_croak(aTHX_ d, "alias of a container");
        }
        else {
            shared = s->sv;
        }
        break;
    }
    case SC_T_TIED_SCALAR: {
        /* `into` is attached and undef; the magic makes it the tie */
        SV *obj = sc_dec_tie_obj(aTHX_ d);
        sv_magic(into, obj, PERL_MAGIC_tiedscalar, NULL, 0);
        break;
    }
    case SC_T_GLOB:
        /* a glob in a slot: `$x = *STDOUT`, which sv_setsv reproduces */
        sv_setsv(into, (SV *)sc_dec_glob_named(aTHX_ d));
        break;
    case SC_T_FD_GLOB: {
        GV *gv = sc_dec_fd_glob(aTHX_ d);
        sv_setsv(into, (SV *)gv);
        SvREFCNT_dec((SV *)gv);
        break;
    }
    case SC_T_ARRAY:
    case SC_T_HASH:
    case SC_T_TIED_ARRAY:
    case SC_T_TIED_HASH:
        sc_dec_croak(aTHX_ d, "container without a reference");
        break; /* # uncoverable statement note:after a croak */
    case SC_T_REGEXP:
    case SC_T_CODE_NAME:
    case SC_T_CODE_SRC:
    case SC_T_FD_IO:
    case SC_T_FORMAT:
        sc_dec_croak(aTHX_ d, "referent without a reference");
        break; /* # uncoverable statement note:after a croak */
    default:
        sc_dec_croak(aTHX_ d, "unknown tag");
    }

    d->depth--;
    return shared;
}

/* An owned SV. */
static SV *sc_decode(pTHX_ const char *bytes, STRLEN len) {
    sc_dec d;
    SV *root, *shared;

    memset(&d, 0, sizeof d);
    d.base = d.p = (const unsigned char *)bytes;
    d.end  = d.base + len;

    SC_NEED(&d, SC_HDR_LEN);                                    /* rule 11 */
    if (d.p[0] != SC_MAGIC)   sc_dec_croak(aTHX_ &d, "not a Struct::Codec stream");
    if (d.p[1] != SC_VERSION) sc_dec_croak(aTHX_ &d, "unknown format version");
    if (d.p[2] != SC_FLOAT)   sc_dec_croak(aTHX_ &d, "unknown float encoding");
    d.p += SC_HDR_LEN;

    root = sv_newmortal();                 /* the mortal root: a croak frees it all */
    shared = sc_dec_value(aTHX_ &d, root);
    /*
     # uncoverable branch true
     # uncoverable condition left */
    if (shared) sc_dec_croak(aTHX_ &d, "alias at the root"); /* the lookup refuses it first */
    if (d.p != d.end) sc_dec_croak(aTHX_ &d, "trailing bytes"); /* rule 9 */

    return SvREFCNT_inc_simple_NN(root);
}

#endif /* SC_CODEC_H */
