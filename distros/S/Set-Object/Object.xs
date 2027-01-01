#ifdef __cplusplus
extern "C" {
#endif
#define PERL_POLLUTE
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#ifdef __cplusplus
}
#endif

#include "ppport.h"

#if __GNUC__ >= 3   /* I guess. */
#define _warn(msg, e...) warn("# (" __FILE__ ":%d): " msg, __LINE__, ##e)
#else
#define _warn warn
#endif

#ifdef SET_DEBUG
/* for debugging object-related functions */
#define IF_DEBUG(e) e
/* for debugging scalar-related functions */
#define IF_REMOVE_DEBUG(e) e
#define IF_INSERT_DEBUG(e) e
/* for debugging weakref-related functions */
#define IF_SPELL_DEBUG(e) e
#else
#define IF_DEBUG(e)
#define IF_REMOVE_DEBUG(e)
#define IF_INSERT_DEBUG(e)
#define IF_SPELL_DEBUG(e)
#endif

#if (PERL_VERSION > 7) || ( (PERL_VERSION == 7)&&( PERL_SUBVERSION > 2))
#define SET_OBJECT_MAGIC_backref (int)((char)0x9f)
#else
#define SET_OBJECT_MAGIC_backref '~'
#endif

#define __PACKAGE__ "Set::Object"

typedef struct _BUCKET
{
	SV** sv;
	int n;
} BUCKET;

typedef struct _ISET
{
	BUCKET* bucket;
	I32 buckets, elems;
        SV* is_weak;
        HV* flat;
        UV gen; /* bumped on every modification, see _generation */
        SV* keyfn; /* optional key function for reference members */
        HV* keys;  /* key => referent address, with keyfn */
        HV* addrs; /* referent address => key, with keyfn */
        SV* iter;  /* remaining members of ->each, an array ref */
} ISET;

#ifdef USE_ITHREADS
# define MY_CXT_KEY __PACKAGE__ "::_guts" XS_VERSION
# ifndef MY_CXT_CLONE
#  define MY_CXT_CLONE \
    dMY_CXT_SV;                                                      \
    my_cxt_t *my_cxtp = (my_cxt_t*)SvPVX(newSV(sizeof(my_cxt_t)-1)); \
    Copy(INT2PTR(my_cxt_t*, SvUV(my_cxt_sv)), my_cxtp, 1, my_cxt_t); \
    sv_setuv(my_cxt_sv, PTR2UV(my_cxtp))
# endif

typedef struct {
  ISET *s;
} my_cxt_t;

STATIC perl_mutex iset_mutex;

START_MY_CXT
# define THR_LOCK   MUTEX_LOCK(&iset_mutex)
# define THR_UNLOCK MUTEX_UNLOCK(&iset_mutex)

#else
# define THR_LOCK
# define THR_UNLOCK
#endif

#define ISET_HASH(el) ((PTR2UV(el)) >> 4)

#define ISET_INSERT(s, item) \
	     ( SvROK(item) \
	       ? iset_insert_one(s, item) \
               : iset_insert_scalar(s, item) )

int iset_remove_one(ISET* s, SV* el, int spell_in_progress);

/* the key of the reference member rv by the set's key function, mortal */
SV* iset_key(ISET* s, SV* rv)
{
	dSP;
	SV* key;
	int count;

	ENTER;
	SAVETMPS;
	PUSHMARK(SP);
	XPUSHs(rv);
	PUTBACK;
	count = call_sv(s->keyfn, G_SCALAR);
	SPAGAIN;
	key = count ? POPs : &PL_sv_undef;
	key = SvOK(key) ? newSVsv(key) : NULL;
	PUTBACK;
	FREETMPS;
	LEAVE;
	if (!key)
		Perl_croak(aTHX_ "Set::Object key function returned undef");
	return sv_2mortal(key);
}

void iset_remember_key(ISET* s, SV* el, SV* key)
{
	hv_store_ent(s->keys, key, newSViv(PTR2IV(el)), 0);
	hv_store(s->addrs, (char*)&el, sizeof(el), newSVsv(key), 0);
}

void iset_forget_key(ISET* s, SV* el)
{
	SV* key;
	if (!s->keyfn)
		return;
	key = hv_delete(s->addrs, (char*)&el, sizeof(el), 0);
	if (key)
		hv_delete_ent(s->keys, key, G_DISCARD, 0);
}

/* the referent of the member with the same key as rv, or NULL */
SV* iset_keyed_referent(ISET* s, SV* rv)
{
	HE* he;
	if (!s->keyfn || !HvKEYS(s->keys))
		return NULL;
	he = hv_fetch_ent(s->keys, iset_key(s, rv), 0, 0);
	return he ? INT2PTR(SV*, SvIV(HeVAL(he))) : NULL;
}


int insert_in_bucket(BUCKET* pb, SV* sv)
{
	if (!pb->sv)
	{
		New(0, pb->sv, 1, SV*);
		pb->sv[0] = sv;
		pb->n = 1;
		IF_DEBUG(_warn("inserting %p in bucket %p offset %d", sv, pb, 0));
	}
	else
	{
		SV **iter = pb->sv, **last = pb->sv + pb->n, **hole = 0;

		for (; iter != last; ++iter)
		{
			if (*iter)
			{
				if (*iter == sv)
					return 0;
			}
			else
				hole = iter;
		}

		if (!hole)
		{
			Renew(pb->sv, pb->n + 1, SV*);
			hole = pb->sv + pb->n;
			++pb->n;
		}

		*hole = sv;

		IF_DEBUG(_warn("inserting %p in bucket %p offset %ld", sv, pb, iter - pb->sv));
	}
	return 1;
}

