#include "kaleid/room.h"
#include "kaleid/fixed.h"

#include <string.h>

/* One mirror of a room on the cube's coordinates: across one of them,
 * with its inside toward more of it or toward less. */
static void wall(kaleid_mirror *m, unsigned which, int32_t toward, int32_t at)
{
    memset(m, 0, sizeof *m);
    m->across[which] = toward;
    m->at   = toward * at;
    m->over = 1;
}

/* A mirror across two coordinates at once: where one of them, or less it,
 * and another, or less it, sum to a place. Its image swaps the two. */
static void slant(kaleid_mirror *m, unsigned one, int32_t one_way, unsigned other, int32_t other_way, int32_t at)
{
    memset(m, 0, sizeof *m);
    m->across[one]   = one_way;
    m->across[other] = other_way;
    m->at   = at;
    m->over = 2;
}

/* The floor of a prism with a corner of 60 degrees is held as three
 * numbers that sum to nought, in which each of its mirrors swaps two of
 * them, or takes one from a place and gives a half of it to each of the
 * other two. The fourth number is the height. A place as the solids have
 * it, x, y and z, is
 *     p = x / root 2 + y / root 6,  q = y / root 6 - x / root 2,  r = -p - q
 * and back again x = (p - q) / root 2 and y = (p + q - 2 r) / root 6. */
#define OVER_ROOT_2 INT64_C(759250125)
#define OVER_ROOT_6 INT64_C(438353264)

static void three_of(int32_t out[3], const kaleid_vec *v, unsigned dims)
{
    if (dims == 3) {
        memcpy(out, v->at, 3 * sizeof out[0]);
        return;
    }
    out[0] = (int32_t)kaleid_near(((int64_t)v->at[0] - v->at[1]) * OVER_ROOT_2, KALEID_SINE_ONE);
    out[1] = (int32_t)kaleid_near(((int64_t)v->at[0] + v->at[1] - 2 * (int64_t)v->at[2]) * OVER_ROOT_6, KALEID_SINE_ONE);
    out[2] = v->at[3];
}

static void four_of(kaleid_vec *out, const int32_t v[3])
{
    out->at[0] = (int32_t)kaleid_near(v[0] * OVER_ROOT_2 + v[1] * OVER_ROOT_6, KALEID_SINE_ONE);
    out->at[1] = (int32_t)kaleid_near(v[1] * OVER_ROOT_6 - v[0] * OVER_ROOT_2, KALEID_SINE_ONE);
    out->at[2] = -out->at[0] - out->at[1];
    out->at[3] = v[2];
}

/* A mirror of such a floor: across three numbers that sum to nought. */
static void across(kaleid_mirror *m, int32_t p, int32_t q, int32_t r, int32_t at)
{
    memset(m, 0, sizeof *m);
    m->across[0] = p;
    m->across[1] = q;
    m->across[2] = r;
    m->at   = at;
    m->over = p * p + q * q + r * r;
}

/* Two ways, or two turns, that are the same to within what rounding
 * leaves: 1 where they are, -1 where one is the other turned about, and
 * 0 where they are neither. */
#define CLOSE (1 << 18)

static int alike(const int32_t *a, const int32_t *b, unsigned count)
{
    unsigned k;
    int same = 1, other = 1;

    for (k = 0; k < count; k++) {
        int64_t apart = (int64_t)a[k] - b[k], sum = (int64_t)a[k] + b[k];

        same  &= apart > -CLOSE && apart < CLOSE;
        other &= sum > -CLOSE && sum < CLOSE;
    }
    return same - (other & !same);
}

/* Every image of the cell of a room whose mirrors pass through one point
 * or one line: found by going through each mirror of each image found so
 * far, until none is new. */
static void turning(kaleid_room *room)
{
    int32_t flip[3][3][3], made[3][3], lies[3];
    unsigned g, h, j, n, a, b, c;

    for (j = 0; j < room->mirrors; j++)
        for (a = 0; a < 3; a++)
            for (b = 0; b < 3; b++)
                flip[j][a][b] = (int32_t)((a == b) * (int64_t)KALEID_SINE_ONE - kaleid_near(2 * (int64_t)room->lies[j][a] * room->lies[j][b], KALEID_SINE_ONE));
    for (a = 0; a < 3; a++)
        room->turn[0][a][a] = KALEID_SINE_ONE;
    room->turns = 1;
    for (g = 0; g < room->turns; g++)
        for (j = 0; j < room->mirrors; j++) {
            int sign = 1;

            /* The mirror as it lies where this image of the cell is. */
            for (a = 0; a < 3; a++) {
                int64_t sum = 0;

                for (b = 0; b < 3; b++)
                    sum += (int64_t)room->turn[g][b][a] * room->lies[j][b];
                lies[a] = (int32_t)kaleid_near(sum, KALEID_SINE_ONE);
            }
            for (n = 0; n < room->planes; n++) {
                sign = alike(lies, room->plane[n], 3);
                if (sign)
                    break;
            }
            if (n == room->planes) {
                memcpy(room->plane[n], lies, sizeof lies);
                room->planes += room->planes < KALEID_PLANES_MOST;
                sign = 1;
            }
            /* The image of the cell beyond it. */
            for (a = 0; a < 3; a++)
                for (b = 0; b < 3; b++) {
                    int64_t sum = 0;

                    for (c = 0; c < 3; c++)
                        sum += kaleid_near((int64_t)flip[j][a][c] * room->turn[g][c][b], KALEID_SINE_ONE);
                    made[a][b] = (int32_t)sum;
                }
            for (h = 0; h < room->turns; h++)
                if (alike(&made[0][0], &room->turn[h][0][0], 9) > 0)
                    break;
            if (h == room->turns) {
                memcpy(room->turn[h], made, sizeof made);
                room->turns += room->turns < KALEID_TURNS_MOST;
            }
            room->next[j][g]   = (uint8_t)h;
            room->wall[j][g]   = (uint8_t)n;
            room->toward[j][g] = (int8_t)sign;
        }
}

