/* symprim.h - errors and allocation, the two things every engine file shares.
 *
 * The engine never includes perl.h. It takes buffers and lengths, returns one
 * of the codes below and prints nothing. The binding turns a code into a
 * croak with symprim_error_message. */
#ifndef SYMPRIM_H
#define SYMPRIM_H

#include <stddef.h>

typedef enum {
    SYMPRIM_OK = 0,
    SYMPRIM_E_ARGUMENT,
    SYMPRIM_E_MEMORY,
    SYMPRIM_E_RANDOM,
    SYMPRIM_E_NOLOCK,
    SYMPRIM_E_AUTH,
    SYMPRIM_E_COUNT
} symprim_error;

/* Never NULL: a code outside the enum gets a message of its own. */
const char *symprim_error_message(int code);

/* Every engine allocation goes through these three. They start as the C
 * library's. A test swaps them to fail the Nth call. The table is one per
 * process and is not guarded: set it before any other thread runs. */
typedef struct {
    void *(*malloc)(size_t size);
    void *(*realloc)(void *ptr, size_t size);
    void  (*free)(void *ptr);
} symprim_allocator;

/* NULL restores the C library's. */
void  symprim_set_allocator(const symprim_allocator *allocator);
void *symprim_malloc(size_t size);
void *symprim_realloc(void *ptr, size_t size);
void  symprim_free(void *ptr);

#endif