/* hash key of a (get-magic'ed) scalar member. A negative length marks a
   UTF-8 key for the hv_* API, so that equal strings are equal keys
   regardless of their internal encoding. */
#define ISET_KEY(sv, key, klen) STMT_START {			\
    STRLEN len_;						\
    key = SvPV_nomg(sv, len_);					\
    klen = SvUTF8(sv) ? -(I32)len_ : (I32)len_;			\
  } STMT_END

int iset_insert_scalar(ISET* s, SV* sv)
{
  I32 klen;
  const char* key;

  if (!s->flat) {
    IF_INSERT_DEBUG(_warn("iset_insert_scalar(%p): creating scalar hash", s));
    s->flat = newHV();
  }

  if (!SvOK(sv))
     return 0;

  ISET_KEY(sv, key, klen);
  IF_INSERT_DEBUG(_warn("iset_insert_scalar(%p): sv (%p, rc = %d, str= '%s')!", s, sv, SvREFCNT(sv), key));

  THR_LOCK;
  if (!hv_exists(s->flat, key, klen)) {
    if (!hv_store(s->flat, key, klen, &PL_sv_undef, 0)) {
      THR_UNLOCK;
      _warn("hv store failed[?] set=%p", s);
    } else {
      THR_UNLOCK;
    }
    ++s->gen;
    IF_INSERT_DEBUG(_warn("iset_insert_scalar(%p): inserted OK!", s));
    return 1;
  }
  else {
    THR_UNLOCK;
    IF_INSERT_DEBUG(_warn("iset_insert_scalar(%p): already there!", s));
    return 0;
  }
}

int iset_remove_scalar(ISET* s, SV* sv)
{
  I32 klen;
  const char* key;

  if (!s->flat || !HvKEYS(s->flat)) {
    //IF_REMOVE_DEBUG(_warn("iset_remove_scalar(%p):'%s' (no hash)", s, SvPV_nolen(sv)));
    return 0;
  }

  IF_REMOVE_DEBUG(_warn("iset_remove_scalar(%p): sv (%p, rc=%d, str='%s')"
#ifdef USE_ITHREADS
			" interp=%p"
#endif
			, s, sv, SvREFCNT(sv), SvPV_nolen(sv)
#ifdef USE_ITHREADS
			, PERL_GET_CONTEXT
#endif
			));
  ISET_KEY(sv, key, klen);

  THR_LOCK;
  if ( hv_delete(s->flat, key, klen, G_DISCARD) ) {
    THR_UNLOCK;
    ++s->gen;
    IF_REMOVE_DEBUG(_warn("iset_remove_scalar(%p): deleted key '%s'", s, key));
    return 1;

  } else {
    THR_UNLOCK;
    IF_REMOVE_DEBUG(_warn("iset_remove_scalar(%p): key '%s' not found", s, key));
    return 0;
  }
  
}

bool iset_includes_scalar(ISET* s, SV* sv)
{
  if (s->flat && HvKEYS(s->flat)) {
    I32 klen;
    const char* key;
    ISET_KEY(sv, key, klen);
    return hv_exists(s->flat, key, klen);
  }
  else {
    return 0;
  }
}

void _cast_magic(ISET* s, SV* sv);

int iset_insert_one(ISET* s, SV* rv)
{
	I32 hash, index;
	SV* el;
	SV* key = NULL;
	int ins = 0;

	if (!SvROK(rv))
	    Perl_croak(aTHX_ "Tried to insert a non-reference into a Set::Object");

	if (s->keyfn) {
		key = iset_key(s, rv);
		if (hv_exists_ent(s->keys, key, 0))
			return 0;
	}

	el = SvRV(rv);

	if (!s->buckets)
	{
		Newz(0, s->bucket, 8, BUCKET);
		s->buckets = 8;
	}

	hash = ISET_HASH(el);
	index = hash & (s->buckets - 1);

	if (insert_in_bucket(s->bucket + index, el))
	{
		++s->elems;
		++s->gen;
		++ins;
		if (key)
			iset_remember_key(s, el, key);
		if (s->is_weak) {
		    IF_DEBUG(_warn("rc of %p left as-is, casting magic", el));
		    _cast_magic(s, el);
		} else {
		    SvREFCNT_inc(el);
		    IF_DEBUG(_warn("rc of %p bumped to %d", el, SvREFCNT(el)));
		}
	}

	if (s->elems > s->buckets)
	{
		int oldn = s->buckets;
		int newn = oldn << 1;

		BUCKET *bucket_first, *bucket_iter, *bucket_last, *new_bucket;
		int i;

		IF_DEBUG(_warn("Reindexing, n = %d", s->elems));

		Renew(s->bucket, newn, BUCKET);
		Zero(s->bucket + oldn, oldn, BUCKET);
		s->buckets = newn;

		bucket_first = s->bucket;
		bucket_iter = bucket_first;
		bucket_last = bucket_iter + oldn;

		for (i = 0; bucket_iter != bucket_last; ++bucket_iter, ++i)
		{
			SV **el_iter, **el_last, **el_out_iter;
			I32 new_bucket_size;

			if (!bucket_iter->sv)
				continue;

			el_iter = bucket_iter->sv;
			el_last = el_iter + bucket_iter->n;
			el_out_iter = el_iter;

			for (; el_iter != el_last; ++el_iter)
			{
				SV* sv = *el_iter;
				I32 hash, index;

				if (!sv) /* drop holes left by removals */
					continue;

				hash = ISET_HASH(sv);
				index = hash & (newn - 1);

				if (index == i)
				{
					*el_out_iter++ = *el_iter;
					continue;
				}

				new_bucket = bucket_first + index;
				IF_DEBUG(_warn("%p moved from bucket %d:%p to %d:%p",
					       sv, i, bucket_iter, index, new_bucket));
				insert_in_bucket(new_bucket, sv);
			}
         
			new_bucket_size = el_out_iter - bucket_iter->sv;

			if (!new_bucket_size)
			{
				Safefree(bucket_iter->sv);
				bucket_iter->sv = 0;
				bucket_iter->n = 0;
			}

			else if (new_bucket_size < bucket_iter->n)
			{
				Renew(bucket_iter->sv, new_bucket_size, SV*);
				bucket_iter->n = new_bucket_size;
			}
		}
	}
	return ins;
}

