/* piclock_abi.h - Picture::Lock from C: a picture and clicks where a text
 * password would be, called from another extension with no Perl call
 * between.
 *
 * The hash, the password hash and the seal that is made of are not here.
 * They are those of Crypt::Symmetric::Primitives, which hands another
 * extension a table of its own: see symprim_abi.h.
 *
 * This is the only header of Picture::Lock that is installed, and it stands
 * alone: it needs <stddef.h> and <stdint.h> and nothing of perl's.
 *
 * ---- WHAT IT IS ---------------------------------------------------------
 *
 * One table of function pointers, piclock_abi, that lives in Picture::Lock's
 * own shared object. Nothing is linked: a consumer names no symbol of
 * Picture::Lock and each of the two builds, installs and upgrades by itself.
 * A consumer finds this header through ExtUtils::Depends,
 *
 *     my $pkg = ExtUtils::Depends->new('My::Module', 'Picture::Lock');
 *     WriteMakefile(..., $pkg->get_makefile_vars);
 *
 * and asks for the table once, when it loads.
 *
 * ---- ASKING FOR THE TABLE -----------------------------------------------
 *
 *     static const piclock_abi *PICLOCK = NULL;
 *
 *     BOOT:
 *     {
 *         SV *at = eval_pv(Perl_form(aTHX_
 *             "require Picture::Lock; Picture::Lock::_abi_ptr(%lu, %lu)",
 *             (unsigned long)PICLOCK_ABI_VERSION,
 *             (unsigned long)sizeof(piclock_abi)), TRUE);
 *         PICLOCK = INT2PTR(const piclock_abi *, SvUV(at));
 *     }
 *
 * The two numbers are the version this header has and the size the table
 * has in it. Picture::Lock croaks, naming its own number beside the one
 * asked, when its table is of an earlier version or is shorter. Any later
 * table is given: a consumer never asks for a version to be equal, since the
 * table only ever grows at its end.
 *
 * With TRUE the consumer does not load where Picture::Lock is missing or too
 * old, and says why. A consumer that would sooner go without passes 0 there
 * and looks at ERRSV before it uses what came back.
 *
 * A consumer written for this version that can use a member of a later one
 * asks for this version and tests for the member with PICLOCK_ABI_HAS.
 *
 * Calls are written (PICLOCK->password_validate)(stored, len, &offer, &why).
 * The brackets keep a member's name from being read as a macro of the same
 * name, which XSUB.h makes of a number of ordinary names on some perls.
 *
 * ---- WHAT EVERY MEMBER PROMISES -----------------------------------------
 *
 * None takes an interpreter and none calls Perl. None keeps a pointer after
 * it returns and none frees one: every buffer is the caller's, before and
 * after. A NULL where bytes are needed is refused and is never followed.
 * Nothing is printed.
 *
 * A member that MAKES something answers PICLOCK_ABI_OK, which is 0, or one
 * of the PICLOCK_ABI_E numbers, and has then written nothing unless its own
 * words say what.
 *
 * A member that ANSWERS A QUESTION answers 1 or 0 and nothing else, so that
 * it can stand in an if. They are password_validate, password_dummy and
 * password_needs_rehash.
 *
 * No member keeps anything between one call and the next. */
#ifndef PICLOCK_ABI_H
#define PICLOCK_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* One more for every release that adds a member. */
#define PICLOCK_ABI_VERSION 1

/* The answers. The numbers are fixed. */
#define PICLOCK_ABI_OK               0
#define PICLOCK_ABI_E_ARGUMENT       1   /* the caller's mistake */
#define PICLOCK_ABI_E_MEMORY         2   /* the machine's: memory that could not be had */
#define PICLOCK_ABI_E_RANDOM         3   /* the machine's: no random bytes */
#define PICLOCK_ABI_E_IMAGE          7   /* the size of a picture could not be read */
#define PICLOCK_ABI_E_FILE           8   /* a file could not be read, and errno says why */
#define PICLOCK_ABI_E_CLICK_COUNT    9   /* not 4 to 16 clicks */
#define PICLOCK_ABI_E_CLICK_OUTSIDE 10   /* a click is not on the picture */
#define PICLOCK_ABI_E_CLICK_PLACES  11   /* no three clicks are three places */
#define PICLOCK_ABI_E_FORMAT        12   /* not a stored string */
#define PICLOCK_ABI_E_UNLOCK        14   /* the clicks are not the enrolled ones */
#define PICLOCK_ABI_E_CLICK_TEXT    15   /* text that is not clicks */
#define PICLOCK_ABI_E_VERSION       16   /* a stored string of a later version */
#define PICLOCK_ABI_E_COST          17   /* a stored string that asks more than a password may */

