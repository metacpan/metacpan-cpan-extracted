#ifndef PERL_NO_GET_CONTEXT
#define PERL_NO_GET_CONTEXT
#endif

/* For versions of ExtUtils::ParseXS > 3.04_02, we need to
 * explicitly enforce exporting of XSUBs since we want to
 * refer to them using XS(). This isn't strictly necessary,
 * but it's by far the simplest way to be backwards-compatible.
 */
#define PERL_EUPXS_ALWAYS_EXPORT

#include "EXTERN.h"
#include "perl.h"

/* want this eeaarly, before perl spits in the soup with XSUB.h */
#include "cxsa_memory.h"

/* Modern Perls (5.14+) with PERL_NO_GET_CONTEXT already access interpreter
 * fields directly without needing the legacy PERL_CORE hack around XSUB.h. */
#include "XSUB.h"

#define NEED_croak_xs_usage
#define NEED_sv_unmagicext
#include "ppport.h"

#include "cxsa_main.h"
#include "cxsa_locking.h"

#define CXAA(name) XS_Class__XSAccessor__Array_ ## name
#define CXAH(name) XS_Class__XSAccessor_ ## name

#if defined(__GNUC__) || defined(__clang__)
#  define CXSA_NOINLINE __attribute__((noinline))
#elif defined(_MSC_VER)
#  define CXSA_NOINLINE __declspec(noinline)
#else
#  define CXSA_NOINLINE
#endif

static CXSA_NOINLINE void
cxsa_croak_invalid_hash(pTHX) {
    croak("Class::XSAccessor: invalid instance method invocant: no hash ref supplied");
}

static CXSA_NOINLINE void
cxsa_croak_invalid_array(pTHX) {
    croak("Class::XSAccessor: invalid instance method invocant: no array ref supplied");
}

static CXSA_NOINLINE void
cxsa_croak_hash_store_failed(pTHX) {
    croak("Failed to write new value to hash.");
}

static CXSA_NOINLINE void
cxsa_croak_array_store_failed(pTHX) {
    croak("Failed to write new value to array.");
}

#define CXA_CHECK_HASH(self)                                        \
STMT_START {                                                        \
    if (UNLIKELY(!(SvROK(self) && SvTYPE(SvRV(self)) == SVt_PVHV))) \
        cxsa_croak_invalid_hash(aTHX);                              \
} STMT_END

#define CXA_CHECK_ARRAY(self)                                       \
STMT_START {                                                        \
    if (UNLIKELY(!(SvROK(self) && SvTYPE(SvRV(self)) == SVt_PVAV))) \
        cxsa_croak_invalid_array(aTHX);                             \
} STMT_END

#if ((PERL_BCDVERSION >= 0x5016000) && (PERL_BCDVERSION < 0x5018001)) \
    || defined(CXSA_FORCE_LVALUE_CHECK)
#  define CXSA_CHECK_NOT_LVALUE()                                       \
STMT_START {                                                            \
    if (UNLIKELY(PL_op != NULL && PL_op->op_type == OP_ENTERSUB         \
                 && (PL_op->op_private & OPpLVAL_INTRO))) {             \
        const U8 cxsa_lval_mask_ = (PL_op->op_flags & OPf_WANT)         \
            ? (U8)OPpENTERSUB_LVAL_MASK                                 \
            : (U8)is_lvalue_sub();                                      \
        if (((PL_op->op_private & cxsa_lval_mask_)                      \
             & OPpENTERSUB_LVAL_MASK) == OPpLVAL_INTRO)                 \
            croak("Can't modify non-lvalue subroutine call");           \
    }                                                                   \
} STMT_END
#else
#  define CXSA_CHECK_NOT_LVALUE() NOOP
#endif

#ifdef hv_common_key_len
#  define CXSA_HASH_FETCH(hv, key, len, hash) \
      hv_common_key_len((hv), (key), (len), HV_FETCH_JUST_SV, NULL, (hash))
#  define CXSA_HASH_FETCH_LVALUE(hv, key, len, hash) \
      hv_common_key_len((hv), (key), (len), (HV_FETCH_JUST_SV|HV_FETCH_LVALUE), NULL, (hash))
#  define CXSA_HASH_EXISTS(hv, key, len, hash) \
      hv_common_key_len((hv), (key), (len), HV_FETCH_ISEXISTS, NULL, (hash))
#  define CXSA_HASH_DELETE(hv, key, len, hash, flags) \
      ((SV *)hv_common_key_len((hv), (key), (len), (HV_DELETE | (flags)), NULL, (hash)))
#else
#  define CXSA_HASH_FETCH(hv, key, len, hash) hv_fetch((hv), (key), (len), 0)
#  define CXSA_HASH_FETCH_LVALUE(hv, key, len, hash) hv_fetch((hv), (key), (len), 1)
#  define CXSA_HASH_EXISTS(hv, key, len, hash) hv_exists((hv), (key), (len))
#  define CXSA_HASH_DELETE(hv, key, len, hash, flags) hv_delete((hv), (key), (len), (flags))
#endif

#if (PERL_BCDVERSION >= 0x5008001) && defined(HvARRAY) && defined(HvMAX) \
    && defined(HeHASH) && defined(HeKLEN) && defined(HeKEY) && defined(HeVAL) \
    && defined(HeNEXT) && defined(HeKFLAGS) && defined(HVhek_UTF8) \
    && defined(HVhek_WASUTF8)
#  ifdef HvREHASH
#    define CXSA_HV_FAST_OK(hv) (!SvMAGICAL(hv) && !HvREHASH(hv))
#  else
#    define CXSA_HV_FAST_OK(hv) (!SvMAGICAL(hv))
#  endif

PERL_STATIC_INLINE HE *
cxsa_hv_find_he(HV *hv, const autoxs_hashkey *readfrom) {
    HE ** const array = HvARRAY(hv);
    if (LIKELY(array != NULL)) {
        const U32 hash = readfrom->hash;
        const I32 slen = readfrom->len;
        const I32 bytelen = (slen < 0) ? -slen : slen;
        const U8 want_utf8 = (slen < 0) ? HVhek_UTF8 : 0;
        HE *entry = array[hash & (I32)HvMAX(hv)];

        for (; entry; entry = HeNEXT(entry)) {
            if (HeHASH(entry) == hash
                && HeKLEN(entry) == bytelen
                && (U8)(HeKFLAGS(entry) & HVhek_UTF8) == want_utf8
                && memcmp(HeKEY(entry), readfrom->key, (size_t)bytelen) == 0)
            {
                return entry;
            }
        }
    }
    return NULL;
}

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    if (LIKELY(CXSA_HV_FAST_OK(hv))) {
        HE * const entry = cxsa_hv_find_he(hv, readfrom);
        if (LIKELY(entry != NULL)) {
            return LIKELY(HeVAL(entry) != &PL_sv_placeholder)
                ? &HeVAL(entry)
                : NULL;
        }
        if (LIKELY(!SvREADONLY(hv)))
            return NULL;
    }
    return CXSA_HASH_FETCH(hv, readfrom->key, readfrom->len, readfrom->hash);
}

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_lvalue_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    if (LIKELY(CXSA_HV_FAST_OK(hv))) {
        HE * const entry = cxsa_hv_find_he(hv, readfrom);
        if (LIKELY(entry != NULL
                   && HeVAL(entry) != &PL_sv_placeholder
                   && !(HeKFLAGS(entry) & HVhek_WASUTF8)))
        {
            return &HeVAL(entry);
        }
    }
    return CXSA_HASH_FETCH_LVALUE(hv, readfrom->key, readfrom->len, readfrom->hash);
}

PERL_STATIC_INLINE int
cxsa_hash_exists_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    if (LIKELY(CXSA_HV_FAST_OK(hv))) {
        HE * const entry = cxsa_hv_find_he(hv, readfrom);
        return entry != NULL && HeVAL(entry) != &PL_sv_placeholder;
    }
    return cBOOL(CXSA_HASH_EXISTS(hv, readfrom->key, readfrom->len, readfrom->hash));
}

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_if_exists_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    if (LIKELY(CXSA_HV_FAST_OK(hv))) {
        HE * const entry = cxsa_hv_find_he(hv, readfrom);
        if (LIKELY(entry != NULL)) {
            return LIKELY(HeVAL(entry) != &PL_sv_placeholder)
                ? &HeVAL(entry)
                : NULL;
        }
        if (LIKELY(!SvREADONLY(hv)))
            return NULL;
    }
    if (!CXSA_HASH_EXISTS(hv, readfrom->key, readfrom->len, readfrom->hash))
        return NULL;
    return CXSA_HASH_FETCH(hv, readfrom->key, readfrom->len, readfrom->hash);
}

