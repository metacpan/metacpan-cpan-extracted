/* vidfrm_abi.h - Video::Frames from C: frames of pixels written as an
 * H.264 video in an MP4 file, read back, and shown in a terminal, asked for
 * by another extension with no Perl call between.
 *
 * This is the only header of Video::Frames that is installed, and it stands
 * alone: it needs <stddef.h> and <stdint.h> and nothing of perl's.
 *
 * ---- WHAT IT IS ---------------------------------------------------------
 *
 * One table of function pointers, vidfrm_abi, that lives in Video::Frames'
 * own shared object. Nothing is linked: a consumer names no symbol of
 * Video::Frames and each of the two builds, installs and upgrades by itself.
 * A consumer finds this header through ExtUtils::Configure,
 *
 *     use ExtUtils::Configure;
 *     WriteMakefile(..., uses => { 'Video::Frames' => '0.01' });
 *
 * and asks for the table once, when it loads.
 *
 * ---- ASKING FOR THE TABLE -----------------------------------------------
 *
 *     static const vidfrm_abi *VIDFRM = &nothing_yet;
 *
 *     BOOT:
 *     {
 *         SV *at = eval_pv(Perl_form(aTHX_
 *             "require Video::Frames; Video::Frames::_abi_ptr(%lu, %lu)",
 *             (unsigned long)VIDFRM_ABI_VERSION,
 *             (unsigned long)sizeof(vidfrm_abi)), TRUE);
 *         VIDFRM = INT2PTR(const vidfrm_abi *, SvUV(at));
 *     }
 *
 * The two numbers are the version this header has and the size the table
 * has in it. Video::Frames croaks, naming its own number beside the one
 * asked, when its table is of an earlier version or is shorter. Any later
 * table is given: a consumer never asks for a version to be equal, since
 * the table only ever grows at its end.
 *
 * perl makes every function of an extension callable before its BOOT runs.
 * So where BOOT dies, the functions are still there for a program that
 * caught the death and goes on. A consumer gives its pointer a table of
 * its own first, nothing_yet above, whose every member answers
 * VIDFRM_ABI_E_ARGUMENT, and asks for this one after it.
 *
 * A consumer written for this version that can use a member of a later one
 * asks for this version and tests for the member with VIDFRM_ABI_HAS.
 *
 * Calls are written (VIDFRM->writer_frame)(video, rgba, &why). The
 * brackets keep a member's name from being read as a macro of the same
 * name, which XSUB.h makes of a number of ordinary names on some perls. No
 * member here has such a name.
 *
 * ---- A VIDEO WRITTEN ----------------------------------------------------
 *
 *     vidfrm_abi_how how = { sizeof how, 1080, 1080, 30, 1, 300 };
 *     vidfrm_abi_writer *video;
 *     int why;
 *
 *     if ((VIDFRM->writer_begin)("loop.mp4", &how, &video, &why) == VIDFRM_ABI_OK) {
 *         for (n = 0; n < 300; n++)
 *             if ((VIDFRM->writer_frame)(video, drawn(n), &why) != VIDFRM_ABI_OK)
 *                 break;
 *         if (n == 300)
 *             (VIDFRM->writer_end)(video, NULL, &why);
 *         else
 *             (VIDFRM->writer_abandon)(video);
 *     }
 *
 * ---- A VIDEO THAT SAYS THINGS OF ITSELF ----------------------------------
 *
 * A title, a cover, a time, a key, a packet of XMP, a chapter: each is one
 * vidfrm_abi_item, and a video is begun with a list of them.
 *
 *     vidfrm_abi_item said[] = {
 *         { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", NULL,
 *           (const uint8_t *)"Tulip", 5, 0, 0 },
 *         { VIDFRM_ABI_ITEM_CHAPTER, VIDFRM_ABI_TYPE_TEXT, 0, NULL, NULL,
 *           (const uint8_t *)"Opening", 7, 0, 0 },
 *     };
 *
 *     (VIDFRM->writer_begin_with)("loop.mp4", &how, said, 2, &video, &why);
 *
 * What any MP4 says is read an item at a time:
 *
 *     vidfrm_abi_meta *read;
 *     vidfrm_abi_item item;
 *     size_t n;
 *
 *     if ((VIDFRM->meta_open)("clip.mov", &read, &why) == VIDFRM_ABI_OK) {
 *         for (n = 0; (VIDFRM->meta_item)(read, n, &item) == VIDFRM_ABI_OK; n++)
 *             use(&item);
 *         (VIDFRM->meta_close)(read);
 *     }
 *
 * and changed in a file that exists, with no frame coded again:
 *
 *     (VIDFRM->amend)("clip.mov", NULL, said, 1, 0, NULL, &why);
 *
 * These members were added after the first release. The table still has
 * version 1, since nothing that was in it moved. A consumer that needs
 * them asks for a table as long as this header's, and an install that has
 * the shorter one refuses it in words.
 *
 * ---- WHAT EVERY MEMBER PROMISES -----------------------------------------
 *
 * None takes an interpreter and none calls Perl. None prints but the
 * player's. None keeps a pointer it was given after it returns, a handle
 * aside. A NULL where bytes, a structure or a handle are needed is refused
 * and is never followed.
 *
 * A member that answers a number answers VIDFRM_ABI_OK, which is 0, or one
 * of the VIDFRM_ABI_E numbers. When it refuses, what it was to fill holds
 * noughts and a NULL, and nothing is owed back.
 *
 * why may be NULL. Where it is not, it is written at every call: the
 * system's own number when the answer is VIDFRM_ABI_E_FILE or
 * VIDFRM_ABI_E_WRITE, and 0 otherwise.
 *
 * Every byte a reader is given is read as a stranger's.
 *
 * A writer, a reader and a player are each used by one thread at a time.
 * The table is never written to. */
