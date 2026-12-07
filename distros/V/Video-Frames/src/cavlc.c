#include "vidfrm/cavlc.h"
#include "vidfrm/stream.h"

const uint8_t vidfrm_zigzag[16] = { 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15 };

/* The standard's Table 9-5. A row is a count of levels, and across it the
 * count of trailing ones, 0 to 3. Each code is its length and its bits.
 * The first table is for nC of 0 and 1, the second for 2 and 3, the third
 * for 4 to 7. For 8 and more a code is six bits and is worked out. */
static const uint8_t token_length[3][17][4] = {
    {
        {  1,  0,  0,  0 }, {  6,  2,  0,  0 }, {  8,  6,  3,  0 }, {  9,  8,  7,  5 }, { 10,  9,  8,  6 },
        { 11, 10,  9,  7 }, { 13, 11, 10,  8 }, { 13, 13, 11,  9 }, { 13, 13, 13, 10 }, { 14, 14, 13, 11 },
        { 14, 14, 14, 13 }, { 15, 15, 14, 14 }, { 15, 15, 15, 14 }, { 16, 15, 15, 15 }, { 16, 16, 16, 15 },
        { 16, 16, 16, 16 }, { 16, 16, 16, 16 }
    },
    {
        {  2,  0,  0,  0 }, {  6,  2,  0,  0 }, {  6,  5,  3,  0 }, {  7,  6,  6,  4 }, {  8,  6,  6,  4 },
        {  8,  7,  7,  5 }, {  9,  8,  8,  6 }, { 11,  9,  9,  6 }, { 11, 11, 11,  7 }, { 12, 11, 11,  9 },
        { 12, 12, 12, 11 }, { 12, 12, 12, 11 }, { 13, 13, 13, 12 }, { 13, 13, 13, 13 }, { 13, 14, 13, 13 },
        { 14, 14, 14, 13 }, { 14, 14, 14, 14 }
    },
    {
        {  4,  0,  0,  0 }, {  6,  4,  0,  0 }, {  6,  5,  4,  0 }, {  6,  5,  5,  4 }, {  7,  5,  5,  4 },
        {  7,  5,  5,  4 }, {  7,  6,  6,  4 }, {  7,  6,  6,  4 }, {  8,  7,  7,  5 }, {  8,  8,  7,  6 },
        {  9,  8,  8,  7 }, {  9,  9,  8,  8 }, {  9,  9,  9,  8 }, { 10,  9,  9,  9 }, { 10, 10, 10, 10 },
        { 10, 10, 10, 10 }, { 10, 10, 10, 10 }
    }
};

static const uint8_t token_bits[3][17][4] = {
    {
        {  1,  0,  0,  0 }, {  5,  1,  0,  0 }, {  7,  4,  1,  0 }, {  7,  6,  5,  3 }, {  7,  6,  5,  3 },
        {  7,  6,  5,  4 }, { 15,  6,  5,  4 }, { 11, 14,  5,  4 }, {  8, 10, 13,  4 }, { 15, 14,  9,  4 },
        { 11, 10, 13, 12 }, { 15, 14,  9, 12 }, { 11, 10, 13,  8 }, { 15,  1,  9, 12 }, { 11, 14, 13,  8 },
        {  7, 10,  9, 12 }, {  4,  6,  5,  8 }
    },
    {
        {  3,  0,  0,  0 }, { 11,  2,  0,  0 }, {  7,  7,  3,  0 }, {  7, 10,  9,  5 }, {  7,  6,  5,  4 },
        {  4,  6,  5,  6 }, {  7,  6,  5,  8 }, { 15,  6,  5,  4 }, { 11, 14, 13,  4 }, { 15, 10,  9,  4 },
        { 11, 14, 13, 12 }, {  8, 10,  9,  8 }, { 15, 14, 13, 12 }, { 11, 10,  9, 12 }, {  7, 11,  6,  8 },
        {  9,  8, 10,  1 }, {  7,  6,  5,  4 }
    },
    {
        { 15,  0,  0,  0 }, { 15, 14,  0,  0 }, { 11, 15, 13,  0 }, {  8, 12, 14, 12 }, { 15, 10, 11, 11 },
        { 11,  8,  9, 10 }, {  9, 14, 13,  9 }, {  8, 10,  9,  8 }, { 15, 14, 13, 13 }, { 11, 14, 10, 12 },
        { 15, 10, 13, 12 }, { 11, 14,  9, 12 }, {  8, 10, 13,  8 }, { 13,  7,  9, 12 }, {  9, 12, 11, 10 },
        {  5,  8,  7,  6 }, {  1,  4,  3,  2 }
    }
};

