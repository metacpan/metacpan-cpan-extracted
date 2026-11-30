/* argon2id.h - Argon2id version 1.3 as RFC 9106. No other type or version.
 * It is that of Crypt::Symmetric::Primitives: this is the engine's name for
 * the member of its table, and does nothing but call it. See primitives.h. */
#ifndef PICLOCK_ARGON2ID_H
#define PICLOCK_ARGON2ID_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/primitives.h"

#define PICLOCK_ARGON2_SALT_MIN  8
#define PICLOCK_ARGON2_TAG_MIN   4
#define PICLOCK_ARGON2_LANES_MAX 0xFFFFFF

/* memory_kib, passes and lanes, then the password, the salt, the secret and
 * the data, each a pointer and a length. */
typedef symprim_abi_argon2 piclock_argon2_in;

/* PICLOCK_E_ARGUMENT for a cost or a length the RFC does not allow.
 * PICLOCK_E_MEMORY when the memory cannot be had, which a lower memory_kib
 * cures. Lanes are computed in turn: the tag is the one a threaded run gives.
 *
 * The costs are trusted. A cost read from a file is an instruction to
 * allocate, and it is the caller who bounds it. */
static inline int piclock_argon2id(const piclock_argon2_in *in, uint8_t *tag, size_t tag_len)
{
    return (piclock_primitives->argon2id)(in, tag, tag_len);
}

#endif
