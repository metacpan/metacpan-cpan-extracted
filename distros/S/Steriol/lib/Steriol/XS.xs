/* SPDX-License-Identifier: MIT */
/*
 * XS.xs - the C backend of Steriol's encoder and decoder.
 *
 * Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License.
 *
 * Written from the Steriol specification (Steriol::Spec) and the pure-Perl
 * reference implementation (Steriol::Encoder::PP, Steriol::Decoder::PP).
 *
 * The C code does every document of the Perl and rud1 pages itself, in
 * one pass, errors included: a message is made here, with the path or
 * the byte offset the reference code gives, and raised through
 * Carp::croak. Nothing is done twice, so FREEZE, THAW and DESTROY run as
 * often as the data asks. The rare values whose rules are long (big
 * integers, rationals, exact numbers, states, regexp and v-string
 * checks, binary128) are made by small pure functions of the reference
 * code, called from here. A third-party plugin page is the reference
 * code's: that is decided from the page byte, before anything runs.
 *
 * Only the interpreter thread touches Perl values. Worker threads (see
 * steriol_core.h) only check the UTF-8 of large strings when decoding.
 */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <float.h>
#include "steriol_core.h"

/* ------------------------------------------------------------------ */
/* Tags                                                               */
/* ------------------------------------------------------------------ */

#define T_VARINT        0x20
#define T_ZIGZAG        0x21
#define T_FLOAT         0x22
#define T_DOUBLE        0x23
#define T_LONG_DOUBLE   0x24
#define T_UNDEF         0x25
#define T_BINARY        0x26
#define T_STR_UTF8      0x27
#define T_REFN          0x28
#define T_REFP          0x29
#define T_HASH          0x2a
#define T_ARRAY         0x2b
#define T_OBJECT        0x2c
#define T_OBJECTV       0x2d
#define T_ALIAS         0x2e
#define T_COPY          0x2f
#define T_WEAKEN        0x30
#define T_REGEXP        0x31
#define T_OBJECT_FREEZE 0x32
#define T_OBJECTV_FREEZE 0x33
#define T_NO            0x34
#define T_YES           0x35
#define T_FLOAT_128     0x38
#define T_CANON_UNDEF   0x39
#define T_FALSE         0x3a
#define T_TRUE          0x3b
#define T_NEG_VARINT    0x3c
#define T_EXTEND        0x3e
#define T_PAD           0x3f
#define T_ARRAYREF_0    0x40
#define T_HASHREF_0     0x50
#define T_SHORT_BINARY  0x60
#define T_TRACK         0x80

#define X_DECLARE       0x01
#define X_VSTRING_BIN   0x26
#define X_VSTRING_UTF8  0x27
#define X_UNDEF_DEADLY  0xff

#define R_EXACT         0x2c
#define R_TYPED         0x2d
#define R_STATE         0x30
#define R_PACKED        0x31
#define R_POS_INF       0x32
#define R_NEG_INF       0x33
#define R_RATIONAL      0x36
#define R_SPAN          0x37
#define R_CHUNKED_BIN   0x39
#define R_CHUNKED_STR   0x3a

#define PAGE_PERL       0x00
#define PAGE_RUD1       0x04

static void
stl_nomem(void)
{
    dTHX;
    croak("Steriol: out of memory");
}

/* Per-interpreter state (ithreads): the counters of Steriol::XS->stats,
 * and the keys of the object fields read and written on every call. */
#define MY_CXT_KEY "Steriol::XS::_guts" XS_VERSION
typedef struct {
    IV  enc_handoff, enc_error, dec_handoff, dec_error;
    SV *k_xs, *k_consumed;    /* shared keys: their hashes made once */
    void *dec_spare;          /* a decoder state to reuse (dec_t) */
} my_cxt_t;
START_MY_CXT
#define STAT_INC(f) STMT_START { dMY_CXT; MY_CXT.f++; } STMT_END

/* ------------------------------------------------------------------ */
/* Common                                                             */
/* ------------------------------------------------------------------ */

static int
resolve_threads(pTHX_ SV *t)
{
    if (!t || !SvOK(t)) return stl_ncpu();
    if (SvPOK(t) && SvCUR(t) == 4 && memEQ(SvPVX(t), "auto", 4)) {
        return stl_ncpu();
    }
    {
        IV n = SvIV(t);
        if (n < 1) return 1;
        if (n > STL_MAX_THREADS) n = STL_MAX_THREADS;
        return (int)n;
    }
}

static IV
opt_iv(pTHX_ HV *hv, const char *k, IV dflt)
{
    SV **svp = hv_fetch(hv, k, (I32)strlen(k), 0);
    if (!svp || !SvOK(*svp)) return dflt;
    return SvIV(*svp);
}

static int
opt_true(pTHX_ HV *hv, const char *k)
{
    SV **svp = hv_fetch(hv, k, (I32)strlen(k), 0);
    return svp && SvTRUE(*svp);
}

/* Raises msg through Carp::croak, as the reference code does. */
static void
carp_croak(pTHX_ SV *msg)
{
    dSP;
    PUSHMARK(SP);
    XPUSHs(msg);
    PUTBACK;
    call_pv("Steriol::XS::_croak", G_DISCARD);
    croak_sv(msg);    /* not reached */
}

static void
carp_carp(pTHX_ SV *msg)
{
    dSP;
    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(msg);
    PUTBACK;
    call_pv("Steriol::XS::_carp", G_DISCARD);
    FREETMPS;
    LEAVE;
}

/* Calls a function of the reference code in list context; its first
 * nout results are copied into out[] (owned by the caller; undef where
 * there are fewer). Returns the number of results. */
static int
pp_call(pTHX_ const char *name, SV **args, int nargs, SV **out, int nout)
{
    dSP;
    int n, i;
    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, nargs);
    for (i = 0; i < nargs; i++) PUSHs(args[i]);
    PUTBACK;
    n = call_pv(name, G_LIST);
    SPAGAIN;
    for (i = 0; i < nout; i++) out[i] = i < n ? newSVsv(SP[i - n + 1]) : newSV(0);
    SP -= n;
    PUTBACK;
    FREETMPS;
    LEAVE;
    return n;
}

/* ================================================================== */
/* Encoder                                                            */
/* ================================================================== */

typedef struct {
    U32 magic;
    int page, sort_keys, canonical_refs, no_shared_hashkeys, dedupe, aliased;
    int croak_on_bless, refuse_objects, no_bless, freeze_cb;
    int undef_unknown, stringify_unknown, threads;
    int sereal;     /* format => 'sereal': Sereal 7 documents */
    IV  warn_unknown, maxd;
    UV  chunk;
    STRLEN hint;    /* the size of the last document: the next one's first buffer */
} enc_opt;

#define ENC_MAGIC 0x53e1c0dfU
#define DEC_MAGIC 0x53e1dec1U

typedef struct {
    SV     *sv;
    char   *p;
    STRLEN  len, cap;
} obuf;

/* class facts, cached per stash for one call */
#define CI_DONE     1
#define CI_VALUE    2    /* Math::BigInt (both pages), Math::BigRat (rud1) */
#define CI_FREEZE   4
#define CI_BYTES    8
#define CI_SINT     16
#define CI_EXACT    32
#define CI_TYPED    64
#define CI_STATE    128
#define CI_PACKED   256
#define CI_REGEXP   512  /* the class Regexp itself */

/* the flags of an address in the refs map (field a) */
#define EF_STRONG   1    /* a strong reference to it was written */
#define EF_THAWING  2    /* its FREEZE results are being written */
#define EF_FROZEN   4    /* p: its FREEZE results */
#define EF_ONSTACK  8    /* rud1: being written, below in the tree */

/* a step of the path to the value being written, for messages */
#define F_IDX     1    /* ->[i] */
#define F_HE      2    /* ->{key}, the key of an HE */
#define F_KEY     3    /* ->{key}, bytes (UTF-8 when utf8) */
#define F_KEYSV   4    /* ->{key}, an SV */
#define F_SCALAR  5    /* ->$* */
#define F_FREEZE  6    /* ->FREEZE */
#define F_ARGS    7    /* ->args(i) */
#define F_VALUE   8    /* ->value */
#define F_DATA    9    /* ->data */

typedef struct {
    int         kind, utf8;
    SSize_t     i;
    const void *x;
    STRLEN      n;
} frame;

typedef struct {
    HE         *he;
    SV         *val, *slot;                 /* the value; its slot, when it has one */
    const char *raw;  STRLEN rawlen;        /* the key as Perl gives it: UTF-8 when text */
    const char *up;   STRLEN uplen;         /* the key as UTF-8 */
    int         utf8, mode;
    char       *mem;                        /* owned conversions */
} hkey;

/* the arrays of hash entries in use, so that an error frees them */
typedef struct klist {
    struct klist *next;
    hkey         *ks;
    SSize_t       n;
    SSize_t       cap;    /* room in ks */
} klist;

typedef struct {
    const enc_opt *o;
    obuf      ob;
    STRLEN    base;       /* where the body starts in ob */
    stl_map   refs;       /* address => flags (a), offset of its tag (c), FREEZE results (p) */
    stl_map   cinfo;      /* stash => class facts (a), class offset (c) */
    stl_smap  strs;       /* key and string table: offsets of earlier strings */
    stl_smap  astrs;      /* aliased_dedupe_strings: strings in slots */
    stl_map   heks;       /* a shared hash key (HEK) => offset of its string (c); the HEK, held (p) */
    char     *scratch;    /* for upgrading Latin-1 to UTF-8 */
    STRLEN    scratch_cap;
    frame    *fr;
    SSize_t   nfr, capfr;
    klist    *kl;
    klist    *kfree;      /* popped klists, kept for the next hash */
    AV       *keep;       /* values made here (FREEZE results, copies): alive to the end */
    uint64_t *wkey;       /* weak references whose target had no strong one yet */
    SV      **wpath;
    size_t   *wpos;       /* where their WEAKEN is */
    size_t    nweak, capweak;
} enc_t;

static void
enc_free(pTHX_ enc_t *s)
{
    size_t i;
    while (s->kl) {
        klist *k = s->kl;
        SSize_t j;
        s->kl = k->next;
        for (j = 0; j < k->n; j++) free(k->ks[j].mem);
        free(k->ks);
        free(k);
    }
    while (s->kfree) {
        klist *k = s->kfree;
        s->kfree = k->next;
        free(k->ks);
        free(k);
    }
    stl_map_free(&s->refs);
    stl_map_free(&s->cinfo);
    stl_smap_free(&s->strs);
    stl_smap_free(&s->astrs);
    for (i = 0; i < s->heks.cap; i++)
        if (s->heks.t[i].key && s->heks.t[i].p) unshare_hek((HEK *)s->heks.t[i].p);
    stl_map_free(&s->heks);
    free(s->scratch);
    s->scratch = NULL;
    free(s->fr);
    s->fr = NULL;
    for (i = 0; i < s->nweak; i++) SvREFCNT_dec(s->wpath[i]);
    free(s->wkey);
    free(s->wpath);
    free(s->wpos);
    s->wkey = NULL; s->wpath = NULL; s->wpos = NULL; s->nweak = s->capweak = 0;
    if (s->keep) { SvREFCNT_dec((SV *)s->keep); s->keep = NULL; }
}

static void
enc_free_destructor(pTHX_ void *p)
{
    enc_free(aTHX_ (enc_t *)p);
}

static void
ob_grow(pTHX_ obuf *b, STRLEN n)
{
    STRLEN want = b->len + n + 1;
    STRLEN nc = b->cap * 2;
    if (nc < want) nc = want + 64;
    b->p = SvGROW(b->sv, nc);
    b->cap = SvLEN(b->sv) - 1;
}

#define NEED(s, n) STMT_START { if ((s)->ob.len + (n) > (s)->ob.cap) ob_grow(aTHX_ &(s)->ob, (n)); } STMT_END
#define PUT(s, c)  ((s)->ob.p[(s)->ob.len++] = (char)(c))
#define POS(s)     ((uint64_t)((s)->ob.len - (s)->base + 1))
/* sets the track flag of the tag at offset off */
#define SET_TRACK(s, off) ((s)->ob.p[(s)->base + (STRLEN)(off) - 1] |= (char)T_TRACK)

static void
put_varint(pTHX_ enc_t *s, uint64_t v)
{
    NEED(s, STL_VARINT_MAX);
    s->ob.len = (char *)stl_varint_put((unsigned char *)s->ob.p + s->ob.len, v) - s->ob.p;
}

STL_INLINE void
put_tag_varint(pTHX_ enc_t *s, int tag, uint64_t v)
{
    NEED(s, 1 + STL_VARINT_MAX);
    PUT(s, tag);
    s->ob.len = (char *)stl_varint_put((unsigned char *)s->ob.p + s->ob.len, v) - s->ob.p;
}

static void
put_bytes(pTHX_ enc_t *s, const char *p, STRLEN n)
{
    NEED(s, n);
    memcpy(s->ob.p + s->ob.len, p, n);
    s->ob.len += n;
}

static stl_ent *
map_get(pTHX_ stl_map *m, const void *addr)
{
    stl_ent *e = stl_map_get(m, (uint64_t)PTR2UV(addr));
    if (!e) stl_nomem();
    return e;
}

/* --- the path and the messages -------------------------------------- */

static SSize_t
fr_push(pTHX_ enc_t *s, int kind)
{
    if (s->nfr == s->capfr) {
        SSize_t nc = s->capfr ? s->capfr * 2 : 64;
        frame *nf = (frame *)realloc(s->fr, (size_t)nc * sizeof(frame));
        if (!nf) stl_nomem();
        s->fr = nf;
        s->capfr = nc;
    }
    s->fr[s->nfr].kind = kind;
    return s->nfr++;
}

#define FR_POP(s) ((s)->nfr--)

static void
path_cat(pTHX_ enc_t *s, SV *m)
{
    SSize_t k;
    sv_catpvs(m, "$data");
    for (k = 0; k < s->nfr; k++) {
        frame *f = &s->fr[k];
        switch (f->kind) {
        case F_IDX:    sv_catpvf(m, "->[%" IVdf "]", (IV)f->i); break;
        case F_HE: {
            SV *k2 = newSVhek(HeKEY_hek((HE *)f->x));
            sv_catpvs(m, "->{");
            sv_catsv(m, k2);
            sv_catpvs(m, "}");
            SvREFCNT_dec(k2);
            break;
        }
        case F_KEY:
            sv_catpvs(m, "->{");
            sv_catpvn_flags(m, (const char *)f->x, f->n, f->utf8 ? SV_CATUTF8 : SV_CATBYTES);
            sv_catpvs(m, "}");
            break;
        case F_KEYSV:
            sv_catpvs(m, "->{");
            sv_catsv(m, (SV *)f->x);
            sv_catpvs(m, "}");
            break;
        case F_SCALAR: sv_catpvs(m, "->$*"); break;
        case F_FREEZE: sv_catpvs(m, "->FREEZE"); break;
        case F_ARGS:   sv_catpvf(m, "->args(%" IVdf ")", (IV)f->i); break;
        case F_VALUE:  sv_catpvs(m, "->value"); break;
        case F_DATA:   sv_catpvs(m, "->data"); break;
        }
    }
}

/* "Steriol: MSG at $data->...": a mortal */
static SV *
enc_message(pTHX_ enc_t *s, SV *msg)
{
    SV *m = sv_2mortal(newSVpvs("Steriol: "));
    sv_catsv(m, msg);
    sv_catpvs(m, " at ");
    path_cat(aTHX_ s, m);
    return m;
}

static void
enc_fail(pTHX_ enc_t *s, SV *msg)
{
    STAT_INC(enc_error);
    carp_croak(aTHX_ enc_message(aTHX_ s, msg));
}

#define ENC_FAIL(s, ...) enc_fail(aTHX_ (s), sv_2mortal(newSVpvf(__VA_ARGS__)))
#define ENC_FAILS(s, str) enc_fail(aTHX_ (s), sv_2mortal(newSVpvs(str)))

static void
fail_depth(pTHX_ enc_t *s)
{
    ENC_FAIL(s, "nesting deeper than max_recursion_depth (%" IVdf ")", s->o->maxd);
}

/* the decoder enters one level more at each REFN, ARRAY, HASH, ARRAYREF_n,
 * HASHREF_n, WEAKEN, OBJECT(V) and OBJECT(V)_FREEZE (on the rud1 page at
 * each ARRAY, HASH, ARRAYREF_n, HASHREF_n, EXACT, TYPED and STATE), and
 * refuses a document that goes deeper than max_recursion_depth: the
 * encoders count the same, so what they write the same decoder reads */
#define ENTER_E(s, d) STMT_START { if (STL_UNLIKELY((d) > (s)->o->maxd)) fail_depth(aTHX_ s); } STMT_END

static void
r_fail(pTHX_ enc_t *s, SV *what)
{
    SV *m = sv_2mortal(newSVpvs("the rud1 page has no form for "));
    sv_catsv(m, what);
    enc_fail(aTHX_ s, m);
}

#define R_FAILS(s, str) r_fail(aTHX_ (s), sv_2mortal(newSVpvs(str)))

static SV *
class_name(pTHX_ HV *stash)
{
    return sv_2mortal(newSVhek(HvNAME_HEK(stash)));
}

/* Whether FREEZE methods may run, and so change the data being written:
 * then arrays and hashes are written as they were when entered. */
#define GUARD(s) ((s)->o->freeze_cb && !(s)->o->no_bless)

/* A value made here that must live to the end of the call. */
static SV *
keep(pTHX_ enc_t *s, SV *sv)
{
    if (!s->keep) s->keep = newAV();
    av_push(s->keep, sv);
    return sv;
}

/* The value of v without get magic: v, or a kept copy. */
STL_INLINE SV *
plain_value(pTHX_ enc_t *s, SV *v)
{
    if (STL_UNLIKELY(SvGMAGICAL(v))) return keep(aTHX_ s, newSVsv(v));
    return v;
}

/* --- strings ---------------------------------------------------------- */

/* Latin-1 to UTF-8, into the scratch buffer. */
static const char *
upgrade(pTHX_ enc_t *s, const char *p, STRLEN n, STRLEN *outlen)
{
    STRLEN i, k = 0;
    if (s->scratch_cap < 2 * n + 1) {
        free(s->scratch);
        s->scratch_cap = 2 * n + 64;
        s->scratch = (char *)malloc(s->scratch_cap);
        if (!s->scratch) { s->scratch_cap = 0; stl_nomem(); }
    }
    for (i = 0; i < n; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c < 0x80) s->scratch[k++] = (char)c;
        else {
            s->scratch[k++] = (char)(0xC0 | (c >> 6));
            s->scratch[k++] = (char)(0x80 | (c & 0x3F));
        }
    }
    *outlen = k;
    return s->scratch;
}

static void
check_text(pTHX_ enc_t *s, const char *p, STRLEN n)
{
    /* Perl's UTF-8 is well formed: only its surrogates and code points
     * above U+10FFFF are no UTF-8 */
    if (!stl_perl_utf8_ok((const unsigned char *)p, n))
        ENC_FAILS(s, "a string with a surrogate or a code point above U+10FFFF is not UTF-8");
}

/* n bytes to d, which has room for at least 16: a short string in two
 * overlapping fixed-size moves, not a call to memcpy. */
STL_INLINE void
put_short_or_long(char *d, const char *p, STRLEN n)
{
    if (n >= 16) memcpy(d, p, n);
    else if (n >= 8) { memcpy(d, p, 8); memcpy(d + n - 8, p + n - 8, 8); }
    else if (n >= 4) { memcpy(d, p, 4); memcpy(d + n - 4, p + n - 4, 4); }
    else { if (n) d[0] = p[0]; if (n > 1) d[1] = p[1]; if (n > 2) d[2] = p[2]; }
}

/* A string item: STR_UTF8 for text (checked strictly), else BINARY or
 * SHORT_BINARY_n. */
static void
emit_string(pTHX_ enc_t *s, const char *p, STRLEN n, int utf8)
{
    NEED(s, 1 + STL_VARINT_MAX + (n < 16 ? 16 : n));
    if (utf8) {
        /* copied and checked in one pass (see check_text) */
        unsigned char m;
        PUT(s, T_STR_UTF8);
        s->ob.len = (char *)stl_varint_put((unsigned char *)s->ob.p + s->ob.len, n) - s->ob.p;
        m = stl_max_copy((unsigned char *)s->ob.p + s->ob.len, (const unsigned char *)p, n);
        if (STL_UNLIKELY(!stl_perl_utf8_ok_m((const unsigned char *)p, n, m)))
            ENC_FAILS(s, "a string with a surrogate or a code point above U+10FFFF is not UTF-8");
        s->ob.len += n;
        return;
    }
    else if (n < 32) PUT(s, T_SHORT_BINARY + n);
    else {
        PUT(s, T_BINARY);
        s->ob.len = (char *)stl_varint_put((unsigned char *)s->ob.p + s->ob.len, n) - s->ob.p;
    }
    put_short_or_long(s->ob.p + s->ob.len, p, n);
    s->ob.len += n;
}

/* Whether a string has more than 3 characters. */
STL_INLINE int
over3(const char *p, STRLEN n, int utf8)
{
    if (n <= 3) return 0;
    if (!utf8 || n > 12) return 1;
    return stl_utf8_chars((const unsigned char *)p, n) > 3;
}

/* A string through the string table: a COPY of an equal earlier one, or
 * the string, entered in the table. A string value takes part when it is
 * longer than 3 characters; a hash key always (as Sereal does). */
static uint64_t
emit_shared_string(pTHX_ enc_t *s, const char *p, STRLEN n, int utf8, int key)
{
    int oom = 0;
    stl_sent *e;
    STRLEN at;
    if (!key && !over3(p, n, utf8)) { emit_string(aTHX_ s, p, n, utf8); return 0; }
    e = stl_smap_lookup(&s->strs, (const unsigned char *)s->ob.p, (const unsigned char *)p, n, utf8, 1, &oom);
    if (oom) stl_nomem();
    if (e->off) {
        put_tag_varint(aTHX_ s, T_COPY, e->off);
        return e->off;
    }
    at = s->ob.len;
    emit_string(aTHX_ s, p, n, utf8);
    e->off = at - s->base + 1;
    e->pos = s->ob.len - n;
    return e->off;
}

