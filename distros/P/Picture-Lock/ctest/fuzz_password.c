/* fuzz_password.c - the stored password and the two other things read as
 * text: clicks, and the letters a stored string keeps its bytes in.
 *
 * An input is put to each as it stands. A stored string that is read is
 * held to what its reader says of it, and then put to a login, which must
 * refuse for the reason the reader gave where the reader refused. Letters
 * that decode must be the letters their bytes encode to, since a stored
 * string has one spelling. */
#include "fuzz.h"

#include "piclock/base64.h"
#include "piclock/clicks.h"
#include "piclock/keys.h"
#include "piclock/password.h"

static const piclock_limits limits = { 8, 64, 1, 2, 1, 1, 16 };

static const piclock_click offered[PICLOCK_CLICKS_MAX] = {
    { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 }, { 200, 200 }, { 700, 700 }, { 1500, 900 },
    { 30, 40 }, { 50, 60 }, { 70, 80 }, { 90, 100 }, { 110, 120 }, { 130, 140 }, { 150, 160 }, { 170, 180 }
};

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    static const piclock_cost wanted = { 16, 1, 1 };
    piclock_password_info info;
    piclock_click clicks[PICLOCK_CLICKS_MAX + 1];
    uint8_t hash[PICLOCK_HASH_BYTES], decoded[768];
    char again[1025];
    const char *text = (const char *)data;
    size_t count = 0, out_len, i;
    int code, login;

    fuzz_ready();
    memset(hash, 0x5A, sizeof hash);
    memset(&info, 0, sizeof info);
    code = piclock_password_read(text, size, &limits, &info);
    if (code == PICLOCK_OK && (info.count < PICLOCK_CLICKS_MIN || info.count > PICLOCK_CLICKS_MAX
                               || !piclock_radius_fits(info.radius) || !piclock_cost_fits(&info.cost, &limits)))
        fuzz_broken("a stored string was read that says what no stored string may");
    (void)piclock_password_stale(text, size, &wanted, &limits);
    login = piclock_password_validate(text, size, hash, offered, code == PICLOCK_OK ? info.count : 5, 1920, &limits);
    if (code != PICLOCK_OK && login != code)
        fuzz_broken("a login with a string that cannot be read was not refused for the reason the reader gave");
    if (code == PICLOCK_OK && login != PICLOCK_OK && login != PICLOCK_E_UNLOCK && login != PICLOCK_E_MEMORY)
        fuzz_broken("a login with a string that can be read answered something other than yes, no or no memory");

    /* Clicks as text. */
    code = piclock_clicks_parse(text, size, clicks, PICLOCK_CLICKS_MAX + 1, &count);
    if (code == PICLOCK_OK)
        for (i = 0; i < count && i <= PICLOCK_CLICKS_MAX; i++)
            if (clicks[i].x < 0 || clicks[i].y < 0)
                fuzz_broken("text was read as a click that is before the picture's corner");

    /* The letters of a stored string: one spelling for each run of bytes. */
    if (size >= 2 && size <= sizeof again - 1) {
        out_len = size * 3 / 4;
        if (piclock_base64url_decode(text, size, decoded, out_len) == PICLOCK_OK) {
            piclock_base64url_encode(decoded, out_len, again);
            if (memcmp(again, text, size) != 0)
                fuzz_broken("letters were decoded that are not the letters their bytes are written in");
        }
    }
    return 0;
}

#ifndef FUZZ_ENGINE

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    static const char clicks_text[] = "412,96 1310,540 88,901 960,333 1702,77";
    static const piclock_cost cost = { 16, 1, 1 };
    uint8_t hash[PICLOCK_HASH_BYTES];
    char stored[1024];
    size_t len = 0, count;

    memset(hash, 0x5A, sizeof hash);
    for (count = PICLOCK_CLICKS_MIN; count <= PICLOCK_CLICKS_MAX; count += 6)
        if (piclock_password_generate(hash, offered, count, 13, 1920, 1080, &cost, &limits, stored, &len) == PICLOCK_OK)
            emit((const uint8_t *)stored, len);
    emit((const uint8_t *)clicks_text, sizeof clicks_text - 1);
    emit((const uint8_t *)"c29tZSBieXRlcw", 14);
}

#endif
