#include "vidfrm/meta.h"

#include <string.h>

static void box(vidfrm_bytes *out, const char *name, size_t length)
{
    vidfrm_bytes_32(out, (uint32_t)length);
    vidfrm_bytes_put(out, name, 4);
}

/* A value in a list: its kind, four bytes of nought, and its bytes. */
#define DATA_HEAD 16

static void data(vidfrm_bytes *out, uint32_t type, const uint8_t *bytes, size_t len)
{
    box(out, "data", DATA_HEAD + len);
    vidfrm_bytes_32(out, type);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_put(out, bytes, len);
}

/* ---- tags --------------------------------------------------------------------- */

static int listed(const vidfrm_item *item)
{
    return item->kind == VIDFRM_ITEM_TAG || item->kind == VIDFRM_ITEM_CODE || item->kind == VIDFRM_ITEM_OWN;
}

static int cover(const vidfrm_item *item)
{
    return item->kind == VIDFRM_ITEM_TAG && vidfrm_tag_named(item->name)->form == VIDFRM_FORM_COVER;
}

/* The bytes a tag's value takes. */
static size_t value_length(const vidfrm_item *item)
{
    const vidfrm_tag *tag = item->kind == VIDFRM_ITEM_TAG ? vidfrm_tag_named(item->name) : NULL;

    return tag && tag->form != VIDFRM_FORM_TEXT && tag->form != VIDFRM_FORM_COVER ? tag->width : item->len;
}

/* The bytes of everything ilst holds. Covers lie together in the order,
 * and all of them are in one box. */
size_t vidfrm_ilst_length(const vidfrm_item *const *ordered, size_t count)
{
    size_t n, length = 0;
    int covers = 0;

    for (n = 0; n < count; n++) {
        const vidfrm_item *item = ordered[n];

        if (!listed(item))
            continue;
        if (cover(item)) {
            length += (covers++ ? 0 : 8) + DATA_HEAD + item->len;
        } else if (item->kind == VIDFRM_ITEM_OWN) {
            length += 8 + 12 + strlen(item->space) + 12 + strlen(item->name) + DATA_HEAD + item->len;
        } else {
            length += 8 + DATA_HEAD + value_length(item);
        }
    }
    return length;
}

#define ILST_HDLR 33

size_t vidfrm_tags_length(const vidfrm_item *const *ordered, size_t count)
{
    size_t ilst = vidfrm_ilst_length(ordered, count);

    return ilst ? 12 + ILST_HDLR + 8 + ilst : 0;
}

static void number(vidfrm_bytes *out, uint64_t value, unsigned width)
{
    uint8_t bytes[4];
    unsigned n;

    for (n = 0; n < width; n++)
        bytes[n] = (uint8_t)(value >> (8 * (width - 1 - n)));
    data(out, VIDFRM_TYPE_NUMBER, bytes, width);
}

static void pair(vidfrm_bytes *out, const vidfrm_item *item, unsigned width)
{
    uint8_t bytes[8] = { 0, 0, 0, 0, 0, 0, 0, 0 };

    bytes[2] = (uint8_t)(item->number >> 8);
    bytes[3] = (uint8_t)item->number;
    bytes[4] = (uint8_t)(item->second >> 8);
    bytes[5] = (uint8_t)item->second;
    data(out, VIDFRM_TYPE_BYTES, bytes, width);
}

static void named_part(vidfrm_bytes *out, const char *box_name, const char *text)
{
    box(out, box_name, 12 + strlen(text));
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_text(out, text);
}

void vidfrm_tags_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count)
{
    size_t length = vidfrm_tags_length(ordered, count);

    if (!length)
        return;
    box(out, "meta", length);
    vidfrm_bytes_32(out, 0);
    box(out, "hdlr", ILST_HDLR);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_put(out, "mdirappl", 8);
    vidfrm_bytes_put(out, "\0\0\0\0\0\0\0\0\0", 9);
    box(out, "ilst", length - 12 - ILST_HDLR);
    vidfrm_ilst_build(out, ordered, count);
}