/* A string value on the rud1 page (p: UTF-8 when text): in chunks above
 * chunk_size, else through the string table under dedupe_strings. */
static void
r_value_string(pTHX_ enc_t *s, const char *p, STRLEN n, int text)
{
    UV cs = s->o->chunk;
    if (cs && n > cs) {
        STRLEN at = 0, count = 0;
        if (text) check_text(aTHX_ s, p, n);
        while (at < n) {
            STRLEN k = n - at > cs ? cs : n - at;
            if (text && at + k < n) while ((p[at + k] & 0xC0) == 0x80) k--;
            at += k;
            count++;
        }
        put_tag_varint(aTHX_ s, text ? R_CHUNKED_STR : R_CHUNKED_BIN, count);
        at = 0;
        while (at < n) {
            STRLEN k = n - at > cs ? cs : n - at;
            if (text && at + k < n) while ((p[at + k] & 0xC0) == 0x80) k--;
            put_tag_varint(aTHX_ s, text ? T_STR_UTF8 : T_BINARY, k);
            put_bytes(aTHX_ s, p + at, k);
            at += k;
        }
        return;
    }
    if (s->o->dedupe || s->o->aliased) emit_shared_string(aTHX_ s, p, n, text, 0);
    else emit_string(aTHX_ s, p, n, text);
}

/* --- numbers --------------------------------------------------------- */

/* An integer at d, which has room for 1 + STL_VARINT_MAX bytes; returns
 * the end. */
STL_INLINE unsigned char *
put_int(unsigned char *d, IV iv, UV uv, int is_uv)
{
    if (is_uv || iv >= 0) {
        UV u = is_uv ? uv : (UV)iv;
        if (u < 16) *d++ = (unsigned char)u;
        else { *d++ = T_VARINT; d = stl_varint_put(d, u); }
    }
    else if (iv >= -16) *d++ = (unsigned char)(32 + iv);
    else { *d++ = T_NEG_VARINT; d = stl_varint_put(d, (UV)0 - (UV)iv); }
    return d;
}

STL_INLINE void
emit_int(pTHX_ enc_t *s, IV iv, UV uv, int is_uv)
{
    NEED(s, 1 + STL_VARINT_MAX);
    s->ob.len = (char *)put_int((unsigned char *)s->ob.p + s->ob.len, iv, uv, is_uv) - s->ob.p;
}

STL_INLINE void
emit_sv_int(pTHX_ enc_t *s, SV *v)
{
    emit_int(aTHX_ s, SvIVX(v), SvUVX(v), SvIsUV(v) ? 1 : 0);
}

/* A double: FLOAT when it is a float exactly (bit for bit, through a
 * float and back), else DOUBLE. Little endian either way. */
static void
emit_double(pTHX_ enc_t *s, NV nv)
{
    double d = (double)nv;
    unsigned char b[8] = { 0 };
    unsigned char *o;
    NEED(s, 9);
    o = (unsigned char *)s->ob.p + s->ob.len;
    if (d != d || (d >= -FLT_MAX && d <= FLT_MAX) || d == (double)NV_INF || d == -(double)NV_INF) {
        float f = (float)d;
        double back = (double)f;
        if (memcmp(&back, &d, 8) == 0) {
            memcpy(b, &f, 4);
#if BYTEORDER == 0x4321 || BYTEORDER == 0x87654321
            { unsigned char t = b[0]; b[0] = b[3]; b[3] = t; t = b[1]; b[1] = b[2]; b[2] = t; }
#endif
            /* 8 bytes copied (room for 9 is there), 5 kept: one fixed copy
             * for both kinds, which the compiler keeps inline */
            o[0] = T_FLOAT;
            memcpy(o + 1, b, 8);
            s->ob.len += 5;
            return;
        }
    }
    memcpy(b, &d, 8);
#if BYTEORDER == 0x4321 || BYTEORDER == 0x87654321
    { int i; for (i = 0; i < 4; i++) { unsigned char t = b[i]; b[i] = b[7 - i]; b[7 - i] = t; } }
#endif
    o[0] = T_DOUBLE;
    memcpy(o + 1, b, 8);
    s->ob.len += 9;
}

/* A Math::BigInt (or on the rud1 page a Math::BigRat) value: its item, as
 * the reference code makes it. */
static void
emit_big(pTHX_ enc_t *s, SV *v)
{
    SV *args[2], *out[1];
    args[0] = v;
    args[1] = s->o->page == PAGE_RUD1 ? &PL_sv_yes : &PL_sv_no;
    pp_call(aTHX_ "Steriol::Encoder::PP::_big_item", args, 2, out, 1);
    sv_2mortal(out[0]);
    if (!SvOK(out[0])) R_FAILS(s, "NaN");
    {
        STRLEN n;
        const char *p = SvPV(out[0], n);
        put_bytes(aTHX_ s, p, n);
    }
}

/* --- classes ----------------------------------------------------------- */

static U32
class_info(pTHX_ enc_t *s, SV *rv, HV *stash, stl_ent **ent)
{
    stl_ent *e = map_get(aTHX_ &s->cinfo, stash);
    *ent = e;
    if (!(e->a & CI_DONE)) {
        U32 f = CI_DONE;
        int rud1 = s->o->page == PAGE_RUD1;
        const char *name = HvNAME(stash);
        if (!s->o->sereal    /* Sereal: objects like any other */
            && ((sv_derived_from_pvn(rv, "Math::BigInt", 12, 0) && !sv_derived_from_pvn(rv, "Math::BigFloat", 14, 0))
                || (rud1 && sv_derived_from_pvn(rv, "Math::BigRat", 12, 0))))
            f |= CI_VALUE;
        if (gv_fetchmeth_pvn(stash, "FREEZE", 6, -1, 0)) f |= CI_FREEZE;
        if (name) {
            if (strEQ(name, "Steriol::Bytes")) f |= CI_BYTES;
            else if (strEQ(name, "Steriol::Sint")) f |= CI_SINT;
            else if (strEQ(name, "Steriol::Exact")) f |= CI_EXACT;
            else if (strEQ(name, "Steriol::Typed")) f |= CI_TYPED;
            else if (strEQ(name, "Steriol::State")) f |= CI_STATE;
            else if (strEQ(name, "Steriol::Packed")) f |= CI_PACKED;
            else if (strEQ(name, "Regexp")) f |= CI_REGEXP;
        }
        e->a = f;
    }
    return e->a;
}

/* Whether an address may be met more than once: anything held by more
 * than one reference, or weakly referred to. */
STL_INLINE int
may_repeat(pTHX_ SV *sv)
{
    if (SvREFCNT(sv) > 1) return 1;
#ifdef HvHasAUX
    /* what sv_get_backrefs looks at, without the call */
    if (SvTYPE(sv) == SVt_PVHV) return HvHasAUX(sv) && HvAUX((HV *)sv)->xhv_backreferences;
#endif
    return (SvMAGICAL(sv) || SvTYPE(sv) == SVt_PVHV) && sv_get_backrefs(sv) != NULL;
}

STL_INLINE int
is_tied(SV *sv)
{
    return SvRMAGICAL(sv) && mg_find(sv, PERL_MAGIC_tied);
}

/* The kind of referent: 1 array, 2 hash, 3 scalar (SCALAR, REF, VSTRING),
 * 0 anything else. */
static int
ref_kind(pTHX_ SV *rv)
{
    svtype t = SvTYPE(rv);
    if (t == SVt_PVAV) return 1;
    if (t == SVt_PVHV) return 2;
    if (t <= SVt_PVMG && t != SVt_INVLIST) return 3;
    if (t == SVt_PVLV) {
        const char *n = sv_reftype(rv, 0);
        if (strEQ(n, "SCALAR") || strEQ(n, "REF")) return 3;
    }
    return 0;
}

/* --- hash entries ------------------------------------------------------ */

/* memcmp, without the call for short keys */
STL_INLINE int
key_bytes_cmp(const char *a, const char *b, STRLEN n)
{
    STRLEN i;
    if (n > 16) return memcmp(a, b, n);
    for (i = 0; i < n; i++)
        if (a[i] != b[i]) return (unsigned char)a[i] < (unsigned char)b[i] ? -1 : 1;
    return 0;
}

STL_INLINE int
hkey_cmp(const void *pa, const void *pb)
{
    const hkey *a = (const hkey *)pa, *b = (const hkey *)pb;
    int c;
    if (a->mode == 1) {
        if (a->rawlen != b->rawlen) return a->rawlen < b->rawlen ? -1 : 1;
        c = key_bytes_cmp(a->raw, b->raw, a->rawlen);
        if (c) return c;
        return a->utf8 - b->utf8;
    }
    {
        STRLEN n = a->uplen < b->uplen ? a->uplen : b->uplen;
        c = key_bytes_cmp(a->up, b->up, n);
        if (!c) c = a->uplen < b->uplen ? -1 : a->uplen > b->uplen ? 1 : 0;
        return a->mode == 3 ? -c : c;
    }
}

/* Fills k with a key: p, n as Perl holds it (utf8: UTF-8; wasutf8: a
 * text key Perl stored as Latin-1). */
static void
hkey_set(hkey *k, const char *p, STRLEN n, int utf8, int wasutf8, int mode)
{
    STRLEN i, m = 0;
    k->mode = mode;
    k->mem = NULL;
    if (utf8) {
        k->utf8 = 1;
        k->raw = k->up = p; k->rawlen = k->uplen = n;
        return;
    }
    k->utf8 = wasutf8;
    if (!wasutf8 && mode < 2) {
        /* bytes, and an order by them: no UTF-8 form is needed */
        k->raw = k->up = p; k->rawlen = k->uplen = n;
        return;
    }
    for (i = 0; i < n; i++) m += ((unsigned char)p[i] >= 0x80);
    if (!m) {
        k->raw = k->up = p; k->rawlen = k->uplen = n;
        return;
    }
    k->mem = (char *)malloc(n + m + 1);
    if (!k->mem) { dTHX; stl_nomem(); }
    {
        STRLEN j = 0;
        for (i = 0; i < n; i++) {
            unsigned char c = (unsigned char)p[i];
            if (c < 0x80) k->mem[j++] = (char)c;
            else { k->mem[j++] = (char)(0xC0 | (c >> 6)); k->mem[j++] = (char)(0x80 | (c & 0x3F)); }
        }
        k->up = k->mem; k->uplen = j;
    }
    if (k->utf8) { k->raw = k->up; k->rawlen = k->uplen; }
    else { k->raw = p; k->rawlen = n; }
}

static hkey *
klist_push(pTHX_ enc_t *s, SSize_t n)
{
    klist *k = s->kfree;
    if (k) s->kfree = k->next;
    else {
        k = (klist *)calloc(1, sizeof(klist));
        if (!k) stl_nomem();
    }
    k->n = 0;
    if (k->cap < n || !k->ks) {
        SSize_t c = n > 16 ? n : 16;
        hkey *ks = (hkey *)realloc(k->ks, (size_t)c * sizeof(hkey));
        if (!ks) { k->next = s->kfree; s->kfree = k; stl_nomem(); }
        k->ks = ks;
        k->cap = c;
    }
    k->next = s->kl;
    s->kl = k;
    return k->ks;
}

static void
klist_pop(enc_t *s)
{
    klist *k = s->kl;
    SSize_t j;
    s->kl = k->next;
    for (j = 0; j < k->n; j++) if (k->ks[j].mem) free(k->ks[j].mem);
    k->n = 0;
    k->next = s->kfree;
    s->kfree = k;
}

/* A hash tied to Steriol::Hash::Ordered: its object's inside (keys, values),
 * or NULL. */
static HV *
ordered_inside(pTHX_ HV *hv, AV **keys)
{
    MAGIC *mg = mg_find((SV *)hv, PERL_MAGIC_tied);
    SV *obj = mg ? mg->mg_obj : NULL;
    HV *ohv;
    SV **kp, **vp;
    const char *name;
    if (!obj || !SvROK(obj) || !SvOBJECT(SvRV(obj)) || SvTYPE(SvRV(obj)) != SVt_PVHV
        || SvRMAGICAL(SvRV(obj)))
        return NULL;
    name = HvNAME(SvSTASH(SvRV(obj)));
    if (!name || strNE(name, "Steriol::Hash::Ordered"))
        return NULL;
    ohv = (HV *)SvRV(obj);
    kp = hv_fetchs(ohv, "k", 0);
    vp = hv_fetchs(ohv, "v", 0);
    if (!kp || !vp || !SvROK(*kp) || !SvROK(*vp) || SvTYPE(SvRV(*kp)) != SVt_PVAV
        || SvTYPE(SvRV(*vp)) != SVt_PVHV || SvRMAGICAL(SvRV(*kp)) || SvRMAGICAL(SvRV(*vp)))
        return NULL;
    *keys = (AV *)SvRV(*kp);
    return (HV *)SvRV(*vp);
}

/* A hash's entries in the order of Perl's buckets, as Sereal writes them
 * (and Hash::Util::bucket_array shows them): the order does not depend on
 * PERL_PERTURB_KEYS, and the hash's own iterator, a caller's each(), is
 * left alone. A magical hash such as %ENV, or one with placeholders (a
 * restricted hash with deleted keys), goes through Perl's iterator, as
 * in Sereal; the caller's place in it is kept and put back after (if its
 * entry is gone by then, each() starts afresh, as after keys()). */
#ifdef HvHasAUX
#  define STL_HV_AUX(hv) HvHasAUX(hv)
#else
#  define STL_HV_AUX(hv) SvOOK(hv)
#endif
typedef struct {
    HE   **arr;
    STRLEN max, b;
    HE    *he;
    int    iter, kept, lazy;
    I32    riter;
    HE    *eiter;
#ifdef PERL_HASH_RANDOMIZE_KEYS
    U32    last_rand;
#endif
} hwalk;

static void
hw_start(pTHX_ hwalk *w, HV *hv)
{
    w->iter = SvMAGICAL((SV *)hv) || HvPLACEHOLDERS_get(hv) != 0;
    w->he = NULL;
    w->b = 0;
    if (w->iter) {
        w->kept = STL_HV_AUX(hv) && HvAUX(hv)->xhv_riter != -1;
        if (w->kept) {
            struct xpvhv_aux *a = HvAUX(hv);
            w->riter = a->xhv_riter;
            w->eiter = a->xhv_eiter;
#ifdef PERL_HASH_RANDOMIZE_KEYS
            w->last_rand = a->xhv_last_rand;
#endif
            /* a deleted entry the iterator still holds: keep it from being
             * freed by hv_iterinit; it is the caller's again after */
            w->lazy = w->eiter && HvLAZYDEL(hv);
            if (w->lazy) HvLAZYDEL_off(hv);
        }
        hv_iterinit(hv);
        return;
    }
    w->arr = HvARRAY(hv);
    w->max = w->arr ? HvMAX(hv) : 0;
}

STL_INLINE HE *
hw_step(hwalk *w)
{
    if (w->he) {
        if (HeNEXT(w->he)) return w->he = HeNEXT(w->he);
        w->b++;
    }
    if (w->arr) {
        while (w->b <= w->max) {
            if (w->arr[w->b]) return w->he = w->arr[w->b];
            w->b++;
        }
    }
    w->he = NULL;
    w->arr = NULL;
    return NULL;
}

/* Puts the caller's iterator back, if its entry is still there. */
static void
hw_restore(pTHX_ hwalk *w, HV *hv)
{
    struct xpvhv_aux *a;
    int there = w->lazy || !w->eiter;
    w->kept = 0;
    if (!there) {
        HE **arr = HvARRAY(hv);
        STRLEN b, max = HvMAX(hv);
        for (b = 0; arr && b <= max && !there; b++) {
            HE *e;
            for (e = arr[b]; e; e = HeNEXT(e))
                if (e == w->eiter) { there = 1; break; }
        }
    }
    if (!there || !STL_HV_AUX(hv)) return;
    a = HvAUX(hv);
    a->xhv_riter = w->riter;
    a->xhv_eiter = w->eiter;
#ifdef PERL_HASH_RANDOMIZE_KEYS
    a->xhv_last_rand = w->last_rand;
#endif
    if (w->lazy) HvLAZYDEL_on(hv);
}

STL_INLINE HE *
hw_next(pTHX_ hwalk *w, HV *hv)
{
    HE *he;
    if (w->iter) {
        if (!(he = hv_iternext(hv)) && w->kept) hw_restore(aTHX_ w, hv);
        return he;
    }
    while ((he = hw_step(w)) && STL_UNLIKELY(HeVAL(he) == &PL_sv_placeholder))
        ;
    return he;
}

/* A walk left before its end. */
STL_INLINE void
hw_end(pTHX_ hwalk *w, HV *hv)
{
    if (w->iter && w->kept) hw_restore(aTHX_ w, hv);
}

/* After Perl code may have run (a value written): is the walk's entry
 * still in the hash, unmoved, with as many keys as before? */
STL_INLINE int
hw_intact(pTHX_ hwalk *w, HV *hv, STRLEN total)
{
    HE *e;
    if (w->iter) return 1;    /* Perl's iterator copes */
    if (HvARRAY(hv) != w->arr || HvMAX(hv) != w->max || HvTOTALKEYS(hv) != total) return 0;
    for (e = w->arr[w->b]; e; e = HeNEXT(e))
        if (e == w->he) return 1;
    return 0;
}

/* The entries of a hash that is sorted, tied or ordered, in the order they
 * are written: Steriol::Hash::Ordered in its order, others by mode (0:
 * in bucket order, see hwalk). On the klist; the caller pops it. */
static hkey *
hash_entries(pTHX_ enc_t *s, HV *hv, int mode, SSize_t *count)
{
    hkey *ks;
    SSize_t n = 0, i;
    if (is_tied((SV *)hv)) {
        AV *okeys = NULL;
        HV *vals = ordered_inside(aTHX_ hv, &okeys);
        if (vals) {
            n = AvFILLp(okeys) + 1;
            ks = klist_push(aTHX_ s, n);
            for (i = 0; i < n; i++) {
                SV *k = AvARRAY(okeys)[i];
                HE *he;
                STRLEN kn;
                const char *kp;
                if (!k) k = &PL_sv_undef;
                kp = SvPV(k, kn);
                he = hv_fetch_ent(vals, k, 1, 0);
                hkey_set(&ks[i], kp, kn, SvUTF8(k) ? 1 : 0, 0, 0);
                s->kl->n = i + 1;
                ks[i].he = NULL;
                ks[i].val = ks[i].slot = HeVAL(he);
            }
            *count = n;
            return ks;
        }
        {
            /* a generic tie: the keys, then a copy of each value. The keys
             * come through the tie's iterator, which may keep its place
             * itself (Tie::StdHash does): a caller's each() is put back by
             * replaying it, as in the PP code (_iter_keys): the keys it has
             * still to give are counted, then after the walk the iterator
             * is moved on past the others again */
            AV *kav = (AV *)keep(aTHX_ s, (SV *)newAV());
            HE *he;
            SSize_t left = 0, skip;
            while (hv_iternext(hv)) left++;
            hv_iterinit(hv);
            while ((he = hv_iternext(hv))) av_push(kav, newSVsv(hv_iterkeysv(he)));
            n = AvFILLp(kav) + 1;
            for (skip = n - left; skip > 0 && hv_iternext(hv); skip--)
                ;
            ks = klist_push(aTHX_ s, n);
            for (i = 0; i < n; i++) {
                SV *k = AvARRAY(kav)[i];
                HE *fe = hv_fetch_ent(hv, k, 0, 0);
                STRLEN kn;
                const char *kp = SvPV(k, kn);
                hkey_set(&ks[i], kp, kn, SvUTF8(k) ? 1 : 0, 0, mode);
                s->kl->n = i + 1;
                ks[i].he = NULL;
                ks[i].val = keep(aTHX_ s, newSVsv(fe ? HeVAL(fe) : &PL_sv_undef));
                ks[i].slot = NULL;
            }
        }
    }
    else {
        HE *he;
        int guard = GUARD(s);
        hwalk w;
        n = (SSize_t)HvUSEDKEYS(hv);
        ks = klist_push(aTHX_ s, n);
        hw_start(aTHX_ &w, hv);
        i = 0;
        while ((he = hw_next(aTHX_ &w, hv)) && i < n) {
            const char *kp = HeKEY(he);
            if (guard) kp = SvPVX(keep(aTHX_ s, newSVpvn(kp, HeKLEN(he))));
            hkey_set(&ks[i], kp, HeKLEN(he), HeKUTF8(he) ? 1 : 0, HeKWASUTF8(he) ? 1 : 0, mode);
            s->kl->n = i + 1;
            ks[i].he = guard ? NULL : he;
            ks[i].val = ks[i].slot = HeVAL(he);
            if (guard) keep(aTHX_ s, SvREFCNT_inc_simple_NN(HeVAL(he)));
            i++;
        }
        hw_end(aTHX_ &w, hv);
        n = i;
    }
    if (mode && n > 1) {
        if (n <= 12) {
            /* few keys: an insertion sort, without qsort's calls */
            SSize_t a, b;
            for (a = 1; a < n; a++) {
                hkey t = ks[a];
                for (b = a; b > 0 && hkey_cmp(&ks[b - 1], &t) > 0; b--) ks[b] = ks[b - 1];
                ks[b] = t;
            }
        }
        else qsort(ks, (size_t)n, sizeof(hkey), hkey_cmp);
    }
    *count = n;
    return ks;
}

/* A hash key, through the key table unless no_shared_hashkeys. */
STL_INLINE void
emit_key(pTHX_ enc_t *s, const char *p, STRLEN n, int utf8)
{
    if (s->o->no_shared_hashkeys) emit_string(aTHX_ s, p, n, utf8);
    else emit_shared_string(aTHX_ s, p, n, utf8, 1);
}

/* The key of a hash entry whose keys Perl shares (one HEK for equal keys):
 * a repeated key is found by the HEK's address, without hashing its bytes.
 * The first time goes through the key table, so the bytes are those
 * emit_key writes; the HEK is held to the end, so its address stays its. */
