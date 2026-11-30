#include "symprim/config.h"
#include "symprim/symprim.h"
#include "symprim/random.h"

/* One source, chosen when the dist was configured. If it fails at run time
 * the call fails: nothing here falls through to another. */

#if defined(_WIN32)

#include <windows.h>
#include <bcrypt.h>

const char *symprim_random_source(void) { return "BCryptGenRandom"; }

static int system_random(void *buf, size_t len)
{
    unsigned char *p = (unsigned char *)buf;
    while (len) {
        ULONG n = len > 0x40000000 ? 0x40000000 : (ULONG)len;
        if (BCryptGenRandom(NULL, p, n, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0)
            return SYMPRIM_E_RANDOM;
        p += n;
        len -= n;
    }
    return SYMPRIM_OK;
}

#elif defined(SYMPRIM_HAVE_GETRANDOM)

#include <errno.h>
#include <sys/types.h>
#include <unistd.h>
#ifdef SYMPRIM_HAVE_SYS_RANDOM_H
#include <sys/random.h>
#endif

const char *symprim_random_source(void) { return "getrandom"; }

/* getrandom may return short for a large request and EINTR when a signal
 * lands. It blocks until the pool is ready, which is what is wanted. */
static int system_random(void *buf, size_t len)
{
    unsigned char *p = (unsigned char *)buf;
    while (len) {
        ssize_t n = getrandom(p, len, 0);
        /* The system's own source refusing, or a signal landing while it is
         * asked, is not something a test can arrange.
         # uncoverable branch true
         # uncoverable condition left */
        if (n < 0) {
            /*
             # uncoverable statement
             # uncoverable branch true
             # uncoverable branch false
             # uncoverable condition left
             # uncoverable condition right */
            if (errno == EINTR)
                continue; /* # uncoverable statement */
            return SYMPRIM_E_RANDOM; /* # uncoverable statement */
        }
        /*
         # uncoverable branch true
         # uncoverable condition left */
        if (n == 0)
            return SYMPRIM_E_RANDOM; /* # uncoverable statement */
        p += n;
        len -= (size_t)n;
    }
    return SYMPRIM_OK;
}

#elif defined(SYMPRIM_HAVE_GETENTROPY)

#include <sys/types.h>
#include <unistd.h>
#ifdef SYMPRIM_HAVE_SYS_RANDOM_H
#include <sys/random.h>
#endif

const char *symprim_random_source(void) { return "getentropy"; }

/* getentropy refuses more than 256 bytes a call. */
static int system_random(void *buf, size_t len)
{
    unsigned char *p = (unsigned char *)buf;
    while (len) {
        size_t n = len > 256 ? 256 : len;
        /* The system's own source refusing is not something a test can
         * arrange.
         # uncoverable branch true */
        if (getentropy(p, n) != 0)
            return SYMPRIM_E_RANDOM; /* # uncoverable statement */
        p += n;
        len -= n;
    }
    return SYMPRIM_OK;
}

#elif defined(SYMPRIM_HAVE_ARC4RANDOM_BUF)

#include <stdlib.h>

const char *symprim_random_source(void) { return "arc4random_buf"; }

static int system_random(void *buf, size_t len)
{
    if (len)
        arc4random_buf(buf, len);
    return SYMPRIM_OK;
}

#else

#include <errno.h>
#include <fcntl.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>

const char *symprim_random_source(void) { return "/dev/urandom"; }

static int system_random(void *buf, size_t len)
{
    unsigned char *p = (unsigned char *)buf;
    struct stat st;
    int flags = O_RDONLY;
    int fd;

    if (!len)
        return SYMPRIM_OK;
#ifdef O_CLOEXEC
    flags |= O_CLOEXEC;
#endif
    do {
        fd = open("/dev/urandom", flags);
    } while (fd < 0 && errno == EINTR);
    if (fd < 0)
        return SYMPRIM_E_RANDOM;
    if (fstat(fd, &st) != 0 || !S_ISCHR(st.st_mode)) {
        close(fd);
        return SYMPRIM_E_RANDOM;
    }
    while (len) {
        ssize_t n = read(fd, p, len);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            close(fd);
            return SYMPRIM_E_RANDOM;
        }
        if (n == 0) {
            close(fd);
            return SYMPRIM_E_RANDOM;
        }
        p += n;
        len -= (size_t)n;
    }
    close(fd);
    return SYMPRIM_OK;
}

#endif

/* A test replaces the source to pin a salt or to fail on demand. NULL puts the
 * system's back. One per process, not guarded, as the allocator is. */
static symprim_random_fn replaced = NULL;

void symprim_set_random(symprim_random_fn fn)
{
    replaced = fn;
}

int symprim_random(void *buf, size_t len)
{
    return replaced ? replaced(buf, len) : system_random(buf, len);
}