/* The same for the four DC levels of a colour plane, nC of -1. */
static const uint8_t token_dc_length[5][4] = {
    { 2, 0, 0, 0 }, { 6, 1, 0, 0 }, { 6, 6, 3, 0 }, { 6, 7, 7, 6 }, { 6, 8, 8, 7 }
};
static const uint8_t token_dc_bits[5][4] = {
    { 1, 0, 0, 0 }, { 7, 1, 0, 0 }, { 4, 6, 1, 0 }, { 3, 3, 2, 5 }, { 2, 3, 2, 0 }
};

/* Tables 9-7 and 9-8: the noughts before the last level, a row for each
 * count of levels from 1 to 15. */
static const uint8_t zeros_length[15][16] = {
    { 1, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 9 },
    { 3, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 6, 6, 6, 6 },
    { 4, 3, 3, 3, 4, 4, 3, 3, 4, 5, 5, 6, 5, 6 },
    { 5, 3, 4, 4, 3, 3, 3, 4, 3, 4, 5, 5, 5 },
    { 4, 4, 4, 3, 3, 3, 3, 3, 4, 5, 4, 5 },
    { 6, 5, 3, 3, 3, 3, 3, 3, 4, 3, 6 },
    { 6, 5, 3, 3, 3, 2, 3, 4, 3, 6 },
    { 6, 4, 5, 3, 2, 2, 3, 3, 6 },
    { 6, 6, 4, 2, 2, 3, 2, 5 },
    { 5, 5, 3, 2, 2, 2, 4 },
    { 4, 4, 3, 3, 1, 3 },
    { 4, 4, 2, 1, 3 },
    { 3, 3, 1, 2 },
    { 2, 2, 1 },
    { 1, 1 }
};
static const uint8_t zeros_bits[15][16] = {
    { 1, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 3, 2, 1 },
    { 7, 6, 5, 4, 3, 5, 4, 3, 2, 3, 2, 3, 2, 1, 0 },
    { 5, 7, 6, 5, 4, 3, 4, 3, 2, 3, 2, 1, 1, 0 },
    { 3, 7, 5, 4, 6, 5, 4, 3, 3, 2, 2, 1, 0 },
    { 5, 4, 3, 7, 6, 5, 4, 3, 2, 1, 1, 0 },
    { 1, 1, 7, 6, 5, 4, 3, 2, 1, 1, 0 },
    { 1, 1, 5, 4, 3, 3, 2, 1, 1, 0 },
    { 1, 1, 1, 3, 3, 2, 2, 1, 0 },
    { 1, 0, 1, 3, 2, 1, 1, 1 },
    { 1, 0, 1, 3, 2, 1, 1 },
    { 0, 1, 1, 2, 1, 3 },
    { 0, 1, 1, 1, 1 },
    { 0, 1, 1, 1 },
    { 0, 1, 1 },
    { 0, 1 }
};

/* Table 9-9 (a): the same for the four DC levels of a colour plane. */
static const uint8_t zeros_dc_length[3][4] = { { 1, 2, 3, 3 }, { 1, 2, 2, 0 }, { 1, 1, 0, 0 } };
static const uint8_t zeros_dc_bits[3][4]   = { { 1, 1, 1, 0 }, { 1, 1, 0, 0 }, { 1, 0, 0, 0 } };

/* Table 9-10: a run of noughts, a row for each count of noughts still to
 * come, 1 to 6 and then more than 6. */
