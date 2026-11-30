#include "piclock/password.h"

#include <string.h>

#include "piclock/piclock.h"
#include "piclock/base64.h"
#include "piclock/random.h"
#include "piclock/wipe.h"

#define OFFSET_BYTES_MAX (8 * PICLOCK_SLOTS)
#define SALT_CHARS       22
#define TAG_CHARS        43

static const piclock_limits password_limits = { 1024, 1048576, 1, 16, 1, 4, 16 };

/* Everything a stored string holds. Only the first 8 * count bytes of the
 * offsets are in use. */
typedef struct {
    piclock_cost cost;
    uint32_t radius;
    uint32_t count;
    uint8_t salt[PICLOCK_SALT_BYTES];
    uint8_t offsets[OFFSET_BYTES_MAX];
    uint8_t tag[PICLOCK_KEY_BYTES];
} parts;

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

const piclock_limits *piclock_password_limits(void)
{
    return &password_limits;
}

void piclock_password_cost(piclock_cost *cost)
{
    cost->memory_kib = 65536;
    cost->passes     = 3;
    cost->lanes      = 1;
}

/* ---- writing -------------------------------------------------------------- */

static size_t put_text(char *out, size_t at, const char *text)
{
    size_t len = strlen(text);

    memcpy(out + at, text, len);
    return at + len;
}

/* A number as its digits, with no leading zero. */
static size_t put_number(char *out, size_t at, uint32_t value)
{
    char digits[10];
    size_t count = 0;

    do {
        digits[count++] = (char)('0' + value % 10);
        value /= 10;
    } while (value);
    while (count)
        out[at++] = digits[--count];
    return at;
}

static size_t write_parts(const parts *from, char *out)
{
    size_t at = 0, bytes = 8 * (size_t)from->count;

    at = put_text(out, at, "$piclock$v=1$m=");
    at = put_number(out, at, from->cost.memory_kib);
    at = put_text(out, at, ",t=");
    at = put_number(out, at, from->cost.passes);
    at = put_text(out, at, ",p=");
    at = put_number(out, at, from->cost.lanes);
    at = put_text(out, at, ",r=");
    at = put_number(out, at, from->radius);
    at = put_text(out, at, ",n=");
    at = put_number(out, at, from->count);
    out[at++] = '$';
    piclock_base64url_encode(from->salt, sizeof from->salt, out + at);
    at += SALT_CHARS;
    out[at++] = '$';
    piclock_base64url_encode(from->offsets, bytes, out + at);
    at += piclock_base64url_length(bytes);
    out[at++] = '$';
    piclock_base64url_encode(from->tag, sizeof from->tag, out + at);
    at += TAG_CHARS;
    out[at] = '\0';
    return at;
}

/* ---- reading -------------------------------------------------------------- */

static int take_text(const char *in, size_t len, size_t *at, const char *text)
{
    size_t want = strlen(text);

    if (len - *at < want || memcmp(in + *at, text, want) != 0)
        return 0;
    *at += want;
    return 1;
}

/* A number spelt the one way: 0, or a digit that is not 0 and up to nine
 * more, and no more than 32 bits hold. */
static int take_number(const char *in, size_t len, size_t *at, uint32_t *out)
{
    uint64_t value = 0;
    size_t start = *at;

    if (*at >= len || in[*at] < '0' || in[*at] > '9')
        return 0;
    if (in[*at] == '0') {
        (*at)++;
        *out = 0;
        return 1;
    }
    while (*at < len && *at - start < 10 && in[*at] >= '0' && in[*at] <= '9')
        value = value * 10 + (uint64_t)(in[(*at)++] - '0');
    if (value > UINT64_C(0xFFFFFFFF))
        return 0;
    *out = (uint32_t)value;
    return 1;
}

static int take_bytes(const char *in, size_t len, size_t *at, uint8_t *out, size_t out_len)
{
    size_t chars = piclock_base64url_length(out_len);

    if (len - *at < chars
        || piclock_base64url_decode(in + *at, chars, out, out_len) != PICLOCK_OK)
        return 0;
    *at += chars;
    return 1;
}

/* The parts of a stored string, or why it is not one. Nothing here looks at
 * a secret or allocates. */
