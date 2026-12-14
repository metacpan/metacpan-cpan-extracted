/* encode.h - frames to H.264, one NAL unit a frame, and a video written
 * to a file as its frames are handed over. */
#ifndef VIDFRM_ENCODE_H
#define VIDFRM_ENCODE_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"
#include "vidfrm/stream.h"
#include "vidfrm/file.h"

typedef struct vidfrm_encoder vidfrm_encoder;

/* For the tests: every macroblock as plain samples, and a stream that says
 * the loop filter is off. A video for a caller is made with neither. */
#define VIDFRM_ENCODE_PLAIN      1u
#define VIDFRM_ENCODE_UNFILTERED 2u

/* All the memory an encoder will use is asked for here. */
int  vidfrm_encoder_make(vidfrm_encoder **out, const vidfrm_how *how, unsigned flags);
/* The same, with the room a coded frame is written into given. A room of
 * 0 is the most a frame can take, which is what vidfrm_encoder_make gives.
 * With less, a frame that does not fit is answered with VIDFRM_E_MEMORY. */
int  vidfrm_encoder_make_in(vidfrm_encoder **out, const vidfrm_how *how, unsigned flags, size_t room);
/* One frame, as pixels of the size shown. The NAL unit is
 * the encoder's own memory and is good until its next frame. */
int  vidfrm_encoder_frame(vidfrm_encoder *e, const uint8_t *rgba, const uint8_t **nal, size_t *len);
/* The last frame as a decoder will give it: at the size it is coded, and
 * copied at the size it is shown into planes of that size. */
const vidfrm_planes *vidfrm_encoder_rebuilt(const vidfrm_encoder *e);
int  vidfrm_encoder_shown(const vidfrm_encoder *e, vidfrm_planes *out);
void vidfrm_encoder_free(vidfrm_encoder *e);

/* An encoder and a file together. */
typedef struct vidfrm_writer vidfrm_writer;

int  vidfrm_writer_begin(vidfrm_writer **out, const char *path, const vidfrm_how *how, unsigned flags, int *why);
/* The same, for a file that holds the metadata of a list of items. */
int  vidfrm_writer_begin_with(vidfrm_writer **out, const char *path, const vidfrm_how *how, unsigned flags,
                              const vidfrm_item *items, size_t count, int *why);
int  vidfrm_writer_frame(vidfrm_writer *writer, const uint8_t *rgba, int *why);
/* The same, with bytes of the caller's own that travel with the frame. No
 * more of them than the file was begun for: data past that is refused,
 * and the file is not made. */
int  vidfrm_writer_frame_with(vidfrm_writer *writer, const uint8_t *rgba, const uint8_t *data, size_t len, int *why);
int  vidfrm_writer_end(vidfrm_writer *writer, vidfrm_written *about, int *why);
void vidfrm_writer_abandon(vidfrm_writer *writer);
const vidfrm_how *vidfrm_writer_how(const vidfrm_writer *writer);
uint32_t vidfrm_writer_frames(const vidfrm_writer *writer);

/* The planes a decoder will give for one frame at these settings. out is
 * made here, at the size shown, and is the caller's to free. */
int  vidfrm_coded(const uint8_t *rgba, const vidfrm_how *how, vidfrm_planes *out);

#endif
