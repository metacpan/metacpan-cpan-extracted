/* -*- c-basic-offset:4 -*- */
#define PERL_EXT_RE_BUILD
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#define PCRE2_CODE_UNIT_WIDTH 8
#include <pcre2.h>
#if PCRE2_MAJOR == 10 && PCRE2_MINOR < 22
# error "re::engine::PCRE2 needs libpcre2-8 10.22 or later (for pcre2_code_copy)"
#endif
/* older versions: */
#ifndef PCRE2_ENDANCHORED
# define PCRE2_ENDANCHORED 0
#endif
#ifndef PCRE2_NO_JIT
# define PCRE2_NO_JIT 0
#endif
#include "PCRE2.h"
#include "regcomp.h"
#ifdef DEBUGGING
/* With PERL_EXT_RE_BUILD DEBUG_r() would always print */
# undef DEBUG_r
# define DEBUG_r(a) STMT_START { if (DEBUG_r_TEST) { a; } } STMT_END
#endif
#undef USE_MATCH_CONTEXT

#ifndef strEQc
# define strEQc(s, c) strEQ(s, ("" c ""))
#endif
#ifndef cBOOL
# define cBOOL(cbool) ((cbool) ? (bool)1 : (bool)0)
#endif
#ifndef PERL_STATIC_INLINE
# define PERL_STATIC_INLINE static
#endif
#if PERL_VERSION <= 10
#define Perl_ck_warner Perl_warner
#endif

static char retbuf[64];

#if PERL_VERSION > 10
#define RegSV(p) SvANY(p)
#else
#define RegSV(p) (p)
#endif

#ifndef SVfARG
# define SVfARG(p) ((void*)(p))
#endif
#ifndef IN_PERL_COMPILETIME
# define IN_PERL_COMPILETIME (PL_curcop == &PL_compiling)
#endif

/* ints for pcre2_dfa_match(), PCRE2_ERROR_DFA_WSSIZE falls back to pcre2_match() */
#define PCRE2_DFA_WORKSPACE 1000

/* The options of use re::engine::PCRE2, in %^H. See import in PCRE2.pm */
enum {
    PCRE2_OPT_BSR, PCRE2_OPT_MAX_PATTERN_LENGTH, PCRE2_OPT_NEWLINE,
    PCRE2_OPT_PARENSLIMIT, PCRE2_OPT_MATCHLIMIT, PCRE2_OPT_DEPTHLIMIT,
    PCRE2_OPT_HEAPLIMIT, PCRE2_OPT_OFFSETLIMIT, PCRE2_OPT_JIT, PCRE2_OPT_DFA,
    PCRE2_OPT_STRICT,
    PCRE2_OPTS
};
static const char * const PCRE2_opt_keys[PCRE2_OPTS] = {
    "re::engine::PCRE2/bsr", "re::engine::PCRE2/max_pattern_length",
    "re::engine::PCRE2/newline", "re::engine::PCRE2/parenslimit",
    "re::engine::PCRE2/matchlimit", "re::engine::PCRE2/depthlimit",
    "re::engine::PCRE2/heaplimit", "re::engine::PCRE2/offsetlimit",
    "re::engine::PCRE2/jit", "re::engine::PCRE2/dfa",
    "re::engine::PCRE2/strict"
};
struct PCRE2_opts {
    bool set[PCRE2_OPTS];
    UV value[PCRE2_OPTS];
};

/* A key of %^H where the pattern is compiled */
static SV *
PCRE2_hint(pTHX_ const char * const key)
{
    const STRLEN len = strlen(key);
    SV *sv;
    if (IN_PERL_COMPILETIME) {
        HV * const hints = GvHV(PL_hintgv);
        SV ** const svp = hints ? hv_fetch(hints, key, len, 0) : NULL;
        sv = svp ? *svp : NULL;
    } else {
#ifdef cop_hints_fetch_pvn
        sv = cop_hints_fetch_pvn(PL_curcop, key, len, 0, 0);
#else
        sv = Perl_refcounted_he_fetch(aTHX_ PL_curcop->cop_hints_hash, NULL,
                                      key, len, 0, 0);
#endif
    }
    return sv && sv != &PL_sv_placeholder && SvOK(sv) ? sv : NULL;
}

static void
PCRE2_read_opts(pTHX_ struct PCRE2_opts * const opts)
{
    int i;
    Zero(opts, 1, struct PCRE2_opts);
    if (!PCRE2_hint(aTHX_ "re::engine::PCRE2/opts"))
        return;
    for (i = 0; i < PCRE2_OPTS; i++) {
        SV * const sv = PCRE2_hint(aTHX_ PCRE2_opt_keys[i]);
        if (sv) {
            /* the digits checked by import. Not SvUV(), 5.14 returns 0 for
               the readonly copies of runtime hints */
            const char *s = SvPV_nolen(sv);
            UV value = 0;
            for (; isDIGIT(*s); s++)
                value = value * 10 + (*s - '0');
            opts->set[i] = TRUE;
            opts->value[i] = value;
            DEBUG_r(PerlIO_printf(Perl_debug_log, "PCRE2 option %s=%" UVuf "%s\n",
                PCRE2_opt_keys[i], opts->value[i],
                IN_PERL_COMPILETIME ? "" : " at runtime"));
        }
    }
}

#define PCRE2_strict(opts) ((opts)->set[PCRE2_OPT_STRICT] && (opts)->value[PCRE2_OPT_STRICT])