static void cornered(kaleid_room *room, int32_t x, int32_t y, int32_t z)
{
    room->corner[room->corners][0] = x;
    room->corner[room->corners][1] = y;
    room->corner[room->corners][2] = z;
    room->corners++;
}

const char *kaleid_room_name(int kind)
{
    static const char *const names[KALEID_ROOMS] = {
        "box", "prism 45-45-90", "tetrahedron 1", "tetrahedron 2", "tetrahedron 3", "jewel tetrahedron", "jewel octahedron",
        "prism 60-60-60", "prism 30-60-90", "jewel icosahedron", "rosette", "rosette floor"
    };

    return kind >= 0 && kind < KALEID_ROOMS ? names[kind] : "unknown";
}

int kaleid_room_made(kaleid_room *room, int kind, int32_t length, int32_t high)
{
    int32_t a = length, half = length / 2, set;
    int prism = kind == KALEID_ROOM_PRISM_45 || kind == KALEID_ROOM_PRISM_60 || kind == KALEID_ROOM_PRISM_30;

    if (!room || kind < 0 || kind >= KALEID_ROOM_ROSETTE || length <= 0 || length > KALEID_ROOM_MOST
        || (prism && (high <= 0 || high > KALEID_ROOM_MOST)))
        return KALEID_E_ARGUMENT;
    if (kind == KALEID_ROOM_BOX)
        return kaleid_room_box(room, length, length, length);
    memset(room, 0, sizeof *room);
    room->kind   = kind;
    room->dims   = 3;
    room->wide   = length;
    room->closed = 1;
    switch (kind) {
    case KALEID_ROOM_PRISM_45:
        /* 0 <= y <= x <= a, and from the floor to the ceiling. */
        room->high = high;
        wall(&room->mirror[0], 1, 1, 0);
        slant(&room->mirror[1], 0, 1, 1, -1, 0);
        wall(&room->mirror[2], 0, -1, a);
        wall(&room->mirror[3], 2, 1, 0);
        wall(&room->mirror[4], 2, -1, high);
        room->mirrors = 5;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, a, a, 0);
        cornered(room, 0, 0, high);
        cornered(room, a, 0, high);
        cornered(room, a, a, high);
        break;
    case KALEID_ROOM_TETRAHEDRON_1:
        /* a >= x >= y >= z >= 0. */
        wall(&room->mirror[0], 2, 1, 0);
        slant(&room->mirror[1], 1, 1, 2, -1, 0);
        slant(&room->mirror[2], 0, 1, 1, -1, 0);
        wall(&room->mirror[3], 0, -1, a);
        room->mirrors = 4;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, a, a, 0);
        cornered(room, a, a, a);
        break;
    case KALEID_ROOM_TETRAHEDRON_2:
        /* x >= y >= z >= 0 and x + y <= a. */
        wall(&room->mirror[0], 2, 1, 0);
        slant(&room->mirror[1], 1, 1, 2, -1, 0);
        slant(&room->mirror[2], 0, 1, 1, -1, 0);
        slant(&room->mirror[3], 0, -1, 1, -1, -a);
        room->mirrors = 4;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, half, half, 0);
        cornered(room, half, half, half);
        break;
    case KALEID_ROOM_TETRAHEDRON_3:
        /* x >= y >= |z| and x + y <= a. */
        slant(&room->mirror[0], 1, 1, 2, -1, 0);
        slant(&room->mirror[1], 1, 1, 2, 1, 0);
        slant(&room->mirror[2], 0, 1, 1, -1, 0);
        slant(&room->mirror[3], 0, -1, 1, -1, -a);
        room->mirrors = 4;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, half, half, half);
        cornered(room, half, half, -half);
        break;
    case KALEID_ROOM_JEWEL_4:
        /* x >= y >= |z|, with no far wall: its three edges run from the
         * middle through (1, 0, 0), (1, 1, 1) and (1, 1, -1). */
        slant(&room->mirror[0], 1, 1, 2, -1, 0);
        slant(&room->mirror[1], 1, 1, 2, 1, 0);
        slant(&room->mirror[2], 0, 1, 1, -1, 0);
        room->mirrors = 3;
        room->closed  = 0;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, (int32_t)((int64_t)a * 37837 / 65536), (int32_t)((int64_t)a * 37837 / 65536), (int32_t)((int64_t)a * 37837 / 65536));
        cornered(room, (int32_t)((int64_t)a * 37837 / 65536), (int32_t)((int64_t)a * 37837 / 65536), -(int32_t)((int64_t)a * 37837 / 65536));
        break;
    case KALEID_ROOM_PRISM_60:
        /* p >= q >= r and p - r <= set, which is the triangle with
         * corners at nought, at (0, a) and at (a root 3 / 2, a / 2). */
        set = (int32_t)kaleid_near(a * INT64_C(1315059792), KALEID_SINE_ONE);
        room->dims = 4;
        room->high = high;
        across(&room->mirror[0], 1, -1, 0, 0);
        across(&room->mirror[1], 0, 1, -1, 0);
        across(&room->mirror[2], -1, 0, 1, -set);
        wall(&room->mirror[3], 3, 1, 0);
        wall(&room->mirror[4], 3, -1, high);
        room->mirrors = 5;
        for (half = 0; half < 2; half++) {
            cornered(room, 0, 0, half ? high : 0);
            cornered(room, 0, (int32_t)kaleid_near(2 * set * OVER_ROOT_6, KALEID_SINE_ONE), half ? high : 0);
            cornered(room, (int32_t)kaleid_near(set * OVER_ROOT_2, KALEID_SINE_ONE), (int32_t)kaleid_near(set * OVER_ROOT_6, KALEID_SINE_ONE), half ? high : 0);
        }
        break;
    case KALEID_ROOM_PRISM_30:
        /* q >= r, p >= q and p <= set: a corner of 60 degrees at nought,
         * a square corner where q is r and p is set, and the long side
         * of the two that meet there as long as a. */
        set = (int32_t)kaleid_near(2 * a * OVER_ROOT_2, 3 * (int64_t)KALEID_SINE_ONE);
        room->dims = 4;
        room->high = high;
        across(&room->mirror[0], 0, 1, -1, 0);
        across(&room->mirror[1], 1, -1, 0, 0);
        across(&room->mirror[2], -2, 1, 1, -3 * set);
        wall(&room->mirror[3], 3, 1, 0);
        wall(&room->mirror[4], 3, -1, high);
        room->mirrors = 5;
        for (half = 0; half < 2; half++) {
            cornered(room, 0, 0, half ? high : 0);
            cornered(room, (int32_t)kaleid_near(3 * set * OVER_ROOT_2, 2 * (int64_t)KALEID_SINE_ONE),
                     (int32_t)kaleid_near(3 * set * OVER_ROOT_6, 2 * (int64_t)KALEID_SINE_ONE), half ? high : 0);
            cornered(room, 0, (int32_t)kaleid_near(6 * set * OVER_ROOT_6, KALEID_SINE_ONE), half ? high : 0);
        }
        break;
    case KALEID_ROOM_JEWEL_20:
        /* x >= 0, z >= 0 and y over the golden ratio no less than the
         * golden ratio times x and z: three mirrors at a half, a third
         * and a fifth of half a turn to each other. Its three edges run
         * from the middle through (0, 1, 0), through a corner of an
         * icosahedron and through the middle of one of its faces. */
        room->mirrors = 3;
        room->closed  = 0;
        room->lies[0][0] = KALEID_SINE_ONE;
        room->lies[1][0] = -868675383;
        room->lies[1][1] = 331804471;
        room->lies[1][2] = -536870912;
        room->lies[2][2] = KALEID_SINE_ONE;
        cornered(room, 0, 0, 0);
        cornered(room, 0, a, 0);
        cornered(room, 0, (int32_t)((int64_t)a * 55748 / 65536), (int32_t)((int64_t)a * 34454 / 65536));
        cornered(room, (int32_t)((int64_t)a * 23385 / 65536), (int32_t)((int64_t)a * 61222 / 65536), 0);
        turning(room);
        break;
    default:
        /* x >= y >= z >= 0, with no far wall: its three edges run from
         * the middle through (1, 0, 0), (1, 1, 0) and (1, 1, 1). */
        wall(&room->mirror[0], 2, 1, 0);
        slant(&room->mirror[1], 1, 1, 2, -1, 0);
        slant(&room->mirror[2], 0, 1, 1, -1, 0);
        room->mirrors = 3;
        room->closed  = 0;
        cornered(room, 0, 0, 0);
        cornered(room, a, 0, 0);
        cornered(room, (int32_t)((int64_t)a * 46341 / 65536), (int32_t)((int64_t)a * 46341 / 65536), 0);
        cornered(room, (int32_t)((int64_t)a * 37837 / 65536), (int32_t)((int64_t)a * 37837 / 65536), (int32_t)((int64_t)a * 37837 / 65536));
        break;
    }
    return KALEID_OK;
}

