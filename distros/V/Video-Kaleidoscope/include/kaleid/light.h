/* light.h - the bold look: what a ray met, as a pixel's weights.
 *
 * A solid is drawn in three flat tones by how it faces the light, with an
 * outline of ink, and darker for each mirror the ray passed. A pixel is
 * weights of the colours given, ink and light that sum to 65,536. */
#ifndef KALEID_LIGHT_H
#define KALEID_LIGHT_H

#include "kaleid/kaleid.h"
#include "kaleid/colour.h"
#include "kaleid/room.h"

typedef struct {
    int32_t  from[3];       /* the way to the light, of length one, in the cell */
    uint32_t lit, shade;    /* how much light is in the lit tone and how much ink in the shaded, of 256 */
    int32_t  outline;       /* how wide an outline is at a distance of one, in lengths of the cell */
    uint32_t dim;           /* how much ink each mirror passed adds, of 256 */
} kaleid_light;

/* The weights of what a ray met. count is the colours of the palette,
 * ink and light being its last two. grain is how wide a pixel is at a
 * distance of one, 16.16. */
void kaleid_lit(kaleid_weights *w, const kaleid_light *light, const kaleid_solid *solid, const kaleid_met *met,
                uint32_t count, int32_t grain);
/* A frame of a room: every pixel's ray followed and lit. */
int  kaleid_space_frame(uint8_t *rgba, const kaleid_room *room, const kaleid_solid *solid, unsigned solids, const kaleid_eye *eye,
                        const kaleid_light *light, const kaleid_colours *palette, uint32_t depth, uint32_t wide, uint32_t high);
/* How wide a pixel of a frame is at a distance of one from an eye. */
int32_t kaleid_eye_grain(const kaleid_eye *eye, uint32_t wide, uint32_t high);

#endif