/* Compile with the core engine instead, unless -strict */
static REGEXP *
#if PERL_VERSION < 12
PCRE2_fallback(pTHX_ const SV * const pattern, const U32 flags,
#else
PCRE2_fallback(pTHX_ SV * const pattern, const U32 flags,
#endif
               const struct PCRE2_opts * const opts, const char * const why)
{
    if (PCRE2_strict(opts))
        Perl_croak(aTHX_ "re::engine::PCRE2 strict: %s in /%" SVf "/",
                   why, SVfARG((SV*)pattern));
    return Perl_re_compile(aTHX_ pattern, flags);
}

static pcre2_match_context *
PCRE2_mcontext(struct re_engine_pcre2_data * const ridata)
{
    if (!ridata->mcontext)
        ridata->mcontext = pcre2_match_context_create(NULL);
    return ridata->mcontext;
}

/* Set a limit of the match context. Returns a pcre2 error */
static int
PCRE2_set_limit(struct re_engine_pcre2_data * const ridata, const int limit,
                const UV value)
{
    pcre2_match_context * const mcontext = PCRE2_mcontext(ridata);
    int rc = 0;
    switch (limit) {
    case PCRE2_LIMIT_MATCH:
        rc = pcre2_set_match_limit(mcontext, (uint32_t)value);
        break;
    case PCRE2_LIMIT_DEPTH:
#ifdef PCRE2_INFO_DEPTHLIMIT
        rc = pcre2_set_depth_limit(mcontext, (uint32_t)value);
#else
        rc = pcre2_set_recursion_limit(mcontext, (uint32_t)value);
#endif
        break;
    case PCRE2_LIMIT_HEAP:
#ifdef PCRE2_INFO_HEAPLIMIT
        rc = pcre2_set_heap_limit(mcontext, (uint32_t)value);
#else
        return PCRE2_ERROR_BADOPTION;
#endif
        break;
    case PCRE2_LIMIT_OFFSET:
        rc = pcre2_set_offset_limit(mcontext, (PCRE2_SIZE)value);
        break;
    }
    if (rc == 0) {
        ridata->limits_set |= 1 << limit;
        ridata->limits[limit] = value;
    }
    return rc;
}

static void
PCRE2_free_data(pTHX_ struct re_engine_pcre2_data *ridata)
{
    if (ridata->core)
        ReREFCNT_dec(ridata->core);
    pcre2_code_free(ridata->ri_bytes);
    pcre2_code_free(ridata->ri_utf);
    pcre2_match_data_free(ridata->match_data);
    pcre2_compile_context_free(ridata->ccontext);
    pcre2_match_context_free(ridata->mcontext);
    free(ridata);
}

/* Compile the pattern for subjects which are UTF-8 or not. It is converted
 * to the encoding of the subject first. Returns NULL if that is not possible,
 * with *errcodep 0, or if PCRE2 fails. */
static pcre2_code *
PCRE2_compile_for(pTHX_ struct re_engine_pcre2_data *ridata,
                  const char *pat, STRLEN plen, const bool pat_utf8,
                  const bool for_utf8, int *errcodep, PCRE2_SIZE *erroffsetp)
{
    U8 *converted = NULL;
    STRLEN len = plen;
    pcre2_code *code;

    if (for_utf8 && !pat_utf8) {
        converted = bytes_to_utf8((U8*)pat, &len);
    } else if (!for_utf8 && pat_utf8) {
        bool is_utf8 = TRUE;
        converted = bytes_from_utf8((U8*)pat, &len, &is_utf8);
        if (is_utf8) { /* characters above 255 */
            *errcodep = 0;
            *erroffsetp = 0;
            ridata->bytes_state = PCRE2_CODE_FAILED;
            return NULL;
        }
    }

    code = pcre2_compile(
        (PCRE2_SPTR8)(converted ? (char*)converted : pat), len,
        for_utf8 ? ridata->utf_options : ridata->bytes_options,
        errcodep, erroffsetp, ridata->ccontext);
    if (converted && (const char*)converted != pat)
        Safefree(converted);

    if (for_utf8) {
        ridata->ri_utf = code;
        ridata->utf_state = code ? PCRE2_CODE_OK : PCRE2_CODE_FAILED;
        /* no partial matches */
        ridata->utf_jit = code && !ridata->nojit
            && pcre2_jit_compile(code, PCRE2_JIT_COMPLETE) == 0;
    } else {
        ridata->ri_bytes = code;
        ridata->bytes_state = code ? PCRE2_CODE_OK : PCRE2_CODE_FAILED;
        ridata->bytes_jit = code && !ridata->nojit
            && pcre2_jit_compile(code, PCRE2_JIT_COMPLETE) == 0;
    }
    return code;
}

/* What PCRE2_scan_pattern() finds */
#define PCRE2_PAT_INLINE_AA 1 /* the /aa charset inline, like (?aa) or (?aia:...) */
#define PCRE2_PAT_BOUNDARY  2 /* \b{wb} and such */
#define PCRE2_PAT_UNICODE   4 /* \p{}, \P{} or \N{}, which select Unicode rules */
#define PCRE2_PAT_VERBARG   8 /* a backtracking verb with a name, like (*MARK:NAME) */

/* Scan the pattern for what PCRE2 does not handle as perl does:
   PCRE2 takes (?aa) for (?a), which still matches ASCII and non-ASCII
   characters caselessly, and has no \b{}. A false positive only costs the
   fallback to the core engine, or Unicode rules for a \p in a comment. */
static U32
PCRE2_scan_pattern(const char *s, const STRLEN len)
{
    const char * const e = s + len;
    U32 found = 0;
    for (; s + 1 < e; s++) {
        if (*s == '\\') {
            s++;
            if (*s == 'p' || *s == 'P')
                found |= PCRE2_PAT_UNICODE;
            else if (s + 1 < e && s[1] == '{') {
                if (*s == 'N')
                    found |= PCRE2_PAT_UNICODE;
                else if (*s == 'b' || *s == 'B')
                    found |= PCRE2_PAT_BOUNDARY;
            }
        } else if (s[0] == '(' && s[1] == '?') {
            int as = 0;
            for (s += 2; s < e && (isALPHA(*s) || *s == '^'); s++)
                if (*s == 'a')
                    as++;
            if (as >= 2)
                found |= PCRE2_PAT_INLINE_AA;
            s--;
        } else if (s[0] == '(' && s[1] == '*') {
            for (s += 2; s < e && isALPHA(*s); s++)
                ;
            if (s < e && *s == ':')
                found |= PCRE2_PAT_VERBARG;
            s--;
        }
    }
    return found;
}

/* The compiled code for a UTF-8 subject or not, compiled now if needed.
   NULL if it can not be compiled. */
static pcre2_code *
PCRE2_code_for(pTHX_ REGEXP * const rx, struct re_engine_pcre2_data *ridata,
               const bool for_utf8)
{
    const U8 state = for_utf8 ? ridata->utf_state : ridata->bytes_state;
    if (state == PCRE2_CODE_NONE) {
        int errcode;
        PCRE2_SIZE erroffset;
        if (!PCRE2_compile_for(aTHX_ ridata, RX_PRECOMP(rx), RX_PRELEN(rx),
                               ridata->pat_utf8, for_utf8, &errcode, &erroffset)
            && for_utf8) {
            PCRE2_UCHAR buf[256];
            pcre2_get_error_message(errcode, buf, sizeof(buf));
            Perl_croak(aTHX_ "PCRE2 compilation for a UTF-8 subject failed at offset %u: %s (%d)\n",
                       (unsigned)erroffset, buf, errcode);
        }
    }
    return for_utf8 ? ridata->ri_utf : ridata->ri_bytes;
}

REGEXP *
#if PERL_VERSION < 12
PCRE2_comp(pTHX_ const SV * const pattern, const U32 flags)
#else
PCRE2_comp(pTHX_ SV * const pattern, U32 flags)
#endif
{
    REGEXP *rx;
    regexp *re;
    struct re_engine_pcre2_data *ridata;

    STRLEN plen;
    char  *exp = SvPV((SV*)pattern, plen);
    U32 extflags = flags;
    SV * wrapped = newSVpvn_flags("(?", 2, SVs_TEMP);
    SV * wrapped_unset = newSVpvn_flags("", 0, SVs_TEMP);

    /* pcre2_compile */
    int errcode;
    PCRE2_SIZE erroffset;

    /* pcre2_pattern_info */
    U32 nparens;

    /* pcre_compile */
    U32 options = PCRE2_DUPNAMES;
    U32 extra_options = 0;
    bool pat_utf8;
    bool unicode_rules = FALSE; /* also for subjects which are not UTF-8 */
    bool ascii = FALSE;         /* /a or /aa */
    U32 found;                  /* PCRE2_PAT_* */
    struct PCRE2_opts opts;

#if PERL_VERSION >= 14
    /* named captures */
    I32 namecount;
#endif

    PCRE2_read_opts(aTHX_ &opts);

    if (plen == 1 && exp[0] == ' ') {
        /* C<split " ">, bypass the PCRE2 engine alltogether and act as perl does */
        if (flags & RXf_SPLIT)
            extflags |= (RXf_SKIPWHITE|RXf_WHITE);
        else /* Have C<split / /> split on whitespace. / /," x y " -> (,x,y) */
            extflags |= RXf_WHITE;
    }

    /* RXf_NULL - Have C<split //> split by characters */
    if (plen == 0)
        extflags |= RXf_NULL;

    /* RXf_START_ONLY - Have C<split /^/> split on newlines */
    else if (plen == 1 && exp[0] == '^')
        extflags |= RXf_START_ONLY;

    /* RXf_WHITE - Have C<split /\s+/> split on whitespace */
    else if (plen == 3 && strnEQ("\\s+", exp, 3))
        extflags |= RXf_WHITE;

    /* bypass anchors for now. needs the 4 ->substrs buffers. */
    if
#ifdef RXf_IS_ANCHORED
        (flags & RXf_IS_ANCHORED) /* => 5.20 */
#else
        (flags & (RXf_ANCH|RXf_ANCH_GPOS))
#endif
    {
        /* options |= PCRE2_ANCHORED; */ /* no \g anchors yet */
        DEBUG_r(PerlIO_printf(Perl_debug_log,
            "anchored \"\\g\" at 0 fallback to core\n"));
        return PCRE2_fallback(aTHX_ pattern, flags, &opts, "anchored pattern");
    }

    /* Perl modifiers to PCRE2 flags, /p isn't used but poses no problem */
    /* qr// stringification, TODO: (?flags:pattern) */
    if (flags & RXf_PMf_FOLD) {
        options |= PCRE2_CASELESS;  /* /i */
        sv_catpvn(wrapped, "i", 1);
    }
    if (flags & RXf_PMf_SINGLELINE) {
        options |= PCRE2_DOTALL;    /* /s */
        sv_catpvn(wrapped, "s", 1);
    }
    if (flags & RXf_PMf_EXTENDED) {
        options |= PCRE2_EXTENDED;  /* /x */
        sv_catpvn(wrapped, "x", 1);
    }
#ifdef RXf_PMf_EXTENDED_MORE
    if (flags & RXf_PMf_EXTENDED_MORE) {
# ifdef PCRE2_EXTENDED_MORE
        /* allow space and tab in [ ] classes */
        options |= PCRE2_EXTENDED_MORE;
        sv_catpvn(wrapped, "x", 1);
# else
        Perl_ck_warner(aTHX_ packWARN(WARN_REGEXP), "/xx ignored by pcre2");
        return PCRE2_fallback(aTHX_ pattern, flags, &opts, "/xx needs pcre2 10.30");
# endif        
    }
#endif
    if (flags & RXf_PMf_MULTILINE) {
        options |= PCRE2_MULTILINE; /* /m */
        sv_catpvn(wrapped, "m", 1);
    }
#ifdef RXf_PMf_NOCAPTURE
    if (flags & RXf_PMf_NOCAPTURE) {
        options |= PCRE2_NO_AUTO_CAPTURE; /* (?: and /n */
        sv_catpvn(wrapped, "n", 1);
    }
#endif
    /* since 5.14: */
#ifdef RXf_PMf_CHARSET
    if (flags & RXf_PMf_CHARSET) {
        regex_charset cs = get_regex_charset(flags);
        switch (cs) {
        case REGEX_UNICODE_CHARSET: /* /u: Unicode rules, also without UTF-8 */
          unicode_rules = TRUE;
          sv_catpvn(wrapped, "u", 1);
          break;
        case REGEX_ASCII_RESTRICTED_CHARSET: /* /a: ASCII \d \s \w and [[:posix:]] */
          ascii = TRUE;
          sv_catpvn(wrapped, "a", 1);
          break;
        case REGEX_ASCII_MORE_RESTRICTED_CHARSET:
          /* /aa: also no ASCII and non-ASCII characters matching caselessly */
          ascii = TRUE;
# ifdef PCRE2_EXTRA_CASELESS_RESTRICT
          extra_options |= PCRE2_EXTRA_CASELESS_RESTRICT;
# else
          if (flags & RXf_PMf_FOLD)
              return PCRE2_fallback(aTHX_ pattern, flags, &opts,
                                    "/aai needs pcre2 10.43");
# endif
          sv_catpvn(wrapped, "aa", 2);
          break;
        case REGEX_DEPENDS_CHARSET:
            /* /d old, problematic, pre-5.14 B<D>efault character set
               behavior.  Its only use is to force that old behavior. */
          break;
        case REGEX_LOCALE_CHARSET:
            /* /l sets the character set to that of whatever B<L>ocale is in
               effect at the time of the execution of the pattern match. */
            /* XXX PCRE2 maketables if necessary */
          Perl_ck_warner(aTHX_ packWARN(WARN_REGEXP),
               "/l local charset option ignored by pcre2");
          return PCRE2_fallback(aTHX_ pattern, flags, &opts, "/l");
        }
    }
#endif

    /* Perl wouldn't set this unless the pattern is valid UTF-8 */
#ifdef RXf_UTF8
    pat_utf8 = cBOOL(flags & RXf_UTF8);
#else
    pat_utf8 = cBOOL(SvUTF8(pattern));
#endif
    found = PCRE2_scan_pattern(exp, plen);
    /* A UTF-8 pattern, like a UTF-8 subject, selects Unicode rules */
    if (pat_utf8 || (found & PCRE2_PAT_UNICODE))
        unicode_rules = TRUE;
    if (ascii)
        options |= PCRE2_NEVER_UCP;
    if (found & PCRE2_PAT_INLINE_AA) {
        DEBUG_r(PerlIO_printf(Perl_debug_log,
            "inline (?aa) fallback to core\n"));
        return PCRE2_fallback(aTHX_ pattern, flags, &opts, "inline (?aa)");
    }
#if PERL_VERSION >= 22
    /* Older perls have no \b{} either, and die on it */
    if (found & PCRE2_PAT_BOUNDARY) {
        DEBUG_r(PerlIO_printf(Perl_debug_log,
            "\\b{} fallback to core\n"));
        return PCRE2_fallback(aTHX_ pattern, flags, &opts, "\\b{} or \\B{}");
    }
#endif
#ifdef PCRE2_USE_OFFSET_LIMIT
    if (opts.set[PCRE2_OPT_OFFSETLIMIT])
        options |= PCRE2_USE_OFFSET_LIMIT;
#endif

    ridata = (struct re_engine_pcre2_data *)calloc(1, sizeof(struct re_engine_pcre2_data));
    ridata->pat_utf8 = pat_utf8;
    ridata->nojit = opts.set[PCRE2_OPT_JIT] && !opts.value[PCRE2_OPT_JIT];
    ridata->dfa = opts.set[PCRE2_OPT_DFA] && opts.value[PCRE2_OPT_DFA];
    ridata->verbarg = cBOOL(found & PCRE2_PAT_VERBARG);
    ridata->strict = PCRE2_strict(&opts);
    ridata->utf_options = options | PCRE2_UTF | PCRE2_NO_UTF_CHECK
        | (ascii ? 0 : PCRE2_UCP);
    ridata->bytes_options = options | (unicode_rules && !ascii ? PCRE2_UCP : 0);
#if PCRE2_MAJOR == 10 && PCRE2_MINOR < 35
    /* Before 10.35 PCRE2_UCP did not fold the case of characters above 127
       without PCRE2_UTF, so such subjects are matched as UTF-8. */
    if (unicode_rules && (options & PCRE2_CASELESS))
        ridata->bytes_state = PCRE2_CODE_FAILED;
#endif
    if (extra_options || opts.set[PCRE2_OPT_BSR] || opts.set[PCRE2_OPT_NEWLINE]
        || opts.set[PCRE2_OPT_PARENSLIMIT] || opts.set[PCRE2_OPT_MAX_PATTERN_LENGTH]) {
        int rc = 0;
        ridata->ccontext = pcre2_compile_context_create(NULL);
#if PCRE2_MAJOR > 10 || PCRE2_MINOR >= 30
        if (extra_options)
            pcre2_set_compile_extra_options(ridata->ccontext, extra_options);
#endif
        if (opts.set[PCRE2_OPT_BSR])
            rc |= pcre2_set_bsr(ridata->ccontext, (uint32_t)opts.value[PCRE2_OPT_BSR]);
        if (opts.set[PCRE2_OPT_NEWLINE])
            rc |= pcre2_set_newline(ridata->ccontext,
                                    (uint32_t)opts.value[PCRE2_OPT_NEWLINE]);
        if (opts.set[PCRE2_OPT_PARENSLIMIT])
            rc |= pcre2_set_parens_nest_limit(ridata->ccontext,
                                    (uint32_t)opts.value[PCRE2_OPT_PARENSLIMIT]);
        if (opts.set[PCRE2_OPT_MAX_PATTERN_LENGTH])
            rc |= pcre2_set_max_pattern_length(ridata->ccontext,
                          (PCRE2_SIZE)opts.value[PCRE2_OPT_MAX_PATTERN_LENGTH]);
        if (rc) {
            PCRE2_free_data(aTHX_ ridata);
            Perl_croak(aTHX_ "re::engine::PCRE2: invalid bsr or newline option");
        }
    }
    {
        static const struct { int opt; int limit; } limits[] = {
            { PCRE2_OPT_MATCHLIMIT,  PCRE2_LIMIT_MATCH },
            { PCRE2_OPT_DEPTHLIMIT,  PCRE2_LIMIT_DEPTH },
            { PCRE2_OPT_HEAPLIMIT,   PCRE2_LIMIT_HEAP },
            { PCRE2_OPT_OFFSETLIMIT, PCRE2_LIMIT_OFFSET }
        };
        unsigned int i;
        for (i = 0; i < sizeof(limits) / sizeof(limits[0]); i++) {
            if (opts.set[limits[i].opt]
                && PCRE2_set_limit(ridata, limits[i].limit, opts.value[limits[i].opt])) {
                PCRE2_free_data(aTHX_ ridata);
                Perl_croak(aTHX_ "re::engine::PCRE2: option %s is not supported by this libpcre2-8",
                           PCRE2_opt_keys[limits[i].opt] + sizeof("re::engine::PCRE2/") - 1);
            }
        }
    }

    /* Compile for the encoding of the pattern, or else for UTF-8. A pattern
       which is not UTF-8 may still need it, like for \x{100}, with which perl
       also selects Unicode rules. Then subjects which are not UTF-8 are
       matched as UTF-8 too. */
    if (!PCRE2_compile_for(aTHX_ ridata, exp, plen, pat_utf8,
                           pat_utf8 || ridata->bytes_state == PCRE2_CODE_FAILED,
                           &errcode, &erroffset)
        && ridata->utf_state == PCRE2_CODE_NONE)
        (void)PCRE2_compile_for(aTHX_ ridata, exp, plen, FALSE, TRUE,
                                &errcode, &erroffset);
    if (ridata->ri_bytes || ridata->ri_utf) {
        ridata->ri = ridata->ri_utf ? ridata->ri_utf : ridata->ri_bytes;
    } else {
        PCRE2_UCHAR buf[256];
        char why[320];
        pcre2_get_error_message(errcode, buf, sizeof(buf));
        my_snprintf(why, sizeof(why), "PCRE2 compilation failed at offset %u: %s (%d)",
                    (unsigned)erroffset, (char*)buf, errcode);
        PCRE2_free_data(aTHX_ ridata);
        /* prefer the error of the core engine */
        return PCRE2_fallback(aTHX_ pattern, flags, &opts, why);
    }
    ridata->match_data = pcre2_match_data_create_from_pattern(ridata->ri, NULL);

#if PERL_VERSION >= 12
    rx = (REGEXP*) newSV_type(SVt_REGEXP);
#else
    Newxz(rx, 1, REGEXP);
    rx->refcnt = 1;
#endif

    re = RegSV(rx);
    re->intflags = options;
    re->extflags = extflags;
    re->engine   = &pcre2_engine;
#if PERL_VERSION >= 14
    if (pat_utf8)
        SvUTF8_on((SV*)rx);
#endif

    if (SvCUR(wrapped_unset)) {
        sv_catpvn(wrapped, "-", 1);
        sv_catsv(wrapped, wrapped_unset);
    }
    sv_catpvn(wrapped, ":", 1);
#if PERL_VERSION > 10
    re->pre_prefix = SvCUR(wrapped);
#endif
    sv_catpvn(wrapped, exp, plen);
    sv_catpvn(wrapped, ")", 1);

#if PERL_VERSION == 10
    re->wraplen = SvCUR(wrapped);
    re->wrapped = savepvn(SvPVX(wrapped), SvCUR(wrapped));
#else
    RX_WRAPPED(rx) = savepvn(SvPVX(wrapped), SvCUR(wrapped));
    RX_WRAPLEN(rx) = SvCUR(wrapped);
#if PERL_VERSION < 18 || PERL_VERSION > 26 /* else perl keeps the pointer there */
    SvLEN_set((SV*)rx, SvCUR(wrapped) + 1);
    /* as perl, else it is "" when joined to a pattern before 5.18 */
    SvPOK_on((SV*)rx);
#endif
#endif
    DEBUG_r(sv_dump((SV*)rx));

#if PERL_VERSION == 10
    /* Preserve a copy of the original pattern */
    re->prelen = (I32)plen;
    re->precomp = SAVEPVN(exp, plen);
#endif

    /* Store our private object */
    re->pprivate = ridata;

    /* If named captures are defined make rx->paren_names */
#if PERL_VERSION >= 14
    (void)pcre2_pattern_info(ridata->ri, PCRE2_INFO_NAMECOUNT, &namecount);

    if ((namecount <= 0) || (options & PCRE2_NO_AUTO_CAPTURE)) {
        re->paren_names = NULL;
    } else {
        PCRE2_make_nametable(re, ridata->ri, namecount);
    }
#endif

    /* Check how many parens we need */
    (void)pcre2_pattern_info(ridata->ri, PCRE2_INFO_CAPTURECOUNT, &nparens);
    re->nparens = nparens;
#if (PERL_VERSION == 37 && PERL_SUBVERSION >= 8) || PERL_VERSION > 37
    /* this is used to support Branch Reset (?|(a)|(b)) style patterns.
     * The physical buffer layout may be larger than the logical layout
     */
    re->logical_nparens = nparens;
#endif
    /* these are run time properties, they should be 0 after compile. They
     * should only be set after execution */
    re->lastparen = 0;
    re->lastcloseparen = 0;
    Newxz(re->offs, nparens + 1, regexp_paren_pair);

    /* return the regexp */
    return rx;
}

#if PERL_VERSION >= 18

/* code blocks are extracted like this:
  /a(?{$a=2;$b=3;($b)=$a})b/ =>
  expr: list - const 'a' + getvars + const '(?{$a=2;$b=3;($b)=$a})' + const 'b'

  TODO: pat_count > 1 and !expr (t/variable_expand.t)
 */
REGEXP*
PCRE2_op_comp(pTHX_ SV ** const patternp, int pat_count,
              OP *expr, const struct regexp_engine* eng,
              REGEXP *old_re,
              bool *is_bare_re, U32 orig_rx_flags, U32 pm_flags)
{
    SV *pattern = NULL;
    if (!patternp) {
        OP *o = expr;
        for (; !o || OP_CLASS(o) != OA_SVOP; o = o->op_next) ;
        if (o && OP_CLASS(o) == OA_SVOP) {
            /* having a single const op only? */
            if (o->op_next == o || o->op_next->op_type == OP_LIST) {
                pattern = cSVOPx_sv(o);
                DEBUG_r(PerlIO_printf(Perl_debug_log,
                    "PCRE2 op_comp: single const op \"%" SVf "\"\n", SVfARG(pattern)));
            }
            else { /* no, fallback to core with codeblocks */
                struct PCRE2_opts opts;
                PCRE2_read_opts(aTHX_ &opts);
                if (PCRE2_strict(&opts))
                    Perl_croak(aTHX_ "re::engine::PCRE2 strict: code blocks are not supported");
                DEBUG_r(PerlIO_printf(Perl_debug_log,
                    "PCRE2 op_comp: codeblock. fallback to core\n"));
                return Perl_re_op_compile
                    (aTHX_ patternp, pat_count, expr,
                     &PL_core_reg_engine,
                     old_re, is_bare_re, orig_rx_flags, pm_flags);
            }
        }
    } else if (pat_count > 1) {
        SV **svp;
        SV *concat = newSVpvn_flags("",0,SVs_TEMP);
        bool can_concat = TRUE; /* can we handle the concat patterns by ourselves? */
        DEBUG_r(PerlIO_printf(Perl_debug_log,
            "PCRE2 op_comp: multi pattern nargs=%d\n", pat_count));
        /* concat_pat problem: if all the members are ours (even core),
           concat by ourselves. #26 */
        for (svp = patternp; svp < patternp + pat_count; svp++) {
            SV *sv = SvROK(*svp) ? SvRV(*svp) : *svp;
            if (SvTYPE(sv) == SVt_REGEXP) {
                bool is_ours = RX_ENGINE((REGEXP*)sv) == &pcre2_engine;
                bool is_core = RX_ENGINE((REGEXP*)sv) == &PL_core_reg_engine;
                DEBUG_r(PerlIO_printf(Perl_debug_log,
                                      "  %" SVf " <%s engine>\n", SVfARG(sv),
                                      is_core ? "core" :
                                      is_ours ? "pcre" : "plugin"));
                if (!is_ours && !is_core) /* we can concat ours and core... */
                    can_concat = FALSE;
                if (can_concat) /* the REGEXP has no POK, it was "" */
                    sv_catsv(concat, newSVpvn_flags(RX_WRAPPED((REGEXP*)sv),
                                                    RX_WRAPLEN((REGEXP*)sv),
                                                    SVs_TEMP | SvUTF8(sv)));
                else if (!is_core) /* convert back to core for S_concat_pat */
                    *svp = (SV*)re_compile(sv, pm_flags);
            } else {
                if (can_concat && SvPOK(sv))
                    sv_catsv(concat, sv);
                else
                    can_concat = FALSE; /* ...but not others */
                DEBUG_r(PerlIO_printf(Perl_debug_log,
                                      "  %" SVf "\n", SVfARG(sv)));
            }
        }
        if (can_concat)
            pattern = concat;
        else {
            struct PCRE2_opts opts;
            PCRE2_read_opts(aTHX_ &opts);
            if (PCRE2_strict(&opts))
                Perl_croak(aTHX_ "re::engine::PCRE2 strict: can not join the parts of the pattern");
            return Perl_re_op_compile(aTHX_ patternp, pat_count, expr,
                                      &PL_core_reg_engine,
                                      old_re, is_bare_re, orig_rx_flags, pm_flags);
        }
    } else {
        SV *re = pattern = *patternp;
        /* foo =~ $qr: use the regexp itself, with its options, as perl
           does, and do not compile it again */
        if (SvROK(re))
            re = SvRV(re);
        if (SvTYPE(re) == SVt_REGEXP) {
            if (is_bare_re)
                *is_bare_re = TRUE;
            SvREFCNT_inc_simple_void_NN(re);
            return (REGEXP*)re;
        }
    }
    DEBUG_r(PerlIO_printf(Perl_debug_log,
        "PCRE2 op_comp: \"%" SVf "\" 0x%x 0x%x\n", SVfARG(pattern),
        orig_rx_flags, pm_flags));
    /* Not the other bits of pm_flags, like PMf_GLOBAL, which are the same as
       RXf_IS_ANCHORED on some perls */
    return PCRE2_comp(aTHX_ pattern,
                      orig_rx_flags | (pm_flags & RXf_PMf_COMPILETIME));
}
#endif

/* Set the string that the capture variables read. Perl asks for a copy if the
 * string could be modified while they are in use. Share the string buffer if
 * possible, as a copy for each match takes quadratic time in a //g loop. */
static void
PCRE2_set_subject(pTHX_ REGEXP * const rx, SV * const sv, char * const strbeg,
                  const STRLEN len, const U32 flags)
{
    regexp * const re = RegSV(rx);
    bool want_copy = (flags & REXEC_COPY_STR) ? TRUE : FALSE;
    char *copied = NULL;
#ifdef PERL_ANY_COW
    SV *shared = NULL;
#endif

#ifdef REXEC_BORROW_STR
    /* Perl offers to track changes to the string, which we do not support */
    if (flags & REXEC_BORROW_STR)
        want_copy = TRUE;
#endif

#ifdef PERL_ANY_COW
    if (want_copy && sv && SvPOK(sv) && SvPVX_const(sv) == strbeg
        && SvCUR(sv) == len) {
        shared = re->saved_copy;
        if (shared && SvPVX_const(shared) == strbeg) {
            SvREFCNT_inc_simple_void_NN(shared);
        }
        else if (SvCANCOW(sv)) {
#ifdef sv_setsv_cow
            shared = sv_setsv_cow(NULL, sv);
#else
            shared = newSV(0);
            sv_setsv_flags(shared, sv,
                SV_NOSTEAL|SV_COW_SHARED_HASH_KEYS|SV_COW_OTHER_PVS);
            if (!SvPOK(shared) || SvPVX_const(shared) != strbeg) {
                SvREFCNT_dec(shared);
                shared = NULL;
            }
#endif
        }
        else {
            shared = NULL;
        }
    }
    if (want_copy && !shared)
        copied = savepvn(strbeg, len);
    SvREFCNT_dec(re->saved_copy);
    re->saved_copy = shared;
#else
    if (want_copy)
        copied = savepvn(strbeg, len);
#endif

    if (RX_MATCH_COPIED(rx)) {
        Safefree(re->subbeg);
        RX_MATCH_COPIED_off(rx);
    }
    if (copied)
        RX_MATCH_COPIED_on(rx);
    re->subbeg = copied ? copied : strbeg;
    re->sublen = len;
}

/* Number of bytes from s to e which are not ASCII */
static STRLEN
PCRE2_count_high(const U8 *s, const U8 * const e)
{
    STRLEN n = 0;
    for (; s < e; s++)
        if (!UTF8_IS_INVARIANT(*s))
            n++;
    return n;
}

/* The offset in the string the UTF-8 buf was upgraded from */
static PCRE2_SIZE
PCRE2_downgraded_offset(const U8 * const buf, const PCRE2_SIZE off)
{
    PCRE2_SIZE i, n = off;
    for (i = 0; i < off; i++)
        if (UTF8_IS_CONTINUATION(buf[i]))
            n--;
    return n;
}

/* Whether a pcre2 match error is from one of its resource limits */
static bool
PCRE2_is_limit(const int rc)
{
    switch (rc) {
    case PCRE2_ERROR_MATCHLIMIT:
    case PCRE2_ERROR_RECURSIONLIMIT:
    case PCRE2_ERROR_JIT_STACKLIMIT:
#ifdef PCRE2_ERROR_HEAPLIMIT
    case PCRE2_ERROR_HEAPLIMIT:
#endif
        return TRUE;
    }
    return FALSE;
}

/* Match with the core engine. For patterns which exceed the limits of PCRE2,
   like .X(.+)+X, which the core engine handles with its super-linear cache. */
static I32
PCRE2_exec_core(pTHX_ REGEXP * const rx, char *stringarg, char *strend,
                char *strbeg, SSize_t minend, SV * sv, void *data, U32 flags)
{
    regexp * const re = RegSV(rx);
    struct re_engine_pcre2_data * const ridata = re->pprivate;
    regexp *core_re;
    I32 i;

    if (!ridata->core) {
        SV * const pat = newSVpvn_flags(RX_PRECOMP(rx), RX_PRELEN(rx),
                                        SVs_TEMP | (ridata->pat_utf8 ? SVf_UTF8 : 0));
        ridata->core = Perl_re_compile(aTHX_ pat, (re->extflags & RXf_PMf_COMPILETIME)
#ifdef RXf_UTF8
                                       | (ridata->pat_utf8 ? RXf_UTF8 : 0)
#endif
                                       );
    }
    DEBUG_r(PerlIO_printf(Perl_debug_log,
        "PCRE2 match limit: match /%s/ with the core engine\n", RX_WRAPPED(rx)));
    if (!CALLREGEXEC(ridata->core, stringarg, strend, strbeg, minend, sv,
                     data, flags))
        return 0;

    core_re = RegSV(ridata->core);
    RX_MATCH_UTF8_set(rx, sv ? cBOOL(DO_UTF8(sv)) : FALSE);
    if (!(flags & REXEC_NOT_FIRST))
        PCRE2_set_subject(aTHX_ rx, sv, strbeg, strend - strbeg, flags);
    for (i = 0; i <= (I32)re->nparens; i++) {
        if (i <= (I32)core_re->nparens) {
            re->offs[i].start = core_re->offs[i].start;
            re->offs[i].end   = core_re->offs[i].end;
        } else {
            re->offs[i].start = -1;
            re->offs[i].end   = -1;
        }
    }
    re->lastparen = core_re->lastparen;
    re->lastcloseparen = core_re->lastcloseparen;
    return 1;
}

I32
#if PERL_VERSION < 20
PCRE2_exec(pTHX_ REGEXP * const rx, char *stringarg, char *strend,
          char *strbeg, I32 minend, SV * sv,
          void *data, U32 flags)
#else
PCRE2_exec(pTHX_ REGEXP * const rx, char *stringarg, char *strend,
          char *strbeg, SSize_t minend, SV * sv,
          void *data, U32 flags)
#endif
{
    regexp * re = RegSV(rx);
    struct re_engine_pcre2_data *ridata = re->pprivate;
    const bool subj_utf8 = sv ? cBOOL(DO_UTF8(sv)) : FALSE;
    pcre2_code *ri = PCRE2_code_for(aTHX_ rx, ridata, subj_utf8);
    const char *subject = strbeg;
    PCRE2_SIZE length = strend - strbeg;
    PCRE2_SIZE offset = stringarg - strbeg;
    U8 *upgraded = NULL; /* a copy of the subject as UTF-8 */
    U32 options = subj_utf8 ? PCRE2_NO_UTF_CHECK : 0;
    PCRE2_SIZE *ovector;
    I32 rc;
    I32 i;
    PERL_UNUSED_ARG(data);

    if (!ri) {
        /* The subject is not UTF-8, but the pattern must be matched as
           UTF-8. A subject which is ASCII already is. */
        const STRLEN before = PCRE2_count_high((U8*)strbeg, (U8*)stringarg);
        ri = PCRE2_code_for(aTHX_ rx, ridata, TRUE);
        options = PCRE2_NO_UTF_CHECK;
        if (before || PCRE2_count_high((U8*)stringarg, (U8*)strend)) {
            STRLEN ulen = length;
            upgraded = bytes_to_utf8((U8*)strbeg, &ulen);
            subject = (const char*)upgraded;
            length = ulen;
            offset += before;
        }
    }

    /* minend is how far after stringarg the match must end. Perl uses this
       after an empty match, to not get the same one again. */
    if (minend > 0)
        options |= PCRE2_NOTEMPTY_ATSTART;

    assert(ridata->match_data);
    rc = PCRE2_ERROR_NOMATCH;
    if (ridata->dfa) {
        int workspace[PCRE2_DFA_WORKSPACE];
        rc = (I32)pcre2_dfa_match(ri, (PCRE2_SPTR8)subject, length, offset,
                                  options, ridata->match_data, ridata->mcontext,
                                  workspace, PCRE2_DFA_WORKSPACE);
        /* The first match is the longest, the others are no captures.
           0 is for more matches than the ovector can hold. */
        if (rc >= 0)
            rc = 1;
    }
    /* Patterns which the DFA matcher does not support are backtracked */
    if (rc < 0 && (!ridata->dfa || rc != PCRE2_ERROR_NOMATCH)) {
        if (ri == ridata->ri_utf ? ridata->utf_jit : ridata->bytes_jit)
            rc = (I32)pcre2_jit_match(ri, (PCRE2_SPTR8)subject, length, offset,
                                      options, ridata->match_data, ridata->mcontext);
        else
            rc = (I32)pcre2_match(ri, (PCRE2_SPTR8)subject, length, offset,
                                  options, ridata->match_data, ridata->mcontext);
        /* the interpreter has no JIT stack */
        if (rc == PCRE2_ERROR_JIT_STACKLIMIT)
            rc = (I32)pcre2_match(ri, (PCRE2_SPTR8)subject, length, offset,
                                  options | PCRE2_NO_JIT, ridata->match_data,
                                  ridata->mcontext);
    }
    /* Unless the limits were set on purpose */
    if (PCRE2_is_limit(rc) && !ridata->limits_set && !ridata->strict) {
        if (upgraded)
            Safefree(upgraded);
        return PCRE2_exec_core(aTHX_ rx, stringarg, strend, strbeg, minend,
                               sv, data, flags);
    }

    /* As perl for (*MARK:NAME) and such: on success $REGMARK is the last
       name, and $REGERROR false, on failure $REGERROR the last name. */
    if (ridata->verbarg && (rc >= 0 || rc == PCRE2_ERROR_NOMATCH)) {
        PCRE2_SPTR8 mark = pcre2_get_mark(ridata->match_data);
        SV * const yes = get_sv(rc >= 0 ? "REGMARK" : "REGERROR", GV_ADD);
        sv_setsv(get_sv(rc >= 0 ? "REGERROR" : "REGMARK", GV_ADD), &PL_sv_no);
        if (mark) {
            sv_setpv(yes, (const char *)mark);
            if (ri == ridata->ri_utf)
                SvUTF8_on(yes);
        }
        else
            sv_setsv(yes, &PL_sv_yes);
    }

    /* Matching failed */
    if (rc < 0) {
        if (upgraded)
            Safefree(upgraded);
        if (rc != PCRE2_ERROR_NOMATCH) {
            PCRE2_UCHAR buf[256];
            pcre2_get_error_message(rc, buf, sizeof(buf));
            Perl_croak(aTHX_ "PCRE2 match error: %s (%d)\n", buf, (int)rc);
        }
        return 0;
    }

    /* The captures are UTF-8 if the subject is */
    RX_MATCH_UTF8_set(rx, subj_utf8);

    /* In a later iteration of //g perl may still be using the first copy */
    if (!(flags & REXEC_NOT_FIRST))
        PCRE2_set_subject(aTHX_ rx, sv, strbeg, strend - strbeg, flags);

    ovector = pcre2_get_ovector_pointer(ridata->match_data);
    DEBUG_r(PerlIO_printf(Perl_debug_log,
        "PCRE2 match \"%.*s\" =~ /%s/: found %d matches\n",
        (int)length, subject, RX_WRAPPED(rx), rc-1));
    /* rc is one more than the highest group that matched */
    re->lastparen = rc - 1;
    re->lastcloseparen = rc - 1;
    for (i = 0; i <= (I32)re->nparens; i++) {
        PCRE2_SIZE start = ovector[i * 2];
        PCRE2_SIZE end   = ovector[i * 2 + 1];
        if (i >= rc || start == PCRE2_UNSET) {
            re->offs[i].start = -1;
            re->offs[i].end   = -1;
            continue;
        }
        DEBUG_r(PerlIO_printf(Perl_debug_log,
            "match[%d]: \"%.*s\" [%d,%d]\n",
            i, (int)(end - start), &subject[start], (int)start, (int)end));
        if (upgraded) {
            start = PCRE2_downgraded_offset(upgraded, start);
            end   = PCRE2_downgraded_offset(upgraded, end);
        }
        re->offs[i].start = start;
        re->offs[i].end   = end;
    }

    if (upgraded)
        Safefree(upgraded);
    return 1;
}

char *
#if PERL_VERSION < 20
PCRE2_intuit(pTHX_ REGEXP * const rx, SV * sv,
             char *strpos, char *strend, const U32 flags, re_scream_pos_data *data)
#else
PCRE2_intuit(pTHX_ REGEXP * const rx, SV * sv, const char *strbeg,
             char *strpos, char *strend, U32 flags, re_scream_pos_data *data)
#endif
{
	PERL_UNUSED_ARG(rx);
	PERL_UNUSED_ARG(sv);
#if PERL_VERSION >= 20
	PERL_UNUSED_ARG(strbeg);
#endif
	PERL_UNUSED_ARG(strpos);
	PERL_UNUSED_ARG(strend);
	PERL_UNUSED_ARG(flags);
	PERL_UNUSED_ARG(data);
    return NULL;
}

SV *
PCRE2_checkstr(pTHX_ REGEXP * const rx)
{
    PERL_UNUSED_ARG(rx);
    return NULL;
}

void
PCRE2_free(pTHX_ REGEXP * const rx)
{
    regexp *re = RegSV(rx);
    PCRE2_free_data(aTHX_ (struct re_engine_pcre2_data *)re->pprivate);
}

void *
PCRE2_dupe(pTHX_ REGEXP * const rx, CLONE_PARAMS *param)
{
    regexp *re = RegSV(rx);
    struct re_engine_pcre2_data *old = re->pprivate;
    struct re_engine_pcre2_data *ridata = calloc(1, sizeof(struct re_engine_pcre2_data));
    PERL_UNUSED_ARG(param);

    *ridata = *old;
    /* The copy has no JIT code, and each thread needs its own match data */
    if (old->ri_bytes) {
        ridata->ri_bytes = pcre2_code_copy(old->ri_bytes);
        if (old->bytes_jit)
            pcre2_jit_compile(ridata->ri_bytes, PCRE2_JIT_COMPLETE);
    }
    if (old->ri_utf) {
        ridata->ri_utf = pcre2_code_copy(old->ri_utf);
        if (old->utf_jit)
            pcre2_jit_compile(ridata->ri_utf, PCRE2_JIT_COMPLETE);
    }
    ridata->ri = old->ri == old->ri_utf ? ridata->ri_utf : ridata->ri_bytes;
    if (old->ccontext)
        ridata->ccontext = pcre2_compile_context_copy(old->ccontext);
    if (old->mcontext)
        ridata->mcontext = pcre2_match_context_copy(old->mcontext);
    ridata->core = NULL; /* compiled again when needed */
    ridata->match_data = pcre2_match_data_create_from_pattern(ridata->ri, NULL);
    return ridata;
}

SV *
PCRE2_package(pTHX_ REGEXP * const rx)
{
    PERL_UNUSED_ARG(rx);
    return newSVpvs("re::engine::PCRE2");
}

/*
 * Internal utility functions
 */

#if PERL_VERSION >= 14
void
PCRE2_make_nametable(regexp * const re, pcre2_code * const ri, const I32 namecount)
{
    unsigned char *name_table, *tabptr;
    U32 name_entry_size;
    int i;

    /* The name table */
    (void)pcre2_pattern_info(ri, PCRE2_INFO_NAMETABLE, &name_table);

    /* Size of each entry */
    (void)pcre2_pattern_info(ri, PCRE2_INFO_NAMEENTRYSIZE, &name_entry_size);

    re->paren_names = newHV();
    tabptr = name_table;

    for (i = 0; i < namecount; i++) {
        const char *key = (char*)tabptr + 2;
        I32 npar = (tabptr[0] << 8) | tabptr[1]; /* the groupno (little endian only?) */
        SV *sv = *hv_fetch(re->paren_names, key, strlen(key), TRUE);

        if (!sv)
            Perl_croak(aTHX_ "panic: paren_name hash element allocation failed");

        if (!SvPOK(sv)) {
            /* The first (and maybe only) entry with this name */
            (void)SvUPGRADE(sv, SVt_PVIV);
            /* buffer of I32 groupno */
            sv_setpvn(sv, (char *)&(npar), sizeof(I32));
            SvIOK_on(sv);
            SvIVX(sv) = 1;
        } else {
            /* duplicate names: An entry under this name has appeared before, append */
            IV count = SvIV(sv);
            STRLEN len = SvCUR(sv);
            I32 *pv = (I32*)SvPVX_const(sv);
            IV j;

            assert(count < namecount);
            assert(count <= len*sizeof(I32));
            for (j = 0; j < count; j++) {
                if (pv[j] == npar) {
                    count = 0;
                    break;
                }
            }

            if (count) {
                pv = (I32*)SvGROW(sv, len + sizeof(I32)+1);
                SvCUR_set(sv, len + sizeof(I32));
                pv[count] = npar;
                SvIVX(sv)++;
            }
        }

        tabptr += name_entry_size;
    }
}
#endif

/* Note: some pcre versions overwrite the uint32_t value, esp. size.
   because some values are longer, size_t vs u32! */
#define DECL_U32_PATTERN_INFO(rx,name,UCNAME) \
PERL_STATIC_INLINE U32 \
PCRE2_##name(REGEXP* rx)  {  \
    regexp *re = RegSV(rx); \
    struct re_engine_pcre2_data *ridata = re->pprivate; \
    pcre2_code *ri = ridata->ri; \
    U32 retval = -1; \
    pcre2_pattern_info(ri, PCRE2_INFO_##UCNAME, &retval);   \
    return retval; \
}
#define DECL_UV_PATTERN_INFO(rx,name,UCNAME) \
PERL_STATIC_INLINE UV \
PCRE2_##name(REGEXP* rx)  {  \
    regexp *re = RegSV(rx); \
    struct re_engine_pcre2_data *ridata = re->pprivate; \
    pcre2_code *ri = ridata->ri; \
    size_t retval = 0; \
    pcre2_pattern_info(ri, PCRE2_INFO_##UCNAME, &retval); \
    return (UV)retval; \
}
#define DECL_UNDEF_PATTERN_INFO(rx,name,UCNAME) \
PERL_STATIC_INLINE UV \
PCRE2_##name(REGEXP* rx)  {  \
    return (UV)-1; \
}

