#include "piclock/piclock.h"
#include "piclock/clicks.h"
#include "piclock/image.h"
#include "piclock/wipe.h"

/* The corner written for a click that is off the image: the lowest 32 bit
 * number. An enrolled corner is never under minus the radius. */
#define NOWHERE (-INT64_C(2147483648))

uint32_t piclock_clicks_default_radius(uint32_t width, uint32_t height)
{
    static const uint32_t rungs[11] = { 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524 };
    uint64_t longer = width > height ? width : height;
    size_t at = 2;

    /* Up the ladder while the next rung is nearer a hundredth of the longer
     * side than this one is, nearness being by ratio: the two are as near
     * where the hundredth, squared, is their product. */
    while (at < 10 && longer * longer >= UINT64_C(10000) * rungs[at] * rungs[at + 1])
        at++;
    /* And down it again while sixteen cells do not fit along that side. */
    while (at > 0 && (2 * (uint64_t)rungs[at] + 1) * 16 > longer)
        at--;
    return rungs[at];
}

/* Division that rounds down and the remainder that goes with it, for a
 * divisor above zero. C's own round toward zero, which is the wrong cell for
 * a click within radius of the left or top edge, where x - radius is below
 * zero. */
static int64_t floor_div(int64_t a, int64_t b)
{
    int64_t q = a / b;
    return a % b < 0 ? q - 1 : q;
}

static int64_t floor_mod(int64_t a, int64_t b)
{
    int64_t m = a % b;
    return m < 0 ? m + b : m;
}

static void store32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

static int measures_fit(uint32_t width, uint32_t height, uint32_t radius)
{
    return width >= 1 && width <= PICLOCK_IMAGE_MAX_SIDE
        && height >= 1 && height <= PICLOCK_IMAGE_MAX_SIDE
        && radius <= PICLOCK_CLICKS_RADIUS_MAX;
}

static int on_image(const piclock_click *click, uint32_t width, uint32_t height)
{
    return click->x >= 0 && click->x < (int64_t)width
        && click->y >= 0 && click->y < (int64_t)height;
}

/* Whether two clicks are one place: within the radius of each other on both
 * axes, so that either would be taken for the other. */
static int one_place(const piclock_click *a, const piclock_click *b, int64_t reach)
{
    int64_t across = a->x - b->x, down = a->y - b->y;

    return across >= -reach && across <= reach && down >= -reach && down <= reach;
}

/* Whether some three of the clicks are three places, no two of the three
 * being one place. Every three are tried, so the answer does not turn on the
 * order the clicks came in. */
static int three_places(const piclock_click *clicks, size_t count, int64_t reach)
{
    size_t i, j, k;

    for (i = 0; i < count; i++)
        for (j = i + 1; j < count; j++) {
            if (one_place(clicks + i, clicks + j, reach))
                continue;
            for (k = j + 1; k < count; k++)
                if (!one_place(clicks + i, clicks + k, reach)
                    && !one_place(clicks + j, clicks + k, reach))
                    return 1;
        }
    return 0;
}

/* A version, the radius, the image's size and the number of clicks, then the
 * corner of each click's cell, x then y. Every number is 32 bits with its
 * low byte first, and a corner below zero is in two's complement. */
static void encode(uint8_t *encoded, const int64_t (*corners)[2], size_t count,
                   uint32_t width, uint32_t height, uint32_t radius)
{
    size_t i;

    store32(encoded, PICLOCK_CLICKS_VERSION);
    store32(encoded + 4, radius);
    store32(encoded + 8, width);
    store32(encoded + 12, height);
    store32(encoded + 16, (uint32_t)count);
    for (i = 0; i < count; i++) {
        store32(encoded + 20 + 8 * i, (uint32_t)corners[i][0]);
        store32(encoded + 24 + 8 * i, (uint32_t)corners[i][1]);
    }
}

/* Enrolment, for a picture by itself or for one of a set: least is the fewest
 * clicks it may have, and places is whether it must hold three places by
 * itself. */