#ifndef VIDFRM_ABI_H
#define VIDFRM_ABI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 1 until the first release, however many members are added before it. */
#define VIDFRM_ABI_VERSION 1

/* The answers. The numbers are fixed. */
#define VIDFRM_ABI_OK          0
#define VIDFRM_ABI_E_ARGUMENT  1   /* a NULL, or a number outside what it may be */
#define VIDFRM_ABI_E_MEMORY    2   /* no memory */
#define VIDFRM_ABI_E_VIDEO     3   /* not a video of a kind read here, or not a whole one */
#define VIDFRM_ABI_E_FILE      4   /* the file could not be read */
#define VIDFRM_ABI_E_WRITE     5   /* the file could not be written */
#define VIDFRM_ABI_E_TERMINAL  6   /* nothing here to show a frame on */

/* A frame as planes: width * height bytes of y, and a quarter as many each
 * of cb and cr, rows from the top. BT.709 in the limited range, a colour
 * sample in the middle of its four pixels. Planes this module gives are
 * its memory and go back through free_planes and in no other way. */
typedef struct {
    uint32_t width, height;
    uint8_t *y, *cb, *cr;
} vidfrm_abi_planes;

/* How a video is made. size is sizeof(vidfrm_abi_how) as the caller was
 * compiled. No more is read than that, and a member that is not there, or
 * is 0, asks for this module's own choice: a rate of 30 to 1, a quality of
 * 70, coding 1. width and height are each even, from 16 to 4096. frames is
 * how many there will be: a file is begun with its count, ended with
 * exactly that many, and offered no more. quality is 1 to 100. */
typedef struct {
    uint32_t size;
    uint32_t width, height;
    uint32_t rate_upper, rate_lower;
    uint32_t frames;
    uint32_t quality;
    uint32_t coding;
    /* The most bytes of data a frame may be given, 0 to 65536, and the 16
     * bytes that data is written behind: noughts for this module's own. */
    uint32_t frame_data;
    uint8_t  data_id[16];
} vidfrm_abi_how;

/* What a file says of the video in it. */
typedef struct {
    uint32_t width, height;
    uint32_t rate_upper, rate_lower;
    uint32_t frames;
} vidfrm_abi_info;

/* What a file was when it was ended: its length, its frames, and ten times
 * the level it says, so that 32 is level 3.2. */
typedef struct {
    uint64_t bytes;
    uint32_t frames;
    uint32_t level;
} vidfrm_abi_written;

/* How frames are shown. size as in vidfrm_abi_how. A rate of 0 is 30 to 1.
 * out and in are the descriptors of the terminal, and 0 for each is
 * standard output and standard input. */
typedef struct {
    uint32_t size;
    uint32_t rate_upper, rate_lower;
    int32_t  out, in;
} vidfrm_abi_show;

