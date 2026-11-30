/* random.h - bytes from the operating system. */
#ifndef SYMPRIM_RANDOM_H
#define SYMPRIM_RANDOM_H

#include <stddef.h>
#include <stdint.h>

/* Fills buf or returns SYMPRIM_E_RANDOM. There is no fallback to a weaker
 * source: a failure is the caller's to report. A length of 0 succeeds. */
int symprim_random(void *buf, size_t len);

/* Replace the source, for tests only: to pin a salt or to fail on demand.
 * NULL restores the system's. */
typedef int (*symprim_random_fn)(void *buf, size_t len);
void symprim_set_random(symprim_random_fn fn);

/* Which source the build chose: "getrandom", "getentropy", "arc4random_buf",
 * "/dev/urandom" or "BCryptGenRandom". */
const char *symprim_random_source(void);

#endif
