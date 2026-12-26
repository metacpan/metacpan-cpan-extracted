#ifndef cxsa_locking_h_
#define cxsa_locking_h_

#ifndef PERL_NO_GET_CONTEXT
#define PERL_NO_GET_CONTEXT
#endif

#include "EXTERN.h"
#include "perl.h"
#include "ppport.h"

/* If we're not using threads, provide no-op macros */
#ifndef USE_ITHREADS
#  define CXSA_RELEASE_GLOBAL_LOCK(theLock)
#  define CXSA_ACQUIRE_GLOBAL_LOCK(theLock)
#endif

#ifdef USE_ITHREADS
typedef perl_mutex cxsa_global_lock;

extern cxsa_global_lock CXSAccessor_lock;

void cxsa_init_lock_once(pTHX);

#define CXSA_ACQUIRE_GLOBAL_LOCK(theLock) MUTEX_LOCK(&(theLock))
#define CXSA_RELEASE_GLOBAL_LOCK(theLock) MUTEX_UNLOCK(&(theLock))

#endif /* USE_ITHREADS */

#endif
