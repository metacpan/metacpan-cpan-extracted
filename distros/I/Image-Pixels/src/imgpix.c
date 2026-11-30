#include "imgpix/imgpix.h"

#include <stdlib.h>

/* The engine reads formats whose letters are ASCII, and spells them in its
 * source as letters. Where a letter is some other number it would misread
 * every one of them and say nothing, so there it does not build. */
typedef char imgpix_letters_are_ascii[('A' == 0x41 && 'a' == 0x61 && '0' == 0x30
                                       && ' ' == 0x20) ? 1 : -1];

static const char *const messages[IMGPIX_E_COUNT] = {
    "ok",
    "invalid argument",
    "more pixels than were allowed, or no memory for them",
    "not a picture of a kind read here, or not a whole one",
    "the file could not be read",
    "the file could not be written"
};

const char *imgpix_error_message(int code)
{
    if (code < 0 || code >= IMGPIX_E_COUNT)
        return "unknown error";
    return messages[code];
}

static imgpix_allocator current = { malloc, realloc, free };

void imgpix_set_allocator(const imgpix_allocator *allocator)
{
    if (allocator) {
        current = *allocator;
    } else {
        current.malloc  = malloc;
        current.realloc = realloc;
        current.free    = free;
    }
}

void *imgpix_malloc(size_t size)
{
    return current.malloc(size);
}

void *imgpix_realloc(void *ptr, size_t size)
{
    return current.realloc(ptr, size);
}

void imgpix_free(void *ptr)
{
    if (ptr)
        current.free(ptr);
}