#define PICLOCK_ABI_HASH_BYTES  64         /* the hash of a picture */
#define PICLOCK_ABI_SIDE_MAX    16777216   /* the longest side a picture may have */
#define PICLOCK_ABI_CLICKS_MIN  4
#define PICLOCK_ABI_CLICKS_MAX  16

/* The room a member that writes a stored string must be given: the 301
 * characters a string can run to and the zero byte that ends it. Less is
 * the caller's mistake, whatever the string would have been. Nothing is ever
 * cut short. */
#define PICLOCK_ABI_STORED_ROOM 302

/* A click: a pixel of the picture as stored, x from the left and y from the
 * top, from 0. */
typedef struct {
    int64_t x, y;
} piclock_abi_click;

/* What a guess costs. Where a member takes one, NULL is the cost a password
 * has when none is named: 65536 KiB, 3 passes, 1 lane. A password may ask
 * 1024 to 1048576 KiB, 1 to 16 passes and 1 to 4 lanes.
 *
 * The Perl variables $Picture::Lock::PASSWORD_MEMORY and the two beside it
 * are Perl's and are not read here. A test suite gives a small cost of its
 * own. */
typedef struct {
    uint32_t memory_kib;
    uint32_t passes;
    uint32_t lanes;
} piclock_abi_cost;

/* What a person brings to an enrolment or to a login: the picture, as its
 * hash and its size in pixels, and the clicks on it.
 *
 * The clicks are EITHER count of piclock_abi_click OR text of text_len bytes,
 *
 *     412,96 1310,540 88,901 960,333 1702,77
 *
 * which is what a login form posts in the field a password would use: pairs
 * with one space between them, each number 1 to 8 digits with no sign and no
 * leading zero. The other of the two is NULL.
 *
 * An offer FITS when it is not NULL, image_hash is not NULL, one of clicks
 * and text is NULL and the other is not, and width and height are each from
 * 1 to PICLOCK_ABI_SIDE_MAX. One that does not is the caller's mistake.
 * Clicks given as numbers are read only when count is 4 to 16. */
typedef struct {
    const uint8_t           *image_hash;   /* PICLOCK_ABI_HASH_BYTES of them */
    uint32_t                 width;
    uint32_t                 height;
    const piclock_abi_click *clicks;
    size_t                   count;
    const char              *text;
    size_t                   text_len;
} piclock_abi_offer;

/* The table. It grows at its end and nowhere else: a member is never
 * removed, moved or given another meaning, and no structure above is ever
 * changed. */
