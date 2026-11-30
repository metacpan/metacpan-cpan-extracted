#include "imgpix/encode.h"

#include "imgpix/imgpix.h"
#include "imgpix/wipe.h"

#include <string.h>

/* Bytes that grow, and bits put into them: what every writer of a file puts
 * its file into.
 *
 * Room is never asked of imgpix_realloc, which may move the bytes and leave
 * the old ones lying where nothing wipes them. A new block is asked for, the
 * bytes are copied, and the old block is wiped and given back. It is wiped
 * over all of its room and not only over its len, since a writer may have
 * put bytes past len that it never came to count. */

/* The room the first bytes are given. Every room after it is this doubled. */
#define FIRST 256

void imgpix_bytes_begin(imgpix_bytes *b)
{
    if (!b)
        return;
    b->at   = NULL;
    b->len  = 0;
    b->room = 0;
}

int imgpix_bytes_room(imgpix_bytes *b, size_t more)
{
    uint8_t *grown;
    size_t need, room;

    if (!b)
        return IMGPIX_E_ARGUMENT;
    /* No more than half of what a size can count, so that neither the sum
     * here nor the doubling below can run past the end of a size. */
    if (b->len > SIZE_MAX / 2 || more > SIZE_MAX / 2 - b->len)
        return IMGPIX_E_MEMORY;
    need = b->len + more;
    if (need <= b->room)
        return IMGPIX_OK;
    room = b->room ? b->room : FIRST;
    while (room < need)
        room *= 2;
    grown = (uint8_t *)imgpix_malloc(room);
    if (!grown)
        return IMGPIX_E_MEMORY;
    if (b->len)
        memcpy(grown, b->at, b->len);
    if (b->at) {
        imgpix_wipe(b->at, b->room);
        imgpix_free(b->at);
    }
    b->at   = grown;
    b->room = room;
    return IMGPIX_OK;
}

int imgpix_bytes_put(imgpix_bytes *b, const void *from, size_t n)
{
    int code;

    if (!b || (!from && n))
        return IMGPIX_E_ARGUMENT;
    if (!n)
        return IMGPIX_OK;
    code = imgpix_bytes_room(b, n);
    if (code != IMGPIX_OK)
        return code;
    memcpy(b->at + b->len, from, n);
    b->len += n;
    return IMGPIX_OK;
}

void imgpix_bytes_free(imgpix_bytes *b)
{
    if (!b)
        return;
    if (b->at) {
        imgpix_wipe(b->at, b->room);
        imgpix_free(b->at);
    }
    b->at   = NULL;
    b->len  = 0;
    b->room = 0;
}

void imgpix_bits_begin(imgpix_bits *w, imgpix_bytes *to)
{
    if (!w)
        return;
    w->to    = to;
    w->held  = 0;
    w->count = 0;
}

/* A writer that was never begun, or that has been written over. Its count
 * is looked at before anything is shifted by it. */
static int unfit(const imgpix_bits *w)
{
    return !w || !w->to || w->count < 0 || w->count > 7;
}

int imgpix_bits_put(imgpix_bits *w, uint32_t value, int count)
{
    uint64_t held;
    int have, code;

    if (unfit(w) || count < 0 || count > 32)
        return IMGPIX_E_ARGUMENT;
    if (!count)
        return IMGPIX_OK;
    /* 64 bits take the 7 that may be waiting and 32 more. They are also
     * what makes a count of 32 sound: a number of 32 bits shifted by 32 is
     * not defined, and one of 64 is. */
    held = w->held | (((uint64_t)value & ((UINT64_C(1) << count) - 1)) << w->count);
    have = w->count + count;
    /* Room for every whole byte first, so that a refusal has put nothing. */
    code = imgpix_bytes_room(w->to, (size_t)(have >> 3));
    if (code != IMGPIX_OK)
        return code;
    while (have >= 8) {
        w->to->at[w->to->len++] = (uint8_t)(held & 0xFF);
        held >>= 8;
        have  -= 8;
    }
    w->held  = held;
    w->count = have;
    return IMGPIX_OK;
}

int imgpix_bits_flush(imgpix_bits *w)
{
    int code;

    if (unfit(w))
        return IMGPIX_E_ARGUMENT;
    if (!w->count)
        return IMGPIX_OK;
    code = imgpix_bytes_room(w->to, 1);
    if (code != IMGPIX_OK)
        return code;
    w->to->at[w->to->len++] = (uint8_t)(w->held & 0xFF);
    w->held  = 0;
    w->count = 0;
    return IMGPIX_OK;
}