/* One thing a video says of itself. kind says which part it is, and type
 * how its value is held.
 *
 *   TAG      name is one of the names of the module's documentation, such
 *            as "title". Text is in bytes. A number is in number. A pair,
 *            which "track" and "disc" are, is in number and second, with
 *            type PAIR. A "cover" is the bytes of a JPEG or a PNG.
 *   CODE     a tag by its four bytes, which name points at, with nothing
 *            promised after them. type is the file's own number for the
 *            kind of value, and the value is in bytes.
 *   OWN      a name of the caller's own, in a space. Text.
 *   KEY      a QuickTime key. Text, or bytes under the file's own type.
 *   HEAD     name is "made" or "changed", a time in number as seconds from
 *            the start of 1904, or "language", three letters, or
 *            "track_name", text, or "rotation", in number: 0, 90, 180, 270.
 *   XMP      a packet, in bytes.
 *   CHAPTER  its title in bytes. number is the frame it begins at where
 *            second is 0, and otherwise number over second is the second
 *            it begins at.
 *
 * from is filled when an item is read: where in the file it was. An item
 * of type NONE asks amend to remove what it names. */
#define VIDFRM_ABI_ITEM_TAG      1
#define VIDFRM_ABI_ITEM_CODE     2
#define VIDFRM_ABI_ITEM_OWN      3
#define VIDFRM_ABI_ITEM_KEY      4
#define VIDFRM_ABI_ITEM_HEAD     5
#define VIDFRM_ABI_ITEM_XMP      6
#define VIDFRM_ABI_ITEM_CHAPTER  7

#define VIDFRM_ABI_TYPE_BYTES    0
#define VIDFRM_ABI_TYPE_TEXT     1
#define VIDFRM_ABI_TYPE_JPEG     13
#define VIDFRM_ABI_TYPE_PNG      14
#define VIDFRM_ABI_TYPE_NUMBER   21
#define VIDFRM_ABI_TYPE_PAIR     16777216
#define VIDFRM_ABI_TYPE_NONE     33554432

#define VIDFRM_ABI_FROM_LIST     0
#define VIDFRM_ABI_FROM_UDTA     1
#define VIDFRM_ABI_FROM_3GPP     2

typedef struct {
    uint32_t kind;
    uint32_t type;
    uint32_t from;
    const char *name;
    const char *space;
    const uint8_t *bytes;
    size_t len;
    uint64_t number;
    uint64_t second;
} vidfrm_abi_item;

/* What amend did. size as in vidfrm_abi_how. reason is 0, or why a file
 * was refused where the answer is VIDFRM_ABI_E_VIDEO. bytes is the length
 * of the new file. */
#define VIDFRM_ABI_AMEND_NOT_MP4    1   /* no moov, or boxes that do not fit the file */
#define VIDFRM_ABI_AMEND_FRAGMENTS  2   /* the file is in fragments */
#define VIDFRM_ABI_AMEND_PLACES     3   /* it holds places that are not moved here */
#define VIDFRM_ABI_AMEND_FAR        4   /* a place would pass 4 GiB where it is held in 32 bits */
#define VIDFRM_ABI_AMEND_NO_VIDEO   5   /* no video track, where something of one was named */
#define VIDFRM_ABI_AMEND_LONG       6   /* the new index would pass 4 GiB */

typedef struct {
    uint32_t size;
    uint32_t reason;
    uint64_t bytes;
} vidfrm_abi_amended;

/* To amend: everything a list could name is removed before the list is
 * taken. */
#define VIDFRM_ABI_AMEND_CLEAR 1

/* Handles. What they point at is this module's own. */
typedef struct vidfrm_abi_writer vidfrm_abi_writer;
typedef struct vidfrm_abi_reader vidfrm_abi_reader;
typedef struct vidfrm_abi_player vidfrm_abi_player;
typedef struct vidfrm_abi_meta vidfrm_abi_meta;