#else

#define CXSA_HV_FAST_OK(hv) (!SvMAGICAL(hv))

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    return CXSA_HASH_FETCH(hv, readfrom->key, readfrom->len, readfrom->hash);
}

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_lvalue_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    return CXSA_HASH_FETCH_LVALUE(hv, readfrom->key, readfrom->len, readfrom->hash);
}

PERL_STATIC_INLINE int
cxsa_hash_exists_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    return cBOOL(CXSA_HASH_EXISTS(hv, readfrom->key, readfrom->len, readfrom->hash));
}

PERL_STATIC_INLINE SV **
cxsa_hash_fetch_if_exists_fast(pTHX_ HV *hv, const autoxs_hashkey *readfrom) {
    if (!CXSA_HASH_EXISTS(hv, readfrom->key, readfrom->len, readfrom->hash))
        return NULL;
    return CXSA_HASH_FETCH(hv, readfrom->key, readfrom->len, readfrom->hash);
}

#endif

#define CXSA_FLAG_CHAINED  1
#define CXSA_FLAG_WEAK_REF 2

#define CXSA_HASH_STORE(hv, readfrom, newvalue) STMT_START {                \
  SV ** const cxsa_svp = cxsa_hash_fetch_lvalue_fast(aTHX_ (hv), (readfrom)); \
  SV *cxsa_slot;                                                            \
  SV * const cxsa_nv = (newvalue);                                          \
  if (UNLIKELY(cxsa_svp == NULL))                                           \
    cxsa_croak_hash_store_failed(aTHX);                                     \
  cxsa_slot = *cxsa_svp;                                                    \
  if (LIKELY(!SvROK(cxsa_slot) && !SvMAGICAL(cxsa_slot) && !SvMAGICAL(cxsa_nv))) { \
    SvSetMagicSV_nosteal(cxsa_slot, cxsa_nv);                               \
  }                                                                         \
  else {                                                                    \
    ENTER;                                                                  \
    SvREFCNT_inc(cxsa_slot);                                                \
    SAVEFREESV(cxsa_slot);                                                  \
    SvSetMagicSV_nosteal(cxsa_slot, cxsa_nv);                               \
    LEAVE;                                                                  \
  }                                                                         \
} STMT_END

PERL_STATIC_INLINE SV *
cxsa_hash_store_weak(pTHX_ HV * const hv, const autoxs_hashkey *readfrom, SV * const newvalue) {
  SV **svp = cxsa_hash_fetch_lvalue_fast(aTHX_ hv, readfrom);
  SV *slot;
  if (UNLIKELY(svp == NULL))
    cxsa_croak_hash_store_failed(aTHX);
  slot = *svp;
  if (UNLIKELY(SvRMAGICAL(hv) && mg_find((SV *)hv, PERL_MAGIC_tied) != NULL)) {
    ENTER;
    SvREFCNT_inc(slot);
    SAVEFREESV(slot);
    SvSetMagicSV_nosteal(slot, newvalue);
    if (SvROK(slot) && !SvWEAKREF(slot))
      sv_rvweaken(slot);
    LEAVE;
    return slot;
  }
  if (LIKELY(!SvROK(slot) && !SvMAGICAL(slot) && !SvMAGICAL(newvalue) && !SvMAGICAL(hv))) {
    SvSetMagicSV_nosteal(slot, newvalue);
    if (SvROK(slot) && !SvWEAKREF(slot))
      sv_rvweaken(slot);
    return slot;
  }
  {
    SV *out_sv;
    ENTER;
    SvREFCNT_inc((SV *)hv);
    SAVEFREESV((SV *)hv);
    SvREFCNT_inc(slot);
    SAVEFREESV(slot);
    SvSetMagicSV_nosteal(slot, newvalue);
    svp = cxsa_hash_fetch_fast(aTHX_ hv, readfrom);
    if (LIKELY(svp != NULL)) {
      if (SvROK(*svp) && !SvWEAKREF(*svp))
        sv_rvweaken(*svp);
      out_sv = *svp;
      if (UNLIKELY(SvREFCNT((SV *)hv) == 1))
        out_sv = sv_mortalcopy(out_sv);
    }
    else {
      out_sv = &PL_sv_undef;
    }
    LEAVE;
    return out_sv;
  }
}

PERL_STATIC_INLINE SV **
cxsa_array_fetch_fast(pTHX_ AV *av, const I32 index) {
    if (LIKELY(!SvRMAGICAL(av))) {
        const SSize_t size = AvFILLp(av) + 1;
        if (LIKELY((Size_t)index < (Size_t)size)) {
            SV ** const svp = &AvARRAY(av)[index];
#if PERL_BCDVERSION < 0x5020000
            if (LIKELY(*svp != NULL && *svp != &PL_sv_undef))
#else
            if (LIKELY(*svp != NULL))
#endif
                return svp;
        }
        return NULL;
    }
    return av_fetch(av, index, 0);
}

PERL_STATIC_INLINE SV **
cxsa_array_fetch_if_exists_fast(pTHX_ AV *av, const I32 index) {
    if (LIKELY(!SvRMAGICAL(av))) {
        const SSize_t size = AvFILLp(av) + 1;
        if (LIKELY((Size_t)index < (Size_t)size)) {
            SV ** const svp = &AvARRAY(av)[index];
#if PERL_BCDVERSION < 0x5020000
            if (LIKELY(*svp != NULL && *svp != &PL_sv_undef))
#else
            if (LIKELY(*svp != NULL))
#endif
                return svp;
        }
        return NULL;
    }
    if (!av_exists(av, index))
        return NULL;
    return av_fetch(av, index, 0);
}

PERL_STATIC_INLINE SV **
cxsa_array_fetch_lvalue_fast(pTHX_ AV *av, const I32 index) {
    if (LIKELY(!SvRMAGICAL(av))) {
        const SSize_t size = AvFILLp(av) + 1;
        if (LIKELY((Size_t)index < (Size_t)size)) {
            SV ** const svp = &AvARRAY(av)[index];
            if (LIKELY(*svp != NULL && *svp != &PL_sv_undef))
                return svp;
        }
    }
    return av_fetch(av, index, 1);
}

#define CXSA_ARRAY_STORE(av, index, newvalue) STMT_START {                  \
  SV ** const cxsa_svp = cxsa_array_fetch_lvalue_fast(aTHX_ (av), (index)); \
  SV *cxsa_slot;                                                            \
  SV * const cxsa_nv = (newvalue);                                          \
  if (UNLIKELY(cxsa_svp == NULL))                                           \
    cxsa_croak_array_store_failed(aTHX);                                    \
  cxsa_slot = *cxsa_svp;                                                    \
  if (LIKELY(!SvROK(cxsa_slot) && !SvMAGICAL(cxsa_slot) && !SvMAGICAL(cxsa_nv))) { \
    SvSetMagicSV_nosteal(cxsa_slot, cxsa_nv);                               \
  }                                                                         \
  else {                                                                    \
    ENTER;                                                                  \
    SvREFCNT_inc(cxsa_slot);                                                \
    SAVEFREESV(cxsa_slot);                                                  \
    SvSetMagicSV_nosteal(cxsa_slot, cxsa_nv);                               \
    LEAVE;                                                                  \
  }                                                                         \
} STMT_END

PERL_STATIC_INLINE SV *
cxsa_array_store_weak(pTHX_ AV * const av, const I32 index, SV * const newvalue) {
  SV **svp = cxsa_array_fetch_lvalue_fast(aTHX_ av, index);
  SV *slot;
  if (UNLIKELY(svp == NULL))
    cxsa_croak_array_store_failed(aTHX);
  slot = *svp;
  if (UNLIKELY(SvRMAGICAL(av) && mg_find((SV *)av, PERL_MAGIC_tied) != NULL)) {
    ENTER;
    SvREFCNT_inc(slot);
    SAVEFREESV(slot);
    SvSetMagicSV_nosteal(slot, newvalue);
    if (SvROK(slot) && !SvWEAKREF(slot))
      sv_rvweaken(slot);
    LEAVE;
    return slot;
  }
  if (LIKELY(!SvROK(slot) && !SvMAGICAL(slot) && !SvMAGICAL(newvalue) && !SvRMAGICAL(av))) {
    SvSetMagicSV_nosteal(slot, newvalue);
    if (SvROK(slot) && !SvWEAKREF(slot))
      sv_rvweaken(slot);
    return slot;
  }
  {
    SV *out_sv;
    ENTER;
    SvREFCNT_inc((SV *)av);
    SAVEFREESV((SV *)av);
    SvREFCNT_inc(slot);
    SAVEFREESV(slot);
    SvSetMagicSV_nosteal(slot, newvalue);
    svp = cxsa_array_fetch_fast(aTHX_ av, index);
    if (LIKELY(svp != NULL)) {
      if (SvROK(*svp) && !SvWEAKREF(*svp))
        sv_rvweaken(*svp);
      out_sv = *svp;
      if (UNLIKELY(SvREFCNT((SV *)av) == 1))
        out_sv = sv_mortalcopy(out_sv);
    }
    else {
      out_sv = &PL_sv_undef;
    }
    LEAVE;
    return out_sv;
  }
}

