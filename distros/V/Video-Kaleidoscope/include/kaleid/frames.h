/* frames.h - the table of Video::Frames, held.
 *
 * Video::Frames is reached through one table of functions that it hands
 * over when this module loads. Until then, and wherever it could not be
 * had, the pointer is at a table of this module's own whose every member
 * refuses, so that nothing ever follows a NULL. */
#ifndef KALEID_FRAMES_H
#define KALEID_FRAMES_H

#include "vidfrm_abi.h"
#include "kaleid/kaleidoscope.h"

/* The table in use. Never NULL. */
const vidfrm_abi *kaleid_frames(void);
/* The table of Video::Frames, or NULL for the table of refusals. */
void kaleid_set_frames(const vidfrm_abi *table);
/* Whether a table of Video::Frames has been set. */
int  kaleid_frames_had(void);

/* The MP4 written with what it says of itself: a list of items as
 * vidfrm_abi.h has them, which the table is handed when the file is begun
 * and has no use for afterwards. With no items it is kaleid_write, to the
 * same bytes. A table that came before lists of items refuses one, with
 * KALEID_E_FRAMES and its answer kept as a wrong argument. */
int  kaleid_write_with(kaleid *k, const char *path, const vidfrm_abi_item *items, size_t count, kaleid_each each, void *with,
                       kaleid_written *about, int *why);

#endif
