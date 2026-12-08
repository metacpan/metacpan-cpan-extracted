/* keys.h - the key schedule and the header of a locked file.
 *
 * This is where the primitives are joined. A picture's hash, some clicks on
 * it and perhaps a passphrase go through Argon2id and come out as the unlock
 * key. That key never touches the contents of a file. It opens one thing, a
 * random master key that sits encrypted in the header, and every other key
 * is made from the master key. So changing the picture or the clicks
 * rewrites the header and nothing else.
 *
 *   image hash   H   BLAKE2b-512 of the picture's bytes, personalised
 *   click bytes  C   the encoding of clicks.h, always worked on a picture
 *                    16777216 pixels square: the picture's size is in no key
 *   password     P   C, or with a passphrase C, its length in 4 bytes, and it
 *   unlock key   U   Argon2id(password P, salt, secret H, data X), 32 bytes
 *   wrap key     Kw  BLAKE2b keyed with U, personalised "piclock wrap"
 *   key check    K   BLAKE2b keyed with U, personalised "piclock check",
 *                    over the header before it
 *   master key   M   32 random bytes, sealed under Kw with the header before
 *                    it as associated data
 *   stream key   Ks  BLAKE2b keyed with M, personalised "piclock stream"
 *
 * X is "piclock 1 container" for a locked file. A stored password has
 * "piclock 1 password" and then bytes of its own, so one picture and one set
 * of clicks never give the same key for both.
 *
 * The header is PICLOCK_HEADER_BYTES long, in the clear, every number with
 * its low byte first:
 *
 *     0    7   "PICLOCK"
 *     7    1   the version, 1
 *     8    4   flags: 1 when a passphrase is expected
 *    12   12   memory in KiB, passes, lanes
 *    24    4   the radius. The side of a cell, twice it and one, is a
 *              power of 3
 *    28    4   how many clicks there are
 *    32   16   salt
 *    48  128   sixteen slots of two offsets, the ones not used all zero
 *   176   19   stream prefix
 *   195   24   wrap nonce
 *   219   32   key check
 *   251   48   the master key sealed, then its tag
 *   299    8   a check of everything before it that anyone can work out, so
 *              that a header damaged by accident is called damaged
 *
 * Nothing in it is made from the picture: not its hash, not its size. */
#ifndef PICLOCK_KEYS_H
#define PICLOCK_KEYS_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/clicks.h"

#define PICLOCK_HEADER_BYTES   307
#define PICLOCK_HEADER_VERSION 1
#define PICLOCK_KEY_BYTES      32
#define PICLOCK_HASH_BYTES     64
#define PICLOCK_SALT_BYTES     16
#define PICLOCK_NONCE_BYTES    24
#define PICLOCK_PREFIX_BYTES   19
#define PICLOCK_SLOTS          16
#define PICLOCK_PASSPHRASE_MAX 1024
#define PICLOCK_BOUND_MAX      128
#define PICLOCK_SIDE_MAX       16777216
#define PICLOCK_RADIUS_TOP     29524

typedef struct {
    uint32_t memory_kib;
    uint32_t passes;
    uint32_t lanes;
} piclock_cost;

/* What a reader will act on. A cost in a header is an instruction to
 * allocate and to compute, and it is bounded by the first six before either.
 * cells is the least number of cells along the longer side of a picture: it
 * keeps a radius from being so large that a few cells hold every click. */
typedef struct {
    uint32_t memory_min, memory_max;
    uint32_t passes_min, passes_max;
    uint32_t lanes_min, lanes_max;
    uint32_t cells;
} piclock_limits;

/* What the person brings. passphrase is NULL when there is none, and
 * otherwise 1 to PICLOCK_PASSPHRASE_MAX bytes, used exactly as given. */
typedef struct {
    const uint8_t *image_hash;
    const piclock_click *clicks;
    size_t count;
    const uint8_t *passphrase;
    size_t passphrase_len;
} piclock_secret;

