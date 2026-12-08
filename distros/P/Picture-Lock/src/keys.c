#include "piclock/keys.h"

#include <string.h>

#include "piclock/piclock.h"
#include "piclock/argon2id.h"
#include "piclock/blake2b.h"
#include "piclock/random.h"
#include "piclock/wipe.h"
#include "piclock/xchacha20poly1305.h"

/* Where each field of the header starts. Everything before AT_CHECK is what
 * the key check is worked out over, everything before AT_SEALED is the
 * associated data of the seal, and everything before AT_SUM is what the
 * check at the end covers. */
enum {
    AT_VERSION = 7,
    AT_FLAGS   = 8,
    AT_MEMORY  = 12,
    AT_PASSES  = 16,
    AT_LANES   = 20,
    AT_RADIUS  = 24,
    AT_COUNT   = 28,
    AT_SALT    = 32,
    AT_OFFSETS = 48,
    AT_PREFIX  = 176,
    AT_NONCE   = 195,
    AT_CHECK   = 219,
    AT_SEALED  = 251,
    AT_TAG     = 283,
    AT_SUM     = 299
};

#define SUM_BYTES       8
#define FLAG_PASSPHRASE UINT32_C(1)

/* What a new header draws at random. */
#define DRAW_SALT   1U
#define DRAW_NONCE  2U
#define DRAW_PREFIX 4U
#define DRAW_MASTER 8U
#define DRAW_ALL    (DRAW_SALT | DRAW_NONCE | DRAW_PREFIX | DRAW_MASTER)

static const uint8_t magic[7] = { 'P', 'I', 'C', 'L', 'O', 'C', 'K' };

static const piclock_limits container_limits = { 8192, 4194304, 1, 64, 1, 16, 16 };

/* The public part of a header. */
typedef struct {
    uint32_t flags;
    piclock_cost cost;
    uint32_t radius;
    uint32_t count;
    piclock_offset offsets[PICLOCK_SLOTS];
} public_part;

static uint32_t load32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static void store32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

const piclock_limits *piclock_container_limits(void)
{
    return &container_limits;
}

void piclock_container_cost(piclock_cost *cost)
{
    cost->memory_kib = 262144;
    cost->passes     = 3;
    cost->lanes      = 1;
}

int piclock_limits_fit(const piclock_limits *limits)
{
    return limits->memory_min <= limits->memory_max && limits->memory_min >= 8
        && limits->passes_min <= limits->passes_max && limits->passes_min >= 1
        && limits->lanes_min <= limits->lanes_max && limits->lanes_min >= 1
        && limits->lanes_max <= PICLOCK_ARGON2_LANES_MAX
        && limits->cells >= 1;
}

int piclock_cost_fits(const piclock_cost *cost, const piclock_limits *limits)
{
    return cost->memory_kib >= limits->memory_min && cost->memory_kib <= limits->memory_max
        && cost->passes >= limits->passes_min && cost->passes <= limits->passes_max
        && cost->lanes >= limits->lanes_min && cost->lanes <= limits->lanes_max
        && cost->passes >= 1
        && cost->lanes >= 1 && cost->lanes <= PICLOCK_ARGON2_LANES_MAX
        && cost->memory_kib / 8 >= cost->lanes;
}

int piclock_radius_fits(uint32_t radius)
{
    uint32_t side;

    if (radius > PICLOCK_RADIUS_TOP)
        return 0;
    for (side = 2 * radius + 1; side % 3 == 0; side /= 3)
        ;
    return side == 1;
}

int piclock_cells_fit(uint32_t radius, uint32_t longer, const piclock_limits *limits)
{
    return (uint64_t)(2 * (uint64_t)radius + 1) * limits->cells <= longer;
}

static int passphrase_fits(const piclock_secret *secret)
{
    return !secret->passphrase
        || (secret->passphrase_len >= 1 && secret->passphrase_len <= PICLOCK_PASSPHRASE_MAX);
}

static int side_fits(uint32_t side)
{
    return side >= 1 && side <= PICLOCK_SIDE_MAX;
}

/* BLAKE2b under a personalisation, with or without a key, over a message
 * that may be empty. */
static void hashed(const uint8_t *key, size_t key_len, const char *purpose,
                   const uint8_t *message, size_t len, uint8_t *out, size_t out_len)
{
    piclock_blake2b_state state;
    uint8_t personal[PICLOCK_BLAKE2B_PERSONAL];

    memset(personal, 0, sizeof personal);
    memcpy(personal, purpose, strlen(purpose));
    (void)piclock_blake2b_init(&state, out_len, key, key_len, NULL, personal);
    if (len)
        piclock_blake2b_update(&state, message, len);
    piclock_blake2b_final(&state, out);
}

/* A key from a key. */
static void subkey(const uint8_t key[PICLOCK_KEY_BYTES], const char *purpose,
                   const uint8_t *message, size_t len, uint8_t out[PICLOCK_KEY_BYTES])
{
    hashed(key, PICLOCK_KEY_BYTES, purpose, message, len, out, PICLOCK_KEY_BYTES);
}

/* The check at the end of a header: of everything before it, with no key,
 * so that anyone can work it out. */
static void header_sum(const uint8_t *header, uint8_t out[SUM_BYTES])
{
    hashed(NULL, 0, "piclock header", header, AT_SUM, out, SUM_BYTES);
}

static PICLOCK_NOINLINE int unlock_key_work(piclock_purpose purpose,
                                            const uint8_t *encoded, size_t encoded_len,
                                            const uint8_t *passphrase, size_t passphrase_len,
                                            const uint8_t image_hash[PICLOCK_HASH_BYTES],
                                            const uint8_t salt[PICLOCK_SALT_BYTES],
                                            const piclock_cost *cost,
                                            const uint8_t *bound, size_t bound_len,
                                            uint8_t key[PICLOCK_KEY_BYTES])
{
    static const char *const context[2] = { "piclock 1 container", "piclock 1 password" };
    uint8_t password[PICLOCK_CLICKS_ENCODED_MAX + 4 + PICLOCK_PASSPHRASE_MAX];
    uint8_t data[32 + PICLOCK_BOUND_MAX];
    uint8_t made[PICLOCK_KEY_BYTES];
    piclock_argon2_in in;
    size_t len, data_len;
    int code;

    if (!encoded || !image_hash || !salt || !cost || !key
        || (purpose != PICLOCK_FOR_CONTAINER && purpose != PICLOCK_FOR_PASSWORD)
        || encoded_len < PICLOCK_CLICKS_ENCODED(PICLOCK_CLICKS_MIN)
        || encoded_len > PICLOCK_CLICKS_ENCODED_MAX
        || (encoded_len - PICLOCK_CLICKS_ENCODED(0)) % 8 != 0
        || (passphrase && (passphrase_len < 1 || passphrase_len > PICLOCK_PASSPHRASE_MAX))
        || (bound ? bound_len > PICLOCK_BOUND_MAX : bound_len != 0))
        return PICLOCK_E_ARGUMENT;

    /* The click bytes say how long they are, so what follows them cannot be
     * taken for part of them, and a passphrase carries its own length. */
    memcpy(password, encoded, encoded_len);
    len = encoded_len;
    if (passphrase) {
        store32(password + len, (uint32_t)passphrase_len);
        len += 4;
        memcpy(password + len, passphrase, passphrase_len);
        len += passphrase_len;
    }

    /* What the key is for, then what is bound to it. The first is of one
     * length for each purpose, so the two cannot run into each other. */
    data_len = strlen(context[purpose]);
    memcpy(data, context[purpose], data_len);
    if (bound_len) {
        memcpy(data + data_len, bound, bound_len);
        data_len += bound_len;
    }

    memset(&in, 0, sizeof in);
    in.memory_kib   = cost->memory_kib;
    in.passes       = cost->passes;
    in.lanes        = cost->lanes;
    in.password     = password;
    in.password_len = len;
    in.salt         = salt;
    in.salt_len     = PICLOCK_SALT_BYTES;
    in.secret       = image_hash;
    in.secret_len   = PICLOCK_HASH_BYTES;
    in.data         = data;
    in.data_len     = data_len;
    code = piclock_argon2id(&in, made, sizeof made);
    if (code == PICLOCK_OK)
        memcpy(key, made, sizeof made);
    piclock_wipe(password, sizeof password);
    piclock_wipe(made, sizeof made);
    return code;
}