STL_INLINE void
emit_hek(pTHX_ enc_t *s, HEK *hek)
{
    stl_ent *e = stl_map_find(&s->heks, (uint64_t)PTR2UV(hek));
    uint64_t off;
    if (e) {
        put_tag_varint(aTHX_ s, T_COPY, e->c);
        return;
    }
    off = emit_shared_string(aTHX_ s, HEK_KEY(hek), HEK_LEN(hek), HEK_UTF8(hek) ? 1 : 0, 1);
    e = map_get(aTHX_ &s->heks, hek);
    e->c = off;
    e->p = share_hek_hek(hek);
}

/* --- the Perl page ------------------------------------------------------ */

static void emit(pTHX_ enc_t *s, SV *v, SV *slot, IV depth);
static void emit_value(pTHX_ enc_t *s, SV *v, IV depth);
static void emit_av(pTHX_ enc_t *s, AV *av, int longform, uint64_t reg, IV depth);
static void emit_hv(pTHX_ enc_t *s, HV *hv, int longform, uint64_t reg, IV depth);

/* A value that has no form on the Perl page (code, globs, I/O handles and
 * the like): an error, or undef or a string by undef_unknown and
 * stringify_unknown, with a warning by warn_unknown. */
static void
unknown(pTHX_ enc_t *s, SV *v, SV *what)
{
    const enc_opt *o = s->o;
    IV w = o->warn_unknown;
    if (!o->undef_unknown && !o->stringify_unknown) {
        SV *m = sv_2mortal(newSVpvs("cannot encode "));
        sv_catsv(m, what);
        enc_fail(aTHX_ s, m);
    }
    if (w) {
        int quiet = 0;
        if (w < 0 && SvROK(v) && SvOBJECT(SvRV(v))) {
            SV *args[2], *out[1];
            args[0] = v;
            args[1] = sv_2mortal(newSVpvs("\"\""));
            pp_call(aTHX_ "overload::Method", args, 2, out, 1);
            quiet = SvTRUE(out[0]);
            SvREFCNT_dec(out[0]);
        }
        if (!quiet) {
            SV *m = sv_2mortal(newSVpvs("cannot encode "));
            sv_catsv(m, what);
            m = enc_message(aTHX_ s, m);
            sv_catpv(m, o->undef_unknown ? ", written as undef" : ", written as a string");
            carp_carp(aTHX_ m);
        }
    }
    if (o->undef_unknown) { NEED(s, 1); PUT(s, T_UNDEF); return; }
    {
        SV *str = sv_2mortal(newSVpvs(""));
        STRLEN n;
        const char *p;
        sv_copypv(str, v);
        p = SvPV(str, n);
        emit_string(aTHX_ s, p, n, SvUTF8(str) ? 1 : 0);
    }
}

static void
emit_vstring(pTHX_ enc_t *s, SV *v)
{
    MAGIC *mg = mg_find(v, PERL_MAGIC_vstring);
    STRLEN n;
    const char *p = SvPV(v, n);
    int id = stl_has_high((const unsigned char *)p, n) ? X_VSTRING_UTF8 : X_VSTRING_BIN;
    if (!mg) croak("Steriol: internal: a v-string without its spelling");
    NEED(s, 2);
    PUT(s, T_EXTEND);
    PUT(s, id);
    put_varint(aTHX_ s, (uint64_t)mg->mg_len);
    put_bytes(aTHX_ s, mg->mg_ptr, (STRLEN)mg->mg_len);
}

/* Is p, n exactly the decimal text of iv (as Perl writes it: no sign
 * for 0, no leading zeros or plus)? */
static int
iv_text_is(const char *p, STRLEN n, IV iv)
{
    char b[24], *e = b + sizeof b, *d = e;
    UV u = iv < 0 ? (UV)0 - (UV)iv : (UV)iv;
    if (n == 0 || n > 20) return 0;
    do { *--d = (char)('0' + u % 10); u /= 10; } while (u);
    if (iv < 0) *--d = '-';
    return (STRLEN)(e - d) == n && memcmp(d, p, n) == 0;
}

/* Sereal's choice for a string that is also a number (found by testing
 * Sereal::Encoder 7.012 as a black box): 1 the integer, 2 the float, 0 the
 * string. With an integer alone it looks only at the ends of the string,
 * so a dualvar whose faces differ may give its number. */
static int
sereal_numeric(U32 f, const char *p, STRLEN n, SV *v)
{
#define SN_D19(c) ((c) >= '1' && (c) <= '9')
#define SN_D09(c) ((c) >= '0' && (c) <= '9')
    if (f & SVf_IOK) {
        IV iv = SvIVX(v);    /* signed, also for a UV */
        if (f & SVf_NOK) {    /* an integer text only */
            STRLEN i = n && p[0] == '-' ? 1 : 0;
            if (f & SVf_IVisUV) return 0;
            if (n == 1 && p[0] == '0') return 1;
            if (i >= n || !SN_D19(p[i])) return 0;
            for (i++; i < n; i++) if (!SN_D09(p[i])) return 0;
            return 1;
        }
        if (iv == 0) return n == 1 && p[0] == '0';
        if (iv > 0) return n && SN_D19(p[0]) && SN_D09(p[n - 1]);
        return n >= 2 && p[0] == '-' && SN_D19(p[1]) && SN_D09(p[n - 1]);
    }
    if (n >= 9 && SvNVX(v) > 0 && SN_D19(p[n - 1]) && (SN_D19(p[0]) || (p[0] == '0' && p[1] == '.')))
        return 2;
    return 0;
#undef SN_D19
#undef SN_D09
}

static void
emit_scalar(pTHX_ enc_t *s, SV *v)
{
    U32 f;
    if (!SvOK(v)) { NEED(s, 1); PUT(s, T_UNDEF); return; }
    if (SvIsBOOL(v)) { NEED(s, 1); PUT(s, SvTRUE_nomg(v) ? T_YES : T_NO); return; }
    if (isGV_with_GP(v)) { unknown(aTHX_ s, v, sv_2mortal(newSVpvs("a glob"))); return; }
    if (SvVOK(v)) { emit_vstring(aTHX_ s, v); return; }
    f = SvFLAGS(v);
    if ((f & (SVf_IOK | SVf_NOK)) && !(f & SVf_POK)) {
        if (f & SVf_IOK) emit_sv_int(aTHX_ s, v);
        else emit_double(aTHX_ s, SvNVX(v));
        return;
    }
    if (s->o->sereal && (f & SVf_POK) && (f & (SVf_IOK | SVf_NOK))) {
        int k = sereal_numeric(f, SvPVX(v), SvCUR(v), v);
        if (k == 1) { emit_sv_int(aTHX_ s, v); return; }
        if (k == 2) { emit_double(aTHX_ s, SvNVX(v)); return; }
    }
    /* both a string and a number, as Sereal writes it: the integer when
     * the string is exactly its decimal text, else the string */
    if ((f & (SVf_IOK | SVf_POK | SVf_IVisUV)) == (SVf_IOK | SVf_POK)
        && iv_text_is(SvPVX(v), SvCUR(v), SvIVX(v))) {
        emit_sv_int(aTHX_ s, v);
        return;
    }
    {
        STRLEN n;
        const char *p = (f & SVf_POK) ? (n = SvCUR(v), SvPVX(v)) : SvPV_nomg(v, n);
        if (s->o->dedupe || s->o->aliased) emit_shared_string(aTHX_ s, p, n, SvUTF8(v) ? 1 : 0, 0);
        else emit_string(aTHX_ s, p, n, SvUTF8(v) ? 1 : 0);
    }
}

static void
emit_class(pTHX_ enc_t *s, stl_ent *ce, HV *stash, int tag, int vtag)
{
    if (ce->c) {
        put_tag_varint(aTHX_ s, vtag, ce->c);
        return;
    }
    NEED(s, 1);
    PUT(s, tag);
    ce->c = POS(s);
    emit_string(aTHX_ s, HvNAME(stash), HvNAMELEN(stash), HvNAMEUTF8(stash) ? 1 : 0);
}

static void
emit_regexp(pTHX_ enc_t *s, SV *v)
{
    SV *out[2];
    STRLEN n;
    const char *p;
    pp_call(aTHX_ "re::regexp_pattern", &v, 1, out, 2);
    sv_2mortal(out[0]);
    sv_2mortal(out[1]);
    NEED(s, 1);
    PUT(s, T_REGEXP);
    p = SvPV(out[0], n);
    emit_string(aTHX_ s, p, n, SvUTF8(out[0]) ? 1 : 0);
    p = SvPV(out[1], n);
    emit_string(aTHX_ s, p, n, SvUTF8(out[1]) ? 1 : 0);
}

/* FREEZE's results, as an array kept to the end. */
static AV *
call_freeze(pTHX_ enc_t *s, SV *v)
{
    dSP;
    int n, i;
    AV *av = newAV();
    keep(aTHX_ s, newRV_noinc((SV *)av));
    ENTER;
    SAVETMPS;
    PUSHMARK(SP);
    EXTEND(SP, 2);
    PUSHs(v);
    if (s->o->sereal) mPUSHp("Sereal", 6);
    else mPUSHp("Steriol", 7);
    PUTBACK;
    n = call_method("FREEZE", G_LIST);
    SPAGAIN;
    if (n) av_extend(av, n - 1);
    for (i = 0; i < n; i++) av_store(av, i, newSVsv(SP[i - n + 1]));
    SP -= n;
    PUTBACK;
    FREETMPS;
    LEAVE;
    return av;
}

/* A weak reference whose target has no strong reference (yet): checked
 * when the body is done. */
static void
weak_pending(pTHX_ enc_t *s, SV *rv)
{
    if (s->nweak == s->capweak) {
        size_t nc = s->capweak ? s->capweak * 2 : 16;
        uint64_t *nk = (uint64_t *)realloc(s->wkey, nc * sizeof(uint64_t));
        SV **np;
        if (!nk) stl_nomem();
        s->wkey = nk;
        np = (SV **)realloc(s->wpath, nc * sizeof(SV *));
        if (!np) stl_nomem();
        s->wpath = np;
        {
            size_t *pp = (size_t *)realloc(s->wpos, nc * sizeof(size_t));
            if (!pp) stl_nomem();
            s->wpos = pp;
        }
        s->capweak = nc;
    }
    s->wkey[s->nweak] = (uint64_t)PTR2UV(rv);
    s->wpos[s->nweak] = s->ob.len - 1;    /* just written */
    {
        SV *m = enc_message(aTHX_ s, sv_2mortal(newSVpvs(
            "a weak reference to data that nothing in the data holds strongly: it would decode as undef")));
        s->wpath[s->nweak] = SvREFCNT_inc_simple_NN(m);
    }
    s->nweak++;
}

static void
weak_check(pTHX_ enc_t *s)
{
    size_t i;
    if (s->o->sereal) {
        /* Sereal: the last weak reference to what nothing holds strongly
         * becomes strong (its WEAKEN a PAD), so that it survives */
        for (i = s->nweak; i-- > 0;) {
            stl_ent *e = stl_map_find(&s->refs, s->wkey[i]);
            if (e && (e->a & EF_STRONG)) continue;
            s->ob.p[s->wpos[i]] = T_PAD;
            if (e) e->a |= EF_STRONG;
        }
        return;
    }
    for (i = 0; i < s->nweak; i++) {
        stl_ent *e = stl_map_find(&s->refs, s->wkey[i]);
        if (!e || !(e->a & EF_STRONG)) {
            STAT_INC(enc_error);
            carp_croak(aTHX_ sv_2mortal(newSVsv(s->wpath[i])));
        }
    }
}

/* An integer without magic that only its slot holds (el may be NULL) */
#define PLAIN_INT(el) ((el) && (SvFLAGS(el) & (SVf_IOK | SVf_POK | SVf_ROK | SVs_GMG | SVs_SMG | SVs_RMG)) == SVf_IOK \
                       && SvREFCNT(el) == 1)

/* The entries of a hash of fewer than 16 keys in sort_keys 1 order (the
 * length of the key's bytes, then the bytes, then bytes before text), as
 * hash_entries gives them, without its key records; -1 when a key needs
 * them (a text key Perl stored as Latin-1). */
static SSize_t
few_sorted(pTHX_ HV *hv, SSize_t n, HE **few)
{
    hwalk w;
    HE *he;
    SSize_t m = 0, a, b;
    hw_start(aTHX_ &w, hv);
    while ((he = hw_next(aTHX_ &w, hv))) {
        if (m == n || HeKWASUTF8(he)) { hw_end(aTHX_ &w, hv); return -1; }
        few[m++] = he;
    }
    if (m != n) return -1;
    for (a = 1; a < n; a++) {
        HE *t = few[a];
        I32 tl = HeKLEN(t);
        for (b = a; b > 0; b--) {
            HE *p = few[b - 1];
            I32 pl = HeKLEN(p);
            int c = pl != tl ? (pl < tl ? -1 : 1) : key_bytes_cmp(HeKEY(p), HeKEY(t), (STRLEN)tl);
            if (!c) c = (HeKUTF8(p) ? 1 : 0) - (HeKUTF8(t) ? 1 : 0);
            if (c <= 0) break;
            few[b] = p;
        }
        few[b] = t;
    }
    return n;
}

/* A value in a slot that only this slot holds, without magic: a plain
 * integer, double or string, written at once (what emit would write, by a
 * shorter way). 0 for anything else. */
STL_INLINE int
emit_plain(pTHX_ enc_t *s, SV *v)
{
    U32 f = SvFLAGS(v);
    if ((f & (SVf_IOK | SVf_POK | SVf_ROK | SVs_GMG | SVs_SMG | SVs_RMG)) == SVf_IOK) {
        if (SvREFCNT(v) != 1) return 0;
        emit_sv_int(aTHX_ s, v);
        return 1;
    }
    if (SvREFCNT(v) != 1 || SvTYPE(v) > SVt_PVMG) return 0;
    switch (f & (SVf_IOK | SVf_NOK | SVf_POK | SVf_ROK | SVs_GMG | SVs_SMG | SVs_RMG)) {
    case SVf_NOK:
        emit_double(aTHX_ s, SvNVX(v));
        return 1;
    case SVf_POK:
        if (s->o->dedupe || s->o->aliased) return 0;
        emit_string(aTHX_ s, SvPVX(v), SvCUR(v), SvUTF8(v) ? 1 : 0);
        return 1;
    }
    return 0;
}

/* A reference in a slot that only this slot holds, without magic, to an
 * array or hash that only it holds, not an object, without magic: the
 * array or hash written at once (what emit would write, by a shorter way).
 * 0 for anything else. */
STL_INLINE int
emit_plain_ref(pTHX_ enc_t *s, SV *v, IV depth)
{
    SV *rv;
    if ((SvFLAGS(v) & (SVf_ROK | SVs_GMG | SVs_SMG | SVs_RMG)) != SVf_ROK || SvREFCNT(v) != 1 || SvWEAKREF(v))
        return 0;
    rv = SvRV(v);
    if (SvOBJECT(rv) || SvMAGICAL(rv)) return 0;
    if (may_repeat(aTHX_ rv)) {
        /* met before: a REFP to it, as emit_value writes it */
        stl_ent *e;
        if ((SvTYPE(rv) != SVt_PVAV && SvTYPE(rv) != SVt_PVHV)
            || !(e = stl_map_find(&s->refs, (uint64_t)PTR2UV(rv))) || !e->c || (e->a & EF_THAWING))
            return 0;
        e->a |= EF_STRONG;
        put_tag_varint(aTHX_ s, T_REFP, e->c);
        SET_TRACK(s, e->c);
        return 1;
    }
    if (SvTYPE(rv) == SVt_PVAV) emit_av(aTHX_ s, (AV *)rv, s->o->canonical_refs, 0, depth);
    else if (SvTYPE(rv) == SVt_PVHV) emit_hv(aTHX_ s, (HV *)rv, s->o->canonical_refs, 0, depth);
    else return 0;
    return 1;
}

/* The elements of an array, at depth: the decoder's depth inside the array
 * (see emit_value). */
static void
emit_elements(pTHX_ enc_t *s, AV *av, SSize_t n, int tied, IV depth)
{
    SSize_t i, f = fr_push(aTHX_ s, F_IDX);
    for (i = 0; i < n; i++) {
        SV *el;
        if (!tied && PLAIN_INT(AvARRAY(av)[i])) {
            /* a run of plain integers, the most common elements, written
             * at a local pointer: no error can come of them, so the path
             * need not know where they are */
            do {
                SSize_t stop = n - i > 256 ? i + 256 : n;
                SV **arr = AvARRAY(av);
                unsigned char *d;
                NEED(s, (STRLEN)(stop - i) * (1 + STL_VARINT_MAX));
                d = (unsigned char *)s->ob.p + s->ob.len;
                for (; i < stop && PLAIN_INT(el = arr[i]); i++)
                    d = put_int(d, SvIVX(el), SvUVX(el), SvIsUV(el) ? 1 : 0);
                s->ob.len = (char *)d - s->ob.p;
            } while (i < n && PLAIN_INT(AvARRAY(av)[i]));
            if (i == n) break;
        }
        s->fr[f].i = i;
        if (tied) {
            SV **svp = av_fetch(av, i, 0);
            el = keep(aTHX_ s, newSVsv(svp ? *svp : &PL_sv_undef));
            emit(aTHX_ s, el, NULL, depth);
            continue;
        }
        el = AvARRAY(av)[i];
        if (!el) { NEED(s, 1); PUT(s, T_UNDEF); continue; }
        if (emit_plain(aTHX_ s, el)) continue;
        if (emit_plain_ref(aTHX_ s, el, depth)) continue;
        emit(aTHX_ s, el, el, depth);
    }
    FR_POP(s);
}

static void
emit_av(pTHX_ enc_t *s, AV *av, int longform, uint64_t reg, IV depth)
{
    int tied = is_tied((SV *)av);
    SSize_t n = tied ? av_len(av) + 1 : AvFILLp(av) + 1;
    if (!tied && n && GUARD(s)) {
        /* FREEZE methods may change the data: the elements as they are now */
        AV *snap = (AV *)keep(aTHX_ s, (SV *)newAV());
        SSize_t i;
        av_extend(snap, n - 1);
        for (i = 0; i < n; i++) {
            SV *el = AvARRAY(av)[i];
            AvARRAY(snap)[i] = el ? SvREFCNT_inc_simple_NN(el) : NULL;
        }
        AvFILLp(snap) = n - 1;
        av = snap;
    }
    /* the decoder enters ARRAYREF_n once, REFN and ARRAY twice */
    if (!longform && n < 16) {
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, T_ARRAYREF_0 + n);
        depth += 1;
    }
    else {
        ENTER_E(s, depth + 2);
        NEED(s, 1);
        PUT(s, T_REFN);
        if (reg) map_get(aTHX_ &s->refs, INT2PTR(void *, reg))->c = POS(s);
        put_tag_varint(aTHX_ s, T_ARRAY, n);
        depth += 2;
    }
    emit_elements(aTHX_ s, av, n, tied, depth);
}

static void
emit_hv(pTHX_ enc_t *s, HV *hv, int longform, uint64_t reg, IV depth)
{
    int tied = is_tied((SV *)hv);
    SSize_t n, i, f;
    hkey *ks = NULL;
    HE *few[16];
    SSize_t nfew = -1;
    if (tied || s->o->sort_keys || GUARD(s)) {
        if (!tied && !GUARD(s) && s->o->sort_keys == 1 && !SvMAGICAL((SV *)hv)
            && (n = (SSize_t)HvUSEDKEYS(hv)) < 16)
            nfew = few_sorted(aTHX_ hv, n, few);
        if (nfew < 0) ks = hash_entries(aTHX_ s, hv, s->o->sort_keys, &n);
    }
    else n = (SSize_t)HvUSEDKEYS(hv);
    if (!longform && n < 16) {
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, T_HASHREF_0 + n);
        depth += 1;
    }
    else {
        ENTER_E(s, depth + 2);
        NEED(s, 1);
        PUT(s, T_REFN);
        if (reg) map_get(aTHX_ &s->refs, INT2PTR(void *, reg))->c = POS(s);
        put_tag_varint(aTHX_ s, T_HASH, n);
        depth += 2;
    }
    if (nfew >= 0) {
        int shared = HvSHAREKEYS(hv) && !s->o->no_shared_hashkeys;
        HE **arr0 = HvARRAY(hv);
        STRLEN total = HvTOTALKEYS(hv);
        f = fr_push(aTHX_ s, F_KEY);
        for (i = 0; i < nfew; i++) {
            HE *he = few[i];
            SV *val = HeVAL(he);
            s->fr[f].x = HeKEY(he); s->fr[f].n = HeKLEN(he); s->fr[f].utf8 = HeKUTF8(he) ? 1 : 0;
            if (shared) emit_hek(aTHX_ s, HeKEY_hek(he));
            else emit_key(aTHX_ s, HeKEY(he), HeKLEN(he), HeKUTF8(he) ? 1 : 0);
            if (emit_plain(aTHX_ s, val)) continue;
            if (!emit_plain_ref(aTHX_ s, val, depth)) emit(aTHX_ s, val, val, depth);
            /* the value may have run Perl code (magic, overloading) */
            if (STL_UNLIKELY(HvARRAY(hv) != arr0 || HvTOTALKEYS(hv) != total))
                ENC_FAILS(s, "a hash changed while it was written");
        }
        FR_POP(s);
        return;
    }
    if (ks) {
        int shared = !tied && HvSHAREKEYS(hv) && !s->o->no_shared_hashkeys;
        HE **arr0 = tied ? NULL : HvARRAY(hv);
        STRLEN total = tied ? 0 : HvTOTALKEYS(hv);
        f = fr_push(aTHX_ s, F_KEY);
        for (i = 0; i < n; i++) {
            hkey *k = &ks[i];
            s->fr[f].x = k->raw; s->fr[f].n = k->rawlen; s->fr[f].utf8 = k->utf8;
            if (k->he && shared && !HeKWASUTF8(k->he)) emit_hek(aTHX_ s, HeKEY_hek(k->he));
            else emit_key(aTHX_ s, k->raw, k->rawlen, k->utf8);
            if (k->he && k->val == k->slot && emit_plain(aTHX_ s, k->val)) continue;
            if (!(k->he && k->val == k->slot && emit_plain_ref(aTHX_ s, k->val, depth)))
                emit(aTHX_ s, k->val, k->slot, depth);
            /* entries held without a count (he): the value may have run Perl
             * code (magic, overloading) that changed the hash under them */
            if (STL_UNLIKELY(k->he && (HvARRAY(hv) != arr0 || HvTOTALKEYS(hv) != total)))
                ENC_FAILS(s, "a hash changed while it was written");
        }
        FR_POP(s);
        klist_pop(s);
        return;
    }
    {
        HE *he;
        hwalk w;
        SSize_t done = 0;
        STRLEN total = HvTOTALKEYS(hv);
        int shared = HvSHAREKEYS(hv) && !s->o->no_shared_hashkeys;
        f = fr_push(aTHX_ s, F_HE);
        hw_start(aTHX_ &w, hv);
        while ((he = hw_next(aTHX_ &w, hv))) {
            done++;
            SV *val = HeVAL(he);
            s->fr[f].x = he;
            if (STL_UNLIKELY(HeKWASUTF8(he))) {
                /* Latin-1 stored, text to Perl: written as UTF-8 */
                hkey *k = klist_push(aTHX_ s, 1);
                hkey_set(k, HeKEY(he), HeKLEN(he), 0, 1, 0);
                s->kl->n = 1;
                emit_key(aTHX_ s, k->raw, k->rawlen, 1);
                klist_pop(s);
            }
            else if (shared) emit_hek(aTHX_ s, HeKEY_hek(he));
            else emit_key(aTHX_ s, HeKEY(he), HeKLEN(he), HeKUTF8(he) ? 1 : 0);
            if (emit_plain(aTHX_ s, val)) continue;
            if (!emit_plain_ref(aTHX_ s, val, depth)) emit(aTHX_ s, val, val, depth);
            /* the value may have run Perl code (magic, overloading) */
            if (STL_UNLIKELY(!hw_intact(aTHX_ &w, hv, total)))
                ENC_FAILS(s, "a hash changed while it was written");
        }
        FR_POP(s);
        if (STL_UNLIKELY(done != n)) ENC_FAILS(s, "a hash changed while it was written");
    }
}

