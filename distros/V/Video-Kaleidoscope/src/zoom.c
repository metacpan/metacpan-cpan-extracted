#include "kaleid/zoom.h"
#include "kaleid/fixed.h"
#include "kaleid/space.h"

#include <string.h>

int kaleid_zoom_at(kaleid_zoomed *z, uint32_t wide, uint32_t high, unsigned bits, uint32_t part)
{
    uint64_t corner, grown;
    uint32_t side, whole;
    unsigned k;

    if (!z || !wide || !high || wide > 4096 || high > 4096 || bits < 1 || bits > 3 || part > 65535)
        return KALEID_E_ARGUMENT;
    memset(z, 0, sizeof *z);
    /* A ring leaves the frame when its edge is at the frame's corner. So
     * far through a realm's time, the first ring's edge is that far out
     * times the ratio to the power of how far through it is. */
    corner = kaleid_root((uint64_t)wide * wide + (uint64_t)high * high);
    whole  = bits * part;
    grown  = (corner * kaleid_power(whole & 0xFFFF)) >> 14 << (whole >> 16);
    side   = wide < high ? wide : high;
    z->line = (int64_t)(side / 120 < 2 ? 2 : side / 120) * 65536;
    for (k = 0; k < KALEID_RINGS_MOST; k++) {
        z->out[k]    = (int64_t)(grown >> (bits * k));
        z->within[k] = k ? ((uint64_t)z->out[k] * (uint64_t)z->out[k]) >> 32 : UINT64_MAX;
        /* A pixel is two half pixels, and the edge of the ring is as far
         * out in its realm as a realm reaches. */
        z->edge[k]   = (int32_t)kaleid_near((int64_t)KALEID_REALM_REACH * 131072, z->out[k] + !z->out[k]);
        /* A ring no wider than three half pixels is not told from what
         * is inside it. */
        if (z->out[k] > 3 * 65536)
            z->rings = k + 1;
    }
    return KALEID_OK;
}

unsigned kaleid_zoom_ring(const kaleid_zoomed *z, int32_t across, int32_t up, int32_t *x, int32_t *y, uint32_t *inked)
{
    uint64_t far2 = (uint64_t)((int64_t)across * across) + (uint64_t)((int64_t)up * up);
    int64_t far = (int64_t)kaleid_root(far2 << 32), from = INT64_MAX, soft = 65536;
    unsigned k = 0;

    while (k + 1 < z->rings && far2 <= z->within[k + 1])
        k++;
    *x = (int32_t)kaleid_near((int64_t)across * KALEID_REALM_REACH * 65536, z->out[k]);
    *y = (int32_t)kaleid_near((int64_t)up * KALEID_REALM_REACH * 65536, z->out[k]);
    /* How far it is from the nearer of the two edges of its ring. The
     * first ring has no outer edge in the frame, and the last none
     * within. */
    if (k)
        from = z->out[k] - far;
    if (k + 1 < z->rings && far - z->out[k + 1] < from)
        from = far - z->out[k + 1];
    /* The line is ink to within half a pixel of its edge, and none of it
     * half a pixel past. */
    *inked = from >= z->line + soft ? 0 : from <= z->line - soft ? 256 : (uint32_t)((z->line + soft - from) * 256 / (2 * soft));
    return k;
}
