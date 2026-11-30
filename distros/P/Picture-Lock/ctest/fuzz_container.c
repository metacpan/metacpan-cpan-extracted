/* fuzz_container.c - a whole locked file, made here and then changed.
 *
 * The parts of a locked file that are behind its key cannot be reached by
 * changing bytes blindly. So the first bytes of an input choose a file and
 * the driver makes it, in memory: how many pictures, how many clicks on
 * each, whether the pictures go inside and whether there is a passphrase,
 * with the rest of the input as what is locked. Then it holds the engine to
 * what a locked file promises:
 *
 *   it opens with what locked it, to the bytes that were locked
 *   with any one byte of it changed it does not open
 *   cut short anywhere it does not open
 *   it says of itself what was chosen, and gives out the pictures it has
 *
 * And the input is also put to the readers as it stands and mended, as a
 * file a stranger wrote. */
#include "fuzz.h"

#include "piclock/blake2b.h"
#include "piclock/container.h"
#include "piclock/image.h"
#include "piclock/keys.h"
#include "piclock/random.h"

static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
static const piclock_cost cost = { 16, 1, 1 };

#define CHOICES 20
#define DATA_MOST 6000

static uint8_t pictures_bytes[PICLOCK_PICTURES_MAX][40];
static size_t  pictures_len[PICLOCK_PICTURES_MAX];
static uint8_t hashes[PICLOCK_PICTURES_MAX][PICLOCK_HASH_BYTES];
static uint64_t drawn;

static int counted(void *buf, size_t len)
{
    uint8_t *out = (uint8_t *)buf;
    size_t i;

    for (i = 0; i < len; i++) {
        drawn = drawn * 6364136223846793005ULL + 1442695040888963407ULL;
        out[i] = (uint8_t)(drawn >> 56);
    }
    return PICLOCK_OK;
}

/* Eight pictures: the start of a PNG, 1920 by 1080, and a byte that tells
 * them apart. */
static void pictures_made(void)
{
    static const uint8_t head[24] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R',
                                      0, 0, 7, 128, 0, 0, 4, 56 };
    piclock_image_reader reader;
    piclock_image_info info;
    size_t i;

    if (pictures_len[0])
        return;
    for (i = 0; i < PICLOCK_PICTURES_MAX; i++) {
        memcpy(pictures_bytes[i], head, sizeof head);
        memset(pictures_bytes[i] + sizeof head, (int)('a' + i), 6 + i);
        pictures_len[i] = sizeof head + 6 + i;
        piclock_image_begin(&reader);
        piclock_image_feed(&reader, pictures_bytes[i], pictures_len[i]);
        if (piclock_image_end(&reader, hashes[i], &info) != PICLOCK_OK)
            fuzz_broken("the driver's own pictures have no size");
    }
}

static void hashed(const char *name, const uint8_t *bytes, size_t len, uint8_t *out)
{
    piclock_blake2b_state state;
    uint8_t personal[16];

    memset(personal, 0, sizeof personal);
    memcpy(personal, name, strlen(name));
    piclock_blake2b_init(&state, 8, NULL, 0, NULL, personal);
    piclock_blake2b_update(&state, bytes, len);
    piclock_blake2b_final(&state, out);
}