PERL_STATIC_INLINE int
cxsa_sv_is_defined(pTHX_ SV * const val) {
  if (UNLIKELY(SvGMAGICAL(val))) {
    int res;
    ENTER;
    SvREFCNT_inc(val);
    SAVEFREESV(val);
    mg_get(val);
    res = cBOOL(SvOK(val));
    LEAVE;
    return res;
  }
  return cBOOL(SvOK(val));
}

static HV *
cxsa_resolve_ctor_stash(pTHX_ SV * const class_sv) {
  HV *stash;
  SvGETMAGIC(class_sv);
  if (UNLIKELY(!SvOK(class_sv)))
    croak("Can't call constructor on an undefined value");
  if (SvROK(class_sv)) {
    SV * const referent = SvRV(class_sv);
    if (UNLIKELY(!SvOBJECT(referent)))
      croak("Can't call constructor on an unblessed reference");
    stash = SvSTASH(referent);
  }
  else {
    stash = gv_stashsv(class_sv, GV_ADD);
  }
  if (UNLIKELY(!stash))
    croak("Can't bless into an invalid package");
  return stash;
}

/*
 * chocolateboy: 2009-09-06 - 2009-11-14:
 *
 * entersub OPs that call our accessors are optimized (i.e. replaced with optimized versions)
 * in versions of perl >= 5.10.0. This section describes the implementation.
 *
 * TL;DR: the first time one of our fast (XS) accessors is called, we reach up into the
 * calling OP (OP_ENTERSUB) and change its implementation (PL_op->op_ppaddr) to an optimized
 * version that takes advantage of the fact that our accessors are straightforward hash/array lookups.
 * In order for this to work safely, we need to be able to disable/prevent this optimization
 * in some circumstances. This is done by setting a "don't optimize me" flag on the entersub OP.
 * Prior to 5.10.0, there were no spare bits available on entersub OPs we could use for this, but
 * perls >= 5.10.0 have a new OP member called op_spare that gives us 3 whole bits to play with!
 *
 * First, some preliminaries: a method call is performed as a subroutine call at the OP
 * level. There's some additional work to look up the method CV and push the invocant
 * on the stack, but the current OP inside a method call is the subroutine call OP, OP_ENTERSUB.
 *
 * Two distinct invocations of the same method will have two entersub OPs and will receive
 * the same CV on the stack:
 *
 *     $foo->bar(...); # OP 1: CV 1
 *     $foo->bar(...); # OP 2: CV 1
 *
 * There are also situations in which the same entersub OP calls more than one CV:
 *
 *     $foo->$_() for ('foo', 'bar'); # OP 1: CV 1, CV 2
 *
 * Inside each Class::XSAccessor XSUB, we can access the current entersub OP (PL_op).
 * The default entersub implementation (pp_entersub in pp_hot.c) has a lot of boilerplate for
 * dealing with all the different ways in which subroutines can be called. It sets up
 * and tears down a new scope; it deals with the fact that the code ref can be passed
 * in as a GV or CV; and it has numerous conditional statements to deal with the various
 * different types of CV.
 *
 * For our XSUB accessors, we don't need most of that. We don't need to open a new scope;
 * the subroutine is almost always a CV (that's what OP_METHOD and OP_METHOD_NAMED usually return);
 * and we don't need to deal with all the non-XSUB cases. This allows us to replace the
 * OP's implementation (op_ppaddr) with a version optimized for our simple XSUBs. (This
 * is inspired by B::XSUB::Dumber: nothingmuch++)
 *
 * We do this inside the accessor i.e. at runtime. We can also back out the optimization
 * if a call site proves to be dynamic e.g. if a method is redefined or the method is
 * called with multiple different CVs (see below).
 *
 * In practice, this is rarely the case. the vast majority of method calls in perl,
 * and in most dynamic languages (cf. Google's v8), behave like method calls in static
 * languages. for instance, 97% of the call sites exercised by perl 5.10.0's test suite are
 * monomorphic.
 *
 * We only replace the op_ppaddr pointer of entersub OPs that use the default pp_entersub.
 * this ensures we don't interfere with any modules that assign a new op_ppaddr e.g.
 * Data::Alias, Faster. it also ensures we don't tread on our own toes and repeatedly
 * re-assign the same optimized entersub.
 *
 * There's one optimized entersub for each type of Class::XSAccessor accessor. To save typing,
 * they're generated by C preprocessor macros i.e. poor man's generic programming.
 *
 * If, for some reason, the entersub should not be optimized, a flag is set on the
 * entersub OP. This flag is detected inside the accessor. If the flag is set,
 * the accessor will never try to optimize the entersub OP.
 *
 * There are a number of situations in which optimization is disabled.
 *
 * 1) if the entersub is not perl's default entersub i.e. if another module has
 * provided its own entersub implementation, then we don't replace it.
 *
 * 2) if the call site is dynamic. the optimized entersub is optimized for a particular
 * type of Class::XSAccessor accessor (e.g. getter, setter, predicate &c.). if
 * an optimized entersub finds itself invoking a function other than the
 * specific XSUB it's tailored for, then the entersub optimization is disabled.
 * This also applies if a method is redefined so that an optimized
 * entersub is passed a different type of CV than the one it's optimized for.
 *
 * 1) is detected inside the accessor. 2) is detected inside the optimized entersub.
 * In the second case, we reinstate the previous entersub, which by 1) was perl's pp_entersub.
 *
 * Note: Class::XSAccessor XSUBs continue to optimize "new" call sites, regardless of what may
 * have happened to a "previous" OP or what may happen to a "subsequent" OP. Take the following
 * example:
 *
 *     1: package Example;
 *     2:
 *     3: use Class::XSAccessor { getters => 'foo' };
 *     4:
 *     5: for (1 .. 10) {
 *     6:     $self->foo();
 *     7:     $self->$_ for ('foo', 'bar');
 *     8:     $self->foo();
 *     9: }
 *
 * Here, line 6 is optimized as normal. Line 7 is optimized on the first call, when $_ is "foo",
 * but the optimization is disabled on the second call, when $_ is "bar", because &Example::bar
 * is not a Class::XSAccessor getter. All subsequent calls on line 7, use perl's default entersub.
 * Line 8 is optimized as normal. i.e. the disabled optimization on line 7 doesn't affect subsequent
 * optimizations. On line 7, only the entersub OP is "pessimized". &Example::foo continues to "look for"
 * "new" entersub OPs to optimize. Indeed, any calls to &Example::foo will get the optimization treatment,
 * even call sites outside the Example package/file.
 *
 * The following CXAA_OPTIMIZE_ENTERSUB* (Array) and CXAH_OPTIMIZE_ENTERSUB* (Hash) macros are
 * called from within our accessors to install the optimized entersub (if possible).
 * The CXAA_GENERATE_ENTERSUB* and CXAH_GENERATE_ENTERSUB* macros further down
 * generate optimized entersubs for the accessors defined in XS/Array.xs and XS/Hash.xs.
 */

#if (PERL_BCDVERSION >= 0x5010000)
#define CXA_ENABLE_ENTERSUB_OPTIMIZATION
#endif

#ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION

#define CXA_OPTIMIZATION_OK(op) ((op->op_spare & 1) != 1)
#define CXA_DISABLE_OPTIMIZATION(op) (op->op_spare |= 1)
#define CXA_OP_MAY_BE_LVALUE(op) \
    (((op)->op_private & OPpLVAL_INTRO) && !((op)->op_flags & OPf_WANT))