/* A value in a slot (an array element or hash value: slot is the SV the
 * container holds) or elsewhere (slot NULL), at depth. */
static void
emit(pTHX_ enc_t *s, SV *v, SV *slot, IV depth)
{
    if (STL_UNLIKELY(SvGMAGICAL(v))) v = plain_value(aTHX_ s, v);
    if (slot) {
        if (may_repeat(aTHX_ slot) && !SvIMMORTAL(slot)) {
            stl_ent *e = map_get(aTHX_ &s->refs, slot);
            if (e->c) {
                put_tag_varint(aTHX_ s, T_ALIAS, e->c);
                SET_TRACK(s, e->c);
                return;
            }
            e->a |= EF_STRONG;
            e->c = POS(s);
            emit_value(aTHX_ s, plain_value(aTHX_ s, v), depth);
            return;
        }
        if (s->o->aliased && s->o->page == PAGE_PERL && SvPOK(v) && !SvROK(v) && !SvGMAGICAL(v)
            && !SvIsBOOL(v) && !SvVOK(v) && !isGV_with_GP(v)
            && over3(SvPVX(v), SvCUR(v), SvUTF8(v) ? 1 : 0)) {
            int oom = 0;
            STRLEN n = SvCUR(v);
            stl_sent *e = stl_smap_lookup(&s->astrs, (const unsigned char *)s->ob.p,
                                          (const unsigned char *)SvPVX(v), n, SvUTF8(v) ? 1 : 0, 1, &oom);
            uint64_t at = POS(s);
            if (oom) stl_nomem();
            if (e->off) {
                put_tag_varint(aTHX_ s, T_ALIAS, e->off);
                SET_TRACK(s, e->off);
                return;
            }
            emit_scalar(aTHX_ s, v);
            /* the bytes: the string's own, or the COPY's target */
            e->off = at;
            {
                const unsigned char *t = (const unsigned char *)s->ob.p + s->base + at - 1;
                if ((*t & 0x7f) == T_COPY) {
                    const unsigned char *q = t + 1;
                    uint64_t o;
                    stl_varint_get(&q, (const unsigned char *)s->ob.p + s->ob.len, &o);
                    t = (const unsigned char *)s->ob.p + s->base + o - 1;
                }
                e->pos = (size_t)((const char *)t - s->ob.p) + ((*t & 0x7f) >= T_SHORT_BINARY ? 1 : 1 + stl_varint_len(n));
            }
            return;
        }
    }
    emit_value(aTHX_ s, plain_value(aTHX_ s, v), depth);
}

static void
emit_value(pTHX_ enc_t *s, SV *v, IV depth)
{
    SV *rv;
    HV *stash = NULL;
    stl_ent *e = NULL, *ce = NULL;
    uint64_t key = 0;
    U32 f = 0;
    int kind, weak;
    AV *frozen = NULL;
    if ((SvFLAGS(v) & (SVf_IOK | SVf_POK | SVf_ROK)) == SVf_IOK && SvTYPE(v) <= SVt_PVMG) {
        /* the most common value: a plain integer */
        emit_sv_int(aTHX_ s, v);
        return;
    }
    if (!SvROK(v)) { emit_scalar(aTHX_ s, v); return; }
    weak = SvWEAKREF(v) ? 1 : 0;
    rv = SvRV(v);
    if (SvOBJECT(rv)) {
        stash = SvSTASH(rv);
        f = class_info(aTHX_ s, v, stash, &ce);
        if (f & CI_VALUE) {
            if (weak) ENC_FAIL(s, "a weak reference to a %" SVf " value cannot stay weak", SVfARG(class_name(aTHX_ stash)));
            emit_big(aTHX_ s, v);
            return;
        }
        if (SvTYPE(rv) == SVt_REGEXP && !s->o->sereal) {
            if (weak) ENC_FAILS(s, "a weak reference to a regexp cannot stay weak");
            if (!(f & CI_REGEXP) && !s->o->no_bless) {
                ENTER_E(s, depth + 1);
                emit_class(aTHX_ s, ce, stash, T_OBJECT, T_OBJECTV);
            }
            emit_regexp(aTHX_ s, v);
            return;
        }
    }
    kind = ref_kind(aTHX_ rv);
    if (!kind && SvTYPE(rv) == SVt_REGEXP && s->o->sereal) kind = 4;    /* Sereal: REFN REGEXP */
    if (kind == 3 && (rv == &PL_sv_undef || rv == &PL_sv_yes || rv == &PL_sv_no)) {
        ENTER_E(s, depth + weak + 1);
        if (weak) { NEED(s, 1); PUT(s, T_WEAKEN); }
        NEED(s, 2);
        PUT(s, T_REFN);
        PUT(s, rv == &PL_sv_undef ? T_CANON_UNDEF : rv == &PL_sv_yes ? T_TRUE : T_FALSE);
        return;
    }
    if (may_repeat(aTHX_ rv)) {
        key = (uint64_t)PTR2UV(rv);
        e = map_get(aTHX_ &s->refs, rv);
    }
    if (!(e && e->c) && stash) {
        /* the first time: the object checks, FREEZE */
        if (s->o->croak_on_bless)
            ENC_FAIL(s, "found an object of class '%" SVf "' and croak_on_bless is set", SVfARG(class_name(aTHX_ stash)));
        if (s->o->refuse_objects)
            ENC_FAIL(s, "found an object of class '%" SVf "' and refuse_objects is set", SVfARG(class_name(aTHX_ stash)));
        if (s->o->freeze_cb && !s->o->no_bless && (f & CI_FREEZE)) {
            keep(aTHX_ s, SvREFCNT_inc_simple_NN(rv));    /* whatever FREEZE does */
            frozen = call_freeze(aTHX_ s, v);
            if (key) {
                e = map_get(aTHX_ &s->refs, rv);
                e->a |= EF_FROZEN;
                e->p = frozen;
            }
        }
    }
    else if (e && (e->a & EF_FROZEN) && stash && !s->o->no_bless) frozen = (AV *)e->p;
    if (!kind && (s->o->undef_unknown || s->o->stringify_unknown) && !(stash && frozen)) {
        SV *what = sv_2mortal(newSVpvf("a %s reference", sv_reftype(rv, 0)));
        unknown(aTHX_ s, v, what);
        return;
    }
    if (weak) {
        NEED(s, 1);
        PUT(s, T_WEAKEN);
        if (!e) { key = (uint64_t)PTR2UV(rv); e = map_get(aTHX_ &s->refs, rv); }
        if (!(e->a & EF_STRONG)) weak_pending(aTHX_ s, rv);
        e = stl_map_find(&s->refs, key);
        depth += 1;
        ENTER_E(s, depth);
    }
    else if (e) e->a |= EF_STRONG;
    if (e && e->c) {
        if (e->a & EF_THAWING) ENC_FAILS(s, "a FREEZE result refers back to its own object");
        put_tag_varint(aTHX_ s, T_REFP, e->c);
        SET_TRACK(s, e->c);
        return;
    }
    if (stash && !s->o->no_bless) {
        if (frozen) {
            SSize_t fi;
            SSize_t n = AvFILLp(frozen) + 1;
            int shortf = n < 16 && !s->o->canonical_refs && !key && !s->o->sereal;    /* Sereal: REFN ARRAY */
            emit_class(aTHX_ s, ce, stash, T_OBJECT_FREEZE, T_OBJECTV_FREEZE);
            fi = fr_push(aTHX_ s, F_FREEZE);
            PERL_UNUSED_VAR(fi);
            /* OBJECT_FREEZE, then ARRAYREF_n or REFN ARRAY */
            depth += shortf ? 2 : 3;
            ENTER_E(s, depth);
            /* met again: the object is the array of its FREEZE results,
             * as in Sereal; the OBJECT_FREEZE tag is the slot holding it */
            if (shortf) { NEED(s, 1); PUT(s, T_ARRAYREF_0 + n); }
            else {
                NEED(s, 1);
                PUT(s, T_REFN);
                if (key) {
                    e = stl_map_find(&s->refs, key);
                    e->c = POS(s);
                    e->a |= EF_THAWING;
                }
                put_tag_varint(aTHX_ s, T_ARRAY, n);
            }
            emit_elements(aTHX_ s, frozen, n, 0, depth);
            FR_POP(s);
            if (key) stl_map_find(&s->refs, key)->a &= ~EF_THAWING;
            return;
        }
        emit_class(aTHX_ s, ce, stash, T_OBJECT, T_OBJECTV);
        depth += 1;    /* checked with what follows */
    }
    switch (kind) {
    case 1:
        emit_av(aTHX_ s, (AV *)rv, key || s->o->canonical_refs, key, depth);
        return;
    case 4:
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, T_REFN);
        if (key) stl_map_find(&s->refs, key)->c = POS(s);
        emit_regexp(aTHX_ s, v);
        return;
    case 2:
        emit_hv(aTHX_ s, (HV *)rv, key || s->o->canonical_refs, key, depth);
        return;
    case 3: {
        SSize_t fi;
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, T_REFN);
        if (key) stl_map_find(&s->refs, key)->c = POS(s);
        fi = fr_push(aTHX_ s, F_SCALAR);
        PERL_UNUSED_VAR(fi);
        emit(aTHX_ s, rv, NULL, depth + 1);
        FR_POP(s);
        return;
    }
    }
    ENC_FAIL(s, "cannot encode a %s reference", sv_reftype(rv, 0));
}

/* --- the rud1 page ------------------------------------------------------- */

/* A finite, nonzero double as its exact value: an integer, or RATIONAL. */
static void
r_exact_double(pTHX_ enc_t *s, double x)
{
    int neg = x < 0, e;
    double m = frexp(neg ? -x : x, &e);      /* x = m * 2**e, 0.5 <= m < 1 */
    uint64_t mant = (uint64_t)ldexp(m, 53);  /* exact */
    int k = e - 53;
    while (k < 0 && !(mant & 1)) { mant >>= 1; k++; }
    if (k >= 0) {
        /* an integer, mant * 2**k: POS_n, NEG_n, or a varint of any size */
        unsigned nb = 64;
        while (nb > 1 && !(mant >> (nb - 1))) nb--;
        if (nb + (unsigned)k <= 5) {
            uint64_t u = mant << k;
            if (!neg && u < 16) { NEED(s, 1); PUT(s, u); return; }
            if (neg && u <= 16) { NEED(s, 1); PUT(s, 32 - (int)u); return; }
        }
        NEED(s, 1 + 160);
        PUT(s, neg ? T_NEG_VARINT : T_VARINT);
        s->ob.len = (char *)stl_varint_put_shifted((unsigned char *)s->ob.p + s->ob.len, mant, (unsigned)k) - s->ob.p;
        return;
    }
    /* RATIONAL: numerator +-mant (below 2**53), denominator 2**-k */
    NEED(s, 1);
    PUT(s, R_RATIONAL);
    if (neg) emit_int(aTHX_ s, -(IV)mant, 0, 0);
    else emit_int(aTHX_ s, 0, mant, 1);
    if (-k < 4) { NEED(s, 1); PUT(s, 1u << -k); }
    else {
        NEED(s, 1 + 160);
        PUT(s, T_VARINT);
        s->ob.len = (char *)stl_varint_put_shifted((unsigned char *)s->ob.p + s->ob.len, 1, (unsigned)-k) - s->ob.p;
    }
}

static void
r_float(pTHX_ enc_t *s, NV nv, IV depth)
{
    double x = (double)nv;
    if (x != x) R_FAILS(s, "NaN");
    if (x == (double)NV_INF) { NEED(s, 1); PUT(s, R_POS_INF); return; }
    if (x == -(double)NV_INF) { NEED(s, 1); PUT(s, R_NEG_INF); return; }
    if (x == 0 && signbit(x)) {
        /* no rational has a sign: a DOUBLE, with its sign (dropping it is
         * the rud1 reader's business) */
        static const unsigned char nz[9] = { T_DOUBLE, 0, 0, 0, 0, 0, 0, 0, 0x80 };
        NEED(s, 9);
        memcpy(s->ob.p + s->ob.len, nz, 9);
        s->ob.len += 9;
        return;
    }
    ENTER_E(s, depth + 1);    /* TYPED */
    NEED(s, 6);
    PUT(s, R_TYPED);
    PUT(s, T_STR_UTF8);
    PUT(s, 3);
    PUT(s, 'f'); PUT(s, '6'); PUT(s, '4');
    if (x == 0) { NEED(s, 1); PUT(s, 0); return; }
    r_exact_double(aTHX_ s, x);
}

/* A rud1 string value: Perl's string, upgraded to text. */
static void
r_string(pTHX_ enc_t *s, const char *p, STRLEN n, int utf8)
{
    if (!utf8 && stl_has_high((const unsigned char *)p, n)) p = upgrade(aTHX_ s, p, n, &n);
    /* the bytes may live in the scratch buffer: the string table keeps
     * positions in the output only, so that is safe */
    r_value_string(aTHX_ s, p, n, 1);
}

/* A name or the like: text, not through the string table. */
static void
r_str(pTHX_ enc_t *s, SV *v)
{
    STRLEN n;
    const char *p = SvPV(v, n);
    if (!SvUTF8(v) && stl_has_high((const unsigned char *)p, n)) p = upgrade(aTHX_ s, p, n, &n);
    emit_string(aTHX_ s, p, n, 1);
}

static void r_emit(pTHX_ enc_t *s, SV *v, IV depth);

static SV *
hv_field(pTHX_ SV *rv, const char *k)
{
    SV **svp = SvTYPE(rv) == SVt_PVHV ? hv_fetch((HV *)rv, k, (I32)strlen(k), 0) : NULL;
    return svp ? *svp : &PL_sv_undef;
}

static void
r_object(pTHX_ enc_t *s, SV *v, SV *rv, HV *stash, IV depth)
{
    stl_ent *ce;
    U32 f = class_info(aTHX_ s, v, stash, &ce);
    if (f & CI_VALUE) { emit_big(aTHX_ s, v); return; }
    if (f & CI_EXACT) {
        SV *args = hv_field(aTHX_ rv, "args");
        AV *av = SvROK(args) && SvTYPE(SvRV(args)) == SVt_PVAV ? (AV *)SvRV(args) : NULL;
        SSize_t i, n = av ? av_len(av) + 1 : 0, fi;
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, R_EXACT);
        put_varint(aTHX_ s, (uint64_t)SvUV(hv_field(aTHX_ rv, "op")));
        put_varint(aTHX_ s, (uint64_t)n);
        fi = fr_push(aTHX_ s, F_ARGS);
        for (i = 0; i < n; i++) {
            SV **svp = av_fetch(av, i, 0);
            s->fr[fi].i = i;
            r_emit(aTHX_ s, svp ? *svp : &PL_sv_undef, depth + 1);
        }
        FR_POP(s);
        return;
    }
    if (f & CI_TYPED) {
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, R_TYPED);
        r_str(aTHX_ s, hv_field(aTHX_ rv, "type"));
        fr_push(aTHX_ s, F_VALUE);
        r_emit(aTHX_ s, hv_field(aTHX_ rv, "value"), depth + 1);
        FR_POP(s);
        return;
    }
    if (f & CI_STATE) {
        SV *o = hv_field(aTHX_ rv, "origin"), *mid = hv_field(aTHX_ rv, "message_id");
        ENTER_E(s, depth + 1);
        NEED(s, 1);
        PUT(s, R_STATE);
        r_str(aTHX_ s, hv_field(aTHX_ rv, "name"));
        if (SvTRUE(o) && SvROK(o) && SvTYPE(SvRV(o)) == SVt_PVAV) {
            AV *oa = (AV *)SvRV(o);
            SV **f0 = av_fetch(oa, 0, 0), **f1 = av_fetch(oa, 1, 0), **f2 = av_fetch(oa, 2, 0);
            ENTER_E(s, depth + 2);    /* the origin array in the STATE */
            NEED(s, 1);
            PUT(s, T_ARRAYREF_0 + 3);
            r_str(aTHX_ s, f0 ? *f0 : &PL_sv_undef);
            emit_int(aTHX_ s, 0, f1 ? SvUV(*f1) : 0, 1);
            emit_int(aTHX_ s, 0, f2 ? SvUV(*f2) : 0, 1);
        }
        else { NEED(s, 1); PUT(s, T_UNDEF); }
        if (SvOK(mid)) r_str(aTHX_ s, mid);
        else { NEED(s, 1); PUT(s, T_UNDEF); }
        fr_push(aTHX_ s, F_DATA);
        r_emit(aTHX_ s, hv_field(aTHX_ rv, "data"), depth + 1);
        FR_POP(s);
        return;
    }
    if (f & CI_PACKED) {
        STRLEN n;
        const char *p;
        NEED(s, 1);
        PUT(s, R_PACKED);
        r_str(aTHX_ s, hv_field(aTHX_ rv, "type"));
        put_varint(aTHX_ s, (uint64_t)SvUV(hv_field(aTHX_ rv, "count")));
        p = SvPV(hv_field(aTHX_ rv, "bytes"), n);
        put_bytes(aTHX_ s, p, n);
        return;
    }
    if (f & CI_BYTES) {
        STRLEN n;
        const char *p;
        SV *b = rv;
        if (SvROK(b) || SvTYPE(b) > SVt_PVMG || SvUTF8(b) || SvGMAGICAL(b)) {
            b = sv_2mortal(newSVsv(b));
            sv_utf8_downgrade(b, 0);
        }
        p = SvPV(b, n);
        r_value_string(aTHX_ s, p, n, 0);
        return;
    }
    if (f & CI_SINT) {
        if (!SvROK(rv) && SvIOK(rv) && !SvPOK(rv) && !(SvIsUV(rv) && SvUVX(rv) > (UV)IV_MAX)) {
            IV i = SvIVX(rv);
            uint64_t z = i < 0 ? (((uint64_t)(-(i + 1))) << 1) | 1 : (uint64_t)i << 1;
            put_tag_varint(aTHX_ s, T_ZIGZAG, z);
        }
        else {
            SV *out[1];
            STRLEN n;
            const char *p;
            pp_call(aTHX_ "Steriol::Registry::zigzag", &rv, 1, out, 1);
            sv_2mortal(out[0]);
            NEED(s, 1);
            PUT(s, T_ZIGZAG);
            p = SvPV(out[0], n);
            put_bytes(aTHX_ s, p, n);
        }
        return;
    }
    r_fail(aTHX_ s, sv_2mortal(newSVpvf("an object of class '%" SVf "'", SVfARG(class_name(aTHX_ stash)))));
}

static void
r_emit_ref(pTHX_ enc_t *s, SV *v, SV *rv, IV depth)
{
    if (SvOBJECT(rv)) { r_object(aTHX_ s, v, rv, SvSTASH(rv), depth); return; }
    switch (ref_kind(aTHX_ rv)) {
    case 1: {
        AV *av = (AV *)rv;
        int tied = is_tied(rv);
        SSize_t i, n = tied ? av_len(av) + 1 : AvFILLp(av) + 1, fi;
        ENTER_E(s, depth + 1);
        if (n < 16) { NEED(s, 1); PUT(s, T_ARRAYREF_0 + n); }
        else put_tag_varint(aTHX_ s, T_ARRAY, n);
        fi = fr_push(aTHX_ s, F_IDX);
        for (i = 0; i < n; i++) {
            SV *el;
            s->fr[fi].i = i;
            if (tied) {
                SV **svp = av_fetch(av, i, 0);
                el = keep(aTHX_ s, newSVsv(svp ? *svp : &PL_sv_undef));
            }
            else {
                el = AvARRAY(av)[i];
                if (!el) { NEED(s, 1); PUT(s, T_UNDEF); continue; }
            }
            r_emit(aTHX_ s, el, depth + 1);
        }
        FR_POP(s);
        return;
    }
    case 2: {
        SSize_t n, i, fi;
        hkey *ks = hash_entries(aTHX_ s, (HV *)rv, 2, &n);
        ENTER_E(s, depth + 1);
        if (n < 16) { NEED(s, 1); PUT(s, T_HASHREF_0 + n); }
        else put_tag_varint(aTHX_ s, T_HASH, n);
        fi = fr_push(aTHX_ s, F_KEY);
        for (i = 0; i < n; i++) {
            hkey *k = &ks[i];
            s->fr[fi].x = k->raw; s->fr[fi].n = k->rawlen; s->fr[fi].utf8 = k->utf8;
            emit_key(aTHX_ s, k->up, k->uplen, 1);
            r_emit(aTHX_ s, k->val, depth + 1);
        }
        FR_POP(s);
        klist_pop(s);
        return;
    }
    case 3:
        R_FAILS(s, "a scalar reference: rud1 has no references");
    }
    {
        const char *t = sv_reftype(rv, 0);
        if (strEQ(t, "SCALAR") || strEQ(t, "REF")) R_FAILS(s, "a scalar reference: rud1 has no references");
        r_fail(aTHX_ s, sv_2mortal(newSVpvf("a %s reference", t)));
    }
}

