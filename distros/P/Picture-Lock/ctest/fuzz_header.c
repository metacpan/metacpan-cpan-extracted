/* fuzz_header.c - the header of a locked file and what follows it.
 *
 * An input is put to the readers as it stands, which mostly ends at the
 * first check, since nobody who has not worked the checks out can get past
 * them. So it is put a second time MENDED, as someone who meant to change a
 * header would mend it: the name and the version are written in, and both
 * checks that anyone can work out are worked out again. What the readers
 * then say of it is held to what the format allows, and it is opened, with
 * pictures and clicks that are the driver's own and as many of each as the
 * bytes say it takes. Opening it twice must give one answer. */
#include "fuzz.h"

#include "piclock/blake2b.h"
#include "piclock/clicks.h"
#include "piclock/keys.h"
#include "piclock/random.h"

static const piclock_limits limits = { 8, 64, 1, 3, 1, 2, 16 };
static const piclock_cost cost = { 16, 1, 1 };

/* Picture i is offered the clicks from the i-th on, as many as it takes, so
 * the last picture of eight with sixteen clicks reads to the end of these. */
static const piclock_click offered[PICLOCK_PICTURES_MAX + PICLOCK_CLICKS_MAX] = {
    { 412, 96 }, { 1310, 540 }, { 88, 901 }, { 960, 333 }, { 1702, 77 }, { 200, 200 }, { 700, 700 }, { 1500, 900 },
    { 30, 40 }, { 500, 60 }, { 70, 800 }, { 900, 100 }, { 1100, 120 }, { 130, 1000 }, { 1500, 160 }, { 170, 580 },
    { 1800, 1000 }, { 620, 420 }, { 250, 950 }, { 1250, 250 }, { 1650, 650 }, { 350, 350 }, { 850, 850 }, { 1050, 50 }
};

static uint8_t hashes[PICLOCK_PICTURES_MAX][PICLOCK_HASH_BYTES];
static uint64_t drawn;

/* Bytes that are the same for the same input, where the engine asks for
 * random ones. */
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

