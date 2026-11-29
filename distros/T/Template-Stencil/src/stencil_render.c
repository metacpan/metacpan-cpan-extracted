#include "stencil.h"
#include "stencil_str.h"

#include <stdarg.h>
#include <stdlib.h>

UV stencil_stat_scratch_allocs = 0;

/* ====================================================================
 * Render state
 * ==================================================================== */

#define STENCIL_VF_ESCAPED 0x1u  /* html filter ran; do not re-escape */

typedef struct stencil_val {
    SV     *sv;      /* NULL = undef */
    uint8_t owned;   /* consume must SvREFCNT_dec */
    uint8_t vflags;
} stencil_val;

typedef struct stencil_khent {
    const char *pv;
    STRLEN      len;
    int         utf8;
    SV         *val;
} stencil_khent;

/* Scope names are stored as (bytes, len, hash) rather than name ids:
 * name ids are per-program, and an include shares the caller's scope
 * across program boundaries. The pv points into the owning program's
 * arena, which outlives the render. */
typedef struct stencil_sname {
    const char *pv;
    uint32_t    len;
    uint32_t    hash;
} stencil_sname;

typedef struct stencil_rframe {
    int             is_hash;
    AV             *av;
    HV             *hv;
    stencil_khent  *kh;       /* sorted key/value vector (hash) */
    SV             *key_sv;   /* reused key SV (hash) */
    SSize_t         i, size;
    stencil_sname   name;     /* array var / hash key var */
    stencil_sname   val;      /* hash value var */
    uint32_t        serial;
    SV             *cur;      /* array element / key_sv */
    SV             *cur_val;  /* hash value */
    SV             *agg;      /* the iterated aggregate */
    int             agg_owned;
} stencil_rframe;

typedef struct stencil_rbind {
    stencil_sname name;
    SV           *sv;
    uint32_t      serial;
} stencil_rbind;

#define SNAME_EQ(a, b) \
    ((a).hash == (b).hash && (a).len == (b).len \
     && memcmp((a).pv, (b).pv, (a).len) == 0)

typedef struct stencil_rstate {
    /* current unit (swapped for includes / content) */
    stencil_program     *prog;
    const uint8_t       *code;
    const char          *pool;
    const stencil_cname *names;
    const stencil_cpath *paths;
    const stencil_seg   *segs;
    const stencil_cfilt *filts;      /* current unit's filter table */
    stencil_cache_ent  **incs;       /* current unit's include links */
    const char          *unit_name;
    /* content unit for {% content %} (page under a wrapper) */
    stencil_program     *content_prog;
    stencil_cache_ent  **content_incs;
    const char          *content_name;
    int                  content_done;
    /* filters */
    HV                  *filters;    /* engine's user coderef registry */
    stencil_rx_cache   **rx_cache;   /* engine's data-pattern cache, or NULL */
    SV                  *scratch[2]; /* filter output SVs, round-robin */
    int                  scr_i;
    /* shared render state */
    stencil_buf          buf;
    HV                  *data;
    stencil_val         *stack;
    int32_t              sp;
    stencil_rframe      *frames;
    int32_t              nf;
    stencil_rbind       *binds;
    int32_t              nb;
    uint32_t             serial;
    uint32_t             flags;
    uint32_t             last_path;
    /* error capture: message + the failing unit's name/line */
    char                 errbuf[192];
    int                  failed;
    int                  err_final;
    const char          *err_name;
    uint32_t             err_line;
} stencil_rstate;

static stencil_sname sname_of(const struct stencil_rstate *r, uint32_t id)
{
    const stencil_cname *nm = &r->names[id];
    stencil_sname s;
    s.pv   = r->pool + nm->off;
    s.len  = nm->len;
    s.hash = nm->hash;
    return s;
}

static void set_unit(stencil_rstate *r, stencil_program *prog,
                     stencil_cache_ent **incs, const char *name)
{
    r->prog      = prog;
    r->code      = stencil_prog_code(prog);
    r->pool      = stencil_prog_pool(prog);
    r->names     = stencil_prog_names(prog);
    r->paths     = stencil_prog_paths(prog);
    r->segs      = stencil_prog_segs(prog);
    r->filts     = stencil_prog_filts(prog);
    r->incs      = incs;
    r->unit_name = name;
}

/* ---- small helpers -------------------------------------------------- */

STENCIL_INLINE uint32_t vm_u32(const uint8_t *code, uint32_t *pc)
{
    uint32_t v;
    memcpy(&v, code + *pc, 4);
    *pc += 4;
    return v;
}

struct stencil_rstate;
static stencil_sname sname_of(const struct stencil_rstate *r, uint32_t id);

STENCIL_INLINE void val_release(pTHX_ stencil_val *v)
{
    if (v->owned)
        SvREFCNT_dec_NN(v->sv);
}

static uint32_t line_at(const stencil_program *prog, uint32_t off);

/* First error wins; the message is captured here, the unit name and
 * line are pinned by rfail_here at the failing op so nested-unit
 * errors report the right template. */
static int rerror(stencil_rstate *r, const char *fmt, ...)
{
    va_list ap;
    if (r->failed)
        return 0;
    r->failed = 1;
    va_start(ap, fmt);
    vsnprintf(r->errbuf, sizeof r->errbuf, fmt, ap);
    va_end(ap);
    return 0;
}

static int rfail_here(stencil_rstate *r, uint32_t at)
{
    if (!r->err_final) {
        r->err_final = 1;
        r->err_name  = r->unit_name;
        r->err_line  = line_at(r->prog, at);
    }
    return 0;
}

static int rfail(stencil_rstate *r, uint32_t at, const char *fmt, ...)
{
    va_list ap;
    if (!r->failed) {
        r->failed = 1;
        va_start(ap, fmt);
        vsnprintf(r->errbuf, sizeof r->errbuf, fmt, ap);
        va_end(ap);
    }
    return rfail_here(r, at);
}

static int rfail_path(stencil_rstate *r, uint32_t at, uint32_t pid)
{
    const stencil_cpath *p = &r->paths[pid];
    return rfail(r, at, "undef value for '%.*s'",
                 (int)p->full_len, r->pool + p->full_off);
}

