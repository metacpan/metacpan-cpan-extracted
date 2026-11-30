/* password.h - a picture and clicks where a text password would be.
 *
 * What is kept for a user is one printable line with no picture in it:
 *
 *   $piclock$v=1$m=65536,t=3,p=1,r=13,n=5$SALT$OFFSETS$TAG
 *
 * The cost, the radius and the number of clicks as decimal numbers, then
 * the 16 byte salt, the offsets (8 bytes a click) and the 32 byte tag, each
 * in URL-safe base64 with no padding. The tag is the unlock key of keys.h
 * made for a password, so the same picture and clicks give another key for
 * a locked file. Every value has one spelling and the string is
 * PICLOCK_PASSWORD_MAX characters at most, whatever the limits: 283 under
 * the limits a password has when none are given.
 *
 * Nothing but the tag guards the string, and nothing else needs to. The salt
 * and the cost go into Argon2. The radius and the number of clicks are in
 * the click bytes. The offsets go into Argon2's associated data, so there is
 * no character of the string that can be changed and leave it valid.
 *
 * The picture's size is not in it, and is in no key. */
#ifndef PICLOCK_PASSWORD_H
#define PICLOCK_PASSWORD_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/clicks.h"
#include "piclock/keys.h"

#define PICLOCK_PASSWORD_MAX 301

/* What a stored string says. */
typedef struct {
    piclock_cost cost;
    uint32_t radius;
    uint32_t count;
} piclock_password_info;

/* For a password: 1 MiB to 1 GiB, 1 to 16 passes, 1 to 4 lanes, 16 cells.
 * Narrower than a locked file's, since a login is run for anyone who asks.
 * A NULL limits argument below means these. */
const piclock_limits *piclock_password_limits(void);

/* For a password: 64 MiB, 3 passes, 1 lane. */
void piclock_password_cost(piclock_cost *cost);

/* A stored string from its parts, with nothing drawn. stored has room for
 * PICLOCK_PASSWORD_MAX + 1 characters and is ended with a zero byte that
 * *len does not count. width and height are the picture's own: they hold the
 * clicks to the picture and the radius to its size, and are not kept.
 * Refuses, in this order:
 *   PICLOCK_E_ARGUMENT   a NULL, limits that cannot be acted on, a cost
 *                        outside the limits, a radius a string may not hold
 *                        (keys.h), a side not from 1 to PICLOCK_SIDE_MAX, or
 *                        fewer cells along the longer side than the limits
 *                        ask
 *   then what enrolment refuses, with its errors (clicks.h)
 *   PICLOCK_E_MEMORY     Argon2 could not get its memory
 * Nothing is written when it refuses. */
int piclock_password_build(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                           const piclock_click *clicks, size_t count,
                           uint32_t radius, uint32_t width, uint32_t height,
                           const piclock_cost *cost, const piclock_limits *limits,
                           const uint8_t salt[PICLOCK_SALT_BYTES],
                           char *stored, size_t *len);

/* The same with the salt drawn from the random source, after everything
 * that can be refused without it. PICLOCK_E_RANDOM when the source fails. */
int piclock_password_generate(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                              const piclock_click *clicks, size_t count,
                              uint32_t radius, uint32_t width, uint32_t height,
                              const piclock_cost *cost, const piclock_limits *limits,
                              char *stored, size_t *len);

/* What a stored string says. Refuses, in this order:
 *   PICLOCK_E_ARGUMENT  a NULL info, or limits that cannot be acted on
 *   PICLOCK_E_FORMAT    not of the form to the character, a NULL string
 *                       among them. A radius a string may not hold, a count
 *                       not from 4 to 16, an offset not under the cell side
 *   PICLOCK_E_VERSION   of the form but for a version that is not 1
 *   PICLOCK_E_COST      a cost outside the limits. A stored string does not
 *                       choose its own cost: whoever can write where it is
 *                       kept cannot make a login allocate what they like
 * Allocates nothing. */
int piclock_password_read(const char *stored, size_t len,
                          const piclock_limits *limits, piclock_password_info *info);

/* PICLOCK_OK when the clicks are the enrolled ones, each within the radius.
 * longer is the longer side, in pixels, of the picture now offered.
 * Otherwise, in this order:
 *   PICLOCK_E_ARGUMENT      a NULL hash or NULL clicks, limits that cannot
 *                           be acted on, a longer side not from 1 to
 *                           PICLOCK_SIDE_MAX
 *   what piclock_password_read refuses
 *   PICLOCK_E_MEMORY        Argon2 could not get its memory
 *   PICLOCK_E_UNLOCK        after a whole derivation: any other picture,
 *                           click, order or number of clicks, and a string
 *                           whose cells are too wide for this picture (fewer
 *                           along its longer side than the limits ask), so
 *                           that no string can be written that any clicks
 *                           validate. The tags are
 *                           compared in time that does not turn on where
 *                           they differ, and a wrong number of clicks costs
 *                           what a wrong click costs, since whoever tries a
 *                           login does not hold the string and must not
 *                           learn the number from how soon the answer came */
int piclock_password_validate(const char *stored, size_t len,
                              const uint8_t image_hash[PICLOCK_HASH_BYTES],
                              const piclock_click *clicks, size_t count,
                              uint32_t longer, const piclock_limits *limits);

/* 1 when the string should be made again: it is not one this version reads
 * under these limits, or its memory or its passes are under those wanted.
 * Else 0. The caller acts on a 1 only after the clicks have validated. */
int piclock_password_stale(const char *stored, size_t len,
                           const piclock_cost *wanted, const piclock_limits *limits);

/* A new string for the same clicks at another cost: the same radius, the
 * same count, THE SAME OFFSETS byte for byte, a new salt and the tag for
 * them. The offsets are never worked out again from the clicks just given:
 * if they were, each login could sit up to the radius from the last, and the
 * point accepted would walk across the picture. Refuses, in this order:
 *   PICLOCK_E_ARGUMENT   a NULL, limits that cannot be acted on, a new
 *                        cost outside the limits, or a longer side not from
 *                        1 to PICLOCK_SIDE_MAX
 *   then whatever piclock_password_validate answers when it is not
 *   PICLOCK_OK, and PICLOCK_E_RANDOM when the source fails.
 * Nothing is written when it refuses. out may be stored. */
int piclock_password_rehash(const char *stored, size_t len,
                            const uint8_t image_hash[PICLOCK_HASH_BYTES],
                            const piclock_click *clicks, size_t count,
                            uint32_t longer,
                            const piclock_cost *cost, const piclock_limits *limits,
                            char *out, size_t *out_len);

/* One derivation at this cost over fixed inputs, thrown away: what the login
 * of a user who does not exist should cost. PICLOCK_E_ARGUMENT for a cost
 * outside the limits, PICLOCK_E_MEMORY when the memory cannot be had. */
int piclock_password_dummy(const piclock_cost *cost, const piclock_limits *limits);

#endif
