#include "symprim/symprim.h"

#include <stdlib.h>

static const char *const messages[SYMPRIM_E_COUNT] = {
    "ok",
    "invalid argument",
    "out of memory",
    "the system gave no random bytes",
    "memory could not be locked",
    "authentication failed"
};

const char *symprim_error_message(int code)
{
    if (code < 0 || code >= SYMPRIM_E_COUNT)
        return "unknown error";
    return messages[code];
}

static symprim_allocator current = { malloc, realloc, free };

void symprim_set_allocator(const symprim_allocator *allocator)
{
    if (allocator) {
        current = *allocator;
    } else {
        current.malloc  = malloc;
        current.realloc = realloc;
        current.free    = free;
    }
}

void *symprim_malloc(size_t size)
{
    return current.malloc(size);
}

void *symprim_realloc(void *ptr, size_t size)
{
    return current.realloc(ptr, size);
}

void symprim_free(void *ptr)
{
    if (ptr)
        current.free(ptr);
}