static int read_parts(const char *in, size_t len, const piclock_limits *limits, parts *out)
{
    size_t at = 0, i;
    uint32_t version, side;
    int fine;

    if (!in)
        return PICLOCK_E_FORMAT;
    if (!take_text(in, len, &at, "$piclock$v=") || !take_number(in, len, &at, &version))
        return PICLOCK_E_FORMAT;
    if (version != 1)
        return PICLOCK_E_VERSION;
    fine = take_text(in, len, &at, "$m=")
        && take_number(in, len, &at, &out->cost.memory_kib)
        && take_text(in, len, &at, ",t=")
        && take_number(in, len, &at, &out->cost.passes)
        && take_text(in, len, &at, ",p=")
        && take_number(in, len, &at, &out->cost.lanes)
        && take_text(in, len, &at, ",r=")
        && take_number(in, len, &at, &out->radius)
        && take_text(in, len, &at, ",n=")
        && take_number(in, len, &at, &out->count)
        && piclock_radius_fits(out->radius)
        && out->count >= PICLOCK_CLICKS_MIN && out->count <= PICLOCK_CLICKS_MAX
        && take_text(in, len, &at, "$")
        && take_bytes(in, len, &at, out->salt, sizeof out->salt)
        && take_text(in, len, &at, "$")
        && take_bytes(in, len, &at, out->offsets, 8 * (size_t)out->count)
        && take_text(in, len, &at, "$")
        && take_bytes(in, len, &at, out->tag, sizeof out->tag)
        && at == len;
    if (!fine)
        return PICLOCK_E_FORMAT;
    side = 2 * out->radius + 1;
    for (i = 0; i < 2 * (size_t)out->count; i++)
        if (load32(out->offsets + 4 * i) >= side)
            return PICLOCK_E_FORMAT;
    return piclock_cost_fits(&out->cost, limits) ? PICLOCK_OK : PICLOCK_E_COST;
}

int piclock_password_read(const char *stored, size_t len,
                          const piclock_limits *limits, piclock_password_info *info)
{
    parts read;
    int code;

    if (!limits)
        limits = &password_limits;
    if (!info || !piclock_limits_fit(limits))
        return PICLOCK_E_ARGUMENT;
    code = read_parts(stored, len, limits, &read);
    if (code == PICLOCK_OK) {
        info->cost   = read.cost;
        info->radius = read.radius;
        info->count  = read.count;
    }
    return code;
}

int piclock_password_stale(const char *stored, size_t len,
                           const piclock_cost *wanted, const piclock_limits *limits)
{
    parts read;

    if (!limits)
        limits = &password_limits;
    if (!wanted || !piclock_limits_fit(limits)
        || read_parts(stored, len, limits, &read) != PICLOCK_OK)
        return 1;
    return read.cost.memory_kib < wanted->memory_kib || read.cost.passes < wanted->passes;
}

/* ---- making --------------------------------------------------------------- */

static int build(const uint8_t *image_hash, const piclock_click *clicks, size_t count,
                 uint32_t radius, uint32_t width, uint32_t height,
                 const piclock_cost *cost, const piclock_limits *limits,
                 const uint8_t *salt, char *stored, size_t *len)
{
    piclock_offset offsets[PICLOCK_SLOTS];
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    parts made;
    char text[PICLOCK_PASSWORD_MAX + 1];
    size_t i, written;
    int code;

    if (!image_hash || !clicks || !cost || !stored || !len)
        return PICLOCK_E_ARGUMENT;
    if (!limits)
        limits = &password_limits;
    if (!piclock_limits_fit(limits) || !piclock_cost_fits(cost, limits)
        || !piclock_radius_fits(radius)
        || width < 1 || width > PICLOCK_SIDE_MAX || height < 1 || height > PICLOCK_SIDE_MAX
        || !piclock_cells_fit(radius, width > height ? width : height, limits))
        return PICLOCK_E_ARGUMENT;

    /* Held to the picture they were made on, then encoded on the largest
     * picture there is, so that no key holds the picture's size. */
    code = piclock_clicks_enrol(clicks, count, width, height, radius, offsets, encoded);
    if (code == PICLOCK_OK)
        code = piclock_clicks_enrol(clicks, count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX, radius,
                                    offsets, encoded);
    memset(&made, 0, sizeof made);
    if (code == PICLOCK_OK)
        code = salt ? PICLOCK_OK : piclock_random(made.salt, sizeof made.salt);
    if (code == PICLOCK_OK) {
        made.cost   = *cost;
        made.radius = radius;
        made.count  = (uint32_t)count;
        if (salt)
            memcpy(made.salt, salt, sizeof made.salt);
        for (i = 0; i < count; i++) {
            store32(made.offsets + 8 * i, offsets[i].x);
            store32(made.offsets + 8 * i + 4, offsets[i].y);
        }
        code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, PICLOCK_CLICKS_ENCODED(count),
                                  NULL, 0, image_hash, made.salt, cost,
                                  made.offsets, 8 * count, made.tag);
    }
    if (code == PICLOCK_OK) {
        written = write_parts(&made, text);
        memcpy(stored, text, written + 1);
        *len = written;
    }
    piclock_wipe(encoded, sizeof encoded);
    piclock_wipe(&made, sizeof made);
    piclock_wipe(text, sizeof text);
    return code;
}

