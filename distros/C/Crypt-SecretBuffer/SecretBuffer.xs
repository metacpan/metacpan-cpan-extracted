#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#define NEED_av_push_simple
#define NEED_newAV_mortal
#define NEED_mPUSHs
#define NEED_mg_findext
#define NEED_newSVpvs
#define NEED_newSVpvn_share
#define NEED_SvRX
#define NEED_RX_PRECOMP
#define NEED_RX_PRELEN
#include "ppport.h"
/* these weren't supplied by ppport.h */
#ifndef newAV_mortal
   #define newAV_mortal()  ((AV*)sv_2mortal((SV*)newAV()))
#endif
#ifndef av_push_simple
   #define av_push_simple(a,b) av_push(a,b)
#endif
#ifndef RX_PRECOMP
   #define RX_PRECOMP(rx)  ((rx)->precomp)
   #define RX_PRELEN(rx)   ((rx)->prelen)
#endif

#include "SecretBuffer_config.h"
#ifndef HAVE_ENDIAN_H
   #include "compat_endian.h"
#endif
#include "SecretBuffer.h"
#include "SecretBufferManualLinkage.h"

/* struct attached to ::Span objects */
typedef struct secret_buffer_span {
   size_t pos, lim;
   int encoding;
   const char *last_error;
   size_t bytes_needed; /* copied from secret_buffer_parse along with last_error */
} secret_buffer_span;

/* The error of a Span is always set or cleared together with bytes_needed */
#define SB_SPAN_SET_ERROR(span, parse) \
   ((span)->last_error= (parse)->error, (span)->bytes_needed= (parse)->bytes_needed)
#define SB_SPAN_CLEAR_ERROR(span) \
   ((span)->last_error= NULL, (span)->bytes_needed= 0)

/* struct used for making lists of byte ranges prior to copying things */
typedef struct secret_buffer_byte_range {
   const U8 *ptr;
   STRLEN len;
} secret_buffer_byte_range;

// For typemap
typedef secret_buffer_span *auto_secret_buffer_span;

int sb_parse_codepointcmp(secret_buffer_parse *lhs, secret_buffer_parse *rhs);

/**********************************************************************************************\
* XS Utils
\**********************************************************************************************/

/* Common perl idioms for negative offset or negative count meaning a position
 * measured backward from the end.
 */
PERL_STATIC_INLINE size_t normalize_offset(IV ofs_iv, size_t len) {
   size_t ofs;
   if (ofs_iv < 0) {
      UV back = (UV)(-(ofs_iv + 1)) + 1; /* safe for IV_MIN */
      ofs= (back > (UV) len)? 0 : len - (size_t) back;
   }
   else {
      ofs= ((UV)ofs_iv > (UV)len)? len : (size_t) ofs_iv;
   }
   return ofs;
}

/* For exported constant dualvars */
#define EXPORT_ENUM(x) newCONSTSUB(stash, #x, make_enum_dualvar(aTHX_ x, newSVpvs_share(#x)))
static SV * make_enum_dualvar(pTHX_ IV ival, SV *name) {
   SvUPGRADE(name, SVt_PVNV);
   SvIV_set(name, ival);
   SvIOK_on(name);
   SvREADONLY_on(name);
   return name;
}

/**********************************************************************************************\
* Platform compatibility stuff
\**********************************************************************************************/

#ifdef WIN32

static size_t get_page_size() {
   SYSTEM_INFO sysInfo;
   GetSystemInfo(&sysInfo);
   return sysInfo.dwPageSize;
}

typedef DWORD syserror_type;
#define GET_SYSERROR(x) ((x)= GetLastError())
#define SET_SYSERROR(x) SetLastError(x)

static void croak_with_syserror(const char *prefix, DWORD error_code) {
   char message_buffer[512];
   DWORD length;

   length = FormatMessageA(
      FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
      NULL,
      error_code,
      MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
      message_buffer,
      sizeof(message_buffer),
      NULL
   );

   if (length)
      croak("%s: %s (%lu)", prefix, message_buffer, error_code);
   else
      croak("%s: %lu", prefix, error_code);
}

#include "perl_win32_excerpt.c"

#else /* not WIN32 */

static size_t get_page_size() {
   long pagesize = sysconf(_SC_PAGESIZE);
   return (pagesize < 0)? 4096 : pagesize;
}

#define GET_SYSERROR(x) ((x)= errno)
#define SET_SYSERROR(x) (errno= (x))
typedef int syserror_type;

#define croak_with_syserror(msg, err) croak("%s: %s", msg, strerror(err))

#endif

/* Shim for systems that lack memmem */
#ifndef HAVE_MEMMEM
static void* memmem(
   const void *haystack, size_t haystacklen,
   const void *needle, size_t needlelen
) {
   if (!needle || !needlelen) {
      return (void*) haystack;
   }
   else if (!haystack || !haystacklen) {
      return NULL;
   }
   else {
      const char *p= (const char*) haystack;
      const char *lim= p + haystacklen - (needlelen - 1);
      char first_ch= *(char*)needle;
      while (p < lim) {
         if (*p == first_ch) {
            if (memcmp(p, needle, needlelen) == 0)
               return (void*)p;
         }
         ++p;
      }
   }
   return NULL;
}
#endif /* HAVE_MEMMEM */

/* static functions sb_wait_fh_readable and sb_wait_fd_readable */
#include "secret_buffer_wait_readable.c"

/**********************************************************************************************\
* MAGIC vtables
\**********************************************************************************************/

#ifdef USE_ITHREADS
static int secret_buffer_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param);
static int secret_buffer_stringify_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *params);
static int secret_buffer_async_result_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *params);
static int secret_buffer_span_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *params);
#else
#define secret_buffer_magic_dup 0
#define secret_buffer_stringify_magic_dup 0
#define secret_buffer_async_result_magic_dup 0
#define secret_buffer_span_magic_dup 0
#endif

static int secret_buffer_magic_free(pTHX_ SV *sv, MAGIC *mg);
static MGVTBL secret_buffer_magic_vtbl = {
   NULL, NULL, NULL, NULL,
   secret_buffer_magic_free,
   NULL,
   secret_buffer_magic_dup
#ifdef MGf_LOCAL
   ,NULL
#endif
};

static int secret_buffer_stringify_magic_get(pTHX_ SV *sv, MAGIC *mg);
static int secret_buffer_stringify_magic_set(pTHX_ SV *sv, MAGIC *mg);
static int secret_buffer_stringify_magic_free(pTHX_ SV *sv, MAGIC *mg);
static MGVTBL secret_buffer_stringify_magic_vtbl = {
   secret_buffer_stringify_magic_get,
   secret_buffer_stringify_magic_set,
   NULL, NULL,
   secret_buffer_stringify_magic_free,
   NULL,
   secret_buffer_stringify_magic_dup
#ifdef MGf_LOCAL
   ,NULL
#endif
};

static int secret_buffer_async_result_magic_free(pTHX_ SV *sv, MAGIC *mg);
static MGVTBL secret_buffer_async_result_magic_vtbl = {
   NULL, NULL, NULL, NULL,
   secret_buffer_async_result_magic_free,
   NULL,
   secret_buffer_async_result_magic_dup
#ifdef MGf_LOCAL
   ,NULL
#endif
};

static int secret_buffer_span_magic_free(pTHX_ SV *sv, MAGIC *mg);
static MGVTBL secret_buffer_span_magic_vtbl = {
   NULL, NULL, NULL, NULL,
   secret_buffer_span_magic_free,
   NULL,
   secret_buffer_span_magic_dup
#ifdef MGf_LOCAL
   ,NULL
#endif
};

