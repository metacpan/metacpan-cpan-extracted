#include "piclock/portable.h"

#include <stdlib.h>
#include <string.h>

#include "piclock/piclock.h"
#include "piclock/fold_tables.h"
#include "piclock/wipe.h"

/* What a tree holds that another system will not take. portable.h says what
 * is promised. Nothing here touches a disk. */

/* The longest path, in the units Windows counts, that can be opened under
 * any directory at all where long paths are not turned on: 259 less the
 * three of a drive. */
#define UNITS_MOST 256

/* ---- code points ----------------------------------------------------------- */

typedef struct {
    uint32_t *at;
    size_t    count, room;
} points;

static int points_add(points *p, uint32_t point)
{
    uint32_t *grown;

    if (p->count == p->room) {
        grown = (uint32_t *)piclock_realloc(p->at, (p->room * 2 + 64) * sizeof *grown);
        if (!grown)
            return 0;
        p->at   = grown;
        p->room = p->room * 2 + 64;
    }
    p->at[p->count++] = point;
    return 1;
}

/* A name is inside a locked file because its owner wanted it hidden. */
static void points_free(points *p)
{
    if (p->at) {
        piclock_wipe(p->at, p->room * sizeof *p->at);
        piclock_free(p->at);
    }
    p->at    = NULL;
    p->count = 0;
    p->room  = 0;
}

/* The code points of a name: 1, or 0 where it is not UTF-8, or -1 for no
 * memory. Not UTF-8 is a byte that begins nothing, a sequence cut short or
 * longer than it need be, half of a pair, or a number past the last code
 * point. */
static int decoded(const uint8_t *name, size_t len, points *out)
{
    size_t i = 0, more;
    uint32_t point, least;

    out->count = 0;
    while (i < len) {
        point = name[i];
        if (point < 0x80) {
            more  = 0;
            least = 0;
        } else if (point >= 0xC2 && point <= 0xDF) {
            more   = 1;
            least  = 0x80;
            point &= 0x1F;
        } else if (point >= 0xE0 && point <= 0xEF) {
            more   = 2;
            least  = 0x800;
            point &= 0x0F;
        } else if (point >= 0xF0 && point <= 0xF4) {
            more   = 3;
            least  = 0x10000;
            point &= 0x07;
        } else {
            return 0;
        }
        if (more > len - i - 1)
            return 0;
        for (i++; more; more--, i++) {
            if ((name[i] & 0xC0) != 0x80)
                return 0;
            point = (point << 6) | (name[i] & 0x3F);
        }
        if (point < least || point > 0x10FFFF || (point >= 0xD800 && point <= 0xDFFF))
            return 0;
        if (!points_add(out, point))
            return -1;
    }
    return 1;
}

/* How many bytes the code points are as UTF-8, and the bytes where out is
 * not NULL. */
static size_t encoded(const points *p, uint8_t *out)
{
    size_t i, len = 0;
    uint32_t point;

    for (i = 0; i < p->count; i++) {
        point = p->at[i];
        if (point < 0x80) {
            if (out)
                out[len] = (uint8_t)point;
            len += 1;
        } else if (point < 0x800) {
            if (out) {
                out[len]     = (uint8_t)(0xC0 | (point >> 6));
                out[len + 1] = (uint8_t)(0x80 | (point & 0x3F));
            }
            len += 2;
        } else if (point < 0x10000) {
            if (out) {
                out[len]     = (uint8_t)(0xE0 | (point >> 12));
                out[len + 1] = (uint8_t)(0x80 | ((point >> 6) & 0x3F));
                out[len + 2] = (uint8_t)(0x80 | (point & 0x3F));
            }
            len += 3;
        } else {
            if (out) {
                out[len]     = (uint8_t)(0xF0 | (point >> 18));
                out[len + 1] = (uint8_t)(0x80 | ((point >> 12) & 0x3F));
                out[len + 2] = (uint8_t)(0x80 | ((point >> 6) & 0x3F));
                out[len + 3] = (uint8_t)(0x80 | (point & 0x3F));
            }
            len += 4;
        }
    }
    return len;
}

/* ---- the tables ------------------------------------------------------------ */

static const piclock_fold_row *row_of(const piclock_fold_row *rows, size_t count, uint32_t point)
{
    size_t low = 0, high = count, middle;

    while (low < high) {
        middle = low + (high - low) / 2;
        if (rows[middle].from < point)
            low = middle + 1;
        else
            high = middle;
    }
    return low < count && rows[low].from == point ? rows + low : NULL;
}

/* The class of a mark, by which marks on one letter are put in order. 0 for
 * everything that is not such a mark. */