/* Everything in a new header that is drawn at random. */
typedef struct {
    uint8_t salt[PICLOCK_SALT_BYTES];
    uint8_t nonce[PICLOCK_NONCE_BYTES];
    uint8_t prefix[PICLOCK_PREFIX_BYTES];
    uint8_t master[PICLOCK_KEY_BYTES];
} piclock_header_seed;

/* What a header says in the clear. affordable is 1 when its cost is inside
 * the limits it was read under. */
typedef struct {
    int passphrase;
    int affordable;
    piclock_cost cost;
    uint32_t radius;
    uint32_t count;
    uint8_t prefix[PICLOCK_PREFIX_BYTES];
} piclock_header_info;

typedef enum {
    PICLOCK_FOR_CONTAINER = 0,
    PICLOCK_FOR_PASSWORD  = 1
} piclock_purpose;

/* For a locked file: 8 MiB to 4 GiB, 1 to 64 passes, 1 to 16 lanes, 16
 * cells. A NULL limits argument below means these. */
const piclock_limits *piclock_container_limits(void);

/* For a locked file: 256 MiB, 3 passes, 1 lane. High, because clicks are a
 * weak secret. */
void piclock_container_cost(piclock_cost *cost);

/* Whether limits are ones that can be acted on: no least above its most, a
 * pass and a lane at the least, 8 KiB at the least, no more lanes than
 * Argon2 has, and a cell at the least. */
int piclock_limits_fit(const piclock_limits *limits);

/* Whether a cost is inside the limits and is one Argon2 takes whatever the
 * limits say: a pass, a lane, and 8 KiB for each lane. */
int piclock_cost_fits(const piclock_cost *cost, const piclock_limits *limits);

/* Whether a radius is one a header may hold: 0, 1, 4, 13, 40, 121, 364,
 * 1093, 3280, 9841 or 29524. An offset tells where a click is in its cell,
 * so the same click at two cell sides is known to their least common
 * multiple, which for sides chosen freely is the click itself. Sides that
 * divide one another tell no more together than the looser tells alone. */
int piclock_radius_fits(uint32_t radius);

/* Whether a side of this many pixels is at least limits->cells cells of
 * this radius long. */
int piclock_cells_fit(uint32_t radius, uint32_t longer, const piclock_limits *limits);

/* The unlock key: Argon2id over the click encoding and the passphrase, with
 * the image hash as its secret input. The cost is trusted, as argon2id.h
 * trusts it.
 *
 * bound is public bytes that the key must not be right without: they follow
 * the purpose in Argon2's associated data. A header binds itself another
 * way and gives none. A stored password gives its offsets, which nothing
 * else would hold to the tag. NULL for none, and PICLOCK_BOUND_MAX bytes at
 * most.
 *
 * PICLOCK_E_ARGUMENT for bytes that are no click encoding, a passphrase of
 * no bytes or too many, too many bound bytes, or a cost Argon2 does not
 * allow. PICLOCK_E_MEMORY when the memory cannot be had. */
int piclock_unlock_key(piclock_purpose purpose,
                       const uint8_t *encoded, size_t encoded_len,
                       const uint8_t *passphrase, size_t passphrase_len,
                       const uint8_t image_hash[PICLOCK_HASH_BYTES],
                       const uint8_t salt[PICLOCK_SALT_BYTES],
                       const piclock_cost *cost,
                       const uint8_t *bound, size_t bound_len,
                       uint8_t key[PICLOCK_KEY_BYTES]);

/* A header from its parts, with nothing drawn: the same inputs give the same
 * bytes. FOR TESTS, and never to be reached from a public door: it takes the
 * salt, the nonce, the prefix and the master key from its caller, and two
 * headers built from the same ones are a key and a nonce used twice.
 *
 * width and height are the picture's own. They are used to hold the clicks
 * to the picture and the radius to its size, and are not kept.
 * Refuses, in this order:
 *   PICLOCK_E_ARGUMENT       a NULL, limits that cannot be acted on, a
 *                            passphrase of no bytes or too many, a cost
 *                            outside the limits, a radius a header may not
 *                            hold, a side not from 1 to PICLOCK_SIDE_MAX, or
 *                            fewer cells along the longer side than the
 *                            limits ask
 *   then what enrolment refuses, with its errors (clicks.h)
 *   PICLOCK_E_MEMORY         Argon2 could not get its memory
 * Nothing is written when it refuses. */