typedef struct piclock_abi {
    uint32_t abi_version;   /* PICLOCK_ABI_VERSION as Picture::Lock was built */
    uint32_t size;          /* sizeof(piclock_abi) as Picture::Lock was built */

    /* ---- version 1 ------------------------------------------------------ */

    /* The hash and the size of a picture, from the bytes of its file. An
     * application keeps the three beside a user, so that the file is not
     * read at every login.
     *   PICLOCK_ABI_E_ARGUMENT  hash, width or height NULL, or bytes NULL
     *                           with len above 0
     *   PICLOCK_ABI_E_IMAGE     the size could not be read: it is read from
     *                           a PNG, a JPEG, a GIF, a BMP and a WebP. THE
     *                           HASH IS WRITTEN ALL THE SAME and width and
     *                           height are 0. A caller that knows the size
     *                           may go on with the hash
     * The hash is half of the secret where the picture is private. */
    int (*picture_bytes)(const void *bytes, size_t len,
                         uint8_t *hash, uint32_t *width, uint32_t *height);

    /* The same for a file, read a piece at a time.
     *   PICLOCK_ABI_E_ARGUMENT  a NULL
     *   PICLOCK_ABI_E_FILE      it cannot be opened or read, or is not a
     *                           plain file. errno is as the system left it
     *   PICLOCK_ABI_E_MEMORY    no memory for the buffer
     * After either of the last two the hash is zero bytes and the size 0.
     * Otherwise as picture_bytes. */
    int (*picture_file)(const char *path,
                        uint8_t *hash, uint32_t *width, uint32_t *height);

    /* The string to store for this picture and these clicks. radius is how
     * many pixels off a later click may be: NULL is the one the picture's
     * size gives, and otherwise it points at one of 0, 1, 4, 13, 40, 121,
     * 364, 1093, 3280, 9841 and 29524. In this order:
     *   PICLOCK_ABI_E_ARGUMENT       out or len NULL, room under
     *                                PICLOCK_ABI_STORED_ROOM, an offer that
     *                                does not fit
     *   PICLOCK_ABI_E_CLICK_TEXT     the offer's text is not clicks
     *   PICLOCK_ABI_E_ARGUMENT       a cost no password may ask, a radius
     *                                not of those, or fewer than sixteen
     *                                squares of side 2 * radius + 1 along
     *                                the picture's longer side
     *   PICLOCK_ABI_E_CLICK_COUNT    not 4 to 16 clicks
     *   PICLOCK_ABI_E_CLICK_OUTSIDE  a click is not on the picture
     *   PICLOCK_ABI_E_CLICK_PLACES   no three of the clicks are more than
     *                                the radius from one another
     *   PICLOCK_ABI_E_RANDOM         no salt could be drawn
     *   PICLOCK_ABI_E_MEMORY
     * The string is ended with a zero byte that *len does not count. */
    int (*password_generate)(const piclock_abi_offer *offer, const uint32_t *radius,
                             const piclock_abi_cost *cost,
                             char *out, size_t room, size_t *len);

    /* 1 when the clicks are the enrolled ones, each within the radius.
     * Otherwise 0. It answers nothing else, so
     *
     *     if ((PICLOCK->password_validate)(stored, len, &offer, &why))
     *
     * lets in whom it should. *why, where why is not NULL, is then
     * PICLOCK_ABI_OK, and otherwise the first of these:
     *   PICLOCK_ABI_E_ARGUMENT    an offer that does not fit. At once
     *   PICLOCK_ABI_E_FORMAT      stored, a NULL among them, is not a string
     *   PICLOCK_ABI_E_VERSION     this version acts on for a password. At
     *   PICLOCK_ABI_E_COST        once: a row with no password costs nothing
     *   PICLOCK_ABI_E_MEMORY      the memory could not be had
     *   PICLOCK_ABI_E_CLICK_TEXT  the offer's text is not clicks
     *   PICLOCK_ABI_E_UNLOCK      anything else: another picture, another
     *                             click, another order, another number
     * The last two come after a whole derivation, so that everything a
     * person at a login form can be the cause of costs the same.
     *
     * ARGUMENT and MEMORY are not answers about the person. The first is the
     * caller's mistake and the second the machine's.
     *
     * Every validation holds the string's memory for as long as it runs,
     * for anyone who posts the form. Nothing here limits how many run at
     * once. The caller must. */
    int (*password_validate)(const char *stored, size_t stored_len,
                             const piclock_abi_offer *offer, int *why);

    /* 1 when the string should be made again: it is not one this version
     * acts on for a password, or its memory or its passes are under those
     * wanted. Otherwise 0. Lanes play no part. Act on a 1 only after
     * password_validate has answered 1 for the clicks just given. */
    int (*password_needs_rehash)(const char *stored, size_t stored_len,
                                 const piclock_abi_cost *wanted);

    /* A new string for the same clicks at another cost: the same radius,
     * the same number of clicks, THE SAME POINTS ACCEPTED, a new salt. The
     * clicks given only prove who is asking. In this order:
     *   PICLOCK_ABI_E_ARGUMENT  out or len NULL, room under
     *                           PICLOCK_ABI_STORED_ROOM, an offer that does
     *                           not fit, a new cost no password may ask
     *   then whatever password_validate gives for why when it answers 0
     *   PICLOCK_ABI_E_RANDOM    no salt could be drawn
     *   PICLOCK_ABI_E_MEMORY
     * out may be stored itself. */
    int (*password_rehash)(const char *stored, size_t stored_len,
                           const piclock_abi_offer *offer, const piclock_abi_cost *cost,
                           char *out, size_t room, size_t *len);

    /* The work of one validation at this cost, thrown away, for the login
     * of a person who does not exist: so that the answer takes as long as
     * it does for one who does. IT ANSWERS 0, ALWAYS, and so stands where
     * password_validate stands:
     *
     *     ok = row ? (PICLOCK->password_validate)(row->stored, row->len, &offer, &why)
     *              : (PICLOCK->password_dummy)(NULL, &why);
     *
     * *why is PICLOCK_ABI_OK when the work was done, PICLOCK_ABI_E_ARGUMENT
     * for a cost no password may ask, and PICLOCK_ABI_E_MEMORY. */
    int (*password_dummy)(const piclock_abi_cost *cost, int *why);

    /* Words for any answer above, and words of its own for any other
     * number. Never NULL. Not the caller's to free or to change. */
    const char *(*error_message)(int code);
} piclock_abi;

/* Whether a table has a member: for one added after the version a consumer
 * asked for. It is arithmetic on size and reads nothing past it. */
#define PICLOCK_ABI_HAS(table, member) \
    ((table)->size >= offsetof(piclock_abi, member) + sizeof((table)->member))

#ifdef __cplusplus
}
#endif

#endif
