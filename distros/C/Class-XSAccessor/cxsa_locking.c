#include "cxsa_locking.h"

#ifdef USE_ITHREADS
cxsa_global_lock CXSAccessor_lock;
static bool cxsa_lock_initialized = FALSE;

void cxsa_init_lock_once(pTHX) {
  PERL_UNUSED_CONTEXT;
  OP_REFCNT_LOCK;
  if (!cxsa_lock_initialized) {
    MUTEX_INIT(&CXSAccessor_lock);
    cxsa_lock_initialized = TRUE;
  }
  OP_REFCNT_UNLOCK;
}
#endif
