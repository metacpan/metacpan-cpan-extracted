#include "vidfrm/encode.h"

#include <string.h>

struct vidfrm_writer {
    vidfrm_encoder *encoder;
    vidfrm_file *file;
    vidfrm_how how;
    uint8_t *data_room;     /* for the unit of a frame's data, where frames take any */
    int spent;
};

int vidfrm_writer_begin(vidfrm_writer **out, const char *path, const vidfrm_how *given, unsigned flags, int *why)
{
    return vidfrm_writer_begin_with(out, path, given, flags, NULL, 0, why);
}

int vidfrm_writer_begin_with(vidfrm_writer **out, const char *path, const vidfrm_how *given, unsigned flags,
                             const vidfrm_item *items, size_t count, int *why)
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
    if (code == VIDFRM_OK && writer->how.frame_data && !(writer->data_room = vidfrm_take(vidfrm_sei_room(writer->how.frame_data))))
        code = VIDFRM_E_MEMORY;
    /* The file last: where memory runs out nothing has been written. */
    if (code == VIDFRM_OK)
        code = vidfrm_file_begin_with(&writer->file, path, &writer->how, items, count, why);
    if (code != VIDFRM_OK) {
        vidfrm_encoder_free(writer->encoder);
        vidfrm_give(writer->data_room);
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
    return vidfrm_writer_frame_with(writer, rgba, NULL, 0, why);
}

int vidfrm_writer_frame_with(vidfrm_writer *writer, const uint8_t *rgba, const uint8_t *data, size_t data_len, int *why)
{
    const uint8_t *nal = NULL;
    vidfrm_bytes unit;
    size_t len = 0;
    int code;

    if (why)
        *why = 0;
    if (!writer || !rgba || writer->spent || (data_len && !data))
        return VIDFRM_E_ARGUMENT;
    /* Data longer than the file was begun for is the caller's mistake,
     * and the file is not made. */
    if (data_len > writer->how.frame_data) {
        writer->spent = 1;
        return vidfrm_file_stop(writer->file, why);
    }
    /* A frame past the count is refused before it is coded. */
    if (vidfrm_file_frames(writer->file) >= writer->how.frames)
        return written(writer, (const uint8_t *)"", 1, why);
    /* The encoder refuses nothing that a writer hands it: its frame is of
     * its own size and its room is the most a frame takes. */
    (void)vidfrm_encoder_frame(writer->encoder, rgba, &nal, &len);
    if (!data_len)
        return written(writer, nal, len, why);
    /* The unit of data, into the room that was asked for it, and then
     * both units as the one sample. */
    vidfrm_bytes_begin(&unit, writer->data_room, vidfrm_sei_room(writer->how.frame_data));
    (void)vidfrm_sei_write(&unit, vidfrm_sei_id(writer->how.data_id), data, data_len);
    code = vidfrm_file_frame_with(writer->file, unit.at, unit.len, nal, len, why);
    if (code != VIDFRM_OK)
        writer->spent = 1;
    return code;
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
    vidfrm_give(writer->data_room);
    vidfrm_give(writer);
    return code;
}

void vidfrm_writer_abandon(vidfrm_writer *writer)
{
    if (!writer)
        return;
    vidfrm_file_abandon(writer->file);
    vidfrm_encoder_free(writer->encoder);
    vidfrm_give(writer->data_room);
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

