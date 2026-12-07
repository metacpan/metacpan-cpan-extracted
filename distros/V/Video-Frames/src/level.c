#include "vidfrm/stream.h"

/* The standard's Table A-1, less level 1b, which a stream says with a flag
 * and not with a number: ten times the level, MaxMBPS, MaxFS, MaxBR. A
 * stream of this profile may have 1,200 bits a second for each of MaxBR. */
static const uint32_t levels[VIDFRM_LEVELS][4] = {
    { 10,     1485,     99,     64 },
    { 11,     3000,    396,    192 },
    { 12,     6000,    396,    384 },
    { 13,    11880,    396,    768 },
    { 20,    11880,    396,   2000 },
    { 21,    19800,    792,   4000 },
    { 22,    20250,   1620,   4000 },
    { 30,    40500,   1620,  10000 },
    { 31,   108000,   3600,  14000 },
    { 32,   216000,   5120,  20000 },
    { 40,   245760,   8192,  20000 },
    { 41,   245760,   8192,  50000 },
    { 42,   522240,   8704,  50000 },
    { 50,   589824,  22080, 135000 },
    { 51,   983040,  36864, 240000 },
    { 52,  2073600,  36864, 240000 },
    { 60,  4177920, 139264, 240000 },
    { 61,  8355840, 139264, 480000 },
    { 62, 16711680, 139264, 800000 }
};

void vidfrm_level_row(unsigned row, uint32_t limits[5])
{
    unsigned i;

    for (i = 0; i < 4; i++)
        limits[i] = row < VIDFRM_LEVELS ? levels[row][i] : 0;
    limits[4] = 1200;
}

/* A level holds a frame when it holds its macroblocks, when neither side
 * in macroblocks is more than the square root of eight times MaxFS, when
 * it holds the macroblocks of a second, and the bits of one. Where none
 * does the answer is the highest there is. */
unsigned vidfrm_level(uint32_t across, uint32_t down, uint32_t rate_upper, uint32_t rate_lower, uint64_t bits_a_second)
{
    uint64_t macroblocks = (uint64_t)across * down;
    unsigned row;

    for (row = 0; row < VIDFRM_LEVELS - 1; row++) {
        const uint32_t *level = levels[row];

        if (macroblocks <= level[2]
            && (uint64_t)across * across <= (uint64_t)level[2] * 8
            && (uint64_t)down * down <= (uint64_t)level[2] * 8
            && macroblocks * rate_upper <= (uint64_t)level[1] * rate_lower
            && bits_a_second <= (uint64_t)level[3] * 1200)
            break;
    }
    return levels[row][0];
}