/* see t/08hash_entersub.t */
#define CXAH_OPTIMIZE_ENTERSUB_TEST(name)                                     \
STMT_START {                                                                  \
    if (PL_op != NULL) {                                                      \
        /* print op_spare so that we get failing tests if perl starts using it */ \
        warn("cxah: accessor: op_spare: %u", PL_op->op_spare);                \
                                                                              \
        if (PL_op->op_ppaddr == CXA_DEFAULT_ENTERSUB) {                       \
            if (CXA_OPTIMIZATION_OK(PL_op)) {                                 \
                warn("cxah: accessor: optimizing entersub");                  \
                PL_op->op_ppaddr = cxah_entersub_ ## name;                    \
            } else {                                                          \
                warn("cxah: accessor: entersub optimization has been disabled"); \
            }                                                                 \
        } else if (PL_op->op_ppaddr == cxah_entersub_ ## name) {              \
            warn("cxah: accessor: entersub has been optimized");              \
        }                                                                     \
    }                                                                         \
} STMT_END

#define CXAH_OPTIMIZE_ENTERSUB(name)                                         \
STMT_START {                                                                 \
    if (UNLIKELY(PL_op != NULL                                               \
                 && (PL_op->op_ppaddr == CXA_DEFAULT_ENTERSUB)               \
                 && CXA_OPTIMIZATION_OK(PL_op))) {                           \
        if (UNLIKELY(CXA_OP_MAY_BE_LVALUE(PL_op))) {                         \
            CXA_DISABLE_OPTIMIZATION(PL_op);                                 \
        } else {                                                             \
            PL_op->op_ppaddr = cxah_entersub_ ## name;                       \
        }                                                                    \
    }                                                                        \
} STMT_END

#define CXAA_OPTIMIZE_ENTERSUB(name)                                         \
STMT_START {                                                                 \
    if (UNLIKELY(PL_op != NULL                                               \
                 && (PL_op->op_ppaddr == CXA_DEFAULT_ENTERSUB)               \
                 && CXA_OPTIMIZATION_OK(PL_op))) {                           \
        if (UNLIKELY(CXA_OP_MAY_BE_LVALUE(PL_op))) {                         \
            CXA_DISABLE_OPTIMIZATION(PL_op);                                 \
        } else {                                                             \
            PL_op->op_ppaddr = cxaa_entersub_ ## name;                       \
        }                                                                    \
    }                                                                        \
} STMT_END

#else /* if CXA_ENABLE_ENTERSUB_OPTIMIZATION is not defined... */

#define CXAA_GENERATE_ENTERSUB(name)
#define CXAA_OPTIMIZE_ENTERSUB(name)
#define CXAH_GENERATE_ENTERSUB(name)
#define CXAH_OPTIMIZE_ENTERSUB(name)
#define CXAH_GENERATE_ENTERSUB_TEST(name)
#define CXAH_OPTIMIZE_ENTERSUB_TEST(name)

#endif /* end #ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION */

/*
 * VMS mangles XSUB names so that they're less than 32 characters, and
 * ExtUtils::ParseXS provides no way to XS-ify XSUB names that appear
 * anywhere else but in the XSUB definition.
 *
 * The mangling is deterministic, so we can translate from every other
 * platform => VMS here
 *
 * This will probably never get used.
 */

/* FIXME: redo this to include new names */
#ifdef VMS
#define Class__XSAccessor_lvalue_accessor Class_XSAcc_lvacc
#define Class__XSAccessor_array_setter Cs_XSAcesor_ary_set
#define Class__XSAccessor_array_accessor Cs_XSAcesor_ary_accessor
#define Class__XSAccessor_chained_setter Clas_XSAcesor_chained_seter
#define Class__XSAccessor_chained_accessor Clas_XSAcesor_chained_acesor
#define Class__XSAccessor_weak_setter Clas_XSAcesor_weak_seter
#define Class__XSAccessor_weak_chained_setter Clas_XSAcesor_wk_cid_seter
#define Class__XSAccessor_weak_accessor Clas_XSAcesor_weak_acesor
#define Class__XSAccessor_weak_chained_accessor Clas_XSAcesor_wk_cid_acesor
#define Class__XSAccessor_lazy_getter Clas_XSAcesor_lazy_geter
#define Class__XSAccessor_lazy_accessor Clas_XSAcesor_lazy_acesor
#define Class__XSAccessor_lazy_chained_accessor Clas_XSAcesor_lz_cid_acesor
#define Class__XSAccessor_lazy_weak_accessor Clas_XSAcesor_lz_wk_acesor
#define Class__XSAccessor_lazy_weak_chained_accessor Clas_XSAcesor_lz_wk_cid_ac
#define Class__XSAccessor_exists_predicate Clas_XSAcesor_eprdicate
#define Class__XSAccessor_defined_predicate Clas_XSAcesor_dprdicate
#define Class__XSAccessor_clearer Clas_XSAcesor_clearer
#define Class__XSAccessor_constructor Class_XSAccessor_constructor
#define Class__XSAccessor_constant_false Clas_XSAcesor_constant_false
#define Class__XSAccessor_constant_true Clas_XSAcesor_constant_true
#define Class__XSAccessor__Array_getter Clas_XSAcesor_Aray_geter
#define Class__XSAccessor__Array_lvalue_accessor Class_XSAcc_Ay_lvacc
#define Class__XSAccessor__Array_setter Clas_XSAcesor_Aray_seter
#define Class__XSAccessor__Array_chained_setter Cs_XSAs_Ay_cid_seter
#define Class__XSAccessor__Array_accessor Clas_XSAcesor_Aray_acesor
#define Class__XSAccessor__Array_chained_accessor Cs_XSAs_Ay_cid_acesor
#define Class__XSAccessor__Array_weak_setter Cs_XSAs_Ay_wk_seter
#define Class__XSAccessor__Array_weak_chained_setter Cs_XSAs_Ay_wk_cid_seter
#define Class__XSAccessor__Array_weak_accessor Cs_XSAs_Ay_wk_acesor
#define Class__XSAccessor__Array_weak_chained_accessor Cs_XSAs_Ay_wk_cid_acesor
#define Class__XSAccessor__Array_lazy_getter Cs_XSAs_Ay_lazy_geter
#define Class__XSAccessor__Array_lazy_accessor Cs_XSAs_Ay_lazy_acesor
#define Class__XSAccessor__Array_lazy_chained_accessor Cs_XSAs_Ay_lz_cid_acesor
#define Class__XSAccessor__Array_lazy_weak_accessor Cs_XSAs_Ay_lz_wk_acesor
#define Class__XSAccessor__Array_lazy_weak_chained_accessor Cs_XSAs_Ay_lz_wk_cid_ac
#define Class__XSAccessor__Array_predicate Clas_XSAcesor_Aray_predicate
#define Class__XSAccessor__Array_clearer Clas_XSAcesor_Aray_clearer
#define Class__XSAccessor__Array_constructor Cs_XSAs_Ay_constructor
#define Class__XSAccessor__Array_positional_constructor Cs_XSAs_Ay_pos_ctor
#endif

#define CXSA_LAZY_STATIC  1
#define CXSA_LAZY_CODE    2
#define CXSA_LAZY_BUILDER 3

static MGVTBL cxsa_lazy_mg_vtbl;

static void
cxsa_detach_lazy_spec(pTHX_ CV *cv) {
    if (!SvMAGIC((SV *)cv))
        return;
#ifdef sv_unmagicext
    sv_unmagicext((SV *)cv, PERL_MAGIC_ext, &cxsa_lazy_mg_vtbl);
#else
    {
        MAGIC **mgp = &SvMAGIC((SV *)cv);
        while (*mgp) {
            MAGIC * const mg = *mgp;
            if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &cxsa_lazy_mg_vtbl) {
                *mgp = mg->mg_moremagic;
                if (mg->mg_flags & MGf_REFCOUNTED)
                    SvREFCNT_dec(mg->mg_obj);
                Safefree(mg);
            }
            else {
                mgp = &mg->mg_moremagic;
            }
        }
        mg_magical((SV *)cv);
    }
#endif
}