typedef void* secret_buffer_X_auto_ctor(pTHX_ SV *owner);
void* secret_buffer_X_from_magic(pTHX_ SV *obj, int flags,
   const MGVTBL *mg_vtbl, const char *mg_desc,
   secret_buffer_X_auto_ctor *auto_ctor
) {
   SV *sv;
   MAGIC *magic;

   if ((!obj || !SvOK(obj)) && (flags & SECRET_BUFFER_MAGIC_UNDEF_OK))
      return NULL;

   if (!sv_isobject(obj)) {
      if (flags & SECRET_BUFFER_MAGIC_OR_DIE)
         croak("Not an object");
      return NULL;
   }
   sv = SvRV(obj);
   if (SvMAGICAL(sv) && (magic = mg_findext(sv, PERL_MAGIC_ext, mg_vtbl)))
      return magic->mg_ptr;

   if (flags & SECRET_BUFFER_MAGIC_AUTOCREATE && auto_ctor) {
      void *data= auto_ctor(aTHX_ sv);
      /* Passing the owner as mg_obj does not add a refcount, but lets a 'dup' callback
       * find the cloned owner via mg->mg_obj */
      magic = sv_magicext(sv, sv, PERL_MAGIC_ext, mg_vtbl, (const char*) data, 0);
#ifdef USE_ITHREADS
      magic->mg_flags |= MGf_DUP;
#endif
      return data;
   }
   if (flags & SECRET_BUFFER_MAGIC_OR_DIE)
      croak("Object lacks '%s' magic", mg_desc);
   return NULL;
}

static secret_buffer_span* secret_buffer_span_from_magic(SV *objref, int flags);

#include "secret_buffer_base.c"
#include "secret_buffer_charset.c"
#include "secret_buffer_parse.c"
#include "secret_buffer_span.c"
#include "secret_buffer_console.c"
#include "secret_buffer_async_write.c"

/**********************************************************************************************\
* SecretBuffer magic
\**********************************************************************************************/

/*
 * SecretBuffer Magic
 */

int secret_buffer_magic_free(pTHX_ SV *sv, MAGIC *mg) {
   secret_buffer *buf= (secret_buffer*) mg->mg_ptr;
   if (buf) {
      secret_buffer_realloc(buf, 0);
      if (buf->stringify_sv) {
         /* The stringify SV might outlive the buffer if perl code holds a reference to it,
          * so detach it from the buffer and leave it as an empty string. */
         MAGIC *smg= mg_findext(buf->stringify_sv, PERL_MAGIC_ext, &secret_buffer_stringify_magic_vtbl);
         if (smg)
            smg->mg_ptr= NULL;
         SvPVX(buf->stringify_sv)= (char*) "";
         SvCUR(buf->stringify_sv)= 0;
         sv_2mortal(buf->stringify_sv);
         buf->stringify_sv= NULL;
      }
      Safefree(mg->mg_ptr);
      mg->mg_ptr = NULL;
   }
   return 0;
}

#ifdef USE_ITHREADS
int secret_buffer_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param) {
   secret_buffer *clone, *orig = (secret_buffer *)mg->mg_ptr;
   PERL_UNUSED_VAR(param);
   Newxz(clone, 1, secret_buffer);
   /* mg_obj is the owner, already mapped to the new interpreter's copy */
   clone->wrapper= mg->mg_obj;
   mg->mg_ptr = (char *)clone;
   secret_buffer_realloc(clone, orig->capacity);
   if (orig->capacity)
      memcpy(clone->data, orig->data, orig->capacity);
   clone->len= orig->len;
   return 0;
}
#endif

/* Aliases for typemap */
typedef secret_buffer  *auto_secret_buffer;
typedef secret_buffer  *maybe_secret_buffer;

/*
 * SecretBuffer stringify SV magic
 */

int secret_buffer_stringify_magic_get(pTHX_ SV *sv, MAGIC *mg) {
   secret_buffer *buf= (secret_buffer *)mg->mg_ptr;
   /* buf is NULL if the SecretBuffer was freed while this SV was still referenced */
   if (buf && buf->data) {
      /* Perl SvPV requires there to be a NUL byte beyond the reported length of the SV */
      if (buf->capacity <= buf->len) {
         secret_buffer_alloc_at_least(buf, buf->len+1);
         buf->data[buf->len]= 0;
      }
      SvPVX(sv)= buf->data;
      SvCUR(sv)= buf->len;
   } else {
      SvPVX(sv)= "";
      SvCUR(sv)= 0;
   }
   SvPOK_on(sv);
   SvUTF8_off(sv);
   SvREADONLY_on(sv);
   return 0;
}

int secret_buffer_stringify_magic_set(pTHX_ SV *sv, MAGIC *mg) {
   warn("Attempt to assign stringify scalar");
   return 0;
}

int secret_buffer_stringify_magic_free(pTHX_ SV *sv, MAGIC *mg) {
/*   warn("Freeing stringify scalar"); */
   return 0;
}

#ifdef USE_ITHREADS
int secret_buffer_stringify_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param) {
   croak("Can't dup stringify_sv");
}
#endif

SV* secret_buffer_get_stringify_sv(secret_buffer *buf) {
   dTHX;
   MAGIC mg;
   SV *sv= buf->stringify_sv;
   if (!sv) {
      sv= buf->stringify_sv= newSV(0);
      sv_magicext(sv, NULL, PERL_MAGIC_ext, &secret_buffer_stringify_magic_vtbl, (const char *)buf, 0);
#ifdef USE_ITHREADS
      /* magic->mg_flags |= MGf_DUP; it doesn't support duplication, so does the flag need set? */
#endif
   }
   /* Run the get magic immediately in case caller forgets */
   mg.mg_ptr= (char*) buf;
   secret_buffer_stringify_magic_get(aTHX_ sv, &mg);
   return sv;
}

/* flag for capacity */
#define SECRET_BUFFER_AT_LEAST 1

/* Convenience to convert string parameters to the corresponding integer so that Perl-side
 * doesn't always need to import the flag constants.
 */
static IV parse_io_flags(pTHX_ SV *sv) {
   if (!sv || !SvOK(sv))
      return 0;
   if (SvIOK(sv))
      return SvIV(sv);
   if (SvPOK(sv)) {
      const char *str= SvPV_nolen(sv);
      if (!str[0]) return 0;
      if (strcmp(str, "NONBLOCK") == 0)  return SECRET_BUFFER_NONBLOCK;
   }
   croak("Unknown flag %s", SvPV_nolen(sv));
}

static IV parse_alloc_flags(pTHX_ SV *sv) {
   if (!sv || !SvOK(sv))
      return 0;
   if (SvIOK(sv))
      return SvIV(sv);
   if (SvPOK(sv)) {
      const char *str= SvPV_nolen(sv);
      if (!str[0]) return 0;
      if (strcmp(str, "AT_LEAST") == 0)  return SECRET_BUFFER_AT_LEAST;
   }
   croak("Unknown flag %s", SvPV_nolen(sv));
}

/* for typemap to automatically convert flags */
typedef int secret_buffer_io_flags;
typedef int secret_buffer_alloc_flags;

typedef sb_console_state maybe_console_state;
typedef sb_console_state auto_console_state;

/**********************************************************************************************\
 * Debug helpers
\**********************************************************************************************/

/* Helper function to check if a memory page is accessible (committed and readable) */
#if defined(WIN32)
   #define CAN_SCAN_MEMORY 1
   static bool is_page_accessible(uintptr_t addr) {
      MEMORY_BASIC_INFORMATION memInfo;
      if (VirtualQuery((LPCVOID)addr, &memInfo, sizeof(memInfo)) == 0)
         return FALSE;
      return (memInfo.State == MEM_COMMIT) && 
            (memInfo.Protect & (PAGE_READONLY | PAGE_READWRITE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE));
   }
