/* kaleid.h - answers and allocation, the two things every engine file shares.
 *
 * The engine never includes perl.h. It takes bytes and numbers and answers
 * one of the numbers below. Nothing in it is a floating point number, and
 * nothing in it is arithmetic that C leaves open: no shift of a negative
 * number and no signed overflow. */
#ifndef KALEID_H
#define KALEID_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    KALEID_OK = 0,
    KALEID_E_ARGUMENT,  /* a NULL, or a number outside what it may be */
    KALEID_E_MEMORY,    /* no memory */
    KALEID_E_FOLD,      /* these mirrors cannot be drawn at this size */
    KALEID_E_FRAMES,    /* Video::Frames refused, and its own answer is kept beside */
    KALEID_E_COUNT
} kaleid_error;

/* Never NULL: a number that is no answer has words of its own. */
const char *kaleid_error_message(int code);

/* Every allocation of the engine goes through these two. They start as the
 * C library's. A test puts its own in their place to fail the Nth asking.
 * One table a process, not guarded. NULL puts the C library's back. */
typedef struct {
    void *(*take)(size_t size);
    void  (*give)(void *held);
} kaleid_allocator;

void  kaleid_set_allocator(const kaleid_allocator *allocator);
void *kaleid_take(size_t size);
void  kaleid_give(void *held);

/* x divided by 2 to the n, rounded down, for any x. */
static inline int64_t kaleid_down(int64_t x, unsigned n)
{
    return x >= 0 ? x >> n : ~(~x >> n);
}

/* a divided by b, rounded down, for b over nought. */
static inline int64_t kaleid_floor(int64_t a, int64_t b)
{
    return a >= 0 ? a / b : -((-a + b - 1) / b);
}

#endif
