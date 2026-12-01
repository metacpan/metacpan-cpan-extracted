#include "piclock/abi.h"

#include <string.h>

#include "piclock/piclock.h"
#include "piclock/clicks.h"
#include "piclock/image.h"
#include "piclock/keys.h"
#include "piclock/password.h"
#include "piclock/wipe.h"

/* piclock_abi.h spells out numbers that are the engine's, and a consumer was
 * compiled with them as they were on the day it was built. Where this does
 * not compile, a number of the engine's has moved: move it back, since no
 * consumer can be told. */
typedef char piclock_abi_numbers_are_the_engines[(
       PICLOCK_ABI_OK              == PICLOCK_OK
    && PICLOCK_ABI_E_ARGUMENT      == PICLOCK_E_ARGUMENT
    && PICLOCK_ABI_E_MEMORY        == PICLOCK_E_MEMORY
    && PICLOCK_ABI_E_RANDOM        == PICLOCK_E_RANDOM
    && PICLOCK_ABI_E_IMAGE         == PICLOCK_E_IMAGE
    && PICLOCK_ABI_E_FILE          == PICLOCK_E_FILE
    && PICLOCK_ABI_E_CLICK_COUNT   == PICLOCK_E_CLICK_COUNT
    && PICLOCK_ABI_E_CLICK_OUTSIDE == PICLOCK_E_CLICK_OUTSIDE
    && PICLOCK_ABI_E_CLICK_PLACES  == PICLOCK_E_CLICK_PLACES
    && PICLOCK_ABI_E_FORMAT        == PICLOCK_E_FORMAT
    && PICLOCK_ABI_E_UNLOCK        == PICLOCK_E_UNLOCK
    && PICLOCK_ABI_E_CLICK_TEXT    == PICLOCK_E_CLICK_TEXT
    && PICLOCK_ABI_E_VERSION       == PICLOCK_E_VERSION
    && PICLOCK_ABI_E_COST          == PICLOCK_E_COST
    && PICLOCK_ABI_HASH_BYTES      == PICLOCK_HASH_BYTES
    && PICLOCK_ABI_HASH_BYTES      == PICLOCK_IMAGE_HASH
    && PICLOCK_ABI_SIDE_MAX        == PICLOCK_SIDE_MAX
    && PICLOCK_ABI_CLICKS_MIN      == PICLOCK_CLICKS_MIN
    && PICLOCK_ABI_CLICKS_MAX      == PICLOCK_CLICKS_MAX
    && PICLOCK_ABI_STORED_ROOM     == PICLOCK_PASSWORD_MAX + 1) ? 1 : -1];

/* ---- what the password members share --------------------------------------- */

/* The cost a member works at: the one it was given, or a password's own. */
static void cost_from(const piclock_abi_cost *given, piclock_cost *out)
{
    if (!given) {
        piclock_password_cost(out);
        return;
    }
    out->memory_kib = given->memory_kib;
    out->passes     = given->passes;
    out->lanes      = given->lanes;
}

/* Whether an offer is one that can be acted on. */
static int offer_fits(const piclock_abi_offer *offer)
{
    return offer && offer->image_hash
        && (offer->clicks != NULL) != (offer->text != NULL)
        && offer->width >= 1 && offer->width <= PICLOCK_SIDE_MAX
        && offer->height >= 1 && offer->height <= PICLOCK_SIDE_MAX;
}

static uint32_t longer_of(const piclock_abi_offer *offer)
{
    return offer->width > offer->height ? offer->width : offer->height;
}

/* The clicks of an offer that fits, as the engine takes them, in held, which
 * has room for the most there may be and is cleared first, so that it never
 * holds what was on the stack before it. Says how many there are, which may be
 * more than held holds: a number of them that no string holds is passed on
 * as it is and is for the engine to refuse, and nothing of them is then
 * read, here or there. Returns 0 for text that is not clicks, AND THERE ARE
 * THEN NONE, which is such a number. */
static int offer_clicks(const piclock_abi_offer *offer, piclock_click *held, size_t *count)
{
    size_t i;

    *count = 0;
    memset(held, 0, PICLOCK_CLICKS_MAX * sizeof *held);
    if (offer->text)
        return piclock_clicks_parse(offer->text, offer->text_len, held,
                                    PICLOCK_CLICKS_MAX, count) == PICLOCK_OK;
    *count = offer->count;
    if (offer->count >= PICLOCK_CLICKS_MIN && offer->count <= PICLOCK_CLICKS_MAX)
        for (i = 0; i < offer->count; i++) {
            held[i].x = offer->clicks[i].x;
            held[i].y = offer->clicks[i].y;
        }
    return 1;
}

/* ---- a picture ------------------------------------------------------------- */

static int abi_picture_bytes(const void *bytes, size_t len,
                             uint8_t *hash, uint32_t *width, uint32_t *height)
{
    piclock_image_reader reader;
    piclock_image_info info;
    int code;

    if (!hash || !width || !height || (!bytes && len))
        return PICLOCK_E_ARGUMENT;
    piclock_image_begin(&reader);
    piclock_image_feed(&reader, (const uint8_t *)bytes, len);
    code = piclock_image_end(&reader, hash, &info);
    *width  = info.width;
    *height = info.height;
    return code;
}