static unsigned class_of(uint32_t point)
{
    size_t low = 0, high = PICLOCK_CLASS_ROWS, middle;

    while (low < high) {
        middle = low + (high - low) / 2;
        if (piclock_class_rows[middle].last < point)
            low = middle + 1;
        else
            high = middle;
    }
    return low < PICLOCK_CLASS_ROWS && piclock_class_rows[low].first <= point ? piclock_class_rows[low].class_of : 0;
}

static int rows_added(points *out, const piclock_fold_row *row)
{
    size_t i;

    for (i = 0; i < row->len; i++)
        if (!points_add(out, piclock_fold_pool[row->at + i]))
            return 0;
    return 1;
}

/* Every code point taken apart as far as it goes, and then the marks on each
 * letter put in the order of their classes: the one way of writing a text
 * that Unicode calls canonical and decomposed. A Hangul syllable comes apart
 * by arithmetic. */
static int apart(const points *in, points *out)
{
    const piclock_fold_row *row;
    size_t i, j;
    uint32_t point, syllable;
    unsigned class_here;

    out->count = 0;
    for (i = 0; i < in->count; i++) {
        point = in->at[i];
        if (point >= 0xAC00 && point <= 0xD7A3) {
            syllable = point - 0xAC00;
            if (!points_add(out, 0x1100 + syllable / 588) || !points_add(out, 0x1161 + syllable % 588 / 28))
                return 0;
            if (syllable % 28 && !points_add(out, 0x11A7 + syllable % 28))
                return 0;
            continue;
        }
        row = row_of(piclock_apart_rows, PICLOCK_APART_ROWS, point);
        if (row ? !rows_added(out, row) : !points_add(out, point))
            return 0;
    }
    /* A mark moves back past every mark of a higher class, and never past
     * anything of class 0. */
    for (i = 1; i < out->count; i++) {
        point      = out->at[i];
        class_here = class_of(point);
        if (!class_here)
            continue;
        for (j = i; j > 0 && class_of(out->at[j - 1]) > class_here; j--)
            out->at[j] = out->at[j - 1];
        out->at[j] = point;
    }
    return 1;
}

/* Every code point folded to the one case, in full: a sharp s to two of s. */
static int cased(const points *in, points *out)
{
    const piclock_fold_row *row;
    size_t i;

    out->count = 0;
    for (i = 0; i < in->count; i++) {
        row = row_of(piclock_case_rows, PICLOCK_CASE_ROWS, in->at[i]);
        if (row ? !rows_added(out, row) : !points_add(out, in->at[i]))
            return 0;
    }
    return 1;
}

/* ---- the rules one at a time ------------------------------------------------ */

int piclock_name_folded(const uint8_t *name, size_t len, uint8_t **folded, size_t *folded_len)
{
    points first = { NULL, 0, 0 }, second = { NULL, 0, 0 };
    uint8_t *made = NULL;
    size_t made_len = 0;
    int is_text;

    *folded     = NULL;
    *folded_len = 0;
    is_text = decoded(name, len, &first);
    if (is_text == 0) {
        made_len = len + 1;
        made     = (uint8_t *)piclock_malloc(made_len);
        if (made) {
            made[0] = 0xFF;
            memcpy(made + 1, name, len);
        }
    } else if (is_text > 0 && apart(&first, &second) && cased(&second, &first) && apart(&first, &second)) {
        made_len = encoded(&second, NULL);
        made     = (uint8_t *)piclock_malloc(made_len ? made_len : 1);
        if (made)
            (void)encoded(&second, made);
    }
    points_free(&first);
    points_free(&second);
    if (!made)
        return -1;
    *folded     = made;
    *folded_len = made_len;
    return is_text;
}

static int letters_are(const uint8_t *name, size_t len, const char *word)
{
    size_t i;

    if (strlen(word) != len)
        return 0;
    for (i = 0; i < len; i++)
        if ((name[i] >= 'a' && name[i] <= 'z' ? name[i] - 32 : name[i]) != (uint8_t)word[i])
            return 0;
    return 1;
}