DECL_U32_PATTERN_INFO(rx, _alloptions, ALLOPTIONS)
DECL_U32_PATTERN_INFO(rx, _argoptions, ARGOPTIONS)
DECL_U32_PATTERN_INFO(rx, backrefmax, BACKREFMAX)
DECL_U32_PATTERN_INFO(rx, bsr, BSR)
DECL_U32_PATTERN_INFO(rx, capturecount, CAPTURECOUNT)
DECL_U32_PATTERN_INFO(rx, firstcodetype, FIRSTCODETYPE)
DECL_U32_PATTERN_INFO(rx, firstcodeunit, FIRSTCODEUNIT)
#ifdef PCRE2_INFO_HASBACKSLASHC
DECL_U32_PATTERN_INFO(rx, hasbackslashc, HASBACKSLASHC)
#endif
DECL_U32_PATTERN_INFO(rx, hascrorlf, HASCRORLF)
DECL_U32_PATTERN_INFO(rx, jchanged, JCHANGED)
DECL_U32_PATTERN_INFO(rx, lastcodetype, LASTCODETYPE)
DECL_U32_PATTERN_INFO(rx, lastcodeunit, LASTCODEUNIT)
DECL_U32_PATTERN_INFO(rx, matchempty, MATCHEMPTY)
DECL_U32_PATTERN_INFO(rx, maxlookbehind, MAXLOOKBEHIND)
DECL_U32_PATTERN_INFO(rx, minlength, MINLENGTH)
DECL_U32_PATTERN_INFO(rx, namecount, NAMECOUNT)
DECL_U32_PATTERN_INFO(rx, nameentrysize, NAMEENTRYSIZE)
DECL_U32_PATTERN_INFO(rx, newline, NEWLINE)

