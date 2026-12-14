#include "vidfrm/meta.h"

#include <string.h>

/* ---- the tables ------------------------------------------------------------- */

/* The tags, in the order a file has them. In a code, \251 is the one byte
 * that prints as a copyright sign. */
static const vidfrm_tag tags[] = {
    { "title",        "\251nam", VIDFRM_FORM_TEXT, 0 },
    { "artist",       "\251ART", VIDFRM_FORM_TEXT, 0 },
    { "album_artist", "aART",    VIDFRM_FORM_TEXT, 0 },
    { "album",        "\251alb", VIDFRM_FORM_TEXT, 0 },
    { "comment",      "\251cmt", VIDFRM_FORM_TEXT, 0 },
    { "date",         "\251day", VIDFRM_FORM_TEXT, 0 },
    { "genre",        "\251gen", VIDFRM_FORM_TEXT, 0 },
    { "composer",     "\251wrt", VIDFRM_FORM_TEXT, 0 },
    { "tool",         "\251too", VIDFRM_FORM_TEXT, 0 },
    { "copyright",    "cprt",    VIDFRM_FORM_TEXT, 0 },
    { "synopsis",     "ldes",    VIDFRM_FORM_TEXT, 0 },
    { "keywords",     "keyw",    VIDFRM_FORM_TEXT, 0 },
    { "grouping",     "\251grp", VIDFRM_FORM_TEXT, 0 },
    { "lyrics",       "\251lyr", VIDFRM_FORM_TEXT, 0 },
    { "show",         "tvsh",    VIDFRM_FORM_TEXT, 0 },
    { "episode_id",   "tven",    VIDFRM_FORM_TEXT, 0 },
    { "network",      "tvnn",    VIDFRM_FORM_TEXT, 0 },
    { "sort_title",   "sonm",    VIDFRM_FORM_TEXT, 0 },
    { "sort_artist",  "soar",    VIDFRM_FORM_TEXT, 0 },
    { "sort_album",   "soal",    VIDFRM_FORM_TEXT, 0 },
    { "description",  "desc",    VIDFRM_FORM_TEXT, 0 },
    { "season",       "tvsn",    VIDFRM_FORM_NUMBER, 4 },
    { "episode",      "tves",    VIDFRM_FORM_NUMBER, 4 },
    { "tempo",        "tmpo",    VIDFRM_FORM_NUMBER, 2 },
    { "compilation",  "cpil",    VIDFRM_FORM_NUMBER, 1 },
    { "media_kind",   "stik",    VIDFRM_FORM_NUMBER, 1 },
    { "track",        "trkn",    VIDFRM_FORM_PAIR, 8 },
    { "disc",         "disk",    VIDFRM_FORM_PAIR, 6 },
    { "cover",        "covr",    VIDFRM_FORM_COVER, 0 }
};
#define TAGS (sizeof tags / sizeof tags[0])

static const char *const heads[] = { "made", "changed", "language", "track_name", "rotation" };
#define HEADS (sizeof heads / sizeof heads[0])
#define HEAD_MADE     0
#define HEAD_CHANGED  1
#define HEAD_LANGUAGE 2
#define HEAD_NAME     3
#define HEAD_ROTATION 4

const vidfrm_tag *vidfrm_tag_at(size_t number)
{
    return number < TAGS ? &tags[number] : NULL;
}

const vidfrm_tag *vidfrm_tag_named(const char *name)
{
    size_t n;

    for (n = 0; name && n < TAGS; n++)
        if (strcmp(tags[n].name, name) == 0)
            return &tags[n];
    return NULL;
}

const vidfrm_tag *vidfrm_tag_coded(const uint8_t code[4])
{
    size_t n;

    for (n = 0; n < TAGS; n++)
        if (memcmp(tags[n].code, code, 4) == 0)
            return &tags[n];
    return NULL;
}

