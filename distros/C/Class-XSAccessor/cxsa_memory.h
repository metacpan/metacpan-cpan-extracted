#ifndef _cxsa_memory_h_
#define _cxsa_memory_h_

#ifndef PERL_NO_GET_CONTEXT
#define PERL_NO_GET_CONTEXT
#endif

#include "EXTERN.h"
/* for the STRLEN typedef, for better or for worse */
#include "perl.h"

/* Thread-shared memory allocation macros.
 * The hashkey registry (CXSAccessor_hashkeys / CXSAccessor_reverse_hashkeys)
 * is shared across ithreads, so it must not be allocated from per-interpreter
 * pools (Newx/Renew/Safefree), which panic under -DDEBUGGING
 * (PERL_TRACK_MEMPOOL) when another thread reallocs or frees a block.
 */

#define cxa_free(ptr) PerlMemShared_free(ptr)
#define cxa_malloc(v,n,t) STMT_START {                                      \
    if (((v) = (t *)PerlMemShared_malloc((size_t)(n) * sizeof(t))) == NULL) \
        croak("Out of memory");                                             \
} STMT_END
#define cxa_zmalloc(v,n,t) STMT_START {                                     \
    if (((v) = (t *)PerlMemShared_calloc((size_t)(n), sizeof(t))) == NULL)  \
        croak("Out of memory");                                             \
} STMT_END
#define cxa_realloc(v,n,t) STMT_START {                                     \
    t *cxa_realloc_tmp_ =                                                   \
        (t *)PerlMemShared_realloc((v), (size_t)(n) * sizeof(t));           \
    if (cxa_realloc_tmp_ == NULL)                                           \
        croak("Out of memory");                                             \
    (v) = cxa_realloc_tmp_;                                                 \
} STMT_END
#define cxa_memcpy(dest, src, n, t) Copy(src, dest, n, t)
#define cxa_memzero(ptr, n, t) Zero(ptr, n, t)

/* TODO: A function call on every memory operation seems expensive.
 *       Right now, it's not so bad and benchmarks show no harm done.
 *       The hit should really only matter during global destruction and
 *       BEGIN{} when accessors are set up.
 */

#endif
