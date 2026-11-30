/* piclock.h - errors and allocation, the two things every engine file shares.
 *
 * The engine never includes perl.h. It takes buffers and lengths, returns one
 * of the codes below and prints nothing. The binding turns a code into a
 * croak with piclock_error_message. */
#ifndef PICLOCK_H
#define PICLOCK_H

#include <stddef.h>

typedef enum {
    PICLOCK_OK = 0,
    PICLOCK_E_ARGUMENT,
    PICLOCK_E_MEMORY,
    PICLOCK_E_RANDOM,
    PICLOCK_E_NOLOCK,
    PICLOCK_E_AUTH,
    PICLOCK_E_DAMAGED,
    PICLOCK_E_IMAGE,
    PICLOCK_E_FILE,
    PICLOCK_E_CLICK_COUNT,
    PICLOCK_E_CLICK_OUTSIDE,
    PICLOCK_E_CLICK_PLACES,
    PICLOCK_E_FORMAT,
    PICLOCK_E_PASSPHRASE,
    PICLOCK_E_UNLOCK,
    PICLOCK_E_CLICK_TEXT,
    PICLOCK_E_VERSION,
    PICLOCK_E_COST,
    PICLOCK_E_CLICK_NUMBER,
    PICLOCK_E_ARCHIVE,
    PICLOCK_E_TREE,
    PICLOCK_E_CHANGED,
    PICLOCK_E_COLLISION,
    PICLOCK_E_STREAM,
    PICLOCK_E_EXISTS,
    PICLOCK_E_VERIFY,
    PICLOCK_E_RESTORED,
    PICLOCK_E_BACKUP,
    PICLOCK_E_HOLDS,
    PICLOCK_E_PICTURES,
    PICLOCK_E_INSIDE,
    PICLOCK_E_CLICKS_INSIDE,
    PICLOCK_E_NAME,
    PICLOCK_E_LINK,
    PICLOCK_E_COUNT
} piclock_error;

/* Never NULL: a code outside the enum gets a message of its own. */
const char *piclock_error_message(int code);

/* Every engine allocation goes through these three. They start as the C
 * library's. A test swaps them to fail the Nth call. The table is one per
 * process and is not guarded: set it before any other thread runs. */
typedef struct {
    void *(*malloc)(size_t size);
    void *(*realloc)(void *ptr, size_t size);
    void  (*free)(void *ptr);
} piclock_allocator;

/* NULL restores the C library's. */
void  piclock_set_allocator(const piclock_allocator *allocator);
void *piclock_malloc(size_t size);
void *piclock_realloc(void *ptr, size_t size);
void  piclock_free(void *ptr);

#endif
