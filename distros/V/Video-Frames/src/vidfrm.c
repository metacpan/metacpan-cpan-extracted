#include "vidfrm/vidfrm.h"

#include <stdlib.h>

/* The engine writes names of four letters into a file, and spells them in
 * its source as letters. Where a letter is some other number every one of
 * them would be wrong and nothing would say so. There it does not build. */
typedef char vidfrm_letters_are_ascii[('A' == 0x41 && 'a' == 0x61 && '0' == 0x30
                                       && ' ' == 0x20) ? 1 : -1];

/* A byte is eight bits here, and an int holds 32. */
typedef char vidfrm_an_int_holds_32_bits[(sizeof(int) >= 4 && (uint8_t)256 == 0) ? 1 : -1];

static const char *const messages[VIDFRM_E_COUNT] = {
    "ok",
    "invalid argument",
    "no memory, or no room left",
    "not a video of a kind read here, or not a whole one",
    "the file could not be read",
    "the file could not be written",
    "nothing here to show a frame on"
};

const char *vidfrm_error_message(int code)
{
    if (code < 0 || code >= VIDFRM_E_COUNT)
        return "unknown error";
    return messages[code];
}

static vidfrm_allocator current = { malloc, realloc, free };

void vidfrm_set_allocator(const vidfrm_allocator *allocator)
{
    if (allocator) {
        current = *allocator;
    } else {
        current.take = malloc;
        current.more = realloc;
        current.give = free;
    }
}

void *vidfrm_take(size_t size)
{
    return current.take(size);
}

void *vidfrm_more(void *held, size_t size)
{
    return current.more(held, size);
}

void vidfrm_give(void *held)
{
    if (held)
        current.give(held);
}