int piclock_name_windows(const uint8_t *name, size_t len)
{
    static const char *const devices[] = { "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$" };
    size_t i, stem;

    for (i = 0; i < len; i++)
        if (name[i] < 0x20 || memchr("<>:\"/\\|?*", name[i], 9))
            return PICLOCK_PORTABLE_CHARACTER;
    if (len && (name[len - 1] == '.' || name[len - 1] == ' '))
        return PICLOCK_PORTABLE_ENDING;
    /* A device is known by what stands before the first dot, less the spaces
     * at its end: NUL, nul.txt and "Nul .tar.gz" are all the one device. */
    for (stem = 0; stem < len && name[stem] != '.'; stem++)
        ;
    while (stem && name[stem - 1] == ' ')
        stem--;
    for (i = 0; i < sizeof devices / sizeof devices[0]; i++)
        if (letters_are(name, stem, devices[i]))
            return PICLOCK_PORTABLE_DEVICE;
    /* COM and LPT with one digit after them, which may be one of the three
     * that are written raised. */
    if (stem >= 4 && (letters_are(name, 3, "COM") || letters_are(name, 3, "LPT"))) {
        if (stem == 4 && name[3] >= '0' && name[3] <= '9')
            return PICLOCK_PORTABLE_DEVICE;
        if (stem == 5 && name[3] == 0xC2 && (name[4] == 0xB9 || name[4] == 0xB2 || name[4] == 0xB3))
            return PICLOCK_PORTABLE_DEVICE;
    }
    return 0;
}

int piclock_time_small(int64_t seconds)
{
    return seconds >= -INT64_C(2147483648) && seconds <= INT64_C(2147483647);
}

const char *piclock_portable_unicode(void)
{
    return PICLOCK_FOLD_UNICODE;
}

const char *piclock_portable_word(int kind)
{
    switch (kind) {
    case PICLOCK_PORTABLE_SAME:      return "same";
    case PICLOCK_PORTABLE_BYTES:     return "bytes";
    case PICLOCK_PORTABLE_CHARACTER: return "character";
    case PICLOCK_PORTABLE_ENDING:    return "ending";
    case PICLOCK_PORTABLE_DEVICE:    return "device";
    case PICLOCK_PORTABLE_LONG:      return "long";
    case PICLOCK_PORTABLE_LINK:      return "link";
    case PICLOCK_PORTABLE_TIME:      return "time";
    default:                         return "other";
    }
}

const char *piclock_portable_means(int kind)
{
    switch (kind) {
    case PICLOCK_PORTABLE_SAME:
        return "one name where capital and small letters, or two ways of writing an accented letter, are not told apart, as on a Mac and on Windows";
    case PICLOCK_PORTABLE_BYTES:
        return "a name that is not UTF-8, which a Mac will not make and Windows cannot write";
    case PICLOCK_PORTABLE_CHARACTER:
        return "a character that Windows allows in no name";
    case PICLOCK_PORTABLE_ENDING:
        return "a name that ends in a dot or a space, which Windows does not keep";
    case PICLOCK_PORTABLE_DEVICE:
        return "a name that Windows keeps for a device";
    case PICLOCK_PORTABLE_LONG:
        return "a path longer than Windows opens unless long paths are turned on";
    case PICLOCK_PORTABLE_LINK:
        return "a link, which Windows makes only for an administrator or in developer mode";
    case PICLOCK_PORTABLE_TIME:
        return "a time that a clock of 32 bits cannot hold";
    default:
        return "something this version does not know of";
    }
}

/* ---- a tree, entry by entry -------------------------------------------------- */

/* What is in one directory that is open: for each thing, how long its name
 * is and how long its folded form, in four bytes each, and then the two. */
typedef struct {
    uint8_t *held;
    size_t   used, room, count, path_len;
} level;

struct piclock_portable {
    piclock_portable_note note;
    void    *ctx;
    level    levels[PICLOCK_TREE_DEPTH_MAX + 1];
    int      depth, code;
    uint8_t *path, *one, *two;
    uint64_t told;
};

static void tell(piclock_portable *p, int kind, const uint8_t *path, size_t path_len,
                 const uint8_t *other, size_t other_len)
{
    p->told++;
    if (p->note)
        p->note(p->ctx, kind, path, path_len, other, other_len);
}

static uint32_t length_at(const uint8_t *record)
{
    uint32_t length;

    memcpy(&length, record, sizeof length);
    return length;
}

static int level_add(level *l, const uint8_t *name, size_t name_len, const uint8_t *folded, size_t folded_len)
{
    size_t need = 8 + name_len + folded_len;
    uint32_t lengths[2];
    uint8_t *grown;

    if (need > l->room - l->used) {
        grown = (uint8_t *)piclock_realloc(l->held, (l->used + need) * 2 + 1024);
        if (!grown)
            return 0;
        l->held = grown;
        l->room = (l->used + need) * 2 + 1024;
    }
    lengths[0] = (uint32_t)name_len;
    lengths[1] = (uint32_t)folded_len;
    memcpy(l->held + l->used, lengths, 8);
    memcpy(l->held + l->used + 8, name, name_len);
    memcpy(l->held + l->used + 8 + name_len, folded, folded_len);
    l->used += need;
    l->count++;
    return 1;
}

