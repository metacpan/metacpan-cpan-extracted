#include "piclock/config.h"
#include "piclock/piclock.h"
#include "piclock/argon2id.h"
#include "piclock/calibrate.h"

#include <errno.h>
#include <stdio.h>
#include <string.h>

#if defined(_WIN32)
#include <windows.h>
#else
#if defined(PICLOCK_HAVE_CLOCK_MONOTONIC)
#include <time.h>
#elif defined(PICLOCK_HAVE_GETTIMEOFDAY)
#include <sys/time.h>
#endif
#if defined(PICLOCK_HAVE_MACH_VM)
#include <mach/mach.h>
#endif
#if defined(PICLOCK_HAVE_AVPHYS_PAGES) || defined(PICLOCK_HAVE_PHYS_PAGES)
#include <unistd.h>
#endif
#endif

/* What a cost takes on this machine, and the search for a cost that takes a
 * time asked for. The search knows no clock and no derivation: it is handed
 * both. What this machine has for them is at the foot of the file. */

#define MIB UINT32_C(1024)

/* How many tries are placed between the two that the doubling ended on. */
#define CLOSING_TRIES 4

/* ---- the search ------------------------------------------------------------ */

static uint64_t apart(uint64_t a, uint64_t b)
{
    return a > b ? a - b : b - a;
}

/* One derivation, and how long the clock says it took. A clock that went
 * backwards is read as one that stood still. */
static int tried(const piclock_calibrate_ask *ask, uint32_t memory_kib, uint64_t *took, uint32_t *tries)
{
    piclock_cost cost;
    uint64_t before, after;
    int code;

    cost.memory_kib = memory_kib;
    cost.passes     = ask->passes;
    cost.lanes      = ask->lanes;
    before = ask->now(ask->ctx);
    code   = ask->derive(ask->ctx, &cost);
    after  = ask->now(ask->ctx);
    (*tries)++;
    *took = after > before ? after - before : 0;
    return code;
}

int piclock_calibrate(const piclock_calibrate_ask *ask, piclock_calibrated *out)
{
    piclock_cost least;
    uint64_t target, under_took = 0, over_took = 0, best_took = 0, took = 0;
    uint32_t floor_kib, ceiling, under, over = 0, best, memory, tries = 0;
    int code, why = 0, round;

    if (!ask || !out || !ask->limits || !ask->derive || !ask->now)
        return PICLOCK_E_ARGUMENT;
    if (ask->milliseconds < PICLOCK_CALIBRATE_MS_MIN || ask->milliseconds > PICLOCK_CALIBRATE_MS_MAX)
        return PICLOCK_E_ARGUMENT;

    /* The least and the most that may be tried, each a whole number of MiB. */
    floor_kib = ask->limits->memory_min;
    if (ask->lanes <= UINT32_C(0xFFFFFFFF) / 8 && floor_kib < 8 * ask->lanes)
        floor_kib = 8 * ask->lanes;
    if (floor_kib > UINT32_C(0xFFFFFFFF) - (MIB - 1))
        return PICLOCK_E_COST;
    floor_kib = (floor_kib + MIB - 1) / MIB * MIB;
    ceiling   = ask->limits->memory_max;
    if (ask->most_kib && ask->most_kib < ceiling)
        ceiling = ask->most_kib;
    ceiling = ceiling / MIB * MIB;
    least.memory_kib = floor_kib;
    least.passes     = ask->passes;
    least.lanes      = ask->lanes;
    if (ceiling < floor_kib || !piclock_cost_fits(&least, ask->limits))
        return PICLOCK_E_COST;

    target = (uint64_t)ask->milliseconds * UINT64_C(1000000);
    code   = tried(ask, floor_kib, &took, &tries);
    if (code != PICLOCK_OK)
        return code;
    under      = floor_kib;
    under_took = took;
    best       = floor_kib;
    best_took  = took;
    if (took >= target)
        why = PICLOCK_CALIBRATED_LEAST;

    /* Doubled, until a derivation takes the time asked or longer. */
    while (!why && !over && under < ceiling) {
        memory = under > ceiling / 2 ? ceiling : under * 2;
        code   = tried(ask, memory, &took, &tries);
        if (code == PICLOCK_E_MEMORY) {
            why = PICLOCK_CALIBRATED_MEMORY;
        } else if (code != PICLOCK_OK) {
            return code;
        } else if (took >= target) {
            over      = memory;
            over_took = took;
        } else {
            under      = memory;
            under_took = took;
        }
    }

    if (!why)
        why = over ? PICLOCK_CALIBRATED_REACHED : PICLOCK_CALIBRATED_MOST;
    if (why == PICLOCK_CALIBRATED_MOST || why == PICLOCK_CALIBRATED_MEMORY) {
        /* The most that was had, which took less than the time asked. */
        best      = under;
        best_took = under_took;
    } else if (why == PICLOCK_CALIBRATED_REACHED) {
        if (apart(over_took, target) < apart(under_took, target)) {
            best      = over;
            best_took = over_took;
        } else {
            best      = under;
            best_took = under_took;
        }
        /* Closing in. under took less than the time asked and over took it
         * or more, so the two times are apart and the line between them has
         * a slope. A try is nearer than a twentieth of the time asked, or
         * the two are a MiB apart, or the tries are spent. */
        for (round = 0; round < CLOSING_TRIES && over - under > MIB && apart(best_took, target) * 20 > target; round++) {
            memory = under + (uint32_t)((uint64_t)(over - under) * (target - under_took) / (over_took - under_took));
            memory = memory / MIB * MIB;
            if (memory <= under)
                memory = under + MIB;
            if (memory >= over)
                memory = over - MIB;
            code = tried(ask, memory, &took, &tries);
            if (code == PICLOCK_E_MEMORY) {
                /* What was had a moment ago is not to be had now. The
                 * nearest so far stands. */
                round = CLOSING_TRIES;
            } else if (code != PICLOCK_OK) {
                return code;
            } else {
                if (took >= target) {
                    over      = memory;
                    over_took = took;
                } else {
                    under      = memory;
                    under_took = took;
                }
                if (apart(took, target) < apart(best_took, target)) {
                    best      = memory;
                    best_took = took;
                }
            }
        }
    }

    out->cost.memory_kib = best;
    out->cost.passes     = ask->passes;
    out->cost.lanes      = ask->lanes;
    out->nanoseconds     = best_took;
    out->tries           = tries;
    out->why             = why;
    return PICLOCK_OK;
}

