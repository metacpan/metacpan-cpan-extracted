#include "symprim/config.h"

/* memset_s is declared only when this is defined before <string.h>. */
#ifdef SYMPRIM_HAVE_MEMSET_S
#define __STDC_WANT_LIB_EXT1__ 1
#endif

#include "symprim/symprim.h"
#include "symprim/wipe.h"

#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#else
#ifdef SYMPRIM_HAVE_EXPLICIT_BZERO
#include <strings.h>
#endif
#ifdef SYMPRIM_HAVE_MLOCK
#include <stdint.h>
#include <sys/types.h>
#include <sys/mman.h>
#include <unistd.h>
#endif
#endif

#if !defined(_WIN32) && !defined(SYMPRIM_HAVE_EXPLICIT_BZERO) \
    && !defined(SYMPRIM_HAVE_MEMSET_S)
/* The compiler cannot see through a volatile pointer, so it cannot decide the
 * store is dead and drop it. */
static void *(*const volatile wipe_memset)(void *, int, size_t) = memset;
#endif

void symprim_wipe(void *buf, size_t len)
{
    /* The table looks for nothing given before this is reached, and no door
     * hands it nothing.
     # uncoverable condition left count:1 */
    if (!buf || !len)
        return;
#if defined(_WIN32)
    SecureZeroMemory(buf, len);
#elif defined(SYMPRIM_HAVE_EXPLICIT_BZERO)
    explicit_bzero(buf, len);
#elif defined(SYMPRIM_HAVE_MEMSET_S)
    memset_s(buf, len, 0, len);
#else
    wipe_memset(buf, 0, len);
#endif
}

int symprim_equal(const void *a, const void *b, size_t len)
{
    const unsigned char *x = (const unsigned char *)a;
    const unsigned char *y = (const unsigned char *)b;
    unsigned int diff = 0;
    size_t i;

    for (i = 0; i < len; i++)
        diff |= (unsigned int)(x[i] ^ y[i]);
    /* diff is 0..255: subtracting one borrows into bit 8 only for 0. */
    return (int)(((diff - 1U) >> 8) & 1U);
}

#if !defined(_WIN32) && defined(SYMPRIM_HAVE_MLOCK)
/* Locks, or lets go, the whole pages that hold len bytes at buf. POSIX lets
 * mlock refuse an address that is not the start of a page, and Haiku's
 * does, so the system is handed the start of the first page and a whole
 * number of them. */
static int on_whole_pages(void *buf, size_t len, int lock)
{
    long asked = sysconf(_SC_PAGESIZE);
    size_t page, before, span;
    void *start;
    int code;

    /* A system that has mlock says how long its pages are. Were one not to,
     * a page of one byte hands on the bytes as they were given.
     # uncoverable condition right */
    page = asked > 0 ? (size_t)asked : 1;
    before = (size_t)((uintptr_t)buf % page);
    /* More bytes than there are to the end of memory. */
    if (len > SIZE_MAX - before - (page - 1))
        return SYMPRIM_E_NOLOCK;
    start = (void *)((uintptr_t)buf - before);
    span = (before + len + page - 1) / page * page;
    if (lock)
        code = mlock(start, span);
    else
        code = munlock(start, span);
    /* Whether the system will lock is the system's to say. Where the tests
     * run it always has, and where it will not is not something a test can
     * arrange without changing what the machine allows.
     # uncoverable condition right class:ignore_covered_err */
    return code == 0 ? SYMPRIM_OK : SYMPRIM_E_NOLOCK;
}
#endif

int symprim_lock_memory(void *buf, size_t len)
{
    /* The table refuses a length with nothing behind it before this is
     * reached, and the door that tests it always holds a block.
     # uncoverable condition left count:1 */
    if (!buf || !len)
        return SYMPRIM_OK;
#if defined(_WIN32)
    return VirtualLock(buf, len) ? SYMPRIM_OK : SYMPRIM_E_NOLOCK;
#elif defined(SYMPRIM_HAVE_MLOCK)
    return on_whole_pages(buf, len, 1);
#else
    return SYMPRIM_E_NOLOCK;
#endif
}

int symprim_unlock_memory(void *buf, size_t len)
{
    /* As for the lock.
     # uncoverable condition left count:1 */
    if (!buf || !len)
        return SYMPRIM_OK;
#if defined(_WIN32)
    return VirtualUnlock(buf, len) ? SYMPRIM_OK : SYMPRIM_E_NOLOCK;
#elif defined(SYMPRIM_HAVE_MLOCK)
    return on_whole_pages(buf, len, 0);
#else
    return SYMPRIM_E_NOLOCK;
#endif
}