int kaleid_room_rosette(kaleid_room *room, uint32_t copies, int floor, int32_t length, int32_t high)
{
    /* The sine and the cosine of half a turn over n, for n from 2 to 12. */
    static const int32_t part[11][2] = {
        { 1073741824, 0 }, { 929887697, 536870912 }, { 759250125, 759250125 }, { 631129609, 868675383 }, { 536870912, 929887697 },
        { 465879117, 967407956 }, { 410903207, 992008094 }, { 367241333, 1008987269 }, { 331804471, 1021189159 },
        { 302508029, 1030247736 }, { 277904834, 1037154959 }
    };
    int32_t sine, cosine;
    unsigned k;

    if (!room || copies < 2 || copies > 12 || length <= 0 || length > KALEID_ROOM_MOST || high <= 0 || high > KALEID_ROOM_MOST)
        return KALEID_E_ARGUMENT;
    memset(room, 0, sizeof *room);
    sine   = part[copies - 2][0];
    cosine = part[copies - 2][1];
    room->kind    = floor ? KALEID_ROOM_ROSETTE_FLOOR : KALEID_ROOM_ROSETTE;
    room->dims    = 3;
    room->wide    = length;
    room->high    = high;
    room->copies  = copies;
    room->mirrors = floor ? 3 : 2;
    /* y >= 0, and on the near side of the mirror that stands at half a
     * turn over n from it. The floor is where z is nought, and where
     * there is none the cell is as far below that as above. */
    room->lies[0][1] = KALEID_SINE_ONE;
    room->lies[1][0] = sine;
    room->lies[1][1] = -cosine;
    room->lies[2][2] = KALEID_SINE_ONE;
    for (k = 0; k < 2; k++) {
        int32_t z = k ? high / 2 : floor ? 0 : -(high / 2);

        cornered(room, 0, 0, z);
        cornered(room, length, 0, z);
        cornered(room, (int32_t)kaleid_near((int64_t)length * cosine, KALEID_SINE_ONE), (int32_t)kaleid_near((int64_t)length * sine, KALEID_SINE_ONE), z);
    }
    turning(room);
    return KALEID_OK;
}