/* ---- this machine's clock --------------------------------------------------- */

#if defined(_WIN32)

#define CLOCK_HERE 1

/* The seconds and what is left of one apart, so that the count of ticks
 * times a thousand million does not run out of its 64 bits. */
static uint64_t clock_here(void *ctx)
{
    LARGE_INTEGER ticks, rate;

    (void)ctx;
    if (!QueryPerformanceFrequency(&rate) || !QueryPerformanceCounter(&ticks) || rate.QuadPart <= 0)
        return 0;
    return (uint64_t)(ticks.QuadPart / rate.QuadPart) * UINT64_C(1000000000)
         + (uint64_t)(ticks.QuadPart % rate.QuadPart) * UINT64_C(1000000000) / (uint64_t)rate.QuadPart;
}

#elif defined(PICLOCK_HAVE_CLOCK_MONOTONIC)

#define CLOCK_HERE 1

static uint64_t clock_here(void *ctx)
{
    struct timespec t;

    (void)ctx;
    if (clock_gettime(CLOCK_MONOTONIC, &t) != 0)
        return 0;
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_nsec;
}

#elif defined(PICLOCK_HAVE_GETTIMEOFDAY)

#define CLOCK_HERE 1

/* The time of day can be set back while a derivation runs. The search reads
 * that as a clock that stood still, and one try is then wrong. */
static uint64_t clock_here(void *ctx)
{
    struct timeval t;

    (void)ctx;
    if (gettimeofday(&t, NULL) != 0)
        return 0;
    return (uint64_t)t.tv_sec * UINT64_C(1000000000) + (uint64_t)t.tv_usec * UINT64_C(1000);
}

#endif

int piclock_calibrate_supported(void)
{
#ifdef CLOCK_HERE
    return 1;
#else
    return 0;
#endif
}

/* ---- this machine's derivation ---------------------------------------------- */

#ifdef CLOCK_HERE

/* A derivation of the size a real one is: sixty bytes of clicks, a salt, the
 * hash of a picture and a purpose. What is derived is thrown away, and none
 * of what goes in is anyone's secret. */
