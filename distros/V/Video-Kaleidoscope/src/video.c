#include "kaleid/kaleidoscope.h"
#include "kaleid/frames.h"

#include <string.h>

uint8_t *kaleid_own_frame(kaleid *k, uint32_t number);
void kaleid_frames_answered(kaleid *k, int answer);

static void how_of(vidfrm_abi_how *how, const kaleid *k)
{
    const kaleid_how *mine = kaleid_how_of(k);

    memset(how, 0, sizeof *how);
    how->size       = (uint32_t)sizeof *how;
    how->width      = mine->wide;
    how->height     = mine->tall;
    how->rate_upper = mine->rate_upper;
    how->rate_lower = mine->rate_lower;
    how->frames     = kaleid_frames_of(k);
    how->quality    = mine->quality;
    how->coding     = 1;
}

/* Video::Frames refused: its own answer is kept, and the reason where the
 * system gave one. */
static int refused(kaleid *k, int answer, int reason, int *why)
{
    kaleid_frames_answered(k, answer);
    if (why)
        *why = reason;
    return answer == VIDFRM_ABI_E_MEMORY ? KALEID_E_MEMORY : KALEID_E_FRAMES;
}

int kaleid_write(kaleid *k, const char *path, kaleid_each each, void *with, kaleid_written *about, int *why)
{
    return kaleid_write_with(k, path, NULL, 0, each, with, about, why);
}

int kaleid_write_with(kaleid *k, const char *path, const vidfrm_abi_item *items, size_t count, kaleid_each each, void *with,
                      kaleid_written *about, int *why)
{
    const vidfrm_abi *V = kaleid_frames();
    vidfrm_abi_how how;
    vidfrm_abi_writer *video = NULL;
    vidfrm_abi_written written;
    uint32_t n, frames;
    int answer, reason = 0;

    if (why)
        *why = 0;
    if (about)
        memset(about, 0, sizeof *about);
    if (!k || !path || !about)
        return KALEID_E_ARGUMENT;
    kaleid_frames_answered(k, VIDFRM_ABI_OK);
    how_of(&how, k);
    frames = how.frames;
    /* A file that says nothing of itself is begun as it always was. One
     * that does is begun with its list, by a table that has lists. */
    if (!count)
        answer = (V->writer_begin)(path, &how, &video, &reason);
    else if (items && VIDFRM_ABI_HAS(V, writer_begin_with))
        answer = (V->writer_begin_with)(path, &how, items, count, &video, &reason);
    else
        answer = VIDFRM_ABI_E_ARGUMENT;
    if (answer != VIDFRM_ABI_OK)
        return refused(k, answer, reason, why);
    for (n = 0; n < frames; n++) {
        const uint8_t *frame = kaleid_own_frame(k, n);

        /* Each frame is drawn, handed over and forgotten: memory does not
         * grow with the length of the video. */
        answer = frame ? (V->writer_frame)(video, frame, &reason) : VIDFRM_ABI_E_ARGUMENT;
        if (answer != VIDFRM_ABI_OK) {
            (V->writer_abandon)(video);
            return refused(k, answer, reason, why);
        }
        if (each && each(with, n + 1, frames)) {
            (V->writer_abandon)(video);
            return KALEID_E_ARGUMENT;
        }
    }
    answer = (V->writer_end)(video, &written, &reason);
    if (answer != VIDFRM_ABI_OK)
        return refused(k, answer, reason, why);
    about->bytes  = written.bytes;
    about->frames = written.frames;
    about->level  = written.level;
    return KALEID_OK;
}

/* How far a decoded frame may be from the frame that was drawn: the mean
 * of the squares of the differences of every sample, times 100.
 *
 * Measured with tools/distance-measure.pl over forty seeds at 64 a side,
 * twelve at 16 and eight at 180, with four lists of colours. The largest
 * found at qualities 1, 25, 50, 70 and 100 were 246,942, 37,910, 5,081,
 * 1,513 and 96, each at the smaller frames, where a pixel is a large part
 * of a shape. The bound is three times each, and a straight line between
 * the five. */
static const struct { uint32_t quality; uint64_t most; } bounds[5] = {
    { 1, 750000 }, { 25, 120000 }, { 50, 16000 }, { 70, 4500 }, { 100, 400 }
};

uint64_t kaleid_distance_most(uint32_t quality)
{
    int i;

    if (quality <= bounds[0].quality)
        return bounds[0].most;
    for (i = 1; i < 5; i++)
        if (quality <= bounds[i].quality) {
            uint64_t above = bounds[i - 1].most, below = bounds[i].most;
            uint32_t span = bounds[i].quality - bounds[i - 1].quality;

            return above - (above - below) * (quality - bounds[i - 1].quality) / span;
        }
    return bounds[4].most;
}

