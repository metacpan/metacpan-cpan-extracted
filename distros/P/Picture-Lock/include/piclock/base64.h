/* base64.h - base64 with the URL-safe alphabet of RFC 4648 section 5 and no
 * padding, strict enough that every byte string has one spelling. */
#ifndef PICLOCK_BASE64_H
#define PICLOCK_BASE64_H

#include <stddef.h>
#include <stdint.h>

/* How many characters that many bytes take. */
size_t piclock_base64url_length(size_t bytes);

/* Writes piclock_base64url_length(len) characters and no terminator. */
void piclock_base64url_encode(const uint8_t *in, size_t len, char *out);

/* The bytes, when len is exactly the length out_len bytes take, every
 * character is of the alphabet and the bits of the last one that carry no
 * data are zero. Anything else is PICLOCK_E_FORMAT, and out may then have
 * been written in part. */
int piclock_base64url_decode(const char *in, size_t len, uint8_t *out, size_t out_len);

#endif
