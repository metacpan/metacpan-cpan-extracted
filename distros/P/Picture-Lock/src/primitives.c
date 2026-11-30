#include "piclock/primitives.h"

#include "piclock/piclock.h"
#include "piclock/argon2id.h"
#include "piclock/blake2b.h"
#include "piclock/wipe.h"
#include "piclock/xchacha20poly1305.h"

/* The engine hands on whatever a member of the table answers, as its own
 * answer, and spells the lengths of a key, a nonce, a tag and a hash for
 * itself. So its first six answers and those lengths must be the table's.
 * Where this does not compile one of them has moved: the engine's are frozen
 * by its own table and the table's by symprim_abi.h, so it is the new number
 * that is wrong. */
typedef char piclock_numbers_are_the_primitives[(
       PICLOCK_OK               == SYMPRIM_ABI_OK
    && PICLOCK_E_ARGUMENT       == SYMPRIM_ABI_E_ARGUMENT
    && PICLOCK_E_MEMORY         == SYMPRIM_ABI_E_MEMORY
    && PICLOCK_E_RANDOM         == SYMPRIM_ABI_E_RANDOM
    && PICLOCK_E_NOLOCK         == SYMPRIM_ABI_E_NOLOCK
    && PICLOCK_E_AUTH           == SYMPRIM_ABI_E_AUTH
    && PICLOCK_BLAKE2B_MAX      == SYMPRIM_ABI_BLAKE2B_MAX
    && PICLOCK_BLAKE2B_KEY_MAX  == SYMPRIM_ABI_BLAKE2B_MAX
    && PICLOCK_BLAKE2B_SALT     == SYMPRIM_ABI_BLAKE2B_SALT_BYTES
    && PICLOCK_BLAKE2B_PERSONAL == SYMPRIM_ABI_BLAKE2B_PERSONAL_BYTES
    && PICLOCK_AEAD_KEY         == SYMPRIM_ABI_KEY_BYTES
    && PICLOCK_AEAD_NONCE       == SYMPRIM_ABI_NONCE_BYTES
    && PICLOCK_AEAD_TAG         == SYMPRIM_ABI_TAG_BYTES) ? 1 : -1];

const symprim_abi *piclock_primitives = NULL;

int piclock_set_primitives(const symprim_abi *table)
{
    if (!table || table->abi_version < SYMPRIM_ABI_VERSION || table->size < sizeof(symprim_abi))
        return PICLOCK_E_ARGUMENT;
    piclock_primitives = table;
    return PICLOCK_OK;
}
