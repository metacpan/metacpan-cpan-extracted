/* amend.h - the metadata of an MP4 that exists, changed with no frame
 * coded again.
 *
 * The file may be anyone's. It is copied whole beside the path it will
 * have, with a new moov, and takes that path's place when it is whole.
 * Every place a track names is moved by as much as the boxes before it
 * grew or shrank. A file in which that cannot be done surely is refused,
 * and nothing is written. */
#ifndef VIDFRM_AMEND_H
#define VIDFRM_AMEND_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/meta.h"

/* Why a file was refused, where the answer is VIDFRM_E_VIDEO. */
#define VIDFRM_AMEND_NOT_MP4    1   /* no moov, a moov that is packed, or boxes at the top that do not fit the file */
#define VIDFRM_AMEND_FRAGMENTS  2   /* a moof at the top, or an mvex in moov */
#define VIDFRM_AMEND_PLACES     3   /* it holds places that are not moved here */
#define VIDFRM_AMEND_FAR        4   /* a place would pass 4 GiB where it is held in 32 bits */
#define VIDFRM_AMEND_NO_VIDEO   5   /* no video track, where something of one was named */
#define VIDFRM_AMEND_LONG       6   /* the new moov would pass 4 GiB */

typedef struct {
    uint32_t reason;    /* 0, or one of the above */
    uint64_t bytes;     /* the length of the new file */
} vidfrm_amended;

/* Everything a list could name is removed before the list is taken. */
#define VIDFRM_AMEND_CLEAR 1u

/* An item sets its name. One of type VIDFRM_TYPE_NONE removes its name.
 * A name that is not given is kept. `to` is where the new file is to be,
 * and NULL for the path itself: with it the file at path is not touched.
 * about may be NULL. why, where it is not NULL, is written at every call:
 * the system's own number when the answer is VIDFRM_E_FILE or
 * VIDFRM_E_WRITE, and 0 otherwise. */
int vidfrm_amend(const char *path, const char *to, const vidfrm_item *items, size_t count,
                 unsigned flags, vidfrm_amended *about, int *why);

#endif