/* The 3GPP boxes of udta, and the tag each says. */
static const struct {
    char box[5];
    const char *name;
} third[] = {
    { "titl", "title" }, { "perf", "artist" }, { "dscp", "description" }, { "cprt", "copyright" },
    { "gnre", "genre" }, { "albm", "album" }, { "yrrc", "date" }, { "auth", NULL }
};
#define THIRD (sizeof third / sizeof third[0])

int vidfrm_third_named(const uint8_t box[4], const char **tag)
{
    size_t n;

    for (n = 0; n < THIRD; n++)
        if (memcmp(third[n].box, box, 4) == 0) {
            *tag = third[n].name;
            return 1;
        }
    return 0;
}

const char *vidfrm_head_at(size_t number)
{
    return number < HEADS ? heads[number] : NULL;
}

int vidfrm_head_named(const char *name)
{
    size_t n;

    for (n = 0; name && n < HEADS; n++)
        if (strcmp(heads[n], name) == 0)
            return (int)n;
    return -1;
}

uint32_t vidfrm_picture_kind(const uint8_t *bytes, size_t len)
{
    if (bytes && len >= 3 && memcmp(bytes, "\xFF\xD8\xFF", 3) == 0)
        return VIDFRM_TYPE_JPEG;
    if (bytes && len >= 8 && memcmp(bytes, "\x89PNG\r\n\x1A\n", 8) == 0)
        return VIDFRM_TYPE_PNG;
    return 0;
}

/* ---- places ----------------------------------------------------------------- */

/* The product of two numbers of 64 bits, in two halves. */
static void product(uint64_t a, uint64_t b, uint64_t *high, uint64_t *low)
{
    uint64_t a1 = a >> 32, a0 = a & 0xFFFFFFFFu, b1 = b >> 32, b0 = b & 0xFFFFFFFFu;
    uint64_t low_low = a0 * b0, low_high = a0 * b1, high_low = a1 * b0, high_high = a1 * b1;
    uint64_t middle = (low_low >> 32) + (low_high & 0xFFFFFFFFu) + (high_low & 0xFFFFFFFFu);

    *low  = (middle << 32) | (low_low & 0xFFFFFFFFu);
    *high = high_high + (low_high >> 32) + (high_low >> 32) + (middle >> 32);
}

int vidfrm_place_before(uint64_t a, uint64_t a_second, uint64_t b, uint64_t b_second)
{
    uint64_t left_high, left_low, right_high, right_low;

    product(a, b_second ? b_second : 1, &left_high, &left_low);
    product(b, a_second ? a_second : 1, &right_high, &right_low);
    return left_high < right_high || (left_high == right_high && left_low < right_low);
}

uint64_t vidfrm_place_ticks(uint64_t number, uint64_t second, uint32_t timescale)
{
    uint64_t whole, left;

    if (!second)
        second = 1;
    whole = number / second;
    left  = number % second;
    /* Whole units first, and then what is left of one: the second product
     * passes 64 bits for no numbers of 32. A place too far to say is the
     * last that can be said. */
    if (timescale && whole > (UINT64_MAX - timescale) / timescale)
        return UINT64_MAX;
    return whole * timescale + (second <= 0xFFFFFFFFu ? left * timescale / second : 0);
}

/* ---- a list held -------------------------------------------------------------- */

/* A name of 1 to 255 bytes. */
static int name_held(const char *name)
{
    size_t len = name ? strlen(name) : 0;

    return len >= 1 && len <= VIDFRM_NAME_MOST;
}

static int text_held(const vidfrm_item *item, size_t most)
{
    return item->type == VIDFRM_TYPE_TEXT && item->len <= most && (item->bytes || !item->len)
        && vidfrm_text_held(item->bytes, item->len);
}

/* Whether an item names something that there is, which is all that is
 * asked of one that says remove. */
static int named(const vidfrm_item *item)
{
    switch (item->kind) {
    case VIDFRM_ITEM_TAG:
        return vidfrm_tag_named(item->name) != NULL;
    case VIDFRM_ITEM_CODE:
        return item->name != NULL && memcmp(item->name, "----", 4) != 0;
    case VIDFRM_ITEM_OWN:
        return name_held(item->space) && name_held(item->name);
    case VIDFRM_ITEM_KEY:
        return name_held(item->name);
    case VIDFRM_ITEM_HEAD:
        return vidfrm_head_named(item->name) >= 0;
    case VIDFRM_ITEM_XMP:
    case VIDFRM_ITEM_CHAPTER:
        return 1;
    default:
        return 0;
    }
}