static void set_of(piclock_picture *pictures, piclock_set *set, size_t count, const uint32_t *clicks,
                   int inside, int passphrase)
{
    static const uint8_t phrase[4] = { 'p', 'a', 's', 's' };
    size_t i;

    memset(set, 0, sizeof *set);
    for (i = 0; i < count; i++) {
        memset(pictures + i, 0, sizeof pictures[i]);
        pictures[i].image_hash = hashes[i];
        pictures[i].clicks     = offered + i;
        pictures[i].count      = clicks[i];
        pictures[i].radius     = 13;
        pictures[i].width      = 1920;
        pictures[i].height     = 1080;
        pictures[i].inside     = inside ? 100 + (uint32_t)i : 0;
    }
    set->pictures       = pictures;
    set->count          = count;
    set->holds          = PICLOCK_HOLDS_ANY;
    set->inside         = inside;
    set->passphrase     = passphrase ? phrase : NULL;
    set->passphrase_len = passphrase ? sizeof phrase : 0;
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    piclock_header_info old;
    piclock_front_info info;
    piclock_picture pictures[PICLOCK_PICTURES_MAX];
    piclock_secret secret;
    piclock_set set;
    uint8_t front[PICLOCK_FRONT_MAX], made[PICLOCK_FRONT_MAX];
    uint8_t master[PICLOCK_KEY_BYTES], again[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    uint64_t inside = 0;
    size_t more = 0, made_len = 0, len, i;
    int code, first, second;

    fuzz_ready();
    if (!hashes[0][0])
        for (i = 0; i < PICLOCK_PICTURES_MAX; i++)
            memset(hashes[i], (int)(0x51 + i), PICLOCK_HASH_BYTES);
    drawn = 0x20261129;
    piclock_set_random(counted);

    /* As it stands. */
    (void)piclock_header_read(data, size, &limits, &old);
    (void)piclock_front_more(data, size, &more);
    (void)piclock_front_read(data, size, &limits, &info);

    /* Mended. */
    memset(front, 0, sizeof front);
    memcpy(front, data, size < sizeof front ? size : sizeof front);
    memcpy(front, "PICLOCK\001", 8);
    hashed("piclock header", front, 299, front + 299);
    if (piclock_front_more(front, PICLOCK_HEADER_BYTES, &more) != PICLOCK_OK)
        return 0;
    if (more > PICLOCK_MORE_MAX)
        fuzz_broken("a header says more follows it than can follow any");
    len = PICLOCK_HEADER_BYTES + more;
    if (more)
        hashed("piclock more", front + PICLOCK_HEADER_BYTES, more - 8, front + len - 8);
    memset(&info, 0, sizeof info);
    code = piclock_front_read(front, len, &limits, &info);
    if (code != PICLOCK_OK)
        return 0;

    /* What a front that was read may say. */
    if (info.pictures < 1 || info.pictures > PICLOCK_PICTURES_MAX || info.more != more
        || info.holds < PICLOCK_HOLDS_DIRECTORY || info.holds > PICLOCK_HOLDS_BYTES)
        fuzz_broken("a front was read that takes no pictures or too many, or holds none of the three things");
    for (i = 0; i < info.pictures; i++) {
        if (info.clicks[i] < 1 || info.clicks[i] > PICLOCK_CLICKS_MAX || !piclock_radius_fits(info.radius[i]))
            fuzz_broken("a front was read with a picture of no clicks or too many, or a radius off the ladder");
        if (info.inside && (info.inside_len[i] < 1 || info.inside_len[i] > PICLOCK_INSIDE_ONE_MAX))
            fuzz_broken("a front was read with a picture inside of no bytes or of too many");
        inside += info.inside_len[i];
    }
    if (inside > PICLOCK_INSIDE_ALL_MAX || (!info.inside && inside))
        fuzz_broken("a front was read whose pictures inside are too many bytes, or are there where none are");

    /* Opened, with as many pictures and clicks as it says it takes. */
    set_of(pictures, &set, info.pictures, info.clicks, info.inside, info.passphrase);
    memset(master, 0, sizeof master);
    memset(again, 0, sizeof again);
    first  = piclock_front_open(front, len, &set, &limits, master, prefix);
    second = piclock_front_open(front, len, &set, &limits, again, prefix);
    if (first != second || memcmp(master, again, sizeof master) != 0)
        fuzz_broken("a front opened twice with the same pictures and clicks gave two answers");
    if (first != PICLOCK_OK && first != PICLOCK_E_UNLOCK && first != PICLOCK_E_COST && first != PICLOCK_E_MEMORY)
        fuzz_broken("a front that was read and offered what it takes answered something it has no reason to");

    /* The reader of old opens a header with no flags but the passphrase's, and must agree. */
    if (info.pictures == 1 && !info.inside && info.holds == PICLOCK_HOLDS_DIRECTORY) {
        memset(&secret, 0, sizeof secret);
        secret.image_hash     = hashes[0];
        secret.clicks         = offered;
        secret.count          = info.clicks[0];
        secret.passphrase     = set.passphrase;
        secret.passphrase_len = set.passphrase_len;
        memset(again, 0, sizeof again);
        second = piclock_header_open(front, PICLOCK_HEADER_BYTES, &secret, 1920, &limits, again, prefix);
        if (first != second || memcmp(master, again, sizeof master) != 0)
            fuzz_broken("the two ways of opening a plain header do not agree");
    }

    /* Made again for the same pictures, where it opened. */
    code = piclock_front_rekey(front, len, &set, &limits, &set, &cost, made, sizeof made, &made_len);
    if (first != PICLOCK_OK && code == PICLOCK_OK)
        fuzz_broken("a front that does not open was made again");
    if (code == PICLOCK_OK) {
        memset(again, 0, sizeof again);
        if (piclock_front_open(made, made_len, &set, &limits, again, prefix) != PICLOCK_OK
            || memcmp(master, again, sizeof master) != 0)
            fuzz_broken("a front made again does not open to the master key it had");
    }
    piclock_set_random(NULL);
    return 0;
}

#ifndef FUZZ_ENGINE

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    static const uint32_t one[1] = { 5 }, three[3] = { 3, 2, 4 }, eight[8] = { 1, 1, 1, 1, 1, 1, 1, 1 };
    piclock_picture pictures[PICLOCK_PICTURES_MAX];
    piclock_header_seed seed;
    piclock_set set;
    uint8_t front[PICLOCK_FRONT_MAX];
    size_t len = 0, i;
    int shape;

    for (i = 0; i < PICLOCK_PICTURES_MAX; i++)
        memset(hashes[i], (int)(0x51 + i), PICLOCK_HASH_BYTES);
    memset(seed.salt, 's', sizeof seed.salt);
    memset(seed.nonce, 'n', sizeof seed.nonce);
    memset(seed.prefix, 'p', sizeof seed.prefix);
    memset(seed.master, 'M', sizeof seed.master);
    for (shape = 0; shape < 8; shape++) {
        set_of(pictures, &set, shape < 3 ? 1 : shape < 6 ? 3 : 8, shape < 3 ? one : shape < 6 ? three : eight,
               shape == 2 || shape == 5 || shape == 7, shape == 1 || shape == 2 || shape == 4);
        set.holds = shape % 3;
        if (piclock_front_build(&set, &cost, &limits, &seed, front, sizeof front, &len) == PICLOCK_OK)
            emit(front, len);
    }
}

#endif