#elif defined(HAVE_MINCORE)
   #define CAN_SCAN_MEMORY 1
   #include <sys/mman.h>
   static bool is_page_accessible(uintptr_t addr) {
      unsigned char vec;
      return mincore((void*)addr, 1, &vec) == 0;
   }
#else
   #define CAN_SCAN_MEMORY 0
#endif

/* The rest only works if we have is_page_accessible */
#if CAN_SCAN_MEMORY
IV scan_mapped_memory_in_range(uintptr_t p, uintptr_t lim, const char *needle, size_t needle_len) {
   size_t pagesize= get_page_size();
   size_t count= 0;
   void *at;
   uintptr_t run_start = p, run_lim;
   p = (p & ~(pagesize - 1)); /* round to nearest page, from here out */
   while (p < lim) {
      /* Skip pages that aren't mapped */
      while (p < lim && !is_page_accessible(p)) {
         p += pagesize;
         run_start= p;
      }
      /* This page is mapped.  Find the end of this mapped range, if it comes before lim */
      while (p < lim && is_page_accessible(p)) {
         p += pagesize;
      }
      run_lim= p < lim? p : lim;
      /* Scan memory from run_start to run_lim */
      while (run_start < run_lim && (at= memmem((void*)run_start, run_lim - run_start, needle, needle_len))) {
         ++count;
         run_start= ((intptr_t)at) + needle_len;
      }
   }
   return count;
}
#else
IV scan_mapped_memory_in_range(uintptr_t p, uintptr_t lim, const char *needle, size_t needle_len) {
   return -1;
}
#endif

/**********************************************************************************************\
* Crypt::SecretBuffer API
\**********************************************************************************************/
MODULE = Crypt::SecretBuffer           PACKAGE = Crypt::SecretBuffer
PROTOTYPES: DISABLE

void
new(...)
   ALIAS:
      Crypt::SecretBuffer::Exports::secret = 1
      Crypt::SecretBuffer::Exports::secret_buffer = 2
   INIT:
      SV *buf_ref= NULL;
      secret_buffer *buf= secret_buffer_new(0, &buf_ref);
      int i, next_arg= ix == 0? 1 : 0;
   PPCODE:
      if (items - next_arg == 1) {
         secret_buffer_splice_sv(buf, 0, 0, ST(next_arg));
      }
      else {
         if ((items - next_arg) & 1)
            croak("Odd number of arguments; expected (key => value) pairs");
         for (i= next_arg; i < items-1; i += 2) {
            SV *key= ST(i), *val= ST(i+1);
            {
               dSP;
               ENTER;
               SAVETMPS;
               PUSHMARK(SP);
               EXTEND(SP, 2);
               PUSHs(buf_ref);
               PUSHs(val);
               PUTBACK;
               call_method(SvPV_nolen(key), G_DISCARD);
               FREETMPS;
               LEAVE;
            }
         }
      }
      /* call_method may have reallocated the stack, making SP and MARK stale */
      SP= PL_stack_base + ax - 1;
      XPUSHs(buf_ref); /* XPUSHs because items can be 0 */

void
append(buf, ...)
   auto_secret_buffer buf
   ALIAS:
      assign = 1
   INIT:
      int i;
      size_t from_ofs= (ix? 0 : buf->len), len_sum= 0;
      U8 *write_pos;
      secret_buffer_byte_range stack_ranges[16], *ranges= stack_ranges;
      if ((items-1) > 16) {
         Newx(ranges, (items-1), secret_buffer_byte_range);
         SAVEFREEPV(ranges);
      }
   PPCODE:
      for (i= 0; i < items-1; i++) {
         ranges[i].ptr= (const U8*) secret_buffer_SvPVbyte(ST(i+1), &ranges[i].len);
         len_sum += ranges[i].len;
      }
      /* copy out any arguments that refer to this buffer, before it changes */
      sb_unalias_ranges(aTHX_ buf, ranges, items-1);
      secret_buffer_set_len(buf, from_ofs + len_sum);
      write_pos= (U8*)buf->data + from_ofs;
      for (i= 0; i < items-1; i++) {
         memcpy(write_pos, ranges[i].ptr, ranges[i].len);
         write_pos += ranges[i].len;
      }
      XSRETURN(1); /* return self for chaining */

void
length(buf, val=NULL)
   auto_secret_buffer buf
   SV *val
   ALIAS:
      len = 1
   PPCODE:
      if (val) { /* writing */
         IV ival= SvIV(val);
         if (ival < 0) ival= 0;
         if (sizeof(IV) > sizeof(size_t))
            if ((UV)ival > (UV)SIZE_MAX)
               croak("size_t overflow");
         secret_buffer_set_len(buf, (size_t) ival);
         /* return self, for chaining */
      }
      else /* reading */
         ST(0)= sv_2mortal(newSViv(buf->len));
      XSRETURN(1);

void
capacity(buf, val=NULL, flags= 0)
   auto_secret_buffer buf
   SV *val
   secret_buffer_alloc_flags flags
   PPCODE:
      if (val) { /* wiritng */
         IV ival= SvIV(val);
         if (ival < 0) ival= 0;
         if (sizeof(IV) > sizeof(size_t))
            if ((UV)ival > (UV)SIZE_MAX)
               croak("size_t overflow");
         if (flags & SECRET_BUFFER_AT_LEAST)
            secret_buffer_alloc_at_least(buf, (size_t) ival);
         else
            secret_buffer_realloc(buf, (size_t) ival);
         /* return self, for chaining */
      }
      else /* reading */
         ST(0)= sv_2mortal(newSViv(buf->capacity));
      XSRETURN(1);

void
clear(buf)
   auto_secret_buffer buf
   PPCODE:
      secret_buffer_realloc(buf, 0);
      XSRETURN(1); /* self, for chaining */

IV
index(buf, pattern, ofs_sv= &PL_sv_undef)
   secret_buffer *buf
   SV *pattern
   SV *ofs_sv
   ALIAS:
      rindex = 1
   INIT:
      secret_buffer_parse parse;
      size_t pos= 0, lim;
      int flags= 0;
      if (ix == 0) { // index (forward)
         pos= normalize_offset(SvOK(ofs_sv)? SvIV(ofs_sv) : 0, buf->len);
         lim= buf->len;
      } else { // rindex (reverse)
         size_t max= normalize_offset(SvOK(ofs_sv)? SvIV(ofs_sv) : -1, buf->len);
         flags= SECRET_BUFFER_MATCH_REVERSE;
         // The ofs specifies the *start* of the match, not the maximum byte pos
         // that could be part of the match.  If pattern is a charset, add one to get 'lim',
         // and if pattern is a string, add string byte length to get 'lim'.
         if (SvRX(pattern))
            lim= max + 1;
         else {
            STRLEN len; // needs to be byte count, so can't SvCUR without converting to bytes first
            (void) SvPVbyte(pattern, len);
            lim= max + len;
         }
         // re-clamp lim to end of buffer
         if (lim > buf->len) lim= buf->len;
      }
      if (!secret_buffer_parse_init(&parse, buf, pos, lim, 0))
         croak("%s", parse.error);
   CODE:
      if (secret_buffer_match(&parse, pattern, flags))
         RETVAL= parse.pos - (U8*) buf->data;
      else {
         if (parse.error)
            croak("%s", parse.error);
         RETVAL= -1;
      }
   OUTPUT:
      RETVAL