int piclock_header_build(const piclock_secret *secret, uint32_t radius,
                         uint32_t width, uint32_t height,
                         const piclock_cost *cost, const piclock_limits *limits,
                         const piclock_header_seed *seed,
                         uint8_t header[PICLOCK_HEADER_BYTES]);

/* A new header: the salt, the nonce, the stream prefix and the master key
 * are drawn from the random source, after the arguments and the clicks have
 * been checked. Gives the master key too, which is the caller's to wipe.
 * PICLOCK_E_RANDOM when the source fails. */
int piclock_header_make(const piclock_secret *secret, uint32_t radius,
                        uint32_t width, uint32_t height,
                        const piclock_cost *cost, const piclock_limits *limits,
                        uint8_t header[PICLOCK_HEADER_BYTES],
                        uint8_t master[PICLOCK_KEY_BYTES]);

/* What a header says in the clear. Refuses, in this order:
 *   PICLOCK_E_ARGUMENT  a NULL, or limits that cannot be acted on
 *   PICLOCK_E_FORMAT    it does not begin PICLOCK
 *   PICLOCK_E_VERSION   another version, or a flag this one does not know
 *   PICLOCK_E_DAMAGED   the wrong length, or the check at its end does not
 *                       match
 *   PICLOCK_E_FORMAT    a field holds what no header of this making can: a
 *                       radius off the ladder, a count not from 4 to 16, an
 *                       offset not under the cell side, a slot not used and
 *                       not zero
 * A cost outside the limits is not a refusal here: info says so, and says
 * what the cost is. Allocates nothing. */
int piclock_header_read(const uint8_t *header, size_t len,
                        const piclock_limits *limits, piclock_header_info *info);

/* The master key out of a header, and the stream prefix when prefix is not
 * NULL. longer is the longer side, in pixels, of the picture now offered,
 * as its file says it or as the owner states it. Refuses, in this order:
 *   PICLOCK_E_ARGUMENT       a NULL, limits that cannot be acted on, a
 *                            passphrase of no bytes or too many, longer not
 *                            from 1 to PICLOCK_SIDE_MAX
 *   what piclock_header_read refuses, and then
 *   PICLOCK_E_COST           a cost outside the limits
 *   PICLOCK_E_CLICK_NUMBER   count is not the header's
 *   PICLOCK_E_PASSPHRASE     the header expects a passphrase and none was
 *                            given, or expects none and one was given
 *   PICLOCK_E_MEMORY         Argon2 could not get its memory
 *   PICLOCK_E_UNLOCK         everything else, after the whole derivation: a
 *                            wrong picture, a wrong click, a wrong order, a
 *                            wrong passphrase, a header changed by someone
 *                            who mended its check, and a header whose cells
 *                            are too wide for this picture (fewer of them
 *                            along its longer side than the limits ask).
 *                            They are one answer and cannot be told apart
 * Nothing is written when it refuses. The master key is the caller's to
 * wipe.
 *
 * The cells are held to the picture because the radius and the offsets
 * belong to whoever wrote the header. Without that, someone with the picture
 * and not the clicks could write a header whose one cell held the whole
 * picture, and any clicks would open it. With it a made-up header must still
 * guess, for every click, which of that many cells it falls in. */
int piclock_header_open(const uint8_t *header, size_t len,
                        const piclock_secret *secret, uint32_t longer,
                        const piclock_limits *limits,
                        uint8_t master[PICLOCK_KEY_BYTES],
                        uint8_t prefix[PICLOCK_PREFIX_BYTES]);