static PICLOCK_NOINLINE int password_build_work(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                                                const piclock_click *clicks, size_t count,
                                                uint32_t radius, uint32_t width, uint32_t height,
                                                const piclock_cost *cost, const piclock_limits *limits,
                                                const uint8_t salt[PICLOCK_SALT_BYTES],
                                                char *stored, size_t *len)
{
    if (!salt)
        return PICLOCK_E_ARGUMENT;
    return build(image_hash, clicks, count, radius, width, height, cost, limits, salt, stored, len);
}

int piclock_password_build(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                           const piclock_click *clicks, size_t count,
                           uint32_t radius, uint32_t width, uint32_t height,
                           const piclock_cost *cost, const piclock_limits *limits,
                           const uint8_t salt[PICLOCK_SALT_BYTES],
                           char *stored, size_t *len)
{
    int code = password_build_work(image_hash, clicks, count, radius, width, height, cost, limits, salt, stored, len);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int password_generate_work(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                                                   const piclock_click *clicks, size_t count,
                                                   uint32_t radius, uint32_t width, uint32_t height,
                                                   const piclock_cost *cost, const piclock_limits *limits,
                                                   char *stored, size_t *len)
{
    return build(image_hash, clicks, count, radius, width, height, cost, limits, NULL, stored, len);
}

int piclock_password_generate(const uint8_t image_hash[PICLOCK_HASH_BYTES],
                              const piclock_click *clicks, size_t count,
                              uint32_t radius, uint32_t width, uint32_t height,
                              const piclock_cost *cost, const piclock_limits *limits,
                              char *stored, size_t *len)
{
    int code = password_generate_work(image_hash, clicks, count, radius, width, height, cost, limits, stored, len);

    piclock_wipe_stack();
    return code;
}

/* ---- checking ------------------------------------------------------------- */

/* The click bytes these clicks give under a stored string's offsets, and
 * whether the tag they lead to is the one stored.
 *
 * A wrong number of clicks costs what a wrong click costs. Whoever tries a
 * login does not hold the string, and an answer that came at once for a
 * wrong count would tell them the right one. */
static int check(const parts *read, const uint8_t *image_hash,
                 const piclock_click *clicks, size_t count, uint32_t longer,
                 const piclock_limits *limits, uint8_t *encoded)
{
    /* As long as the longest click bytes there are: a string of sixteen
     * clicks has this much derived for it. */
    static const uint8_t nothing[PICLOCK_CLICKS_ENCODED_MAX] = { 0 };
    piclock_offset offsets[PICLOCK_SLOTS];
    uint8_t tag[PICLOCK_KEY_BYTES];
    size_t i;
    int code, same, cells;

    if (count != read->count) {
        code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, nothing, PICLOCK_CLICKS_ENCODED(read->count),
                                  NULL, 0, image_hash, read->salt, &read->cost,
                                  read->offsets, 8 * (size_t)read->count, tag);
        piclock_wipe(tag, sizeof tag);
        return code == PICLOCK_OK ? PICLOCK_E_UNLOCK : code;
    }
    memset(offsets, 0, sizeof offsets);
    for (i = 0; i < count; i++) {
        offsets[i].x = load32(read->offsets + 8 * i);
        offsets[i].y = load32(read->offsets + 8 * i + 4);
    }
    code = piclock_clicks_locate(clicks, count, PICLOCK_SIDE_MAX, PICLOCK_SIDE_MAX,
                                 read->radius, offsets, encoded);
    if (code == PICLOCK_OK)
        code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, PICLOCK_CLICKS_ENCODED(count),
                                  NULL, 0, image_hash, read->salt, &read->cost,
                                  read->offsets, 8 * count, tag);
    /* Both tests are made whatever the first says. The cells are held to
     * the picture because the radius belongs to whoever wrote the string:
     * without that, a string could be written whose one cell held the whole
     * picture, and any clicks would validate. */
    if (code == PICLOCK_OK) {
        same  = piclock_equal(tag, read->tag, sizeof tag);
        cells = piclock_cells_fit(read->radius, longer, limits);
        if (!same || !cells)
            code = PICLOCK_E_UNLOCK;
    }
    piclock_wipe(tag, sizeof tag);
    return code;
}