static int tag_held(const vidfrm_item *item)
{
    const vidfrm_tag *tag = vidfrm_tag_named(item->name);
    uint64_t most;

    switch (tag->form) {
    case VIDFRM_FORM_TEXT:
        return text_held(item, VIDFRM_TEXT_MOST);
    case VIDFRM_FORM_NUMBER:
        most = tag->width == 4 ? 0xFFFFFFFFu : tag->width == 2 ? 0xFFFFu : memcmp(tag->code, "cpil", 4) == 0 ? 1u : 0xFFu;
        return item->type == VIDFRM_TYPE_NUMBER && item->number <= most;
    case VIDFRM_FORM_PAIR:
        return item->type == VIDFRM_TYPE_PAIR && item->number <= 0xFFFFu && item->second <= 0xFFFFu;
    default:
        return vidfrm_picture_kind(item->bytes, item->len) != 0;
    }
}

static int head_held(const vidfrm_item *item)
{
    switch (vidfrm_head_named(item->name)) {
    case HEAD_MADE:
    case HEAD_CHANGED:
        return item->type == VIDFRM_TYPE_NUMBER && item->number >= 1;
    case HEAD_LANGUAGE:
        return item->type == VIDFRM_TYPE_TEXT && item->len == 3 && item->bytes
            && item->bytes[0] >= 'a' && item->bytes[0] <= 'z' && item->bytes[1] >= 'a' && item->bytes[1] <= 'z'
            && item->bytes[2] >= 'a' && item->bytes[2] <= 'z';
    case HEAD_NAME:
        return text_held(item, VIDFRM_NAME_MOST);
    default:
        return item->type == VIDFRM_TYPE_NUMBER
            && (item->number == 0 || item->number == 90 || item->number == 180 || item->number == 270);
    }
}

static int one_held(const vidfrm_item *item, uint32_t frames, int amending)
{
    if (!named(item))
        return 0;
    if (item->type == VIDFRM_TYPE_NONE)
        return amending;
    switch (item->kind) {
    case VIDFRM_ITEM_TAG:
        return tag_held(item);
    case VIDFRM_ITEM_CODE:
        return item->type < VIDFRM_TYPE_PAIR && (item->bytes || !item->len);
    case VIDFRM_ITEM_OWN:
        return text_held(item, VIDFRM_TEXT_MOST);
    case VIDFRM_ITEM_KEY:
        return item->type == VIDFRM_TYPE_TEXT ? text_held(item, VIDFRM_TEXT_MOST)
                                              : item->type < VIDFRM_TYPE_PAIR && (item->bytes || !item->len);
    case VIDFRM_ITEM_HEAD:
        return head_held(item);
    case VIDFRM_ITEM_XMP:
        return item->bytes && item->len >= 1;
    default:
        if (!text_held(item, VIDFRM_NAME_MOST))
            return 0;
        return amending ? item->second <= 0xFFFFFFFFu : !item->second && item->number < frames;
    }
}

/* Whether two items say the same name, which a list may do for covers and
 * for codes that are in no table and for nothing else. */
static int same(const vidfrm_item *a, const vidfrm_item *b)
{
    if (a->kind != b->kind)
        return 0;
    switch (a->kind) {
    case VIDFRM_ITEM_TAG:
        return strcmp(a->name, b->name) == 0 && vidfrm_tag_named(a->name)->form != VIDFRM_FORM_COVER;
    case VIDFRM_ITEM_CODE:
        return 0;
    case VIDFRM_ITEM_OWN:
        return strcmp(a->space, b->space) == 0 && strcmp(a->name, b->name) == 0;
    case VIDFRM_ITEM_KEY:
    case VIDFRM_ITEM_HEAD:
        return strcmp(a->name, b->name) == 0;
    case VIDFRM_ITEM_XMP:
        return 1;
    default:
        return a->type == VIDFRM_TYPE_NONE || b->type == VIDFRM_TYPE_NONE
            || (!vidfrm_place_before(a->number, a->second, b->number, b->second)
                && !vidfrm_place_before(b->number, b->second, a->number, a->second));
    }
}