/* A new header for the same master key and the same stream prefix: another
 * picture, other clicks, another passphrase, another cost, under a new salt
 * and a new nonce. The contents of the file are not touched.
 *
 * Refuses as piclock_header_open does for the old header and secret, up to
 * the passphrase. Then as piclock_header_build does for the new arguments.
 * Then for the old again, the memory and the one answer. Then, when the new
 * clicks have to be enrolled, as enrolment does.
 *
 * WHEN THE NEW CLICKS ARE THE OLD ONES (the same count, the same radius, and
 * found again under the old offsets) nothing is enrolled: the radius, the
 * count and every offset are kept byte for byte. The points accepted
 * therefore do not move, however often a header is rekeyed. The clicks are
 * still held to the new picture: one that is off it is
 * PICLOCK_E_CLICK_OUTSIDE, since it could never be clicked again.
 *
 * A rekey changes what opens this copy of the file. It does not change the
 * key the contents are sealed with. Someone who kept an earlier copy, or
 * only its header, and who knows or can guess the old picture and clicks,
 * can still read the contents and can write contents the file will accept.
 * To shut them out the file is locked again. */
int piclock_header_rekey(const uint8_t *old_header, size_t len,
                         const piclock_secret *old_secret, uint32_t longer,
                         const piclock_limits *limits,
                         const piclock_secret *new_secret, uint32_t radius,
                         uint32_t width, uint32_t height,
                         const piclock_cost *cost,
                         uint8_t new_header[PICLOCK_HEADER_BYTES]);

/* The key that seals the contents, from the master key. */
void piclock_stream_key(const uint8_t master[PICLOCK_KEY_BYTES],
                        uint8_t key[PICLOCK_KEY_BYTES]);

/* ---- a set of pictures, what is locked, and pictures inside ----------------
 *
 * Everything above is a directory locked with one picture, and a header of
 * that kind is written and read exactly as it always was. A file may also
 *
 *   hold one file, or bytes, where the above holds a directory
 *   open with a SET of pictures, 1 to 8 of them in an order, each with
 *     clicks and a radius of its own
 *   have its pictures INSIDE it, so that clicks alone open it
 *
 * and it is still a file of version 1. The flags of the header say which:
 *
 *     bit 0       a passphrase is expected
 *     bits 1, 2   what is locked: 0 a directory, 1 one file, 2 bytes
 *     bit 3       the pictures are inside the file
 *     bits 4-6    how many pictures there are, less one
 *     bit 7       the one file that is locked keeps its name
 *
 * The header's own radius, count and offsets are the FIRST picture's. Where
 * there is more than one picture, or the pictures are inside, MORE follows
 * the header, every number with its low byte first:
 *
 *     for each picture after the first, 136 bytes: its radius, how many
 *       clicks it takes, and sixteen slots of two offsets
 *     where the pictures are inside, for each picture, 12 bytes: how long
 *       its file is, and a check of its bytes that anyone can work out
 *     8 bytes: a check of all of it before this, that anyone can work out
 *
 * The header and what follows it are the FRONT of the file. Where the
 * pictures are inside, their files come next, whole, in order. Then the
 * chunks.
 *
 * THE RULES OF A SET. One picture alone is held as it always was: 4 to 16
 * clicks, three of them in different places. A picture of a larger set takes
 * 1 to 16, and it is the set that takes 4 at the least in all, and three in
 * different places, where clicks on different pictures are different places.
 * A set with its pictures inside and no passphrase takes 8 at the least:
 * such pictures are no secret, and the clicks are all there is.
 *
 * THE KEY OF A SET is one derivation, and nothing is derived, kept or
 * checked for a picture by itself:
 *
 *   password  the click bytes of each picture, in order, and then the
 *             passphrase as above
 *   secret    the picture's hash where there is one picture. Where there
 *             are more, BLAKE2b-512 of their hashes in order, personalised
 *             "piclock set"
 *   data      "piclock 1 container", and where there is MORE, 32 bytes after
 *             it: BLAKE2b of all of MORE, personalised "piclock bound"
 *
 * So a set of one picture that is not inside has the key it always had, and
 * what MORE says of the other pictures cannot be changed without the key
 * being another key. The flags are under the key check, as the whole header
 * before it is. */
