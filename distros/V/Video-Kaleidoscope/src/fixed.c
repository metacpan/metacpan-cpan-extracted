#include "kaleid/fixed.h"
#include "kaleid/sine_table.h"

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
    uint64_t root = 0, bit = UINT64_C(1) << 62;

    while (bit > n)
        bit >>= 2;
    while (bit) {
        if (n >= root + bit) {
            n -= root + bit;
            root = (root >> 1) + bit;
        } else {
            root >>= 1;
        }
        bit >>= 2;
    }
    return (uint32_t)root;
}

uint32_t kaleid_phase(uint32_t frame, uint32_t frames)
{
    if (!frames)
        return 0;
    return (uint32_t)((((uint64_t)(frame % frames)) << 32) / frames);
}
