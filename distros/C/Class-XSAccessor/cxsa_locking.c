#include "cxsa_locking.h"
#include "cxsa_memory.h"

#ifdef USE_ITHREADS
cxsa_global_lock CXSAccessor_lock;

void _init_cxsa_lock(pTHX_ cxsa_global_lock* theLock) {
  PERL_UNUSED_CONTEXT;
  cxa_memzero(theLock, 1, cxsa_global_lock);
  MUTEX_INIT(&theLock->mutex);
  COND_INIT(&theLock->cond);
  theLock->locks = 0;
}
#endif