void
scan(buf, pattern, flags= 0, ofs_iv= 0, len_sv= &PL_sv_undef)
   secret_buffer *buf
   SV *pattern
   int flags
   IV ofs_iv
   SV *len_sv
   INIT:
      secret_buffer_parse parse;
      // lim was captured as an SV so that undef can be used to indicate
      // end of the buffer.
      IV len_iv= !SvOK(len_sv)? buf->len : SvIV(len_sv);
      size_t ofs= normalize_offset(ofs_iv, buf->len);
      if (!secret_buffer_parse_init(&parse, buf,
         ofs, ofs + normalize_offset(len_iv, buf->len - ofs),
         (flags & SECRET_BUFFER_ENCODING_MASK)
      ))
         croak("%s", parse.error);
   PPCODE:
      if (secret_buffer_match(&parse, pattern, flags)) {
         PUSHs(sv_2mortal(newSViv(parse.pos - (U8*) buf->data)));
         PUSHs(sv_2mortal(newSViv(parse.lim - parse.pos)));
      }
      else if (parse.error)
         croak("%s", parse.error);

void
splice(buf, ofs_iv, len_iv, replacement)
   secret_buffer *buf
   IV ofs_iv
   IV len_iv
   SV *replacement
   INIT:
      /* normalize negative offset, and clamp to valid range */
      size_t ofs= normalize_offset(ofs_iv, buf->len);
      /* normalize negative count, and clamp to valid range */
      size_t len= normalize_offset(len_iv, buf->len - ofs);
   PPCODE:
      secret_buffer_splice_sv(buf, ofs, len, replacement);
      XSRETURN(1); /* return $self */

void
substr(buf, ofs_iv, count_sv=NULL, replacement=NULL)
   secret_buffer *buf
   IV ofs_iv
   SV *count_sv
   SV *replacement
   INIT:
      unsigned char *sub_start;
      secret_buffer *sub_buf= NULL;
      SV *sub_ref= NULL;
      IV count_iv= count_sv? SvIV(count_sv) : buf->len;
      size_t count, ofs;
   PPCODE:
      /* normalize negative offset, and clamp to valid range */
      ofs= normalize_offset(ofs_iv, buf->len);
      /* normalize negative count, and clamp to valid range */
      count= normalize_offset(count_iv, buf->len - ofs);
      sub_start= (unsigned char*) buf->data + ofs;
      /* If called in non-void context, construct new secret from this range */
      if (GIMME_V != G_VOID) {
         SV **el;
         sub_buf= secret_buffer_new(count, &sub_ref);
         if (count) {
            Copy(sub_start, sub_buf->data, count, unsigned char);
            sub_buf->len= count;
         }
         /* inherit the stringify_mask (buf objects are always hashes) */
         el= hv_fetchs((HV*) SvRV(ST(0)), "stringify_mask", 0);
         if (el && *el)
            /* we know the hv isn't tied because we just created it, so no need to check success */
            hv_stores((HV*) SvRV(sub_ref), "stringify_mask", newSVsv(*el));
      }
      /* modifying string? */
      if (replacement)
         secret_buffer_splice_sv(buf, ofs, count, replacement);
      /* If void context, return nothing.  Else return the substr */
      if (!sub_ref)
         XSRETURN(0);
      else {
         ST(0)= sub_ref; /* already mortal */
         XSRETURN(1);
      }

void
append_asn1_der_length(buf, val)
   secret_buffer *buf
   UV val
   PPCODE:
      secret_buffer_append_uv_asn1_der_length(buf, val);

void
append_base128le(buf, val)
   secret_buffer *buf
   UV val
   PPCODE:
      secret_buffer_append_uv_base128le(buf, val);

void
append_base128be(buf, val)
   secret_buffer *buf
   UV val
   PPCODE:
      secret_buffer_append_uv_base128be(buf, val);

void
append_pack(buf, ...)
   secret_buffer *buf
   ALIAS:
      append_lenprefixed = 1
   INIT:
      const char *fmt= "(w/a*)*"; /* format of append_lenprefixed */
      STRLEN fmt_len= 7;
      int first_arg= 1;
   PPCODE:
      if (ix == 0) {
         if (items < 2)
            croak("Usage: $buf->append_pack($format, ...)");
         fmt= SvPVbyte(ST(1), fmt_len);
         first_arg= 2;
      }
      secret_buffer_append_pack(buf, fmt, fmt_len, &ST(first_arg), items - first_arg);
      XSRETURN(1); /* return self for chaining */

IV
memcmp(lhs, rhs, reverse=false)
   SV *lhs
   SV *rhs
   bool reverse
   ALIAS:
      Crypt::SecretBuffer::Span::memcmp = 1
      Crypt::SecretBuffer::Exports::memcmp = 2
   INIT:
      STRLEN lhs_len, rhs_len;
      const char *lhs_buf= secret_buffer_SvPVbyte(lhs, &lhs_len);
      const char *rhs_buf= secret_buffer_SvPVbyte(rhs, &rhs_len);
      PERL_UNUSED_VAR(ix);
   CODE:
      /* constant-time loop */
      {
         volatile int ret= 0;
         size_t i, common_len= lhs_len < rhs_len? lhs_len : rhs_len;
         const U8 *lhs_u8= (const U8*) lhs_buf, *rhs_u8= (const U8*) rhs_buf;
         /* compare as unsigned bytes, like C memcmp */
         for (i = 0; i < common_len; i++)
            if (lhs_u8[i] != rhs_u8[i] && !ret)
               ret= lhs_u8[i] < rhs_u8[i]? -1 : 1;
         if (ret == 0 && lhs_len != rhs_len)
            ret= lhs_len < rhs_len? -1 : 1;
         RETVAL= ret;
      }
      if (reverse)
         RETVAL= -RETVAL;
   OUTPUT:
      RETVAL

UV
append_random(buf, count, flags=0)
   auto_secret_buffer buf
   size_t count
   secret_buffer_io_flags flags
   CODE:
      RETVAL= secret_buffer_append_random(buf, count, flags);
   OUTPUT:
      RETVAL

void
append_sysread(buf, handle, count)
   auto_secret_buffer buf
   PerlIO *handle
   size_t count
   INIT:
      IV got;
   PPCODE:
      got= secret_buffer_append_sysread(buf, handle, count);
      if (got < 0)
         XSRETURN_UNDEF;
      else
         PUSHs(sv_2mortal(newSViv(got)));

void
append_read(buf, handle, count)
   auto_secret_buffer buf
   PerlIO *handle
   size_t count
   INIT:
      IV got;
   PPCODE:
      got= secret_buffer_append_read(buf, handle, count);
      if (got < 0)
         XSRETURN_UNDEF;
      else
         PUSHs(sv_2mortal(newSViv(got)));

void
_append_console_line(buf, handle)
   auto_secret_buffer buf
   PerlIO *handle
   INIT:
      int got;
   PPCODE:
      got= secret_buffer_append_console_line(buf, handle);
      ST(0)= got == SECRET_BUFFER_GOTLINE? &PL_sv_yes
         : got == SECRET_BUFFER_EOF? &PL_sv_no
         : &PL_sv_undef;
      XSRETURN(1);

void
syswrite(buf, io, count=buf->len, ofs=0)
   secret_buffer *buf
   PerlIO *io
   IV ofs
   IV count
   INIT:
      IV wrote;
   PPCODE:
      wrote= secret_buffer_syswrite(buf, io, ofs, count);
      ST(0)= (wrote < 0)? &PL_sv_undef : sv_2mortal(newSViv(wrote));
      XSRETURN(1);

