#include "kaleid/tube.h"
#include "kaleid/fixed.h"
#include "kaleid/random.h"
#include "kaleid/shape.h"
#include "kaleid/scene3.h"

#include <string.h>

#define P(a, b) ((int32_t)((int64_t)(a) * 65536 / (b)))

enum { S_LENGTH, S_SEEN, S_REACH, S_SWAY, S_DIVE, S_COUNT };

const kaleid_range kaleid_ranges_tube[] = {
    { "length", 250,         430 },             /* in hundredths of a length of the cell */
    { "seen",   P(60, 100),  P(95, 100) },      /* how far out the frame's shorter side reaches on the end, from where the eye begins */
    { "reach",  P(15, 100),  P(35, 100) },      /* how far from its middle the eye goes round */
    { "sway",   P(10, 100),  P(30, 100) },      /* how far from straight ahead it looks, on the end of the tube */
    { "dive",   P(30, 100),  P(50, 100) }       /* how far down the tube the eye goes, of the tube's length */
};
const unsigned kaleid_ranges_tube_count = S_COUNT;

/* Half the root of three, in 2.30. */
#define HALF_ROOT_3 INT64_C(929887697)

int kaleid_tube_made(kaleid_tube *tube, const kaleid_arrangement *a, int32_t length)
{
    unsigned walls, corners, c;
    int code;

    if (!tube || !a || length < KALEID_TUBE_LEAST * (KALEID_ONE / 100) || length > KALEID_TUBE_MOST * (KALEID_ONE / 100) + KALEID_ONE / 100)
        return KALEID_E_ARGUMENT;
    memset(tube, 0, sizeof *tube);
    tube->kind   = a->kind;
    tube->length = length;
    /* Each as a room one length of the cell long, of which only the walls
     * that stand upright are kept. */
    switch (a->kind) {
    case KALEID_ROSETTE:
        code  = kaleid_room_rosette(&tube->room, a->copies / 2, 0, KALEID_ONE, KALEID_ONE);
        walls = 2;
        break;
    case KALEID_RECTANGLE:
        code  = kaleid_room_box(&tube->room, KALEID_ONE, a->box_across, KALEID_ONE);
        walls = 4;
        break;
    case KALEID_TRIANGLE_45:
        code  = kaleid_room_made(&tube->room, KALEID_ROOM_PRISM_45, KALEID_ONE, KALEID_ONE);
        walls = 3;
        break;
    case KALEID_TRIANGLE_60:
        code  = kaleid_room_made(&tube->room, KALEID_ROOM_PRISM_60, KALEID_ONE, KALEID_ONE);
        walls = 3;
        break;
    default:
        code  = kaleid_room_made(&tube->room, KALEID_ROOM_PRISM_30, KALEID_ONE, KALEID_ONE);
        walls = 3;
        break;
    }
    if (code != KALEID_OK)
        return code;
    tube->room.mirrors = walls;
    /* The middle of the cell: of the corners of its floor. A rosette's is
     * a quarter of the way to that from its line, so that the middle of
     * the rosette is never far from the middle of the frame. */
    corners = tube->room.corners / 2;
    for (c = 0; c < corners; c++) {
        tube->middle[0] += tube->room.corner[c][0] / (int32_t)corners;
        tube->middle[1] += tube->room.corner[c][1] / (int32_t)corners;
    }
    if (a->kind == KALEID_ROSETTE) {
        tube->middle[0] /= 4;
        tube->middle[1] /= 4;
    }
    return KALEID_OK;
}

void kaleid_tube_chosen(kaleid_tube_choice *choice, const uint8_t *seed, size_t len)
{
    kaleid_stream s;

    memset(choice, 0, sizeof *choice);
    kaleid_stream_begin(&s, "tube", seed, len);
    choice->length     = kaleid_stream_between(&s, kaleid_ranges_tube[S_LENGTH].least, kaleid_ranges_tube[S_LENGTH].most);
    choice->seen       = kaleid_stream_between(&s, kaleid_ranges_tube[S_SEEN].least, kaleid_ranges_tube[S_SEEN].most);
    choice->reach      = kaleid_stream_between(&s, kaleid_ranges_tube[S_REACH].least, kaleid_ranges_tube[S_REACH].most);
    choice->begin      = (uint32_t)kaleid_stream_next(&s);
    choice->sway       = kaleid_stream_between(&s, kaleid_ranges_tube[S_SWAY].least, kaleid_ranges_tube[S_SWAY].most);
    choice->sway_begin = (uint32_t)kaleid_stream_next(&s);
    choice->dive       = kaleid_stream_between(&s, kaleid_ranges_tube[S_DIVE].least, kaleid_ranges_tube[S_DIVE].most);
    choice->dive_begin = (uint32_t)kaleid_stream_next(&s);
}

