/* random.h - bytes from the operating system. They are asked of
 * Crypt::Symmetric::Primitives, which takes them from the system and has no
 * weaker source. What is this engine's own is the seam its tests need. */
#ifndef PICLOCK_RANDOM_H
#define PICLOCK_RANDOM_H

#include <stddef.h>
#include <stdint.h>

/* Fills buf or returns PICLOCK_E_RANDOM. There is no fallback to a weaker
 * source: a failure is the caller's to report. A length of 0 succeeds. */
int piclock_random(void *buf, size_t len);

/* A number from 0 to bound - 1, each as likely as another, from four bytes
 * of the source read low byte first, or from the next four when those would
 * make it uneven. PICLOCK_E_ARGUMENT for a bound of 0. */
int piclock_random_below(uint32_t bound, uint32_t *out);

/* Replace the source, for tests only: to pin a salt or to fail on demand.
 * NULL restores the system's. It is this engine's draws alone that are
 * replaced: nothing here reaches into Crypt::Symmetric::Primitives. */
typedef int (*piclock_random_fn)(void *buf, size_t len);
void piclock_set_random(piclock_random_fn fn);

#endif