static void
r_emit(pTHX_ enc_t *s, SV *v, IV depth)
{
    SV *rv;
    uint64_t key = 0;
    if (STL_UNLIKELY(SvGMAGICAL(v))) v = plain_value(aTHX_ s, v);
    if (!SvROK(v)) {
        U32 f = SvFLAGS(v);
        if ((f & (SVf_IOK | SVf_POK)) == SVf_IOK) { emit_sv_int(aTHX_ s, v); return; }
        if (!SvOK(v)) { NEED(s, 1); PUT(s, T_UNDEF); return; }
        if (SvIsBOOL(v)) { NEED(s, 1); PUT(s, SvTRUE_nomg(v) ? T_YES : T_NO); return; }
        if (isGV_with_GP(v)) R_FAILS(s, "a glob");
        if (SvVOK(v)) R_FAILS(s, "a v-string");
        if ((f & (SVf_IOK | SVf_NOK)) && !(f & SVf_POK)) {
            if (f & SVf_IOK) emit_sv_int(aTHX_ s, v);
            else r_float(aTHX_ s, SvNVX(v), depth);
            return;
        }
        {
            STRLEN n;
            const char *p = (f & SVf_POK) ? (n = SvCUR(v), SvPVX(v)) : SvPV_nomg(v, n);
            r_string(aTHX_ s, p, n, SvUTF8(v) ? 1 : 0);
        }
        return;
    }
    if (SvWEAKREF(v)) R_FAILS(s, "a weak reference");
    rv = SvRV(v);
    if (may_repeat(aTHX_ rv)) {
        stl_ent *e = map_get(aTHX_ &s->refs, rv);
        if (e->a & EF_ONSTACK) R_FAILS(s, "a cycle: rud1 values are trees of values");
        e->a |= EF_ONSTACK;
        key = (uint64_t)PTR2UV(rv);
    }
    r_emit_ref(aTHX_ s, v, rv, depth);
    if (key) stl_map_find(&s->refs, key)->a &= ~EF_ONSTACK;
}

/* --- documents -------------------------------------------------------- */

/* Encodes one body into s->ob, from s->base. */
static void
enc_body(pTHX_ enc_t *s, SV *data)
{
    if (s->o->page == PAGE_RUD1) { r_emit(aTHX_ s, data, 0); return; }
    emit(aTHX_ s, data, NULL, 0);
    weak_check(aTHX_ s);
}

static void
enc_init(pTHX_ enc_t *s, const enc_opt *o, SV *out)
{
    s->o = o;
    s->ob.sv = out;
    s->ob.p = SvPVX(out);
    s->ob.cap = SvLEN(out) ? SvLEN(out) - 1 : 0;
    s->ob.len = SvCUR(out);
}

/* The whole document. */
static SV *
encode_doc(pTHX_ const enc_opt *o, SV *data, SV *header)
{
    enc_t *s, *h;
    SV *out = sv_2mortal(newSV(o->hint > 64 ? o->hint : 64));
    SV *hout = NULL;
    ENTER;
    Newxz(h, 1, enc_t);
    SAVEFREEPV(h);
    Newxz(s, 1, enc_t);
    SAVEFREEPV(s);
    SAVEDESTRUCTOR_X(enc_free_destructor, h);
    SAVEDESTRUCTOR_X(enc_free_destructor, s);
    SvPOK_only(out);
    SvCUR_set(out, 0);
    if (header && SvOK(header)) {
        hout = sv_2mortal(newSV(64));
        SvPOK_only(hout);
        SvCUR_set(hout, 0);
        enc_init(aTHX_ h, o, hout);
        enc_body(aTHX_ h, header);
        SvCUR_set(hout, h->ob.len);
        enc_free(aTHX_ h);
    }
    enc_init(aTHX_ s, o, out);
    NEED(s, 16);
    if (o->sereal) {
        memcpy(s->ob.p, "=\xF3rl\x07", 5);    /* Sereal 7: no page byte */
        s->ob.len = 5;
    }
    else {
        memcpy(s->ob.p, "=\xF3tl\x01", 5);
        s->ob.p[5] = (char)o->page;
        s->ob.len = 6;
    }
    if (hout) {
        STRLEN hn = SvCUR(hout);
        put_varint(aTHX_ s, (uint64_t)hn + 1);
        NEED(s, hn + 1);
        PUT(s, 1);
        memcpy(s->ob.p + s->ob.len, SvPVX(hout), hn);
        s->ob.len += hn;
    }
    else PUT(s, 0);
    s->base = s->ob.len;
    enc_body(aTHX_ s, data);
    SvCUR_set(out, s->ob.len);
    *SvEND(out) = '\0';
    /* one buffer for documents of a size; a much smaller one gives the rest back */
    ((enc_opt *)o)->hint = s->ob.len + s->ob.len / 8 + 16;
    if (SvLEN(out) > 2 * s->ob.len + 4096) SvPV_shrink_to_cur(out);
    LEAVE;
    return out;
}

/* ================================================================== */
/* Decoder                                                            */
/* ================================================================== */

typedef struct {
    U32 magic;
    int refuse_objects, no_bless, no_thaw, ordered, ordered_set, set_readonly, set_readonly_scalars;
    int incremental, threads;
    int validate_utf8;
    IV  maxd, max_hash, max_array, max_string;
} dec_opt;

/* what a tracked offset holds (field a; the SV in p, counted) */
#define K_SLOT    1    /* a value slot: REFP makes a reference to it */
#define K_AGG     2    /* an array or hash */
#define K_VALUE   3    /* a thawed object: REFP copies the slot */

/* A direct-mapped cache of hash keys reached by COPY: the key SV, shared
 * (it carries its hash), by the offset of the string it copies. */
#define KC_SIZE 64

/* the span of body bytes of a block of string-start bits */
#define SB_SPAN 4096

typedef struct {
    const dec_opt       *o;
    const unsigned char *buf, *p, *end;   /* buf: the document's first byte */
    const unsigned char *base;            /* the body's first item */
    int                  rud1, ordered, plain;
    int                  vutf8;     /* check text strings: rud1 page or validate_utf8 */
    int                  sereal;    /* a Sereal document: its protocol version (2 to 7) */
    IV                   depth;
    stl_map              tracked;   /* offset => kind (a), SV (p) */
    unsigned char      **sbits;     /* a bit per body byte, a string item starts there: in
                                     * blocks of SB_SPAN bytes, made at the first such item */
    size_t               nsbits;
    unsigned char       *sbtop[8];  /* sbits itself for a body of up to 8 blocks */
    unsigned char        sbfirst[SB_SPAN / 8];   /* the first block made */
    stl_map              classes;   /* offset => class name SV (p) */
    SV                 **weak;      /* WEAKEN slots, counted */
    const unsigned char **weakat;
    size_t               nweak, capweak;
    uint64_t            *pk;        /* the offsets tracked on the current item */
    size_t               npk, cappk;
    int                  ld_have, ld_fmt, ld_size;
    AV                  *hold;      /* values being made: freed on an error */
    SV                  *root;      /* the body's root while it is made */
    HV                  *st_sint, *st_bytes, *st_ordered;
    struct kc_ent { uint64_t off; SV *sv; } *kc;   /* COPY keys: shared-key SVs by offset */
    uint64_t             kcused;    /* a bit per kc entry in use */
    size_t               nsbused;   /* sbits blocks made */
} dec_t;

static void
dec_reset(pTHX_ dec_t *s)
{
    size_t i;
    for (i = 0; s->kcused; i++)
        if (s->kcused >> i & 1) {
            s->kcused &= ~((uint64_t)1 << i);
            SvREFCNT_dec(s->kc[i].sv);
        }
    for (i = 0; i < s->tracked.cap; i++)
        if (s->tracked.t[i].key) SvREFCNT_dec((SV *)s->tracked.t[i].p);
    stl_map_free(&s->tracked);
    for (i = 0; i < s->classes.cap; i++)
        if (s->classes.t[i].key) SvREFCNT_dec((SV *)s->classes.t[i].p);
    stl_map_free(&s->classes);
    if (s->sbits) {
        for (i = 0; s->nsbused && i < s->nsbits; i++)
            if (s->sbits[i]) {
                if (s->sbits[i] == s->sbfirst) memset(s->sbfirst, 0, sizeof s->sbfirst);
                else free(s->sbits[i]);
                s->nsbused--;
            }
        if (s->sbits != s->sbtop) free(s->sbits);
        s->sbits = NULL;
    }
    for (i = 0; i < s->nweak; i++) SvREFCNT_dec(s->weak[i]);
    s->nweak = 0;
    s->npk = 0;
    s->ld_have = 0;
}

/* A cleared decoder state's own memory. */
static void
dec_free_mem(dec_t *s)
{
    free(s->weak);
    free(s->weakat);
    free(s->pk);
    free(s->kc);
    Safefree(s);
}

/* At the end of a decode, also on an error: the state is cleared and kept
 * for the next decode (one spare per interpreter), else freed. */
static void
dec_free_destructor(pTHX_ void *p)
{
    dec_t *s = (dec_t *)p;
    dMY_CXT;
    dec_reset(aTHX_ s);
    if (s->hold) { SvREFCNT_dec((SV *)s->hold); s->hold = NULL; }
    if (s->root) { SvREFCNT_dec(s->root); s->root = NULL; }
    if (!MY_CXT.dec_spare) {
        MY_CXT.dec_spare = s;
        return;
    }
    dec_free_mem(s);
}

/* At the interpreter's end (perl_destruct): the spare state is freed. */
static void
dec_spare_free(pTHX_ void *p)
{
    dMY_CXT;
    PERL_UNUSED_ARG(p);
    if (MY_CXT.dec_spare) {
        dec_free_mem((dec_t *)MY_CXT.dec_spare);
        MY_CXT.dec_spare = NULL;
    }
}

#define OFF(s, at) ((uint64_t)((at) - (s)->base + 1))
#define LEFT(s)    ((size_t)((s)->end - (s)->p))

/* "Steriol: MSG at byte offset N", N counted from the document's start. */
static void
dfail(pTHX_ dec_t *s, const unsigned char *at, SV *msg)
{
    SV *m = sv_2mortal(newSVpvs("Steriol: "));
    sv_catsv(m, msg);
    sv_catpvf(m, " at byte offset %" UVuf, (UV)(at - s->buf));
    STAT_INC(dec_error);
    carp_croak(aTHX_ m);
}

#define DFAIL(s, at, ...) dfail(aTHX_ (s), (at), sv_2mortal(newSVpvf(__VA_ARGS__)))
#define DFAILS(s, at, str) dfail(aTHX_ (s), (at), sv_2mortal(newSVpvs(str)))

/* A value being made, owned by s->hold until unhold. */
static SV *
hold(pTHX_ dec_t *s)
{
    SV *sv = newSV(0);
    if (!s->hold) s->hold = newAV();
    av_push(s->hold, sv);
    return sv;
}

static void
unhold(pTHX_ dec_t *s, int k)
{
    while (k-- > 0) SvREFCNT_dec(av_pop(s->hold));
}

STL_INLINE int
rd_byte(pTHX_ dec_t *s)
{
    if (STL_UNLIKELY(s->p >= s->end)) DFAILS(s, s->p, "truncated document");
    return *s->p++;
}

STL_INLINE int
peek(pTHX_ dec_t *s)
{
    if (STL_UNLIKELY(s->p >= s->end)) DFAILS(s, s->p, "truncated document");
    return *s->p;
}

STL_INLINE void
enter(pTHX_ dec_t *s, const unsigned char *at)
{
    if (STL_UNLIKELY(++s->depth > s->o->maxd))
        DFAIL(s, at, "nesting deeper than max_recursion_depth (%" IVdf ")", s->o->maxd);
}

#define LEAVE_D(s) ((s)->depth--)

/* A varint: its value, or *big set when it is above 64 bits. */
STL_INLINE uint64_t
rd_varint(pTHX_ dec_t *s, int *big)
{
    const unsigned char *start = s->p;
    uint64_t v = 0;
    int r = stl_varint_get(&s->p, s->end, &v);
    *big = 0;
    if (STL_LIKELY(r == STL_VI_OK)) return v;
    if (r == STL_VI_BIG) {
        if (s->sereal) DFAILS(s, start, "a varint above 64 bits (Sereal's limit)");
        *big = 1;
        return 0;
    }
    if (r == STL_VI_TRUNCATED) DFAILS(s, start, "truncated varint");
    DFAILS(s, start, "overlong varint");
    return 0;
}

/* The integer of the varint bytes [start, stop) by the reference code:
 * mode 0 as it is, 1 negated, 2 zigzag decoded. Owned by the caller. */
static SV *
big_varint(pTHX_ const unsigned char *start, const unsigned char *stop, int mode)
{
    SV *args[2], *out[1];
    args[0] = sv_2mortal(newSVpvn((const char *)start, (STRLEN)(stop - start)));
    args[1] = sv_2mortal(newSViv(mode));
    pp_call(aTHX_ "Steriol::Decoder::PP::_big_varint", args, 2, out, 1);
    return out[0];
}

/* A varint as text, for a message (a mortal). */
static SV *
varint_text(pTHX_ const unsigned char *start, const unsigned char *stop, int big, uint64_t v)
{
    if (!big) return sv_2mortal(newSVpvf("%" UVuf, (UV)v));
    {
        SV *b = sv_2mortal(big_varint(aTHX_ start, stop, 0));
        return sv_2mortal(newSVpvf("%" SVf, SVfARG(b)));
    }
}

/* A varint used as a length or count: at most limit (the limit is taken
 * before the varint is read, as the reference code does). */
static uint64_t
rd_count(pTHX_ dec_t *s, const char *what, uint64_t limit)
{
    const unsigned char *start = s->p;
    int big;
    uint64_t n = rd_varint(aTHX_ s, &big);
    if (STL_UNLIKELY(big || n > limit)) {
        size_t left = LEFT(s);
        DFAIL(s, start, "%s %" SVf " does not fit in the %" UVuf " byte%s left", what,
              SVfARG(varint_text(aTHX_ start, s->p, big, n)), (UV)left, left == 1 ? "" : "s");
    }
    return n;
}

/* n bytes; "WHAT of N bytes runs past the end" when they are not there. */
STL_INLINE const unsigned char *
rd_bytes(pTHX_ dec_t *s, size_t n, const char *what)
{
    const unsigned char *p = s->p;
    if (STL_UNLIKELY(n > LEFT(s))) DFAIL(s, s->p, "%s of %" UVuf " bytes runs past the end", what, (UV)n);
    s->p += n;
    return p;
}

static void
check_utf8(pTHX_ dec_t *s, const unsigned char *p, size_t n)
{
    size_t bad = 0;
    int ok = n >= STL_PAR_MIN ? stl_utf8_check(s->o->threads, p, n) : stl_utf8_valid(p, n, &bad);
    if (STL_UNLIKELY(!ok)) {
        stl_utf8_valid(p, n, &bad);
        DFAILS(s, p + bad, "invalid UTF-8");
    }
}

/* The string-start bits: a block of SB_SPAN / 8 bytes per SB_SPAN body
 * bytes, made when the first string starts in it (a document of long
 * strings needs few). */

STL_INLINE void
sbit_set(dec_t *s, uint64_t off)
{
    size_t pos = (size_t)(off - 1);
    unsigned char *b = s->sbits[pos / SB_SPAN];
    if (STL_UNLIKELY(!b)) {
        b = s->nsbused ? (unsigned char *)calloc(SB_SPAN / 8, 1) : s->sbfirst;
        if (!b) stl_nomem();
        s->sbits[pos / SB_SPAN] = b;
        s->nsbused++;
    }
    pos %= SB_SPAN;
    b[pos >> 3] |= (unsigned char)(1u << (pos & 7));
}

/* off is within the body */
STL_INLINE int
sbit_get(const dec_t *s, uint64_t off)
{
    size_t pos = (size_t)(off - 1);
    const unsigned char *b = s->sbits[pos / SB_SPAN];
    pos %= SB_SPAN;
    return b && (b[pos >> 3] & (1u << (pos & 7)));
}

/* The body of a string item whose tag t was read at `at`. */
static void
rd_string(pTHX_ dec_t *s, int t, const unsigned char *at, const unsigned char **pp, size_t *n, int *utf8)
{
    uint64_t off = OFF(s, at);
    if (t >= T_SHORT_BINARY) { *n = (size_t)(t - T_SHORT_BINARY); *utf8 = 0; }
    else {
        uint64_t len = rd_count(aTHX_ s, "string length", LEFT(s));
        if (s->o->max_string && len > (uint64_t)s->o->max_string)
            DFAIL(s, at, "string of %" UVuf " bytes is longer than max_string_length (%" IVdf ")",
                  (UV)len, s->o->max_string);
        *n = (size_t)len;
        *utf8 = t == T_STR_UTF8;
    }
    *pp = rd_bytes(aTHX_ s, *n, "string");
    if (*utf8 && s->vutf8) check_utf8(aTHX_ s, *pp, *n);
    sbit_set(s, off);
}

/* The string a COPY at `at` refers to. */
static void
copy_string(pTHX_ dec_t *s, const unsigned char *at, const unsigned char **pp, size_t *n, int *utf8)
{
    const unsigned char *start = s->p, *p;
    int big, t;
    uint64_t o = rd_varint(aTHX_ s, &big);
    if (big || o < 1 || o > (uint64_t)(s->end - s->base) || !sbit_get(s, o))
        DFAIL(s, at, "COPY of offset %" SVf ", which holds no string", SVfARG(varint_text(aTHX_ start, s->p, big, o)));
    p = s->base + o - 1;
    t = *p++ & 0x7f;
    if (t >= T_SHORT_BINARY) { *n = (size_t)(t - T_SHORT_BINARY); *utf8 = 0; }
    else {
        uint64_t len;
        stl_varint_get(&p, s->end, &len);
        *n = (size_t)len;
        *utf8 = t == T_STR_UTF8;
    }
    *pp = p;
}

/* A string where a name or key is expected: a string tag or a COPY. Flags:
 * SI_UTF8 only STR_UTF8 will do; SI_TEXT text whose UTF-8 is checked only
 * when text strings are (a hash key). A name (a class, a regexp's pattern
 * or modifiers) is always checked: Perl compiles or looks it up. */
#define SI_UTF8 1
#define SI_TEXT 2
static void
string_item(pTHX_ dec_t *s, const char *what, int flags, const unsigned char **pp, size_t *n, int *utf8)
{
    const unsigned char *at = s->p;
    int tag = rd_byte(aTHX_ s);
    /* the track flag is allowed and has no effect (as in Sereal): REFP and
     * ALIAS cannot refer to a name or key, COPY and OBJECTV need no flag */
    if (tag & T_TRACK) {
        if (s->rud1) DFAILS(s, at, "the rud1 page has no tracked items");
        tag &= 0x7f;
    }
    if (tag == T_COPY) copy_string(aTHX_ s, at, pp, n, utf8);
    else if (tag == T_BINARY || tag == T_STR_UTF8 || tag >= T_SHORT_BINARY) rd_string(aTHX_ s, tag, at, pp, n, utf8);
    else DFAIL(s, at, "the %s is not a string", what);
    if ((flags & SI_UTF8) && !*utf8) DFAIL(s, at, "the %s is not a STR_UTF8 string", what);
    if (*utf8 && !s->vutf8 && !(flags & SI_TEXT)) check_utf8(aTHX_ s, *pp, *n);
}

static SV *
str_sv(pTHX_ const unsigned char *p, size_t n, int utf8)
{
    SV *sv = newSVpvn((const char *)p, n);
    if (utf8) SvUTF8_on(sv);
    return sv;
}

static HV *
stash_of(pTHX_ HV **cache, const char *name)
{
    if (!*cache) *cache = gv_stashpv(name, GV_ADD);
    return *cache;
}

static void
set_string(pTHX_ SV *sv, const unsigned char *p, size_t n, int utf8)
{
    char *d;
#ifdef sv_setpvn_fresh
    if (SvTYPE(sv) == SVt_NULL) {
        /* a new slot: no reallocation to plan for (as newSVpvn) */
        sv_upgrade(sv, SVt_PV);
        sv_setpvn_fresh(sv, (const char *)p, n);
        if (utf8) SvUTF8_on(sv);
        return;
    }
#endif
    sv_upgrade(sv, SVt_PV);
    d = SvGROW(sv, n + 1);
    memcpy(d, p, n);
    d[n] = '\0';
    SvCUR_set(sv, n);
    SvPOK_only(sv);
    if (utf8) SvUTF8_on(sv);
}

/* A string value: on the rud1 page binary is a Steriol::Bytes. */
static void
string_value(pTHX_ dec_t *s, SV *slot, const unsigned char *p, size_t n, int utf8)
{
    if (!utf8 && s->rud1) {
        SV *inner = newSV(0);
        sv_setrv_noinc(slot, inner);
        set_string(aTHX_ inner, p, n, 0);
        sv_bless(slot, stash_of(aTHX_ &s->st_bytes, "Steriol::Bytes"));
        return;
    }
    set_string(aTHX_ slot, p, n, utf8);
}

static void
track(pTHX_ dec_t *s, uint64_t off, SV *sv, int kind)
{
    stl_ent *e = stl_map_get(&s->tracked, off);
    if (!e) stl_nomem();
    if (e->p) SvREFCNT_dec((SV *)e->p);
    e->a = kind;
    e->p = SvREFCNT_inc_simple_NN(sv);
}

static void
pk_push(pTHX_ dec_t *s, uint64_t off)
{
    if (s->npk == s->cappk) {
        size_t nc = s->cappk ? s->cappk * 2 : 16;
        uint64_t *np = (uint64_t *)realloc(s->pk, nc * sizeof(uint64_t));
        if (!np) stl_nomem();
        s->pk = np;
        s->cappk = nc;
    }
    s->pk[s->npk++] = off;
}

