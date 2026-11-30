/* wipe.h - a wipe the compiler cannot remove, a compare that does not leak
 * where two buffers differ, and pinning key memory out of swap. They are
 * those of Crypt::Symmetric::Primitives: these are the engine's names for
 * four members of its table, and each does nothing but call it. See
 * primitives.h. */
#ifndef PICLOCK_WIPE_H
#define PICLOCK_WIPE_H

#include <stddef.h>

#include "piclock/primitives.h"

static inline void piclock_wipe(void *buf, size_t len)
{
    (piclock_primitives->wipe)(buf, len);
}

/* 1 when the two are equal over len bytes, else 0. Reads all of both. */
static inline int piclock_equal(const void *a, const void *b, size_t len)
{
    return (piclock_primitives->equal)(a, b, len);
}

/* PICLOCK_OK or PICLOCK_E_NOLOCK. Best effort: a caller carries on without
 * the lock and reports it. Unlocking does not wipe. */
static inline int piclock_lock_memory(void *buf, size_t len)
{
    return (piclock_primitives->lock_memory)(buf, len);
}

static inline int piclock_unlock_memory(void *buf, size_t len)
{
    return (piclock_primitives->unlock_memory)(buf, len);
}

/* THE STACK. A function wipes every array it kept a secret in. It cannot
 * wipe what the compiler did with the secret on its own account: a click's
 * corner held in a register, and saved to the stack on the way into another
 * function, stays there when everything has returned. So every function of
 * the engine that works with a click or a key is in two parts. The part
 * with the name others call does no work: it calls the part that does, which
 * is never made part of it, and then calls this, which wipes the stack below
 * it for as far down as the engine ever reaches. What the work left there is
 * gone before the caller has the answer.
 *
 * PICLOCK_STACK_DEAD is how far down that is, and a build may set another.
 * tools/stack-scan measures how much stack the work of each such call uses,
 * and searches what each leaves, and xt/stack-scan.t holds both to this
 * number: the deepest of them, where it was measured, is 18 KiB.
 *
 * It is the most a C program can do and it is not a proof. A compiler that
 * is told nothing about inlining may still put the two parts together, and
 * a secret may still sit in a register when the function returns. */
#ifndef PICLOCK_STACK_DEAD
#define PICLOCK_STACK_DEAD 32768
#endif

#if defined(__GNUC__) || defined(__clang__)
#define PICLOCK_NOINLINE __attribute__((noinline))
#elif defined(_MSC_VER)
#define PICLOCK_NOINLINE __declspec(noinline)
#else
#define PICLOCK_NOINLINE
#endif

void piclock_wipe_stack(void);

#endif