void
write_async(buf, io, count=buf->len, ofs=0)
   secret_buffer *buf
   PerlIO *io
   IV ofs
   IV count
   INIT:
      IV wrote;
      SV *ref_out= NULL;
   PPCODE:
      wrote= secret_buffer_write_async(buf, io, ofs, count, GIMME_V == G_VOID? NULL : &ref_out);
      /* wrote == 0 means that it supplied a result promise object, which is already mortal.
       * but avoid creating one when called in void context. */
      ST(0)= wrote? sv_2mortal(newSViv(wrote)) : ref_out? ref_out : &PL_sv_undef;
      XSRETURN(1);

void
stringify(buf, ...)
   auto_secret_buffer buf
   INIT:
      SV **field= hv_fetch((HV*)SvRV(ST(0)), "stringify_mask", 14, 0);
   PPCODE:
      if (!field || !*field) {
         ST(0)= sv_2mortal(newSVpvn("[REDACTED]", 10));
      } else if (SvOK(*field)) {
         ST(0)= *field;
      } else {
         ST(0)= secret_buffer_get_stringify_sv(buf);
      }
      XSRETURN(1);

void
unmask_to(buf, coderef)
   secret_buffer *buf
   SV *coderef
   INIT:
      int count= 0;
   PPCODE:
      PUSHMARK(SP);
      EXTEND(SP, 1);
      PUSHs(secret_buffer_get_stringify_sv(buf));
      PUTBACK;
      count= call_sv(coderef, GIMME_V);
      SPAGAIN;
      XSRETURN(count);

bool
_can_count_copies_in_process_memory()
   CODE:
      RETVAL= false;
   OUTPUT:
      RETVAL
   
IV
_count_matches_in_mem(buf, addr0, addr1)
   secret_buffer *buf
   UV addr0
   UV addr1
   CODE:
      if (!buf->len)
         croak("Empty buffer");
      RETVAL= scan_mapped_memory_in_range((uintptr_t)addr0, (uintptr_t)addr1, buf->data, buf->len);
      if (RETVAL < 0)
         croak("Unimplemented");
   OUTPUT:
      RETVAL

MODULE = Crypt::SecretBuffer           PACKAGE = Crypt::SecretBuffer::Exports

void
unmask_secrets_to(coderef, ...)
   SV *coderef
   INIT:
      int count= 0, i;
      secret_buffer *buf= NULL;
   PPCODE:
      PUSHMARK(SP);
      EXTEND(SP, items);
      for (i= 1; i < items; i++) {
         if (SvOK(ST(i)) && SvROK(ST(i)) && (buf= secret_buffer_from_magic(ST(i), 0)))
            PUSHs(secret_buffer_get_stringify_sv(buf));
         else
            PUSHs(ST(i));
      }
      PUTBACK;
      count= call_sv(coderef, GIMME_V);
      SPAGAIN;
      XSRETURN(count);

bool
_wait_fh_readable(handle, timeout_sv)
   PerlIO *handle
   SV *timeout_sv
   CODE:
      RETVAL= sb_wait_fh_readable(aTHX_ handle, timeout_sv);
   OUTPUT:
      RETVAL

void
_debug_charset(cset)
   secret_buffer_charset *cset
   INIT:
      HV *hv;
   PPCODE:
      PUSHs(sv_2mortal((SV*)newRV_noinc((SV*)(hv= newHV()))));
      hv_stores(hv, "bitmap", newSVpvn((char*)cset->bitmap, sizeof(cset->bitmap)));
      hv_stores(hv, "unicode_above_7F", newSViv(cset->unicode_above_7F));

MODULE = Crypt::SecretBuffer           PACKAGE = Crypt::SecretBuffer::AsyncResult

void
wait(result, timeout=-1)
   secret_buffer_async_result *result
   NV timeout
   INIT:
      IV os_err, bytes_written;
   PPCODE:
      if (secret_buffer_async_result_recv(result, (IV)(timeout*1000), &bytes_written, &os_err)) {
         EXTEND(sp, 2);
         ST(0)= sv_2mortal(newSViv(bytes_written));
         ST(1)= sv_2mortal(newSViv(os_err));
         XSRETURN(2);
      } else {
         XSRETURN(0);
      }

MODULE = Crypt::SecretBuffer           PACKAGE = Crypt::SecretBuffer::ConsoleState

void
new(pkg, ...)
   const char *pkg;
   ALIAS:
      maybe_new = 1
   INIT:
      sb_console_state cstate, *magic_cstate;
      PerlIO *handle= NULL;
      SV *auto_restore= NULL;
      SV *set_echo= NULL;
      SV *set_line_input= NULL;
      SV *objref;
      bool already_set= true;
      if (items == 2) {
         IO *io = sv_2io(ST(1));
         handle= io? IoIFP(io) : NULL;
      } else if (items > 2) {
         int i= 1;
         if ((items - 1) & 1)
            croak("expected even-length key/value attribute list");
         for (; i < items; i+= 2) {
            STRLEN len;
            const char *name= SvPV(ST(i), len);
            SV *val= ST(i+1);
            if (len == 4 && memcmp(name, "echo", 4) == 0) {
               if (SvOK(val)) set_echo= val;
            }
            else if (len == 6 && memcmp(name, "handle", 6) == 0) {
               IO *io = sv_2io(val);
               handle= io? IoIFP(io) : NULL;
            }
            else if (len == 10 && memcmp(name, "line_input", 10) == 0) {
               if (SvOK(val)) set_line_input= val;
            }
            else if (len == 12 && memcmp(name, "auto_restore", 12) == 0) {
               if (SvOK(val)) auto_restore= val;
            }
            else {
               croak("Unknown option '%s'", name);
            }
         }
      }
      if (!handle)
         croak("'handle' is required");
   PPCODE:
      ST(0)= &PL_sv_undef;
      /* if it fails to initialize, return undef for 'maybe_new', else die */
      if (!sb_console_state_init(aTHX_ &cstate, handle)) {
         if (ix == 0)
            croak("Can't read console/tty state");
         XSRETURN(1);
      }
      if (auto_restore)
         cstate.auto_restore= SvTRUE(auto_restore);
      if (set_echo) {
         bool enable= SvTRUE(set_echo);
         if (sb_console_state_get_echo(&cstate) != enable) {
            already_set= false;
            if (!sb_console_state_set_echo(&cstate, enable))
               croak("set echo = %d failed", (int)enable);
         }
      }
      if (set_line_input) {
         bool enable= SvTRUE(set_line_input);
         if (sb_console_state_get_line_input(&cstate) != enable) {
            already_set= false;
            if (!sb_console_state_set_line_input(&cstate, enable)) {
               /* undo any change to echo before dying */
               if (set_echo)
                  sb_console_state_restore(&cstate);
               croak("set line_input = %d failed", (int)enable);
            }
         }
      }
      /* if user called 'maybe_new' and echo state aready matches requested
         state, return undef. */
      if (ix == 1 && (set_echo || set_line_input) && already_set)
         XSRETURN(1);
      /* new blessed ConsoleState object */
      ST(0)= objref= sv_newmortal();
      newSVrv(objref, pkg);
      /* move cstate into MAGIC on object */
      magic_cstate= secret_buffer_console_state_from_magic(objref, SECRET_BUFFER_MAGIC_AUTOCREATE);
      *magic_cstate= cstate;
      /* duplicate file handle in case user closes it */
      sb_console_state_dup_fd(magic_cstate);
      XSRETURN(1);

bool
echo(cstate, enable=NULL)
   sb_console_state *cstate
   SV *enable
   CODE:
      if (enable != NULL)
         sb_console_state_set_echo(cstate, SvTRUE(enable));
      RETVAL= sb_console_state_get_echo(cstate);
   OUTPUT:
      RETVAL