DECL_UV_PATTERN_INFO(rx, size, SIZE)
DECL_UV_PATTERN_INFO(rx, jitsize, JITSIZE)
#ifdef PCRE2_INFO_FRAMESIZE
DECL_UV_PATTERN_INFO(rx, framesize, FRAMESIZE)
#endif

/* Get or set a limit of the match context. The value is the one set in the
 * pattern like (*LIMIT_MATCH=n), else the one set by the option of use
 * re::engine::PCRE2 or by this method, else undef. */
static void
PCRE2_limit(pTHX_ REGEXP * const rx, const int limit, SV * const value,
            SV ** const retp)
{
    regexp *re = RegSV(rx);
    struct re_engine_pcre2_data *ridata = re->pprivate;
    static const char * const names[] = {
        "matchlimit", "depthlimit", "heaplimit", "offsetlimit"
    };
    int info = -1;
    uint32_t in_pattern;

    if (value) {
        int rc;
#ifdef PCRE2_USE_OFFSET_LIMIT
        if (limit == PCRE2_LIMIT_OFFSET && !(re->intflags & PCRE2_USE_OFFSET_LIMIT))
            Perl_croak(aTHX_ "offsetlimit needs a pattern compiled with "
                       "use re::engine::PCRE2 offsetlimit => N");
#endif
        rc = PCRE2_set_limit(ridata, limit, SvUV(value));
        if (rc)
            Perl_croak(aTHX_ "%s is not supported by this libpcre2-8", names[limit]);
    }
    switch (limit) {
    case PCRE2_LIMIT_MATCH: info = PCRE2_INFO_MATCHLIMIT; break;
    case PCRE2_LIMIT_DEPTH: info = PCRE2_INFO_RECURSIONLIMIT; break;
#ifdef PCRE2_INFO_HEAPLIMIT
    case PCRE2_LIMIT_HEAP: info = PCRE2_INFO_HEAPLIMIT; break;
#endif
    }
    if (info >= 0 && pcre2_pattern_info(ridata->ri, info, &in_pattern) == 0)
        *retp = sv_2mortal(newSVuv(in_pattern));
    else if (ridata->limits_set & (1 << limit))
        *retp = sv_2mortal(newSVuv(ridata->limits[limit]));
    else
        *retp = &PL_sv_undef;
}

