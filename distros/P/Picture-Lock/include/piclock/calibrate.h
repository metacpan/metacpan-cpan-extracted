/* calibrate.h - what a cost takes on this machine, and a cost that takes a
 * time asked for.
 *
 * A cost is the one thing about a locked file that the machine has a say in.
 * Too low, and the clicks are tried by the million. Too high for the machine
 * that has to open the file, and the file does not open there. So the engine
 * can try a machine: it runs derivations at rising memory until one takes
 * about the time asked.
 *
 * IT SUGGESTS. Nothing here is called by a lock. A file locked at a cost
 * fitted to one machine asks the same of every machine that opens it, and
 * the default is a fixed number for that reason. */
#ifndef PICLOCK_CALIBRATE_H
#define PICLOCK_CALIBRATE_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/keys.h"

/* The time one derivation is asked to take, in milliseconds. */
#define PICLOCK_CALIBRATE_MS_MIN UINT32_C(10)
#define PICLOCK_CALIBRATE_MS_MAX UINT32_C(60000)

/* The most memory that is tried where the system does not say how much it
 * has free, in KiB. */
#define PICLOCK_CALIBRATE_BLIND_KIB UINT32_C(1048576)

/* Why the search stopped where it did. */
enum {
    PICLOCK_CALIBRATED_REACHED = 1, /* a derivation takes about the time asked */
    PICLOCK_CALIBRATED_MOST,        /* the most it may ask takes less than that */
    PICLOCK_CALIBRATED_MEMORY,      /* the machine gave no more memory */
    PICLOCK_CALIBRATED_LEAST        /* the least the limits allow takes longer */
};

/* One derivation at a cost: PICLOCK_OK, PICLOCK_E_MEMORY where the memory
 * cannot be had, or any other code, which ends the search. */
typedef int (*piclock_calibrate_derive)(void *ctx, const piclock_cost *cost);

/* What time it is, in nanoseconds from any moment, and never less than it
 * said the last time. */
typedef uint64_t (*piclock_calibrate_clock)(void *ctx);

/* What is asked. passes and lanes are those the file will have, and are held
 * to the limits. most_kib is the most memory that may be tried, and 0 for
 * the limits' own most. The search takes its derivation and its clock from
 * here, so that it can be held to a clock that is scripted. */
typedef struct {
    uint32_t milliseconds;
    uint32_t passes, lanes;
    uint32_t most_kib;
    const piclock_limits *limits;
    piclock_calibrate_derive derive;
    piclock_calibrate_clock  now;
    void *ctx;
} piclock_calibrate_ask;

/* What is suggested: a cost, what its derivation took, how many derivations
 * were run, and why the search stopped. */
typedef struct {
    piclock_cost cost;
    uint64_t nanoseconds;
    uint32_t tries;
    int why;
} piclock_calibrated;

/* The search. Memory is a whole number of MiB throughout, since that is how
 * it is asked for on a command line. From the least the limits allow it is
 * doubled until a derivation takes the time asked or longer. Then a few
 * tries are placed between the last that was under and the first that was
 * over, each where a straight line through the two says the time lies, and
 * the answer is the try nearest the time asked. About five times the time
 * asked, in all.
 *
 * PICLOCK_E_ARGUMENT for a NULL or a time outside the two above.
 * PICLOCK_E_COST for passes or lanes outside the limits, or a most under
 * the least the limits allow: no derivation is run. PICLOCK_E_MEMORY when
 * even the least cannot be had. Whatever else derive answers is passed on.
 * Nothing is written to out unless it answers PICLOCK_OK. */
int piclock_calibrate(const piclock_calibrate_ask *ask, piclock_calibrated *out);

/* 1 where this build has a clock fine enough to time a derivation. */
int piclock_calibrate_supported(void);

/* The search with this machine's clock and the engine's own derivation, on
 * memory that no try before it has touched where the system hands back what
 * is freed. PICLOCK_E_FILE with errno ENOSYS where there is no such clock. */
int piclock_calibrate_here(uint32_t milliseconds, uint32_t passes, uint32_t lanes, uint32_t most_kib,
                           const piclock_limits *limits, piclock_calibrated *out);

/* One derivation at a cost, timed the same way. The cost is the caller's to
 * have held to its limits. */
int piclock_cost_takes(const piclock_cost *cost, uint64_t *nanoseconds);

/* How much memory the system says it could give at once, in KiB, asked the
 * way that system answers, and 0 where it cannot be learned. It is a guess
 * of the system's own. Half of it is a margin and not a measurement. */
uint64_t piclock_memory_free_kib(void);

#endif