static AV *
cxsa_build_lazy_spec_av(pTHX_ IV mode, SV *spec_sv, UV flags) {
    AV *av;
    SV *copy;
    SvGETMAGIC(spec_sv);
    if (mode == CXSA_LAZY_STATIC) {
        if (SvROK(spec_sv))
            croak("Invalid 'default' for XS lazy accessor: expected non-reference scalar");
    }
    else if (mode == CXSA_LAZY_CODE) {
        if (!SvROK(spec_sv) || SvTYPE(SvRV(spec_sv)) != SVt_PVCV)
            croak("Invalid 'default' for XS lazy accessor: expected CODE reference");
    }
    else if (mode == CXSA_LAZY_BUILDER) {
        STRLEN len;
        const char *pv;
        if (!SvOK(spec_sv) || SvROK(spec_sv))
            croak("Invalid 'builder' for XS lazy accessor: expected non-empty method name");
        pv = SvPV_nomg(spec_sv, len);
        if (len == 0)
            croak("Invalid 'builder' for XS lazy accessor: expected non-empty method name");
        if (strlen(pv) != (size_t)len)
            croak("Builder method name contains embedded NUL byte");
    }
    else {
        croak("Invalid lazy mode %" IVdf, mode);
    }

    av = (AV *)sv_2mortal((SV *)newAV());
    av_extend(av, 2);
    copy = newSV(0);
    sv_setsv_nomg(copy, spec_sv);
    if (UNLIKELY(!av_store(av, 0, newSViv(mode))
                 || !av_store(av, 1, copy)
                 || !av_store(av, 2, newSVuv(flags)))) {
        if (AvFILLp(av) < 1)
            SvREFCNT_dec(copy);
        croak("Failed to store lazy accessor specification");
    }
    return av;
}

static void
cxsa_attach_lazy_spec_av(pTHX_ CV *cv, AV *av) {
    cxsa_detach_lazy_spec(aTHX_ cv);
    sv_magicext((SV *)cv, (SV *)av, PERL_MAGIC_ext, &cxsa_lazy_mg_vtbl, NULL, 0);
}

PERL_STATIC_INLINE AV *
cxsa_find_lazy_av(CV *cv) {
    MAGIC *mg;
    for (mg = SvMAGIC((SV *)cv); mg; mg = mg->mg_moremagic) {
        if (mg->mg_type == PERL_MAGIC_ext && mg->mg_virtual == &cxsa_lazy_mg_vtbl)
            return (AV *)mg->mg_obj;
    }
    return NULL;
}

static SV *
cxsa_build_lazy_value(pTHX_ CV *cv, SV *self, UV *out_flags) {
    AV * const av = cxsa_find_lazy_av(cv);
    IV mode;
    SV *spec_sv;
    SV **svp;

    if (UNLIKELY(av == NULL))
        croak("Class::XSAccessor: missing lazy specification on CV");

    svp = av_fetch(av, 0, 0);
    mode = svp ? SvIV(*svp) : 0;
    svp = av_fetch(av, 1, 0);
    spec_sv = svp ? *svp : &PL_sv_undef;
    svp = av_fetch(av, 2, 0);
    *out_flags = svp ? SvUV(*svp) : 0;

    if (mode == CXSA_LAZY_STATIC)
        return spec_sv;

    if (mode != CXSA_LAZY_CODE && mode != CXSA_LAZY_BUILDER)
        croak("Invalid lazy mode %" IVdf, mode);

    {
        dSP;
        SV *res;
        SvREFCNT_inc(spec_sv);
        SAVEFREESV(spec_sv);
        PUSHMARK(SP);
        XPUSHs(self);
        PUTBACK;
        call_sv(spec_sv, (mode == CXSA_LAZY_BUILDER) ? (G_SCALAR | G_METHOD) : G_SCALAR);
        SPAGAIN;
        res = POPs;
        SvREFCNT_inc(res);
        SAVEFREESV(res);
        PUTBACK;
        return res;
    }
}

static SV *
cxsa_hash_lazy_miss(pTHX_ CV *cv, SV *self, const autoxs_hashkey *readfrom, I32 gimme) {
    HV * const hv = (HV *)SvRV(self);
    SV *out_sv = NULL;
    UV flags = 0;

    ENTER;
    SvREFCNT_inc((SV *)hv);
    SAVEFREESV((SV *)hv);

    {
        SV *val;
        ENTER;
        SAVETMPS;
        val = cxsa_build_lazy_value(aTHX_ cv, self, &flags);
        if (flags & CXSA_FLAG_WEAK_REF) {
            (void)cxsa_hash_store_weak(aTHX_ hv, readfrom, val);
        }
        else {
            CXSA_HASH_STORE(hv, readfrom, val);
        }
        FREETMPS;
        LEAVE;
    }

    if (gimme != G_VOID) {
        SV ** const svp = cxsa_hash_fetch_fast(aTHX_ hv, readfrom);
        out_sv = svp ? *svp : &PL_sv_undef;
        if (UNLIKELY(SvREFCNT((SV *)hv) == 1))
            out_sv = sv_mortalcopy(out_sv);
    }

    LEAVE;
    return out_sv;
}

static SV *
cxsa_array_lazy_miss(pTHX_ CV *cv, SV *self, const I32 index, I32 gimme) {
    AV * const av = (AV *)SvRV(self);
    SV *out_sv = NULL;
    UV flags = 0;

    ENTER;
    SvREFCNT_inc((SV *)av);
    SAVEFREESV((SV *)av);

    {
        SV *val;
        ENTER;
        SAVETMPS;
        val = cxsa_build_lazy_value(aTHX_ cv, self, &flags);
        if (flags & CXSA_FLAG_WEAK_REF) {
            (void)cxsa_array_store_weak(aTHX_ av, index, val);
        }
        else {
            CXSA_ARRAY_STORE(av, index, val);
        }
        FREETMPS;
        LEAVE;
    }

    if (gimme != G_VOID) {
        SV ** const svp = cxsa_array_fetch_fast(aTHX_ av, index);
        out_sv = svp ? svp[0] : &PL_sv_undef;
        if (UNLIKELY(SvREFCNT((SV *)av) == 1))
            out_sv = sv_mortalcopy(out_sv);
    }

    LEAVE;
    return out_sv;
}

#ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION

#ifdef PERL_RC_STACK
#  define CXSA_RPP_POP_CV()          rpp_popfree_1_NN()
#  define CXSA_RPP_POP_1()           rpp_popfree_1_NN()
#  define CXSA_RPP_POP_2()           rpp_popfree_2_NN()
#  define CXSA_RPP_REPLACE_1_1(sv)   rpp_replace_1_1_NN(sv)
#  define CXSA_RPP_REPLACE_1_IMM(sv) rpp_replace_1_IMM_NN(sv)
#  define CXSA_RPP_REPLACE_2_1(sv)   rpp_replace_2_1_NN(sv)
#else
#  define CXSA_RPP_POP_CV()          (PL_stack_sp--)
#  define CXSA_RPP_POP_1()           (PL_stack_sp--)
#  define CXSA_RPP_POP_2()           (PL_stack_sp -= 2)
#  define CXSA_RPP_REPLACE_1_1(sv)   (*PL_stack_sp = (sv))
#  define CXSA_RPP_REPLACE_1_IMM(sv) (*PL_stack_sp = (sv))
#  define CXSA_RPP_REPLACE_2_1(sv)   (*--PL_stack_sp = (sv))
#endif

static Perl_ppaddr_t CXA_DEFAULT_ENTERSUB = NULL;

static CXSA_NOINLINE OP *
cxsa_deoptimize_entersub(pTHX) {
    CXA_DISABLE_OPTIMIZATION(PL_op); /* make sure it's not reinstated */
    PL_op->op_ppaddr = CXA_DEFAULT_ENTERSUB;
    return CXA_DEFAULT_ENTERSUB(aTHX);
}

static CXSA_NOINLINE OP *
cxsa_invoke_xsub(pTHX_ CV *cv) {
#ifdef PERL_RC_STACK
    ENTER;
    (void)rpp_pop_1_norc();
    SAVEFREESV((SV *)cv);
    rpp_invoke_xs(cv);
    LEAVE;
#else
    PL_stack_sp--;
    (void)CvXSUB(cv)(aTHX_ cv);
#endif
    return NORMAL;
}

#define CXAH_GENERATE_ENTERSUB_TEST(name)                                      \
OP * cxah_entersub_ ## name(pTHX) {                                            \
    SV * const sv = *PL_stack_sp;                                              \
    warn("cxah: entersub: inside optimized entersub");                         \
                                                                               \
    if (sv                                                                     \
        && (SvTYPE(sv) == SVt_PVCV)                                            \
        && (CvXSUB((CV *)sv) == CXAH(name))                                    \
    ) {                                                                        \
        return cxsa_invoke_xsub(aTHX_ (CV *)sv);                               \
    } else { /* not static: disable optimization */                            \
        if (!sv) {                                                             \
            warn("cxah: entersub: disabling optimization: SV is null");        \
        } else if (SvTYPE(sv) != SVt_PVCV) {                                   \
            warn("cxah: entersub: disabling optimization: SV is not a CV");    \
        } else {                                                               \
            warn("cxah: entersub: disabling optimization: SV is not " # name); \
        }                                                                      \
        return cxsa_deoptimize_entersub(aTHX);                                 \
    }                                                                          \
}

