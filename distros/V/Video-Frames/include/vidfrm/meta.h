/* meta.h - what is said of a video beside its frames: tags, a cover, the
 * header's own fields, keys, XMP and chapters.
 *
 * Every piece of it is one structure, an item. A writer takes a list of
 * them, a file read gives a list of them and the amender takes a list of
 * them. */
#ifndef VIDFRM_META_H
#define VIDFRM_META_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/bytes.h"
#include "vidfrm/boxes.h"

/* Which part an item is. */
#define VIDFRM_ITEM_TAG      1   /* name is one of the table's */
#define VIDFRM_ITEM_CODE     2   /* name is four bytes, with nothing promised after them */
#define VIDFRM_ITEM_OWN      3   /* name, in a space */
#define VIDFRM_ITEM_KEY      4   /* name is the key */
#define VIDFRM_ITEM_HEAD     5   /* made, changed, language, track_name, rotation */
#define VIDFRM_ITEM_XMP      6
#define VIDFRM_ITEM_CHAPTER  7

/* How its value is held. The first five are the numbers a file itself
 * uses, so a kind of value not known here passes through under its own.
 * The last two are above every number a file can hold. */
#define VIDFRM_TYPE_BYTES    0u
#define VIDFRM_TYPE_TEXT     1u
#define VIDFRM_TYPE_UTF16    2u
#define VIDFRM_TYPE_JPEG     13u
#define VIDFRM_TYPE_PNG      14u
#define VIDFRM_TYPE_NUMBER   21u
#define VIDFRM_TYPE_UNSIGNED 22u
#define VIDFRM_TYPE_PAIR     0x01000000u
#define VIDFRM_TYPE_NONE     0x02000000u    /* to the amender: remove this name */

/* Where in a file it was read from. */
#define VIDFRM_FROM_LIST     0u
#define VIDFRM_FROM_UDTA     1u
#define VIDFRM_FROM_3GPP     2u

typedef struct {
    uint32_t kind;
    uint32_t type;
    uint32_t from;
    const char *name;
    const char *space;      /* of an own name */
    const uint8_t *bytes;
    size_t len;
    uint64_t number;        /* a number, the first of a pair, a time as seconds from the start of
                             * 1904, a rotation, a chapter's frame or its ticks */
    uint64_t second;        /* the second of a pair, or a chapter's ticks a second: 0 says number is a frame */
} vidfrm_item;

#define VIDFRM_TEXT_MOST     1048576u
#define VIDFRM_NAME_MOST     255u
#define VIDFRM_COVERS_MOST   16u
#define VIDFRM_CHAPTERS_MOST 255u
#define VIDFRM_ITEMS_MOST    4096u
/* The most a file holds before its first frame. */
#define VIDFRM_BEFORE_MOST   67108864u

/* A tag of the table: its name, its code, and the form of its value. */
#define VIDFRM_FORM_TEXT   0
#define VIDFRM_FORM_NUMBER 1
#define VIDFRM_FORM_PAIR   2
#define VIDFRM_FORM_COVER  3

typedef struct {
    const char *name;
    char code[5];
    uint8_t form;
    uint8_t width;          /* the bytes of a number, or of a pair */
} vidfrm_tag;

/* The table in its order, NULL past its end. */
const vidfrm_tag *vidfrm_tag_at(size_t number);
const vidfrm_tag *vidfrm_tag_named(const char *name);
const vidfrm_tag *vidfrm_tag_coded(const uint8_t code[4]);

/* Whether four bytes name a 3GPP box that says what a tag says. *tag is
 * the tag's name, or NULL where no tag here says the same. */
int vidfrm_third_named(const uint8_t box[4], const char **tag);

/* The header's fields in their order, NULL past the end, and the place of
 * a name among them, or under nought. */
const char *vidfrm_head_at(size_t number);
int vidfrm_head_named(const char *name);

/* A list held to every limit that can be told from the items alone.
 * frames is the count of the video they are written with. With
 * VIDFRM_ITEMS_AMENDING an item may say remove, and a chapter may be
 * placed by a time. Answers VIDFRM_E_ARGUMENT with the number of the
 * first item that fails in *which, which may be NULL. Asks for no
 * memory. */
#define VIDFRM_ITEMS_AMENDING 1u
int vidfrm_items_held(const vidfrm_item *items, size_t count, uint32_t frames, unsigned flags, size_t *which);

/* The list in the order a file has it, into room for count pointers: by
 * kind, tags as the table has them, own names by space and then name,
 * keys by name, chapters by place, and what is equal as it was given. Two
 * lists of the same items give the same order. */
void vidfrm_items_ordered(const vidfrm_item *items, size_t count, const vidfrm_item **room);

/* ---- what a list in order adds to a file ---------------------------------------
 *
 * Each length is that of a whole box and is 0 where the list has nothing
 * for it. A build puts exactly that many bytes, into room that has them. */

/* The meta of udta: the tags, covers, own names and unknown codes. */
size_t vidfrm_tags_length(const vidfrm_item *const *ordered, size_t count);
void   vidfrm_tags_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count);
/* What its list holds, with no head: one box for each tag, own name and
 * unknown code of the list, the covers together in one. */
size_t vidfrm_ilst_length(const vidfrm_item *const *ordered, size_t count);
void   vidfrm_ilst_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count);
/* The meta of moov: the keys, each with its value. */
size_t vidfrm_keys_length(const vidfrm_item *const *ordered, size_t count);
void   vidfrm_keys_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count);
/* The box of XMP, which lies at the top of a file after moov, and the 16
 * bytes that say a uuid box is one. */