MODULE = re::engine::PCRE2	PACKAGE = re::engine::PCRE2	PREFIX = PCRE2_
PROTOTYPES: ENABLE

void
PCRE2_ENGINE(...)
PROTOTYPE:
PPCODE:
    mXPUSHs(newSViv(PTR2IV(&pcre2_engine)));

# pattern options

#if 0

void
debug(REGEXP *rx, bool print_lengths=1)
CODE:
    regexp *re = RegSV(rx);
    pcre2_code *ri = (pcre2_code *)re->pprivate;
    FILE *f = stdout;
    pcre2_printint_8(ri,f,print_lengths);

#endif

U32
PCRE2__alloptions(REGEXP *rx)

U32
PCRE2__argoptions(REGEXP *rx)

U32
PCRE2_backrefmax(REGEXP *rx)

U32
PCRE2_bsr(REGEXP *rx)
CODE:
    RETVAL = PCRE2_bsr(rx);
    if (RETVAL == (U32)-1)
        XSRETURN_UNDEF;
OUTPUT:
    RETVAL

U32
PCRE2_capturecount(REGEXP *rx)

# returns a 256-bit table
void
firstbitmap(REGEXP *rx)
CODE:
    char* table;
    regexp *re = RegSV(rx);
    struct re_engine_pcre2_data *ridata = re->pprivate;
    pcre2_code *ri = ridata->ri;
    pcre2_pattern_info(ri, PCRE2_INFO_FIRSTBITMAP, &table);
    if (table) {
        ST(0) = sv_2mortal(newSVpvn(table, 256/8));
        XSRETURN(1);
    }
    XSRETURN_UNDEF;

