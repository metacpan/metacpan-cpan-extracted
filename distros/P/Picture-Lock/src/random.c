#include "piclock/piclock.h"
#include "piclock/primitives.h"
#include "piclock/random.h"

/* A test replaces the source to pin a salt or to fail on demand. NULL puts the
 * system's back. One per process, not guarded, as the allocator is. */
static piclock_random_fn replaced = NULL;

void piclock_set_random(piclock_random_fn fn)
{
    replaced = fn;
}

/* With no source put in its place, the system's bytes, which
 * Crypt::Symmetric::Primitives draws. */
int piclock_random(void *buf, size_t len)
{
    return replaced ? replaced(buf, len) : (piclock_primitives->random_bytes)(buf, len);
}

/* A plain remainder would favour the low numbers, so the few at the bottom
 * of the 32 bit range that make it uneven are thrown away and drawn again. A
 * source thrown away 64 times running is not a random source. */
int piclock_random_below(uint32_t bound, uint32_t *out)
{
    unsigned char raw[4];
    uint32_t uneven, value;
    int tries, code;

    if (!bound || !out)
        return PICLOCK_E_ARGUMENT;
    uneven = (uint32_t)(UINT64_C(0x100000000) % bound);
    for (tries = 0; tries < 64; tries++) {
        code = piclock_random(raw, sizeof raw);
        if (code != PICLOCK_OK)
            return code;
        value = (uint32_t)raw[0] | ((uint32_t)raw[1] << 8) | ((uint32_t)raw[2] << 16) | ((uint32_t)raw[3] << 24);
        if (value >= uneven) {
            *out = value % bound;
            return PICLOCK_OK;
        }
    }
    return PICLOCK_E_RANDOM;
}