static const uint8_t run_length[7][15] = {
    { 1, 1 },
    { 1, 2, 2 },
    { 2, 2, 2, 2 },
    { 2, 2, 2, 3, 3 },
    { 2, 2, 3, 3, 3, 3 },
    { 2, 3, 3, 3, 3, 3, 3 },
    { 3, 3, 3, 3, 3, 3, 3, 4, 5, 6, 7, 8, 9, 10, 11 }
};
static const uint8_t run_bits[7][15] = {
    { 1, 0 },
    { 1, 1, 0 },
    { 3, 2, 1, 0 },
    { 3, 2, 1, 1, 0 },
    { 3, 2, 3, 2, 1, 0 },
    { 3, 0, 1, 3, 2, 5, 4 },
    { 7, 6, 5, 4, 3, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1 }
};

static uint32_t *rows = NULL;

void vidfrm_cavlc_counted(uint32_t *counted)
{
    rows = counted;
}

int vidfrm_cavlc_row_is(unsigned row)
{
    if (row < VIDFRM_ROWS_TOKEN) {
        unsigned table = row / 68, total = (row % 68) / 4, ones = row % 4;

        if (table == 3)
            return ones <= total;
        if (table == 4)
            return total <= 4 && token_dc_length[total][ones] != 0;
        return token_length[table][total][ones] != 0;
    }
    row -= VIDFRM_ROWS_TOKEN;
    if (row < 15 * 16)
        return zeros_length[row / 16][row % 16] != 0;
    row -= 15 * 16;
    if (row < 3 * 4)
        return zeros_dc_length[row / 4][row % 4] != 0;
    row -= 3 * 4;
    return row < VIDFRM_ROWS_RUN && run_length[row / 15][row % 15] != 0;
}

/* The code of a row, as its length and its bits, for the harness and the
 * tests to hold to the decoder's own tables. A length of 0 is no row. */
void vidfrm_cavlc_row(unsigned row, unsigned *length, unsigned *bits)
{
    *length = 0;
    *bits   = 0;
    if (!vidfrm_cavlc_row_is(row))
        return;
    if (row < VIDFRM_ROWS_TOKEN) {
        unsigned table = row / 68, total = (row % 68) / 4, ones = row % 4;

        if (table == 3) {
            *length = 6;
            *bits   = total ? (total - 1) * 4 + ones : 3;
        } else if (table == 4) {
            *length = token_dc_length[total][ones];
            *bits   = token_dc_bits[total][ones];
        } else {
            *length = token_length[table][total][ones];
            *bits   = token_bits[table][total][ones];
        }
        return;
    }
    row -= VIDFRM_ROWS_TOKEN;
    if (row < 15 * 16) {
        *length = zeros_length[row / 16][row % 16];
        *bits   = zeros_bits[row / 16][row % 16];
        return;
    }
    row -= 15 * 16;
    if (row < 3 * 4) {
        *length = zeros_dc_length[row / 4][row % 4];
        *bits   = zeros_dc_bits[row / 4][row % 4];
        return;
    }
    row -= 3 * 4;
    *length = run_length[row / 15][row % 15];
    *bits   = run_bits[row / 15][row % 15];
}

#define COUNTED(row) do { if (rows) rows[(row)]++; } while (0)

static int token(vidfrm_bits *bits, int total, int ones, int nc)
{
    if (nc < 0) {
        COUNTED(4 * 68 + total * 4 + ones);
        return vidfrm_bits_put(bits, token_dc_bits[total][ones], token_dc_length[total][ones]);
    }
    if (nc >= 8) {
        COUNTED(3 * 68 + total * 4 + ones);
        return vidfrm_bits_put(bits, total ? (uint32_t)((total - 1) * 4 + ones) : 3, 6);
    }
    nc = nc < 2 ? 0 : nc < 4 ? 1 : 2;
    COUNTED(nc * 68 + total * 4 + ones);
    return vidfrm_bits_put(bits, token_bits[nc][total][ones], token_length[nc][total][ones]);
}