static int enrolled(const piclock_click *clicks, size_t count,
                    uint32_t width, uint32_t height, uint32_t radius,
                    piclock_offset *offsets, uint8_t *encoded, size_t least, int places)
{
    int64_t corners[PICLOCK_CLICKS_MAX][2];
    size_t i;
    int64_t reach = radius, side = 2 * (int64_t)radius + 1;

    if (!clicks || !offsets || !encoded || !measures_fit(width, height, radius))
        return PICLOCK_E_ARGUMENT;
    if (count < least || count > PICLOCK_CLICKS_MAX)
        return PICLOCK_E_CLICK_COUNT;
    for (i = 0; i < count; i++)
        if (!on_image(clicks + i, width, height))
            return PICLOCK_E_CLICK_OUTSIDE;

    if (places && !three_places(clicks, count, reach))
        return PICLOCK_E_CLICK_PLACES;

    /* The click is the centre of its cell, so the cell's corner is the click
     * less the radius, and the offset is where that corner falls in a grid
     * of this side counted from the image's own corner. */
    for (i = 0; i < count; i++) {
        corners[i][0] = clicks[i].x - reach;
        corners[i][1] = clicks[i].y - reach;
        offsets[i].x = (uint32_t)floor_mod(corners[i][0], side);
        offsets[i].y = (uint32_t)floor_mod(corners[i][1], side);
    }
    encode(encoded, (const int64_t (*)[2])corners, count, width, height, radius);
    piclock_wipe(corners, sizeof corners);
    return PICLOCK_OK;
}

static int located(const piclock_click *clicks, size_t count,
                   uint32_t width, uint32_t height, uint32_t radius,
                   const piclock_offset *offsets, uint8_t *encoded, size_t least)
{
    int64_t corners[PICLOCK_CLICKS_MAX][2];
    int64_t side = 2 * (int64_t)radius + 1;
    size_t i;

    if (!clicks || !offsets || !encoded || !measures_fit(width, height, radius))
        return PICLOCK_E_ARGUMENT;
    if (count < least || count > PICLOCK_CLICKS_MAX)
        return PICLOCK_E_CLICK_COUNT;
    for (i = 0; i < count; i++)
        if (offsets[i].x >= side || offsets[i].y >= side)
            return PICLOCK_E_ARGUMENT;

    /* The corner of the cell this click falls in, in the grid shifted by the
     * stored offset. It is the enrolled corner exactly when the click is
     * within the radius of the enrolled one. */
    for (i = 0; i < count; i++) {
        if (on_image(clicks + i, width, height)) {
            corners[i][0] = floor_div(clicks[i].x - offsets[i].x, side) * side + offsets[i].x;
            corners[i][1] = floor_div(clicks[i].y - offsets[i].y, side) * side + offsets[i].y;
        } else {
            corners[i][0] = NOWHERE;
            corners[i][1] = NOWHERE;
        }
    }
    encode(encoded, (const int64_t (*)[2])corners, count, width, height, radius);
    piclock_wipe(corners, sizeof corners);
    return PICLOCK_OK;
}

static PICLOCK_NOINLINE int clicks_enrol_work(const piclock_click *clicks, size_t count,
                                              uint32_t width, uint32_t height, uint32_t radius,
                                              piclock_offset *offsets, uint8_t *encoded)
{
    return enrolled(clicks, count, width, height, radius, offsets, encoded, PICLOCK_CLICKS_MIN, 1);
}