void _dispel_magic(ISET* s, SV* sv);

void iset_clear(ISET* s)
{
	/* Detach the buckets first: freeing an element may run a DESTROY
	   which accesses this set again. */
	BUCKET* bucket_first = s->bucket;
	BUCKET* bucket_iter = bucket_first;
	BUCKET* bucket_last = bucket_iter + s->buckets;

	s->bucket = 0;
	s->buckets = 0;
	s->elems = 0;
	++s->gen;
	if (s->keyfn) {
		hv_clear(s->keys);
		hv_clear(s->addrs);
	}

	for (; bucket_iter != bucket_last; ++bucket_iter)
	{
		SV **el_iter, **el_last;

		if (!bucket_iter->sv)
		  continue;

		el_iter = bucket_iter->sv;
		el_last = el_iter + bucket_iter->n;

		for (; el_iter != el_last; ++el_iter)
		{
			SV* sv = *el_iter;
			if (sv)
			{
				IF_DEBUG(_warn("freeing %p, rc = %d, bucket = %p(%ld)) pos = %ld",
					 sv, SvREFCNT(sv),
					 bucket_iter, bucket_iter - bucket_first,
					 el_iter - bucket_iter->sv));

				*el_iter = 0;
				if (s->is_weak) {
				  IF_SPELL_DEBUG(_warn("dispelling magic"));
				  _dispel_magic(s, sv);
				} else {
				  IF_SPELL_DEBUG(_warn("removing element"));
				  SvREFCNT_dec(sv);
				}
			}
		}

		Safefree(bucket_iter->sv);

		bucket_iter->sv = 0;
		bucket_iter->n = 0;
	}

	Safefree(bucket_first);
}


MAGIC*
_detect_magic(SV* sv) {
  if (SvMAGICAL(sv))
    return mg_find(sv, SET_OBJECT_MAGIC_backref);
  else
    return NULL;
}

void
_dispel_magic(ISET* s, SV* sv) {
#ifdef SET_DEBUG
    SV* self_svrv = s->is_weak;
#endif
    MAGIC* mg = _detect_magic(sv);
    IF_SPELL_DEBUG(_warn("dispelling magic from %p (self = %p, mg = %p)",
			 sv, self_svrv, mg));
    if (mg) {
       AV* wand = (void *)(mg->mg_obj);
       SV ** const svp = AvARRAY(wand);
       I32 i = AvFILLp(wand);
       int c = 0;

       assert( SvTYPE(wand) == SVt_PVAV );

       while (i >= 0) {
	 if (svp[i] && SvIOK(svp[i]) && SvIV(svp[i])) {
	   ISET* o = INT2PTR(ISET*, SvIV(svp[i]));
	   if (s == o) {
	     /*
	     SPELL_DEBUG("dropping RC of %p from %d to %d",
			 svp[i], SvREFCNT(svp[i]), SvREFCNT(svp[i])-1);
	     SvREFCNT_dec(svp[i]);
	     */
	     svp[i] = newSViv(0);
	   } else {
	     c++;
	   }
	 }
	 i--;
       }
       if (!c) {
         /* frees the wand, the magic holds the only reference */
         sv_unmagic(sv, SET_OBJECT_MAGIC_backref);
       }
    }
}

void
_fiddle_strength(ISET* s, const int strong) {

      BUCKET* bucket_iter = s->bucket;
      BUCKET* bucket_last = bucket_iter + s->buckets;

      THR_LOCK;
      for (; bucket_iter != bucket_last; ++bucket_iter)
      {
         SV **el_iter, **el_last;

         if (!bucket_iter->sv)
            continue;

         el_iter = bucket_iter->sv;
         el_last = el_iter + bucket_iter->n;

         for (; el_iter != el_last; ++el_iter)
            if (*el_iter) {
	      if (strong) {
		THR_UNLOCK;
		_dispel_magic(s, *el_iter);
		SvREFCNT_inc(*el_iter);
		IF_DEBUG(_warn("bumped RC of %p to %d", *el_iter,
			       SvREFCNT(*el_iter)));
		THR_LOCK;
	      }
	      else {
		THR_UNLOCK;
		if ( SvREFCNT(*el_iter) > 1 ) {
		  _cast_magic(s, *el_iter);
		  SvREFCNT_dec(*el_iter);
		  IF_DEBUG(_warn("reduced RC of %p to %d", *el_iter,
				 SvREFCNT(*el_iter)));
		}
		else {
		  /* only this set holds it: drop it from the set. Mortalize
		     instead of freeing, as its DESTROY could access this
		     set while we iterate over it. */
		  SV* sv = *el_iter;
		  *el_iter = 0;
		  --s->elems;
		  ++s->gen;
		  iset_forget_key(s, sv);
		  sv_2mortal(sv);
		}
		THR_LOCK;
	      }
	    }
      }
      THR_UNLOCK;
}