bool
line_input(cstate, enable=NULL)
   sb_console_state *cstate
   SV *enable
   CODE:
      if (enable != NULL)
         sb_console_state_set_line_input(cstate, SvTRUE(enable));
      RETVAL= sb_console_state_get_line_input(cstate);
   OUTPUT:
      RETVAL

bool
auto_restore(cstate, enable=NULL)
   sb_console_state *cstate
   SV *enable
   CODE:
      if (enable != NULL)
         cstate->auto_restore= SvTRUE(enable);
      RETVAL= cstate->auto_restore;
   OUTPUT:
      RETVAL

bool
restore(cstate)
   sb_console_state *cstate
   CODE:
      RETVAL= sb_console_state_restore(cstate);
      cstate->auto_restore= false; /* no longer run restore on destructor */
   OUTPUT:
      RETVAL

bool
wait_char_readable(cstate, timeout_sv=&PL_sv_undef)
   sb_console_state *cstate
   SV *timeout_sv
   CODE:
      RETVAL= sb_console_state_wait_char_readable(aTHX_ cstate, timeout_sv);
   OUTPUT:
      RETVAL

bool
_append_console_char(cstate, buf)
   sb_console_state *cstate
   secret_buffer *buf;
   CODE:
#ifdef WIN32
      RETVAL= sb_append_console_char(aTHX_ cstate, buf);
#else
      RETVAL= false;
#endif
   OUTPUT:
      RETVAL

MODULE = Crypt::SecretBuffer           PACKAGE = Crypt::SecretBuffer::Span

void
new(class_or_obj, ...)
   SV *class_or_obj
   ALIAS:
      clone = 1
      subspan = 2
      Crypt::SecretBuffer::span = 3
      Crypt::SecretBuffer::Exports::span = 4
   INIT:
      secret_buffer_span *span= secret_buffer_span_from_magic(class_or_obj, SECRET_BUFFER_MAGIC_UNDEF_OK);
      SV **buf_field= span
         ? hv_fetchs((HV*)SvRV(class_or_obj), "buf", 0)
         : NULL;
      secret_buffer *buf= secret_buffer_from_magic(
         buf_field? *buf_field : class_or_obj, SECRET_BUFFER_MAGIC_UNDEF_OK
      );
      bool subspan= span && ix >= 2;
      IV base_pos= subspan? span->pos : 0;
      IV pos=0, lim=0, len=0, base_lim=0;
      int encoding= span? span->encoding : 0, i;
      SV *encoding_sv= NULL;
      bool have_pos= false, have_lim= false, have_len= false;
   PPCODE:
      //warn("items=%d  span=%p  buf=%p  base_pos=%d", (int)items, span, buf, (int)base_pos);
      // 3-argument form, only usable when first arg is a buffer or refs a buffer
      if (buf && items >= 2 && looks_like_number(ST(1))) {
         pos= SvIV(ST(1));
         have_pos= true;
         if (items >= 3 && SvOK(ST(2))) {
            len= SvIV(ST(2));
            have_len= true;
            if (items >= 4) {
               encoding_sv= ST(3);
               if (items > 4)
                  warn("unexpected 4th argument after encoding");
            }
         }
      } else { // key => value form
         if ((items - 1) & 1)
            croak("Odd number of arguments; expected (key => value, ...)");
         for (i= 1; i < items-1; i += 2) {
            if (0 == strcmp("pos", SvPV_nolen(ST(i)))) {
               pos= SvIV(ST(i+1));
               have_pos= true;
            }
            else if (0 == strcmp("lim", SvPV_nolen(ST(i)))) {
               lim= SvIV(ST(i+1));
               have_lim= true;
            }
            else if (0 == strcmp("len", SvPV_nolen(ST(i)))) {
               len= SvIV(ST(i+1));
               have_len= true;
            }
            else if (0 == strcmp("encoding", SvPV_nolen(ST(i)))) {
               encoding_sv= ST(i+1);
            }
            else if (0 == strcmp("buf", SvPV_nolen(ST(i)))) {
               buf= secret_buffer_from_magic(ST(i+1), SECRET_BUFFER_MAGIC_OR_DIE);
            }
         }
      }
      if (have_len && have_lim && (lim != pos + len))
         croak("Can't specify both 'len' and 'lim', make up your mind!");
      // buffer is required
      if (!buf) {
         /* The 'span()' exported function can accept plain scalars and upgrade them to a span object */
         if (ix != 4)
            croak("Require 'buf' attribute");
         buf= secret_buffer_new(0, NULL);
         secret_buffer_splice_sv(buf, 0, 0, class_or_obj);
      }
      base_lim= subspan? span->lim : buf->len;
      // pos is relative to base_pos, and needs truncated to (or count backward from) base_lim
      pos= have_pos? normalize_offset(pos, base_lim-base_pos)+base_pos
         : span    ? span->pos
                   : base_pos;
      // likewise for lim, but also might need calculated from 'len'
      lim= have_lim? normalize_offset(lim, base_lim-base_pos)+base_pos
         : have_len? normalize_offset(len, base_lim-pos)+pos
         : span    ? span->lim
                   : base_lim;
      if (pos > lim)
         croak("lim must be greater or equal to pos");
      //warn("  base_lim=%d pos=%d  lim=%d", (int) base_lim, (int)pos, (int)lim);
      // check encoding
      if (encoding_sv) {
         if (!parse_encoding(aTHX_ encoding_sv, &encoding))
            croak("Unknown encoding '%s'", SvPV_nolen(encoding_sv));
      }
      PUSHs(new_mortal_span_obj(aTHX_ buf, pos, lim, encoding));

UV
pos(span, newval_sv= NULL)
   secret_buffer_span *span
   SV *newval_sv
   ALIAS:
      lim = 1
      len = 2
      length = 2
   CODE:
      if (newval_sv) {
         IV newval= SvIV(newval_sv);
         if (newval < 0)
            croak("pos, lim, and len cannot be negative");
         if (sizeof(UV) > sizeof(size_t))
            if ((UV)newval > (UV)SIZE_MAX)
               croak("overflow");
         switch (ix) {
         case 0: span->pos= (size_t) newval; break;
         case 1: if (newval < span->pos) croak("lim must be >= pos");
                 span->lim= (size_t) newval; break;
         case 2: if (newval > SIZE_MAX - span->pos) newval = SIZE_MAX - span->pos;
                 span->lim= span->pos + (size_t) newval; break;
         default: croak("BUG");
         }
      }
      RETVAL= ix == 0? span->pos
            : ix == 1? span->lim
            : ix == 2? span->lim - span->pos
            : -1;
   OUTPUT:
      RETVAL

void
encoding(span, newval_sv= NULL)
   secret_buffer_span *span
   SV *newval_sv
   INIT:
      SV **enc_const;
      AV *encodings= get_av("Crypt::SecretBuffer::_encodings", 0);
      if (!encodings) croak("BUG");
   PPCODE:
      if (newval_sv)
         if (!parse_encoding(aTHX_ newval_sv, &span->encoding))
            croak("Invalid encoding");
      enc_const= av_fetch(encodings, span->encoding, 0);
      if (!enc_const || !*enc_const || !SvOK(*enc_const))
         croak("BUG");
      PUSHs(*enc_const);

const char *
last_error(span)
   secret_buffer_span *span
   CODE:
      RETVAL= span->last_error;
   OUTPUT:
      RETVAL

UV
bytes_needed(span)
   secret_buffer_span *span
   CODE:
      RETVAL= span->bytes_needed;
   OUTPUT:
      RETVAL