typedef struct {
    /* The version of this table and its size in bytes. */
    uint32_t abi_version;
    uint32_t size;

    /* Words for an answer. Never NULL. */
    const char *(*error_message)(int code);

    /* The planes of a frame of RGBA, four bytes a pixel, rows from the
     * top, the fourth byte not read. */
    int (*planes_from_rgba)(const uint8_t *rgba, uint32_t width, uint32_t height, vidfrm_abi_planes *out);
    /* The frame of planes, into width * height * 4 bytes of the caller's.
     * The fourth byte of a pixel is 255. */
    int (*rgba_from_planes)(const vidfrm_abi_planes *planes, uint8_t *rgba);
    /* Gives planes back. Nothing for a NULL or a second call. */
    void (*free_planes)(vidfrm_abi_planes *planes);
    /* The planes a decoder will give for this frame at these settings. It
     * depends on the frame's own pixels and the settings and on nothing
     * else. */
    int (*coded)(const uint8_t *rgba, const vidfrm_abi_how *how, vidfrm_abi_planes *out);

    /* Begins a file. It is written beside its path and takes the path's
     * place when it is ended. */
    int (*writer_begin)(const char *path, const vidfrm_abi_how *how, vidfrm_abi_writer **out, int *why);
    /* Codes one frame and writes it. Where it refuses, the file is gone
     * and the writer is good for writer_abandon alone. */
    int (*writer_frame)(vidfrm_abi_writer *writer, const uint8_t *rgba, int *why);
    /* Fills in the index, renames, and frees the handle whatever it
     * answers. about may be NULL. */
    int (*writer_end)(vidfrm_abi_writer *writer, vidfrm_abi_written *about, int *why);
    /* Removes what was written and frees the handle. */
    void (*writer_abandon)(vidfrm_abi_writer *writer);

    /* Reads the index of a file. most is the most pixels of a frame the
     * caller will hold. */
    int (*reader_open)(const char *path, uint64_t most, vidfrm_abi_reader **out, vidfrm_abi_info *info, int *why);
    /* The planes of one frame, numbered from 0. */
    int (*reader_frame)(vidfrm_abi_reader *reader, uint32_t number, vidfrm_abi_planes *out);
    /* Frees the handle. */
    void (*reader_close)(vidfrm_abi_reader *reader);

    /* Looks at the terminal and makes it ready. VIDFRM_ABI_E_TERMINAL,
     * with not a byte written, where there is none. */
    int (*player_begin)(const vidfrm_abi_show *show, vidfrm_abi_player **out);
    /* The most pixels across and down it can show. */
    void (*player_size)(const vidfrm_abi_player *player, uint32_t *width, uint32_t *height);
    /* Shows a frame of any size no sooner than its time. key is what was
     * pressed, or 0. */
    int (*player_frame)(vidfrm_abi_player *player, const uint8_t *rgba, uint32_t width, uint32_t height, int *key);
    /* Puts the terminal back and frees the handle. */
    void (*player_end)(vidfrm_abi_player *player);
    /* The number of the frame to hand over next, the first frame shown
     * being 0: the one that is due now, and never one before the next in
     * order. A caller that can draw any frame draws this one, and keeps
     * time by leaving out what there was no time for. */
    uint32_t (*player_next)(vidfrm_abi_player *player);

    /* Begins a file that holds the metadata of a list of items. Every
     * byte of it is written when this returns, and the list is not kept.
     * With no items it is writer_begin. */
    int (*writer_begin_with)(const char *path, const vidfrm_abi_how *how, const vidfrm_abi_item *items, size_t count,
                             vidfrm_abi_writer **out, int *why);
    /* Codes one frame and writes it with bytes of the caller's own, no
     * more of them than how said a frame may have. No data is no data. */
    int (*writer_frame_with)(vidfrm_abi_writer *writer, const uint8_t *rgba, const uint8_t *data, size_t len, int *why);
    /* Reads what any MP4 says of itself. */
    int (*meta_open)(const char *path, vidfrm_abi_meta **out, int *why);
    /* Item number `number`, from 0. VIDFRM_ABI_E_ARGUMENT past the last.
     * What it points at is good until meta_close. */
    int (*meta_item)(const vidfrm_abi_meta *meta, size_t number, vidfrm_abi_item *out);
    /* Frees the handle. Nothing for a NULL. */
    void (*meta_close)(vidfrm_abi_meta *meta);
    /* The same of the file a reader holds, read through the reader's own
     * hold on it. */
    int (*reader_meta)(vidfrm_abi_reader *reader, vidfrm_abi_meta **out, int *why);
    /* Unit number `which`, from 0, of the data of frame `number`: its 16
     * bytes of id, and its bytes, which are good until the reader is
     * asked again. Past the last unit the answer is VIDFRM_ABI_OK with
     * *bytes NULL. */
    int (*reader_frame_data)(vidfrm_abi_reader *reader, uint32_t number, unsigned which, uint8_t id[16],
                             const uint8_t **bytes, size_t *len, int *why);
    /* Changes what an MP4 says of itself, with no frame coded again. to is
     * where the new file is to be, and NULL for the path itself. about
     * may be NULL. */
    int (*amend)(const char *path, const char *to, const vidfrm_abi_item *items, size_t count, unsigned flags,
                 vidfrm_abi_amended *about, int *why);
} vidfrm_abi;

/* Whether a table has a member, by where the member ends. */
#define VIDFRM_ABI_HAS(table, member) \
    ((table)->size >= offsetof(vidfrm_abi, member) + sizeof((table)->member))

#ifdef __cplusplus
}
#endif

#endif