#define CXAH_GENERATE_ENTERSUB(name)                                           \
static OP * cxah_entersub_ ## name(pTHX) {                                     \
    SV * const sv = *PL_stack_sp;                                              \
                                                                               \
    if (LIKELY(sv                                                              \
        && (SvTYPE(sv) == SVt_PVCV)                                            \
        && (CvXSUB((CV *)sv) == CXAH(name)))                                   \
    ) {                                                                        \
        return cxsa_invoke_xsub(aTHX_ (CV *)sv);                               \
    } else {                                                                   \
        return cxsa_deoptimize_entersub(aTHX);                                 \
    }                                                                          \
}

#define CXAA_GENERATE_ENTERSUB(name)                                           \
static OP * cxaa_entersub_ ## name(pTHX) {                                     \
    SV * const sv = *PL_stack_sp;                                              \
                                                                               \
    if (LIKELY(sv                                                              \
        && (SvTYPE(sv) == SVt_PVCV)                                            \
        && (CvXSUB((CV *)sv) == CXAA(name)))                                   \
    ) {                                                                        \
        return cxsa_invoke_xsub(aTHX_ (CV *)sv);                               \
    } else {                                                                   \
        return cxsa_deoptimize_entersub(aTHX);                                 \
    }                                                                          \
}

#endif /* CXA_ENABLE_ENTERSUB_OPTIMIZATION */

#if PERL_BCDVERSION >= 0x5016000
static void
cxsa_set_subname(pTHX_ const char * const name, const STRLEN namelen, SV * const rv) {
  dSP;
  PUSHMARK(SP);
  EXTEND(SP, 2);
  mPUSHs(newSVpvn_utf8(name, namelen, TRUE));
  PUSHs(rv);
  PUTBACK;
  call_pv("Class::XSAccessor::Heavy::_set_subname", G_VOID | G_DISCARD);
}
#endif

static CV *
cxsa_install_xsub(pTHX_ SV * const namesv, XSUBADDR_t xsub) {
  STRLEN namelen;
  const char * const name = SvPV(namesv, namelen);
  CV *installed;
  if (strlen(name) != (size_t)namelen)
    croak("Subroutine name contains embedded NUL byte");
#if PERL_BCDVERSION >= 0x5016000
  if (UNLIKELY(SvUTF8(namesv))) {
    GV * const gv = gv_fetchpvn_flags(name, namelen, GV_ADD | SVf_UTF8, SVt_PVCV);
    SV *rv;
    if (gv == NULL)
      croak("ARG! Something went really wrong while installing a new XSUB!");
    installed = newXS(NULL, xsub, (char *)__FILE__);
    if (installed == NULL)
      croak("ARG! Something went really wrong while installing a new XSUB!");
    ENTER;
    SAVETMPS;
    rv = sv_2mortal(newRV_noinc((SV *)installed));
    cxsa_set_subname(aTHX_ name, namelen, rv);
    sv_setsv((SV *)gv, rv);
    FREETMPS;
    LEAVE;
    return installed;
  }
#endif
  installed = newXS((char *)name, xsub, (char *)__FILE__);
  if (installed == NULL)
    croak("ARG! Something went really wrong while installing a new XSUB!");
  cxsa_detach_lazy_spec(aTHX_ installed);
  return installed;
}

static CV *
cxsa_install_hash_xsub(pTHX_ SV * const namesv, XSUBADDR_t xsub, SV * const keysv) {
  STRLEN keylen;
  const char * const key = SvPV(keysv, keylen);
  const bool is_utf8 = cBOOL(SvUTF8(keysv));
  autoxs_hashkey *hk_ptr;
  CV *installed;
  if ((size_t)keylen > 10000000)
    croak("Hash key length exceeds maximum supported length (10000000)");
  hk_ptr = get_hashkey(aTHX_ key, keylen, is_utf8);
  installed = cxsa_install_xsub(aTHX_ namesv, xsub);
  CvXSUBANY(installed).any_ptr = (void *)hk_ptr;
  return installed;
}

static CV *
cxsa_install_array_xsub(pTHX_ SV * const namesv, XSUBADDR_t xsub, const IV index) {
  CV *installed;
  if (index < 0 || index > 10000000)
    croak("Invalid array index %" IVdf ": must be between 0 and 10000000", index);
  installed = cxsa_install_xsub(aTHX_ namesv, xsub);
  CvXSUBANY(installed).any_i32 = (I32)index;
  return installed;
}

#ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION

/* predeclare the XSUBs so we can refer to them in the optimized entersubs */

#define CXA_Setup_Xsub_Hash(x)  XS(CXAH(x)); CXAH_GENERATE_ENTERSUB(x);
#define CXA_Setup_Xsub_Array(x) XS(CXAA(x)); CXAA_GENERATE_ENTERSUB(x);
#define CXA_Setup_Xsub_All(x)   CXA_Setup_Xsub_Hash(x); CXA_Setup_Xsub_Array(x);

CXA_Setup_Xsub_All(constructor);
CXA_Setup_Xsub_Array(positional_constructor);
CXA_Setup_Xsub_Hash(array_accessor); /* for the Class::Accessor compatibility layer only! */
CXA_Setup_Xsub_Hash(array_setter); /* for the Class::Accessor compatibility layer only! */

/* special case for test function */
XS(CXAH(test));
CXAH_GENERATE_ENTERSUB_TEST(test);

/* Predeclare hot XSUBs whose fast paths are inlined into entersub ops */
XS(CXAH(getter));
XS(CXAH(lvalue_accessor));
XS(CXAH(setter));
XS(CXAH(chained_setter));
XS(CXAH(accessor));
XS(CXAH(chained_accessor));
XS(CXAH(weak_setter));
XS(CXAH(weak_chained_setter));
XS(CXAH(weak_accessor));
XS(CXAH(weak_chained_accessor));
XS(CXAH(lazy_getter));
XS(CXAH(lazy_accessor));
XS(CXAH(lazy_chained_accessor));
XS(CXAH(lazy_weak_accessor));
XS(CXAH(lazy_weak_chained_accessor));
XS(CXAH(exists_predicate));
XS(CXAH(defined_predicate));
XS(CXAH(clearer));
XS(CXAH(constant_true));
XS(CXAH(constant_false));

XS(CXAA(getter));
XS(CXAA(lvalue_accessor));
XS(CXAA(setter));
XS(CXAA(chained_setter));
XS(CXAA(accessor));
XS(CXAA(chained_accessor));
XS(CXAA(weak_setter));
XS(CXAA(weak_chained_setter));
XS(CXAA(weak_accessor));
XS(CXAA(weak_chained_accessor));
XS(CXAA(lazy_getter));
XS(CXAA(lazy_accessor));
XS(CXAA(lazy_chained_accessor));
XS(CXAA(lazy_weak_accessor));
XS(CXAA(lazy_weak_chained_accessor));
XS(CXAA(predicate));
XS(CXAA(clearer));

PERL_STATIC_INLINE OP *
cxah_entersub_rw_impl(pTHX_ XSUBADDR_t expected_xsub,
                      int allow_read, int allow_write,
                      int is_chained, int is_weak, int is_lvalue)
{
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == expected_xsub)) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);

        if (allow_read && LIKELY(items == 1)) {
            const autoxs_hashkey * const readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
            SV *self;
            SV **svp;
            if (!is_lvalue)
                CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            self = *PL_stack_sp;
            CXA_CHECK_HASH(self);
            svp = is_lvalue
                ? cxsa_hash_fetch_lvalue_fast(aTHX_ (HV *)SvRV(self), readfrom)
                : cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom);
            if (!is_lvalue && GIMME_V == G_VOID) {
                CXSA_RPP_POP_1();
            }
            else if (LIKELY(svp != NULL)) {
                CXSA_RPP_REPLACE_1_1(*svp);
            }
            else {
                CXSA_RPP_REPLACE_1_IMM(&PL_sv_undef);
            }
            return NORMAL;
        }
        if (allow_write && LIKELY(items == 2)) {
            const autoxs_hashkey * const readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
            SV *newvalue;
            SV *self;
            SV *out_sv = NULL;
            CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            newvalue = *PL_stack_sp;
            self = PL_stack_sp[-1];
            CXA_CHECK_HASH(self);
            if (is_weak)
                out_sv = cxsa_hash_store_weak(aTHX_ (HV *)SvRV(self), readfrom, newvalue);
            else
                CXSA_HASH_STORE((HV *)SvRV(self), readfrom, newvalue);
            if (GIMME_V == G_VOID)
                CXSA_RPP_POP_2();
            else
                CXSA_RPP_REPLACE_2_1(is_chained ? self : (is_weak ? out_sv : newvalue));
            return NORMAL;
        }
        return cxsa_invoke_xsub(aTHX_ cv);
    }
    return cxsa_deoptimize_entersub(aTHX);
}