int
_spell_effect(pTHX_ SV *sv, MAGIC *mg)
{
    AV * const av = (AV*)mg->mg_obj;
    SV ** const svp = AvARRAY(av);
    I32 i = AvFILLp(av);

    IF_SPELL_DEBUG(_warn("_spell_effect (SV=%p, av_len=%d)", sv,
			 av_len(av)));

    while (i >= 0) {
        IF_SPELL_DEBUG(_warn("_spell_effect %d", i));
	if (svp[i] && SvIOK(svp[i]) && SvIV(svp[i])) {
	  ISET* s = INT2PTR(ISET*, SvIV(svp[i]));
	  IF_SPELL_DEBUG(_warn("_spell_effect i = %d, SV = %p", i, svp[i]));
	  if (!s->is_weak)
	    Perl_croak(aTHX_ "panic: set_object_magic_killbackrefs (flags=%"UVxf")",
		       (UV)SvFLAGS(svp[i]));
	  /* SvREFCNT_dec(svp[i]); */
	  svp[i] = newSViv(0);
	  if (iset_remove_one(s, sv, 1) != 1) {
	    _warn("Set::Object magic backref hook called on non-existent item (%p, self = %p)", sv, s->is_weak);
	  };
	}
	i--;
    }
    return 0;
}

#ifdef USE_ITHREADS
/* A thread clone of a back reference list holds a reference to each
   weak set in it, which the original does not. Hand these over to the
   clone's list of unreferenced SVs, which drops them when the clone is
   done. */
int
_backref_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param)
{
    AV * const av = (AV*)mg->mg_obj;
    SV ** const svp = AvARRAY(av);
    I32 i = AvFILLp(av);

    if (!param->unreferenced)
      return 0;
    for (; i >= 0; i--)
      if (svp[i] && SvOBJECT(svp[i]))
	av_push(param->unreferenced, svp[i]);
    return 0;
}
# define SET_OBJECT_backref_dup MEMBER_TO_FPTR(_backref_dup)
#else
# define SET_OBJECT_backref_dup 0
#endif

static MGVTBL SET_OBJECT_vtbl_backref =
 	  {0,	0, 0,	0, MEMBER_TO_FPTR(_spell_effect), 0,
	   SET_OBJECT_backref_dup};

void
_cast_magic(ISET* s, SV* sv) {
    SV* self_svrv = s->is_weak;
    AV* wand;
    MGVTBL *vtable = &SET_OBJECT_vtbl_backref;
    MAGIC* mg;
    SV ** svp;
    int how = SET_OBJECT_MAGIC_backref;
    I32 i, free;

    mg = _detect_magic(sv);
    if (mg) {
      IF_SPELL_DEBUG(_warn("sv_magicext reusing wand %p for %p", wand, sv));
      wand = (AV *)mg->mg_obj;
      assert( SvTYPE(wand) == SVt_PVAV );
    }
    else {
      wand=newAV();
      IF_SPELL_DEBUG(_warn("sv_magicext(%p, %p, %d, %p, NULL, 0)", sv, wand, how, vtable));
#if (PERL_VERSION > 7) || ( (PERL_VERSION == 7)&&( PERL_SUBVERSION > 2) )
      mg = sv_magicext(sv, (SV *)wand, how, vtable, NULL, 0);
#else
      sv_magic(sv, wand, how, NULL, 0);
      mg = mg_find(sv, SET_OBJECT_MAGIC_backref);
      mg->mg_virtual = &SET_OBJECT_vtbl_backref;
#endif
      mg->mg_flags |= MGf_REFCOUNTED | MGf_DUP;
      SvRMAGICAL_on(sv);
      /* the magic took its own reference */
      SvREFCNT_dec(wand);
    }

    svp = AvARRAY(wand);
    i = AvFILLp(wand);
    free = -1;

    while (i >= 0) {
      if (svp[i] && SvIV(svp[i])) {
	ISET* o = INT2PTR(ISET*, SvIV(svp[i]));
	if (s == o)
	  return;
      } else {
	if ( svp[i] ) SvREFCNT_dec(svp[i]);
	svp[i] = NULL;
	free = i;
      }
      i = i - 1;
    }

    if (free == -1) {
      IF_SPELL_DEBUG(_warn("casting self %p with av_push to the end", self_svrv));
      av_push(wand, self_svrv);
    } else {
      IF_SPELL_DEBUG(_warn("casting self %p to slot %d", self_svrv, free));
      svp[free] = self_svrv;
    }

    /*
    SvREFCNT_inc(self_svrv);
    */
}

/* the slot of referant in the set, or NULL */
SV** iset_find(ISET* s, SV* referant)
{
  BUCKET* bucket;
  SV **el_iter, **el_last;

  if (!s->buckets)
    return NULL;

  bucket = s->bucket + (ISET_HASH(referant) & (s->buckets - 1));
  if (!bucket->sv)
    return NULL;

  el_iter = bucket->sv;
  el_last = el_iter + bucket->n;
  for (; el_iter != el_last; ++el_iter)
    if (*el_iter == referant)
      return el_iter;
  return NULL;
}

