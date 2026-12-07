#include "vidfrm/decode.h"
#include "vidfrm/decode_tables.h"

#include <string.h>

const uint8_t vidfrm_dscan[16] = { 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15 };

/* The standard's Table 9-4 for a macroblock predicted inside its frame. */
int vidfrm_dpattern(uint32_t code)
{
    static const uint8_t intra[48] = {
        47, 31, 15, 0, 23, 27, 29, 30, 7, 11, 13, 14, 39, 43, 45, 46, 16, 3, 5, 10, 12, 19, 21, 26,
        28, 35, 37, 42, 44, 1, 2, 4, 8, 17, 18, 20, 24, 6, 9, 22, 25, 32, 33, 34, 36, 40, 38, 41
    };

    return code < 48 ? intra[code] : -1;
}

/* One code of a table read: what it stands for, or -1 where the bits
 * ahead begin none of its codes. */
static int coded(vidfrm_dbits *b, const vidfrm_code *table)
{
    uint32_t ahead = vidfrm_dbits_peek(b, 16);

    for (; table->length; table++)
        if ((ahead >> (16 - table->length)) == table->bits) {
            vidfrm_dbits_skip(b, table->length);
            return table->value;
        }
    return -1;
}

void vidfrm_dcode(int kind, int table, int value, unsigned *length, unsigned *bits)
{
    const vidfrm_code *codes = NULL;

    *length = 0;
    *bits   = 0;
    if (kind == 0 && table >= 0 && table <= 2)
        codes = table == 0 ? vidfrm_token_0 : table == 1 ? vidfrm_token_1 : vidfrm_token_2;
    else if (kind == 0 && table == 4)
        codes = vidfrm_token_dc;
    else if (kind == 1 && table >= 0 && table < 15)
        codes = vidfrm_zeros[table];
    else if (kind == 2 && table >= 0 && table < 3)
        codes = vidfrm_zeros_dc[table];
    else if (kind == 3 && table >= 0 && table < 7)
        codes = vidfrm_run[table];
    for (; codes && codes->length; codes++)
        if (codes->value == value) {
            *length = codes->length;
            *bits   = codes->bits;
            return;
        }
}

int vidfrm_dblock(vidfrm_dbits *b, int32_t levels[16], int most, int nc)
{
    int32_t level[16];
    int run[16], total, ones, value, suffix, left, i, at;

    memset(levels, 0, 16 * sizeof levels[0]);
    if (nc < 0) {
        value = coded(b, vidfrm_token_dc);
    } else if (nc >= 8) {
        /* Six bits: the count less one and the trailing ones, and 3 for a
         * block of no levels. */
        value = (int)vidfrm_dbits_get(b, 6);
        value = value == 3 ? 0 : value + 4;
    } else {
        value = coded(b, nc < 2 ? vidfrm_token_0 : nc < 4 ? vidfrm_token_1 : vidfrm_token_2);
    }
    if (value < 0)
        return -1;
    total = value >> 2;
    ones  = value & 3;
    if (total > most || ones > total)
        return -1;
    if (!total)
        return 0;
    suffix = total > 10 && ones < 3 ? 1 : 0;
    for (i = 0; i < total; i++) {
        uint32_t ahead;
        int32_t code;
        unsigned prefix = 0, size;

        if (i < ones) {
            level[i] = vidfrm_dbits_get(b, 1) ? -1 : 1;
            continue;
        }
        /* Noughts and then a one. More than fifteen noughts is a code of
         * another profile. */
        ahead = vidfrm_dbits_peek(b, 16);
        if (!ahead)
            return -1;
        while (!(ahead & 0x8000u)) {
            ahead <<= 1;
            prefix++;
        }
        vidfrm_dbits_skip(b, prefix + 1);
        code = (int32_t)prefix << suffix;
        size = prefix == 14 && suffix == 0 ? 4 : prefix == 15 ? 12 : (unsigned)suffix;
        if (size)
            code += (int32_t)vidfrm_dbits_get(b, size);
        if (prefix == 15 && suffix == 0)
            code += 15;
        if (i == ones && ones < 3)
            code += 2;
        level[i] = code & 1 ? -((code + 1) / 2) : (code + 2) / 2;
        if (suffix == 0)
            suffix = 1;
        if ((level[i] < 0 ? -level[i] : level[i]) > (3 << (suffix - 1)) && suffix < 6)
            suffix++;
    }
    left = 0;
    if (total < most) {
        left = coded(b, most == 4 ? vidfrm_zeros_dc[total - 1] : vidfrm_zeros[total - 1]);
        if (left < 0 || left + total > most)
            return -1;
    }
    for (i = 0; i < total - 1; i++) {
        run[i] = 0;
        if (left > 0) {
            run[i] = coded(b, vidfrm_run[(left > 7 ? 7 : left) - 1]);
            if (run[i] < 0 || run[i] > left)
                return -1;
            left -= run[i];
        }
    }
    run[total - 1] = left;
    /* The levels came last first. Each is put after its run of noughts. */
    for (at = -1, i = total - 1; i >= 0; i--) {
        at += run[i] + 1;
        levels[at] = level[i];
    }
    return total;
}