/* A file a stranger wrote: put to everything that reads one. */
static void stranger(const uint8_t *file, size_t len, const piclock_set *offer)
{
    piclock_front_info info;
    piclock_report report;
    uint8_t *got[PICLOCK_PICTURES_MAX];
    size_t got_len[PICLOCK_PICTURES_MAX], count = 0, i;
    uint64_t length = 0;

    (void)piclock_info_set(NULL, file, len, &limits, &info, &length);
    memset(got, 0, sizeof got);
    if (piclock_pictures(NULL, file, len, &limits, got, got_len, &count) == PICLOCK_OK)
        for (i = 0; i < count; i++)
            piclock_free(got[i]);
    (void)piclock_verify_set(NULL, file, len, offer, &limits, NULL, NULL, &report);
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    piclock_click clicks[PICLOCK_PICTURES_MAX][PICLOCK_CLICKS_MAX], run[PICLOCK_PICTURES_MAX * PICLOCK_CLICKS_MAX];
    piclock_picture pictures[PICLOCK_PICTURES_MAX], alone[PICLOCK_PICTURES_MAX];
    piclock_set set, offer;
    piclock_what what;
    piclock_report report;
    piclock_front_info info;
    const uint8_t *inside[PICLOCK_PICTURES_MAX];
    uint8_t *locked = NULL, *copy, *back = NULL, *got[PICLOCK_PICTURES_MAX], *mended;
    size_t got_len[PICLOCK_PICTURES_MAX], locked_len = 0, back_len = 0, count, i, k, all = 0, at, cut, more = 0;
    uint64_t length = 0, state;
    static const uint8_t phrase[5] = { 'a', ' ', 'k', 'e', 'y' };
    const uint8_t *payload = size > CHOICES ? data + CHOICES : data + size;
    size_t payload_len = size > CHOICES ? size - CHOICES : 0;
    int baked = fuzz_byte(data, size, 1) & 1, phrased = (fuzz_byte(data, size, 1) >> 1) & 1;
    int as_run = (fuzz_byte(data, size, 1) >> 2) & 1, code;

    fuzz_ready();
    pictures_made();
    drawn = 0x16 + fuzz_byte(data, size, 2);
    piclock_set_random(counted);
    if (payload_len > DATA_MOST)
        payload_len = DATA_MOST;

    /* The file that the first bytes choose. */
    count = (size_t)(fuzz_byte(data, size, 0) & 7) + 1;
    state = 0x9E3779B97F4A7C15ULL ^ fuzz_byte(data, size, 3);
    memset(&set, 0, sizeof set);
    for (i = 0; i < count; i++) {
        memset(pictures + i, 0, sizeof pictures[i]);
        pictures[i].count = (size_t)(fuzz_byte(data, size, 4 + i) % 6) + 1;
        for (k = 0; k < pictures[i].count; k++) {
            state = state * 6364136223846793005ULL + 1442695040888963407ULL;
            clicks[i][k].x = (int64_t)((state >> 33) % 1920);
            clicks[i][k].y = (int64_t)((state >> 12) % 1080);
            run[all++] = clicks[i][k];
        }
        pictures[i].image_hash = hashes[i];
        pictures[i].clicks     = clicks[i];
        pictures[i].radius     = 13;
        pictures[i].width      = 1920;
        pictures[i].height     = 1080;
        pictures[i].inside     = baked ? (uint32_t)pictures_len[i] : 0;
        inside[i]              = pictures_bytes[i];
    }
    set.pictures       = pictures;
    set.count          = count;
    set.inside         = baked;
    set.passphrase     = phrased ? phrase : NULL;
    set.passphrase_len = phrased ? sizeof phrase : 0;
    set.holds          = PICLOCK_HOLDS_ANY;

    /* What opens it: the same, or clicks alone where the pictures are
     * inside, on each picture or as one run. */
    offer = set;
    if (baked) {
        memset(alone, 0, sizeof alone);
        for (i = 0; i < count; i++) {
            alone[i].clicks = clicks[i];
            alone[i].count  = pictures[i].count;
        }
        offer.pictures = alone;
        if (as_run) {
            alone[0].clicks = run;
            alone[0].count  = all;
            offer.count     = 1;
            offer.run       = 1;
        }
    }

    /* A stranger's file, as it stands and mended. */
    stranger(payload, payload_len, &offer);
    mended = (uint8_t *)malloc(payload_len + PICLOCK_FRONT_MAX);
    if (mended) {
        memset(mended, 0, payload_len + PICLOCK_FRONT_MAX);
        memcpy(mended, payload, payload_len);
        memcpy(mended, "PICLOCK\001", 8);
        hashed("piclock header", mended, 299, mended + 299);
        if (piclock_front_more(mended, PICLOCK_HEADER_BYTES, &more) == PICLOCK_OK && more >= 8)
            hashed("piclock more", mended + PICLOCK_HEADER_BYTES, more - 8, mended + PICLOCK_HEADER_BYTES + more - 8);
        stranger(mended, payload_len + PICLOCK_FRONT_MAX, &offer);
        free(mended);
    }

    /* Made. A set that is no set is refused for that, and that is all. */
    memset(&what, 0, sizeof what);
    what.holds = PICLOCK_HOLDS_BYTES;
    what.bytes = payload;
    what.len   = payload_len;
    code = piclock_lock_set(&what, NULL, &set, baked ? inside : NULL, &cost, &limits, NULL, &locked, &locked_len, &report);
    if (code != PICLOCK_OK) {
        if (code != PICLOCK_E_CLICK_COUNT && code != PICLOCK_E_CLICK_PLACES && code != PICLOCK_E_CLICKS_INSIDE
            && code != PICLOCK_E_MEMORY)
            fuzz_broken("a lock refused a set for something other than its clicks");
        piclock_set_random(NULL);
        return 0;
    }

    /* It opens with what locked it, to the bytes that were locked. */
    offer.holds = PICLOCK_HOLDS_BYTES;
    if (piclock_unlock_set(NULL, locked, locked_len, NULL, &offer, &limits, NULL, NULL, &back, &back_len, &report) != PICLOCK_OK
        || back_len != payload_len || memcmp(back, payload, payload_len) != 0)
        fuzz_broken("a file that was just locked did not open to what was locked");
    piclock_free(back);
    offer.holds = PICLOCK_HOLDS_ANY;

    /* It says of itself what was chosen, and gives out the pictures it has. */
    if (piclock_info_set(NULL, locked, locked_len, &limits, &info, &length) != PICLOCK_OK || length != locked_len
        || info.holds != PICLOCK_HOLDS_BYTES || info.pictures != count || !info.inside != !baked
        || !info.passphrase != !phrased)
        fuzz_broken("a locked file does not say of itself what it was made as");
    memset(got, 0, sizeof got);
    if (piclock_pictures(NULL, locked, locked_len, &limits, got, got_len, &k) != PICLOCK_OK || k != (baked ? count : 0))
        fuzz_broken("a locked file does not give out the pictures it has");
    for (i = 0; i < k; i++) {
        if (got_len[i] != pictures_len[i] || memcmp(got[i], pictures_bytes[i], got_len[i]) != 0)
            fuzz_broken("a picture came out of a locked file that is not the picture that went in");
        piclock_free(got[i]);
    }

    /* With one byte changed, and cut short, it does not open. */
    copy = (uint8_t *)malloc(locked_len);
    if (copy) {
        memcpy(copy, locked, locked_len);
        at = ((size_t)fuzz_byte(data, size, 12) | ((size_t)fuzz_byte(data, size, 13) << 8)
              | ((size_t)fuzz_byte(data, size, 14) << 16)) % locked_len;
        copy[at] ^= (uint8_t)(fuzz_byte(data, size, 15) | 1);
        if (piclock_verify_set(NULL, copy, locked_len, &offer, &limits, NULL, NULL, &report) == PICLOCK_OK)
            fuzz_broken("a locked file with one byte changed opened");
        stranger(copy, locked_len, &offer);
        free(copy);
    }
    cut = ((size_t)fuzz_byte(data, size, 16) | ((size_t)fuzz_byte(data, size, 17) << 8)
           | ((size_t)fuzz_byte(data, size, 18) << 16)) % locked_len;
    copy = (uint8_t *)malloc(cut ? cut : 1);
    if (copy) {
        memcpy(copy, locked, cut);
        if (piclock_verify_set(NULL, copy, cut, &offer, &limits, NULL, NULL, &report) == PICLOCK_OK)
            fuzz_broken("a locked file that was cut short opened");
        free(copy);
    }
    piclock_free(locked);
    piclock_set_random(NULL);
    return 0;
}

#ifndef FUZZ_ENGINE

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    static const char held[] = "what is held, and enough of it that a byte of it can be changed: "
                               "the quick brown fox jumps over the lazy dog";
    uint8_t seed[CHOICES + sizeof held];
    unsigned shape;

    /* One picture to eight, with the pictures outside and inside, with a
     * passphrase and with none, and the clicks alone both ways. */
    for (shape = 0; shape < 16; shape++) {
        memset(seed, 0, sizeof seed);
        seed[0]  = (uint8_t)(shape % 8);
        seed[1]  = (uint8_t)(shape >> 1);
        seed[2]  = (uint8_t)shape;
        seed[3]  = (uint8_t)(shape * 7);
        memset(seed + 4, 3, 8);
        seed[12] = (uint8_t)(shape * 53);
        seed[13] = (uint8_t)shape;
        seed[15] = 0x10;
        seed[16] = (uint8_t)(shape * 29);
        seed[17] = 1;
        memcpy(seed + CHOICES, held, sizeof held);
        emit(seed, sizeof seed);
    }
}

#endif