extern const uint8_t vidfrm_xmp_id[16];
size_t vidfrm_xmp_length(const vidfrm_item *const *ordered, size_t count);
void   vidfrm_xmp_build(vidfrm_bytes *out, const vidfrm_item *const *ordered, size_t count);

/* Whether one place is before another, each a number over a number, with
 * nought below taken as one. Exact, whatever the size of the numbers. */
int vidfrm_place_before(uint64_t a, uint64_t a_second, uint64_t b, uint64_t b_second);

/* ---- chapters -----------------------------------------------------------------------
 *
 * Chapters are the last items of a list in order, and each of these takes
 * them alone: where the first of them is, and how many. A start is in
 * ticks of a timescale, and a count of none builds nothing. */

/* The list of udta. */
size_t vidfrm_chpl_length(const vidfrm_item *const *chapters, size_t count);
void   vidfrm_chpl_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count,
                         const uint64_t *starts, uint32_t timescale);

/* The box by which a track names the track of its chapters. */
#define VIDFRM_TREF_LENGTH 20
void   vidfrm_tref_build(vidfrm_bytes *out, uint32_t track);

/* The titles themselves, a sample each, in an mdat of their own. */
size_t vidfrm_chapter_text_length(const vidfrm_item *const *chapters, size_t count);
void   vidfrm_chapter_text_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count);

/* The track that holds them. */
typedef struct {
    uint32_t track;             /* its number */
    uint32_t timescale;         /* ticks a second, of the track and of the starts */
    uint64_t duration;          /* of the track, in those ticks */
    uint64_t movie_duration;    /* and in the movie's */
    uint64_t made, changed;     /* seconds from the start of 1904 */
    int wide;                   /* its boxes of times are version 1 */
    uint64_t text_at;           /* where the first title's sample lies */
    int wide_place;             /* which needs 64 bits */
    const uint64_t *starts;     /* where each chapter begins */
} vidfrm_chapter_track;

size_t vidfrm_chapter_track_length(size_t count, const vidfrm_chapter_track *how);
void   vidfrm_chapter_track_build(vidfrm_bytes *out, const vidfrm_item *const *chapters, size_t count,
                                  const vidfrm_chapter_track *how);

/* ---- the metadata of a file ------------------------------------------------------
 *
 * Any MP4 answers, whether or not its video is of a kind read here. Every
 * length in it is a stranger's: a box that lies ends the walk of the box
 * it is in, and what was read before it is still given. */
typedef struct vidfrm_meta vidfrm_meta;
struct vidfrm_reader;

/* why, where it is not NULL, is written at every call: the system's own
 * number when the answer is VIDFRM_E_FILE, and 0 otherwise. A file with
 * no moov is VIDFRM_E_VIDEO. */
int    vidfrm_meta_open(vidfrm_meta **out, const char *path, int *why);
/* The same of the file a reader holds, read through the reader's own
 * hold on it. */
int    vidfrm_meta_of(vidfrm_meta **out, struct vidfrm_reader *reader, int *why);
size_t vidfrm_meta_count(const vidfrm_meta *meta);
/* The ticks a second of the file's video and the ticks a frame lasts,
 * where its frames all last the same: noughts where they do not, or it
 * has none. A chapter that begins on a frame is told by them. */
void   vidfrm_meta_video(const vidfrm_meta *meta, uint32_t *scale, uint32_t *step);
/* Item number `number`, from 0. What it points at is the handle's own,
 * and is good until the handle is closed. */
int    vidfrm_meta_item(const vidfrm_meta *meta, size_t number, vidfrm_item *out);
void   vidfrm_meta_close(vidfrm_meta *meta);

/* What a meta box holds past its head. Some writers begin it with four
 * bytes of nought and some do not: it has them where a box named hdlr
 * begins after them, and where none begins without them. And which kind
 * of list it holds, as its hdlr says: four bytes, or noughts where it has
 * none. */
vidfrm_span vidfrm_meta_inside(vidfrm_span meta);
void vidfrm_meta_kind(vidfrm_span inside, char kind[4]);

/* The nine numbers of a tkhd's matrix for a rotation, as 36 bytes, for a
 * picture whose width and height are given as tkhd holds them. */
void vidfrm_matrix_turned(uint8_t matrix[36], unsigned rotation, uint32_t width, uint32_t height);

/* Which way up a tkhd says its picture is: 0, 90, 180 or 270, and under
 * nought where its matrix is none of the four or it is too short. */
int vidfrm_tkhd_rotation(const uint8_t *tkhd, size_t len);

/* A place that is a number over a number, in ticks of a timescale,
 * rounded down. Nought below is taken as one. */
uint64_t vidfrm_place_ticks(uint64_t number, uint64_t second, uint32_t timescale);

/* Which kind of picture bytes begin as: VIDFRM_TYPE_JPEG, VIDFRM_TYPE_PNG
 * or 0. */
uint32_t vidfrm_picture_kind(const uint8_t *bytes, size_t len);

/* Whether bytes are UTF-8 with no zero byte among them. */
int vidfrm_text_held(const uint8_t *bytes, size_t len);

/* UTF-16 turned to UTF-8, as far as a unit of nought or the end. Answers
 * how many bytes that is, and writes them where `to` is not NULL: never
 * more than three for every two given. Half a pair is U+FFFD. */
size_t vidfrm_text_from_utf16(const uint8_t *from, size_t len, int little, uint8_t *to);

#endif