bool iset_includes_ref(ISET* s, SV* rv)
{
  return iset_find(s, SvRV(rv)) || iset_keyed_referent(s, rv);
}

int
iset_remove_one(ISET* s, SV* el, int spell_in_progress)
{
  SV *referant;
  SV **el_iter;

  IF_DEBUG(_warn("removing scalar %p from set %p", el, s));

  /* With a spell in progress, el is the referent being freed, which
     may be any kind of SV, e.g. a string scalar. */
  if (spell_in_progress)
    referant = el;
  else if (!SvOK(el))
    return 0;
  else if (!SvROK(el)) {
    IF_DEBUG(_warn("scalar is not a ref (flags = 0x%x)", SvFLAGS(el)));
    if (s->flat && HvKEYS(s->flat)) {
      IF_DEBUG(_warn("calling remove_scalar for %p", el));
      if (iset_remove_scalar(s, el))
	return 1;
    }
    return 0;
  }
  else
    referant = SvRV(el);

  THR_LOCK;
  el_iter = iset_find(s, referant);
  if (!el_iter && !spell_in_progress) {
    /* not this object, but maybe a member with the same key */
    THR_UNLOCK;
    referant = iset_keyed_referent(s, el);
    THR_LOCK;
    if (referant)
      el_iter = iset_find(s, referant);
  }
  {
    if (el_iter) {
      /* unlink before a possible free, which may run a DESTROY */
      *el_iter = 0;
      --s->elems;
      ++s->gen;
      iset_forget_key(s, referant);
      if (s->is_weak) {
	THR_UNLOCK;
	if (!spell_in_progress) {
	  IF_SPELL_DEBUG(_warn("Removing ST(%p) magic", referant));
	  _dispel_magic(s,referant);
	} else {
	  IF_SPELL_DEBUG(_warn("Not removing ST(%p) magic (spell in progress)", referant));
	}
	THR_LOCK;
      } else {
	THR_UNLOCK;
	IF_SPELL_DEBUG(_warn("Not removing ST(%p) magic from Muggle", referant));
	THR_LOCK;
	SvREFCNT_dec(referant);
      }
      THR_UNLOCK;
      return 1;
    }
  }
  THR_UNLOCK;
  return 0;
}

#ifdef USE_ITHREADS
/* the clone of set s for a new thread */
ISET* iset_dup(ISET* s, SV* self, CLONE_PARAMS* param)
{
  ISET* d;
  BUCKET *bucket_iter = s->bucket, *bucket_last = s->bucket + s->buckets;

  Newxz(d, 1, ISET);
  SvIV_set(self, PTR2IV(d));
  d->gen = s->gen;
  d->is_weak = s->is_weak ? self : NULL;
  if (s->buckets) {
    Newxz(d->bucket, s->buckets, BUCKET);
    d->buckets = s->buckets;
  }
  for (; bucket_iter != bucket_last; ++bucket_iter) {
    SV **el_iter = bucket_iter->sv, **el_last = el_iter + bucket_iter->n;
    for (; el_iter != el_last; ++el_iter) {
      SV* el;
      if (!*el_iter)
	continue;
      /* weak members only get a reference from elsewhere, if any */
      el = s->is_weak ? sv_dup(*el_iter, param) : sv_dup_inc(*el_iter, param);
      insert_in_bucket(d->bucket + (ISET_HASH(el) & (d->buckets - 1)), el);
      ++d->elems;
    }
  }
  d->flat = (HV*)sv_dup_inc((SV*)s->flat, param);
  d->iter = sv_dup_inc(s->iter, param);
  if (s->keyfn) {
    HE** array = HvARRAY(s->keys);
    STRLEN i;
    d->keyfn = sv_dup_inc(s->keyfn, param);
    d->keys = newHV();
    d->addrs = newHV();
    /* walk the hash without its iterator, which belongs to the parent */
    for (i = 0; array && i <= HvMAX(s->keys); i++) {
      HE* he;
      for (he = array[i]; he; he = HeNEXT(he)) {
	SV* key = newSVpvn_flags(HeKEY(he), HeKLEN(he),
				 HeKUTF8(he) ? SVf_UTF8 : 0);
	iset_remember_key(d, sv_dup(INT2PTR(SV*, SvIV(HeVAL(he))), param), key);
	SvREFCNT_dec(key);
      }
    }
  }
  return d;
}

/* Clone the set with the interpreter for a new thread. mg_ptr is the
   set's inner SV, whose IV is the ISET pointer. */
int
_set_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param)
{
  SV* src = (SV*)mg->mg_ptr;
  SV* self = (SV*)ptr_table_fetch(PL_ptr_table, src);
  ISET* s = INT2PTR(ISET*, SvIVX(src));

  mg->mg_ptr = (char*)self;
  /* threads::shared sets keep pointing to the same set, see iset_self */
  if (s && !mg_find(src, PERL_MAGIC_shared_scalar))
    iset_dup(s, self, param);
  return 0;
}

static MGVTBL SET_OBJECT_vtbl_set =
	  {0, 0, 0, 0, 0, 0, MEMBER_TO_FPTR(_set_dup)};
#endif

/* make isv, holding the ISET pointer, the inner SV of a set */
void iset_attach(SV* isv)
{
#ifdef USE_ITHREADS
  MAGIC* mg = sv_magicext(isv, NULL, PERL_MAGIC_ext, &SET_OBJECT_vtbl_set,
			  (char*)isv, 0);
  mg->mg_flags |= MGf_DUP;
#endif
}

