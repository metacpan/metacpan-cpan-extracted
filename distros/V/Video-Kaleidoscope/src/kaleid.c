#include "kaleid/kaleid.h"

#include <stdlib.h>

static const char *const messages[KALEID_E_COUNT] = {
    "ok",
    "invalid argument",
    "no memory",
    "these mirrors cannot be drawn at this size",
    "Video::Frames refused"
};

const char *kaleid_error_message(int code)
{
    if (code < 0 || code >= KALEID_E_COUNT)
        return "unknown error";
    return messages[code];
}

static kaleid_allocator current = { malloc, free };

void kaleid_set_allocator(const kaleid_allocator *allocator)
{
    if (allocator) {
        current = *allocator;
    } else {
        current.take = malloc;
        current.give = free;
    }
}

void *kaleid_take(size_t size)
{
    return current.take(size);
}

void kaleid_give(void *held)
{
    if (held)
        current.give(held);
}