void kaleid_room_place(int32_t at[3], const kaleid_room *room, const uint32_t share[KALEID_CORNERS_MOST])
{
    int64_t sum[3] = { 0, 0, 0 };
    unsigned c, k;

    for (c = 0; c < room->corners; c++)
        for (k = 0; k < 3; k++)
            sum[k] += (int64_t)room->corner[c][k] * share[c];
    for (k = 0; k < 3; k++)
        at[k] = (int32_t)kaleid_near(sum[k], KALEID_ONE);
}

int kaleid_room_box(kaleid_room *room, int32_t wide, int32_t deep, int32_t high)
{
    int32_t size[3];
    unsigned k;

    if (!room)
        return KALEID_E_ARGUMENT;
    memset(room, 0, sizeof *room);
    size[0] = wide;
    size[1] = deep;
    size[2] = high;
    for (k = 0; k < 3; k++)
        if (size[k] <= 0 || size[k] > KALEID_ROOM_MOST)
            return KALEID_E_ARGUMENT;
    room->kind    = KALEID_ROOM_BOX;
    room->dims    = 3;
    room->mirrors = 6;
    room->wide    = wide;
    room->deep    = deep;
    room->high    = high;
    room->closed  = 1;
    for (k = 0; k < 8; k++)
        cornered(room, k & 1 ? wide : 0, k & 2 ? deep : 0, k & 4 ? high : 0);
    /* For each of the three: the mirror at nought, whose inside is toward
     * more, and the mirror at the size, whose inside is toward less. */
    for (k = 0; k < 3; k++) {
        wall(&room->mirror[2 * k], k, 1, 0);
        wall(&room->mirror[2 * k + 1], k, -1, size[k]);
    }
    return KALEID_OK;
}