U32
PCRE2_firstcodetype(REGEXP *rx)

U32
PCRE2_firstcodeunit(REGEXP *rx)

void
PCRE2_framesize(REGEXP *rx)
PPCODE:
#ifdef PCRE2_INFO_FRAMESIZE
    mXPUSHu(PCRE2_framesize(rx));
#else
    PERL_UNUSED_VAR(rx);
    XSRETURN_UNDEF;
#endif

void
PCRE2_hasbackslashc(REGEXP *rx)
PPCODE:
#ifdef PCRE2_INFO_HASBACKSLASHC
    mXPUSHu(PCRE2_hasbackslashc(rx));
#else
    XSRETURN_UNDEF;
#endif

U32
PCRE2_hascrorlf(REGEXP *rx)

void
heaplimit(REGEXP *rx, ...)
PROTOTYPE: $;$
PPCODE:
    PCRE2_limit(aTHX_ rx, PCRE2_LIMIT_HEAP, items > 1 ? ST(1) : NULL, &ST(0));
    XSRETURN(1);

U32
PCRE2_jchanged(REGEXP *rx)

UV
PCRE2_jitsize(REGEXP *rx)

UV
PCRE2_size(REGEXP *rx)

U32
PCRE2_lastcodetype(REGEXP *rx)

U32
PCRE2_lastcodeunit(REGEXP *rx)