static void level_free(level *l)
{
    if (l->held) {
        piclock_wipe(l->held, l->room);
        piclock_free(l->held);
    }
    memset(l, 0, sizeof *l);
}

/* By the folded form, and two that fold alike by which came first. */
static int by_folded(const void *a, const void *b)
{
    const uint8_t *x = *(const uint8_t *const *)a, *y = *(const uint8_t *const *)b;
    uint32_t x_len = length_at(x + 4), y_len = length_at(y + 4);
    int order = memcmp(x + 8 + length_at(x), y + 8 + length_at(y), x_len < y_len ? x_len : y_len);

    if (order)
        return order;
    if (x_len != y_len)
        return x_len < y_len ? -1 : 1;
    return x < y ? -1 : x > y;
}

static size_t path_made(uint8_t *into, const uint8_t *directory, size_t directory_len, const uint8_t *record)
{
    size_t len = 0, name_len = length_at(record);

    if (directory_len) {
        memcpy(into, directory, directory_len);
        into[directory_len] = '/';
        len = directory_len + 1;
    }
    memcpy(into + len, record + 8, name_len);
    return len + name_len;
}

/* The deepest directory that is open has had its last entry. Every name in
 * it that is one name with an earlier one is told, with the earliest. */
static int level_closed(piclock_portable *p)
{
    level *l = p->levels + p->depth;
    const uint8_t **list;
    size_t i, at, first, one_len, two_len;
    int code = PICLOCK_OK;

    if (l->count > 1) {
        list = (const uint8_t **)piclock_malloc(l->count * sizeof *list);
        if (!list) {
            code = PICLOCK_E_MEMORY;
        } else {
            for (i = 0, at = 0; i < l->count; i++) {
                list[i] = l->held + at;
                at += 8 + length_at(l->held + at) + length_at(l->held + at + 4);
            }
            qsort(list, l->count, sizeof *list, by_folded);
            for (first = 0, i = 1; i < l->count; i++) {
                if (length_at(list[first] + 4) != length_at(list[i] + 4)
                    || memcmp(list[first] + 8 + length_at(list[first]), list[i] + 8 + length_at(list[i]),
                              length_at(list[i] + 4)) != 0) {
                    first = i;
                    continue;
                }
                one_len = path_made(p->one, p->path, l->path_len, list[i]);
                two_len = path_made(p->two, p->path, l->path_len, list[first]);
                tell(p, PICLOCK_PORTABLE_SAME, p->one, one_len, p->two, two_len);
            }
            piclock_free((void *)list);
        }
    }
    level_free(l);
    p->depth--;
    return code;
}

int piclock_portable_begin(piclock_portable **made, piclock_portable_note note, void *ctx)
{
    piclock_portable *p;

    if (!made)
        return PICLOCK_E_ARGUMENT;
    *made = NULL;
    p = (piclock_portable *)piclock_malloc(sizeof *p);
    if (!p)
        return PICLOCK_E_MEMORY;
    memset(p, 0, sizeof *p);
    p->note  = note;
    p->ctx   = ctx;
    p->depth = -1;
    p->path  = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    p->one   = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    p->two   = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    if (!p->path || !p->one || !p->two) {
        piclock_portable_free(p);
        return PICLOCK_E_MEMORY;
    }
    *made = p;
    return PICLOCK_OK;
}

/* How long a path is as Windows counts it: a code point is one unit, or two
 * where it is past the first 65536. */
static size_t units_of(const uint8_t *path, size_t len)
{
    size_t i, units = 0;

    for (i = 0; i < len; i++)
        if ((path[i] & 0xC0) != 0x80)
            units += path[i] >= 0xF0 ? 2 : 1;
    return units;
}