#define CXAH_DEFINE_RW_ENTERSUB(name, r, w, ch, wk, lv)                \
static OP * cxah_entersub_ ## name(pTHX) {                             \
    return cxah_entersub_rw_impl(aTHX_ CXAH(name), r, w, ch, wk, lv);  \
}

CXAH_DEFINE_RW_ENTERSUB(getter,                1, 0, 0, 0, 0)
CXAH_DEFINE_RW_ENTERSUB(lvalue_accessor,       1, 0, 0, 0, 1)
CXAH_DEFINE_RW_ENTERSUB(setter,                0, 1, 0, 0, 0)
CXAH_DEFINE_RW_ENTERSUB(chained_setter,        0, 1, 1, 0, 0)
CXAH_DEFINE_RW_ENTERSUB(accessor,              1, 1, 0, 0, 0)
CXAH_DEFINE_RW_ENTERSUB(chained_accessor,      1, 1, 1, 0, 0)
CXAH_DEFINE_RW_ENTERSUB(weak_setter,           0, 1, 0, 1, 0)
CXAH_DEFINE_RW_ENTERSUB(weak_chained_setter,   0, 1, 1, 1, 0)
CXAH_DEFINE_RW_ENTERSUB(weak_accessor,         1, 1, 0, 1, 0)
CXAH_DEFINE_RW_ENTERSUB(weak_chained_accessor, 1, 1, 1, 1, 0)

PERL_STATIC_INLINE OP *
cxah_entersub_lazy_impl(pTHX_ XSUBADDR_t expected_xsub,
                        int allow_write, int is_chained, int is_weak)
{
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == expected_xsub)) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);

        if (LIKELY(items == 1)) {
            SV *self;
            CXSA_CHECK_NOT_LVALUE();
            self = PL_stack_sp[-1];
            if (LIKELY(self && SvROK(self) && SvTYPE(SvRV(self)) == SVt_PVHV
                       && CXSA_HV_FAST_OK((HV *)SvRV(self)))) {
                const autoxs_hashkey * const readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
                SV ** const svp = cxsa_hash_fetch_if_exists_fast(aTHX_ (HV *)SvRV(self), readfrom);
                if (LIKELY(svp != NULL)) {
                    (void)POPMARK;
                    CXSA_RPP_POP_CV();
                    if (GIMME_V == G_VOID)
                        CXSA_RPP_POP_1();
                    else
                        CXSA_RPP_REPLACE_1_1(*svp);
                    return NORMAL;
                }
            }
        }
        else if (allow_write && LIKELY(items == 2)) {
            const autoxs_hashkey * const readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
            SV *newvalue;
            SV *self;
            SV *out_sv = NULL;
            CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            newvalue = *PL_stack_sp;
            self = PL_stack_sp[-1];
            CXA_CHECK_HASH(self);
            if (is_weak)
                out_sv = cxsa_hash_store_weak(aTHX_ (HV *)SvRV(self), readfrom, newvalue);
            else
                CXSA_HASH_STORE((HV *)SvRV(self), readfrom, newvalue);
            if (GIMME_V == G_VOID)
                CXSA_RPP_POP_2();
            else
                CXSA_RPP_REPLACE_2_1(is_chained ? self : (is_weak ? out_sv : newvalue));
            return NORMAL;
        }
        return cxsa_invoke_xsub(aTHX_ cv);
    }
    return cxsa_deoptimize_entersub(aTHX);
}

#define CXAH_DEFINE_LAZY_ENTERSUB(name, w, ch, wk)                \
static OP * cxah_entersub_ ## name(pTHX) {                        \
    return cxah_entersub_lazy_impl(aTHX_ CXAH(name), w, ch, wk);  \
}

CXAH_DEFINE_LAZY_ENTERSUB(lazy_getter,                0, 0, 0)
CXAH_DEFINE_LAZY_ENTERSUB(lazy_accessor,              1, 0, 0)
CXAH_DEFINE_LAZY_ENTERSUB(lazy_chained_accessor,      1, 1, 0)
CXAH_DEFINE_LAZY_ENTERSUB(lazy_weak_accessor,         1, 0, 1)
CXAH_DEFINE_LAZY_ENTERSUB(lazy_weak_chained_accessor, 1, 1, 1)

static OP *
cxah_entersub_exists_predicate(pTHX) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == CXAH(exists_predicate))) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);
        const autoxs_hashkey *readfrom;
        SV *self;

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        self = *PL_stack_sp;
        CXA_CHECK_HASH(self);
        if (GIMME_V == G_VOID) {
            (void)cxsa_hash_exists_fast(aTHX_ (HV *)SvRV(self), readfrom);
            CXSA_RPP_POP_1();
        }
        else {
            CXSA_RPP_REPLACE_1_IMM(
                cxsa_hash_exists_fast(aTHX_ (HV *)SvRV(self), readfrom)
                    ? &PL_sv_yes
                    : &PL_sv_no
            );
        }
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

static OP *
cxah_entersub_defined_predicate(pTHX) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == CXAH(defined_predicate))) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);
        const autoxs_hashkey *readfrom;
        SV *self;
        SV **svp;

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        self = *PL_stack_sp;
        CXA_CHECK_HASH(self);
        svp = cxsa_hash_fetch_fast(aTHX_ (HV *)SvRV(self), readfrom);
        if (GIMME_V == G_VOID) {
            if (svp != NULL)
                (void)cxsa_sv_is_defined(aTHX_ *svp);
            CXSA_RPP_POP_1();
            return NORMAL;
        }
        if (svp != NULL && cxsa_sv_is_defined(aTHX_ *svp)) {
            CXSA_RPP_REPLACE_1_IMM(&PL_sv_yes);
            return NORMAL;
        }
        CXSA_RPP_REPLACE_1_IMM(&PL_sv_no);
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

static OP *
cxah_entersub_clearer(pTHX) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == CXAH(clearer))) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);
        const autoxs_hashkey *readfrom;
        SV *self;

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        readfrom = (const autoxs_hashkey *)CvXSUBANY(cv).any_ptr;
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        self = *PL_stack_sp;
        CXA_CHECK_HASH(self);
        if (GIMME_V == G_VOID) {
            (void)CXSA_HASH_DELETE((HV *)SvRV(self), readfrom->key, readfrom->len, readfrom->hash, G_DISCARD);
            CXSA_RPP_POP_1();
        }
        else {
            SV * const deleted = CXSA_HASH_DELETE((HV *)SvRV(self), readfrom->key, readfrom->len, readfrom->hash, 0);
            if (deleted != NULL)
                CXSA_RPP_REPLACE_1_1(deleted);
            else
                CXSA_RPP_REPLACE_1_IMM(&PL_sv_undef);
        }
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

PERL_STATIC_INLINE OP *
cxah_entersub_const_impl(pTHX_ XSUBADDR_t expected_xsub, SV * const const_sv) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == expected_xsub)) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        if (GIMME_V == G_VOID)
            CXSA_RPP_POP_1();
        else
            CXSA_RPP_REPLACE_1_IMM(const_sv);
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

static OP *
cxah_entersub_constant_true(pTHX) {
    return cxah_entersub_const_impl(aTHX_ CXAH(constant_true), &PL_sv_yes);
}

static OP *
cxah_entersub_constant_false(pTHX) {
    return cxah_entersub_const_impl(aTHX_ CXAH(constant_false), &PL_sv_no);
}

