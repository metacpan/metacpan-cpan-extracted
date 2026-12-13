#include "kaleid/space.h"
#include "kaleid/fixed.h"

#include <string.h>

int64_t kaleid_mirror_side(const kaleid_mirror *m, const kaleid_vec *v, unsigned dims)
{
    int64_t side = -(int64_t)m->at;
    unsigned k;

    for (k = 0; k < dims; k++)
        side += (int64_t)m->across[k] * v->at[k];
    return side;
}

/* The image of a place or of a way: it is moved back along across by
 * twice how far it is past the plane. Twice that over across . across is
 * a whole number for every mirror a room has, which the tests hold. */
static void image(kaleid_vec *v, const kaleid_mirror *m, unsigned dims, int32_t at)
{
    int64_t past = -(int64_t)at, twice;
    unsigned k;

    for (k = 0; k < dims; k++)
        past += (int64_t)m->across[k] * v->at[k];
    twice = kaleid_floor(2 * past, m->over);
    for (k = 0; k < dims; k++)
        v->at[k] = (int32_t)(v->at[k] - twice * m->across[k]);
}

void kaleid_ray_image(kaleid_ray *ray, const kaleid_mirror *m, unsigned dims)
{
    image(&ray->eye, m, dims, m->at);
    image(&ray->way, m, dims, 0);
}

int kaleid_ray_meets(const kaleid_ray *ray, const kaleid_mirror *m, unsigned dims, int64_t *upper, int64_t *lower)
{
    int64_t out = 0;
    unsigned k;

    for (k = 0; k < dims; k++)
        out -= (int64_t)m->across[k] * ray->way.at[k];
    if (out <= 0)
        return 0;
    *upper = kaleid_mirror_side(m, &ray->eye, dims);
    *lower = out;
    return 1;
}

int kaleid_first_of(const kaleid_ray *ray, const kaleid_mirror *mirrors, unsigned count, unsigned dims, int64_t *upper, int64_t *lower)
{
    int64_t best_upper = 0, best_lower = 0, this_upper, this_lower;
    int first = -1;
    unsigned n;

    for (n = 0; n < count; n++) {
        if (!kaleid_ray_meets(ray, &mirrors[n], dims, &this_upper, &this_lower))
            continue;
        /* Sooner where its fraction is the less: a / b under c / d is
         * a d under c b, both lowers being over nought. */
        if (first < 0 || this_upper * best_lower < best_upper * this_lower) {
            first      = (int)n;
            best_upper = this_upper;
            best_lower = this_lower;
        }
    }
    *upper = best_upper;
    *lower = best_lower;
    return first;
}

uint32_t kaleid_way_long(const kaleid_vec *way, unsigned dims)
{
    uint64_t sum = 0;
    unsigned k;

    for (k = 0; k < dims; k++)
        sum += (uint64_t)((int64_t)way->at[k] * way->at[k]);
    return kaleid_root(sum);
}

/* A way of three numbers brought to length one in 2.30. Nought where it
 * has no length. */
static int unit(int32_t out[3], const int64_t v[3])
{
    uint64_t sum = (uint64_t)(v[0] * v[0]) + (uint64_t)(v[1] * v[1]) + (uint64_t)(v[2] * v[2]);
    int64_t far = (int64_t)kaleid_root(sum);
    int k;

    if (!far)
        return 0;
    for (k = 0; k < 3; k++)
        out[k] = (int32_t)kaleid_near(v[k] * KALEID_SINE_ONE, far);
    return 1;
}

int kaleid_eye_looking(kaleid_eye *eye, const int32_t at[3], const int32_t toward[3], int32_t lens)
{
    int64_t ahead[3], right[3], up[3];
    int k;

    if (!eye || !at || !toward || lens <= 0)
        return KALEID_E_ARGUMENT;
    memset(eye, 0, sizeof *eye);
    for (k = 0; k < 3; k++) {
        eye->at[k] = at[k];
        ahead[k]   = (int64_t)toward[k] - at[k];
    }
    eye->lens = lens;
    if (!unit(eye->ahead, ahead))
        return KALEID_E_ARGUMENT;
    /* To the right is ahead crossed with straight up, and up is right
     * crossed with ahead, each product of two brought back to 2.30. */
    right[0] = eye->ahead[1];
    right[1] = -(int64_t)eye->ahead[0];
    right[2] = 0;
    if (!unit(eye->right, right))
        return KALEID_E_ARGUMENT;
    up[0] = kaleid_near((int64_t)eye->right[1] * eye->ahead[2] - (int64_t)eye->right[2] * eye->ahead[1], KALEID_SINE_ONE);
    up[1] = kaleid_near((int64_t)eye->right[2] * eye->ahead[0] - (int64_t)eye->right[0] * eye->ahead[2], KALEID_SINE_ONE);
    up[2] = kaleid_near((int64_t)eye->right[0] * eye->ahead[1] - (int64_t)eye->right[1] * eye->ahead[0], KALEID_SINE_ONE);
    (void)unit(eye->up, up);
    return KALEID_OK;
}

void kaleid_eye_way(int32_t way[3], const kaleid_eye *eye, uint32_t wide, uint32_t high, uint32_t i, uint32_t j)
{
    /* In half pixels: so far ahead as twice the lens times the frame's
     * shorter side, and across and up by the pixel's place from the
     * middle of the frame. Brought down by 19 bits, which leaves a way no
     * longer than a way may be for a lens of up to four sides. */
    int64_t side = wide < high ? wide : high;
    int64_t ahead = kaleid_near(2 * side * eye->lens, KALEID_ONE);
    int64_t across = 2 * (int64_t)i + 1 - (int64_t)wide, climbs = (int64_t)high - 1 - 2 * (int64_t)j;
    int k;

    for (k = 0; k < 3; k++)
        way[k] = (int32_t)kaleid_near(eye->ahead[k] * ahead + eye->right[k] * across + eye->up[k] * climbs, 1 << 19);
}