/* A level that is not a trailing one: so many noughts and a one, and then
 * a suffix whose length grows with the levels met. */
static int level(vidfrm_bits *bits, int32_t code, int suffix)
{
    int put = VIDFRM_OK;

    if (suffix == 0) {
        if (code < 14) {
            put |= vidfrm_bits_put(bits, 1, (unsigned)code + 1);
        } else if (code < 30) {
            put |= vidfrm_bits_put(bits, 1, 15);
            put |= vidfrm_bits_put(bits, (uint32_t)(code - 14), 4);
        } else {
            if (code - 30 >= 4096)
                return -2;
            put |= vidfrm_bits_put(bits, 1, 16);
            put |= vidfrm_bits_put(bits, (uint32_t)(code - 30), 12);
        }
    } else if (code < (15 << suffix)) {
        put |= vidfrm_bits_put(bits, 1, (unsigned)(code >> suffix) + 1);
        put |= vidfrm_bits_put(bits, (uint32_t)code, (unsigned)suffix);
    } else {
        if (code - (15 << suffix) >= 4096)
            return -2;
        put |= vidfrm_bits_put(bits, 1, 16);
        put |= vidfrm_bits_put(bits, (uint32_t)(code - (15 << suffix)), 12);
    }
    return put == VIDFRM_OK ? 0 : -1;
}

int vidfrm_cavlc_block(vidfrm_bits *bits, const int16_t *levels, int most, int nc)
{
    int32_t value[16];
    int place[16], total = 0, ones = 0, suffix, zeros, left, i, put = VIDFRM_OK;

    for (i = 0; i < most; i++)
        if (levels[i]) {
            value[total] = levels[i];
            place[total] = i;
            total++;
        }
    while (ones < 3 && ones < total && (value[total - 1 - ones] == 1 || value[total - 1 - ones] == -1))
        ones++;
    put |= token(bits, total, ones, nc);
    if (!total)
        return put == VIDFRM_OK ? 0 : -1;
    /* The last levels first. A trailing one is its sign alone. */
    for (i = total - 1; i >= total - ones; i--)
        put |= vidfrm_bits_put(bits, value[i] < 0, 1);
    suffix = total > 10 && ones < 3 ? 1 : 0;
    for (i = total - ones - 1; i >= 0; i--) {
        int32_t size = value[i] < 0 ? -value[i] : value[i];
        int32_t code = value[i] > 0 ? 2 * size - 2 : 2 * size - 1;
        int said;

        /* The first of these cannot be a one where fewer than three ones
         * trail it, so its codes begin from two. */
        if (i == total - ones - 1 && ones < 3)
            code -= 2;
        said = level(bits, code, suffix);
        if (said < 0)
            return said;
        if (suffix == 0)
            suffix = 1;
        if (size > (3 << (suffix - 1)) && suffix < 6)
            suffix++;
    }
    zeros = place[total - 1] + 1 - total;
    if (total < most) {
        if (most == 4) {
            COUNTED(VIDFRM_ROWS_TOKEN + 15 * 16 + (total - 1) * 4 + zeros);
            put |= vidfrm_bits_put(bits, zeros_dc_bits[total - 1][zeros], zeros_dc_length[total - 1][zeros]);
        } else {
            COUNTED(VIDFRM_ROWS_TOKEN + (total - 1) * 16 + zeros);
            put |= vidfrm_bits_put(bits, zeros_bits[total - 1][zeros], zeros_length[total - 1][zeros]);
        }
    }
    for (left = zeros, i = total - 1; i > 0 && left > 0; i--) {
        int run = place[i] - place[i - 1] - 1, table = (left > 7 ? 7 : left) - 1;

        COUNTED(VIDFRM_ROWS_TOKEN + VIDFRM_ROWS_ZEROS + table * 15 + run);
        put |= vidfrm_bits_put(bits, run_bits[table][run], run_length[table][run]);
        left -= run;
    }
    return put == VIDFRM_OK ? total : -1;
}