static const char *
tag_name(pTHX_ dec_t *s, int t)
{
    AV *names = get_av(s->rud1 ? "Steriol::Registry::RUD1_TAG_NAME" : "Steriol::Registry::PERL_TAG_NAME", 0);
    SV **svp = names ? av_fetch(names, t, 0) : NULL;
    return svp && SvOK(*svp) ? SvPV_nolen(*svp) : "";
}

/* 'KEY' with what is not printable ASCII as \x{..}. */
static SV *
show_key(pTHX_ const unsigned char *k, size_t n, int utf8)
{
    SV *m = sv_2mortal(newSVpvs("'"));
    size_t i = 0;
    while (i < n) {
        UV c = k[i++];
        if (utf8 && c >= 0x80) {
            int more = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : 1;
            c &= more == 3 ? 0x07 : more == 2 ? 0x0F : 0x1F;
            while (more-- > 0 && i < n) c = (c << 6) | (k[i++] & 0x3F);
        }
        if (c >= 0x20 && c <= 0x7e) { char ch = (char)c; sv_catpvn(m, &ch, 1); }
        else sv_catpvf(m, "\\x{%" UVxf "}", c);
    }
    sv_catpvs(m, "'");
    return m;
}

static SV *item_(pTHX_ dec_t *s, SV *slot, int in_slot, size_t base);

/* The next item into slot; in an array or hash slot an ALIAS gives its
 * target, for the caller to bind. The offsets pk[base..] are tracked on
 * this item already (the pads before it). */
STL_INLINE SV *
item(pTHX_ dec_t *s, SV *slot, int in_slot, size_t base)
{
    SV *r = item_(aTHX_ s, slot, in_slot, base);
    s->npk = base;
    return r;
}

static double le_double(const unsigned char *p);

/* The next item when it is a plain leaf, made at once as a new SV; NULL
 * (nothing read) for anything else: a tracked item, an item that may
 * fail or needs more than its bytes, the rud1 page's strings and Sints. */
STL_INLINE SV *
leaf(pTHX_ dec_t *s)
{
    const unsigned char *at = s->p, *p;
    int t;
    uint64_t u;
    if (STL_UNLIKELY(at >= s->end)) return NULL;
    t = *at;
    if (t <= 0x0f) { s->p++; return newSViv(t); }
    if (t <= 0x1f) { s->p++; return newSViv(t - 32); }
    if (t == T_VARINT || t == T_NEG_VARINT) {
        p = at + 1;
        if (STL_UNLIKELY(stl_varint_get(&p, s->end, &u) != STL_VI_OK)) return NULL;
        if (t == T_VARINT) { s->p = p; return newSVuv((UV)u); }
        if (STL_UNLIKELY(!u || u > (uint64_t)IV_MAX)) return NULL;
        s->p = p;
        return newSViv(-(IV)u);
    }
    if (s->rud1) return NULL;
    if (t >= T_SHORT_BINARY && t < T_TRACK) {
        size_t n = (size_t)(t - T_SHORT_BINARY);
        uint64_t off = OFF(s, at);
        if (STL_UNLIKELY(n >= (size_t)(s->end - at))) return NULL;
        sbit_set(s, off);
        s->p = at + 1 + n;
        return newSVpvn((const char *)at + 1, n);
    }
    switch (t) {
    case T_ZIGZAG:
        p = at + 1;
        if (STL_UNLIKELY(stl_varint_get(&p, s->end, &u) != STL_VI_OK)) return NULL;
        s->p = p;
        return newSViv((u & 1) ? -(IV)(u >> 1) - 1 : (IV)(u >> 1));
    case T_DOUBLE:
        if (STL_UNLIKELY((size_t)(s->end - at) < 9)) return NULL;
        s->p = at + 9;
        return newSVnv((NV)le_double(at + 1));
    case T_FLOAT: {
        float f;
        unsigned char b[4];
        if (STL_UNLIKELY((size_t)(s->end - at) < 5)) return NULL;
        memcpy(b, at + 1, 4);
#if BYTEORDER == 0x4321 || BYTEORDER == 0x87654321
        { unsigned char x = b[0]; b[0] = b[3]; b[3] = x; x = b[1]; b[1] = b[2]; b[2] = x; }
#endif
        memcpy(&f, b, 4);
        s->p = at + 5;
        return newSVnv((NV)(double)f);
    }
    case T_YES:
    case T_TRUE:
        s->p++;
        return newSVsv(&PL_sv_yes);
    case T_NO:
    case T_FALSE:
        s->p++;
        return newSVsv(&PL_sv_no);
    case T_BINARY:
    case T_STR_UTF8: {
        size_t n;
        int utf8;
        SV *sv;
        s->p++;
        rd_string(aTHX_ s, t, at, &p, &n, &utf8);
        sv = newSVpvn((const char *)p, n);
        if (utf8) SvUTF8_on(sv);
        return sv;
    }
    }
    return NULL;
}

/* A new value slot for the next item: ready for a reference when the
 * item makes one (no upgrade then), else empty. */
STL_INLINE SV *
new_slot(pTHX_ dec_t *s)
{
    if (STL_LIKELY(s->p < s->end)) {
        int t = *s->p & 0x7f;
        if ((t >= T_ARRAYREF_0 && t < T_SHORT_BINARY) || t == T_REFN || t == T_REFP) return newSV_type(SVt_IV);
    }
    return newSV(0);
}

static void array(pTHX_ dec_t *s, SV *slot, uint64_t n, const unsigned char *at, size_t rbase);
static void hash(pTHX_ dec_t *s, SV *slot, uint64_t n, const unsigned char *at, size_t rbase);

/* An ARRAYREF_N or HASHREF_N next (untracked): made into slot at once, as
 * item_ would; 0 for anything else. */
STL_INLINE int
agg_ref(pTHX_ dec_t *s, SV *slot)
{
    const unsigned char *at = s->p;
    int t;
    if (STL_UNLIKELY(at >= s->end)) return 0;
    t = *at;
    if (t < T_ARRAYREF_0 || t >= T_SHORT_BINARY) return 0;
    s->p++;
    if (t < T_HASHREF_0) array(aTHX_ s, slot, (uint64_t)(t - T_ARRAYREF_0), at, s->npk);
    else hash(aTHX_ s, slot, (uint64_t)(t - T_HASHREF_0), at, s->npk);
    return 1;
}

static void
array(pTHX_ dec_t *s, SV *slot, uint64_t n, const unsigned char *at, size_t rbase)
{
    AV *av;
    SSize_t i;
    size_t k;
    if (s->o->max_array && n > (uint64_t)s->o->max_array)
        DFAIL(s, at, "array of %" UVuf " entries is larger than max_num_array_entries (%" IVdf ")",
              (UV)n, s->o->max_array);
    if (n > LEFT(s))
        DFAIL(s, at, "array of %" UVuf " entries does not fit in the %" UVuf " byte%s left",
              (UV)n, (UV)LEFT(s), LEFT(s) == 1 ? "" : "s");
    av = newAV();
    sv_setrv_noinc(slot, (SV *)av);
    for (k = rbase; k < s->npk; k++) track(aTHX_ s, s->pk[k], (SV *)av, K_AGG);
    s->npk = rbase;
    enter(aTHX_ s, at);
    if (n) av_extend(av, (SSize_t)n - 1);
    for (i = 0; i < (SSize_t)n; i++) {
        SV *el, *alias;
        if ((el = leaf(aTHX_ s)) != NULL) {
            AvARRAY(av)[i] = el;
            AvFILLp(av) = i;
            continue;
        }
        el = new_slot(aTHX_ s);
        AvARRAY(av)[i] = el;
        AvFILLp(av) = i;
        if (agg_ref(aTHX_ s, el)) continue;
        alias = item(aTHX_ s, el, 1, s->npk);
        if (alias) {
            AvARRAY(av)[i] = SvREFCNT_inc_simple_NN(alias);
            SvREFCNT_dec(el);
        }
    }
    LEAVE_D(s);
}

/* hv_common: an entry made with a null value, for the caller to fill */
#ifdef HV_FETCH_EMPTY_HE
#  define HVF_EMPTY HV_FETCH_EMPTY_HE
#else
#  define HVF_EMPTY 0
#endif

/* A hash key given by COPY at s->p: the shared key SV (the cache's). */
static SV *
copy_key(pTHX_ dec_t *s, int flags)
{
    const unsigned char *at = s->p, *start, *kp;
    size_t kn;
    int utf8, big;
    uint64_t o;
    unsigned i;
    s->p++;
    start = s->p;
    o = rd_varint(aTHX_ s, &big);
    i = big ? 0 : (unsigned)(o % KC_SIZE);
    if (!big && (s->kcused >> i & 1) && s->kc[i].off == o) return s->kc[i].sv;
    s->p = start;
    copy_string(aTHX_ s, at, &kp, &kn, &utf8);
    if ((flags & SI_UTF8) && !utf8) DFAILS(s, at, "the hash key is not a STR_UTF8 string");
    if (kn > I32_MAX) croak("Steriol: a hash key of %" UVuf " bytes is longer than Perl's hash keys", (UV)kn);
    if (!s->kc) {
        s->kc = (struct kc_ent *)malloc(KC_SIZE * sizeof(struct kc_ent));
        if (!s->kc) stl_nomem();
    }
    if (s->kcused >> i & 1) SvREFCNT_dec(s->kc[i].sv);
    s->kcused |= (uint64_t)1 << i;
    s->kc[i].sv = newSVpvn_share((const char *)kp, utf8 ? -(I32)kn : (I32)kn, 0);
    s->kc[i].off = o;
    return s->kc[i].sv;
}

static void
hash(pTHX_ dec_t *s, SV *slot, uint64_t n, const unsigned char *at, size_t rbase)
{
    HV *hv, *ihv = NULL, *vhv = NULL;
    AV *kav = NULL;
    uint64_t i;
    size_t k;
    if (s->o->max_hash && n > (uint64_t)s->o->max_hash)
        DFAIL(s, at, "hash of %" UVuf " entries is larger than max_num_hash_entries (%" IVdf ")",
              (UV)n, s->o->max_hash);
    hv = newHV();
    sv_setrv_noinc(slot, (SV *)hv);
    if (s->ordered) {
        HV *obj = newHV();
        SV *objrv;
        kav = newAV(); ihv = newHV(); vhv = newHV();
        (void)hv_stores(obj, "k", newRV_noinc((SV *)kav));
        (void)hv_stores(obj, "i", newRV_noinc((SV *)ihv));
        (void)hv_stores(obj, "v", newRV_noinc((SV *)vhv));
        objrv = newRV_noinc((SV *)obj);
        sv_bless(objrv, stash_of(aTHX_ &s->st_ordered, "Steriol::Hash::Ordered"));
        sv_magic((SV *)hv, objrv, PERL_MAGIC_tied, NULL, 0);
        SvREFCNT_dec(objrv);
    }
    for (k = rbase; k < s->npk; k++) track(aTHX_ s, s->pk[k], (SV *)hv, K_AGG);
    s->npk = rbase;
    enter(aTHX_ s, at);
    if (!kav) {
        if (n > 5) hv_ksplit(hv, (IV)n);
        for (i = 0; i < n; i++) {
            const unsigned char *kat = s->p, *kp = NULL;
            size_t kn = 0;
            int utf8 = 0;
            SV *ksv = NULL, *v, *alias;
            HE *he;
            STRLEN before = HvTOTALKEYS(hv);
            I32 klen = 0;
            if (s->p < s->end && (*s->p & 0x7f) == T_COPY && !(s->rud1 && (*s->p & T_TRACK))) {
                /* a repeated key: its shared SV carries the hash */
                ksv = copy_key(aTHX_ s, s->rud1 ? SI_UTF8 : 0);
                he = (HE *)hv_common(hv, ksv, NULL, 0, 0, HV_FETCH_LVALUE | HVF_EMPTY, NULL, 0);
            }
            else {
                string_item(aTHX_ s, "hash key", (s->rud1 ? SI_UTF8 : 0) | SI_TEXT, &kp, &kn, &utf8);
                if (kn > I32_MAX) croak("Steriol: a hash key of %" UVuf " bytes is longer than Perl's hash keys", (UV)kn);
                klen = utf8 ? -(I32)kn : (I32)kn;
                he = (HE *)hv_common_key_len(hv, (const char *)kp, klen, HV_FETCH_LVALUE | HVF_EMPTY, NULL, 0);
            }
            if (!he) stl_nomem();
            if (HvTOTALKEYS(hv) == before) {
                if (ksv) {
                    s->p = kat;
                    string_item(aTHX_ s, "hash key", SI_TEXT, &kp, &kn, &utf8);
                }
                dfail(aTHX_ s, kat, sv_2mortal(newSVpvf("a duplicate hash key %" SVf, SVfARG(show_key(aTHX_ kp, kn, utf8)))));
            }
#ifdef HV_FETCH_EMPTY_HE
            /* the value, made at once when it is a plain leaf; HeVAL is
             * set before anything that can call back into Perl */
            if ((v = leaf(aTHX_ s)) != NULL) { HeVAL(he) = v; continue; }
            v = new_slot(aTHX_ s);
            HeVAL(he) = v;
            if (agg_ref(aTHX_ s, v)) continue;
#else
            v = HeVAL(he);
#endif
            alias = item(aTHX_ s, v, 1, s->npk);
            if (alias) {
                SvREFCNT_inc_simple_void_NN(alias);
                if (ksv) (void)hv_common(hv, ksv, NULL, 0, 0, HV_FETCH_ISSTORE, alias, 0);
                else (void)hv_store(hv, (const char *)kp, klen, alias, 0);
            }
        }
        LEAVE_D(s);
        return;
    }
    for (i = 0; i < n; i++) {
        const unsigned char *kat = s->p, *kp;
        size_t kn;
        int utf8;
        SV **svp, *alias;
        STRLEN before;
        I32 klen;
        string_item(aTHX_ s, "hash key", (s->rud1 ? SI_UTF8 : 0) | SI_TEXT, &kp, &kn, &utf8);
        if (kn > I32_MAX) croak("Steriol: a hash key of %" UVuf " bytes is longer than Perl's hash keys", (UV)kn);
        klen = utf8 ? -(I32)kn : (I32)kn;
        before = HvTOTALKEYS(ihv);
        svp = hv_fetch(ihv, (const char *)kp, klen, 1);
        if (!svp) stl_nomem();
        if (HvTOTALKEYS(ihv) == before)
            dfail(aTHX_ s, kat, sv_2mortal(newSVpvf("a duplicate hash key %" SVf, SVfARG(show_key(aTHX_ kp, kn, utf8)))));
        sv_setiv(*svp, AvFILLp(kav) + 1);
        av_push(kav, str_sv(aTHX_ kp, kn, utf8));
        svp = hv_fetch(vhv, (const char *)kp, klen, 1);
        if (!svp) stl_nomem();
        alias = item(aTHX_ s, *svp, 1, s->npk);
        if (alias) (void)hv_store(vhv, (const char *)kp, klen, SvREFCNT_inc_simple_NN(alias), 0);
    }
    LEAVE_D(s);
}

static SV *pp_helper(pTHX_ dec_t *s, const char *name, SV **args, int nargs, const unsigned char *at);

/* A REGEXP's pattern and modifiers: $slot becomes the qr// reference. */
static void
regexp_item(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    const unsigned char *p;
    size_t n;
    int utf8;
    SV *args[2], *re;
    string_item(aTHX_ s, "regexp pattern", 0, &p, &n, &utf8);
    args[0] = sv_2mortal(str_sv(aTHX_ p, n, utf8));
    string_item(aTHX_ s, "regexp modifiers", 0, &p, &n, &utf8);
    args[1] = sv_2mortal(str_sv(aTHX_ p, n, utf8));
    re = pp_helper(aTHX_ s, "Steriol::Decoder::PP::_regexp_of", args, 2, at);
    sv_setsv(slot, re);
    SvREFCNT_dec(re);
}

static void
refn(pTHX_ dec_t *s, SV *slot)
{
    size_t base = s->npk, k;
    const unsigned char *nat;
    int next, nt;
    while (((next = peek(aTHX_ s)) & 0x7f) == T_PAD) {
        if (next & T_TRACK) pk_push(aTHX_ s, OFF(s, s->p));
        s->p++;
    }
    nat = s->p;
    nt = next & 0x7f;
    if (nt == T_ARRAY || nt == T_HASH) {
        s->p++;
        if (next & T_TRACK) pk_push(aTHX_ s, OFF(s, nat));
        if (nt == T_ARRAY) {
            uint64_t n = rd_count(aTHX_ s, "array count", LEFT(s));
            array(aTHX_ s, slot, n, nat, base);
        }
        else {
            uint64_t n = rd_count(aTHX_ s, "hash count", LEFT(s) / 2);
            hash(aTHX_ s, slot, n, nat, base);
        }
        return;
    }
    if (nt == T_REGEXP && s->sereal) {    /* Sereal: the REGEXP is the referent */
        s->p++;
        if (next & T_TRACK) pk_push(aTHX_ s, OFF(s, nat));
        regexp_item(aTHX_ s, slot, nat);
        for (k = base; k < s->npk; k++) track(aTHX_ s, s->pk[k], slot, K_VALUE);
        s->npk = base;
        return;
    }
    if (nt == T_CANON_UNDEF || nt == T_TRUE || nt == T_FALSE) {
        if ((next & T_TRACK) || s->npk > base) DFAILS(s, nat, "a tracked immortal");
        s->p++;
        sv_setrv_inc(slot, nt == T_CANON_UNDEF ? &PL_sv_undef : nt == T_TRUE ? &PL_sv_yes : &PL_sv_no);
        return;
    }
    {
        SV *inner = newSV(0);
        sv_setrv_noinc(slot, inner);
        for (k = base; k < s->npk; k++) track(aTHX_ s, s->pk[k], inner, K_SLOT);
        item(aTHX_ s, inner, 0, base);
    }
}

static void
float_value(pTHX_ dec_t *s, SV *slot, double x, const unsigned char *at)
{
    if (s->rud1 && (x != x || x == (double)NV_INF || x == -(double)NV_INF))
        DFAILS(s, at, "the rud1 page carries no NaN, and its infinities as POS_INF and NEG_INF");
    sv_setnv(slot, (NV)x);
}

STL_INLINE int
int_tag(int t)
{
    return t <= 0x1f || t == T_VARINT || t == T_ZIGZAG || t == T_NEG_VARINT;
}

STL_INLINE int
uint_tag(int t)
{
    return t <= 0x0f || t == T_VARINT;
}

/* Calls a pure helper of the reference decoder that returns (value) or
 * (undef, message); fails at `at` with the message. Returns the value,
 * owned by the caller. */
static SV *
pp_helper(pTHX_ dec_t *s, const char *name, SV **args, int nargs, const unsigned char *at)
{
    SV *out[2];
    pp_call(aTHX_ name, args, nargs, out, 2);
    if (SvOK(out[1])) {
        SvREFCNT_dec(out[0]);
        dfail(aTHX_ s, at, sv_2mortal(out[1]));
    }
    SvREFCNT_dec(out[1]);
    return out[0];
}

/* The class of an OBJECT(V)/OBJECT(V)_FREEZE at `at`: the key of its
 * record in s->classes. */
static uint64_t
rd_class(pTHX_ dec_t *s, int is_v, const unsigned char *at)
{
    if (s->o->refuse_objects) DFAILS(s, at, "found an object and refuse_objects is set");
    if (is_v) {
        const unsigned char *start = s->p;
        int big;
        uint64_t o = rd_varint(aTHX_ s, &big);
        if (big || !stl_map_find(&s->classes, o))
            DFAIL(s, at, "OBJECTV to offset %" SVf ", which holds no class name",
                  SVfARG(varint_text(aTHX_ start, s->p, big, o)));
        return o;
    }
    {
        const unsigned char *cat = s->p, *kp;
        size_t kn;
        int utf8;
        stl_ent *e;
        string_item(aTHX_ s, "class name", 0, &kp, &kn, &utf8);
        if (!kn) DFAILS(s, cat, "an empty class name");
        e = stl_map_get(&s->classes, OFF(s, cat));
        if (!e) stl_nomem();
        if (e->p) SvREFCNT_dec((SV *)e->p);
        e->p = str_sv(aTHX_ kp, kn, utf8);
        return OFF(s, cat);
    }
}

#define CLASS_SV(s, key) ((SV *)stl_map_find(&(s)->classes, (key))->p)

static void
thaw(pTHX_ dec_t *s, SV *slot, SV *cls, AV *args, const unsigned char *at)
{
    HV *stash = gv_stashsv(cls, 0);
    SSize_t i, n = AvFILLp(args) + 1;
    SV *v, *err;
    int cnt;
    if (!stash || !gv_fetchmeth_pvn(stash, "THAW", 4, -1, 0))
        DFAIL(s, at, "class '%" SVf "' has no THAW method", SVfARG(cls));
    {
        dSP;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, n + 2);
        PUSHs(cls);
        if (s->sereal) mPUSHp("Sereal", 6);
        else mPUSHp("Steriol", 7);
        for (i = 0; i < n; i++) PUSHs(AvARRAY(args)[i] ? AvARRAY(args)[i] : &PL_sv_undef);
        PUTBACK;
        cnt = call_method("THAW", G_SCALAR | G_EVAL);
        SPAGAIN;
        v = cnt ? newSVsv(POPs) : newSV(0);
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    sv_2mortal(v);
    err = ERRSV;
    if (!SvOK(v) && SvTRUE(err)) {
        SV *e = sv_2mortal(newSVpvf("%" SVf, SVfARG(err)));
        STRLEN el = SvCUR(e);
        while (el && isSPACE(SvPVX(e)[el - 1])) el--;
        SvCUR_set(e, el);
        DFAIL(s, at, "THAW of class '%" SVf "' failed: %" SVf, SVfARG(cls), SVfARG(e));
    }
    sv_setsv(slot, v);
}

/* f64 of an integer value: 1 with *x, 0 when it is not a double exactly,
 * -1 when the reference code is to decide (big integers). */