static PICLOCK_NOINLINE int password_validate_work(const char *stored, size_t len,
                                                   const uint8_t image_hash[PICLOCK_HASH_BYTES],
                                                   const piclock_click *clicks, size_t count,
                                                   uint32_t longer, const piclock_limits *limits)
{
    parts read;
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    int code;

    if (!limits)
        limits = &password_limits;
    if (!image_hash || !clicks || !piclock_limits_fit(limits)
        || longer < 1 || longer > PICLOCK_SIDE_MAX)
        return PICLOCK_E_ARGUMENT;
    code = read_parts(stored, len, limits, &read);
    if (code == PICLOCK_OK)
        code = check(&read, image_hash, clicks, count, longer, limits, encoded);
    piclock_wipe(encoded, sizeof encoded);
    return code;
}

int piclock_password_validate(const char *stored, size_t len,
                              const uint8_t image_hash[PICLOCK_HASH_BYTES],
                              const piclock_click *clicks, size_t count,
                              uint32_t longer, const piclock_limits *limits)
{
    int code = password_validate_work(stored, len, image_hash, clicks, count, longer, limits);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int password_rehash_work(const char *stored, size_t len,
                                                 const uint8_t image_hash[PICLOCK_HASH_BYTES],
                                                 const piclock_click *clicks, size_t count,
                                                 uint32_t longer,
                                                 const piclock_cost *cost, const piclock_limits *limits,
                                                 char *out, size_t *out_len)
{
    parts read;
    uint8_t encoded[PICLOCK_CLICKS_ENCODED_MAX];
    char text[PICLOCK_PASSWORD_MAX + 1];
    size_t written;
    int code;

    if (!limits)
        limits = &password_limits;
    if (!image_hash || !clicks || !cost || !out || !out_len
        || !piclock_limits_fit(limits) || !piclock_cost_fits(cost, limits)
        || longer < 1 || longer > PICLOCK_SIDE_MAX)
        return PICLOCK_E_ARGUMENT;
    code = read_parts(stored, len, limits, &read);
    if (code == PICLOCK_OK)
        code = check(&read, image_hash, clicks, count, longer, limits, encoded);
    if (code == PICLOCK_OK)
        code = piclock_random(read.salt, sizeof read.salt);
    if (code == PICLOCK_OK) {
        read.cost = *cost;
        code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, encoded, PICLOCK_CLICKS_ENCODED(count),
                                  NULL, 0, image_hash, read.salt, cost,
                                  read.offsets, 8 * count, read.tag);
    }
    if (code == PICLOCK_OK) {
        written = write_parts(&read, text);
        memcpy(out, text, written + 1);
        *out_len = written;
    }
    piclock_wipe(encoded, sizeof encoded);
    piclock_wipe(text, sizeof text);
    return code;
}

int piclock_password_rehash(const char *stored, size_t len,
                            const uint8_t image_hash[PICLOCK_HASH_BYTES],
                            const piclock_click *clicks, size_t count,
                            uint32_t longer,
                            const piclock_cost *cost, const piclock_limits *limits,
                            char *out, size_t *out_len)
{
    int code = password_rehash_work(stored, len, image_hash, clicks, count, longer, cost, limits, out, out_len);

    piclock_wipe_stack();
    return code;
}

int piclock_password_dummy(const piclock_cost *cost, const piclock_limits *limits)
{
    static const uint8_t nothing[PICLOCK_HASH_BYTES] = { 0 };
    uint8_t tag[PICLOCK_KEY_BYTES];
    int code;

    if (!limits)
        limits = &password_limits;
    if (!cost || !piclock_limits_fit(limits) || !piclock_cost_fits(cost, limits))
        return PICLOCK_E_ARGUMENT;
    /* What a login with five clicks costs: 60 click bytes and 40 of offsets. */
    code = piclock_unlock_key(PICLOCK_FOR_PASSWORD, nothing, PICLOCK_CLICKS_ENCODED(5),
                              NULL, 0, nothing, nothing, cost, nothing, 40, tag);
    piclock_wipe(tag, sizeof tag);
    return code;
}