#define PICLOCK_PICTURES_MAX   8
#define PICLOCK_MORE_MAX       ((PICLOCK_PICTURES_MAX - 1) * 136 + PICLOCK_PICTURES_MAX * 12 + 8)
#define PICLOCK_FRONT_MAX      (PICLOCK_HEADER_BYTES + PICLOCK_MORE_MAX)
#define PICLOCK_INSIDE_ONE_MAX (UINT32_C(32) << 20)
#define PICLOCK_INSIDE_ALL_MAX (UINT32_C(64) << 20)
#define PICLOCK_INSIDE_CLICKS  8
#define PICLOCK_INSIDE_CHECK   8

/* The memory a file asks for, where it is not told how much, when its
 * pictures are inside it and it has no passphrase: its clicks are then all
 * that keep it shut. In KiB. */
#define PICLOCK_INSIDE_MEMORY_KIB UINT32_C(1048576)

enum {
    PICLOCK_HOLDS_DIRECTORY = 0,
    PICLOCK_HOLDS_FILE      = 1,
    PICLOCK_HOLDS_BYTES     = 2,
    PICLOCK_HOLDS_ANY       = -1    /* at an opening: whatever it holds */
};

/* One picture of a set, as the person brings it. radius is read only where
 * a front is made. width and height are the picture's own: where a front is
 * opened only the longer of them is used, as longer is above. inside is how
 * long the picture's file is where the pictures go inside, with the check
 * of its bytes that piclock_inside_check gives, and 0 otherwise.
 *
 * A set says what it is thought to hold, whether its pictures are inside
 * the file, and with run whether its clicks came as ONE RUN: where a file
 * with its pictures inside is opened, the clicks of every picture may be
 * given one after another on pictures[0], count being 1, and whoever reads
 * the file deals them out by what it says each picture takes
 * (container.h). run is read there and nowhere else. named is read where a
 * front is made, and of a set that holds one file: 1 where the file's name
 * is kept inside the seal with it. At an opening the file says so itself. */
typedef struct {
    const uint8_t *image_hash;
    const piclock_click *clicks;
    size_t   count;
    uint32_t radius;
    uint32_t width, height;
    uint32_t inside;
    uint8_t  inside_check[PICLOCK_INSIDE_CHECK];
} piclock_picture;

typedef struct {
    const piclock_picture *pictures;
    size_t count;
    const uint8_t *passphrase;
    size_t passphrase_len;
    int holds;
    int inside;
    int run;
    int named;
} piclock_set;

/* What a front says in the clear. more is how many bytes follow the header
 * before anything else does. */
typedef struct {
    int passphrase, affordable, holds, inside, named;
    piclock_cost cost;
    uint32_t pictures;
    uint32_t radius[PICLOCK_PICTURES_MAX];
    uint32_t clicks[PICLOCK_PICTURES_MAX];
    uint32_t inside_len[PICLOCK_PICTURES_MAX];
    uint8_t  inside_check[PICLOCK_PICTURES_MAX][PICLOCK_INSIDE_CHECK];
    size_t   more;
    uint8_t  prefix[PICLOCK_PREFIX_BYTES];
} piclock_front_info;

/* The check of a picture's bytes that stands in MORE where the picture is
 * inside: so that a file damaged by accident is called damaged, and is not
 * taken for a wrong click. Anyone can work it out. */
void piclock_inside_check(const uint8_t *bytes, size_t len, uint8_t check[PICLOCK_INSIDE_CHECK]);

/* How many bytes follow a header before anything else, from the header
 * alone: for whoever reads a file and has to know how much more to read.
 * Refuses as piclock_header_read does, but for the flags above, which it
 * knows. */
int piclock_front_more(const uint8_t *header, size_t len, size_t *more);