int kaleid_decodes(kaleid *k, const char *path, kaleid_each each, void *with, kaleid_decoded *report, int *why)
{
    const vidfrm_abi *V = kaleid_frames();
    const kaleid_how *mine;
    vidfrm_abi_how how;
    vidfrm_abi_reader *video = NULL;
    vidfrm_abi_info info;
    uint32_t n, frames;
    size_t samples;
    int answer, reason = 0, code = KALEID_OK;

    if (why)
        *why = 0;
    if (report)
        memset(report, 0, sizeof *report);
    if (!k || !path || !report)
        return KALEID_E_ARGUMENT;
    report->first = -1;
    kaleid_frames_answered(k, VIDFRM_ABI_OK);
    mine = kaleid_how_of(k);
    how_of(&how, k);
    frames = how.frames;
    report->bound = kaleid_distance_most(mine->quality);
    /* A file of any size a video may have is opened, so that one of
     * another size is said to be of another size. No frame of it is read
     * unless it is of this kaleidoscope's own. */
    answer = (V->reader_open)(path, (uint64_t)4096 * 4096, &video, &info, &reason);
    if (answer != VIDFRM_ABI_OK)
        return refused(k, answer, reason, why);
    /* The file says what was asked: the size, the rate and the count. */
    report->said = info.width == mine->wide && info.height == mine->tall && info.frames == frames
                && (uint64_t)info.rate_upper * mine->rate_lower == (uint64_t)info.rate_lower * mine->rate_upper;
    if (!report->said) {
        report->first = 0;
        (V->reader_close)(video);
        return KALEID_OK;
    }
    samples = (size_t)mine->wide * mine->tall * 3 / 2;
    for (n = 0; n < frames && code == KALEID_OK; n++) {
        const uint8_t *frame = kaleid_own_frame(k, n);
        vidfrm_abi_planes read, coded, plain;
        uint64_t far = 0, mean;
        size_t at;
        int exact;

        memset(&read, 0, sizeof read);
        memset(&coded, 0, sizeof coded);
        memset(&plain, 0, sizeof plain);
        answer = frame ? (V->reader_frame)(video, n, &read) : VIDFRM_ABI_E_ARGUMENT;
        /* A frame the reader will not give is a frame that fails. */
        if (answer == VIDFRM_ABI_E_VIDEO) {
            report->frames++;
            if (report->first < 0)
                report->first = n;
            continue;
        }
        if (answer == VIDFRM_ABI_OK)
            answer = (V->coded)(frame, &how, &coded);
        if (answer == VIDFRM_ABI_OK)
            answer = (V->planes_from_rgba)(frame, mine->wide, mine->tall, &plain);
        if (answer != VIDFRM_ABI_OK) {
            code = refused(k, answer, 0, why);
        } else {
            /* Exact: what was read is what the encoder said a decoder
             * would give. Near: it is within the bound of what was drawn. */
            size_t luma = (size_t)mine->wide * mine->tall;
            const uint8_t *got[3], *said[3], *drew[3];
            int plane;

            got[0] = read.y;   got[1] = read.cb;   got[2] = read.cr;
            said[0] = coded.y; said[1] = coded.cb; said[2] = coded.cr;
            drew[0] = plain.y; drew[1] = plain.cb; drew[2] = plain.cr;
            exact = read.width == mine->wide && read.height == mine->tall;
            for (plane = 0; plane < 3 && exact; plane++) {
                size_t count = plane ? luma / 4 : luma;

                if (memcmp(got[plane], said[plane], count) != 0)
                    exact = 0;
                for (at = 0; at < count; at++) {
                    int d = (int)got[plane][at] - (int)drew[plane][at];

                    far += (uint64_t)(d * d);
                }
            }
            mean = far * 100 / samples;
            report->frames++;
            report->exact += (uint32_t)exact;
            if (mean > report->largest)
                report->largest = mean;
            if ((!exact || mean > report->bound) && report->first < 0)
                report->first = n;
        }
        (V->free_planes)(&read);
        (V->free_planes)(&coded);
        (V->free_planes)(&plain);
        if (code == KALEID_OK && each && each(with, n + 1, frames))
            code = KALEID_E_ARGUMENT;
    }
    (V->reader_close)(video);
    report->ok = code == KALEID_OK && report->said && report->first < 0 && report->frames == frames;
    return code;
}