static int abi_picture_file(const char *path,
                            uint8_t *hash, uint32_t *width, uint32_t *height)
{
    piclock_image_info info;
    int code;

    if (!path || !hash || !width || !height)
        return PICLOCK_E_ARGUMENT;
    code = piclock_image_file(path, hash, &info);
    if (code == PICLOCK_E_FILE || code == PICLOCK_E_MEMORY) {
        /* Neither means anything now. None of this touches errno. */
        memset(hash, 0, PICLOCK_IMAGE_HASH);
        info.width  = 0;
        info.height = 0;
    }
    *width  = info.width;
    *height = info.height;
    return code;
}

/* ---- a picture as a password ----------------------------------------------- */

static int abi_password_generate(const piclock_abi_offer *offer, const uint32_t *radius,
                                 const piclock_abi_cost *cost,
                                 char *out, size_t room, size_t *len)
{
    piclock_click held[PICLOCK_CLICKS_MAX];
    piclock_cost at;
    size_t count;
    int code = PICLOCK_OK;

    if (!out || !len || room < PICLOCK_ABI_STORED_ROOM || !offer_fits(offer))
        return PICLOCK_E_ARGUMENT;
    cost_from(cost, &at);
    if (!offer_clicks(offer, held, &count))
        code = PICLOCK_E_CLICK_TEXT;
    if (code == PICLOCK_OK)
        code = piclock_password_generate(offer->image_hash, held, count,
                                         radius ? *radius
                                                : piclock_clicks_default_radius(offer->width, offer->height),
                                         offer->width, offer->height, &at, NULL, out, len);
    piclock_wipe(held, sizeof held);
    return code;
}

/* Text that is not clicks is no clicks at all: a number of them that no
 * string holds. The engine spends a derivation on that and matches nothing,
 * as it does for any wrong number, and only then is the answer given its own
 * name. An answer that came at once would tell whoever sent the text that
 * the account is there: for one that is not, the caller runs
 * password_dummy, which takes its time. */
static int abi_password_validate(const char *stored, size_t stored_len,
                                 const piclock_abi_offer *offer, int *why)
{
    piclock_click held[PICLOCK_CLICKS_MAX];
    size_t count;
    int code = PICLOCK_E_ARGUMENT, clicks;

    if (offer_fits(offer)) {
        clicks = offer_clicks(offer, held, &count);
        code = piclock_password_validate(stored, stored_len, offer->image_hash, held,
                                         count, longer_of(offer), NULL);
        if (!clicks && code == PICLOCK_E_UNLOCK)
            code = PICLOCK_E_CLICK_TEXT;
        piclock_wipe(held, sizeof held);
    }
    if (why)
        *why = code;
    return code == PICLOCK_OK;
}

static int abi_password_needs_rehash(const char *stored, size_t stored_len,
                                     const piclock_abi_cost *wanted)
{
    piclock_cost at;

    cost_from(wanted, &at);
    return piclock_password_stale(stored, stored_len, &at, NULL);
}

static int abi_password_rehash(const char *stored, size_t stored_len,
                               const piclock_abi_offer *offer, const piclock_abi_cost *cost,
                               char *out, size_t room, size_t *len)
{
    piclock_click held[PICLOCK_CLICKS_MAX];
    piclock_cost at;
    size_t count;
    int code, clicks;

    /* A NULL out or len is the engine's to refuse, which it does before it
     * looks at anything else. */
    if (room < PICLOCK_ABI_STORED_ROOM || !offer_fits(offer))
        return PICLOCK_E_ARGUMENT;
    cost_from(cost, &at);
    clicks = offer_clicks(offer, held, &count);
    code = piclock_password_rehash(stored, stored_len, offer->image_hash, held,
                                   count, longer_of(offer), &at, NULL, out, len);
    if (!clicks && code == PICLOCK_E_UNLOCK)
        code = PICLOCK_E_CLICK_TEXT;
    piclock_wipe(held, sizeof held);
    return code;
}

static int abi_password_dummy(const piclock_abi_cost *cost, int *why)
{
    piclock_cost at;
    int code;

    cost_from(cost, &at);
    code = piclock_password_dummy(&at, NULL);
    if (why)
        *why = code;
    return 0;
}

/* ---- the table ------------------------------------------------------------- */

/* In the order of the structure, which is the order they were added in and
 * never changes. A new member goes at the end of both. */
static const piclock_abi table = {
    PICLOCK_ABI_VERSION,
    (uint32_t)sizeof(piclock_abi),
    abi_picture_bytes,
    abi_picture_file,
    abi_password_generate,
    abi_password_validate,
    abi_password_needs_rehash,
    abi_password_rehash,
    abi_password_dummy,
    piclock_error_message
};

const piclock_abi *piclock_abi_table(void)
{
    return &table;
}