static uint32_t line_at(const stencil_program *prog, uint32_t off)
{
    const stencil_cline *lines = stencil_prog_lines(prog);
    uint32_t lo = 0, hi = prog->n_lines, line = 1;
    while (lo < hi) {
        uint32_t mid = (lo + hi) / 2;
        if (lines[mid].off <= off) {
            line = lines[mid].line;
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return line;
}

/* Perl truth, extended: an unblessed empty array/hash ref is false, so
 * `{% if items %}` guards a loop naturally. */
static int sv_truthy(pTHX_ SV *sv)
{
    if (!sv || !SvOK(sv))
        return 0;
    if (SvROK(sv) && !SvOBJECT(SvRV(sv))) {
        SV *rv = SvRV(sv);
        if (SvTYPE(rv) == SVt_PVAV)
            return av_top_index((AV *)rv) >= 0;
        if (SvTYPE(rv) == SVt_PVHV)
            return HvKEYS((HV *)rv) > 0;
    }
    return SvTRUE(sv);
}

/* ---- hash iteration key vector -------------------------------------- */

static int kh_cmp(const void *pa, const void *pb)
{
    const stencil_khent *a = (const stencil_khent *)pa;
    const stencil_khent *b = (const stencil_khent *)pb;
    STRLEN min = a->len < b->len ? a->len : b->len;
    int    c   = memcmp(a->pv, b->pv, min);
    if (c)
        return c;
    return a->len < b->len ? -1 : a->len > b->len ? 1 : 0;
}

static stencil_khent *kh_collect(pTHX_ HV *hv, SSize_t size, int sorted)
{
    stencil_khent *kh;
    HE            *he;
    SSize_t        n = 0;
    Newx(kh, (size_t)size, stencil_khent);
    stencil_stat_scratch_allocs++;
    hv_iterinit(hv);
    while ((he = hv_iternext(hv)) && n < size) {
        STRLEN len;
        kh[n].pv   = HePV(he, len);
        kh[n].len  = len;
        kh[n].utf8 = HeUTF8(he) ? 1 : 0;
        kh[n].val  = HeVAL(he);
        n++;
    }
    if (sorted)
        qsort(kh, (size_t)n, sizeof *kh, kh_cmp);
    return kh;
}

static void kh_bind(pTHX_ stencil_rframe *f, SSize_t i)
{
    sv_setpvn(f->key_sv, f->kh[i].pv, f->kh[i].len);
    if (f->kh[i].utf8)
        SvUTF8_on(f->key_sv);
    else
        SvUTF8_off(f->key_sv);
    f->cur     = f->key_sv;
    f->cur_val = f->kh[i].val;
}

static void frame_release(pTHX_ stencil_rframe *f)
{
    if (f->kh) {
        Safefree(f->kh);
        f->kh = NULL;
    }
    if (f->key_sv) {
        SvREFCNT_dec_NN(f->key_sv);
        f->key_sv = NULL;
    }
    if (f->agg_owned)
        SvREFCNT_dec(f->agg);
}

/* ---- loop metadata (pure C, no HV) ----------------------------------- */

static SV *loop_meta(pTHX_ const stencil_rframe *f, const char *n,
                     uint32_t len, int *owned)
{
    switch (len) {
    case 3:
        if (memcmp(n, "key", 3) == 0)
            return f->is_hash ? f->cur : NULL;
        if (memcmp(n, "odd", 3) == 0)
            return ((f->i + 1) & 1) ? &PL_sv_yes : &PL_sv_no;
        break;
    case 4:
        if (memcmp(n, "size", 4) == 0) {
            *owned = 1;
            return newSViv((IV)f->size);
        }
        if (memcmp(n, "last", 4) == 0)
            return f->i == f->size - 1 ? &PL_sv_yes : &PL_sv_no;
        if (memcmp(n, "even", 4) == 0)
            return ((f->i + 1) & 1) ? &PL_sv_no : &PL_sv_yes;
        break;
    case 5:
        if (memcmp(n, "index", 5) == 0) {
            *owned = 1;
            return newSViv((IV)f->i);
        }
        if (memcmp(n, "first", 5) == 0)
            return f->i == 0 ? &PL_sv_yes : &PL_sv_no;
        break;
    case 6:
        if (memcmp(n, "index1", 6) == 0) {
            *owned = 1;
            return newSViv((IV)(f->i + 1));
        }
        break;
    }
    return NULL;
}

/* Materialise the frame as a real HV - the only place a loop HV is
 * ever built (capture via `set x = loop`). */
static SV *loop_snapshot(pTHX_ const stencil_rframe *f)
{
    HV *hv = newHV();
    (void)hv_stores(hv, "index",  newSViv((IV)f->i));
    (void)hv_stores(hv, "index1", newSViv((IV)(f->i + 1)));
    (void)hv_stores(hv, "size",   newSViv((IV)f->size));
    (void)hv_stores(hv, "first",  newSVsv(boolSV(f->i == 0)));
    (void)hv_stores(hv, "last",   newSVsv(boolSV(f->i == f->size - 1)));
    (void)hv_stores(hv, "even",   newSVsv(boolSV(((f->i + 1) & 1) == 0)));
    (void)hv_stores(hv, "odd",    newSVsv(boolSV(((f->i + 1) & 1) == 1)));
    if (f->is_hash)
        (void)hv_stores(hv, "key", newSVsv(f->cur));
    return newRV_noinc((SV *)hv);
}

/* ---- path resolution -------------------------------------------------- */

/* One key out of a hash, honouring magic.
 *
 * The fast path is hv_common with the hash this engine precomputed at
 * compile time, and that is what every ordinary hash gets: no key SV, no
 * rehash, one probe.
 *
 * It does not go through tie magic, though, and the way it fails is the
 * problem. A tied hash read that way comes back EMPTY - not an error, not a
 * wrong value, nothing - so a template handed one renders blanks and says
 * nothing about why. That is a trap for any tied hash a caller passes in,
 * and tied hashes are how a caller hands a template something it should not
 * have to materialise up front: a big catalogue, a lazy record, a database
 * row.
 *
 * So: anything magical takes hv_fetch_ent instead, which is the call perl's
 * own $h{k} makes. The cost to everything else is one bit test.
 */
static SV *stencil_hv_get(pTHX_ HV *hv, const char *pv, STRLEN len,
                          U32 hash, int kflags)
{
    if (UNLIKELY(SvRMAGICAL((const SV *)hv))) {
        SV *k = sv_2mortal(newSVpvn(pv, len));
        HE *he;
        SV *v;
        if (kflags & HVhek_UTF8)
            SvUTF8_on(k);
        he = hv_fetch_ent(hv, k, 0, 0);
        if (!he)
            return NULL;
        v = HeVAL(he);
        /* What comes back from a tied hash is a PVLV carrying GET MAGIC, not
         * the value: the tie's FETCH runs when the magic is read. Everything
         * downstream here asks SvOK and SvPV, neither of which fires it, so
         * without this the value reads as undef and the tag renders empty -
         * which is the bug this branch exists to fix, arrived at one level
         * further in. */
        if (v)
            SvGETMAGIC(v);
        return v;
    }
    {
        SV **svp = (SV **)hv_common(hv, NULL, pv, len, kflags,
                                    HV_FETCH_JUST_SV, NULL, hash);
        return svp ? *svp : NULL;
    }
}

static SV *resolve_path(pTHX_ stencil_rstate *r, uint32_t pid, int *owned)
{
    const stencil_cpath *path = &r->paths[pid];
    const stencil_seg   *segs = r->segs + path->seg_idx;
    uint32_t             i;
    SV                  *cur = NULL;
    int                  kflags =
        (r->prog->flags & STENCIL_PROG_SRC_UTF8) ? HVhek_UTF8 : 0;

    *owned = 0;

    if (path->loop_rooted && r->nf > 0) {
        const stencil_rframe *f = &r->frames[r->nf - 1];
        if (path->n_segs == 1) {
            *owned = 1;
            return loop_snapshot(aTHX_ f);
        }
        if (segs[1].is_index)
            return NULL;
        {
            const stencil_cname *nm = &r->names[segs[1].name_id];
            cur = loop_meta(aTHX_ f, r->pool + nm->off, nm->len, owned);
        }
        if (!cur)
            return NULL;
        i = 2;
    } else {
        /* first segment: innermost scope wins (serial-stamped binds
         * and loop frames, matched by name bytes so includes share the
         * caller's scope), then the root data hash */
        const stencil_cname *nm = &r->names[segs[0].name_id];
        stencil_sname seg0;
        SV      *best = NULL;
        uint32_t best_serial = 0;
        int      found = 0;
        int32_t  k;
        seg0.pv   = r->pool + nm->off;
        seg0.len  = nm->len;
        seg0.hash = nm->hash;
        for (k = r->nb - 1; k >= 0; k--) {
            if (SNAME_EQ(r->binds[k].name, seg0)) {
                best        = r->binds[k].sv;
                best_serial = r->binds[k].serial;
                found       = 1;
                break;
            }
        }
        for (k = r->nf - 1; k >= 0; k--) {
            const stencil_rframe *f  = &r->frames[k];
            SV                   *hit = NULL;
            int                   match = 0;
            if (SNAME_EQ(f->name, seg0)) {
                hit   = f->cur;
                match = 1;
            } else if (f->is_hash && SNAME_EQ(f->val, seg0)) {
                hit   = f->cur_val;
                match = 1;
            }
            if (match) {
                if (!found || f->serial > best_serial)
                    best = hit;
                found = 1;
                break;
            }
        }
        if (found) {
            cur = best;
        } else {
            cur = stencil_hv_get(aTHX_ r->data, seg0.pv, seg0.len,
                                 seg0.hash, kflags);
        }
        if (!cur)
            return NULL;
        i = 1;
    }

    for (; i < path->n_segs; i++) {
        SV *rv;
        if (!SvROK(cur))
            return NULL;
        rv = SvRV(cur);
        if (SvOBJECT(rv)) {
            rerror(r, "cannot traverse blessed reference in '%.*s'",
                   (int)path->full_len, r->pool + path->full_off);
            return NULL;
        }
        if (*owned) {
            /* intermediate owned value (loop meta deref) - hand its
             * lifetime to the temp stack */
            sv_2mortal(cur);
            *owned = 0;
        }
        if (segs[i].is_index) {
            SV **svp;
            if (SvTYPE(rv) != SVt_PVAV)
                return NULL;
            svp = av_fetch((AV *)rv, segs[i].index, 0);
            cur = svp ? *svp : NULL;
        } else {
            const stencil_cname *nm = &r->names[segs[i].name_id];
            if (SvTYPE(rv) != SVt_PVHV)
                return NULL;
            cur = stencil_hv_get(aTHX_ (HV *)rv, r->pool + nm->off,
                                 nm->len, nm->hash, kflags);
        }
        if (!cur)
            return NULL;
    }
    return cur;
}

/* ---- output encoding --------------------------------------------------- */

/* The buffer always holds valid UTF-8 bytes: UTF8-flagged values pass
 * through, and unflagged values containing high bytes (perl's latin-1
 * internal form) are upgraded at print time. The engine owns encoding;
 * callers never utf8::encode. */

static int has_high_byte(const char *p, STRLEN n)
{
    const char *end = p + n;
    while ((size_t)(end - p) >= 8) {
        uint64_t v;
        memcpy(&v, p, 8);
        if (v & 0x8080808080808080ULL)
            return 1;
        p += 8;
    }
    while (p < end)
        if ((unsigned char)*p++ & 0x80)
            return 1;
    return 0;
}

static SV *scratch_next(pTHX_ stencil_rstate *r);

static const char *latin1_upgrade(pTHX_ stencil_rstate *r,
                                  const char *p, STRLEN *np)
{
    SV         *sc = scratch_next(aTHX_ r);
    const char *end = p + *np;
    char       *w;
    SvUPGRADE(sc, SVt_PV);
    SvGROW(sc, *np * 2 + 1);
    SvPOK_only(sc);
    w = SvPVX(sc);
    while (p < end) {
        unsigned char c = (unsigned char)*p++;
        if (c < 0x80) {
            *w++ = (char)c;
        } else {
            *w++ = (char)(0xC0 | (c >> 6));
            *w++ = (char)(0x80 | (c & 0x3F));
        }
    }
    *np = (STRLEN)(w - SvPVX(sc));
    SvCUR_set(sc, *np);
    return SvPVX(sc);
}

/* ---- filter pipeline --------------------------------------------------- */

static SV *scratch_next(pTHX_ stencil_rstate *r)
{
    SV **slot = &r->scratch[r->scr_i ^= 1];
    if (!*slot)
        *slot = newSV(64);
    return *slot;
}

/* Apply filter table entry `idx` (current unit) to the stack top in
 * place. Returns 0 with the error message set (caller pins location). */
static int filter_apply(pTHX_ stencil_rstate *r, uint32_t idx)
{
    const stencil_cfilt *f = &r->filts[idx];
    stencil_val         *v = &r->stack[r->sp - 1];
    SV                  *in = v->sv;
    SV                  *out;

    if (f->builtin_id >= 0) {
        if (f->builtin_id == STENCIL_FILT_DEFAULT) {
            STRLEN n = 0;
            if (in && SvOK(in)) {
                (void)SvPV(in, n);
                if (n)
                    return 1;   /* passthrough, flags untouched */
            }
            out = scratch_next(aTHX_ r);
            if (f->arg_is_num) {
                sv_setnv(out, (NV)f->num_arg);
            } else {
                sv_setpvn(out, r->pool + f->str_off, f->str_len);
                if (r->prog->flags & STENCIL_PROG_SRC_UTF8)
                    SvUTF8_on(out);
                else
                    SvUTF8_off(out);
            }
        } else {
            if (!in || !SvOK(in))
                return 1;       /* undef passes through the others */
            out = scratch_next(aTHX_ r);
            switch (f->builtin_id) {
            case STENCIL_FILT_UPPER:
                stencil_filt_case(aTHX_ in, out, 1);
                break;
            case STENCIL_FILT_LOWER:
                stencil_filt_case(aTHX_ in, out, 0);
                break;
            case STENCIL_FILT_TRIM:
                stencil_filt_trim(aTHX_ in, out);
                break;
            case STENCIL_FILT_HTML:
                stencil_filt_html(aTHX_ in, out);
                break;
            case STENCIL_FILT_URI:
                stencil_filt_uri(aTHX_ in, out);
                break;
            case STENCIL_FILT_FMT:
                stencil_filt_fmt(aTHX_ in, out,
                    r->pool + f->str_off, f->str_len,
                    !!(r->prog->flags & STENCIL_PROG_SRC_UTF8));
                break;
            default:
                return rerror(r, "corrupt filter table");
            }
        }
        val_release(aTHX_ v);
        v->sv     = out;
        v->owned  = 0;
        v->vflags = f->builtin_id == STENCIL_FILT_HTML
            ? STENCIL_VF_ESCAPED : 0;
        return 1;
    }

    /* engine-registered Perl coderef */
    {
        SV **cvp = r->filters
            ? hv_fetch(r->filters, r->pool + f->name_off,
                       (I32)f->name_len, 0)
            : NULL;
        SV  *copy = NULL;
        int  died;
        if (!cvp || !SvROK(*cvp) || SvTYPE(SvRV(*cvp)) != SVt_PVCV)
            return rerror(r, "unknown filter '%.*s'",
                          (int)f->name_len, r->pool + f->name_off);
        {
            dSP;
            ENTER;
            SAVETMPS;
            PUSHMARK(SP);
            EXTEND(SP, 2);
            PUSHs(in ? in : &PL_sv_undef);
            if (f->has_arg) {
                SV *arg = f->arg_is_num
                    ? newSVnv((NV)f->num_arg)
                    : newSVpvn(r->pool + f->str_off, f->str_len);
                if (!f->arg_is_num
                    && (r->prog->flags & STENCIL_PROG_SRC_UTF8))
                    SvUTF8_on(arg);
                PUSHs(sv_2mortal(arg));
            }
            PUTBACK;
            (void)call_sv(*cvp, G_SCALAR | G_EVAL);
            SPAGAIN;
            died = SvTRUE(ERRSV);
            if (died)
                (void)POPs;
            else
                copy = newSVsv(POPs);
            PUTBACK;
            FREETMPS;
            LEAVE;
        }
        if (died)
            return rerror(r, "filter '%.*s' died: %s",
                          (int)f->name_len, r->pool + f->name_off,
                          SvPV_nolen(ERRSV));
        val_release(aTHX_ v);
        v->sv     = copy;
        v->owned  = 1;
        v->vflags = 0;
        return 1;
    }
}

/* ---- {% switch %}: evaluating a case ------------------------------------
 *
 * The topic sits at stack[sp-1] for the whole block and is only read here.
 * Switch::Declare's rules: an undef topic matches only `case undef` and no
 * other pattern is evaluated (a predicate is not called); a numeric pattern
 * needs a topic that looks like a number and compares as perl's == does,
 * exactly for integers; a string pattern compares with eq, by code point
 * across latin-1 and UTF-8. The topic was fetched once when pushed, so
 * nothing here fires get magic again, and nothing allocates: an integer is
 * stringified into a stack buffer, never cached in the caller's SV. */

typedef struct stencil_num {
    int is_int, is_uv;
    IV  iv;
    NV  nv;
} stencil_num;

/* a grok_number result into a stencil_num; 0 if not an exact integer */
static int num_from_grok(int grok, UV uv, stencil_num *n)
{
    if (!(grok & IS_NUMBER_IN_UV)
        || (grok & (IS_NUMBER_NOT_INT | IS_NUMBER_GREATER_THAN_UV_MAX)))
        return 0;
    n->is_uv = 0;
    if (grok & IS_NUMBER_NEG) {
        if (uv <= (UV)IV_MAX)
            n->iv = -(IV)uv;
        else if (uv == (UV)IV_MAX + 1)
            n->iv = IV_MIN;
        else
            return 0;
    } else {
        n->iv    = (IV)uv;
        n->is_uv = uv > (UV)IV_MAX;
    }
    n->is_int = 1;
    n->nv     = n->is_uv ? (NV)uv : (NV)n->iv;
    return 1;
}

/* The numeric value of a defined SV, if it looks like a number: the same
 * test as perl's looks_like_number, done inline so a string is parsed once
 * (grok_number) rather than once to test and again to read. Integers come
 * back exact. A string is read, not numified in place, so the caller's SV
 * is left as it was. */
static int sv_num(pTHX_ SV *sv, stencil_num *n)
{
    U32         flags = SvFLAGS(sv);
    const char *pv    = NULL;
    STRLEN      len   = 0;
    UV          uv    = 0;
    int         grok  = 0;
    n->is_int = n->is_uv = 0;
    n->iv = 0;
    if (flags & SVp_POK) {
        pv   = SvPV_nomg_const(sv, len);
        grok = grok_number(pv, len, &uv);
        if (!grok)
            return 0;               /* not a number: a miss, no warning */
    } else if (!(flags & (SVf_IOK | SVp_IOK | SVf_NOK | SVp_NOK))) {
        return 0;                   /* a reference, or no value at all */
    }
    /* the value perl's == would use: an integer when perl holds one, else
     * its float, else the string's own numification */
    if ((flags & SVf_IOK)
        || ((flags & SVp_IOK) && !(flags & (SVp_NOK | SVp_POK)))) {
        n->is_int = 1;
        n->is_uv  = SvIsUV(sv) ? 1 : 0;
        n->iv     = SvIVX(sv);
        n->nv     = n->is_uv ? (NV)SvUVX(sv) : (NV)n->iv;
    } else if (flags & SVp_NOK) {
        n->nv = SvNVX(sv);
    } else if (!num_from_grok(grok, uv, n)) {
        n->nv = my_atof(pv);        /* perl's own numification */
    }
    return 1;
}

static void num_from_cval(const stencil_cval *v, stencil_num *n)
{
    n->is_int = v->is_int;
    n->is_uv  = v->is_uv;
    n->iv     = v->iv;
    n->nv     = v->nv;
}

/* -1, 0, 1 - or 2 when unordered (a NaN) */
static int num_cmp(const stencil_num *a, const stencil_num *b)
{
    if (a->is_int && b->is_int) {
        if (a->is_uv || b->is_uv) {
            /* a UV is above IV_MAX; a negative IV is below every UV */
            if (!a->is_uv && a->iv < 0) return -1;
            if (!b->is_uv && b->iv < 0) return 1;
            return (UV)a->iv < (UV)b->iv ? -1 : (UV)a->iv > (UV)b->iv;
        }
        return a->iv < b->iv ? -1 : a->iv > b->iv;
    }
    if (a->nv < b->nv) return -1;
    if (a->nv > b->nv) return 1;
    if (a->nv == b->nv) return 0;
    return 2;
}

#define STENCIL_INTBUF 32

/* The string form of a defined SV. An integer that has no string yet is
 * written into buf (perl's own spelling for an IV/UV) instead of caching a
 * PV in the caller's SV; anything else is read with SvPV_nomg. */
static const char *sv_str(pTHX_ SV *sv, STRLEN *len, int *utf8, char *buf)
{
    U32 f = SvFLAGS(sv);
    if ((f & SVp_IOK) && !(f & (SVp_POK | SVp_NOK | SVf_ROK))) {
        char *e = buf + STENCIL_INTBUF, *p = e;
        UV    u;
        int   neg = 0;
        if (SvIsUV(sv)) {
            u = SvUVX(sv);
        } else if (SvIVX(sv) < 0) {
            neg = 1;
            u = (UV)(-(SvIVX(sv) + 1)) + 1;   /* safe for IV_MIN */
        } else {
            u = (UV)SvIVX(sv);
        }
        do {
            *--p = (char)('0' + u % 10);
            u /= 10;
        } while (u);
        if (neg)
            *--p = '-';
        *len  = (STRLEN)(e - p);
        *utf8 = 0;
        return p;
    }
    {
        const char *pv = SvPV_nomg_const(sv, *len);
        *utf8 = SvUTF8(sv) ? 1 : 0;
        return pv;
    }
}

/* is the program's source (and so every case literal) UTF-8? */
#define POOL_UTF8(r) (((r)->prog->flags & STENCIL_PROG_SRC_UTF8) ? 1 : 0)

/* the topic (a defined SV) compared with one case literal: <0, 0, >0, or 2
 * for a numeric literal against a topic that is not a number or is NaN */
static int cval_cmp(pTHX_ stencil_rstate *r, SV *topic, const stencil_cval *v)
{
    if (v->is_num) {
        stencil_num topic_num, lit_num;
        if (!sv_num(aTHX_ topic, &topic_num))
            return 2;
        num_from_cval(v, &lit_num);
        return num_cmp(&topic_num, &lit_num);
    } else {
        char        buf[STENCIL_INTBUF];
        STRLEN      topic_len;
        int         topic_utf8;
        const char *topic_pv = sv_str(aTHX_ topic, &topic_len, &topic_utf8,
                                      buf);
        return stencil_str_cmp(topic_pv, topic_len, topic_utf8,
                               r->pool + v->str_off, v->str_len,
                               POOL_UTF8(r));
    }
}

/* topic within [lo, hi], each bound compared by its own spelling */
static int cval_in_range(pTHX_ stencil_rstate *r, SV *topic,
                         const stencil_cval *lo, const stencil_cval *hi)
{
    int c = cval_cmp(aTHX_ r, topic, lo);
    if (c == 2 || c < 0)
        return 0;
    c = cval_cmp(aTHX_ r, topic, hi);
    return c != 2 && c <= 0;
}

/* Match the topic with a compiled program. Out of line: the matcher's
 * state sets are a few KB of stack. */
static STENCIL_NOINLINE int rx_match_sv(pTHX_ const stencil_rx *rx, SV *sv)
{
    char        buf[STENCIL_INTBUF];
    STRLEN      len;
    int         utf8;
    const char *s = sv_str(aTHX_ sv, &len, &utf8, buf);
    return stencil_rx_match(rx, s, len, utf8);
}

/* The per-engine cache of compiled data patterns, keyed by the exact
 * pattern bytes, flags and encoding. Four entries replaced round-robin in
 * one block allocated on the engine's first data pattern, so a steady
 * state allocates nothing and a template without =~ never pays. Lookup and
 * match run with no perl call between them, so a render nested inside a
 * predicate cannot replace an entry from under its user. */
#define STENCIL_RX_CACHE_N 4

typedef struct stencil_rx_cache_ent {
    uint32_t len;
    uint16_t flags;
    uint8_t  utf8, used;
    char     pat[STENCIL_RX_MAX_PATTERN];
    union {
        stencil_rx rx;
        uint32_t   w[(STENCIL_RX_PROG_MAX + 3) / 4];
    } prog;
} stencil_rx_cache_ent;

struct stencil_rx_cache {
    uint32_t             next;
    stencil_rx_cache_ent e[STENCIL_RX_CACHE_N];
};

static const stencil_rx *rx_cache_find(stencil_rx_cache *cache,
                                       const char *pat, STRLEN len,
                                       unsigned flags, int utf8)
{
    int i;
    for (i = 0; i < STENCIL_RX_CACHE_N; i++) {
        const stencil_rx_cache_ent *e = &cache->e[i];
        if (e->used && e->len == len && e->flags == flags && e->utf8 == utf8
            && memcmp(e->pat, pat, len) == 0)
            return &e->prog.rx;
    }
    return NULL;
}

static void rx_cache_store(stencil_rx_cache *cache, const char *pat,
                           STRLEN len, unsigned flags, int utf8,
                           const stencil_rx *rx)
{
    stencil_rx_cache_ent *e = &cache->e[cache->next];
    cache->next = (cache->next + 1) % STENCIL_RX_CACHE_N;
    e->used  = 1;
    e->len   = (uint32_t)len;
    e->flags = (uint16_t)flags;
    e->utf8  = (uint8_t)utf8;
    memcpy(e->pat, pat, len);
    memcpy(&e->prog, rx, rx->size);
}

/* {% case =~ path %}: a pattern from the data, compiled per evaluation by
 * the same engine and under the same caps as a template pattern, into a
 * work area on this frame's stack (cached per engine, see above). Out of
 * line so the ~19 KB work area is never part of the recursive VM's frame.
 * Returns 1/0, or -1 with the error set. */
static STENCIL_NOINLINE int case_data_regex(pTHX_ stencil_rstate *r,
                                            uint32_t pid, SV *pat,
                                            SV *topic)
{
    const stencil_cpath *path = &r->paths[pid];
    stencil_rx_work      w;
    stencil_rx_err       err;
    const stencil_rx    *rx;
    const char          *pat_pv;
    STRLEN               pat_len;
    int                  pat_utf8;
    unsigned             flags = 0;

    if (SvROK(pat) && SvRXOK(pat)) {
        REGEXP *re = SvRX(pat);
        U32     ef = RX_EXTFLAGS(re);
#ifdef RXf_PMf_EXTENDED_MORE
        if (ef & RXf_PMf_EXTENDED_MORE)
            return rerror(r, "case =~ %.*s: the /xx flag is not supported "
                          "(i, m, s and x are)", (int)path->full_len,
                          r->pool + path->full_off) - 1;
#endif
        if (ef & RXf_PMf_FOLD)       flags |= STENCIL_RX_I;
        if (ef & RXf_PMf_MULTILINE)  flags |= STENCIL_RX_M;
        if (ef & RXf_PMf_SINGLELINE) flags |= STENCIL_RX_S;
        if (ef & RXf_PMf_EXTENDED)   flags |= STENCIL_RX_X;
        /* /a /u /l /d, /n and /p change nothing here: classes are always
         * ASCII and captures are never seen */
        pat_pv   = RX_PRECOMP(re);
        pat_len  = RX_PRELEN(re);
        pat_utf8 = RX_UTF8(re) ? 1 : 0;
    } else if (SvROK(pat)) {
        return rerror(r, "case =~ %.*s: not a pattern (a qr// or a string)",
                      (int)path->full_len, r->pool + path->full_off) - 1;
    } else {
        pat_pv   = SvPV_nomg_const(pat, pat_len);
        pat_utf8 = SvUTF8(pat) ? 1 : 0;
    }
    if (r->rx_cache && *r->rx_cache && pat_len <= STENCIL_RX_MAX_PATTERN) {
        rx = rx_cache_find(*r->rx_cache, pat_pv, pat_len, flags, pat_utf8);
        if (rx)
            return rx_match_sv(aTHX_ rx, topic);
    }
    rx = stencil_rx_compile(pat_pv, pat_len, pat_utf8, flags, &w, &err);
    if (!rx)
        return rerror(r, "case =~ %.*s: regex: %s (at byte %lu)",
                      (int)path->full_len, r->pool + path->full_off,
                      err.msg, (unsigned long)err.at) - 1;
    if (r->rx_cache) {
        if (!*r->rx_cache)       /* once per engine, on its first pattern */
            *r->rx_cache = (stencil_rx_cache *)calloc(1, sizeof **r->rx_cache);
        if (*r->rx_cache)        /* no memory: just don't cache */
            rx_cache_store(*r->rx_cache, pat_pv, pat_len, flags, pat_utf8,
                           rx);
    }
    return rx_match_sv(aTHX_ rx, topic);
}

/* {% case \&name %}: the registered filter `name`, called with the topic;
 * a perl-true return matches. Returns 1/0, or -1 with the error set. */
static int case_predicate_call(pTHX_ stencil_rstate *r, uint32_t fidx,
                               SV *topic)
{
    const stencil_cfilt *f   = &r->filts[fidx];
    SV                 **cvp = r->filters
        ? hv_fetch(r->filters, r->pool + f->name_off, (I32)f->name_len, 0)
        : NULL;
    int                  died, truth = 0;
    if (!cvp || !SvROK(*cvp) || SvTYPE(SvRV(*cvp)) != SVt_PVCV)
        return rerror(r, "unknown filter '%.*s' in case predicate",
                      (int)f->name_len, r->pool + f->name_off) - 1;
    {
        dSP;
        ENTER;
        SAVETMPS;
        PUSHMARK(SP);
        if (SvGMAGICAL(topic)) {
            /* a tied topic was FETCHed once, when the switch pushed it;
             * hand the predicate that value, not the tie, or its $_[0]
             * would FETCH again */
            SV *copy = sv_newmortal();
            sv_setsv_flags(copy, topic, 0);
            XPUSHs(copy);
        } else {
            XPUSHs(topic);
        }
        PUTBACK;
        (void)call_sv(*cvp, G_SCALAR | G_EVAL);
        SPAGAIN;
        died = SvTRUE(ERRSV);
        {
            SV *ret = POPs;
            if (!died)
                truth = SvTRUE(ret) ? 1 : 0;
        }
        PUTBACK;
        FREETMPS;
        LEAVE;
    }
    if (died)
        return rerror(r, "case predicate '%.*s' died: %s",
                      (int)f->name_len, r->pool + f->name_off,
                      SvPV_nolen(ERRSV)) - 1;
    return truth;
}

/* `ref(T)` / `reftype(T)`: the reference's type name against T */
static int reftype_is(pTHX_ stencil_rstate *r, SV *topic,
                      const stencil_ccase *cs, int blessed_name)
{
    SV         *rv = SvRV(topic);
    const char *name;
    int         name_utf8 = 0;
    if (!cs->b)
        return 1;           /* bare ref / reftype: any reference */
    name = sv_reftype(rv, blessed_name);
#ifdef HvNAMEUTF8
    if (blessed_name && SvOBJECT(rv) && SvSTASH(rv))
        name_utf8 = HvNAMEUTF8(SvSTASH(rv)) ? 1 : 0;
#endif
    return stencil_str_cmp(name, strlen(name), name_utf8,
                           r->pool + cs->str_off, cs->str_len,
                           POOL_UTF8(r)) == 0;
}

/* `isa(Class)`: a blessed object derived from Class (an @ISA walk, no
 * method call); never matches a class-name string or a plain reference */
static int isa_is(pTHX_ stencil_rstate *r, SV *topic, const stencil_ccase *cs)
{
    const char *class_pv = r->pool + cs->str_off;
    if (!sv_isobject(topic))
        return 0;
#if PERL_VERSION_GE(5,16,0)
    return sv_derived_from_pvn(topic, class_pv, cs->str_len,
                               POOL_UTF8(r) ? SVf_UTF8 : 0) ? 1 : 0;
#else
    {
        char buf[256];
        if (cs->str_len < sizeof buf) {
            memcpy(buf, class_pv, cs->str_len);
            buf[cs->str_len] = '\0';
            return sv_derived_from(topic, buf) ? 1 : 0;
        }
        return sv_derived_from(topic,
                   SvPVX(sv_2mortal(newSVpvn(class_pv, cs->str_len))))
               ? 1 : 0;
    }
#endif
}

/* A run of string arms compiled into a dispatch table: binary-search the
 * topic's string among the sorted keys. Returns the matching arm's body
 * offset, or 0 for no match (the topic push precedes every arm, so no
 * arm body is at offset 0). An undef topic matches no string arm. */
static uint32_t case_table_lookup(pTHX_ stencil_rstate *r, uint32_t id,
                                  SV *topic)
{
    const stencil_ctab  *tab  = &stencil_prog_ctabs(r->prog)[id];
    const stencil_ctent *keys = stencil_prog_ctents(r->prog) + tab->first;
    int                  keys_utf8 = POOL_UTF8(r);
    char                 buf[STENCIL_INTBUF];
    STRLEN               topic_len;
    int                  topic_utf8;
    const char          *topic_pv;
    uint32_t             lo = 0, hi = tab->n;
    if (!topic || !SvOK(topic))
        return 0;
    topic_pv = sv_str(aTHX_ topic, &topic_len, &topic_utf8, buf);
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        int      c   = stencil_str_cmp(topic_pv, topic_len, topic_utf8,
                                       r->pool + keys[mid].str_off,
                                       keys[mid].str_len, keys_utf8);
        if (c == 0)
            return keys[mid].target;
        if (c < 0)
            hi = mid;
        else
            lo = mid + 1;
    }
    return 0;
}

/* == path / eq path / =~ path: the topic against a value from the data.
 * A missing or undef operand is a miss. 1/0, or -1 with the error set. */
static int case_path_match(pTHX_ stencil_rstate *r, const stencil_ccase *cs,
                           SV *topic)
{
    int owned = 0, matched = 0;
    SV *operand = resolve_path(aTHX_ r, cs->a, &owned);
    if (STENCIL_UNLIKELY(r->failed)) {
        if (owned)
            SvREFCNT_dec(operand);
        return -1;
    }
    if (operand && SvOK(operand)) {
        if (cs->kind == STENCIL_CASE_PATH_NUM) {
            stencil_num topic_num, operand_num;
            matched = sv_num(aTHX_ topic, &topic_num)
                   && sv_num(aTHX_ operand, &operand_num)
                   && num_cmp(&topic_num, &operand_num) == 0;
        } else if (cs->kind == STENCIL_CASE_PATH_STR) {
            char        tbuf[STENCIL_INTBUF], obuf[STENCIL_INTBUF];
            STRLEN      tlen, olen;
            int         tutf8, outf8;
            const char *tpv = sv_str(aTHX_ topic, &tlen, &tutf8, tbuf);
            const char *opv = sv_str(aTHX_ operand, &olen, &outf8, obuf);
            matched = stencil_str_cmp(tpv, tlen, tutf8, opv, olen, outf8) == 0;
        } else {
            matched = case_data_regex(aTHX_ r, cs->a, operand, topic);
        }
    }
    if (owned)
        SvREFCNT_dec(operand);
    return matched;
}

/* Does case `id` match the topic? 1 or 0; -1 on a render error (set). */
static int case_match(pTHX_ stencil_rstate *r, uint32_t id, SV *topic)
{
    const stencil_ccase *cs = &stencil_prog_cases(r->prog)[id];
    const stencil_cval  *vals;

    if (!topic || !SvOK(topic))
        return cs->kind == STENCIL_CASE_UNDEF;

    vals = stencil_prog_cvals(r->prog) + cs->a;
    switch (cs->kind) {
    case STENCIL_CASE_UNDEF:
        return 0;
    case STENCIL_CASE_VALUE:
        return cval_cmp(aTHX_ r, topic, &vals[0]) == 0;
    case STENCIL_CASE_LIST: {
        uint32_t i;
        for (i = 0; i < cs->b; i++)
            if (cval_cmp(aTHX_ r, topic, &vals[i]) == 0)
                return 1;
        return 0;
    }
    case STENCIL_CASE_RANGE:
        return cval_in_range(aTHX_ r, topic, &vals[0], &vals[1]);
    case STENCIL_CASE_RX:
        return rx_match_sv(aTHX_ stencil_prog_rx(r->prog, cs->a), topic);
    case STENCIL_CASE_PATH_NUM:
    case STENCIL_CASE_PATH_STR:
    case STENCIL_CASE_PATH_RX:
        return case_path_match(aTHX_ r, cs, topic);
    case STENCIL_CASE_PRED:
        return case_predicate_call(aTHX_ r, cs->a, topic);
    case STENCIL_CASE_REF:
        return SvROK(topic) && reftype_is(aTHX_ r, topic, cs, 1);
    case STENCIL_CASE_REFTYPE:
        return SvROK(topic) && reftype_is(aTHX_ r, topic, cs, 0);
    case STENCIL_CASE_ISA:
        return isa_is(aTHX_ r, topic, cs);
    }
    return rerror(r, "corrupt case table") - 1;
}

/* ---- comparison macros for the VM body -------------------------------- */

#define VM_CMP_NUM(OPR)                                                  \
    {                                                                    \
        stencil_val vb = r->stack[--r->sp];                              \
        stencil_val va = r->stack[--r->sp];                              \
        NV nva = (va.sv && SvOK(va.sv)) ? SvNV(va.sv) : 0.0;             \
        NV nvb = (vb.sv && SvOK(vb.sv)) ? SvNV(vb.sv) : 0.0;             \
        int res = nva OPR nvb;                                           \
        val_release(aTHX_ &va);                                                \
        val_release(aTHX_ &vb);                                                \
        r->stack[r->sp].sv    = res ? &PL_sv_yes : &PL_sv_no;            \
        r->stack[r->sp].owned = 0;                                       \
        r->stack[r->sp].vflags = 0;                                      \
        r->sp++;                                                         \
    }                                                                    \
    VM_NEXT;

#define VM_CMP_STR(EXPR)                                                 \
    {                                                                    \
        stencil_val vb = r->stack[--r->sp];                              \
        stencil_val va = r->stack[--r->sp];                              \
        SV *a = (va.sv && SvOK(va.sv)) ? va.sv : &PL_sv_no;              \
        SV *b = (vb.sv && SvOK(vb.sv)) ? vb.sv : &PL_sv_no;              \
        int res = (EXPR) ? 1 : 0;                                        \
        val_release(aTHX_ &va);                                                \
        val_release(aTHX_ &vb);                                                \
        r->stack[r->sp].sv    = res ? &PL_sv_yes : &PL_sv_no;            \
        r->stack[r->sp].owned = 0;                                       \
        r->stack[r->sp].vflags = 0;                                      \
        r->sp++;                                                         \
    }                                                                    \
    VM_NEXT;

/* ---- VM instantiations ------------------------------------------------ */

#ifdef STENCIL_HAVE_COMPUTED_GOTO
#define STENCIL_VM_GOTO 1
#define STENCIL_VM_NAME stencil_vm_goto
#include "stencil_vm.inc"
#undef STENCIL_VM_GOTO
#undef STENCIL_VM_NAME
#endif

#define STENCIL_VM_GOTO 0
#define STENCIL_VM_NAME stencil_vm_switch
#include "stencil_vm.inc"
#undef STENCIL_VM_GOTO
#undef STENCIL_VM_NAME

/* ---- public entries ---------------------------------------------------- */

SV *stencil_render_core(pTHX_
    stencil_program *page_prog, stencil_cache_ent **page_incs,
    const char *page_name,
    stencil_program *wrap_prog, stencil_cache_ent **wrap_incs,
    const char *wrap_name,
    uint32_t eff_stack, uint32_t eff_frames, uint32_t eff_binds,
    HV *data, HV *filters, stencil_rx_cache **rx_cache, uint32_t flags,
    SV **err)
{
    stencil_rstate  r;
    stencil_val     fix_stack[16];
    stencil_rframe  fix_frames[8];
    stencil_rbind   fix_binds[16];
    int             heap_stack = 0, heap_frames = 0, heap_binds = 0;
    int             ok;
    stencil_program *entry_prog = wrap_prog ? wrap_prog : page_prog;

    memset(&r, 0, sizeof r);
    if (wrap_prog) {
        set_unit(&r, wrap_prog, wrap_incs,
                 wrap_name ? wrap_name : "<wrapper>");
        r.content_prog = page_prog;
        r.content_incs = page_incs;
        r.content_name = page_name ? page_name : "<string>";
    } else {
        set_unit(&r, page_prog, page_incs,
                 page_name ? page_name : "<string>");
    }
    r.data     = data;
    r.filters  = filters;
    r.rx_cache = rx_cache;
    r.flags   = flags;

    if (eff_stack <= 16) {
        r.stack = fix_stack;
    } else {
        Newx(r.stack, eff_stack, stencil_val);
        heap_stack = 1;
    }
    if (eff_frames <= 8) {
        r.frames = fix_frames;
    } else {
        Newx(r.frames, eff_frames, stencil_rframe);
        heap_frames = 1;
    }
    if (eff_binds <= 16) {
        r.binds = fix_binds;
    } else {
        Newx(r.binds, eff_binds, stencil_rbind);
        heap_binds = 1;
    }

    /* profiled_size is a capacity that was once enough (see below), so
     * it is asked for as-is */
    stencil_buf_init(aTHX_ &r.buf,
                     entry_prog->profiled_size
                         ? entry_prog->profiled_size : 64);
    if ((page_prog->flags | (wrap_prog ? wrap_prog->flags : 0))
        & STENCIL_PROG_SRC_UTF8)
        r.buf.utf8 = 1;

#ifdef STENCIL_HAVE_COMPUTED_GOTO
    ok = stencil_dispatch.force_switch
        ? stencil_vm_switch(aTHX_ &r)
        : stencil_vm_goto(aTHX_ &r);
#else
    ok = stencil_vm_switch(aTHX_ &r);
#endif

    /* unwind whatever an error path left live */
    while (r.sp > 0) {
        r.sp--;
        val_release(aTHX_ &r.stack[r.sp]);
    }
    while (r.nf > 0)
        frame_release(aTHX_ &r.frames[--r.nf]);
    while (r.nb > 0)
        SvREFCNT_dec(r.binds[--r.nb].sv);
    SvREFCNT_dec(r.scratch[0]);
    SvREFCNT_dec(r.scratch[1]);
    if (heap_stack)
        Safefree(r.stack);
    if (heap_frames)
        Safefree(r.frames);
    if (heap_binds)
        Safefree(r.binds);

    if (!ok) {
        SvREFCNT_dec(r.buf.sv);
        if (err)
            *err = sv_2mortal(newSVpvf(
                "Template::Stencil: %s:%u: %s",
                r.err_final ? r.err_name : r.unit_name,
                (unsigned)r.err_line, r.errbuf));
        return NULL;
    }
    {
        SV *out = stencil_buf_done(&r.buf);
        if (!(flags & STENCIL_RF_CHARS))
            SvUTF8_off(out);   /* default: wire-ready UTF-8 bytes */
        /* Profile the capacity (SvLEN, not SvCUR): the escaper reserves
         * worst-case space, so a profile of the final length alone would
         * re-grow on every render with escaped values. Only a render that
         * had to grow raises it: newSV(n) returns a little more than n,
         * so recording SvLEN after every render ratcheted the buffer up
         * two bytes a render, without end. */
        if (r.buf.grew && SvLEN(out) > entry_prog->profiled_size)
            entry_prog->profiled_size = SvLEN(out);
        return out;
    }
}

SV *stencil_render_run(pTHX_ stencil_program *prog, HV *data,
                       uint32_t flags, const char *tname, SV **err)
{
    return stencil_render_core(aTHX_ prog, NULL, tname,
                               NULL, NULL, NULL,
                               prog->max_stack, prog->max_frames,
                               prog->max_binds, data, NULL, NULL, flags, err);
}