int32_t kaleid_tube_lens(const kaleid_tube *tube, const kaleid_tube_choice *choice)
{
    int64_t lens = kaleid_near((int64_t)tube->length * 100, 2 * (int64_t)choice->seen);

    return (int32_t)(lens - (lens > KALEID_LENS_MOST) * (lens - KALEID_LENS_MOST));
}

void kaleid_tube_eye(kaleid_eye *eye, const kaleid_tube *tube, const kaleid_tube_choice *choice, uint32_t phase)
{
    int32_t at[3], toward[3], lens, down;
    kaleid_eye lying;
    unsigned k;

    lens = P(choice->lens ? choice->lens : kaleid_tube_lens(tube, choice), 100);
    /* Round a circle about the middle of the cell, and looking at a place
     * on the end of the tube that goes round a circle the other way. */
    at[0]     = tube->middle[0] + kaleid_by_sine(choice->reach, kaleid_sin(choice->begin + phase));
    at[1]     = tube->middle[1] + kaleid_by_sine(choice->reach, kaleid_cos(choice->begin + phase));
    toward[0] = at[0] + kaleid_by_sine(choice->sway, kaleid_sin(choice->sway_begin - phase));
    toward[1] = at[1] + kaleid_by_sine(choice->sway, kaleid_cos(choice->sway_begin - phase));
    /* An eye that looks level along y is turned to look down the tube:
     * what is up for the one is along the tube for the other. */
    /* It goes down the tube and comes back once in the loop: half of how
     * far it goes, less that times a cosine. */
    down  = kaleid_mul(choice->dive, tube->length) / 2;
    at[2] = at[1];
    at[1] = down - kaleid_by_sine(down, kaleid_cos(choice->dive_begin + phase));
    toward[2] = toward[1];
    toward[1] = tube->length;
    (void)kaleid_eye_looking(&lying, at, toward, lens);
    *eye = lying;
    for (k = 1; k < 3; k++) {
        eye->at[k]    = lying.at[3 - k];
        eye->ahead[k] = lying.ahead[3 - k];
        eye->right[k] = lying.right[3 - k];
        eye->up[k]    = lying.up[3 - k];
    }
}

int kaleid_tube_seen(const kaleid_tube *tube, const int32_t at[3], const int32_t way[3], int in, int32_t moved, uint32_t depth,
                     int32_t grain, kaleid_arrived *out)
{
    kaleid_reached reached;
    int64_t x, y, edge;
    uint32_t over;
    int code;

    if (!tube || !out)
        return KALEID_E_ARGUMENT;
    memset(out, 0, sizeof *out);
    out->ended = KALEID_MET_LEFT;
    code = kaleid_room_reached(&tube->room, at, way, in, moved, KALEID_DEPTH_MOST, tube->length, &reached);
    if (code != KALEID_OK)
        return code;
    out->ended = reached.ended;
    out->walls = reached.mirrors;
    if (reached.ended != KALEID_MET_SOLID)
        return KALEID_OK;
    /* Each wall passed takes the same part of the light, until half of
     * it is left after as many walls as depth says, and no more is taken
     * after that. A rosette's ray meets each plane its two mirrors lie in
     * once at most, and its picture darkens over all of them. */
    over = tube->kind == KALEID_ROSETTE ? tube->room.planes : depth + !depth;
    out->dark = 128 * (out->walls < over ? out->walls : over) / over;
    /* Where it arrived, as the flat picture is laid out: along the cell's
     * first wall and across it. The cell of 60 degrees lies the other way
     * up in its room, and the cell of 30 and 60 is turned over about its
     * corner of 30. */
    x = reached.at[0];
    y = reached.at[1];
    switch (tube->kind) {
    case KALEID_TRIANGLE_60:
        out->u = (int32_t)y;
        out->v = (int32_t)x;
        break;
    case KALEID_TRIANGLE_30:
        y -= tube->room.corner[2][1];
        out->u = (int32_t)kaleid_near(x * (KALEID_SINE_ONE / 2) - y * HALF_ROOT_3, KALEID_SINE_ONE);
        out->v = (int32_t)kaleid_near(-x * HALF_ROOT_3 - y * (KALEID_SINE_ONE / 2), KALEID_SINE_ONE);
        break;
    default:
        out->u = (int32_t)x;
        out->v = (int32_t)y;
        break;
    }
    /* A pixel is so wide there. */
    edge = kaleid_near(reached.how_far * grain, KALEID_ONE);
    out->edge = edge < 1 ? 1 : edge > 0x3FFFFFFF ? 0x3FFFFFFF : (int32_t)edge;
    return KALEID_OK;
}