bool iset_is_shared(SV* isv)
{
  return SvMAGICAL(isv) && mg_find(isv, PERL_MAGIC_shared_scalar);
}

/* the ISET of the set object self */
ISET* iset_self(SV* self)
{
  SV* isv = SvRV(self);
  if (iset_is_shared(isv))
    Perl_croak(aTHX_ "Set::Object does not support threads::shared, "
	       "sets are cloned for each thread");
  return INT2PTR(ISET*, SvIV(isv));
}

MODULE = Set::Object		PACKAGE = Set::Object		

PROTOTYPES: DISABLE

void
new(pkg, ...)
   SV* pkg;

   PPCODE:

   {
     SV* self;
     ISET* s;
     I32 item;
     SV* isv;
     /* also allow $set->new(...) (RT #141460) */
     HV* stash = sv_isobject(pkg) ? SvSTASH(SvRV(pkg))
                                  : gv_stashsv(pkg, GV_ADD);

     Newxz(s, 1, ISET);

     isv = newSViv( PTR2IV(s) );
     sv_2mortal(isv);
     iset_attach(isv);

     self = newRV_inc(isv);
     sv_2mortal(self);

     sv_bless(self, stash);

     for (item = 1; item < items; ++item) {
       SV* el = ST(item);
       SvGETMAGIC(el);
       ISET_INSERT(s, el);
     }

     IF_DEBUG(_warn("set!"));

     PUSHs(self);
     XSRETURN(1);
   }

void
insert(self, ...)
   SV* self;

   PPCODE:
      ISET* s = iset_self(self);
      I32 item;
      int inserted = 0;

      for (item = 1; item < items; ++item)
      {
        SV* el = ST(item);
        SvGETMAGIC(el);
	if ISET_INSERT(s, el)
          inserted++;
	IF_DEBUG(_warn("inserting %p size = %d", el, s->elems));
      }

      XSRETURN_IV(inserted);
  
void
remove(self, ...)
   SV* self;

   PPCODE:

      ISET* s = iset_self(self);
      I32 item;
      int removed = 0;

      for (item = 1; item < items; ++item)
      {
         SV* el = ST(item);
         SvGETMAGIC(el);
	 removed += iset_remove_one(s, el, 0);
      }
      XSRETURN_IV(removed);

int
is_null(self)
   SV* self;

   CODE:
   ISET* s = iset_self(self);
   if (s->elems)
     XSRETURN_UNDEF;
   if (s->flat) {
     if (HvKEYS(s->flat)) {
       XSRETURN_UNDEF;
     }
   }
   RETVAL = 1;

   OUTPUT: RETVAL

int
size(self)
   SV* self;

   CODE:
   ISET* s = iset_self(self);
   RETVAL = s->elems + (s->flat ? HvKEYS(s->flat) : 0);

   OUTPUT: RETVAL

void
_set_key_function(self, keyfn)
   SV* self;
   SV* keyfn;

   CODE:
   ISET* s = iset_self(self);
   SvGETMAGIC(keyfn);
   if (SvOK(keyfn) && !(SvROK(keyfn) && SvTYPE(SvRV(keyfn)) == SVt_PVCV))
     Perl_croak(aTHX_ "Set::Object key function must be a code reference or undef");
   SvREFCNT_dec(s->keyfn);
   s->keyfn = NULL;
   if (SvOK(keyfn)) {
     s->keyfn = newSVsv(keyfn);
     if (!s->keys) {
       s->keys = newHV();
       s->addrs = newHV();
     }
   }
   else {
     SvREFCNT_dec(s->keys);
     SvREFCNT_dec(s->addrs);
     s->keys = s->addrs = NULL;
   }

SV*
key_function(self)
   SV* self;

   CODE:
   ISET* s = iset_self(self);
   if (!s->keyfn)
     XSRETURN_UNDEF;
   RETVAL = newSVsv(s->keyfn);

   OUTPUT: RETVAL

SV*
_iterator(self, ...)
   SV* self;

   CODE:
   ISET* s = iset_self(self);
   if (items > 1) {
     SvREFCNT_dec(s->iter);
     s->iter = SvOK(ST(1)) ? newSVsv(ST(1)) : NULL;
   }
   if (!s->iter)
     XSRETURN_UNDEF;
   RETVAL = newSVsv(s->iter);

   OUTPUT: RETVAL

UV
_generation(self)
   SV* self;

   CODE:
   ISET* s = iset_self(self);
   RETVAL = s->gen;

   OUTPUT: RETVAL

int
rc(self)
   SV* self;

   CODE:
   RETVAL = SvREFCNT(self);

   OUTPUT: RETVAL

int
rvrc(self)
   SV* self;

   CODE:
   
   if (SvROK(self)) {
     RETVAL = SvREFCNT(SvRV(self));
   } else {
     XSRETURN_UNDEF;
   }

   OUTPUT: RETVAL

void
includes(self, ...)
   SV* self;

   PPCODE:

      ISET* s = iset_self(self);
      I32 item;

      for (item = 1; item < items; ++item)
      {
         SV* el = ST(item);

         SvGETMAGIC(el);
	 if (!SvOK(el))
	   XSRETURN_NO;

	 if (!SvROK(el)) {
	   IF_DEBUG(_warn("includes! el = %s", SvPV_nolen(el)));
	   if (!iset_includes_scalar(s, el))
	     XSRETURN_NO;
	   goto next;
	 }

	 if (!iset_includes_ref(s, el))
            XSRETURN_NO;

         next: ;
      }

      XSRETURN_YES;