/* A front from its parts with nothing drawn. FOR TESTS, as
 * piclock_header_build is, and for a set of one picture that holds a
 * directory and is not inside it writes the very bytes that writes. room is
 * how much front can hold: PICLOCK_FRONT_MAX is always enough. Refuses, in
 * this order:
 *   PICLOCK_E_ARGUMENT       a NULL, limits that cannot be acted on, no
 *                            picture or more than eight, holds that is none
 *                            of the three, a passphrase of no bytes or too
 *                            many, a cost outside the limits, too little
 *                            room, and for any picture a radius a header may
 *                            not hold, a side not from 1 to
 *                            PICLOCK_SIDE_MAX, fewer cells along its longer
 *                            side than the limits ask, or a length inside
 *                            where the pictures are not inside
 *   PICLOCK_E_INSIDE         where they are: a picture of no bytes or of
 *                            more than PICLOCK_INSIDE_ONE_MAX, or more than
 *                            PICLOCK_INSIDE_ALL_MAX in all
 *   PICLOCK_E_CLICK_COUNT, PICLOCK_E_CLICK_OUTSIDE, PICLOCK_E_CLICK_PLACES
 *                            by the rules of a set
 *   PICLOCK_E_CLICKS_INSIDE  inside, no passphrase, and fewer than
 *                            PICLOCK_INSIDE_CLICKS clicks in all
 *   PICLOCK_E_MEMORY         Argon2 could not get its memory
 * Nothing is written when it refuses. */
int piclock_front_build(const piclock_set *set, const piclock_cost *cost,
                        const piclock_limits *limits, const piclock_header_seed *seed,
                        uint8_t *front, size_t room, size_t *len);

/* A new front: what is random is drawn, after everything above has been
 * held to. Gives the master key too, which is the caller's to wipe.
 * PICLOCK_E_RANDOM when the source fails. */
int piclock_front_make(const piclock_set *set, const piclock_cost *cost,
                       const piclock_limits *limits,
                       uint8_t *front, size_t room, size_t *len,
                       uint8_t master[PICLOCK_KEY_BYTES]);

/* What a front says in the clear. front is the header and all of MORE, and
 * nothing after it. Refuses as piclock_header_read does, and then:
 *   PICLOCK_E_DAMAGED   it is not as long as its flags say, or the check at
 *                       the end of MORE does not match
 *   PICLOCK_E_FORMAT    a set that no front of this making can hold, by the
 *                       rules above, or a length inside that is over its
 *                       limit
 * Allocates nothing. */
int piclock_front_read(const uint8_t *front, size_t len,
                       const piclock_limits *limits, piclock_front_info *info);

/* The master key out of a front, as piclock_header_open has it out of a
 * header. set->holds is what the caller wants it to hold, or
 * PICLOCK_HOLDS_ANY. After what piclock_front_read refuses, and before
 * anything is derived:
 *   PICLOCK_E_COST          a cost outside the limits
 *   PICLOCK_E_HOLDS         it holds another thing than was asked for
 *   PICLOCK_E_PICTURES      not as many pictures as it takes, or pictures
 *                           inside where the caller says outside, or the
 *                           other way
 *   PICLOCK_E_CLICK_NUMBER  a picture is offered another number of clicks
 *                           than it takes
 *   PICLOCK_E_PASSPHRASE    as above
 * and then, after the one derivation, PICLOCK_E_MEMORY or PICLOCK_E_UNLOCK.
 * A wrong picture, a wrong click, the right pictures in the wrong order:
 * they are one answer, they cost the same, and nothing says which picture
 * it was. */
int piclock_front_open(const uint8_t *front, size_t len, const piclock_set *set,
                       const piclock_limits *limits,
                       uint8_t master[PICLOCK_KEY_BYTES],
                       uint8_t prefix[PICLOCK_PREFIX_BYTES]);

/* A new front for the same master key and stream prefix: another set,
 * another passphrase, another cost, pictures put inside or taken out. What
 * the file holds is not the caller's to change and is kept. A picture of
 * the new set that stands where one stood, with the same radius, as many
 * clicks, and clicks found again under the old offsets, keeps its offsets,
 * for the reason piclock_header_rekey gives. Refuses as piclock_front_open
 * does for the old, and as piclock_front_build does for the new. */
int piclock_front_rekey(const uint8_t *old_front, size_t old_len, const piclock_set *old_set,
                        const piclock_limits *limits, const piclock_set *new_set,
                        const piclock_cost *cost,
                        uint8_t *new_front, size_t room, size_t *new_len);

#endif
