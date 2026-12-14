#include "vidfrm/tables.h"

int vidfrm_tables_found(vidfrm_span stbl, vidfrm_tables *t)
{
    if (!vidfrm_box_child(stbl, "stsz", 0, &t->stsz) || t->stsz.len < 12)
        return VIDFRM_E_VIDEO;
    t->one_size = vidfrm_be32(t->stsz.at + 4);
    t->frames   = vidfrm_be32(t->stsz.at + 8);
    if (!t->frames || (!t->one_size && !vidfrm_box_holds(t->stsz, 12, t->frames, 4)))
        return VIDFRM_E_VIDEO;
    if (!vidfrm_box_child(stbl, "stsc", 0, &t->stsc) || t->stsc.len < 8)
        return VIDFRM_E_VIDEO;
    t->runs = vidfrm_be32(t->stsc.at + 4);
    if (!t->runs || !vidfrm_box_holds(t->stsc, 8, t->runs, 12))
        return VIDFRM_E_VIDEO;
    if (vidfrm_box_child(stbl, "stco", 0, &t->chunks)) {
        t->chunks_wide = 0;
    } else if (vidfrm_box_child(stbl, "co64", 0, &t->chunks)) {
        t->chunks_wide = 1;
    } else {
        return VIDFRM_E_VIDEO;
    }
    if (t->chunks.len < 8)
        return VIDFRM_E_VIDEO;
    t->chunk_count = vidfrm_be32(t->chunks.at + 4);
    if (!t->chunk_count || !vidfrm_box_holds(t->chunks, 8, t->chunk_count, t->chunks_wide ? 8 : 4))
        return VIDFRM_E_VIDEO;
    return VIDFRM_OK;
}

uint32_t vidfrm_tables_size(const vidfrm_tables *t, uint32_t sample)
{
    return t->one_size ? t->one_size : vidfrm_be32(t->stsz.at + 12 + 4 * (size_t)sample);
}

int vidfrm_tables_measured(vidfrm_tables *t, uint64_t length)
{
    uint64_t sum = 0;
    uint32_t frame;

    t->longest = 0;
    if (t->frames > length / VIDFRM_INDEX_EACH)
        return VIDFRM_E_VIDEO;
    if (t->one_size) {
        if (t->frames > length / t->one_size)
            return VIDFRM_E_VIDEO;
        t->longest = t->one_size;
        return VIDFRM_OK;
    }
    for (frame = 0; frame < t->frames; frame++) {
        uint32_t size = vidfrm_tables_size(t, frame);

        if (!size || size > length - sum)
            return VIDFRM_E_VIDEO;
        sum += size;
        if (size > t->longest)
            t->longest = size;
    }
    return VIDFRM_OK;
}

int vidfrm_tables_walked(const vidfrm_tables *t, uint64_t length, vidfrm_sample_seen *seen, void *with)
{
    uint32_t frame = 0, chunk, run = 0;

    if (vidfrm_be32(t->stsc.at + 8) != 1)
        return VIDFRM_E_VIDEO;
    for (chunk = 0; chunk < t->chunk_count && frame < t->frames; chunk++) {
        const uint8_t *at = t->chunks.at + 8;
        uint64_t place = t->chunks_wide ? vidfrm_be64(at + 8 * (size_t)chunk) : vidfrm_be32(at + 4 * (size_t)chunk);
        uint32_t held, n;

        while (run + 1 < t->runs && vidfrm_be32(t->stsc.at + 8 + 12 * (size_t)(run + 1)) <= chunk + 1) {
            if (vidfrm_be32(t->stsc.at + 8 + 12 * (size_t)(run + 1)) <= vidfrm_be32(t->stsc.at + 8 + 12 * (size_t)run))
                return VIDFRM_E_VIDEO;
            run++;
        }
        held = vidfrm_be32(t->stsc.at + 8 + 12 * (size_t)run + 4);
        for (n = 0; n < held && frame < t->frames; n++, frame++) {
            uint32_t size = vidfrm_tables_size(t, frame);

            if (place > length || size > length - place)
                return VIDFRM_E_VIDEO;
            seen(with, frame, place, size);
            place += size;
        }
    }
    return frame == t->frames ? VIDFRM_OK : VIDFRM_E_VIDEO;
}

/* Where the places and the sizes of a track's samples are kept. */
typedef struct {
    uint64_t *places;
    uint32_t *sizes;
} kept;

static void keep(void *with, uint32_t sample, uint64_t place, uint32_t size)
{
    kept *k = with;

    k->places[sample] = place;
    k->sizes[sample]  = size;
}

int vidfrm_tables_placed(const vidfrm_tables *t, uint64_t length, uint64_t *places, uint32_t *sizes)
{
    kept k;

    k.places = places;
    k.sizes  = sizes;
    return vidfrm_tables_walked(t, length, keep, &k);
}
