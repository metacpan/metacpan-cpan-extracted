/* wipe.h - a wipe the compiler cannot remove, a compare that does not leak
 * where two buffers differ, and pinning key memory out of swap. */
#ifndef SYMPRIM_WIPE_H
#define SYMPRIM_WIPE_H

#include <stddef.h>

void symprim_wipe(void *buf, size_t len);

/* 1 when the two are equal over len bytes, else 0. Reads all of both. */
int symprim_equal(const void *a, const void *b, size_t len);

/* SYMPRIM_OK or SYMPRIM_E_NOLOCK. Best effort: a caller carries on without
 * the lock and reports it. Unlocking does not wipe. */
int symprim_lock_memory(void *buf, size_t len);
int symprim_unlock_memory(void *buf, size_t len);

#endif