int kaleid_room_ray(kaleid_ray *ray, const kaleid_room *room, const int32_t at[3], const int32_t way[3])
{
    int32_t going[3];
    int64_t largest = 0;
    unsigned k;

    if (!ray || !room || !at || !way)
        return KALEID_E_ARGUMENT;
    memset(ray, 0, sizeof *ray);
    for (k = 0; k < 3; k++) {
        if (at[k] <= -KALEID_EYE_MOST || at[k] >= KALEID_EYE_MOST || way[k] <= -KALEID_WAY_MOST || way[k] >= KALEID_WAY_MOST)
            return KALEID_E_ARGUMENT;
        ray->eye.at[k] = at[k];
        ray->way.at[k] = way[k];
        going[k] = way[k];
        if (way[k] > largest || -way[k] > largest)
            largest = way[k] < 0 ? -(int64_t)way[k] : way[k];
    }
    if (!largest)
        return KALEID_E_ARGUMENT;
    if (room->dims == 3)
        return KALEID_OK;
    /* On a floor of 60 degrees a way is made longer or shorter first, so
     * that it loses nothing in being held as other numbers and is still
     * no longer than a way may be. */
    for (; largest < (1 << 24); largest *= 2)
        for (k = 0; k < 3; k++)
            going[k] *= 2;
    for (; largest >= (1 << 25); largest /= 2)
        for (k = 0; k < 3; k++)
            going[k] /= 2;
    four_of(&ray->eye, at);
    four_of(&ray->way, going);
    return KALEID_OK;
}

int kaleid_room_within(const kaleid_room *room, kaleid_ray *ray, uint32_t *images)
{
    uint32_t taken = 0;
    unsigned n = 0;

    if (!room || !ray)
        return KALEID_E_ARGUMENT;
    while (n < room->mirrors) {
        if (kaleid_mirror_side(&room->mirror[n], &ray->eye, room->dims) >= 0) {
            n++;
            continue;
        }
        if (taken == KALEID_IMAGES_MOST)
            return KALEID_E_FOLD;
        kaleid_ray_image(ray, &room->mirror[n], room->dims);
        taken++;
        n = 0;
    }
    if (images)
        *images = taken;
    return KALEID_OK;
}

static void nothing_met(kaleid_met *met)
{
    memset(met, 0, sizeof *met);
    met->ended   = KALEID_MET_LEFT;
    met->solid   = -1;
    met->nearest = met->nearest_far = KALEID_FAR_OFF;
}

#define SEEN_WITHIN (INT64_C(1) << 31)

/* One piece of a ray, from one mirror to the next, as the solids see it:
 * where it begins, its way at length one, how far along the whole ray it
 * begins and ends, and how many mirrors the ray has passed. */
typedef struct {
    int32_t  begins[3], way[3];
    int64_t  so_far, wall_far;
    uint32_t passed;
} piece;

/* The solid met first in a piece of a ray, where one is, and the nearest
 * the ray came to any other before it got there. */
static int piece_seen(const kaleid_solid *solid, unsigned solids, const kaleid_sight *sight, const piece *p, kaleid_met *met)
{
    int64_t far_of[KALEID_SOLIDS_MOST], near_of[KALEID_SOLIDS_MOST], near_far_of[KALEID_SOLIDS_MOST], best = 0;
    int met_of[KALEID_SOLIDS_MOST];
    int32_t pixel, fine, margin;
    int found = -1;
    unsigned k, n;

    /* A pixel is so wide where this piece begins. A solid is met within
     * half of that, and noted for its outline within the outline's width
     * and a pixel more. */
    pixel  = (int32_t)kaleid_near((p->so_far > 0x3FFFFFFF ? 0x3FFFFFFF : p->so_far) * (int64_t)sight->grain, KALEID_ONE);
    fine   = pixel / 2 < 8 ? 8 : pixel / 2;
    margin = (int32_t)kaleid_near((p->so_far > 0x3FFFFFFF ? 0x3FFFFFFF : p->so_far + 4 * KALEID_ONE) * (int64_t)sight->outline, KALEID_ONE) + 2 * pixel + 16;
    for (n = 0; n < solids; n++) {
        /* No further than the nearest solid met so far: what is behind
         * that is not seen, and is not looked for. */
        met_of[n] = kaleid_solid_met(&solid[n], p->begins, p->way, found < 0 ? p->wall_far - p->so_far : best, margin, fine, &far_of[n], &near_of[n], &near_far_of[n]);
        if (met_of[n] && (found < 0 || far_of[n] < best)) {
            found = (int)n;
            best  = far_of[n];
        }
    }
    for (n = 0; n < solids; n++)
        if (!met_of[n] && near_of[n] > 0 && near_of[n] < met->nearest && near_far_of[n] >= 0
            && near_far_of[n] <= (found < 0 ? p->wall_far - p->so_far : best)) {
            met->nearest         = near_of[n];
            met->nearest_far     = p->so_far + near_far_of[n];
            met->nearest_mirrors = p->passed;
        }
    if (found < 0)
        return 0;
    met->ended   = KALEID_MET_SOLID;
    met->solid   = found;
    met->how_far = p->so_far + best;
    met->mirrors = p->passed;
    for (k = 0; k < 3; k++) {
        met->at[k]  = (int32_t)(p->begins[k] + kaleid_near((int64_t)p->way[k] * best, KALEID_SINE_ONE));
        met->way[k] = p->way[k];
    }
    kaleid_solid_faces(met->facing, &solid[found], met->at);
    return 1;
}