static int
f64_of_int(pTHX_ SV *v, double *x)
{
    if (SvROK(v)) {
        SV *in = SvRV(v);
        const char *name;
        if (!SvOBJECT(in) || SvROK(in))
            return -1;
        name = HvNAME(SvSTASH(in));
        if (!name || strNE(name, "Steriol::Sint"))
            return -1;
        v = in;
    }
    if (!SvIOK(v)) return -1;
    if (SvIsUV(v)) {
        UV u = SvUVX(v);
        double d = (double)u;
        if (d >= 18446744073709551616.0 || (UV)d != u) return 0;
        *x = d;
        return 1;
    }
    {
        IV i = SvIVX(v);
        double d = (double)i;
        if (d >= 9223372036854775808.0 || (IV)d != i) return 0;
        *x = d;
        return 1;
    }
}

/* The magnitude and sign of a plain integer item of at most 64 bits;
 * 0 when the item is something else (nothing is read then). */
static int
r_int(dec_t *s, uint64_t *u, int *neg)
{
    const unsigned char *p = s->p;
    int t;
    if (p >= s->end) return 0;
    t = *p++;
    *neg = 0;
    if (t <= 0x0f) { *u = t; s->p = p; return 1; }
    if (t <= 0x1f) { *u = 32 - t; *neg = 1; s->p = p; return 1; }
    if (t == T_VARINT || t == T_NEG_VARINT) {
        if (stl_varint_get(&p, s->end, u) != STL_VI_OK) return 0;
        if (t == T_NEG_VARINT) { if (!*u) return 0; *neg = 1; }
        s->p = p;
        return 1;
    }
    if (t == T_ZIGZAG) {
        uint64_t z;
        if (stl_varint_get(&p, s->end, &z) != STL_VI_OK) return 0;
        *neg = (int)(z & 1);
        *u = (z & 1) ? (z >> 1) + 1 : z >> 1;
        s->p = p;
        return 1;
    }
    return 0;
}

/* The common f64: an integer or a rational n/2**k that is a double
 * exactly, read at once. 0 (and nothing read) for anything else. */
static int
f64_fast(pTHX_ dec_t *s, SV *slot)
{
    const unsigned char *save = s->p;
    uint64_t u, d;
    int neg, t;
    double x;
    t = *s->p;
    if (t == R_RATIONAL) {
        int k = 0;
        s->p++;
        if (!r_int(s, &u, &neg) || s->p >= s->end) goto no;
        t = *s->p;
        if (t <= 0x0f) { d = t; s->p++; }
        else if (t == T_VARINT) {
            s->p++;
            if (stl_varint_get(&s->p, s->end, &d) != STL_VI_OK) goto no;
        }
        else goto no;
        if (d < 2 || (d & (d - 1)) || !(u & 1) || u > (uint64_t)1 << 53) goto no;
        while ((d >> k) != 1) k++;
        x = ldexp((double)u, -k);
        if (x == 0 || ldexp(x, k) != (double)u) goto no;    /* rounded: no double */
        sv_setnv(slot, neg ? -x : x);
        return 1;
    }
    if (!r_int(s, &u, &neg)) goto no;
    x = (double)u;
    if (x >= 18446744073709551616.0 || (uint64_t)x != u) goto no;
    sv_setnv(slot, neg ? -x : x);
    return 1;
no:
    s->p = save;
    return 0;
}

static void
r_rational(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    int saved = s->plain, b;
    SV *n, *d, *args[2], *q;
    s->plain = 1;
    b = peek(aTHX_ s);
    if (!int_tag(b & 0x7f) || (b & T_TRACK)) DFAILS(s, s->p, "the numerator of a RATIONAL is not an integer");
    n = hold(aTHX_ s);
    item(aTHX_ s, n, 0, s->npk);
    if (!uint_tag(peek(aTHX_ s))) DFAILS(s, s->p, "the denominator of a RATIONAL is not an unsigned integer");
    d = hold(aTHX_ s);
    item(aTHX_ s, d, 0, s->npk);
    s->plain = saved;
    args[0] = n; args[1] = d;
    q = pp_helper(aTHX_ s, "Steriol::Decoder::PP::_rational_of", args, 2, at);
    sv_setsv(slot, q);
    SvREFCNT_dec(q);
    unhold(aTHX_ s, 2);
}

static void
r_exact(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    const unsigned char *start = s->p;
    int big, saved = s->plain;
    uint64_t op = rd_varint(aTHX_ s, &big), n, i;
    HV *ops = get_hv("Steriol::Exact::OP_BY_ID", 0);
    SV **svp = NULL, *name, *x;
    AV *args;
    if (!big && ops) {
        char kb[24];
        int kl = my_snprintf(kb, sizeof kb, "%" UVuf, (UV)op);
        svp = hv_fetch(ops, kb, kl, 0);
    }
    if (!svp || !SvTRUE(*svp) || !SvROK(*svp))
        DFAIL(s, at, "unknown EXACT operation id %" SVf, SVfARG(varint_text(aTHX_ start, s->p, big, op)));
    svp = hv_fetchs((HV *)SvRV(*svp), "name", 0);
    name = svp ? *svp : &PL_sv_undef;
    n = rd_count(aTHX_ s, "EXACT argument count", LEFT(s));
    s->plain = 1;
    enter(aTHX_ s, at);
    args = newAV();
    av_push(s->hold ? s->hold : (s->hold = newAV()), newRV_noinc((SV *)args));
    av_push(args, newSVuv((UV)op));
    for (i = 1; i <= n; i++) {
        const unsigned char *aat = s->p;
        int k = peek(aTHX_ s) & 0x7f;
        SV *v = newSV(0);
        av_push(args, v);
        item(aTHX_ s, v, 0, s->npk);
        if (!int_tag(k) && k != R_RATIONAL && k != R_EXACT)
            DFAIL(s, aat, "argument %" UVuf " of %" SVf " is %s, not an integer, RATIONAL or EXACT",
                  (UV)i, SVfARG(name), tag_name(aTHX_ s, k));
    }
    LEAVE_D(s);
    s->plain = saved;
    x = pp_helper(aTHX_ s, "Steriol::Decoder::PP::_exact_of", AvARRAY(args), (int)(AvFILLp(args) + 1), at);
    sv_setsv(slot, x);
    SvREFCNT_dec(x);
    unhold(aTHX_ s, 1);
}

static void
r_typed(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    const unsigned char *kp;
    size_t kn;
    int utf8, k, f64;
    SV *v;
    string_item(aTHX_ s, "type name", SI_UTF8, &kp, &kn, &utf8);
    if (!kn) DFAILS(s, at, "an empty type name");
    f64 = kn == 3 && memEQ(kp, "f64", 3);
    enter(aTHX_ s, at);
    k = peek(aTHX_ s) & 0x7f;
    if (f64 && (int_tag(k) || k == R_RATIONAL) && f64_fast(aTHX_ s, slot)) { LEAVE_D(s); return; }
    {
        SV *name = sv_2mortal(str_sv(aTHX_ kp, kn, 1));
        v = hold(aTHX_ s);
        item(aTHX_ s, v, 0, s->npk);
        LEAVE_D(s);
        if (f64 && (int_tag(k) || k == R_RATIONAL)) {
            double x;
            int r = k == R_RATIONAL ? -1 : f64_of_int(aTHX_ v, &x);
            if (r > 0) { sv_setnv(slot, x); unhold(aTHX_ s, 1); return; }
            if (r < 0) {
                SV *out[1], *arg = v;
                if (SvROK(v) && SvOBJECT(SvRV(v))) {
                    const char *name = HvNAME(SvSTASH(SvRV(v)));
                    if (name && strEQ(name, "Steriol::Sint"))
                        arg = SvRV(v);
                }
                pp_call(aTHX_ "Steriol::Decoder::PP::_double_of_exact", &arg, 1, out, 1);
                if (SvOK(out[0])) {
                    sv_setsv(slot, out[0]);
                    SvREFCNT_dec(out[0]);
                    unhold(aTHX_ s, 1);
                    return;
                }
                SvREFCNT_dec(out[0]);
            }
        }
        {
            HV *hv = newHV();
            (void)hv_stores(hv, "type", SvREFCNT_inc_simple_NN(name));
            (void)hv_stores(hv, "value", newSVsv(v));
            sv_setrv_noinc(slot, (SV *)hv);
            sv_bless(slot, gv_stashpvs("Steriol::Typed", GV_ADD));
        }
        unhold(aTHX_ s, 1);
    }
}

static void
r_state(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    const unsigned char *kp;
    size_t kn;
    int utf8, k;
    SV *args[4], *st;
    string_item(aTHX_ s, "state name", SI_UTF8, &kp, &kn, &utf8);
    args[0] = hold(aTHX_ s);
    set_string(aTHX_ args[0], kp, kn, 1);
    enter(aTHX_ s, at);
    k = peek(aTHX_ s) & 0x7f;
    args[1] = hold(aTHX_ s);
    item(aTHX_ s, args[1], 0, s->npk);
    if (SvOK(args[1]) && k != T_ARRAYREF_0 + 3)
        DFAILS(s, at, "the origin of a STATE is not UNDEF or [file, line, column]");
    k = peek(aTHX_ s) & 0x7f;
    args[2] = hold(aTHX_ s);
    item(aTHX_ s, args[2], 0, s->npk);
    if (!(k == T_UNDEF || (k == T_STR_UTF8 && !SvROK(args[2]))))
        DFAILS(s, at, "the message id of a STATE is not UNDEF or STR_UTF8");
    args[3] = hold(aTHX_ s);
    item(aTHX_ s, args[3], 0, s->npk);
    LEAVE_D(s);
    st = pp_helper(aTHX_ s, "Steriol::Decoder::PP::_state_of", args, 4, at);
    sv_setsv(slot, st);
    SvREFCNT_dec(st);
    unhold(aTHX_ s, 4);
}

static void
r_packed(pTHX_ dec_t *s, SV *slot, const unsigned char *at)
{
    const unsigned char *kp, *bytes;
    size_t kn;
    int utf8;
    HV *types = get_hv("Steriol::Packed::TYPES", 0), *hv;
    SV **svp = NULL, **szp = NULL;
    UV size;
    uint64_t n;
    string_item(aTHX_ s, "packed element type", SI_UTF8, &kp, &kn, &utf8);
    if (types && kn <= I32_MAX) svp = hv_fetch(types, (const char *)kp, -(I32)kn, 0);
    if (!svp || !SvROK(*svp) || SvTYPE(SvRV(*svp)) != SVt_PVAV
        || !(szp = av_fetch((AV *)SvRV(*svp), 1, 0)) || !(size = SvUV(*szp)))
        DFAIL(s, at, "unknown packed element type '%" SVf "'", SVfARG(sv_2mortal(str_sv(aTHX_ kp, kn, 1))));
    n = rd_count(aTHX_ s, "packed count", LEFT(s) / size);
    bytes = rd_bytes(aTHX_ s, (size_t)(n * size), "packed block");
    hv = newHV();
    (void)hv_stores(hv, "type", str_sv(aTHX_ kp, kn, 1));
    (void)hv_stores(hv, "count", newSVuv((UV)n));
    (void)hv_stores(hv, "bytes", newSVpvn((const char *)bytes, (STRLEN)(n * size)));
    sv_setrv_noinc(slot, (SV *)hv);
    sv_bless(slot, gv_stashpvs("Steriol::Packed", GV_ADD));
}

/* CHUNKED_BINARY and CHUNKED_STR_UTF8: a count, then that many BINARY or
 * STR_UTF8 items, joined. */
static void
r_chunked(pTHX_ dec_t *s, SV *slot, int t, const unsigned char *at)
{
    int want = t == R_CHUNKED_STR ? T_STR_UTF8 : T_BINARY;
    uint64_t n = rd_count(aTHX_ s, "chunk count", LEFT(s) / 2), i;
    SV *str = hold(aTHX_ s);
    size_t total = 0;
    sv_setpvs(str, "");
    for (i = 1; i <= n; i++) {
        const unsigned char *cat = s->p, *p;
        size_t cn;
        int utf8;
        int tag = rd_byte(aTHX_ s);
        if (tag != want)
            DFAIL(s, cat, "chunk %" UVuf " of %s is not %s", (UV)i, tag_name(aTHX_ s, t),
                  want == T_STR_UTF8 ? "STR_UTF8" : "BINARY");
        rd_string(aTHX_ s, tag, cat, &p, &cn, &utf8);
        sv_catpvn(str, (const char *)p, cn);
        total += cn;
    }
    if (s->o->max_string && total > (size_t)s->o->max_string)
        DFAIL(s, at, "string of %" UVuf " bytes is longer than max_string_length (%" IVdf ")",
              (UV)total, s->o->max_string);
    string_value(aTHX_ s, slot, (const unsigned char *)SvPVX(str), SvCUR(str), want == T_STR_UTF8);
    unhold(aTHX_ s, 1);
}

static void
r_item(pTHX_ dec_t *s, SV *slot, int t, const unsigned char *at)
{
    switch (t) {
    case R_RATIONAL: r_rational(aTHX_ s, slot, at); return;
    case R_SPAN: DFAILS(s, at, "SPAN outside a compressed-spans (mode 1) document");
    case R_POS_INF: sv_setnv(slot, NV_INF); return;
    case R_NEG_INF: sv_setnv(slot, -NV_INF); return;
    case R_EXACT: r_exact(aTHX_ s, slot, at); return;
    case R_TYPED: r_typed(aTHX_ s, slot, at); return;
    case R_STATE: r_state(aTHX_ s, slot, at); return;
    case R_PACKED: r_packed(aTHX_ s, slot, at); return;
    case R_CHUNKED_BIN:
    case R_CHUNKED_STR: r_chunked(aTHX_ s, slot, t, at); return;
    }
    if (t == T_REFN || t == T_REFP || t == T_ALIAS)
        DFAIL(s, at, "%s: the rud1 page has no references", tag_name(aTHX_ s, t));
    DFAIL(s, at, "reserved tag %s on the rud1 page", tag_name(aTHX_ s, t));
}

static double
le_double(const unsigned char *p)
{
    double d;
    unsigned char b[8];
    memcpy(b, p, 8);
#if BYTEORDER == 0x4321 || BYTEORDER == 0x87654321
    { int i; for (i = 0; i < 4; i++) { unsigned char x = b[i]; b[i] = b[7 - i]; b[7 - i] = x; } }
#endif
    memcpy(&d, b, 8);
    return d;
}

static SV *
item_(pTHX_ dec_t *s, SV *slot, int in_slot, size_t base)
{
    const unsigned char *at, *start;
    int tag, t, big;
    uint64_t u;
    size_t m;
    if (STL_UNLIKELY(s->p >= s->end)) DFAILS(s, s->p, "truncated document");
    at = s->p;
    tag = *s->p++;
    while (STL_UNLIKELY((tag & 0x7f) == T_PAD)) {
        if (tag & T_TRACK) {
            if (s->rud1) DFAILS(s, at, "the rud1 page has no tracked items");
            pk_push(aTHX_ s, OFF(s, at));
            track(aTHX_ s, OFF(s, at), slot, K_SLOT);
        }
        at = s->p;
        tag = rd_byte(aTHX_ s);
    }
    t = tag & 0x7f;
    if (tag & T_TRACK) {
        if (s->rud1) DFAILS(s, at, "the rud1 page has no tracked items");
        pk_push(aTHX_ s, OFF(s, at));
        track(aTHX_ s, OFF(s, at), slot, K_SLOT);
    }
    if (t <= 0x0f) { sv_setiv(slot, t); return NULL; }
    if (t <= 0x1f) { sv_setiv(slot, t - 32); return NULL; }
    if (t >= T_SHORT_BINARY || t == T_BINARY || t == T_STR_UTF8) {
        const unsigned char *p;
        size_t n;
        int utf8;
        rd_string(aTHX_ s, t, at, &p, &n, &utf8);
        string_value(aTHX_ s, slot, p, n, utf8);
        return NULL;
    }
    if (t >= T_ARRAYREF_0 && t < T_HASHREF_0) { array(aTHX_ s, slot, t - T_ARRAYREF_0, at, s->npk); return NULL; }
    if (t >= T_HASHREF_0) { hash(aTHX_ s, slot, t - T_HASHREF_0, at, s->npk); return NULL; }
    switch (t) {
    case T_VARINT:
        start = s->p;
        u = rd_varint(aTHX_ s, &big);
        if (big) sv_setsv(slot, sv_2mortal(big_varint(aTHX_ start, s->p, 0)));
        else sv_setuv(slot, (UV)u);
        return NULL;
    case T_ZIGZAG: {
        SV *v;
        start = s->p;
        u = rd_varint(aTHX_ s, &big);
        if (!s->rud1 || s->plain) {
            if (big) sv_setsv(slot, sv_2mortal(big_varint(aTHX_ start, s->p, 2)));
            else sv_setiv(slot, (u & 1) ? -(IV)(u >> 1) - 1 : (IV)(u >> 1));
            return NULL;
        }
        v = big ? big_varint(aTHX_ start, s->p, 2) : newSViv((u & 1) ? -(IV)(u >> 1) - 1 : (IV)(u >> 1));
        sv_setrv_noinc(slot, v);
        sv_bless(slot, stash_of(aTHX_ &s->st_sint, "Steriol::Sint"));
        return NULL;
    }
    case T_NEG_VARINT:
        start = s->p;
        u = rd_varint(aTHX_ s, &big);
        if (!big && !u) DFAILS(s, at, "NEG_VARINT of 0");
        if (big || u > (uint64_t)IV_MAX + 1) sv_setsv(slot, sv_2mortal(big_varint(aTHX_ start, s->p, 1)));
        else sv_setiv(slot, u == (uint64_t)IV_MAX + 1 ? IV_MIN : -(IV)u);
        return NULL;
    case T_FLOAT: {
        float f;
        unsigned char b[4];
        memcpy(b, rd_bytes(aTHX_ s, 4, "FLOAT"), 4);
#if BYTEORDER == 0x4321 || BYTEORDER == 0x87654321
        { unsigned char x = b[0]; b[0] = b[3]; b[3] = x; x = b[1]; b[1] = b[2]; b[2] = x; }
#endif
        memcpy(&f, b, 4);
        float_value(aTHX_ s, slot, (double)f, at);
        return NULL;
    }
    case T_DOUBLE:
        float_value(aTHX_ s, slot, le_double(rd_bytes(aTHX_ s, 8, "DOUBLE")), at);
        return NULL;
    case T_FLOAT_128: {
        SV *arg = sv_2mortal(newSVpvn((const char *)rd_bytes(aTHX_ s, 16, "FLOAT_128"), 16)), *out[1];
        pp_call(aTHX_ "Steriol::Decoder::PP::_binary128", &arg, 1, out, 1);
        sv_2mortal(out[0]);
        float_value(aTHX_ s, slot, (double)SvNV(out[0]), at);
        return NULL;
    }
    case T_UNDEF:
        return NULL;
    case T_COPY: {
        const unsigned char *p;
        size_t n;
        int utf8;
        copy_string(aTHX_ s, at, &p, &n, &utf8);
        string_value(aTHX_ s, slot, p, n, utf8);
        return NULL;
    }
    case T_NO:  sv_setsv(slot, &PL_sv_no);  return NULL;
    case T_YES: sv_setsv(slot, &PL_sv_yes); return NULL;
    case T_ARRAY:
        if (!s->rud1) DFAILS(s, at, "ARRAY not after REFN");
        u = rd_count(aTHX_ s, "array count", LEFT(s));
        array(aTHX_ s, slot, u, at, s->npk);
        return NULL;
    case T_HASH:
        if (!s->rud1) DFAILS(s, at, "HASH not after REFN");
        u = rd_count(aTHX_ s, "hash count", LEFT(s) / 2);
        hash(aTHX_ s, slot, u, at, s->npk);
        return NULL;
    case T_EXTEND: {
        int id;
        if (s->rud1) DFAILS(s, at, "no extended tags are defined on the rud1 page");
        id = rd_byte(aTHX_ s);
        if (id == X_UNDEF_DEADLY) return NULL;
        if (id == X_VSTRING_BIN || id == X_VSTRING_UTF8) {
            uint64_t n = rd_count(aTHX_ s, "v-string length", LEFT(s));
            const unsigned char *p = rd_bytes(aTHX_ s, (size_t)n, "string");
            SV *args[2], *v;
            args[0] = sv_2mortal(newSViv(id));
            args[1] = sv_2mortal(newSVpvn((const char *)p, (STRLEN)n));
            v = pp_helper(aTHX_ s, "Steriol::Decoder::PP::_vstring_of", args, 2, at);
            sv_setsv(slot, v);
            SvREFCNT_dec(v);
            return NULL;
        }
        if (id == X_DECLARE) DFAILS(s, at, "DECLARE after the declaration prefix");
        DFAIL(s, at, "unknown extended tag id 0x%02x", id);
    }
    }
    if (s->rud1) { r_item(aTHX_ s, slot, t, at); return NULL; }
    m = s->npk - base;
    switch (t) {
    case T_REFN:
        enter(aTHX_ s, at);
        refn(aTHX_ s, slot);
        LEAVE_D(s);
        return NULL;
    case T_REFP: {
        stl_ent *e;
        start = s->p;
        u = rd_varint(aTHX_ s, &big);
        e = big ? NULL : stl_map_find(&s->tracked, u);
        if (!e)
            DFAIL(s, at, "REFP to offset %" SVf ", which holds no tracked item",
                  SVfARG(varint_text(aTHX_ start, s->p, big, u)));
        if (e->a == K_VALUE) sv_setsv(slot, (SV *)e->p);
        else sv_setrv_inc(slot, (SV *)e->p);
        return NULL;
    }
    case T_ALIAS: {
        stl_ent *e;
        if (!in_slot) DFAILS(s, at, "ALIAS outside an array or hash value");
        if (m) DFAILS(s, at, "a tracked ALIAS");
        start = s->p;
        u = rd_varint(aTHX_ s, &big);
        e = big ? NULL : stl_map_find(&s->tracked, u);
        if (!e)
            DFAIL(s, at, "ALIAS to offset %" SVf ", which holds no tracked item",
                  SVfARG(varint_text(aTHX_ start, s->p, big, u)));
        if (e->a != K_SLOT) DFAIL(s, at, "ALIAS to offset %" UVuf ", which is not a value slot", (UV)u);
        return (SV *)e->p;
    }
    case T_WEAKEN:
        {   /* PAD bytes belong to the item after them */
            const unsigned char *q = s->p;
            while (q < s->end && (*q & 0x7f) == T_PAD) q++;
            if (q < s->end && (*q & 0x7f) == T_WEAKEN) DFAILS(s, at, "WEAKEN of a WEAKEN");
        }
        enter(aTHX_ s, at);
        item(aTHX_ s, slot, 0, s->npk);
        LEAVE_D(s);
        if (!SvROK(slot)) DFAILS(s, at, "WEAKEN of something that is not a reference");
        if (s->nweak == s->capweak) {
            size_t nc = s->capweak ? s->capweak * 2 : 16;
            SV **nw = (SV **)realloc(s->weak, nc * sizeof(SV *));
            const unsigned char **na;
            if (!nw) stl_nomem();
            s->weak = nw;
            na = (const unsigned char **)realloc(s->weakat, nc * sizeof(*na));
            if (!na) stl_nomem();
            s->weakat = na;
            s->capweak = nc;
        }
        s->weak[s->nweak] = SvREFCNT_inc_simple_NN(slot);
        s->weakat[s->nweak++] = at;
        return NULL;
    case T_OBJECT:
    case T_OBJECTV: {
        uint64_t key = rd_class(aTHX_ s, t == T_OBJECTV, at);
        SV *cls;
        enter(aTHX_ s, at);
        item(aTHX_ s, slot, 0, s->npk);
        LEAVE_D(s);
        cls = CLASS_SV(s, key);
        if (!SvROK(slot))
            DFAIL(s, at, "OBJECT of class '%" SVf "' applied to something that is not a reference", SVfARG(cls));
        if (SvREADONLY(SvRV(slot)) && !s->o->no_bless)
            DFAIL(s, at, "OBJECT of class '%" SVf "' applied to a reference to a read-only value", SVfARG(cls));
        if (!s->o->no_bless) sv_bless(slot, gv_stashsv(cls, GV_ADD));
        return NULL;
    }
    case T_OBJECT_FREEZE:
    case T_OBJECTV_FREEZE: {
        uint64_t key = rd_class(aTHX_ s, t == T_OBJECTV_FREEZE, at);
        SV *args, *cls;
        stl_ent *ae;
        /* a tracked ARRAY of the FREEZE results is the object (as in Sereal) */
        uint64_t aoff = s->p < s->end && (*s->p & 0x7f) == T_REFN ? OFF(s, s->p + 1) : 0;
        args = hold(aTHX_ s);
        enter(aTHX_ s, at);
        item(aTHX_ s, args, 0, s->npk);
        LEAVE_D(s);
        cls = CLASS_SV(s, key);
        if (!SvROK(args) || SvOBJECT(SvRV(args)) || SvTYPE(SvRV(args)) != SVt_PVAV)
            DFAIL(s, at, "the frozen data of class '%" SVf "' is not an array reference", SVfARG(cls));
        if (s->o->no_bless) sv_setsv(slot, args);
        else if (s->o->no_thaw) {
            av_push((AV *)SvRV(args), newSVsv(cls));
            sv_setsv(slot, args);
            sv_bless(slot, gv_stashpvs("Steriol::Decoder::THAW_args", GV_ADD));
        }
        else thaw(aTHX_ s, slot, cls, (AV *)SvRV(args), at);
        if (aoff && (ae = stl_map_find(&s->tracked, aoff)) != NULL) track(aTHX_ s, aoff, slot, K_VALUE);
        unhold(aTHX_ s, 1);
        return NULL;
    }
    case T_REGEXP:
        regexp_item(aTHX_ s, slot, at);
        return NULL;
    case T_CANON_UNDEF:
        return NULL;
    case T_TRUE:  sv_setsv(slot, &PL_sv_yes); return NULL;
    case T_FALSE: sv_setsv(slot, &PL_sv_no);  return NULL;
    case T_LONG_DOUBLE:
        if (!s->ld_have) DFAILS(s, at, "LONG_DOUBLE without a LONG_DOUBLE declaration");
        if (s->ld_fmt != 1 || s->ld_size != 8)
            DFAIL(s, at, "LONG_DOUBLE of format 0x%02x and %d bytes does not match this perl (IEEE binary64, 8 bytes, little endian)",
                  s->ld_fmt, s->ld_size);
        sv_setnv(slot, (NV)le_double(rd_bytes(aTHX_ s, 8, "LONG_DOUBLE")));
        return NULL;
    }
    DFAIL(s, at, "reserved tag %s", tag_name(aTHX_ s, t));
    return NULL;
}