PERL_STATIC_INLINE OP *
cxaa_entersub_rw_impl(pTHX_ XSUBADDR_t expected_xsub,
                      int allow_read, int allow_write,
                      int is_chained, int is_weak, int is_lvalue)
{
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == expected_xsub)) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);

        if (allow_read && LIKELY(items == 1)) {
            const I32 index = CvXSUBANY(cv).any_i32;
            SV *self;
            SV **svp;
            if (!is_lvalue)
                CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            self = *PL_stack_sp;
            CXA_CHECK_ARRAY(self);
            svp = is_lvalue
                ? cxsa_array_fetch_lvalue_fast(aTHX_ (AV *)SvRV(self), index)
                : cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index);
            if (!is_lvalue && GIMME_V == G_VOID) {
                CXSA_RPP_POP_1();
            }
            else if (LIKELY(svp != NULL)) {
                CXSA_RPP_REPLACE_1_1(*svp);
            }
            else {
                CXSA_RPP_REPLACE_1_IMM(&PL_sv_undef);
            }
            return NORMAL;
        }
        if (allow_write && LIKELY(items == 2)) {
            const I32 index = CvXSUBANY(cv).any_i32;
            SV *newvalue;
            SV *self;
            SV *out_sv = NULL;
            CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            newvalue = *PL_stack_sp;
            self = PL_stack_sp[-1];
            CXA_CHECK_ARRAY(self);
            if (is_weak)
                out_sv = cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
            else
                CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
            if (GIMME_V == G_VOID)
                CXSA_RPP_POP_2();
            else
                CXSA_RPP_REPLACE_2_1(is_chained ? self : (is_weak ? out_sv : newvalue));
            return NORMAL;
        }
        return cxsa_invoke_xsub(aTHX_ cv);
    }
    return cxsa_deoptimize_entersub(aTHX);
}

#define CXAA_DEFINE_RW_ENTERSUB(name, r, w, ch, wk, lv)                \
static OP * cxaa_entersub_ ## name(pTHX) {                             \
    return cxaa_entersub_rw_impl(aTHX_ CXAA(name), r, w, ch, wk, lv);  \
}

CXAA_DEFINE_RW_ENTERSUB(getter,                1, 0, 0, 0, 0)
CXAA_DEFINE_RW_ENTERSUB(lvalue_accessor,       1, 0, 0, 0, 1)
CXAA_DEFINE_RW_ENTERSUB(setter,                0, 1, 0, 0, 0)
CXAA_DEFINE_RW_ENTERSUB(chained_setter,        0, 1, 1, 0, 0)
CXAA_DEFINE_RW_ENTERSUB(accessor,              1, 1, 0, 0, 0)
CXAA_DEFINE_RW_ENTERSUB(chained_accessor,      1, 1, 1, 0, 0)
CXAA_DEFINE_RW_ENTERSUB(weak_setter,           0, 1, 0, 1, 0)
CXAA_DEFINE_RW_ENTERSUB(weak_chained_setter,   0, 1, 1, 1, 0)
CXAA_DEFINE_RW_ENTERSUB(weak_accessor,         1, 1, 0, 1, 0)
CXAA_DEFINE_RW_ENTERSUB(weak_chained_accessor, 1, 1, 1, 1, 0)

PERL_STATIC_INLINE OP *
cxaa_entersub_lazy_impl(pTHX_ XSUBADDR_t expected_xsub,
                        int allow_write, int is_chained, int is_weak)
{
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == expected_xsub)) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);

        if (LIKELY(items == 1)) {
            SV *self;
            CXSA_CHECK_NOT_LVALUE();
            self = PL_stack_sp[-1];
            if (LIKELY(self && SvROK(self) && SvTYPE(SvRV(self)) == SVt_PVAV
                       && !SvRMAGICAL(SvRV(self)))) {
                const I32 index = CvXSUBANY(cv).any_i32;
                SV ** const svp = cxsa_array_fetch_if_exists_fast(aTHX_ (AV *)SvRV(self), index);
                if (LIKELY(svp != NULL)) {
                    (void)POPMARK;
                    CXSA_RPP_POP_CV();
                    if (GIMME_V == G_VOID)
                        CXSA_RPP_POP_1();
                    else
                        CXSA_RPP_REPLACE_1_1(*svp);
                    return NORMAL;
                }
            }
        }
        else if (allow_write && LIKELY(items == 2)) {
            const I32 index = CvXSUBANY(cv).any_i32;
            SV *newvalue;
            SV *self;
            SV *out_sv = NULL;
            CXSA_CHECK_NOT_LVALUE();
            (void)POPMARK;
            CXSA_RPP_POP_CV();
            newvalue = *PL_stack_sp;
            self = PL_stack_sp[-1];
            CXA_CHECK_ARRAY(self);
            if (is_weak)
                out_sv = cxsa_array_store_weak(aTHX_ (AV *)SvRV(self), index, newvalue);
            else
                CXSA_ARRAY_STORE((AV *)SvRV(self), index, newvalue);
            if (GIMME_V == G_VOID)
                CXSA_RPP_POP_2();
            else
                CXSA_RPP_REPLACE_2_1(is_chained ? self : (is_weak ? out_sv : newvalue));
            return NORMAL;
        }
        return cxsa_invoke_xsub(aTHX_ cv);
    }
    return cxsa_deoptimize_entersub(aTHX);
}

#define CXAA_DEFINE_LAZY_ENTERSUB(name, w, ch, wk)                \
static OP * cxaa_entersub_ ## name(pTHX) {                        \
    return cxaa_entersub_lazy_impl(aTHX_ CXAA(name), w, ch, wk);  \
}

CXAA_DEFINE_LAZY_ENTERSUB(lazy_getter,                0, 0, 0)
CXAA_DEFINE_LAZY_ENTERSUB(lazy_accessor,              1, 0, 0)
CXAA_DEFINE_LAZY_ENTERSUB(lazy_chained_accessor,      1, 1, 0)
CXAA_DEFINE_LAZY_ENTERSUB(lazy_weak_accessor,         1, 0, 1)
CXAA_DEFINE_LAZY_ENTERSUB(lazy_weak_chained_accessor, 1, 1, 1)

static OP *
cxaa_entersub_predicate(pTHX) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == CXAA(predicate))) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);
        I32 index;
        SV *self;
        SV **svp;

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        index = CvXSUBANY(cv).any_i32;
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        self = *PL_stack_sp;
        CXA_CHECK_ARRAY(self);
        svp = cxsa_array_fetch_fast(aTHX_ (AV *)SvRV(self), index);
        if (GIMME_V == G_VOID) {
            if (svp != NULL)
                (void)cxsa_sv_is_defined(aTHX_ *svp);
            CXSA_RPP_POP_1();
            return NORMAL;
        }
        if (svp != NULL && cxsa_sv_is_defined(aTHX_ *svp)) {
            CXSA_RPP_REPLACE_1_IMM(&PL_sv_yes);
            return NORMAL;
        }
        CXSA_RPP_REPLACE_1_IMM(&PL_sv_no);
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

static OP *
cxaa_entersub_clearer(pTHX) {
    SV * const sv = *PL_stack_sp;

    if (LIKELY(sv && SvTYPE(sv) == SVt_PVCV && CvXSUB((CV *)sv) == CXAA(clearer))) {
        CV * const cv = (CV *)sv;
        const SSize_t items = (PL_stack_sp - 1) - (PL_stack_base + TOPMARK);
        I32 index;
        SV *self;

        if (UNLIKELY(items != 1))
            return cxsa_invoke_xsub(aTHX_ cv);

        CXSA_CHECK_NOT_LVALUE();
        index = CvXSUBANY(cv).any_i32;
        (void)POPMARK;
        CXSA_RPP_POP_CV();
        self = *PL_stack_sp;
        CXA_CHECK_ARRAY(self);
        if (GIMME_V == G_VOID) {
            (void)av_delete((AV *)SvRV(self), index, G_DISCARD);
            CXSA_RPP_POP_1();
        }
        else {
            SV * const deleted = av_delete((AV *)SvRV(self), index, 0);
            if (deleted != NULL)
                CXSA_RPP_REPLACE_1_1(deleted);
            else
                CXSA_RPP_REPLACE_1_IMM(&PL_sv_undef);
        }
        return NORMAL;
    }
    return cxsa_deoptimize_entersub(aTHX);
}

#endif /* CXA_ENABLE_ENTERSUB_OPTIMIZATION */

MODULE = Class::XSAccessor        PACKAGE = Class::XSAccessor
PROTOTYPES: DISABLE

BOOT:
#ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION
CXA_DEFAULT_ENTERSUB = PL_ppaddr[OP_ENTERSUB];
#endif
#ifdef USE_ITHREADS
cxsa_init_lock_once(aTHX); /* cf. cxsa_locking.h */
#endif /* USE_ITHREADS */

void
__entersub_optimized__()
    PROTOTYPE:
    CODE:
#ifdef CXA_ENABLE_ENTERSUB_OPTIMIZATION
        XSRETURN_YES;
#else
        XSRETURN_NO;
#endif

INCLUDE: XS/Hash.xs

INCLUDE: XS/HashCACompat.xs

INCLUDE: XS/Array.xs
