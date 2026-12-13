#include "kaleid/light.h"
#include "kaleid/fixed.h"
#include "kaleid/shape.h"

/* A tone changes to the next over this much of how a surface faces the
 * light: it is lit where it faces the light by more than a half, and in
 * shade where it faces away by more than an eighth. All 2.30. */
#define TONE_STEP (KALEID_SINE_ONE / 24)
#define LIT_FROM  (KALEID_SINE_ONE / 4 * 3)
#define SHADE_TO  (-(KALEID_SINE_ONE / 3))

/* Two ways of length one, one into the other: 2.30. */
static int64_t facing(const int32_t a[3], const int32_t b[3])
{
    return kaleid_near((int64_t)a[0] * b[0] + (int64_t)a[1] * b[1] + (int64_t)a[2] * b[2], KALEID_SINE_ONE);
}

/* How far past a step a number is, of 256: nought under the step, all
 * a step's width past it. */
static uint32_t stepped(int64_t value, int64_t from)
{
    int64_t part = (value - from) * 256 / TONE_STEP;

    return part < 0 ? 0 : part > 256 ? 256 : (uint32_t)part;
}

void kaleid_lit(kaleid_weights *w, const kaleid_light *light, const kaleid_solid *solid, const kaleid_met *met,
                uint32_t count, int32_t grain)
{
    kaleid_weights other, ink;
    uint32_t passed, mirrors = met->mirrors;

    kaleid_weights_between(&ink, count, count - 2, count - 2, 0);
    if (met->ended != KALEID_MET_SOLID) {
        /* The far colour: what a ray shows that met nothing. */
        *w = ink;
    } else {
        unsigned colour = solid[met->solid].colour;
        int64_t toward = facing(met->facing, light->from);

        /* The tone: its colour, with light where it faces the light and
         * with ink where it faces away. */
        kaleid_weights_between(w, count, colour, colour, 0);
        kaleid_weights_between(&other, count, colour, count - 1, light->lit);
        kaleid_weights_mix(w, &other, stepped(toward, LIT_FROM), count);
        kaleid_weights_between(&other, count, colour, count - 2, light->shade);
        kaleid_weights_mix(w, &other, 256 - stepped(toward, SHADE_TO), count);
    }
    /* An outline in front of what was met: where the ray passed within
     * the outline's width of a solid, to the softness of one pixel there.
     * An outline is as wide as it is said to be at a distance of one, and
     * wider in the same part further off, so that it is as many pixels
     * wide wherever it is seen. */
    if (met->nearest < KALEID_FAR_OFF) {
        int64_t pixel = kaleid_near(met->nearest_far * grain, KALEID_ONE);
        int64_t past = met->nearest - kaleid_near(met->nearest_far * light->outline, KALEID_ONE);

        if (pixel < 1)
            pixel = 1;
        if (past < pixel) {
            uint32_t cover = kaleid_cover((int32_t)(past < -pixel ? -pixel : past), (int32_t)(pixel > 0x3FFFFFFF ? 0x3FFFFFFF : pixel), 256);

            /* What is behind the outline is as dark as its mirrors make
             * it, and the outline is laid over that. */
            for (passed = 0; passed < mirrors; passed++)
                kaleid_weights_mix(w, &ink, light->dim, count);
            mirrors = 0;
            kaleid_weights_mix(w, &ink, cover, count);
        }
    }
    for (passed = 0; passed < mirrors; passed++)
        kaleid_weights_mix(w, &ink, light->dim, count);
}

int32_t kaleid_eye_grain(const kaleid_eye *eye, uint32_t wide, uint32_t high)
{
    /* A lens of so many sides is so many pixels long, and a pixel at a
     * distance of one is one over that. */
    int64_t side = wide < high ? wide : high;
    int64_t pixels = kaleid_near(side * eye->lens, KALEID_ONE);

    return (int32_t)kaleid_near((int64_t)KALEID_ONE, pixels > 0 ? pixels : 1);
}

int kaleid_space_frame(uint8_t *rgba, const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_eye *eye,
                       const kaleid_light *light, const kaleid_colours *palette, uint32_t depth, uint32_t wide, uint32_t high)
{
    kaleid_sight sight;
    uint32_t i, j;
    int32_t grain;
    int code;

    if (!rgba || !room || !eye || !light || !palette || palette->count < 3 || !wide || !high)
        return KALEID_E_ARGUMENT;
    grain = kaleid_eye_grain(eye, wide, high);
    sight.depth   = depth;
    sight.outline = light->outline;
    sight.grain   = grain;
    for (j = 0; j < high; j++)
        for (i = 0; i < wide; i++) {
            kaleid_weights w;
            kaleid_met met;
            int32_t way[3];

            kaleid_eye_way(way, eye, wide, high, i, j);
            code = kaleid_room_seen(room, solid, solids, eye->at, way, -1, 0, &sight, &met);
            if (code != KALEID_OK)
                return code;
            kaleid_lit(&w, light, solid, &met, palette->count, grain);
            kaleid_weights_pixel(rgba + 4 * ((size_t)j * wide + i), &w, palette);
        }
    return KALEID_OK;
}