void
set_up_us_the_bom(self)
   SV *self
   ALIAS:
      consume_bom = 1
   INIT:
      secret_buffer_span *span= secret_buffer_span_from_magic(self, SECRET_BUFFER_MAGIC_OR_DIE);
      secret_buffer_parse p;
      if (!secret_buffer_parse_init_from_sv(&p, self))
         croak("%s", p.error);
      PERL_UNUSED_VAR(ix);
   PPCODE:
      if (p.lim - p.pos >= 3 && p.pos[0] == 0xEF && p.pos[1] == 0xBB && p.pos[2] == 0xBF) {
         span->encoding= SECRET_BUFFER_ENCODING_UTF8;
         span->pos += 3;
      }
      else if (p.lim - p.pos >= 2 && p.pos[0] == 0xFF && p.pos[1] == 0xFE) {
         span->encoding= SECRET_BUFFER_ENCODING_UTF16LE;
         span->pos += 2;
      }
      else if (p.lim - p.pos >= 2 && p.pos[0] == 0xFE && p.pos[1] == 0xFF) {
         span->encoding= SECRET_BUFFER_ENCODING_UTF16BE;
         span->pos += 2;
      }
      XSRETURN(1);

void
scan(self, pattern=NULL, flags= 0)
   SV *self
   SV *pattern
   int flags
   ALIAS:
      parse       = 0x102
      rparse      = 0x203
      trim        = 0x322
      ltrim       = 0x422
      rtrim       = 0x523
      starts_with = 0x612
      ends_with   = 0x713
   INIT:
      secret_buffer_span *span= secret_buffer_span_from_magic(self, SECRET_BUFFER_MAGIC_OR_DIE);
      SV **sb_sv= hv_fetchs((HV*)SvRV(self), "buf", 1);
      secret_buffer *buf= secret_buffer_from_magic(*sb_sv, SECRET_BUFFER_MAGIC_OR_DIE);
      secret_buffer_parse parse;
      /* Bits 4..7 indicate return type,
       *   0 == return a span
       *   1 == return bool
       *   2 == return self
       * Bits 8..11 indicate the operation */
      int ret_type= (ix >> 4) & 0xF, op= (ix >> 8);
      bool matched;
      if (!secret_buffer_parse_init(&parse, buf, span->pos, span->lim, span->encoding))
         croak("%s", parse.error);
      // Bit 0 indicates an op from the end of the buffer
      if (ix & 1)
         flags |= SECRET_BUFFER_MATCH_REVERSE;
      // Bit 1 indicates an anchored op
      if (ix & 2)
         flags |= SECRET_BUFFER_MATCH_ANCHORED;
      if (ret_type != 1 && parse.encoding == SECRET_BUFFER_ENCODING_BASE64)
         croak("Cannot perform parse, trim, or scan on base64 (pos / lim of result would not be whole bytes)");
      if (!pattern) {
         if (op == 3 || op == 4 || op == 5)
            pattern= get_sv("Crypt::SecretBuffer::Span::default_trim_regex", 0);
         if (!pattern)
            croak("pattern is required");
      }
   PPCODE:
      matched= secret_buffer_match(&parse, pattern, flags);
      if (parse.error)
         croak("%s", parse.error);
      switch (op) {
      case 1: // parse
         if (matched) span->pos= parse.lim - (U8*) buf->data;
         break;
      case 2: // rparse
         if (matched) span->lim= parse.pos - (U8*) buf->data;
         break;
      case 3: // trim
      case 4: // ltrim
         if (matched) span->pos= parse.lim - (U8*) buf->data;
         if (op == 4) break;
         // reset the modified parse_state and run in reverse
         parse.pos= (U8*) (buf->data + span->pos);
         parse.lim= (U8*) (buf->data + span->lim);
         flags |= SECRET_BUFFER_MATCH_REVERSE;
         matched= secret_buffer_match(&parse, pattern, flags);
      case 5: // rtrim, and trim
         if (matched) span->lim= parse.pos - (U8*) buf->data;
         break;
      default:
         (void)0; // suppress warning that not all values were handled
      }
      if (ret_type == 0) {
         if (!matched)
            XSRETURN_UNDEF;
         if (parse.pos > parse.lim || parse.lim > (U8*) buf->data + buf->len)
            croak("BUG: parse pos=%p lim=%p buf.data=%p buf.len=%ld",
               parse.pos, parse.lim, buf->data, (long)buf->len);
         PUSHs(new_mortal_span_obj(aTHX_ buf, parse.pos - (U8*) buf->data, parse.lim - (U8*) buf->data, span->encoding));
      } else if (ret_type == 1) {
         if (matched)
            XSRETURN_YES;
         else
            XSRETURN_NO;
      }
      else {
         XSRETURN(1); // use self pointer in ST(0)
      }

SV*
parse_asn1_der_length(self)
   SV *self
   ALIAS:
      parse_base128le = 1
      parse_base128be = 2
   INIT:
      secret_buffer_span *span= secret_buffer_span_from_magic(self, SECRET_BUFFER_MAGIC_OR_DIE);
      secret_buffer_parse p;
      UV val_out;
      bool success;
      /* treat an invalid span as a bug, rather than returning it to the user as last_error */
      if (!secret_buffer_parse_init_from_sv(&p, self))
         croak("%s", p.error);
   CODE:
      switch (ix) {
      case 0 : success= secret_buffer_parse_uv_asn1_der_length(&p, &val_out); break;
      case 1 : success= secret_buffer_parse_uv_base128le(&p, &val_out); break;
      case 2 : success= secret_buffer_parse_uv_base128be(&p, &val_out); break;
      default: croak("BUG");
      }
      if (success) {
         /* advance the span position */
         span->pos= p.pos - (U8*) p.sbuf->data;
         SB_SPAN_CLEAR_ERROR(span);
         RETVAL= newSVuv(val_out);
      } else {
         SB_SPAN_SET_ERROR(span, &p);
         RETVAL= &PL_sv_undef;
      }
   OUTPUT:
      RETVAL

void
unpack(self, arg= NULL)
   SV *self
   SV *arg
   ALIAS:
      unpack_to_array = 1
      parse_packed = 2
      parse_packed_to_array = 3
      parse_lenprefixed = 6
   INIT:
      secret_buffer_span *span= secret_buffer_span_from_magic(self, SECRET_BUFFER_MAGIC_OR_DIE);
      secret_buffer_parse p;
      STRLEN fmt_len;
      AV *ret= newAV_mortal(); /* mortal ensures interrupted parse gets cleaned up */
      const char *fmt;
      /* treat an invalid span as a bug, rather than returning it to the user as last_error */
      if (!secret_buffer_parse_init_from_sv(&p, self))
         croak("%s", p.error);
      if (ix == 6) {
         /* parse_lenprefixed($count) is parse_packed("(w/a*)$count"),
          * where the default count is 1 and -1 means until the end of the span. */
         IV count= 1;
         if (arg && SvOK(arg)) {
            if (!looks_like_number(arg))
               croak("Invalid count");
            count= SvIV(arg);
         }
         if (count < -1)
            croak("Invalid count");
         arg= sv_2mortal(count < 0? newSVpvs("(w/a*)*") : newSVpvf("(w/a*)%" IVdf, count));
      }
      else if (!arg)
         croak("Usage: $span->unpack($format)");
      fmt= SvPVbyte(arg, fmt_len);
   PPCODE:
      if (!secret_buffer_parse_packed(&p, fmt, fmt_len, ret)) {
         /* false condition is basically 'EOF', meaning parse failed */
         SB_SPAN_SET_ERROR(span, &p);
         if (ix & 1)
            XSRETURN_UNDEF;
         XSRETURN(0);
      }
      /* If called as 'parse_packed', consume the bytes of the Span */
      if (ix & 2) {
         span->pos= p.pos - (const U8*) p.sbuf->data;
         SB_SPAN_CLEAR_ERROR(span);
      }
      if (ix & 1) {
         /* The "to_array" variants need to push an AV ref onto the stack. AV was mortal,
          * so add a ref.  Use mPUSHs to mortalize the new ref.
          * (unless RC_STACK, then the stack becomes the owner of the ref) */
         mPUSHs(newRV_inc((SV*)ret));
      } else {
         /* The return-a-list variants need to move elements from array to stack.
          * On non-RC_STACK, the refs need to be mortal.  SV pointers owned by a mortal AV
          * are equivalent to mortal SV pointers not owned by anything.
          * On RC_STACK, the refs needs to be owned by the stack.  PUSHs will add a refcnt,
          * and the mortal AV will decrement it later.  Could be a tiny bit more efficient
          * to move pointers from AV to stack and set AV length to zero, but that would be
          * a lot of code for a micro-optimization of a non-default compile setting. */
         int i, n= av_len(ret)+1;
         SV **ava= AvARRAY(ret);
         EXTEND(SP, n);
         for (i= 0; i < n; i++)
            PUSHs(ava[i]);
      }