/* The declaration prefix of a Perl-page body. */
static void
declarations(pTHX_ dec_t *s)
{
    while (LEFT(s) >= 2 && s->p[0] == T_EXTEND && s->p[1] == X_DECLARE) {
        const unsigned char *at = s->p, *stop, *start;
        uint64_t len, kind;
        int big;
        s->p += 2;
        len = rd_count(aTHX_ s, "declaration length", LEFT(s));
        stop = s->p + len;
        start = s->p;
        kind = rd_varint(aTHX_ s, &big);
        if (big || kind != 1)
            DFAIL(s, at, "unknown declaration kind %" SVf, SVfARG(varint_text(aTHX_ start, s->p, big, kind)));
        if (s->ld_have) DFAILS(s, at, "a second LONG_DOUBLE declaration");
        if (len != 3) DFAILS(s, at, "a LONG_DOUBLE declaration is 3 bytes long");
        s->ld_fmt = rd_byte(aTHX_ s);
        s->ld_size = rd_byte(aTHX_ s);
        s->ld_have = 1;
        if (s->p != stop) DFAILS(s, at, "declaration length mismatch");
    }
}

/* Decodes one body, [start, end): the root (owned by the caller) and
 * where it stopped. */
static SV *
dec_body(pTHX_ dec_t *s, const unsigned char *start, const unsigned char *end, int stream, size_t *stop)
{
    SV *root;
    size_t i;
    dec_reset(aTHX_ s);
    s->p = start;
    s->end = end;
    s->depth = 0;
    s->plain = 0;
    if (start >= end) DFAILS(s, start, "empty document body");
    if (!s->rud1 && (!s->sereal || s->sereal >= 7)) declarations(aTHX_ s);
    s->base = s->p;
    s->nsbits = (size_t)(end - s->base) / SB_SPAN + 1;
    if (s->nsbits <= sizeof s->sbtop / sizeof s->sbtop[0]) {
        s->sbits = s->sbtop;
        memset(s->sbtop, 0, s->nsbits * sizeof s->sbtop[0]);
    }
    else s->sbits = (unsigned char **)calloc(s->nsbits, sizeof(unsigned char *));
    if (!s->sbits) stl_nomem();
    root = s->root = newSV(0);
    item(aTHX_ s, root, 0, 0);
    if (!stream && s->p != s->end) DFAILS(s, s->p, "bytes after the root value");
    for (i = 0; i < s->tracked.cap; i++)
        if (s->tracked.t[i].key) SvREFCNT_dec((SV *)s->tracked.t[i].p);
    stl_map_free(&s->tracked);
    for (i = 0; i < s->nweak; i++) {
        SV *w = s->weak[i];
        if (!SvWEAKREF(w)) sv_rvweaken(w);
        if (!SvOK(w) && !s->sereal)    /* Sereal leaves undef there */
            DFAILS(s, s->weakat[i], "a weak reference whose referent nothing else in the document holds");
    }
    *stop = (size_t)(s->p - s->buf);
    s->root = NULL;
    dec_reset(aTHX_ s);
    return sv_2mortal(root);
}

#define DEC_OK      0
#define DEC_HANDOFF 1

/* Decodes the document at buf[0 .. len): DEC_OK with *data, *header and
 * *consumed set, or DEC_HANDOFF when the reference code is to do it (its
 * page or a broken document head: decided before anything runs). */
static int
decode_doc(pTHX_ const dec_opt *o, const unsigned char *buf, size_t len, int want_body, int want_header,
           int stream, SV **data, SV **header, size_t *consumed)
{
    dec_t *s;
    const unsigned char *p = buf, *end = buf + len, *sstart;
    uint64_t slen;
    int page, bits = 0, sereal = 0;
    *data = *header = NULL;
    *consumed = 0;
    if (len < 6) return DEC_HANDOFF;
    if (!memcmp(buf, "=\xF3tl\x01", 5)) {
        page = buf[5];
        if (page != PAGE_PERL && page != PAGE_RUD1) return DEC_HANDOFF;
        p = buf + 6;
    }
    else if ((!memcmp(buf, "=\xF3rl", 4) && buf[4] >= 3 && buf[4] <= 7) || !memcmp(buf, "=srl\x02", 5)) {
        /* Sereal, raw, protocol 2 to 7 (1 counts its offsets otherwise) */
        sereal = buf[4];
        page = PAGE_PERL;
        p = buf + 5;
    }
    else return DEC_HANDOFF;
    if (stl_varint_get(&p, end, &slen) != STL_VI_OK || slen > (uint64_t)(end - p)) return DEC_HANDOFF;
    sstart = p;
    if (slen) {
        bits = *p;
        if (!sereal && ((bits & 0xfe) || (!(bits & 1) && slen > 1))) return DEC_HANDOFF;
    }
    ENTER;
    {
        dMY_CXT;
        if ((s = (dec_t *)MY_CXT.dec_spare) != NULL) {
            MY_CXT.dec_spare = NULL;
            s->depth = 0; s->plain = 0;
            s->st_sint = s->st_bytes = s->st_ordered = NULL;
        }
        else Newxz(s, 1, dec_t);
    }
    SAVEDESTRUCTOR_X(dec_free_destructor, s);
    s->o = o;
    s->buf = buf;
    s->rud1 = page == PAGE_RUD1;
    s->sereal = sereal;
    s->vutf8 = s->rud1 || o->validate_utf8;
    s->ordered = o->ordered_set ? o->ordered : s->rud1;
    if (slen && (bits & 1) && want_header) {
        size_t stop;
        *header = dec_body(aTHX_ s, p + 1, sstart + slen, 0, &stop);
    }
    p = sstart + slen;
    if (want_body) *data = dec_body(aTHX_ s, p, end, stream, consumed);
    LEAVE;
    return DEC_OK;
}

/* ------------------------------------------------------------------ */
/* Glue                                                               */
/* ------------------------------------------------------------------ */

static SV *
call_pp(pTHX_ const char *name, SV **args, int nargs, I32 flags, int *n)
{
    dSP;
    int i;
    PUSHMARK(SP);
    EXTEND(SP, nargs);
    for (i = 0; i < nargs; i++) PUSHs(args[i]);
    PUTBACK;
    *n = call_pv(name, flags);
    return NULL;
}

static const enc_opt *
enc_opts(pTHX_ SV *self)
{
    dMY_CXT;
    HE *he;
    SV *sv;
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV) return NULL;
    he = hv_fetch_ent((HV *)SvRV(self), MY_CXT.k_xs, 0, 0);
    if (!he || !SvPOK(sv = HeVAL(he)) || SvCUR(sv) != sizeof(enc_opt)) return NULL;
    {
        const enc_opt *o = (const enc_opt *)SvPVX(sv);
        return o->magic == ENC_MAGIC ? o : NULL;
    }
}

static const dec_opt *
dec_opts(pTHX_ SV *self)
{
    dMY_CXT;
    HE *he;
    SV *sv;
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV) return NULL;
    he = hv_fetch_ent((HV *)SvRV(self), MY_CXT.k_xs, 0, 0);
    if (!he || !SvPOK(sv = HeVAL(he)) || SvCUR(sv) != sizeof(dec_opt)) return NULL;
    {
        const dec_opt *o = (const dec_opt *)SvPVX(sv);
        return o->magic == DEC_MAGIC ? o : NULL;
    }
}

/* The bytes of a document argument, downgraded; NULL when that is not
 * possible (the reference code then gives the error). */
static const unsigned char *
doc_bytes(pTHX_ SV *blob, STRLEN *len)
{
    if (!SvOK(blob) || SvROK(blob) || SvGMAGICAL(blob)) return NULL;
    if (!SvPOK(blob)) return NULL;
    if (SvUTF8(blob)) {
        SV *c = sv_2mortal(newSVsv(blob));
        if (!sv_utf8_downgrade(c, 1)) return NULL;
        *len = SvCUR(c);
        return (const unsigned char *)SvPVX(c);
    }
    *len = SvCUR(blob);
    return (const unsigned char *)SvPVX(blob);
}

static void
readonly_pass(pTHX_ const dec_opt *o, SV *root)
{
    SV *args[3];
    int n;
    if (!root || !(o->set_readonly || o->set_readonly_scalars)) return;
    args[0] = root;
    args[1] = o->set_readonly ? &PL_sv_no : &PL_sv_yes;
    args[2] = sv_2mortal(newRV_noinc((SV *)newHV()));
    ENTER;
    SAVETMPS;
    call_pp(aTHX_ "Steriol::Decoder::PP::_readonly", args, 3, G_DISCARD, &n);
    FREETMPS;
    LEAVE;
}

MODULE = Steriol::XS    PACKAGE = Steriol::XS

PROTOTYPES: DISABLE

BOOT:
{
    MY_CXT_INIT;
    Zero(&MY_CXT, 1, my_cxt_t);
    MY_CXT.k_xs = newSVpvs_share("_xs");
    MY_CXT.k_consumed = newSVpvs_share("_consumed");
    call_atexit(dec_spare_free, NULL);
}

void
CLONE(...)
  CODE:
  {
    MY_CXT_CLONE;
    Zero(&MY_CXT, 1, my_cxt_t);
    MY_CXT.k_xs = newSVpvs_share("_xs");
    MY_CXT.k_consumed = newSVpvs_share("_consumed");
    call_atexit(dec_spare_free, NULL);
    PERL_UNUSED_VAR(items);
  }

SV *
_enc_opts(SV *self)
  CODE:
  {
    enc_opt o;
    HV *hv;
    SV **svp;
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV) croak("Steriol: internal: not an encoder");
    hv = (HV *)SvRV(self);
    Zero(&o, 1, enc_opt);
    o.magic = ENC_MAGIC;
    o.page = (int)opt_iv(aTHX_ hv, "page", 0);
    o.sort_keys = (int)opt_iv(aTHX_ hv, "sort_keys", 0);
    o.canonical_refs = opt_true(aTHX_ hv, "canonical_refs");
    o.no_shared_hashkeys = opt_true(aTHX_ hv, "no_shared_hashkeys");
    o.dedupe = opt_true(aTHX_ hv, "dedupe_strings");
    o.aliased = opt_true(aTHX_ hv, "aliased_dedupe_strings");
    o.croak_on_bless = opt_true(aTHX_ hv, "croak_on_bless");
    o.refuse_objects = opt_true(aTHX_ hv, "refuse_objects");
    o.no_bless = opt_true(aTHX_ hv, "no_bless_objects");
    o.freeze_cb = opt_true(aTHX_ hv, "freeze_callbacks");
    o.undef_unknown = opt_true(aTHX_ hv, "undef_unknown");
    o.stringify_unknown = opt_true(aTHX_ hv, "stringify_unknown");
    o.warn_unknown = opt_iv(aTHX_ hv, "warn_unknown", 0);
    o.maxd = opt_iv(aTHX_ hv, "max_recursion_depth", 10000);
    o.chunk = (UV)opt_iv(aTHX_ hv, "chunk_size", 1048576);
    o.sereal = opt_true(aTHX_ hv, "sereal");
    svp = hv_fetchs(hv, "threads", 0);
    o.threads = resolve_threads(aTHX_ svp ? *svp : NULL);
    RETVAL = newSVpvn((const char *)&o, sizeof o);
  }
  OUTPUT:
    RETVAL

SV *
_dec_opts(SV *self)
  CODE:
  {
    dec_opt o;
    HV *hv;
    SV **svp;
    if (!SvROK(self) || SvTYPE(SvRV(self)) != SVt_PVHV) croak("Steriol: internal: not a decoder");
    hv = (HV *)SvRV(self);
    Zero(&o, 1, dec_opt);
    o.magic = DEC_MAGIC;
    o.refuse_objects = opt_true(aTHX_ hv, "refuse_objects");
    o.no_bless = opt_true(aTHX_ hv, "no_bless_objects");
    o.no_thaw = opt_true(aTHX_ hv, "no_thaw_objects");
    svp = hv_fetchs(hv, "ordered_hashes", 0);
    if (svp && SvOK(*svp)) { o.ordered_set = 1; o.ordered = SvTRUE(*svp); }
    o.set_readonly = opt_true(aTHX_ hv, "set_readonly");
    o.set_readonly_scalars = opt_true(aTHX_ hv, "set_readonly_scalars");
    o.incremental = opt_true(aTHX_ hv, "incremental");
    o.validate_utf8 = opt_true(aTHX_ hv, "validate_utf8");
    o.maxd = opt_iv(aTHX_ hv, "max_recursion_depth", 10000);
    o.max_hash = opt_iv(aTHX_ hv, "max_num_hash_entries", 0);
    o.max_array = opt_iv(aTHX_ hv, "max_num_array_entries", 0);
    o.max_string = opt_iv(aTHX_ hv, "max_string_length", 0);
    svp = hv_fetchs(hv, "threads", 0);
    o.threads = resolve_threads(aTHX_ svp ? *svp : NULL);
    RETVAL = newSVpvn((const char *)&o, sizeof o);
  }
  OUTPUT:
    RETVAL

void
_stats()
  PPCODE:
  {
    dMY_CXT;
    EXTEND(SP, 4);
    mPUSHi(MY_CXT.enc_handoff);
    mPUSHi(MY_CXT.enc_error);
    mPUSHi(MY_CXT.dec_handoff);
    mPUSHi(MY_CXT.dec_error);
  }

void
_reset_stats()
  CODE:
  {
    dMY_CXT;
    MY_CXT.enc_handoff = MY_CXT.enc_error = MY_CXT.dec_handoff = MY_CXT.dec_error = 0;
  }

int
_threads_built()
  CODE:
#ifdef STERIOL_NO_THREADS
    RETVAL = 0;
#else
    RETVAL = 1;
#endif
  OUTPUT:
    RETVAL

MODULE = Steriol::XS    PACKAGE = Steriol::Encoder::XS

void
encode(SV *self, SV *data, SV *header = NULL)
  PPCODE:
  {
    const enc_opt *o = enc_opts(aTHX_ self);
    if (o && (o->page == PAGE_PERL || o->page == PAGE_RUD1)) {
        ST(0) = encode_doc(aTHX_ o, data, header);
        XSRETURN(1);
    }
    STAT_INC(enc_handoff);
    {
        SV *args[3];
        int n;
        args[0] = self; args[1] = data; args[2] = header;
        PUTBACK;
        call_pp(aTHX_ "Steriol::Encoder::PP::encode", args, header ? 3 : 2, G_SCALAR, &n);
        SPAGAIN;
        XSRETURN(n);
    }
  }

MODULE = Steriol::XS    PACKAGE = Steriol::Decoder::XS

void
_decode(SV *self, SV *blob, SV *wbsv, SV *whsv, SV *offsv = NULL, SV *streamsv = NULL)
  PPCODE:
  {
    const dec_opt *o = dec_opts(aTHX_ self);
    STRLEN len = 0, off = 0;
    const unsigned char *buf = NULL;
    SV *data = NULL, *header = NULL;
    size_t consumed = 0;
    int st = DEC_HANDOFF;
    int want_body = SvTRUE(wbsv), want_header = SvTRUE(whsv);
    int stream = streamsv && SvTRUE(streamsv);
    if (offsv && SvOK(offsv)) off = (STRLEN)SvUV(offsv);
    if (o) buf = doc_bytes(aTHX_ blob, &len);
    if (buf && off <= len)
        st = decode_doc(aTHX_ o, buf + off, len - off, want_body, want_header, stream,
                        &data, &header, &consumed);
    if (st == DEC_OK) {
        readonly_pass(aTHX_ o, header);
        if (want_body) readonly_pass(aTHX_ o, data);
        EXTEND(SP, 3);
        PUSHs(data ? data : &PL_sv_undef);
        PUSHs(header ? header : &PL_sv_undef);
        mPUSHu(consumed);
        XSRETURN(3);
    }
    STAT_INC(dec_handoff);
    {
        SV *args[6];
        int n;
        args[0] = self; args[1] = blob;
        args[2] = wbsv;
        args[3] = whsv;
        args[4] = offsv ? offsv : sv_2mortal(newSViv(0));
        args[5] = sv_2mortal(newSViv(stream));
        PUTBACK;
        call_pp(aTHX_ "Steriol::Decoder::PP::_decode", args, 6, G_LIST, &n);
        SPAGAIN;
        XSRETURN(n);
    }
  }

void
decode(SV *self, SV *blob, ...)
  PPCODE:
  {
    const dec_opt *o = dec_opts(aTHX_ self);
    STRLEN len = 0;
    const unsigned char *buf = NULL;
    SV *data = NULL, *header = NULL;
    size_t consumed = 0;
    int st = DEC_HANDOFF;
    if (o && !o->incremental) buf = doc_bytes(aTHX_ blob, &len);
    if (buf) st = decode_doc(aTHX_ o, buf, len, 1, 0, 0, &data, &header, &consumed);
    if (st == DEC_OK) {
        readonly_pass(aTHX_ o, data);
        {
            dMY_CXT;
            HE *he = hv_fetch_ent((HV *)SvRV(self), MY_CXT.k_consumed, 1, 0);
            if (!he) stl_nomem();
            sv_setuv(HeVAL(he), (UV)consumed);
        }
        if (items > 2) sv_setsv(ST(2), data);
        ST(0) = data;
        XSRETURN(1);
    }
    if (o && !o->incremental) STAT_INC(dec_handoff);
    {
        SV *args[3];
        int n, i;
        for (i = 0; i < items && i < 3; i++) args[i] = ST(i);
        PUTBACK;
        call_pp(aTHX_ "Steriol::Decoder::PP::decode", args, items < 3 ? items : 3, G_SCALAR, &n);
        SPAGAIN;
        XSRETURN(n);
    }
  }