U32
PCRE2_matchempty(REGEXP *rx)

void
matchlimit(REGEXP *rx, ...)
PROTOTYPE: $;$
PPCODE:
    PCRE2_limit(aTHX_ rx, PCRE2_LIMIT_MATCH, items > 1 ? ST(1) : NULL, &ST(0));
    XSRETURN(1);

U32
PCRE2_maxlookbehind(REGEXP *rx)

U32
PCRE2_minlength(REGEXP *rx)

U32
PCRE2_namecount(REGEXP *rx)

U32
PCRE2_nameentrysize(REGEXP *rx)

#if 0

SV*
nametable(REGEXP *rx)
PROTOTYPE: $
PPCODE:
    U8* table;
    regexp *re = RegSV(rx);
    struct re_engine_pcre2_data *ridata = re->pprivate;
    pcre2_code *ri = ridata->ri;
    pcre2_pattern_info(ri, PCRE2_INFO_NAMETABLE, &RETVAL);
    if (table)
        ST(0) = sv_2mortal(newSVpvn(table, strlen(table)));

#endif

U32
PCRE2_newline(REGEXP *rx)

void
depthlimit(REGEXP *rx, ...)
PROTOTYPE: $;$
ALIAS:
    recursionlimit = 1
PPCODE:
    PERL_UNUSED_VAR(ix);
    PCRE2_limit(aTHX_ rx, PCRE2_LIMIT_DEPTH, items > 1 ? ST(1) : NULL, &ST(0));
    XSRETURN(1);