/* A ray that met no solid: it passed as many mirrors as it may, or left. */
static int ended(kaleid_met *met, const piece *p, int left)
{
    met->ended   = left ? KALEID_MET_LEFT : KALEID_MET_DEPTH;
    met->how_far = p->wall_far;
    met->mirrors = p->passed;
    return KALEID_OK;
}

/* How far a place is on the side of each plane its way across points to,
 * each 2 to the 30th times the length. */
static void sided(int64_t side[], const kaleid_room *room, const int32_t at[3])
{
    unsigned n, k;

    for (n = 0; n < room->planes; n++)
        for (side[n] = 0, k = 0; k < 3; k++)
            side[n] += (int64_t)room->plane[n][k] * at[k];
}

/* The image of the cell a place is in. From any image: through the lowest
 * mirror of it that the place is outside of, until it is outside none. A
 * place on a plane is on the side the plane's way across points to, in
 * whichever image it is asked of, so a place and its image in a mirror
 * are in the same one. A place that rounding puts on no side of several
 * planes at once may be in none, and the search ends after as many
 * images as there are. */
static unsigned cell_of(const kaleid_room *room, unsigned g, const int64_t side[], uint32_t *images)
{
    uint32_t taken = 0;
    unsigned j = 0;

    while (j < room->mirrors && taken < room->turns) {
        if ((room->toward[j][g] > 0) == (side[room->wall[j][g]] >= 0)) {
            j++;
            continue;
        }
        g = room->next[j][g];
        taken++;
        j = 0;
    }
    *images = taken;
    return g;
}

/* How a ray begins in a room kept as the images of its cell: its eye and
 * its way at length one, the image of the cell it is in, and how far
 * along it crosses each plane, or less than nought where it never does.
 * A plane it would cross 32,768 lengths away or more it never does:
 * nothing is seen from there. */
static int turned_begun(const kaleid_room *room, const kaleid_ray *ray, int64_t long_way, int in, int32_t moved,
                        int32_t eye[3], int32_t way[3], int64_t cross[], unsigned *cell)
{
    int64_t side[KALEID_PLANES_MOST + 1];
    uint32_t images = 0;
    unsigned g, n, k;

    for (k = 0; k < 3; k++) {
        eye[k] = ray->eye.at[k];
        way[k] = (int32_t)kaleid_near((int64_t)ray->way.at[k] * KALEID_SINE_ONE, long_way);
    }
    sided(side, room, eye);
    g = cell_of(room, 0, side, &images);
    if (in >= 0 && !moved) {
        /* Its image in a mirror: the same ray, from the image of the
         * cell beyond that mirror. */
        g = cell_of(room, room->next[in][g], side, &images);
    } else if (in >= 0) {
        /* Its image in a mirror that is not where the room has it: twice
         * as far on as the mirror was moved. */
        n = room->wall[in][g];
        for (k = 0; k < 3; k++) {
            int64_t on = eye[k] - kaleid_near(2 * (int64_t)moved * room->toward[in][g] * room->plane[n][k], KALEID_SINE_ONE);

            if (on <= -KALEID_EYE_MOST || on >= KALEID_EYE_MOST)
                return KALEID_E_FOLD;
            eye[k] = (int32_t)on;
        }
        sided(side, room, eye);
        g = cell_of(room, 0, side, &images);
    }
    for (n = 0; n < room->planes; n++) {
        int64_t out = 0, off = side[n] >= 0 ? side[n] : -side[n];

        for (k = 0; k < 3; k++)
            out += (int64_t)room->plane[n][k] * way[k];
        out = kaleid_near(side[n] >= 0 ? -out : out, KALEID_SINE_ONE);
        cross[n] = out > 0 && off / out < SEEN_WITHIN ? off / out : -1;
    }
    *cell = g;
    return KALEID_OK;
}

/* A ray followed through a room kept as the images of its cell. The ray
 * is never moved. It crosses each plane once at most, and where: so in
 * the image of the cell it is in, the mirror it meets next is the one of
 * that image's whose plane it crosses soonest, and beyond is the image
 * the table gives. In each it is seen by the solids as the image's turn
 * makes it. */
