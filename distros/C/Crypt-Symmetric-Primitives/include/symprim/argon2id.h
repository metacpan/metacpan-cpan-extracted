/* argon2id.h - Argon2id version 1.3 as RFC 9106. No other type or version. */
#ifndef SYMPRIM_ARGON2ID_H
#define SYMPRIM_ARGON2ID_H

#include <stddef.h>
#include <stdint.h>

#define SYMPRIM_ARGON2_SALT_MIN  8
#define SYMPRIM_ARGON2_TAG_MIN   4
#define SYMPRIM_ARGON2_LANES_MAX 0xFFFFFF

typedef struct {
    uint32_t memory_kib;
    uint32_t passes;
    uint32_t lanes;
    const uint8_t *password; size_t password_len;
    const uint8_t *salt;     size_t salt_len;
    const uint8_t *secret;   size_t secret_len;
    const uint8_t *data;     size_t data_len;
} symprim_argon2_in;

/* SYMPRIM_E_ARGUMENT for a cost or a length the RFC does not allow.
 * SYMPRIM_E_MEMORY when the memory cannot be had, which a lower memory_kib
 * cures. Lanes are computed in turn: the tag is the one a threaded run gives.
 *
 * The costs are trusted. A cost read from a file is an instruction to
 * allocate, and it is the caller who bounds it. */
int symprim_argon2id(const symprim_argon2_in *in, uint8_t *tag, size_t tag_len);

#endif