int vidfrm_items_held(const vidfrm_item *items, size_t count, uint32_t frames, unsigned flags, size_t *which)
{
    size_t n, m, here = 0, covers = 0, chapters = 0, first_chapter = 0;
    uint64_t sum = 0;
    int amending = (flags & VIDFRM_ITEMS_AMENDING) != 0, origin = 0, code = VIDFRM_OK;

    if (count && !items) {
        code = VIDFRM_E_ARGUMENT;
    } else if (count > VIDFRM_ITEMS_MOST) {
        here = VIDFRM_ITEMS_MOST;
        code = VIDFRM_E_ARGUMENT;
    }
    for (n = 0; n < count && code == VIDFRM_OK; n++) {
        const vidfrm_item *item = &items[n];

        here = n;
        if (!one_held(item, frames, amending)) {
            code = VIDFRM_E_ARGUMENT;
            break;
        }
        for (m = 0; m < n && !same(&items[m], item); m++)
            ;
        if (m < n) {
            code = VIDFRM_E_ARGUMENT;
            break;
        }
        if (item->type == VIDFRM_TYPE_NONE)
            continue;
        if (item->kind == VIDFRM_ITEM_TAG && vidfrm_tag_named(item->name)->form == VIDFRM_FORM_COVER
            && ++covers > VIDFRM_COVERS_MOST)
            code = VIDFRM_E_ARGUMENT;
        if (item->kind == VIDFRM_ITEM_CHAPTER) {
            if (!chapters++)
                first_chapter = n;
            if (chapters > VIDFRM_CHAPTERS_MOST)
                code = VIDFRM_E_ARGUMENT;
            if (!item->number)
                origin = 1;
        }
        sum += item->len;
        if (sum > VIDFRM_BEFORE_MOST)
            code = VIDFRM_E_ARGUMENT;
    }
    /* The chapters of a video begin where it does. */
    if (code == VIDFRM_OK && chapters && !origin) {
        here = first_chapter;
        code = VIDFRM_E_ARGUMENT;
    }
    if (which)
        *which = code == VIDFRM_OK ? 0 : here;
    return code;
}

/* ---- a list ordered ----------------------------------------------------------- */

/* Under nought, nought or over it, as a comes before b, with it or after. */
static int compared(const vidfrm_item *a, const vidfrm_item *b)
{
    int by;

    if (a->kind != b->kind)
        return a->kind < b->kind ? -1 : 1;
    switch (a->kind) {
    case VIDFRM_ITEM_TAG: {
        const vidfrm_tag *left = vidfrm_tag_named(a->name), *right = vidfrm_tag_named(b->name);

        return left < right ? -1 : left > right;
    }
    case VIDFRM_ITEM_OWN:
        by = strcmp(a->space, b->space);
        return by ? by : strcmp(a->name, b->name);
    case VIDFRM_ITEM_KEY:
        return strcmp(a->name, b->name);
    case VIDFRM_ITEM_HEAD:
        return vidfrm_head_named(a->name) - vidfrm_head_named(b->name);
    case VIDFRM_ITEM_CHAPTER:
        return vidfrm_place_before(a->number, a->second, b->number, b->second) ? -1
             : vidfrm_place_before(b->number, b->second, a->number, a->second);
    default:
        return 0;
    }
}

void vidfrm_items_ordered(const vidfrm_item *items, size_t count, const vidfrm_item **room)
{
    size_t n, m;

    for (n = 0; n < count; n++) {
        const vidfrm_item *item = &items[n];

        for (m = n; m > 0 && compared(room[m - 1], item) > 0; m--)
            room[m] = room[m - 1];
        room[m] = item;
    }
}