void
copy(self, ...)
   SV *self
   ALIAS:
      copy_to = 1
      append_to = 2
   INIT:
      SV *dst_sv= NULL;
      int next_arg, dst_encoding= -1;
      IV encode_wrap= 0;
      SV *encode_wrap_delim= NULL;
      bool encode_wrap_specified= false;
      secret_buffer_parse src;
      if (!secret_buffer_parse_init_from_sv(&src, self))
         croak("%s", src.error);
   PPCODE:
      if (ix > 0) { /* called as 'copy_to' or 'append_to' */
         if (items < 2)
            croak("Missing copy/append destination");
         dst_sv= ST(1);
         next_arg= 2;
      }
      else { /* called as 'copy' */
         secret_buffer_new(0, &dst_sv);
         next_arg= 1;
      }
      
      // parse options
      if ((items - next_arg) & 1)
         croak("expected even-length list of (key => val)");
      for (; next_arg < items; next_arg+= 2) {
         if (0 == strcmp(SvPV_nolen(ST(next_arg)), "encoding")) {
            if (!parse_encoding(aTHX_ ST(next_arg+1), &dst_encoding))
               croak("Unknown encoding");
         } else if (0 == strcmp(SvPV_nolen(ST(next_arg)), "wrap")) {
            encode_wrap_specified= true;
            encode_wrap= SvIV(ST(next_arg+1));
            if (encode_wrap < 0)
               croak("wrap must be >= 0");
         } else if (0 == strcmp(SvPV_nolen(ST(next_arg)), "wrap_delim")) {
            encode_wrap_delim= ST(next_arg+1);
         }
      }
      if (encode_wrap_specified) {
         save_scalar(gv_fetchpv("Crypt::SecretBuffer::_encode_wrap", GV_ADD, SVt_IV));
         sv_setiv(get_sv("Crypt::SecretBuffer::_encode_wrap", GV_ADD), encode_wrap);
      }
      if (encode_wrap_delim) {
         STRLEN wrap_delim_len;
         const char *wrap_delim_str;
         save_scalar(gv_fetchpv("Crypt::SecretBuffer::_encode_wrap_delim", GV_ADD, SVt_PV));
         wrap_delim_str= SvPVbyte(encode_wrap_delim, wrap_delim_len);
         sv_setpvn(get_sv("Crypt::SecretBuffer::_encode_wrap_delim", GV_ADD), wrap_delim_str, wrap_delim_len);
      }
      if (!secret_buffer_copy_to(&src, dst_sv, dst_encoding, ix == 2))
         croak("copy failed: %s", src.error);
      // copy returns the SecretBuffer, but copy_to returns empty list.
      if (ix == 0)
         PUSHs(dst_sv);

IV
cmp(lhs, rhs, reverse=false)
   SV *lhs
   SV *rhs
   bool reverse
   INIT:
      secret_buffer_parse lhs_parse, rhs_parse;
      if (!secret_buffer_parse_init_from_sv(&lhs_parse, lhs))
         croak("%s", lhs_parse.error);
      if (!secret_buffer_parse_init_from_sv(&rhs_parse, rhs))
         croak("%s", rhs_parse.error);
   CODE:
      RETVAL= sb_parse_codepointcmp(&lhs_parse, &rhs_parse);
      if (reverse)
         RETVAL= -RETVAL;
   OUTPUT:
      RETVAL

BOOT:
   int i;
   HV *stash= gv_stashpvs("Crypt::SecretBuffer", 1);
   HV *exports_stash= gv_stashpvs("Crypt::SecretBuffer::Exports", 1);
#define EXPORT_CONST(name, const) \
   newCONSTSUB(stash, name, make_enum_dualvar(aTHX_ const, newSVpvs_share(name)));\
   hv_stores(exports_stash, name, SvREFCNT_inc(*hv_fetchs(stash, name, 0)))
   EXPORT_CONST("NONBLOCK",      SECRET_BUFFER_NONBLOCK);
   EXPORT_CONST("AT_LEAST",      SECRET_BUFFER_AT_LEAST);
   EXPORT_CONST("MATCH_MULTI",   SECRET_BUFFER_MATCH_MULTI);
   EXPORT_CONST("MATCH_REVERSE", SECRET_BUFFER_MATCH_REVERSE);
   EXPORT_CONST("MATCH_NEGATE",  SECRET_BUFFER_MATCH_NEGATE);
   EXPORT_CONST("MATCH_ANCHORED",SECRET_BUFFER_MATCH_ANCHORED);
   EXPORT_CONST("MATCH_CONST_TIME",SECRET_BUFFER_MATCH_CONST_TIME);
#undef EXPORT_CONST
   SV *enc[SECRET_BUFFER_ENCODING_MAX+1];
   memset(enc, 0, sizeof(enc));
#define EXPORT_ENCODING(name, str, const) \
   newCONSTSUB(stash, name, (enc[const]= make_enum_dualvar(aTHX_ const, newSVpvs_share(str)))); \
   hv_stores(exports_stash, name, SvREFCNT_inc(*hv_fetchs(stash, name, 0)))
   EXPORT_ENCODING("ASCII",    "ASCII",      SECRET_BUFFER_ENCODING_ASCII);
   EXPORT_ENCODING("ISO8859_1","ISO-8859-1", SECRET_BUFFER_ENCODING_ISO8859_1);
   EXPORT_ENCODING("UTF8",     "UTF-8",      SECRET_BUFFER_ENCODING_UTF8);
   EXPORT_ENCODING("UTF16LE",  "UTF-16LE",   SECRET_BUFFER_ENCODING_UTF16LE);
   EXPORT_ENCODING("UTF16BE",  "UTF-16BE",   SECRET_BUFFER_ENCODING_UTF16BE);
   EXPORT_ENCODING("HEX",      "HEX",        SECRET_BUFFER_ENCODING_HEX);
   EXPORT_ENCODING("BASE64",   "BASE64",     SECRET_BUFFER_ENCODING_BASE64);
#undef EXPORT_ENCODING
   // Set up an array of _encodings so that the accessor can return an existing SV
   AV *encodings= get_av("Crypt::SecretBuffer::_encodings", GV_ADD);
   av_fill(encodings, SECRET_BUFFER_ENCODING_MAX);
   for (i= 0; i <= SECRET_BUFFER_ENCODING_MAX; i++)
      if (enc[i] && av_store(encodings, i, enc[i]))
         SvREFCNT_inc(enc[i]);
   SECRET_BUFFER_EXPORT_FUNCTION_POINTERS
