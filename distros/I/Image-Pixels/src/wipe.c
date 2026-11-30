#include "imgpix/config.h"

/* memset_s is declared only when this is defined before <string.h>. */
#ifdef IMGPIX_HAVE_MEMSET_S
#define __STDC_WANT_LIB_EXT1__ 1
#endif

#include "imgpix/wipe.h"

#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#else
#ifdef IMGPIX_HAVE_EXPLICIT_BZERO
#include <strings.h>
#endif
#endif

#if !defined(_WIN32) && !defined(IMGPIX_HAVE_EXPLICIT_BZERO) \
    && !defined(IMGPIX_HAVE_MEMSET_S)
/* The compiler cannot see through a volatile pointer, so it cannot decide the
 * store is dead and drop it. */
static void *(*const volatile wipe_memset)(void *, int, size_t) = memset;
#endif

void imgpix_wipe(void *buf, size_t len)
{
    if (!buf || !len)
        return;
#if defined(_WIN32)
    SecureZeroMemory(buf, len);
#elif defined(IMGPIX_HAVE_EXPLICIT_BZERO)
    explicit_bzero(buf, len);
#elif defined(IMGPIX_HAVE_MEMSET_S)
    memset_s(buf, len, 0, len);
#else
    wipe_memset(buf, 0, len);
#endif
}
