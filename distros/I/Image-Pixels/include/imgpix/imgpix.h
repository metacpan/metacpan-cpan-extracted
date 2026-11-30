/* imgpix.h - errors and allocation, the two things every engine file shares.
 *
 * The engine never includes perl.h. It takes buffers and lengths, returns one
 * of the codes below and prints nothing. The binding turns a code into words
 * with imgpix_error_message. */
#ifndef IMGPIX_H
#define IMGPIX_H

#include <stddef.h>

typedef enum {
    IMGPIX_OK = 0,
    IMGPIX_E_ARGUMENT,  /* a NULL where bytes or a structure are needed */
    IMGPIX_E_MEMORY,    /* more pixels than were allowed, or no memory for them */
    IMGPIX_E_IMAGE,     /* not a picture of a kind read here, or not a whole one */
    IMGPIX_E_FILE,      /* the file could not be read */
    IMGPIX_E_WRITE,     /* the file could not be written */
    IMGPIX_E_COUNT
} imgpix_error;

/* Never NULL: a code outside the enum gets a message of its own. */
const char *imgpix_error_message(int code);

/* Every engine allocation goes through these three. They start as the C
 * library's. A test swaps them to fail the Nth call. The table is one per
 * process and is not guarded: set it before any other thread runs. */
typedef struct {
    void *(*malloc)(size_t size);
    void *(*realloc)(void *ptr, size_t size);
    void  (*free)(void *ptr);
} imgpix_allocator;

/* NULL restores the C library's. */
void  imgpix_set_allocator(const imgpix_allocator *allocator);
void *imgpix_malloc(size_t size);
void *imgpix_realloc(void *ptr, size_t size);
void  imgpix_free(void *ptr);

#endif