int piclock_unlock_key(piclock_purpose purpose,
                       const uint8_t *encoded, size_t encoded_len,
                       const uint8_t *passphrase, size_t passphrase_len,
                       const uint8_t image_hash[PICLOCK_HASH_BYTES],
                       const uint8_t salt[PICLOCK_SALT_BYTES],
                       const piclock_cost *cost,
                       const uint8_t *bound, size_t bound_len,
                       uint8_t key[PICLOCK_KEY_BYTES])
{
    int code = unlock_key_work(purpose, encoded, encoded_len, passphrase, passphrase_len, image_hash, salt, cost, bound, bound_len, key);

    piclock_wipe_stack();
    return code;
}

/* The public part of a header, or why it is not one. The cost is read and
 * not judged here: whether it is one this reader will pay is the caller's
 * to ask. Nothing here looks at a secret or allocates. */
static int read_public(const uint8_t *header, size_t len, public_part *out)
{
    uint8_t sum[SUM_BYTES];
    uint32_t side;
    size_t i;

    if (len < sizeof magic + 1 || memcmp(header, magic, sizeof magic) != 0)
        return PICLOCK_E_FORMAT;
    if (header[AT_VERSION] != PICLOCK_HEADER_VERSION)
        return PICLOCK_E_VERSION;
    if (len != PICLOCK_HEADER_BYTES)
        return PICLOCK_E_DAMAGED;
    header_sum(header, sum);
    if (memcmp(sum, header + AT_SUM, SUM_BYTES) != 0)
        return PICLOCK_E_DAMAGED;

    out->flags = load32(header + AT_FLAGS);
    if (out->flags > FLAG_PASSPHRASE)
        return PICLOCK_E_VERSION;
    out->cost.memory_kib = load32(header + AT_MEMORY);
    out->cost.passes     = load32(header + AT_PASSES);
    out->cost.lanes      = load32(header + AT_LANES);
    out->radius          = load32(header + AT_RADIUS);
    out->count           = load32(header + AT_COUNT);
    if (!piclock_radius_fits(out->radius)
        || out->count < PICLOCK_CLICKS_MIN || out->count > PICLOCK_CLICKS_MAX)
        return PICLOCK_E_FORMAT;
    side = 2 * out->radius + 1;
    for (i = 0; i < PICLOCK_SLOTS; i++) {
        out->offsets[i].x = load32(header + AT_OFFSETS + 8 * i);
        out->offsets[i].y = load32(header + AT_OFFSETS + 8 * i + 4);
        if (i < out->count
                ? out->offsets[i].x >= side || out->offsets[i].y >= side
                : out->offsets[i].x != 0 || out->offsets[i].y != 0)
            return PICLOCK_E_FORMAT;
    }
    return PICLOCK_OK;
}

/* Draws in this order, which a test with a scripted source leans on: the
 * salt, the nonce, the prefix, the master key. */
static int draw(piclock_header_seed *seed, unsigned what)
{
    int code = PICLOCK_OK;

    if (what & DRAW_SALT)
        code = piclock_random(seed->salt, sizeof seed->salt);
    if (code == PICLOCK_OK && (what & DRAW_NONCE))
        code = piclock_random(seed->nonce, sizeof seed->nonce);
    if (code == PICLOCK_OK && (what & DRAW_PREFIX))
        code = piclock_random(seed->prefix, sizeof seed->prefix);
    if (code == PICLOCK_OK && (what & DRAW_MASTER))
        code = piclock_random(seed->master, sizeof seed->master);
    return code;
}

/* What can be refused about a new header before a click is looked at. */
static int new_fits(const piclock_secret *secret, uint32_t radius, uint32_t width, uint32_t height,
                    const piclock_cost *cost, const piclock_limits *limits)
{
    return passphrase_fits(secret) && piclock_cost_fits(cost, limits)
        && piclock_radius_fits(radius) && side_fits(width) && side_fits(height)
        && piclock_cells_fit(radius, width > height ? width : height, limits);
}

/* The clicks of a new header enrolled: held to the picture they were made
 * on, and then encoded on the largest picture there is, so that no key
 * holds the picture's size. The offsets are the same either way. */
static int enrol(const piclock_secret *secret, uint32_t radius, uint32_t width, uint32_t height,
                 piclock_offset *offsets, uint8_t *encoded)
{
    int code = piclock_clicks_enrol(secret->clicks, secret->count, width, height, radius,
                                    offsets, encoded);

    if (code == PICLOCK_OK)
        code = piclock_clicks_enrol(secret->clicks, secret->count, PICLOCK_SIDE_MAX,
                                    PICLOCK_SIDE_MAX, radius, offsets, encoded);
    return code;
}

/* Whether every click is on a picture of this size. */
static int on_picture(const piclock_secret *secret, uint32_t width, uint32_t height)
{
    size_t i;

    for (i = 0; i < secret->count; i++)
        if (secret->clicks[i].x < 0 || secret->clicks[i].x >= (int64_t)width
            || secret->clicks[i].y < 0 || secret->clicks[i].y >= (int64_t)height)
            return 0;
    return 1;
}

/* The one place a header is written: from clicks already enrolled, or kept
 * from an older header. */
static int assemble(const piclock_secret *secret, uint32_t radius, const piclock_cost *cost,
                    const piclock_offset *offsets, const uint8_t *encoded,
                    const piclock_header_seed *seed, uint8_t *header)
{
    uint8_t made[PICLOCK_HEADER_BYTES];
    uint8_t unlock[PICLOCK_KEY_BYTES], wrap[PICLOCK_KEY_BYTES];
    size_t i;
    int code;

    memset(made, 0, sizeof made);
    memcpy(made, magic, sizeof magic);
    made[AT_VERSION] = PICLOCK_HEADER_VERSION;
    store32(made + AT_FLAGS, secret->passphrase ? FLAG_PASSPHRASE : 0);
    store32(made + AT_MEMORY, cost->memory_kib);
    store32(made + AT_PASSES, cost->passes);
    store32(made + AT_LANES, cost->lanes);
    store32(made + AT_RADIUS, radius);
    store32(made + AT_COUNT, (uint32_t)secret->count);
    memcpy(made + AT_SALT, seed->salt, PICLOCK_SALT_BYTES);
    for (i = 0; i < secret->count; i++) {
        store32(made + AT_OFFSETS + 8 * i, offsets[i].x);
        store32(made + AT_OFFSETS + 8 * i + 4, offsets[i].y);
    }
    memcpy(made + AT_PREFIX, seed->prefix, PICLOCK_PREFIX_BYTES);
    memcpy(made + AT_NONCE, seed->nonce, PICLOCK_NONCE_BYTES);

    code = piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, PICLOCK_CLICKS_ENCODED(secret->count),
                              secret->passphrase, secret->passphrase_len,
                              secret->image_hash, seed->salt, cost, NULL, 0, unlock);
    if (code == PICLOCK_OK) {
        subkey(unlock, "piclock wrap", NULL, 0, wrap);
        subkey(unlock, "piclock check", made, AT_CHECK, made + AT_CHECK);
        code = piclock_aead_seal(made + AT_SEALED, made + AT_TAG, seed->master, PICLOCK_KEY_BYTES,
                                 made, AT_SEALED, made + AT_NONCE, wrap);
    }
    if (code == PICLOCK_OK) {
        header_sum(made, made + AT_SUM);
        memcpy(header, made, sizeof made);
    }
    piclock_wipe(unlock, sizeof unlock);
    piclock_wipe(wrap, sizeof wrap);
    piclock_wipe(made, sizeof made);
    return code;
}