static int turned_followed(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_ray *ray, int64_t long_way,
                           int in, int32_t moved, const kaleid_sight *sight, kaleid_met *met)
{
    int64_t cross[KALEID_PLANES_MOST + 1];
    int32_t eye[3], way[3];
    uint32_t crossed = 0;
    unsigned g, j, n, k, i;
    piece p;
    int code;

    code = turned_begun(room, ray, long_way, in, moved, eye, way, cross, &g);
    if (code != KALEID_OK)
        return code;
    memset(&p, 0, sizeof p);
    for (;; p.passed++) {
        int first = -1;

        for (j = 0; j < room->mirrors; j++) {
            n = room->wall[j][g];
            if (!(crossed >> n & 1) && cross[n] >= 0 && (first < 0 || cross[n] < cross[room->wall[first][g]]))
                first = (int)j;
        }
        p.wall_far = first < 0 ? KALEID_FAR_OFF : cross[room->wall[first][g]];
        for (k = 0; k < 3; k++) {
            int64_t from = 0, going = 0;

            for (i = 0; i < 3; i++) {
                from  += (int64_t)room->turn[g][k][i] * eye[i];
                going += kaleid_near((int64_t)room->turn[g][k][i] * way[i], KALEID_SINE_ONE);
            }
            p.way[k]    = (int32_t)going;
            p.begins[k] = (int32_t)(kaleid_near(from, KALEID_SINE_ONE) + kaleid_near(going * p.so_far, KALEID_SINE_ONE));
        }
        if (piece_seen(solid, solids, sight, &p, met))
            return KALEID_OK;
        /* It crosses each plane once at most, so it is followed until it
         * leaves, however many that is. */
        if (first < 0)
            return ended(met, &p, 1);
        crossed |= 1u << room->wall[first][g];
        g = room->next[first][g];
        p.so_far = p.wall_far;
    }
}

static int followed(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_ray *from, int in, int32_t moved,
                    const kaleid_sight *sight, kaleid_met *met)
{
    uint32_t depth = sight ? sight->depth : 0;
    kaleid_ray ray;
    int64_t long_way;
    unsigned k;
    piece p;

    /* Until it is said otherwise, it met nothing and left. */
    if (met)
        nothing_met(met);
    if (!room || !from || !met || !sight || (solids && !solid) || solids > KALEID_SOLIDS_MOST || depth > KALEID_DEPTH_MOST)
        return KALEID_E_ARGUMENT;
    ray = *from;
    long_way = kaleid_way_long(&ray.way, room->dims);
    if (!long_way)
        return KALEID_E_ARGUMENT;
    if (room->turns)
        return turned_followed(room, solid, solids, &ray, long_way, in, moved, sight, met);
    if (in >= 0) {
        kaleid_mirror mirror = room->mirror[in];

        mirror.at = (int32_t)((uint32_t)mirror.at + (uint32_t)moved);
        kaleid_ray_image(&ray, &mirror, room->dims);
    }
    if (kaleid_room_within(room, &ray, NULL) != KALEID_OK)
        return KALEID_E_FOLD;
    memset(&p, 0, sizeof p);
    for (;; p.passed++) {
        int64_t upper = 0, lower = 0;
        int32_t eye[3], going[3];
        int first = kaleid_first_of(&ray, room->mirror, room->mirrors, room->dims, &upper, &lower);

        /* How far along the ray the mirror is: its fraction of the way,
         * times how long the way is. A mirror 32,768 lengths away or more
         * is never met: nothing is seen from there, and only a ray in a
         * room that does not close goes so far. */
        if (first >= 0 && upper * long_way / lower >= SEEN_WITHIN)
            first = -1;
        p.wall_far = first < 0 ? KALEID_FAR_OFF : upper * long_way / lower;
        /* The ray as the solids see it: its way at length one, and where
         * this piece of it begins, which is as far along it from its eye
         * as the mirror it last passed. The eye itself may be many rooms
         * behind that mirror. A way's image has the same numbers in
         * another order or with other signs, and so has its way at length
         * one. */
        three_of(eye, &ray.eye, room->dims);
        three_of(going, &ray.way, room->dims);
        for (k = 0; k < 3; k++) {
            p.way[k]    = (int32_t)kaleid_near((int64_t)going[k] * KALEID_SINE_ONE, long_way);
            p.begins[k] = (int32_t)(eye[k] + kaleid_near((int64_t)p.way[k] * p.so_far, KALEID_SINE_ONE));
        }
        if (piece_seen(solid, solids, sight, &p, met))
            return KALEID_OK;
        /* In a room that does not close a ray meets each plane its
         * mirrors lie in once at most, and is followed until it leaves,
         * however many that is. */
        if (first < 0 || (room->closed && p.passed == depth))
            return ended(met, &p, first < 0);
        kaleid_ray_image(&ray, &room->mirror[first], room->dims);
        p.so_far = p.wall_far;
    }
}

int kaleid_ray_followed(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_ray *from,
                        const kaleid_sight *sight, kaleid_met *met)
{
    return followed(room, solid, solids, from, -1, 0, sight, met);
}

int kaleid_room_seen(const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const int32_t at[3], const int32_t way[3],
                     int in, int32_t moved, const kaleid_sight *sight, kaleid_met *met)
{
    kaleid_ray ray;
    int code = kaleid_room_ray(&ray, room, at, way);

    if (code != KALEID_OK) {
        /* What is no ray is followed nowhere. */
        nothing_met(met);
        return code;
    }
    return followed(room, solid, solids, &ray, in, moved, sight, met);
}