static int derive_here(void *ctx, const piclock_cost *cost)
{
    piclock_argon2_in in;
    uint8_t password[60], salt[16], secret[64], tag[32];

    (void)ctx;
    memset(password, 'c', sizeof password);
    memset(salt, 's', sizeof salt);
    memset(secret, 'h', sizeof secret);
    memset(&in, 0, sizeof in);
    in.memory_kib   = cost->memory_kib;
    in.passes       = cost->passes;
    in.lanes        = cost->lanes;
    in.password     = password;
    in.password_len = sizeof password;
    in.salt         = salt;
    in.salt_len     = sizeof salt;
    in.secret       = secret;
    in.secret_len   = sizeof secret;
    in.data         = (const uint8_t *)"piclock calibrate";
    in.data_len     = 17;
    return piclock_argon2id(&in, tag, sizeof tag);
}

#endif

int piclock_calibrate_here(uint32_t milliseconds, uint32_t passes, uint32_t lanes, uint32_t most_kib,
                           const piclock_limits *limits, piclock_calibrated *out)
{
#ifdef CLOCK_HERE
    piclock_calibrate_ask ask;

    memset(&ask, 0, sizeof ask);
    ask.milliseconds = milliseconds;
    ask.passes       = passes;
    ask.lanes        = lanes;
    ask.most_kib     = most_kib;
    ask.limits       = limits;
    ask.derive       = derive_here;
    ask.now          = clock_here;
    return piclock_calibrate(&ask, out);
#else
    (void)milliseconds;
    (void)passes;
    (void)lanes;
    (void)most_kib;
    (void)limits;
    (void)out;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
#endif
}

int piclock_cost_takes(const piclock_cost *cost, uint64_t *nanoseconds)
{
#ifdef CLOCK_HERE
    uint64_t before, after;
    int code;

    if (!cost || !nanoseconds)
        return PICLOCK_E_ARGUMENT;
    before = clock_here(NULL);
    code   = derive_here(NULL, cost);
    after  = clock_here(NULL);
    if (code == PICLOCK_OK)
        *nanoseconds = after > before ? after - before : 0;
    return code;
#else
    (void)cost;
    (void)nanoseconds;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
#endif
}

/* ---- how much memory is free ------------------------------------------------- */

uint64_t piclock_memory_free_kib(void)
{
#if defined(_WIN32)
    MEMORYSTATUSEX memory;

    memory.dwLength = sizeof memory;
    return GlobalMemoryStatusEx(&memory) ? (uint64_t)(memory.ullAvailPhys / 1024) : 0;
#elif defined(PICLOCK_HAVE_MACH_VM)
    /* What is free and what is held only because nothing has asked for it
     * since. */
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_size_t page = 0;
    mach_port_t host = mach_host_self();

    if (host_page_size(host, &page) != KERN_SUCCESS
        || host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS)
        return 0;
    return ((uint64_t)vm.free_count + (uint64_t)vm.inactive_count) * (uint64_t)page / 1024;
#else
    /* Linux says in a file what it could give without pushing anything out,
     * and where that file is not there the file is not read. */
    unsigned long long said = 0;
    char line[160];
    FILE *file = fopen("/proc/meminfo", "r");

    if (file) {
        while (!said && fgets(line, sizeof line, file))
            if (sscanf(line, "MemAvailable: %llu kB", &said) != 1)
                said = 0;
        fclose(file);
    }
    if (said)
        return (uint64_t)said;
#if defined(PICLOCK_HAVE_AVPHYS_PAGES)
    {
        long pages = sysconf(_SC_AVPHYS_PAGES), size = sysconf(_SC_PAGESIZE);

        if (pages > 0 && size > 0)
            return (uint64_t)pages * (uint64_t)size / 1024;
    }
#endif
#if defined(PICLOCK_HAVE_PHYS_PAGES)
    /* No figure for what is free. Half of what the machine has stands in
     * for it. */
    {
        long pages = sysconf(_SC_PHYS_PAGES), size = sysconf(_SC_PAGESIZE);

        if (pages > 0 && size > 0)
            return (uint64_t)pages * (uint64_t)size / 1024 / 2;
    }
#endif
    return 0;
#endif
}
