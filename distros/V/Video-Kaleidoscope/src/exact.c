#include "kaleid/fold.h"
#include "kaleid/ring_tables.h"

#include <string.h>

const kaleid_ring *kaleid_ring_of(unsigned n)
{
    size_t i;

    for (i = 0; i < sizeof kaleid_rings / sizeof kaleid_rings[0]; i++)
        if (kaleid_rings[i].n == n)
            return &kaleid_rings[i];
    return NULL;
}

/* A point times z to the k: each of its whole numbers times the power of z
 * it stands by, k places on, and a power of z is whole numbers times the
 * first powers. */
void kaleid_point_turned(kaleid_point *out, const kaleid_ring *ring, const kaleid_point *p, unsigned k)
{
    kaleid_point made;
    unsigned j, r;

    memset(&made, 0, sizeof made);
    for (j = 0; j < ring->rank; j++) {
        const int8_t *power = ring->powers + ((j + k) % ring->n) * ring->rank;

        if (!p->whole[j])
            continue;
        for (r = 0; r < ring->rank; r++)
            made.whole[r] += p->whole[j] * power[r];
    }
    *out = made;
}

/* The conjugate: z to the j becomes z to the minus j, which is z to the
 * N less j, and that is a sum of the first powers and not one of them. */
void kaleid_point_conjugate(kaleid_point *out, const kaleid_ring *ring, const kaleid_point *p)
{
    kaleid_point made;
    unsigned j, r;

    memset(&made, 0, sizeof made);
    for (j = 0; j < ring->rank; j++) {
        const int8_t *power = ring->powers + ((ring->n - j) % ring->n) * ring->rank;

        for (r = 0; r < ring->rank; r++)
            made.whole[r] += p->whole[j] * power[r];
    }
    *out = made;
}

int kaleid_point_same(const kaleid_ring *ring, const kaleid_point *a, const kaleid_point *b)
{
    return memcmp(a->whole, b->whole, ring->rank * sizeof a->whole[0]) == 0;
}

/* x + y z^(N/4), since z^(N/4) is the square root of -1. Lengths are in
 * units from the middle of the frame, with y upward. */
void kaleid_point_of_pixel(kaleid_point *p, const kaleid_arrangement *a, uint32_t side, uint32_t i, uint32_t j)
{
    kaleid_point_of_place(p, a, side, side, i, j);
}

void kaleid_point_of_place(kaleid_point *p, const kaleid_arrangement *a, uint32_t wide, uint32_t high, uint32_t i, uint32_t j)
{
    const kaleid_ring *ring = a->ring;
    const int8_t *quarter = ring->powers + (ring->n / 4) * ring->rank;
    int32_t x = 60 * (2 * (int32_t)i + 1 - (int32_t)wide), y = 60 * ((int32_t)high - 1 - 2 * (int32_t)j);
    unsigned r;

    memset(p, 0, sizeof *p);
    for (r = 0; r < ring->rank; r++)
        p->whole[r] = y * quarter[r];
    p->whole[0] += x;
}