void
members(self)
   SV* self
   
   PPCODE:

      ISET* s = iset_self(self);
      BUCKET* bucket_iter = s->bucket;
      BUCKET* bucket_last = bucket_iter + s->buckets;

      EXTEND(sp, s->elems + (s->flat ? HvKEYS(s->flat) : 0) );

      for (; bucket_iter != bucket_last; ++bucket_iter)
      {
         SV **el_iter, **el_last;

         if (!bucket_iter->sv)
            continue;

         el_iter = bucket_iter->sv;
         el_last = el_iter + bucket_iter->n;

         for (; el_iter != el_last; ++el_iter)
         {
            if (*el_iter) {
               SV* el = newRV_inc(*el_iter);
#if PERL_VERSION < 10
               /* perl 5.8 keeps the overload flag on the reference */
               if (SvOBJECT(*el_iter))
                  sv_bless(el, SvSTASH(*el_iter));
#endif
               PUSHs(sv_2mortal(el));
            }
         }
      }

      if (s->flat) {
        int i = 0, num = hv_iterinit(s->flat);

        while (i++ < num) {
	  HE* he = hv_iternext(s->flat);

	  /* keeps the UTF-8 flag of the key on all perl versions */
	  PUSHs(sv_2mortal(newSVhek(HeKEY_hek(he))));
        }
      }

void
clear(self)
   SV* self

   CODE:
      ISET* s = iset_self(self);

      iset_clear(s);
      if (s->flat) {
	hv_clear(s->flat);
	IF_REMOVE_DEBUG(_warn("iset_clear(%p): cleared", s));
      }

void
DESTROY(self)
   SV* self

   CODE:
      ISET* s;
      /* a threads::shared set is used by all threads, leave it be */
      if (iset_is_shared(SvRV(self)))
        XSRETURN_EMPTY;
      s = INT2PTR(ISET*, SvIV(SvRV(self)));
      if ( s ) {
	IF_DEBUG(_warn("DESTROY s"));
	/* clear before zeroing the set pointer, _dispel_magic needs it to
	   find this set's back references */
	iset_clear(s);
	sv_setiv(SvRV(self), 0);
	if (s->flat) {
	  hv_undef(s->flat);
	  SvREFCNT_dec(s->flat);
	}
	SvREFCNT_dec(s->keyfn);
	SvREFCNT_dec(s->keys);
	SvREFCNT_dec(s->addrs);
	SvREFCNT_dec(s->iter);
	Safefree(s);
      }
      
int
is_weak(self)
   SV* self

   CODE:
      ISET* s = iset_self(self);

      RETVAL = !!s->is_weak;

   OUTPUT: RETVAL

void
_weaken(self)
   SV* self

   CODE:
      ISET* s = iset_self(self);

      if (s->is_weak)
        XSRETURN_UNDEF;

      IF_DEBUG(_warn("weakening set (%p)", SvRV(self)));

      s->is_weak = SvRV(self);

      _fiddle_strength(s, 0);

void
_strengthen(self)
   SV* self

   CODE:
      ISET* s = iset_self(self);

      if (!s->is_weak)
        XSRETURN_UNDEF;

	IF_DEBUG(_warn("strengthening set (%p)", SvRV(self)));

      _fiddle_strength(s, 1);

      s->is_weak = 0;

   /* Here are some functions from Scalar::Util; they are so simple,
      that it isn't worth making a dependency on that module. */

int
is_int(sv)
	SV *sv
PROTOTYPE: $
CODE:
  SvGETMAGIC(sv);
  if ( !SvIOKp(sv) )
     XSRETURN_UNDEF;

  RETVAL = 1;
OUTPUT:
  RETVAL

int
is_string(sv)
	SV *sv
PROTOTYPE: $
CODE:
  SvGETMAGIC(sv);
  if ( !SvPOKp(sv) )
     XSRETURN_UNDEF;

  RETVAL = 1;
OUTPUT:
  RETVAL

int
is_double(sv)
	SV *sv
PROTOTYPE: $
CODE:
  SvGETMAGIC(sv);
  if ( !SvNOKp(sv) )
     XSRETURN_UNDEF;

  RETVAL = 1;
OUTPUT:
  RETVAL

void
get_magic(sv)
	SV *sv
PROTOTYPE: $
CODE:
  MAGIC* mg;
  SV* magic;
  if (! SvROK(sv)) {
     _warn("tried to get magic from non-reference");
     XSRETURN_UNDEF;
  }

  if (! (mg = _detect_magic(SvRV(sv))) )
     XSRETURN_UNDEF;

  IF_SPELL_DEBUG(_warn("found magic on %p - %p", sv, mg));
  IF_SPELL_DEBUG(_warn("mg_obj = %p", mg->mg_obj));

  /* magic = newSV(0);
     SvRV(magic) = mg->mg_obj;
     SvROK_on(magic); */
  (void)POPs;
  magic = newRV_inc(mg->mg_obj);
  PUSHs(sv_2mortal(magic));
  XSRETURN(1);

SV*
get_flat(sv)
     SV* sv
PROTOTYPE: $
CODE:
  ISET* s = iset_self(sv);
  if (s->flat) {
    RETVAL = newRV_inc((SV *)s->flat);
  } else {
    XSRETURN_UNDEF;
  }
OUTPUT:
  RETVAL

const char *
blessed(sv)
    SV * sv