void
offsetlimit(REGEXP *rx, ...)
PROTOTYPE: $;$
PPCODE:
    PCRE2_limit(aTHX_ rx, PCRE2_LIMIT_OFFSET, items > 1 ? ST(1) : NULL, &ST(0));
    XSRETURN(1);

void
PCRE2_JIT(...)
PROTOTYPE:
PPCODE:
    uint32_t jit;
    if (pcre2_config(PCRE2_CONFIG_JIT, &jit) < 0)
        XSRETURN_UNDEF;
    mXPUSHi(jit ? 1 : 0);
    XSRETURN(1);

#define RET_STR(name) \
    if (strEQc(opt, #name)) { \
        if (pcre2_config(PCRE2_CONFIG_##name, &retbuf) >= 0) { \
            ST(0) = sv_2mortal(newSVpvn(retbuf, strlen(retbuf))); \
        } else {                             \
            XSRETURN_UNDEF;                  \
        }                                    \
        XSRETURN(1);                         \
    }
#define RET_INT(name) \
    if (strEQc(opt, #name)) { \
        if (pcre2_config(PCRE2_CONFIG_##name, &retint) >= 0) {   \
            ST(0) = sv_2mortal(newSViv(retint)); \
        } else {                            \
            XSRETURN_UNDEF;                 \
        }                                   \
        XSRETURN(1);                        \
    }
#define RET_NO(name) \
    if (strEQc(opt, #name)) { \
        XSRETURN_UNDEF;       \
    }

void
PCRE2_config(char* opt)
PROTOTYPE: $
PPCODE:
    int retint;
    RET_STR(JITTARGET) else
    RET_STR(UNICODE_VERSION) else
    RET_STR(VERSION) else
    RET_INT(BSR) else
    RET_INT(JIT) else
    RET_INT(LINKSIZE) else
    RET_INT(MATCHLIMIT) else
    RET_INT(NEWLINE) else
    RET_INT(PARENSLIMIT) else
    RET_INT(UNICODE)
#ifdef PCRE2_CONFIG_DEPTHLIMIT
    RET_INT(DEPTHLIMIT) else
#else
    RET_NO(DEPTHLIMIT) else
#endif
#ifdef PCRE2_CONFIG_RECURSIONLIMIT
    RET_INT(RECURSIONLIMIT) else /* Obsolete synonym */
#else
    RET_NO(RECURSIONLIMIT) else
#endif
#ifdef PCRE2_CONFIG_STACKRECURSE
    RET_INT(STACKRECURSE) else   /* Obsolete. Always 0 in newer libs */
#else
    RET_NO(STACKRECURSE) else
#endif
#ifdef PCRE2_CONFIG_HEAPLIMIT
    RET_INT(HEAPLIMIT) else /* Since 10.30 only */
#else
    RET_NO(HEAPLIMIT) else
#endif
    Perl_croak(aTHX_ "Invalid config argument %s", opt);