int kaleid_room_reached(const kaleid_room *room, const int32_t at[3], const int32_t way[3], int in, int32_t moved, uint32_t depth,
                        int32_t high, kaleid_reached *out)
{
    kaleid_ray ray;
    int64_t long_way, end, rises, from;
    int32_t eye[3], going[3];
    unsigned k, i, top;
    int code;

    if (!out)
        return KALEID_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    out->ended = KALEID_MET_LEFT;
    code = kaleid_room_ray(&ray, room, at, way);
    if (code != KALEID_OK)
        return code;
    /* No wall changes how high a ray is or how fast it rises, so how far
     * along it the end is can be said before it is followed. */
    top      = room->dims - 1;
    long_way = kaleid_way_long(&ray.way, room->dims);
    rises    = ray.way.at[top];
    from     = (int64_t)high - ray.eye.at[top];
    if (rises <= 0 || from * long_way / rises >= SEEN_WITHIN)
        return KALEID_OK;
    end = from < 0 ? 0 : from * long_way / rises;
    out->how_far = end;
    if (room->turns) {
        int64_t cross[KALEID_PLANES_MOST + 1];
        uint32_t crossed = 0;
        unsigned g, j, n;

        code = turned_begun(room, &ray, long_way, in, moved, eye, going, cross, &g);
        if (code != KALEID_OK)
            return code;
        for (;; out->mirrors++) {
            int first = -1;

            for (j = 0; j < room->mirrors; j++) {
                n = room->wall[j][g];
                if (!(crossed >> n & 1) && cross[n] >= 0 && cross[n] < end && (first < 0 || cross[n] < cross[room->wall[first][g]]))
                    first = (int)j;
            }
            if (first < 0)
                break;
            if (out->mirrors == depth) {
                out->ended = KALEID_MET_DEPTH;
                return KALEID_OK;
            }
            crossed |= 1u << room->wall[first][g];
            g = room->next[first][g];
        }
        /* Where it is then, as the image of the cell it is in sees it. */
        for (k = 0; k < 3; k++) {
            int64_t place = 0, along = 0;

            for (i = 0; i < 3; i++) {
                place += (int64_t)room->turn[g][k][i] * eye[i];
                along += kaleid_near((int64_t)room->turn[g][k][i] * going[i], KALEID_SINE_ONE);
            }
            out->at[k] = (int32_t)(kaleid_near(place, KALEID_SINE_ONE) + kaleid_near(along * end, KALEID_SINE_ONE));
        }
        out->ended = KALEID_MET_SOLID;
        return KALEID_OK;
    }
    if (in >= 0) {
        kaleid_mirror mirror = room->mirror[in];

        mirror.at = (int32_t)((uint32_t)mirror.at + (uint32_t)moved);
        kaleid_ray_image(&ray, &mirror, room->dims);
    }
    if (kaleid_room_within(room, &ray, NULL) != KALEID_OK)
        return KALEID_E_FOLD;
    for (;; out->mirrors++) {
        int64_t upper = 0, lower = 0;
        int first = kaleid_first_of(&ray, room->mirror, room->mirrors, room->dims, &upper, &lower);

        if (first < 0 || upper * long_way / lower >= end)
            break;
        if (out->mirrors == depth) {
            out->ended = KALEID_MET_DEPTH;
            return KALEID_OK;
        }
        kaleid_ray_image(&ray, &room->mirror[first], room->dims);
    }
    three_of(eye, &ray.eye, room->dims);
    three_of(going, &ray.way, room->dims);
    for (k = 0; k < 3; k++) {
        int64_t one = kaleid_near((int64_t)going[k] * KALEID_SINE_ONE, long_way);

        out->at[k] = (int32_t)(eye[k] + kaleid_near(one * end, KALEID_SINE_ONE));
    }
    out->ended = KALEID_MET_SOLID;
    return KALEID_OK;
}

void kaleid_room_three(int32_t out[3], const kaleid_vec *v, const kaleid_room *room)
{
    three_of(out, v, room->dims);
}

int kaleid_room_brought(const kaleid_room *room, const int32_t at[3], int32_t in[3], uint32_t *images)
{
    static const int32_t way[3] = { 1, 0, 0 };
    int64_t side[KALEID_PLANES_MOST + 1];
    kaleid_ray ray;
    unsigned g, k, i;
    int code;

    if (!in || !images)
        return KALEID_E_ARGUMENT;
    code = kaleid_room_ray(&ray, room, at, way);
    if (code == KALEID_OK && !room->turns)
        code = kaleid_room_within(room, &ray, images);
    if (code != KALEID_OK)
        return code;
    three_of(in, &ray.eye, room->dims);
    if (!room->turns)
        return KALEID_OK;
    sided(side, room, at);
    g = cell_of(room, 0, side, images);
    for (k = 0; k < 3; k++) {
        int64_t from = 0;

        for (i = 0; i < 3; i++)
            from += (int64_t)room->turn[g][k][i] * at[i];
        in[k] = (int32_t)kaleid_near(from, KALEID_SINE_ONE);
    }
    return KALEID_OK;
}