int piclock_clicks_enrol(const piclock_click *clicks, size_t count,
                         uint32_t width, uint32_t height, uint32_t radius,
                         piclock_offset *offsets, uint8_t *encoded)
{
    int code = clicks_enrol_work(clicks, count, width, height, radius, offsets, encoded);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int clicks_locate_work(const piclock_click *clicks, size_t count,
                                               uint32_t width, uint32_t height, uint32_t radius,
                                               const piclock_offset *offsets, uint8_t *encoded)
{
    return located(clicks, count, width, height, radius, offsets, encoded, PICLOCK_CLICKS_MIN);
}

int piclock_clicks_locate(const piclock_click *clicks, size_t count,
                          uint32_t width, uint32_t height, uint32_t radius,
                          const piclock_offset *offsets, uint8_t *encoded)
{
    int code = clicks_locate_work(clicks, count, width, height, radius, offsets, encoded);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int clicks_enrol_part_work(const piclock_click *clicks, size_t count,
                                                   uint32_t width, uint32_t height, uint32_t radius,
                                                   piclock_offset *offsets, uint8_t *encoded)
{
    return enrolled(clicks, count, width, height, radius, offsets, encoded, 1, 0);
}

int piclock_clicks_enrol_part(const piclock_click *clicks, size_t count,
                              uint32_t width, uint32_t height, uint32_t radius,
                              piclock_offset *offsets, uint8_t *encoded)
{
    int code = clicks_enrol_part_work(clicks, count, width, height, radius, offsets, encoded);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int clicks_locate_part_work(const piclock_click *clicks, size_t count,
                                                    uint32_t width, uint32_t height, uint32_t radius,
                                                    const piclock_offset *offsets, uint8_t *encoded)
{
    return located(clicks, count, width, height, radius, offsets, encoded, 1);
}

int piclock_clicks_locate_part(const piclock_click *clicks, size_t count,
                               uint32_t width, uint32_t height, uint32_t radius,
                               const piclock_offset *offsets, uint8_t *encoded)
{
    int code = clicks_locate_part_work(clicks, count, width, height, radius, offsets, encoded);

    piclock_wipe_stack();
    return code;
}

static PICLOCK_NOINLINE int clicks_places_work(const piclock_click *clicks, size_t count, uint32_t radius)
{
    size_t i, j;

    if (!clicks || !count)
        return 0;
    if (three_places(clicks, count, radius))
        return 3;
    for (i = 0; i < count; i++)
        for (j = i + 1; j < count; j++)
            if (!one_place(clicks + i, clicks + j, radius))
                return 2;
    return 1;
}

int piclock_clicks_places(const piclock_click *clicks, size_t count, uint32_t radius)
{
    int code = clicks_places_work(clicks, count, radius);

    piclock_wipe_stack();
    return code;
}

/* One number of the text at *at: 0, or a digit that is not 0 and up to
 * seven more. Moves *at past it. */
static int text_number(const char *text, size_t len, size_t *at, int64_t *out)
{
    size_t start = *at;
    int64_t value = 0;

    if (*at >= len || text[*at] < '0' || text[*at] > '9')
        return 0;
    if (text[*at] == '0') {
        (*at)++;
        *out = 0;
        return 1;
    }
    while (*at < len && *at - start < 8 && text[*at] >= '0' && text[*at] <= '9')
        value = value * 10 + (text[(*at)++] - '0');
    *out = value;
    return 1;
}

static PICLOCK_NOINLINE int clicks_parse_work(const char *text, size_t len,
                                              piclock_click *clicks, size_t room, size_t *count)
{
    size_t at = 0, seen = 0;
    int64_t x = 0, y = 0;
    int fine = text != NULL && clicks != NULL && count != NULL;

    while (fine) {
        fine = text_number(text, len, &at, &x)
            && at < len && text[at++] == ','
            && text_number(text, len, &at, &y);
        if (!fine)
            break;
        if (seen < room) {
            clicks[seen].x = x;
            clicks[seen].y = y;
        }
        seen++;
        if (at == len)
            break;
        fine = text[at++] == ' ';
    }
    x = y = 0;
    if (!fine) {
        if (clicks)
            piclock_wipe(clicks, sizeof(piclock_click) * (seen < room ? seen : room));
        return count ? PICLOCK_E_CLICK_TEXT : PICLOCK_E_ARGUMENT;
    }
    *count = seen;
    return PICLOCK_OK;
}

int piclock_clicks_parse(const char *text, size_t len,
                         piclock_click *clicks, size_t room, size_t *count)
{
    int code = clicks_parse_work(text, len, clicks, room, count);

    piclock_wipe_stack();
    return code;
}

