#include "kaleid/fixed.h"
#include "kaleid/sine_table.h"
#include "kaleid/power_table.h"

int32_t kaleid_sine_table(unsigned index)
{
    return index <= 1024 ? kaleid_sines[index] : 0;
}

/* A place in a quarter turn, from 0 to 2 to the 30th, both among them. */
static int32_t quarter(uint32_t place)
{
    uint32_t index = place >> 20, part = place & 0xFFFFF;
    int64_t low;

    if (index >= 1024)
        return kaleid_sines[1024];
    low = kaleid_sines[index];
    return (int32_t)(low + (((int64_t)(kaleid_sines[index + 1] - low) * part + 0x80000) >> 20));
}

int32_t kaleid_sin(uint32_t turn)
{
    uint32_t place = turn & 0x3FFFFFFF;
    int32_t size;

    /* The second and the fourth quarters run back down the table. */
    if (turn & 0x40000000)
        place = 0x40000000 - place;
    size = quarter(place);
    return turn & 0x80000000 ? -size : size;
}

uint32_t kaleid_power(uint32_t part)
{
    uint32_t index = part >> 6, between = part & 63;
    uint64_t low;

    if (index >= 1024)
        return kaleid_powers[1024];
    low = kaleid_powers[index];
    return (uint32_t)(low + (((uint64_t)(kaleid_powers[index + 1] - low) * between + 32) >> 6));
}

int32_t kaleid_cos(uint32_t turn)
{
    return kaleid_sin(turn + 0x40000000);
}

static int32_t held(int64_t x)
{
    return x > INT32_MAX ? INT32_MAX : x < INT32_MIN ? INT32_MIN : (int32_t)x;
}

int32_t kaleid_mul(int32_t a, int32_t b)
{
    return held(kaleid_down((int64_t)a * b + 0x8000, 16));
}

int32_t kaleid_by_sine(int32_t a, int32_t sine)
{
    return held(kaleid_down((int64_t)a * sine + 0x20000000, 30));
}

int32_t kaleid_div(int32_t a, int32_t b)
{
    int64_t top = (int64_t)a * 2 * KALEID_ONE, bottom = (int64_t)b * 2;

    if (!b)
        return 0;
    if (bottom < 0) {
        top    = -top;
        bottom = -bottom;
    }
    /* Half up: half the bottom is added before the division rounds down. */
    return held(kaleid_floor(top + bottom / 2, bottom));
}

uint32_t kaleid_root(uint64_t n)
{
    /* For each of 64 to 255: sixteen times the root of one more than it,
     * rounded up. */
    static const uint16_t first[192] = {
        129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144,
        144, 145, 146, 147, 148, 149, 150, 151, 151, 152, 153, 154, 155, 156, 156, 157,
        158, 159, 160, 160, 161, 162, 163, 164, 164, 165, 166, 167, 168, 168, 169, 170,
        171, 171, 172, 173, 174, 174, 175, 176, 176, 177, 178, 179, 179, 180, 181, 182,
        182, 183, 184, 184, 185, 186, 186, 187, 188, 188, 189, 190, 190, 191, 192, 192,
        193, 194, 194, 195, 196, 196, 197, 198, 198, 199, 200, 200, 201, 202, 202, 203,
        204, 204, 205, 205, 206, 207, 207, 208, 208, 209, 210, 210, 211, 212, 212, 213,
        213, 214, 215, 215, 216, 216, 217, 218, 218, 219, 219, 220, 220, 221, 222, 222,
        223, 223, 224, 224, 225, 226, 226, 227, 227, 228, 228, 229, 230, 230, 231, 231,
        232, 232, 233, 233, 234, 235, 235, 236, 236, 237, 237, 238, 238, 239, 239, 240,
        240, 241, 242, 242, 243, 243, 244, 244, 245, 245, 246, 246, 247, 247, 248, 248,
        249, 249, 250, 250, 251, 251, 252, 252, 253, 253, 254, 254, 255, 255, 256, 256
    };
    uint64_t root, next;
    unsigned bits = 0, step;

    if (!n)
        return 0;
    /* How many bits the number has, found by halves, and made even. */
    for (step = 32; step; step >>= 1)
        if (n >> (bits + step))
            bits += step;
    bits = (bits + 2) & ~1u;
    /* A first guess that is not under the root, and within a part in
     * sixty of it where the number has sixteen bits or more: from its
     * top eight bits. Then the mean of the guess and the number over it,
     * for as long as that is less. It falls to the root rounded down and
     * no further, so this is exact. */
    root = bits >= 16 ? (uint64_t)first[(n >> (bits - 8)) - 64] << ((bits - 16) / 2) : 256;
    for (;;) {
        next = (root + n / root) >> 1;
        if (next >= root)
            return (uint32_t)root;
        root = next;
    }
}

uint32_t kaleid_phase(uint32_t frame, uint32_t frames)
{
    if (!frames)
        return 0;
    return (uint32_t)((((uint64_t)(frame % frames)) << 32) / frames);
}
