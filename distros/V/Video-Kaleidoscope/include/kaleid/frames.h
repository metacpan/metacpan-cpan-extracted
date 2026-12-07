/* frames.h - the table of Video::Frames, held.
 *
 * Video::Frames is reached through one table of functions that it hands
 * over when this module loads. Until then, and wherever it could not be
 * had, the pointer is at a table of this module's own whose every member
 * refuses, so that nothing ever follows a NULL. */
#ifndef KALEID_FRAMES_H
#define KALEID_FRAMES_H

#include "vidfrm_abi.h"

/* The table in use. Never NULL. */
const vidfrm_abi *kaleid_frames(void);
/* The table of Video::Frames, or NULL for the table of refusals. */
void kaleid_set_frames(const vidfrm_abi *table);
/* Whether a table of Video::Frames has been set. */
int  kaleid_frames_had(void);

#endif
