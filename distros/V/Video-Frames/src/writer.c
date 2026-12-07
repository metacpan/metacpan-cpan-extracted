#include "vidfrm/encode.h"

#include <string.h>

struct vidfrm_writer {
    vidfrm_encoder *encoder;
    vidfrm_file *file;
    vidfrm_how how;
    int spent;
};

int vidfrm_writer_begin(vidfrm_writer **out, const char *path, const vidfrm_how *given, unsigned flags, int *why)
{
    vidfrm_writer *writer;
    int code;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (!out || !path || !given)
        return VIDFRM_E_ARGUMENT;
    writer = vidfrm_take(sizeof *writer);
    if (!writer)
        return VIDFRM_E_MEMORY;
    memset(writer, 0, sizeof *writer);
    writer->how = *given;
    code = vidfrm_how_settled(&writer->how);
    if (code == VIDFRM_OK)
        code = vidfrm_encoder_make(&writer->encoder, &writer->how, flags);
    /* The file last: where memory runs out nothing has been written. */
    if (code == VIDFRM_OK)
        code = vidfrm_file_begin(&writer->file, path, &writer->how, why);
    if (code != VIDFRM_OK) {
        vidfrm_encoder_free(writer->encoder);
        vidfrm_give(writer);
        return code;
    }
    *out = writer;
    return VIDFRM_OK;
}

/* A coded frame handed to the file. A writer the file has refused is
 * good for nothing but being abandoned. */
static int written(vidfrm_writer *writer, const uint8_t *nal, size_t len, int *why)
{
    int code = vidfrm_file_frame(writer->file, nal, len, why);

    if (code != VIDFRM_OK)
        writer->spent = 1;
    return code;
}

int vidfrm_writer_frame(vidfrm_writer *writer, const uint8_t *rgba, int *why)
{
    const uint8_t *nal = NULL;
    size_t len = 0;

    if (why)
        *why = 0;
    if (!writer || !rgba || writer->spent)
        return VIDFRM_E_ARGUMENT;
    /* A frame past the count is refused before it is coded. */
    if (vidfrm_file_frames(writer->file) >= writer->how.frames)
        return written(writer, (const uint8_t *)"", 1, why);
    /* The encoder refuses nothing that a writer hands it: its frame is of
     * its own size and its room is the most a frame takes. */
    (void)vidfrm_encoder_frame(writer->encoder, rgba, &nal, &len);
    return written(writer, nal, len, why);
}

int vidfrm_writer_end(vidfrm_writer *writer, vidfrm_written *about, int *why)
{
    int code;

    if (why)
        *why = 0;
    if (about)
        memset(about, 0, sizeof *about);
    if (!writer)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_file_end(writer->file, about, why);
    vidfrm_encoder_free(writer->encoder);
    vidfrm_give(writer);
    return code;
}

void vidfrm_writer_abandon(vidfrm_writer *writer)
{
    if (!writer)
        return;
    vidfrm_file_abandon(writer->file);
    vidfrm_encoder_free(writer->encoder);
    vidfrm_give(writer);
}

const vidfrm_how *vidfrm_writer_how(const vidfrm_writer *writer)
{
    return writer ? &writer->how : NULL;
}

uint32_t vidfrm_writer_frames(const vidfrm_writer *writer)
{
    return writer ? vidfrm_file_frames(writer->file) : 0;
}