void vidfrm_ilst_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count)
{
    size_t n, m;

    for (n = 0; n < count; n++) {
        const vidfrm_item *item = ordered[n];
        const vidfrm_tag *tag = item->kind == VIDFRM_ITEM_TAG ? vidfrm_tag_named(item->name) : NULL;

        if (!listed(item))
            continue;
        if (tag && tag->form == VIDFRM_FORM_COVER) {
            size_t covers = 0;

            for (m = n; m < count && cover(ordered[m]); m++)
                covers += DATA_HEAD + ordered[m]->len;
            box(out, tag->code, 8 + covers);
            for (; n < m; n++)
                data(out, vidfrm_picture_kind(ordered[n]->bytes, ordered[n]->len), ordered[n]->bytes, ordered[n]->len);
            n--;
        } else if (item->kind == VIDFRM_ITEM_OWN) {
            box(out, "----", 8 + 12 + strlen(item->space) + 12 + strlen(item->name) + DATA_HEAD + item->len);
            named_part(out, "mean", item->space);
            named_part(out, "name", item->name);
            data(out, VIDFRM_TYPE_TEXT, item->bytes, item->len);
        } else {
            box(out, tag ? tag->code : item->name, 8 + DATA_HEAD + value_length(item));
            if (tag && tag->form == VIDFRM_FORM_NUMBER)
                number(out, item->number, tag->width);
            else if (tag && tag->form == VIDFRM_FORM_PAIR)
                pair(out, item, tag->width);
            else
                data(out, tag ? VIDFRM_TYPE_TEXT : item->type, item->bytes, item->len);
        }
    }
}

/* ---- keys ----------------------------------------------------------------------- */

#define KEYS_HDLR 33

/* The bytes of the two lists of keys: their names, and their values. */
static size_t keys_lengths(const vidfrm_item *const *ordered, size_t count, size_t *values, uint32_t *keys)
{
    size_t n, names = 0;

    *values = 0;
    *keys   = 0;
    for (n = 0; n < count; n++)
        if (ordered[n]->kind == VIDFRM_ITEM_KEY) {
            names   += 8 + strlen(ordered[n]->name);
            *values += 8 + DATA_HEAD + ordered[n]->len;
            ++*keys;
        }
    return names;
}

size_t vidfrm_keys_length(const vidfrm_item *const *ordered, size_t count)
{
    size_t values, names;
    uint32_t keys;

    names = keys_lengths(ordered, count, &values, &keys);
    return keys ? 8 + KEYS_HDLR + 16 + names + 8 + values : 0;
}

void vidfrm_keys_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count)
{
    size_t values, names, n;
    uint32_t keys, number = 0;

    names = keys_lengths(ordered, count, &values, &keys);
    if (!keys)
        return;
    /* This meta has no four bytes of nought before what it holds, as a
     * .mov has it: the reader of macOS finds keys in no other form. */
    box(out, "meta", 8 + KEYS_HDLR + 16 + names + 8 + values);
    box(out, "hdlr", KEYS_HDLR);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_put(out, "mdta", 4);
    vidfrm_bytes_put(out, "\0\0\0\0\0\0\0\0\0\0\0\0\0", 13);
    box(out, "keys", 16 + names);
    vidfrm_bytes_32(out, 0);
    vidfrm_bytes_32(out, keys);
    for (n = 0; n < count; n++)
        if (ordered[n]->kind == VIDFRM_ITEM_KEY) {
            box(out, "mdta", 8 + strlen(ordered[n]->name));
            vidfrm_bytes_text(out, ordered[n]->name);
        }
    box(out, "ilst", 8 + values);
    for (n = 0; n < count; n++)
        if (ordered[n]->kind == VIDFRM_ITEM_KEY) {
            /* A value is named by the number of its key, from 1. */
            vidfrm_bytes_32(out, (uint32_t)(8 + DATA_HEAD + ordered[n]->len));
            vidfrm_bytes_32(out, ++number);
            data(out, ordered[n]->type, ordered[n]->bytes, ordered[n]->len);
        }
}

/* ---- XMP ------------------------------------------------------------------------ */

const uint8_t vidfrm_xmp_id[16] = {
    0xBE, 0x7A, 0xCF, 0xCB, 0x97, 0xA9, 0x42, 0xE8, 0x9C, 0x71, 0x99, 0x94, 0x91, 0xE3, 0xAF, 0xAC
};

static const vidfrm_item *xmp_of(const vidfrm_item *const *ordered, size_t count)
{
    size_t n;

    for (n = 0; n < count; n++)
        if (ordered[n]->kind == VIDFRM_ITEM_XMP)
            return ordered[n];
    return NULL;
}

size_t vidfrm_xmp_length(const vidfrm_item *const *ordered, size_t count)
{
    const vidfrm_item *xmp = xmp_of(ordered, count);

    return xmp ? 8 + 16 + xmp->len : 0;
}

void vidfrm_xmp_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count)
{
    const vidfrm_item *xmp = xmp_of(ordered, count);

    if (!xmp)
        return;
    box(out, "uuid", 8 + 16 + xmp->len);
    vidfrm_bytes_put(out, vidfrm_xmp_id, 16);
    vidfrm_bytes_put(out, xmp->bytes, xmp->len);
}