static int entry_looked_at(piclock_portable *p, const piclock_tree_entry *e)
{
    const uint8_t *name;
    uint8_t *folded = NULL;
    size_t i, start = 0, name_len, folded_len = 0;
    int parts = 1, is_text, why, code, added;

    if (!e->path_len) {
        if (p->depth != -1)
            return PICLOCK_E_ARCHIVE;
        p->depth = 0;
        memset(p->levels, 0, sizeof p->levels[0]);
        if (!piclock_time_small(e->seconds))
            tell(p, PICLOCK_PORTABLE_TIME, e->path, 0, NULL, 0);
        return PICLOCK_OK;
    }
    if (p->depth < 0 || e->path_len > PICLOCK_TREE_PATH_MAX)
        return PICLOCK_E_ARCHIVE;
    for (i = 0; i < e->path_len; i++)
        if (e->path[i] == '/') {
            parts++;
            start = i + 1;
        }
    /* The order of a tree means its parent is open, at this depth or above
     * it. Everything deeper has had its last entry. */
    while (p->depth > parts - 1) {
        code = level_closed(p);
        if (code != PICLOCK_OK)
            return code;
    }
    if (p->depth != parts - 1)
        return PICLOCK_E_ARCHIVE;
    name     = e->path + start;
    name_len = e->path_len - start;

    is_text = piclock_name_folded(name, name_len, &folded, &folded_len);
    if (is_text < 0)
        return PICLOCK_E_MEMORY;
    if (!is_text)
        tell(p, PICLOCK_PORTABLE_BYTES, e->path, e->path_len, NULL, 0);
    why = piclock_name_windows(name, name_len);
    if (why)
        tell(p, why, e->path, e->path_len, NULL, 0);
    if (units_of(e->path, e->path_len) > UNITS_MOST)
        tell(p, PICLOCK_PORTABLE_LONG, e->path, e->path_len, NULL, 0);
    if (e->type == PICLOCK_TREE_LINK)
        tell(p, PICLOCK_PORTABLE_LINK, e->path, e->path_len, NULL, 0);
    else if (!piclock_time_small(e->seconds))
        tell(p, PICLOCK_PORTABLE_TIME, e->path, e->path_len, NULL, 0);

    added = level_add(p->levels + p->depth, name, name_len, folded, folded_len);
    piclock_wipe(folded, folded_len);
    piclock_free(folded);
    if (!added)
        return PICLOCK_E_MEMORY;
    if (e->type == PICLOCK_TREE_DIRECTORY) {
        if (p->depth >= PICLOCK_TREE_DEPTH_MAX)
            return PICLOCK_E_ARCHIVE;
        memcpy(p->path, e->path, e->path_len);
        p->depth++;
        memset(p->levels + p->depth, 0, sizeof p->levels[0]);
        p->levels[p->depth].path_len = e->path_len;
    }
    return PICLOCK_OK;
}

int piclock_portable_entry(piclock_portable *p, const piclock_tree_entry *entry)
{
    if (!p || !entry)
        return PICLOCK_E_ARGUMENT;
    /* A refusal stands: nothing is looked at after it. */
    if (p->code == PICLOCK_OK)
        p->code = entry_looked_at(p, entry);
    return p->code;
}

int piclock_portable_file(const uint8_t *name, size_t name_len, int64_t seconds,
                          piclock_portable_note note, void *ctx)
{
    static const uint8_t none[1] = { 0 };
    uint8_t *folded = NULL;
    size_t folded_len = 0;
    int is_text, why;

    if (!note || (name_len && !name))
        return PICLOCK_E_ARGUMENT;
    if (!name_len)
        name = none;
    if (name_len) {
        is_text = piclock_name_folded(name, name_len, &folded, &folded_len);
        if (is_text < 0)
            return PICLOCK_E_MEMORY;
        piclock_wipe(folded, folded_len);
        piclock_free(folded);
        if (!is_text)
            note(ctx, PICLOCK_PORTABLE_BYTES, name, name_len, NULL, 0);
        why = piclock_name_windows(name, name_len);
        if (why)
            note(ctx, why, name, name_len, NULL, 0);
    }
    if (!piclock_time_small(seconds))
        note(ctx, PICLOCK_PORTABLE_TIME, name, name_len, NULL, 0);
    return PICLOCK_OK;
}

int piclock_portable_end(piclock_portable *p, uint64_t *told)
{
    if (!p)
        return PICLOCK_E_ARGUMENT;
    while (p->code == PICLOCK_OK && p->depth >= 0)
        p->code = level_closed(p);
    if (told)
        *told = p->told;
    return p->code;
}

void piclock_portable_free(piclock_portable *p)
{
    int i;

    if (!p)
        return;
    for (i = 0; i <= PICLOCK_TREE_DEPTH_MAX; i++)
        level_free(p->levels + i);
    if (p->path) {
        piclock_wipe(p->path, PICLOCK_TREE_PATH_MAX + 1);
        piclock_free(p->path);
    }
    if (p->one) {
        piclock_wipe(p->one, PICLOCK_TREE_PATH_MAX + 1);
        piclock_free(p->one);
    }
    if (p->two) {
        piclock_wipe(p->two, PICLOCK_TREE_PATH_MAX + 1);
        piclock_free(p->two);
    }
    piclock_free(p);
}
