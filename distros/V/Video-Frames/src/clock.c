#include "vidfrm/config.h"
#include "vidfrm/show.h"

#ifdef _WIN32
#  include <windows.h>
#else
#  include <sys/time.h>
#  include <time.h>
#  include <errno.h>
#endif

/* A clock that does not jump when the time of day is set. */
static uint64_t system_now(void)
{
#ifdef _WIN32
    return (uint64_t)GetTickCount64() * UINT64_C(1000000);
#elif defined(VIDFRM_HAVE_CLOCK_MONOTONIC)
    struct timespec t = { 0, 0 };

    /* A clock the system has not got would leave nought, and it has. */
    (void)clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_nsec;
#else
    struct timeval t;

    gettimeofday(&t, NULL);
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_usec * 1000;
#endif
}

static void system_wait(uint64_t length)
{
#ifdef _WIN32
    Sleep((DWORD)(length / UINT64_C(1000000)));
#else
    struct timespec t;

    t.tv_sec  = (time_t)(length / UINT64_C(1000000000));
    t.tv_nsec = (long)(length % UINT64_C(1000000000));
    /* A signal cuts a wait short and leaves what is left of it. */
    while (nanosleep(&t, &t) < 0 && errno == EINTR)
        ;
#endif
}

static vidfrm_clock clock_now = { system_now, system_wait };

void vidfrm_set_clock(const vidfrm_clock *clock)
{
    if (clock) {
        clock_now = *clock;
    } else {
        clock_now.now  = system_now;
        clock_now.wait = system_wait;
    }
}

uint64_t vidfrm_clock_now(void)
{
    return clock_now.now();
}

void vidfrm_clock_wait(uint64_t length)
{
    clock_now.wait(length);
}

uint64_t vidfrm_clock_due(uint64_t frame, uint32_t rate_upper, uint32_t rate_lower)
{
    /* The same care the other way: the whole seconds before the frame, and
     * what is left of one, each brought to thousand millionths. */
    uint64_t ticks = frame * rate_lower;

    return ticks / rate_upper * UINT64_C(1000000000) + ticks % rate_upper * UINT64_C(1000000000) / rate_upper;
}

uint64_t vidfrm_clock_frame(uint64_t passed, uint32_t rate_upper, uint32_t rate_lower)
{
    /* Whole seconds and what is left of one are each brought to frames,
     * so that an hour of thousand millionths times a rate is no number
     * too large. */
    uint64_t whole = passed / UINT64_C(1000000000), rest = passed % UINT64_C(1000000000);

    return (whole * rate_upper + rest * rate_upper / UINT64_C(1000000000)) / rate_lower;
}
