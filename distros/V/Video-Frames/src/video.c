#include "vidfrm/read.h"
#include "vidfrm/decode.h"
#include "vidfrm/stream.h"

#include <string.h>

struct vidfrm_video {
    vidfrm_reader *reader;
    vidfrm_decoder *decoder;
    vidfrm_info info;
    unsigned length_bytes;
    uint8_t *data_room;     /* for a unit of a frame's data, asked for when the first is */
};

int vidfrm_video_open(vidfrm_video **out, const char *path, uint64_t most, vidfrm_info *info, int *why)
{
    vidfrm_video *video;
    const uint8_t *sps, *pps;
    size_t sps_len, pps_len;
    int code;

    if (why)
        *why = 0;
    if (out)
        *out = NULL;
    if (info)
        memset(info, 0, sizeof *info);
    if (!out || !path || !info)
        return VIDFRM_E_ARGUMENT;
    video = vidfrm_take(sizeof *video);
    if (!video)
        return VIDFRM_E_MEMORY;
    memset(video, 0, sizeof *video);
    code = vidfrm_reader_open(&video->reader, path, most, &video->info, why);
    if (code == VIDFRM_OK) {
        vidfrm_reader_sets(video->reader, &sps, &sps_len, &pps, &pps_len, &video->length_bytes);
        code = vidfrm_decoder_make(&video->decoder, sps, sps_len, pps, pps_len, most);
    }
    if (code != VIDFRM_OK) {
        vidfrm_video_close(video);
        return code;
    }
    /* The size is the stream's own, whatever the file said beside it. */
    vidfrm_decoder_size(video->decoder, &video->info.width, &video->info.height);
    *info = video->info;
    *out  = video;
    return VIDFRM_OK;
}

int vidfrm_video_frame(vidfrm_video *video, uint32_t number, vidfrm_planes *out, int *why)
{
    const uint8_t *sample;
    size_t len;
    int code;

    if (why)
        *why = 0;
    if (out)
        memset(out, 0, sizeof *out);
    if (!video || !out || number >= video->info.frames)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_reader_sample(video->reader, number, &sample, &len, why);
    if (code == VIDFRM_OK)
        code = vidfrm_planes_make(out, video->info.width, video->info.height);
    if (code == VIDFRM_OK)
        code = vidfrm_decoder_frame(video->decoder, sample, len, video->length_bytes, out);
    if (code != VIDFRM_OK)
        vidfrm_planes_free(out);
    return code;
}

int vidfrm_video_data(vidfrm_video *video, uint32_t number, unsigned which, uint8_t id[16],
                      const uint8_t **bytes, size_t *len, int *why)
{
    const uint8_t *sample;
    size_t sample_len, longest;
    int code;

    if (why)
        *why = 0;
    if (bytes)
        *bytes = NULL;
    if (len)
        *len = 0;
    if (id)
        memset(id, 0, 16);
    if (!video || !id || !bytes || !len || number >= video->info.frames)
        return VIDFRM_E_ARGUMENT;
    code = vidfrm_reader_sample(video->reader, number, &sample, &sample_len, why);
    if (code != VIDFRM_OK)
        return code;
    longest = vidfrm_reader_longest(video->reader);
    if (!video->data_room && !(video->data_room = vidfrm_take(longest)))
        return VIDFRM_E_MEMORY;
    if (vidfrm_sei_find(sample, sample_len, video->length_bytes, which, video->data_room, longest, id, len))
        *bytes = video->data_room;
    return VIDFRM_OK;
}

void vidfrm_video_close(vidfrm_video *video)
{
    if (!video)
        return;
    vidfrm_give(video->data_room);
    vidfrm_reader_close(video->reader);
    vidfrm_decoder_free(video->decoder);
    vidfrm_give(video);
}


vidfrm_reader *vidfrm_video_reader(vidfrm_video *video)
{
    return video ? video->reader : NULL;
}
