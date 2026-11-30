#include "piclock/piclock.h"
#include "piclock/wipe.h"

#include <stdlib.h>

/* The engine reads and writes formats whose letters are ASCII, and spells
 * them in its source as letters. Where a letter is some other number it
 * would misread every one of them and say nothing, so there it does not
 * build. */
typedef char piclock_letters_are_ascii[('A' == 0x41 && 'a' == 0x61 && '0' == 0x30
                                        && '$' == 0x24 && ' ' == 0x20) ? 1 : -1];

static const char *const messages[PICLOCK_E_COUNT] = {
    "ok",
    "invalid argument",
    "out of memory",
    "the system gave no random bytes",
    "memory could not be locked",
    "authentication failed",
    "damaged data",
    "the size of the image could not be read",
    "the file could not be read",
    "a picture takes 4 to 16 clicks",
    "a click is outside the image",
    "at least three clicks must be in different places",
    "not made by Picture::Lock",
    "a passphrase is expected and none was given, or one was given and none is expected",
    "cannot unlock",
    "clicks as text are x,y pairs with one space between them",
    "made by a later version of Picture::Lock",
    "asks for more memory, passes or lanes than is allowed here",
    "not the number of clicks this takes",
    "not a tree this version wrote",
    "the directory holds what cannot be kept",
    "a file changed while it was being read",
    "two names in it are one name on this disk",
    "not a stream this version wrote",
    "what would be made is there already",
    "what was written did not read back as what was sealed",
    "a rekey that did not finish was undone, and this one was not made",
    "the header kept beside the file is not a header of this file",
    "it does not hold what was asked for: a directory, one file, or bytes",
    "not the pictures this takes: how many there are, or whether it has its own inside",
    "a picture is too large to go inside, or the pictures inside are not what the file says they are",
    "with its pictures inside and no passphrase a file takes at least 8 clicks",
    "a name in it is one this system cannot hold",
    "a link in it cannot be made here"
};

const char *piclock_error_message(int code)
{
    if (code < 0 || code >= PICLOCK_E_COUNT)
        return "unknown error";
    return messages[code];
}

static piclock_allocator current = { malloc, realloc, free };

void piclock_set_allocator(const piclock_allocator *allocator)
{
    if (allocator) {
        current = *allocator;
    } else {
        current.malloc  = malloc;
        current.realloc = realloc;
        current.free    = free;
    }
}

void *piclock_malloc(size_t size)
{
    return current.malloc(size);
}

void *piclock_realloc(void *ptr, size_t size)
{
    return current.realloc(ptr, size);
}

void piclock_free(void *ptr)
{
    if (ptr)
        current.free(ptr);
}

/* The stack below whoever calls this, wiped: see wipe.h. The memory is this
 * function's own and is written through a pointer the compiler is told
 * nothing about, so it is neither left out nor made smaller. */
PICLOCK_NOINLINE void piclock_wipe_stack(void)
{
    volatile uint8_t dead[PICLOCK_STACK_DEAD];

    piclock_wipe((void *)dead, sizeof dead);
}