static int build(const piclock_secret *secret, uint32_t radius, uint32_t width, uint32_t height,
                 const piclock_cost *cost, const piclock_limits *limits,
                 piclock_header_seed *seed, unsigned what, uint8_t *header)
{
    piclock_offset offsets[PICLOCK_SLOTS];
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    int code;

    if (!secret || !cost || !seed || !header || !secret->image_hash || !secret->clicks)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    if (!piclock_limits_fit(limits) || !new_fits(secret, radius, width, height, cost, limits))
        return PICLOCK_E_ARGUMENT;

    code = enrol(secret, radius, width, height, offsets, encoded);
    if (code == PICLOCK_OK)
        code = draw(seed, what);
    if (code == PICLOCK_OK)
        code = assemble(secret, radius, cost, offsets, encoded, seed, header);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

static PICLOCK_NOINLINE int header_build_work(const piclock_secret *secret, uint32_t radius,
                                              uint32_t width, uint32_t height,
                                              const piclock_cost *cost, const piclock_limits *limits,
                                              const piclock_header_seed *seed,
                                              uint8_t header[PICLOCK_HEADER_BYTES])
{
    piclock_header_seed copy;
    int code;

    if (!seed)
        return PICLOCK_E_ARGUMENT;
    copy = *seed;
    code = build(secret, radius, width, height, cost, limits, &copy, 0, header);
    piclock_wipe(&copy, sizeof copy);
    return code;
}

int piclock_header_build(const piclock_secret *secret, uint32_t radius,
                         uint32_t width, uint32_t height,
                         const piclock_cost *cost, const piclock_limits *limits,
                         const piclock_header_seed *seed,
                         uint8_t header[PICLOCK_HEADER_BYTES])
{
    int code = header_build_work(secret, radius, width, height, cost, limits, seed, header);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int header_make_work(const piclock_secret *secret, uint32_t radius,
                                             uint32_t width, uint32_t height,
                                             const piclock_cost *cost, const piclock_limits *limits,
                                             uint8_t header[PICLOCK_HEADER_BYTES],
                                             uint8_t master[PICLOCK_KEY_BYTES])
{
    piclock_header_seed seed;
    int code;

    if (!master)
        return PICLOCK_E_ARGUMENT;
    memset(&seed, 0, sizeof seed);
    code = build(secret, radius, width, height, cost, limits, &seed, DRAW_ALL, header);
    if (code == PICLOCK_OK)
        memcpy(master, seed.master, PICLOCK_KEY_BYTES);
    piclock_wipe(&seed, sizeof seed);
    return code;
}

int piclock_header_make(const piclock_secret *secret, uint32_t radius,
                        uint32_t width, uint32_t height,
                        const piclock_cost *cost, const piclock_limits *limits,
                        uint8_t header[PICLOCK_HEADER_BYTES],
                        uint8_t master[PICLOCK_KEY_BYTES])
{
    int code = header_make_work(secret, radius, width, height, cost, limits, header, master);

    piclock_wipe_stack();
    return code;
}

int piclock_header_read(const uint8_t *header, size_t len,
                        const piclock_limits *limits, piclock_header_info *info)
{
    public_part shown;
    int code;

    if (!header || !info)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    if (!piclock_limits_fit(limits))
        return PICLOCK_E_ARGUMENT;
    code = read_public(header, len, &shown);
    if (code != PICLOCK_OK)
        return code;
    info->passphrase = (shown.flags & FLAG_PASSPHRASE) != 0;
    info->affordable = piclock_cost_fits(&shown.cost, limits);
    info->cost       = shown.cost;
    info->radius     = shown.radius;
    info->count      = shown.count;
    memcpy(info->prefix, header + AT_PREFIX, PICLOCK_PREFIX_BYTES);
    return PICLOCK_OK;
}

/* Everything about opening that needs no derivation: the arguments, the
 * header, the count, and whether a passphrase is expected. */
static int open_public(const uint8_t *header, size_t len, const piclock_secret *secret,
                       uint32_t longer, const piclock_limits *limits, public_part *shown)
{
    int code;

    if (!header || !secret || !secret->image_hash || !secret->clicks
        || !piclock_limits_fit(limits) || !passphrase_fits(secret) || !side_fits(longer))
        return PICLOCK_E_ARGUMENT;
    code = read_public(header, len, shown);
    if (code != PICLOCK_OK)
        return code;
    if (!piclock_cost_fits(&shown->cost, limits))
        return PICLOCK_E_COST;
    if (secret->count != shown->count)
        return PICLOCK_E_CLICK_NUMBER;
    if (((shown->flags & FLAG_PASSPHRASE) != 0) != (secret->passphrase != NULL))
        return PICLOCK_E_PASSPHRASE;
    return PICLOCK_OK;
}

/* The derivation. Every test is made whatever the others say, and one
 * answer is given for any of them failing. encoded is left holding the click
 * bytes that were found, for a rekey to compare others with. */
static int open_secret(const uint8_t *header, const piclock_secret *secret, uint32_t longer,
                       const piclock_limits *limits, const public_part *shown,
                       uint8_t *encoded, uint8_t *master)
{
    uint8_t unlock[PICLOCK_KEY_BYTES], wrap[PICLOCK_KEY_BYTES];
    uint8_t check[PICLOCK_KEY_BYTES], opened[PICLOCK_KEY_BYTES];
    int code, same, sealed, cells;

    code = piclock_clicks_locate(secret->clicks, secret->count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX,
                                 shown->radius, shown->offsets, encoded);
    if (code == PICLOCK_OK)
        code = piclock_unlock_key(PICLOCK_FOR_CONTAINER, encoded, PICLOCK_CLICKS_ENCODED(secret->count),
                                  secret->passphrase, secret->passphrase_len,
                                  secret->image_hash, header + AT_SALT, &shown->cost, NULL, 0, unlock);
    if (code == PICLOCK_OK) {
        subkey(unlock, "piclock wrap", NULL, 0, wrap);
        subkey(unlock, "piclock check", header, AT_CHECK, check);
        same   = piclock_equal(check, header + AT_CHECK, PICLOCK_KEY_BYTES);
        sealed = piclock_aead_open(opened, header + AT_SEALED, PICLOCK_KEY_BYTES, header + AT_TAG,
                                   header, AT_SEALED, header + AT_NONCE, wrap);
        cells  = piclock_cells_fit(shown->radius, longer, limits);
        if (same && sealed == PICLOCK_OK && cells)
            memcpy(master, opened, PICLOCK_KEY_BYTES);
        else
            code = PICLOCK_E_UNLOCK;
        piclock_wipe(wrap, sizeof wrap);
        piclock_wipe(check, sizeof check);
        piclock_wipe(opened, sizeof opened);
    }
    piclock_wipe(unlock, sizeof unlock);
    return code;
}

static PICLOCK_NOINLINE int header_open_work(const uint8_t *header, size_t len,
                                             const piclock_secret *secret, uint32_t longer,
                                             const piclock_limits *limits,
                                             uint8_t master[PICLOCK_KEY_BYTES],
                                             uint8_t prefix[PICLOCK_PREFIX_BYTES])
{
    public_part shown;
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    int code;

    if (!master)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    code = open_public(header, len, secret, longer, limits, &shown);
    if (code == PICLOCK_OK)
        code = open_secret(header, secret, longer, limits, &shown, encoded, master);
    if (code == PICLOCK_OK && prefix)
        memcpy(prefix, header + AT_PREFIX, PICLOCK_PREFIX_BYTES);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

int piclock_header_open(const uint8_t *header, size_t len,
                        const piclock_secret *secret, uint32_t longer,
                        const piclock_limits *limits,
                        uint8_t master[PICLOCK_KEY_BYTES],
                        uint8_t prefix[PICLOCK_PREFIX_BYTES])
{
    int code = header_open_work(header, len, secret, longer, limits, master, prefix);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int header_rekey_work(const uint8_t *old_header, size_t len,
                                              const piclock_secret *old_secret, uint32_t longer,
                                              const piclock_limits *limits,
                                              const piclock_secret *new_secret, uint32_t radius,
                                              uint32_t width, uint32_t height,
                                              const piclock_cost *cost,
                                              uint8_t new_header[PICLOCK_HEADER_BYTES])
{
    public_part shown;
    piclock_header_seed seed;
    piclock_offset offsets[PICLOCK_SLOTS];
    uint8_t found[PICLOCK_CLICKS_ENCODED_MAX], encoded[PICLOCK_CLICKS_ENCODED_MAX];
    int code, kept = 0;

    if (!new_header)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    memset(&seed, 0, sizeof seed);
    code = open_public(old_header, len, old_secret, longer, limits, &shown);
    if (code == PICLOCK_OK
        && (!new_secret || !cost || !new_secret->image_hash || !new_secret->clicks
            || !new_fits(new_secret, radius, width, height, cost, limits)))
        code = PICLOCK_E_ARGUMENT;
    if (code == PICLOCK_OK)
        code = open_secret(old_header, old_secret, longer, limits, &shown, found, seed.master);

    /* The same clicks are not enrolled again. If they were, each rekey could
     * sit up to the radius from the last and the points accepted would walk
     * across the picture. */
    if (code == PICLOCK_OK && new_secret->count == shown.count && radius == shown.radius
        && piclock_clicks_locate(new_secret->clicks, new_secret->count, PICLOCK_SIDE_MAX,
                                 PICLOCK_SIDE_MAX, radius, shown.offsets, encoded) == PICLOCK_OK
        && piclock_equal(encoded, found, PICLOCK_CLICKS_ENCODED(shown.count))) {
        memcpy(offsets, shown.offsets, sizeof offsets);
        kept = 1;
    }
    /* Kept clicks are still held to the new picture. One that is off it
     * could never be clicked again, and the header would open for nobody. */
    if (code == PICLOCK_OK && kept && !on_picture(new_secret, width, height))
        code = PICLOCK_E_CLICK_OUTSIDE;
    if (code == PICLOCK_OK && !kept)
        code = enrol(new_secret, radius, width, height, offsets, encoded);
    if (code == PICLOCK_OK)
        code = draw(&seed, DRAW_SALT | DRAW_NONCE);
    if (code == PICLOCK_OK) {
        memcpy(seed.prefix, old_header + AT_PREFIX, PICLOCK_PREFIX_BYTES);
        code = assemble(new_secret, radius, cost, offsets, encoded, &seed, new_header);
    }
    piclock_wipe(&seed, sizeof seed);
    piclock_wipe(found, sizeof found);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

int piclock_header_rekey(const uint8_t *old_header, size_t len,
                         const piclock_secret *old_secret, uint32_t longer,
                         const piclock_limits *limits,
                         const piclock_secret *new_secret, uint32_t radius,
                         uint32_t width, uint32_t height,
                         const piclock_cost *cost,
                         uint8_t new_header[PICLOCK_HEADER_BYTES])
{
    int code = header_rekey_work(old_header, len, old_secret, longer, limits, new_secret, radius, width, height, cost, new_header);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE void stream_key_work(const uint8_t master[PICLOCK_KEY_BYTES],
                                             uint8_t key[PICLOCK_KEY_BYTES])
{
    subkey(master, "piclock stream", NULL, 0, key);
}

void piclock_stream_key(const uint8_t master[PICLOCK_KEY_BYTES],
                        uint8_t key[PICLOCK_KEY_BYTES])
{
    stream_key_work(master, key);
    piclock_wipe_stack();
}

/* ---- a set of pictures, what is locked, and pictures inside ---------------- */

#define FLAG_HOLDS_SHIFT    1
#define FLAG_HOLDS          UINT32_C(0x06)
#define FLAG_INSIDE         UINT32_C(0x08)
#define FLAG_PICTURES_SHIFT 4
#define FLAG_PICTURES       UINT32_C(0x70)
#define FLAG_NAMED          UINT32_C(0x80)
#define FLAGS_KNOWN         UINT32_C(0xFF)

#define MORE_PICTURE 136
#define MORE_INSIDE  (4 + PICLOCK_INSIDE_CHECK)
#define BOUND_BYTES  32

/* The public part of a front. */
typedef struct {
    uint32_t flags;
    piclock_cost cost;
    size_t   pictures, more;
    int      holds, inside, named;
    uint32_t radius[PICLOCK_PICTURES_MAX], count[PICLOCK_PICTURES_MAX];
    piclock_offset offsets[PICLOCK_PICTURES_MAX][PICLOCK_SLOTS];
    uint32_t inside_len[PICLOCK_PICTURES_MAX];
} front_part;

static size_t more_bytes(size_t pictures, int inside)
{
    if (pictures == 1 && !inside)
        return 0;
    return (pictures - 1) * MORE_PICTURE + (inside ? pictures * MORE_INSIDE : 0) + SUM_BYTES;
}

void piclock_inside_check(const uint8_t *bytes, size_t len, uint8_t check[PICLOCK_INSIDE_CHECK])
{
    hashed(NULL, 0, "piclock inside", bytes, len, check, PICLOCK_INSIDE_CHECK);
}

/* The header alone, as far as its flags: whether it is a header at all, and
 * what the flags say follows it. */
static int read_flags(const uint8_t *header, size_t len, front_part *out)
{
    uint8_t sum[SUM_BYTES];

    if (len < sizeof magic + 1 || memcmp(header, magic, sizeof magic) != 0)
        return PICLOCK_E_FORMAT;
    if (header[AT_VERSION] != PICLOCK_HEADER_VERSION)
        return PICLOCK_E_VERSION;
    if (len < PICLOCK_HEADER_BYTES)
        return PICLOCK_E_DAMAGED;
    header_sum(header, sum);
    if (memcmp(sum, header + AT_SUM, SUM_BYTES) != 0)
        return PICLOCK_E_DAMAGED;
    out->flags = load32(header + AT_FLAGS);
    if ((out->flags & ~FLAGS_KNOWN) != 0)
        return PICLOCK_E_VERSION;
    out->holds    = (int)((out->flags & FLAG_HOLDS) >> FLAG_HOLDS_SHIFT);
    out->inside   = (out->flags & FLAG_INSIDE) != 0;
    out->pictures = (size_t)((out->flags & FLAG_PICTURES) >> FLAG_PICTURES_SHIFT) + 1;
    out->named    = (out->flags & FLAG_NAMED) != 0;
    /* A name is kept for one file. Of anything else it is said by a later
     * making, if by any. */
    if (out->holds > PICLOCK_HOLDS_BYTES || (out->named && out->holds != PICLOCK_HOLDS_FILE))
        return PICLOCK_E_VERSION;
    out->more = more_bytes(out->pictures, out->inside);
    return PICLOCK_OK;
}

int piclock_front_more(const uint8_t *header, size_t len, size_t *more)
{
    front_part shown;
    int code;

    if (!header || !more)
        return PICLOCK_E_ARGUMENT;
    code = read_flags(header, len, &shown);
    if (code == PICLOCK_OK)
        *more = shown.more;
    return code;
}

/* One picture's radius, count and offsets, from where they stand, or 0 where
 * they are what no front of this making holds. least is the fewest clicks
 * the picture may take. */
static int read_slots(const uint8_t *at_radius, const uint8_t *at_offsets, uint32_t least,
                      uint32_t *radius, uint32_t *count, piclock_offset *offsets)
{
    uint32_t side;
    size_t i;

    *radius = load32(at_radius);
    *count  = load32(at_radius + 4);
    if (!piclock_radius_fits(*radius) || *count < least || *count > PICLOCK_CLICKS_MAX)
        return 0;
    side = 2 * *radius + 1;
    for (i = 0; i < PICLOCK_SLOTS; i++) {
        offsets[i].x = load32(at_offsets + 8 * i);
        offsets[i].y = load32(at_offsets + 8 * i + 4);
        if (i < *count ? offsets[i].x >= side || offsets[i].y >= side
                       : offsets[i].x != 0 || offsets[i].y != 0)
            return 0;
    }
    return 1;
}

/* The public part of a front, or why it is not one. Nothing here looks at a
 * secret or allocates. */
static int read_front(const uint8_t *front, size_t len, front_part *out)
{
    uint8_t sum[SUM_BYTES];
    const uint8_t *more = front + PICLOCK_HEADER_BYTES, *at;
    uint64_t inside = 0;
    uint32_t clicks = 0;
    size_t i;
    int code;

    code = read_flags(front, len, out);
    if (code != PICLOCK_OK)
        return code;
    if (len != PICLOCK_HEADER_BYTES + out->more)
        return PICLOCK_E_DAMAGED;
    if (out->more) {
        hashed(NULL, 0, "piclock more", more, out->more - SUM_BYTES, sum, SUM_BYTES);
        if (memcmp(sum, more + out->more - SUM_BYTES, SUM_BYTES) != 0)
            return PICLOCK_E_DAMAGED;
    }

    out->cost.memory_kib = load32(front + AT_MEMORY);
    out->cost.passes     = load32(front + AT_PASSES);
    out->cost.lanes      = load32(front + AT_LANES);
    memset(out->inside_len, 0, sizeof out->inside_len);
    if (!read_slots(front + AT_RADIUS, front + AT_OFFSETS, out->pictures == 1 ? PICLOCK_CLICKS_MIN : 1,
                    &out->radius[0], &out->count[0], out->offsets[0]))
        return PICLOCK_E_FORMAT;
    for (i = 1; i < out->pictures; i++) {
        at = more + (i - 1) * MORE_PICTURE;
        if (!read_slots(at, at + 8, 1, &out->radius[i], &out->count[i], out->offsets[i]))
            return PICLOCK_E_FORMAT;
    }
    for (i = 0; i < out->pictures; i++)
        clicks += out->count[i];
    if (clicks < PICLOCK_CLICKS_MIN)
        return PICLOCK_E_FORMAT;
    if (out->inside) {
        at = more + (out->pictures - 1) * MORE_PICTURE;
        for (i = 0; i < out->pictures; i++) {
            out->inside_len[i] = load32(at + i * MORE_INSIDE);
            if (out->inside_len[i] < 1 || out->inside_len[i] > PICLOCK_INSIDE_ONE_MAX)
                return PICLOCK_E_FORMAT;
            inside += out->inside_len[i];
        }
        if (inside > PICLOCK_INSIDE_ALL_MAX)
            return PICLOCK_E_FORMAT;
        if (!(out->flags & FLAG_PASSPHRASE) && clicks < PICLOCK_INSIDE_CLICKS)
            return PICLOCK_E_FORMAT;
    }
    return PICLOCK_OK;
}

/* The unlock key of a set: one derivation over every picture's click bytes
 * and every picture's hash. encoded holds the click bytes of each picture in
 * a row of its own. For one picture and no more this is the key
 * piclock_unlock_key gives a locked file. */
static int set_key(const piclock_set *set, const uint32_t *count,
                   uint8_t (*encoded)[PICLOCK_CLICKS_ENCODED_MAX], const uint8_t *salt,
                   const piclock_cost *cost, const uint8_t *more, size_t more_len,
                   uint8_t key[PICLOCK_KEY_BYTES])
{
    static const char context[] = "piclock 1 container";
    uint8_t password[PICLOCK_PICTURES_MAX * PICLOCK_CLICKS_ENCODED_MAX + 4 + PICLOCK_PASSPHRASE_MAX];
    uint8_t secret[PICLOCK_HASH_BYTES], data[sizeof context + BOUND_BYTES], made[PICLOCK_KEY_BYTES];
    uint8_t personal[PICLOCK_BLAKE2B_PERSONAL];
    piclock_blake2b_state state;
    piclock_argon2_in in;
    size_t len = 0, data_len = sizeof context - 1, i;
    int code;

    for (i = 0; i < set->count; i++) {
        memcpy(password + len, encoded[i], PICLOCK_CLICKS_ENCODED(count[i]));
        len += PICLOCK_CLICKS_ENCODED(count[i]);
    }
    if (set->passphrase) {
        store32(password + len, (uint32_t)set->passphrase_len);
        len += 4;
        memcpy(password + len, set->passphrase, set->passphrase_len);
        len += set->passphrase_len;
    }

    if (set->count == 1) {
        memcpy(secret, set->pictures[0].image_hash, PICLOCK_HASH_BYTES);
    } else {
        memset(personal, 0, sizeof personal);
        memcpy(personal, "piclock set", 11);
        (void)piclock_blake2b_init(&state, PICLOCK_HASH_BYTES, NULL, 0, NULL, personal);
        for (i = 0; i < set->count; i++)
            piclock_blake2b_update(&state, set->pictures[i].image_hash, PICLOCK_HASH_BYTES);
        piclock_blake2b_final(&state, secret);
    }

    memcpy(data, context, data_len);
    if (more_len) {
        hashed(NULL, 0, "piclock bound", more, more_len, data + data_len, BOUND_BYTES);
        data_len += BOUND_BYTES;
    }

    memset(&in, 0, sizeof in);
    in.memory_kib   = cost->memory_kib;
    in.passes       = cost->passes;
    in.lanes        = cost->lanes;
    in.password     = password;
    in.password_len = len;
    in.salt         = salt;
    in.salt_len     = PICLOCK_SALT_BYTES;
    in.secret       = secret;
    in.secret_len   = PICLOCK_HASH_BYTES;
    in.data         = data;
    in.data_len     = data_len;
    code = piclock_argon2id(&in, made, sizeof made);
    if (code == PICLOCK_OK)
        memcpy(key, made, sizeof made);
    piclock_wipe(password, sizeof password);
    piclock_wipe(secret, sizeof secret);
    piclock_wipe(made, sizeof made);
    return code;
}

static int set_passphrase_fits(const piclock_set *set)
{
    return !set->passphrase || (set->passphrase_len >= 1 && set->passphrase_len <= PICLOCK_PASSPHRASE_MAX);
}

/* What can be refused about a new set before a click is looked at. */
static int set_fits(const piclock_set *set, const piclock_cost *cost, const piclock_limits *limits)
{
    const piclock_picture *p;
    uint64_t inside = 0;
    size_t i;

    if (!set->pictures || set->count < 1 || set->count > PICLOCK_PICTURES_MAX
        || set->holds < PICLOCK_HOLDS_DIRECTORY || set->holds > PICLOCK_HOLDS_BYTES
        || !set_passphrase_fits(set) || !piclock_cost_fits(cost, limits))
        return PICLOCK_E_ARGUMENT;
    for (i = 0; i < set->count; i++) {
        p = set->pictures + i;
        if (!p->image_hash || !p->clicks || !piclock_radius_fits(p->radius)
            || !side_fits(p->width) || !side_fits(p->height)
            || !piclock_cells_fit(p->radius, p->width > p->height ? p->width : p->height, limits)
            || (!set->inside && p->inside != 0))
            return PICLOCK_E_ARGUMENT;
    }
    for (i = 0; set->inside && i < set->count; i++) {
        if (set->pictures[i].inside < 1 || set->pictures[i].inside > PICLOCK_INSIDE_ONE_MAX)
            return PICLOCK_E_INSIDE;
        inside += set->pictures[i].inside;
    }
    return inside > PICLOCK_INSIDE_ALL_MAX ? PICLOCK_E_INSIDE : PICLOCK_OK;
}

/* One picture's clicks enrolled: held to the picture they were made on, and
 * then encoded on the largest picture there is, as enrol does above. alone
 * is whether it is the only picture, and so held to the rules of one. */
static int enrol_part(const piclock_picture *p, int alone, piclock_offset *offsets, uint8_t *encoded)
{
    int code = alone ? piclock_clicks_enrol(p->clicks, p->count, p->width, p->height, p->radius, offsets, encoded)
                     : piclock_clicks_enrol_part(p->clicks, p->count, p->width, p->height, p->radius, offsets, encoded);

    if (code == PICLOCK_OK)
        code = alone ? piclock_clicks_enrol(p->clicks, p->count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX,
                                            p->radius, offsets, encoded)
                     : piclock_clicks_enrol_part(p->clicks, p->count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX,
                                                 p->radius, offsets, encoded);
    return code;
}

/* The rules that are the set's and no one picture's: how many clicks there
 * are in all, and in how many places. */
static int set_rules(const piclock_set *set)
{
    size_t clicks = 0, i;
    int places = 0;

    for (i = 0; i < set->count; i++)
        clicks += set->pictures[i].count;
    if (set->count > 1) {
        if (clicks < PICLOCK_CLICKS_MIN)
            return PICLOCK_E_CLICK_COUNT;
        for (i = 0; i < set->count; i++)
            places += piclock_clicks_places(set->pictures[i].clicks, set->pictures[i].count, set->pictures[i].radius);
        if (places < PICLOCK_CLICKS_PLACES)
            return PICLOCK_E_CLICK_PLACES;
    }
    if (set->inside && !set->passphrase && clicks < PICLOCK_INSIDE_CLICKS)
        return PICLOCK_E_CLICKS_INSIDE;
    return PICLOCK_OK;
}

/* The one place a front is written: from clicks already enrolled, or kept
 * from an older front. */
static int front_assemble(const piclock_set *set, const piclock_cost *cost,
                          piclock_offset (*offsets)[PICLOCK_SLOTS],
                          uint8_t (*encoded)[PICLOCK_CLICKS_ENCODED_MAX],
                          const piclock_header_seed *seed, uint8_t *front, size_t *len)
{
    uint8_t made[PICLOCK_FRONT_MAX];
    uint8_t unlock[PICLOCK_KEY_BYTES], wrap[PICLOCK_KEY_BYTES];
    uint8_t *more = made + PICLOCK_HEADER_BYTES, *at;
    uint32_t count[PICLOCK_PICTURES_MAX];
    size_t more_len = more_bytes(set->count, set->inside), i, k;
    int code;

    memset(made, 0, sizeof made);
    memcpy(made, magic, sizeof magic);
    made[AT_VERSION] = PICLOCK_HEADER_VERSION;
    store32(made + AT_FLAGS, (set->passphrase ? FLAG_PASSPHRASE : 0)
                           | ((uint32_t)set->holds << FLAG_HOLDS_SHIFT)
                           | (set->inside ? FLAG_INSIDE : 0)
                           | ((uint32_t)(set->count - 1) << FLAG_PICTURES_SHIFT)
                           | (set->holds == PICLOCK_HOLDS_FILE && set->named ? FLAG_NAMED : 0));
    store32(made + AT_MEMORY, cost->memory_kib);
    store32(made + AT_PASSES, cost->passes);
    store32(made + AT_LANES, cost->lanes);
    store32(made + AT_RADIUS, set->pictures[0].radius);
    store32(made + AT_COUNT, (uint32_t)set->pictures[0].count);
    memcpy(made + AT_SALT, seed->salt, PICLOCK_SALT_BYTES);
    for (k = 0; k < set->pictures[0].count; k++) {
        store32(made + AT_OFFSETS + 8 * k, offsets[0][k].x);
        store32(made + AT_OFFSETS + 8 * k + 4, offsets[0][k].y);
    }
    memcpy(made + AT_PREFIX, seed->prefix, PICLOCK_PREFIX_BYTES);
    memcpy(made + AT_NONCE, seed->nonce, PICLOCK_NONCE_BYTES);

    for (i = 1; i < set->count; i++) {
        at = more + (i - 1) * MORE_PICTURE;
        store32(at, set->pictures[i].radius);
        store32(at + 4, (uint32_t)set->pictures[i].count);
        for (k = 0; k < set->pictures[i].count; k++) {
            store32(at + 8 + 8 * k, offsets[i][k].x);
            store32(at + 8 + 8 * k + 4, offsets[i][k].y);
        }
    }
    if (set->inside) {
        at = more + (set->count - 1) * MORE_PICTURE;
        for (i = 0; i < set->count; i++) {
            store32(at + i * MORE_INSIDE, set->pictures[i].inside);
            memcpy(at + i * MORE_INSIDE + 4, set->pictures[i].inside_check, PICLOCK_INSIDE_CHECK);
        }
    }
    if (more_len)
        hashed(NULL, 0, "piclock more", more, more_len - SUM_BYTES, more + more_len - SUM_BYTES, SUM_BYTES);

    for (i = 0; i < set->count; i++)
        count[i] = (uint32_t)set->pictures[i].count;
    code = set_key(set, count, encoded, seed->salt, cost, more, more_len, unlock);
    if (code == PICLOCK_OK) {
        subkey(unlock, "piclock wrap", NULL, 0, wrap);
        subkey(unlock, "piclock check", made, AT_CHECK, made + AT_CHECK);
        code = piclock_aead_seal(made + AT_SEALED, made + AT_TAG, seed->master, PICLOCK_KEY_BYTES,
                                 made, AT_SEALED, made + AT_NONCE, wrap);
    }
    if (code == PICLOCK_OK) {
        header_sum(made, made + AT_SUM);
        memcpy(front, made, PICLOCK_HEADER_BYTES + more_len);
        *len = PICLOCK_HEADER_BYTES + more_len;
    }
    piclock_wipe(unlock, sizeof unlock);
    piclock_wipe(wrap, sizeof wrap);
    piclock_wipe(made, sizeof made);
    return code;
}

static int front_built(const piclock_set *set, const piclock_cost *cost, const piclock_limits *limits,
                       piclock_header_seed *seed, unsigned what,
                       uint8_t *front, size_t room, size_t *len)
{
    piclock_offset offsets[PICLOCK_PICTURES_MAX][PICLOCK_SLOTS];
    uint8_t encoded[PICLOCK_PICTURES_MAX][PICLOCK_CLICKS_ENCODED_MAX];
    size_t i;
    int code;

    if (!set || !cost || !seed || !front || !len)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    if (!piclock_limits_fit(limits))
        return PICLOCK_E_ARGUMENT;
    code = set_fits(set, cost, limits);
    if (code == PICLOCK_OK && room < PICLOCK_HEADER_BYTES + more_bytes(set->count, set->inside))
        code = PICLOCK_E_ARGUMENT;
    memset(offsets, 0, sizeof offsets);
    for (i = 0; code == PICLOCK_OK && i < set->count; i++)
        code = enrol_part(set->pictures + i, set->count == 1, offsets[i], encoded[i]);
    if (code == PICLOCK_OK)
        code = set_rules(set);
    if (code == PICLOCK_OK)
        code = draw(seed, what);
    if (code == PICLOCK_OK)
        code = front_assemble(set, cost, offsets, encoded, seed, front, len);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

static PICLOCK_NOINLINE int front_build_work(const piclock_set *set, const piclock_cost *cost,
                                             const piclock_limits *limits, const piclock_header_seed *seed,
                                             uint8_t *front, size_t room, size_t *len)
{
    piclock_header_seed copy;
    int code;

    if (!seed)
        return PICLOCK_E_ARGUMENT;
    copy = *seed;
    code = front_built(set, cost, limits, &copy, 0, front, room, len);
    piclock_wipe(&copy, sizeof copy);
    return code;
}

int piclock_front_build(const piclock_set *set, const piclock_cost *cost,
                        const piclock_limits *limits, const piclock_header_seed *seed,
                        uint8_t *front, size_t room, size_t *len)
{
    int code = front_build_work(set, cost, limits, seed, front, room, len);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int front_make_work(const piclock_set *set, const piclock_cost *cost,
                                            const piclock_limits *limits,
                                            uint8_t *front, size_t room, size_t *len,
                                            uint8_t master[PICLOCK_KEY_BYTES])
{
    piclock_header_seed seed;
    int code;

    if (!master)
        return PICLOCK_E_ARGUMENT;
    memset(&seed, 0, sizeof seed);
    code = front_built(set, cost, limits, &seed, DRAW_ALL, front, room, len);
    if (code == PICLOCK_OK)
        memcpy(master, seed.master, PICLOCK_KEY_BYTES);
    piclock_wipe(&seed, sizeof seed);
    return code;
}

int piclock_front_make(const piclock_set *set, const piclock_cost *cost,
                       const piclock_limits *limits,
                       uint8_t *front, size_t room, size_t *len,
                       uint8_t master[PICLOCK_KEY_BYTES])
{
    int code = front_make_work(set, cost, limits, front, room, len, master);

    piclock_wipe_stack();
    return code;
}

int piclock_front_read(const uint8_t *front, size_t len,
                       const piclock_limits *limits, piclock_front_info *info)
{
    front_part shown;
    const uint8_t *at;
    size_t i;
    int code;

    if (!front || !info)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    if (!piclock_limits_fit(limits))
        return PICLOCK_E_ARGUMENT;
    code = read_front(front, len, &shown);
    if (code != PICLOCK_OK)
        return code;
    memset(info, 0, sizeof *info);
    info->passphrase = (shown.flags & FLAG_PASSPHRASE) != 0;
    info->affordable = piclock_cost_fits(&shown.cost, limits);
    info->holds      = shown.holds;
    info->named      = shown.named;
    info->inside     = shown.inside;
    info->cost       = shown.cost;
    info->pictures   = (uint32_t)shown.pictures;
    info->more       = shown.more;
    at = front + PICLOCK_HEADER_BYTES + (shown.pictures - 1) * MORE_PICTURE;
    for (i = 0; i < shown.pictures; i++) {
        info->radius[i]     = shown.radius[i];
        info->clicks[i]     = shown.count[i];
        info->inside_len[i] = shown.inside_len[i];
        if (shown.inside)
            memcpy(info->inside_check[i], at + i * MORE_INSIDE + 4, PICLOCK_INSIDE_CHECK);
    }
    memcpy(info->prefix, front + AT_PREFIX, PICLOCK_PREFIX_BYTES);
    return PICLOCK_OK;
}

/* Everything about opening a front that needs no derivation. */
static int front_public(const uint8_t *front, size_t len, const piclock_set *set,
                        const piclock_limits *limits, front_part *shown)
{
    size_t i;
    int code;

    if (!front || !set || !set->pictures || set->count < 1 || set->count > PICLOCK_PICTURES_MAX
        || !piclock_limits_fit(limits) || !set_passphrase_fits(set)
        || set->holds < PICLOCK_HOLDS_ANY || set->holds > PICLOCK_HOLDS_BYTES)
        return PICLOCK_E_ARGUMENT;
    for (i = 0; i < set->count; i++)
        if (!set->pictures[i].image_hash || !set->pictures[i].clicks
            || !side_fits(set->pictures[i].width) || !side_fits(set->pictures[i].height))
            return PICLOCK_E_ARGUMENT;
    code = read_front(front, len, shown);
    if (code != PICLOCK_OK)
        return code;
    if (!piclock_cost_fits(&shown->cost, limits))
        return PICLOCK_E_COST;
    if (set->holds != PICLOCK_HOLDS_ANY && set->holds != shown->holds)
        return PICLOCK_E_HOLDS;
    if (set->count != shown->pictures || (set->inside != 0) != shown->inside)
        return PICLOCK_E_PICTURES;
    for (i = 0; i < set->count; i++)
        if (set->pictures[i].count != shown->count[i])
            return PICLOCK_E_CLICK_NUMBER;
    if (((shown->flags & FLAG_PASSPHRASE) != 0) != (set->passphrase != NULL))
        return PICLOCK_E_PASSPHRASE;
    return PICLOCK_OK;
}

/* The one derivation. Every test is made whatever the others say, and one
 * answer is given for any of them failing. encoded is left holding the click
 * bytes that were found, a row a picture. */
static int front_secret(const uint8_t *front, const piclock_set *set, const piclock_limits *limits,
                        const front_part *shown, uint8_t (*encoded)[PICLOCK_CLICKS_ENCODED_MAX],
                        uint8_t *master)
{
    uint8_t unlock[PICLOCK_KEY_BYTES], wrap[PICLOCK_KEY_BYTES];
    uint8_t check[PICLOCK_KEY_BYTES], opened[PICLOCK_KEY_BYTES];
    const piclock_picture *p;
    size_t i;
    int code = PICLOCK_OK, same, sealed, cells = 1;

    for (i = 0; code == PICLOCK_OK && i < set->count; i++)
        code = piclock_clicks_locate_part(set->pictures[i].clicks, set->pictures[i].count, PICLOCK_SIDE_MAX,
                                          PICLOCK_SIDE_MAX, shown->radius[i], shown->offsets[i], encoded[i]);
    if (code == PICLOCK_OK)
        code = set_key(set, shown->count, encoded, front + AT_SALT, &shown->cost,
                       front + PICLOCK_HEADER_BYTES, shown->more, unlock);
    if (code == PICLOCK_OK) {
        subkey(unlock, "piclock wrap", NULL, 0, wrap);
        subkey(unlock, "piclock check", front, AT_CHECK, check);
        same   = piclock_equal(check, front + AT_CHECK, PICLOCK_KEY_BYTES);
        sealed = piclock_aead_open(opened, front + AT_SEALED, PICLOCK_KEY_BYTES, front + AT_TAG,
                                   front, AT_SEALED, front + AT_NONCE, wrap);
        for (i = 0; i < set->count; i++) {
            p = set->pictures + i;
            cells &= piclock_cells_fit(shown->radius[i], p->width > p->height ? p->width : p->height, limits);
        }
        if (same && sealed == PICLOCK_OK && cells)
            memcpy(master, opened, PICLOCK_KEY_BYTES);
        else
            code = PICLOCK_E_UNLOCK;
        piclock_wipe(wrap, sizeof wrap);
        piclock_wipe(check, sizeof check);
        piclock_wipe(opened, sizeof opened);
    }
    piclock_wipe(unlock, sizeof unlock);
    return code;
}

static PICLOCK_NOINLINE int front_open_work(const uint8_t *front, size_t len, const piclock_set *set,
                                            const piclock_limits *limits,
                                            uint8_t master[PICLOCK_KEY_BYTES],
                                            uint8_t prefix[PICLOCK_PREFIX_BYTES])
{
    front_part shown;
    uint8_t encoded[PICLOCK_PICTURES_MAX][PICLOCK_CLICKS_ENCODED_MAX];
    int code;

    if (!master)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    code = front_public(front, len, set, limits, &shown);
    if (code == PICLOCK_OK)
        code = front_secret(front, set, limits, &shown, encoded, master);
    if (code == PICLOCK_OK && prefix)
        memcpy(prefix, front + AT_PREFIX, PICLOCK_PREFIX_BYTES);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

int piclock_front_open(const uint8_t *front, size_t len, const piclock_set *set,
                       const piclock_limits *limits,
                       uint8_t master[PICLOCK_KEY_BYTES],
                       uint8_t prefix[PICLOCK_PREFIX_BYTES])
{
    int code = front_open_work(front, len, set, limits, master, prefix);

    piclock_wipe_stack();
    return code;
}

/* Whether every click of a picture is on it. */
static int part_on_picture(const piclock_picture *p)
{
    size_t i;

    for (i = 0; i < p->count; i++)
        if (p->clicks[i].x < 0 || p->clicks[i].x >= (int64_t)p->width
            || p->clicks[i].y < 0 || p->clicks[i].y >= (int64_t)p->height)
            return 0;
    return 1;
}

static PICLOCK_NOINLINE int front_rekey_work(const uint8_t *old_front, size_t old_len, const piclock_set *old_set,
                                             const piclock_limits *limits, const piclock_set *new_set,
                                             const piclock_cost *cost,
                                             uint8_t *new_front, size_t room, size_t *new_len)
{
    front_part shown;
    piclock_header_seed seed;
    piclock_set kept_set;
    piclock_offset offsets[PICLOCK_PICTURES_MAX][PICLOCK_SLOTS];
    uint8_t found[PICLOCK_PICTURES_MAX][PICLOCK_CLICKS_ENCODED_MAX];
    uint8_t encoded[PICLOCK_PICTURES_MAX][PICLOCK_CLICKS_ENCODED_MAX];
    const piclock_picture *p;
    size_t i;
    int code, kept, alone;

    if (!new_front || !new_len)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &container_limits;
    memset(&seed, 0, sizeof seed);
    memset(offsets, 0, sizeof offsets);
    code = front_public(old_front, old_len, old_set, limits, &shown);
    if (code == PICLOCK_OK && (!new_set || !cost))
        code = PICLOCK_E_ARGUMENT;
    if (code == PICLOCK_OK) {
        /* What the file holds is the file's, whatever the new set says. */
        kept_set       = *new_set;
        kept_set.holds = shown.holds;
        kept_set.named = shown.named;
        code = set_fits(&kept_set, cost, limits);
    }
    if (code == PICLOCK_OK && room < PICLOCK_HEADER_BYTES + more_bytes(kept_set.count, kept_set.inside))
        code = PICLOCK_E_ARGUMENT;
    if (code == PICLOCK_OK)
        code = front_secret(old_front, old_set, limits, &shown, found, seed.master);

    alone = code == PICLOCK_OK && kept_set.count == 1;
    for (i = 0; code == PICLOCK_OK && i < kept_set.count; i++) {
        /* The same clicks on the picture that stands in the same place are
         * not enrolled again, or the points accepted would walk. A picture
         * alone must also take as many as a picture alone takes. */
        p    = kept_set.pictures + i;
        kept = i < shown.pictures && p->count == shown.count[i] && p->radius == shown.radius[i]
            && (!alone || p->count >= PICLOCK_CLICKS_MIN)
            && piclock_clicks_locate_part(p->clicks, p->count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX,
                                          p->radius, shown.offsets[i], encoded[i]) == PICLOCK_OK
            && piclock_equal(encoded[i], found[i], PICLOCK_CLICKS_ENCODED(p->count));
        if (kept && !part_on_picture(p))
            code = PICLOCK_E_CLICK_OUTSIDE;
        else if (kept)
            memcpy(offsets[i], shown.offsets[i], sizeof offsets[i]);
        else
            code = enrol_part(p, alone, offsets[i], encoded[i]);
    }
    /* A picture alone whose clicks were kept was held to three places when
     * they were first enrolled. A set is held to its rules here. */
    if (code == PICLOCK_OK)
        code = set_rules(&kept_set);
    if (code == PICLOCK_OK)
        code = draw(&seed, DRAW_SALT | DRAW_NONCE);
    if (code == PICLOCK_OK) {
        memcpy(seed.prefix, old_front + AT_PREFIX, PICLOCK_PREFIX_BYTES);
        code = front_assemble(&kept_set, cost, offsets, encoded, &seed, new_front, new_len);
    }
    piclock_wipe(&seed, sizeof seed);
    piclock_wipe(found, sizeof found);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

int piclock_front_rekey(const uint8_t *old_front, size_t old_len, const piclock_set *old_set,
                        const piclock_limits *limits, const piclock_set *new_set,
                        const piclock_cost *cost,
                        uint8_t *new_front, size_t room, size_t *new_len)
{
    int code = front_rekey_work(old_front, old_len, old_set, limits, new_set, cost, new_front, room, new_len);

    piclock_wipe_stack();
    return code;
}