PROTOTYPE: $
CODE:
{
    if (SvMAGICAL(sv))
	mg_get(sv);
    if(!sv_isobject(sv)) {
	XSRETURN_UNDEF;
    }
    RETVAL = sv_reftype(SvRV(sv),TRUE);
}
OUTPUT:
    RETVAL

const char *
reftype(sv)
    SV * sv
PROTOTYPE: $
CODE:
{
    if (SvMAGICAL(sv))
	mg_get(sv);
    if(!SvROK(sv)) {
	XSRETURN_UNDEF;
    }
    RETVAL = sv_reftype(SvRV(sv),FALSE);
}
OUTPUT:
    RETVAL

UV
refaddr(sv)
    SV * sv
PROTOTYPE: $
CODE:
{
    if(SvROK(sv)) {
	RETVAL = PTR2UV(SvRV(sv));
    } else {
      RETVAL = 0;
    }
}
OUTPUT:
    RETVAL


IV
_ish_int(sv)
	SV *sv
PROTOTYPE: $
CODE:
  NV dutch;
  IV innit;
  SV * MH;
  /* This function returns the integer value of a passed scalar, as
     long as the scalar can reasonably considered to already be a
     representation of an integer.  This means if you want strings to
     be interpreted as integers, you're going to have to add 0 to
     them. */

  if (SvMAGICAL(sv)) {
    /* probably a tied scalar */
    Perl_croak(aTHX_ "Tied variables not supported");
  }

  if (SvAMAGIC(sv)) {
    /* an overloaded variable.  need to actually call a function to
       get its value. */
    Perl_croak(aTHX_ "Overloaded variables not supported");
  }

  if (SvNIOKp(sv)) {
    /* NOK - the scalar is a double */

    if (SvPOKp(sv)) {
      /* POK - the scalar is also a string. */

      /* we have to be careful; a scalar "2am" or, even worse, "2e6"
         may satisfy this condition if it has been evaluated in
         numeric context.  Remember, we are testing that the value
         could already be considered an _integer_, and AFAIC 2e6 and
         2.0 are floats, end of story. */

      /* So, we stringify the numeric part of the passed SV, turn off
         the NOK bit on the scalar, so as to perform a string
         comparison against the passed in value.  If it is not the
         same, then we almost certainly weren't given an integer. */

      if (SvIOKp(sv)) {
	MH = sv_2mortal(newSViv(SvIV(sv)));
      } else {
	MH = sv_2mortal(newSVnv(SvNV(sv)));
      }
      (void)SvPV_nolen(MH);
      SvPOK_only(MH);

      if (sv_cmp(MH, sv) != 0) {
	XSRETURN_UNDEF;
      }
    }

    if (SvNOKp(sv)) {
      /* How annoying - it's a double */
      dutch = SvNV(sv);
      if (SvIOKp(sv)) {
	innit = SvIV(sv);
      } else if (dutch >= (NV)IV_MIN && dutch < IV_MAX_P1) {
	innit = (IV)dutch;
      } else {
	XSRETURN_UNDEF;
      }
      if (dutch - innit < 0.000000001 && innit - dutch < 0.000000001) {
	RETVAL = innit;
      } else {
	XSRETURN_UNDEF;
      }
    } else {
      RETVAL = SvIV(sv);
    }
  } else {
    XSRETURN_UNDEF;
  }
OUTPUT:
  RETVAL

int
is_overloaded(sv)
	SV *sv
PROTOTYPE: $
CODE:
  SvGETMAGIC(sv);
  if ( !SvAMAGIC(sv) )
     XSRETURN_UNDEF;
  RETVAL = 1;
OUTPUT:
  RETVAL

int
is_object(sv)
	SV *sv
PROTOTYPE: $
CODE:
  SvGETMAGIC(sv);
  if ( !SvOBJECT(sv) )
     XSRETURN_UNDEF;
  RETVAL = 1;
OUTPUT:
  RETVAL

void
_STORABLE_thaw(obj, cloning, serialized, ...)
   SV* obj;

   PPCODE:

   {
	   ISET* s;
	   I32 item;
	   SV* isv;

	   if (!SvROK(obj)) {
	     Perl_croak(aTHX_ "Set::Object::STORABLE_thaw passed a non-reference");
	   }

	   /* FIXME - some random segfaults with 5.6.1, Storable 2.07,
		      freezing closures, and back-references to
		      overloaded objects.  One day I might even
		      understand why :-)

		      Bug in Storable... that's why.  old news.
	    */
	   Newxz(s, 1, ISET);
	   isv = SvRV(obj);
	   sv_setiv(isv, PTR2IV(s));
	   iset_attach(isv);

	   for (item = 3; item < items; ++item)
	   {
              SV* el = ST(item);
              SvGETMAGIC(el);
              ISET_INSERT(s, el);
	   }

      IF_DEBUG(_warn("set!"));

      PUSHs(obj);
      XSRETURN(1);
   }

BOOT:
{
#ifdef USE_ITHREADS
  MY_CXT_INIT;
  MY_CXT.s  = NULL;
  MUTEX_INIT(&iset_mutex);
#endif
}

#ifdef USE_ITHREADS

void
CLONE(...)
PROTOTYPE: DISABLE
PREINIT:
  ISET *old_s;
PPCODE:
 {
  dMY_CXT;
  old_s = MY_CXT.s;
 }
 {
  MY_CXT_CLONE;
  MY_CXT.s = old_s;
 }
 XSRETURN(0);

#endif
