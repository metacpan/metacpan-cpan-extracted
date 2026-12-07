/* vidfrm.h - answers and allocation, the two things every engine file shares.
 *
 * The engine never includes perl.h. It takes bytes and numbers, answers one
 * of the numbers below and prints nothing but a frame on a terminal. The
 * binding turns an answer into words with vidfrm_error_message.
 *
 * Nothing in the engine is a floating point number, and nothing in it is
 * arithmetic that C leaves open: no shift of a negative number and no
 * signed overflow. */
#ifndef VIDFRM_H
#define VIDFRM_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    VIDFRM_OK = 0,
    VIDFRM_E_ARGUMENT,  /* a NULL, or a number outside what it may be */
    VIDFRM_E_MEMORY,    /* no memory, or no room left where bytes were put */
    VIDFRM_E_VIDEO,     /* not a video of a kind read here, or not a whole one */
    VIDFRM_E_FILE,      /* the file could not be read */
    VIDFRM_E_WRITE,     /* the file could not be written */
    VIDFRM_E_TERMINAL,  /* nothing here to show a frame on */
    VIDFRM_E_COUNT
} vidfrm_error;

/* Never NULL: a number that is no answer has words of its own. */
const char *vidfrm_error_message(int code);

/* Every allocation of the engine goes through these three. They start as
 * the C library's. A test puts its own in their place to fail the Nth
 * asking. One table a process, not guarded: set it before a second thread
 * runs. */
typedef struct {
    void *(*take)(size_t size);
    void *(*more)(void *held, size_t size);
    void  (*give)(void *held);
} vidfrm_allocator;

/* NULL puts the C library's back. */
void  vidfrm_set_allocator(const vidfrm_allocator *allocator);
void *vidfrm_take(size_t size);
void *vidfrm_more(void *held, size_t size);
void  vidfrm_give(void *held);

/* x divided by 2 to the n, rounded down, for any x. C leaves the shift of
 * a negative number to the compiler. This is the same number everywhere. */
static inline int32_t vidfrm_down(int32_t x, unsigned n)
{
    return x >= 0 ? x >> n : ~(~x >> n);
}

/* x held between least and most. */
static inline int32_t vidfrm_held(int32_t x, int32_t least, int32_t most)
{
    return x < least ? least : x > most ? most : x;
}

/* x as a sample, 0 to 255. */
static inline uint8_t vidfrm_sample(int32_t x)
{
    return (uint8_t)(x < 0 ? 0 : x > 255 ? 255 : x);
}

#endif
