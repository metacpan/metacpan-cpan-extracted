/* container.h - a directory into a locked file and back: the order in which
 * the parts are put on a disk and taken off it.
 *
 * A locked file is a header (keys.h), then chunks (stream.h) that hold a tree
 * (archive.h). Nothing here adds a byte to that. What is here is the promise
 * that no step leaves the owner with less than they had:
 *
 *   nothing is given its name until it is whole and has been read back
 *   nothing that was there is written over
 *   a failure takes away what it made, and nothing else
 *
 * Whatever is being made is made beside its name, as NAME.partial, and a
 * process that is ended leaves that and no more. The next run finds it and
 * says so. */
#ifndef PICLOCK_CONTAINER_H
#define PICLOCK_CONTAINER_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/archive.h"
#include "piclock/keys.h"

/* The most bytes of the name that one file keeps. */
#define PICLOCK_NAME_MAX PICLOCK_TREE_NAME_MAX

/* Which name a refusal is about. */
enum {
    PICLOCK_AT_NOTHING = 0,
    PICLOCK_AT_SOURCE,      /* the directory that is locked */
    PICLOCK_AT_FILE,        /* the locked file that is read */
    PICLOCK_AT_TARGET,      /* the name that is to be given */
    PICLOCK_AT_PARTIAL,     /* that name with .partial after it */
    PICLOCK_AT_BACKUP       /* the header kept beside a file while it is rekeyed */
};

/* More that a caller is told by its path, beside what archive.h tells. The
 * first is why an unlock answered PICLOCK_E_COLLISION. The next two are what
 * taking the source away left where it was. The last two are why an unlock
 * answered PICLOCK_E_NAME and PICLOCK_E_LINK. */
enum {
    PICLOCK_NOTE_COLLIDED = 64,
    PICLOCK_NOTE_KEPT_CHANGED,      /* it is not what the locked file has for it */
    PICLOCK_NOTE_KEPT_HOLDING,      /* a directory that still holds something */
    PICLOCK_NOTE_UNHELD,            /* its name is one this system cannot hold */
    PICLOCK_NOTE_UNLINKED           /* it is a link, and none can be made here */
};

/* What happened, for whoever has to say it in words.
 *
 * records, bytes and digest are the tree's: how many entries, the sum of
 * its files' sizes, and the digest at its end. length is the locked file's.
 * at says which name a PICLOCK_E_EXISTS or a PICLOCK_E_FILE is about, and
 * errno is then as the system left it. in_chunks is 1 when a refusal came
 * after the header had opened, which is to say with the right secret, and
 * chunk is then the number of the chunk it came in. inner is, under
 * PICLOCK_E_VERIFY, what reading the file back answered. removed and kept
 * count what taking the source away removed and left. */
typedef struct {
    uint64_t records, bytes, length, chunk;
    uint64_t removed, kept;
    int      in_chunks, at, inner;
    uint8_t  digest[PICLOCK_TREE_DIGEST];
    /* What the file was found to hold, and for one file its permission bits
     * and when it was last changed. Written by the functions further down. */
    int      holds;
    uint32_t mode, nanoseconds;
    int64_t  seconds;
    /* An unlock: how many times this system's clock cannot hold, each set
     * to the nearest it can. */
    uint64_t times;
    /* The name one file kept, where it kept one: named is 1, and name is
     * name_len bytes with a zero byte after them. into is 1 where an unlock
     * made the file under that name, or was about to. */
    int      named, into;
    size_t   name_len;
    uint8_t  name[PICLOCK_NAME_MAX + 1];
} piclock_report;

/* note is told everything archive.h and the list above tell. remove is 1 to
 * take the source away once the locked file has its name. */
typedef struct {
    piclock_tree_note note;
    void             *note_ctx;
    int               remove;
} piclock_lock_options;

/* 1 where this build can do any of what follows. Elsewhere every function
 * here answers PICLOCK_E_FILE with errno ENOSYS. */
int piclock_container_supported(void);

/* A directory into a new file, to. In order: to and to.partial must not be
 * there. The header is made, which enrols the clicks, draws what is random
 * and costs a derivation. The directory is looked over and whatever cannot
 * be kept is told (PICLOCK_E_TREE). to.partial is made and written: the
 * header, then the tree sealed as it is walked. It is flushed, closed,
 * OPENED AGAIN AND READ BACK WHOLE with the same secret, a second
 * derivation, and must hold the tree that was just written
 * (PICLOCK_E_VERIFY). Only then is it given its name, in a way that fails if
 * the name was taken meanwhile, and the directory it is in flushed.
 *
 * Any failure before the name is given removes to.partial. The directory
 * that is locked is read and never changed, unless options->remove is 1:
 * then, after everything above, each thing in it that is byte for byte what
 * the locked file holds is removed, and anything else is left and told of.
 * The answer is PICLOCK_OK whatever was left: the locked file is whole.
 *
 * width and height are the picture's, as for a header. Refuses as
 * piclock_header_make, piclock_tree_write and the system do, and with
 * PICLOCK_E_EXISTS, PICLOCK_E_VERIFY. options may be NULL. */
int piclock_lock(const char *directory, const char *to, const piclock_secret *secret,
                 uint32_t radius, uint32_t width, uint32_t height,
                 const piclock_cost *cost, const piclock_limits *limits,
                 const piclock_lock_options *options, piclock_report *report);

/* A locked file into a new directory, to. to and to.partial must not be
 * there. The header is opened first, which costs the derivation: a wrong
 * secret is PICLOCK_E_UNLOCK with nothing made. Then to.partial is made, a
 * directory for its owner alone, and filled as the chunks prove sound. When
 * the last has, and the stream and the tree in it were whole, it is given
 * its name. Any failure removes to.partial and all that is in it. from is
 * read and never changed.
 *
 * longer is the longer side of the picture, as for piclock_header_open.
 * After the header has opened the secret is right, and what fails is the
 * file: PICLOCK_E_DAMAGED, PICLOCK_E_STREAM or PICLOCK_E_ARCHIVE, with
 * report->chunk. note is told the path of a PICLOCK_E_COLLISION, and as
 * PICLOCK_NOTE_TIME the path of everything whose time this system's clock
 * cannot hold and which was given the nearest it can. report->times counts
 * those. note may be NULL.
 *
 * What this system cannot make stops the unlock as a collision does, with
 * its path told and nothing left: PICLOCK_E_NAME for a name the system
 * cannot hold (on Windows one that ends in a dot or a space, has one of the
 * characters it allows in no name, or is kept for a device, and anywhere a
 * name the disk refuses as no text), and PICLOCK_E_LINK for a link where
 * none can be made (on Windows without the right to make one, and on a disk
 * that has none). piclock_verify with portable.h says all of them ahead,
 * on any system. */
int piclock_unlock(const char *from, const char *to, const piclock_secret *secret,
                   uint32_t longer, const piclock_limits *limits,
                   piclock_tree_note note, void *note_ctx, piclock_report *report);

/* A locked file read whole and nothing written anywhere: its header opened,
 * every chunk authenticated, the tree read to its end. events, which may be
 * NULL, is told each entry as archive.h has it. ENTRIES ARE TOLD AS THEIR
 * CHUNKS PROVE SOUND, so a caller that keeps them must throw them away
 * unless the answer is PICLOCK_OK. */
int piclock_verify(const char *from, const piclock_secret *secret, uint32_t longer,
                   const piclock_limits *limits, const piclock_tree_events *events,
                   void *ctx, piclock_report *report);

/* What a locked file's header says in the clear, and how long the file is.
 * No secret and no derivation. It says nothing of whether the file is
 * whole. Refuses as piclock_header_read does. */
int piclock_info(const char *from, const piclock_limits *limits,
                 piclock_header_info *info, uint64_t *length);

/* A new header for a locked file: what opens it is changed and its contents
 * are not touched. The old secret opens the master key and the new wraps it
 * (piclock_header_rekey). The new header is then opened with the new secret
 * and held against the file's first chunk (PICLOCK_E_VERIFY if either
 * fails, with nothing written). The old header is kept beside the file as
 * file.header-backup, the new one is written over it, flushed and read
 * back, and the kept one removed.
 *
 * A file.header-backup found at the start means a rekey that did not
 * finish. It is written back, the file opens as it did before that rekey,
 * and the answer is PICLOCK_E_RESTORED: this rekey was not made. If what is
 * found is not a header, or the file has a sound header of another stream,
 * nothing is touched and the answer is PICLOCK_E_BACKUP.
 *
 * It does not change the key the contents are sealed with. Whoever kept an
 * earlier copy of the file, and knows what opened it, can still read it. */
int piclock_rekey(const char *file, const piclock_secret *old_secret, uint32_t longer,
                  const piclock_limits *limits, const piclock_secret *new_secret,
                  uint32_t radius, uint32_t width, uint32_t height,
                  const piclock_cost *cost, piclock_report *report);

/* ---- one file, bytes, a set of pictures, and pictures inside ----------------
 *
 * Everything above is a directory locked with one picture that its owner
 * keeps, and it is as it was. What follows locks a directory, ONE FILE or
 * BYTES, with a SET of pictures (keys.h), which may be put INSIDE the locked
 * file. A directory locked here with one picture that stays outside is, byte
 * for byte, what piclock_lock writes.
 *
 * What is sealed: for a directory its tree, as above. For bytes, the bytes
 * and nothing else. For one file, sixteen bytes and then its bytes: its
 * permission bits in four, when it was last changed in seconds in eight and
 * in nanoseconds in four, each with its low byte first. The permission bits
 * are the nine, 0 to 0777, as they are for a file in a tree: a setuid,
 * setgid or sticky bit is not kept, and a file that says it has one is
 * refused, since whoever unlocks it would be making a file with that bit
 * whose bytes somebody else chose.
 *
 * One file keeps its name, and the flags of the front then say so: after
 * the sixteen bytes come two that say how long the name is, low byte first,
 * the name, and then the file's bytes. A name is 1 to PICLOCK_NAME_MAX
 * bytes, none of them a zero byte or a /, and is neither . nor .., and a
 * file whose name says otherwise is refused. It is the last part of the
 * path the file was locked by, or the name the caller gave for it. A file
 * locked with no name is the sixteen bytes and its own, as it always was. A
 * directory's own name is not kept.
 *
 * A locked file may be read from a path, or from memory: from is the path,
 * or NULL, and then locked and locked_len are the bytes. */

/* What is to be locked. path is the directory or the file. bytes and len
 * are the bytes, which may be none. One file keeps the last part of its
 * path as its name, or name where that is given, name_len bytes of it. With
 * nameless 1 it keeps none. */
typedef struct {
    int            holds;
    const char    *path;
    const uint8_t *bytes;
    size_t         len;
    const uint8_t *name;
    size_t         name_len;
    int            nameless;
} piclock_what;

/* 1 for a name that one file may keep: 1 to PICLOCK_NAME_MAX bytes, none of
 * them a zero byte or a /, and neither . nor ... */
int piclock_name_fits(const uint8_t *name, size_t len);

/* The last part of a path, which is the name a file locked by that path
 * keeps: what follows its last /, and on Windows its last \ or colon. */
const char *piclock_name_of(const char *path, size_t *len);

/* A name as a path: in a directory, and beside a file, which is in the
 * directory that file is in. Each is the caller's to give to piclock_free,
 * and NULL where there is no memory for it. */
char *piclock_path_under(const char *directory, const uint8_t *name, size_t len);
char *piclock_path_beside(const char *file, const uint8_t *name, size_t len);

/* The most bytes that are locked from memory or handed back to it. */
#define PICLOCK_BYTES_MAX (UINT64_C(64) << 20)

/* Locks what into a new file, to, in the order piclock_lock has. With to
 * NULL, which only bytes may have, the locked file is made in memory and
 * handed back in *locked, which is the caller's to give to piclock_free.
 * Either way it is read back whole with the same set, a second derivation,
 * before it is given its name or handed over.
 *
 * set->holds is not read: what->holds is what the file will say it holds.
 * Where set->inside is 1, inside[i] is the whole file of picture i, which is
 * set->pictures[i].inside bytes long, and the check of it is worked out
 * here. Each is looked at before anything else is: bytes that do not hash
 * to the picture's hash, or do not say the size it was given with, are
 * PICLOCK_E_ARGUMENT, and bytes whose size cannot be read, or that are none
 * or too many, are PICLOCK_E_INSIDE. options->remove is for a directory
 * alone.
 *
 * One file is read once. If it is not, when the last of it has been read,
 * as long as it was and as lately changed, the answer is PICLOCK_E_CHANGED.
 * A name that is given for it and may not be kept is PICLOCK_E_ARGUMENT
 * before anything is looked at, and the last part of its path, where that
 * may not be kept, is PICLOCK_E_ARGUMENT once the file has been opened.
 * report->named and report->name say what was kept.
 * Refuses as piclock_front_make, piclock_tree_write and the system do, and
 * with PICLOCK_E_EXISTS, PICLOCK_E_VERIFY, and PICLOCK_E_MEMORY for bytes
 * over PICLOCK_BYTES_MAX. */
int piclock_lock_set(const piclock_what *what, const char *to, const piclock_set *set,
                     const uint8_t *const *inside, const piclock_cost *cost,
                     const piclock_limits *limits, const piclock_lock_options *options,
                     uint8_t **locked, size_t *locked_len, piclock_report *report);

/* Unlocks into to: a new directory, or a new file. offer->holds is what the
 * caller takes the file to hold, and a file that holds another thing is
 * PICLOCK_E_HOLDS before anything is derived or made. Given a path it may
 * be PICLOCK_HOLDS_ANY: the file then says what is made there. With bytes
 * and to NULL, they are handed back in *bytes, the caller's to wipe and to
 * give to piclock_free. Bytes written to a path make a file for its owner
 * alone.
 *
 * ONE FILE THAT KEEPS ITS NAME may be given a directory that is there as
 * to, and is then made in it under its own name: report->into is 1, and
 * piclock_path_under(to, report->name, report->name_len) is the path.
 * Neither that path nor that path with .partial after it may be there, and
 * both are looked for once the name has been read out of the file, which is
 * after the derivation and before anything is made. Where to is not there
 * the file is made as to, whatever its name. A directory that is there is
 * PICLOCK_E_EXISTS for everything else, as any name that is taken is. On
 * Windows a name that system cannot hold is PICLOCK_E_NAME, told by the
 * name, as it is for a name in a directory.
 *
 * Where the file has its pictures inside, offer->inside is 1 and each
 * picture of the offer brings its clicks and nothing else. They may then
 * come as one run instead (keys.h): offer->run is 1, offer->count is 1, and
 * pictures[0] has the clicks of every picture one after another, which are
 * dealt out by what the file says each takes. A run of another length than
 * all of them together is PICLOCK_E_CLICK_NUMBER.
 *
 * The pictures inside a file are read, held to their checks and hashed
 * before the offer is looked at: PICLOCK_E_HOLDS, PICLOCK_E_PICTURES and
 * PICLOCK_E_CLICK_NUMBER come before any derivation, and after that
 * reading. */
int piclock_unlock_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const char *to, const piclock_set *offer, const piclock_limits *limits,
                       piclock_tree_note note, void *note_ctx,
                       uint8_t **bytes, size_t *len, piclock_report *report);

/* A locked file at a path, which holds one file that keeps its name, into
 * that file beside it: in the directory the locked file is in, under its
 * own name. piclock_path_beside(from, report->name, report->name_len) is
 * the path, and report->into is 1. A locked file that holds anything else,
 * or one file with no name, is PICLOCK_E_HOLDS before anything is derived.
 * In everything else it is piclock_unlock_set. */
int piclock_unlock_beside(const char *from, const piclock_set *offer, const piclock_limits *limits,
                          piclock_tree_note note, void *note_ctx, piclock_report *report);

/* Reads a locked file whole and writes nothing, as piclock_verify does.
 * events is told the entries of a directory. For one file and for bytes
 * report->records is 1 and report->bytes how many there are, and for one
 * file report->named and report->name are the name it kept. */
int piclock_verify_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const piclock_set *offer, const piclock_limits *limits,
                       const piclock_tree_events *events, void *ctx, piclock_report *report);

/* What the front of a locked file says in the clear, and how long the file
 * is. No secret, no derivation, and the pictures inside are not read. */
int piclock_info_set(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits, piclock_front_info *info, uint64_t *length);

/* The pictures inside a locked file, for anyone: they are not secret.
 * *count is how many there are, 0 for a file that keeps its pictures
 * outside. Each is the caller's to give to piclock_free. A picture that is
 * not the bytes the file says it is, is PICLOCK_E_DAMAGED, and one whose
 * size cannot be read is PICLOCK_E_INSIDE. */
int piclock_pictures(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits,
                     uint8_t *bytes[PICLOCK_PICTURES_MAX], size_t len[PICLOCK_PICTURES_MAX],
                     size_t *count);

/* What a path that is to be locked is: PICLOCK_HOLDS_DIRECTORY for a
 * directory and PICLOCK_HOLDS_FILE for anything else, a link among them,
 * which piclock_lock_set then refuses or locks as it would. What cannot be
 * looked at is taken for a directory, and is refused as one that cannot be
 * read. */
int piclock_kind_of(const char *path);

/* The whole of a picture's file, for a picture that goes inside: read once,
 * so that what is hashed as the picture and what is put inside are the same
 * bytes. *bytes is the caller's to give to piclock_free. PICLOCK_E_FILE with
 * errno, PICLOCK_E_INSIDE for a file of no bytes or of more than
 * PICLOCK_INSIDE_ONE_MAX, PICLOCK_E_CHANGED for one that was not, when it
 * had been read, as long as it was, and PICLOCK_E_MEMORY. */
int piclock_inside_file(const char *path, uint8_t **bytes, size_t *len);

/* Another set for a locked file of any kind: other pictures, other clicks,
 * another passphrase or cost, pictures put inside or taken out. What the
 * file holds is kept. piclock_rekey writes a new header over the old where
 * it stands, which it can because every header is of one length. A front is
 * not, so here a NEW FILE is made beside the old as FILE.partial: the new
 * front, the new pictures where they go inside, and the chunks copied as
 * they are, not sealed again. It is flushed, read back whole with the new
 * set, given the permission bits of the old file, and then takes the old
 * file's name in one step. At every moment the name is the old file or the
 * new one, and a run that is ended leaves the old file and at most a
 * FILE.partial to remove.
 *
 * old_set is an offer as piclock_unlock_set takes it, and what it says it
 * holds is not read. inside[i] is the whole file of new picture i where
 * new_set->inside is 1. A FILE.header-backup beside the file is a rekey in
 * place that did not finish: it is undone as piclock_rekey undoes it and
 * the answer is PICLOCK_E_RESTORED. Refuses as piclock_front_rekey does,
 * with PICLOCK_E_EXISTS where FILE.partial is there, with PICLOCK_E_VERIFY,
 * and as the system does. Three derivations: the old set, the new, and the
 * reading back. */
int piclock_rekey_set(const char *file, const piclock_set *old_set, const piclock_limits *limits,
                      const piclock_set *new_set, const uint8_t *const *inside,
                      const piclock_cost *cost, piclock_report *report);

/* FOR TESTS. The moments just before the disk is changed. A hook is asked at
 * each, and answers 0 to let it be or an errno, with which the step then
 * fails as if the system had refused it. A hook may also not come back, to
 * end the process there. NULL takes it away. */
enum {
    PICLOCK_STEP_MAKE = 1,   /* NAME.partial is made */
    PICLOCK_STEP_WRITE,      /* bytes are written to it */
    PICLOCK_STEP_SYNC,       /* it is flushed */
    PICLOCK_STEP_CHECK,      /* it is about to be read back */
    PICLOCK_STEP_PUBLISH,    /* it is given its name */
    PICLOCK_STEP_PIECE,      /* unlock: bytes are handed to what fills the directory */
    PICLOCK_STEP_BACKUP,     /* rekey: the old header is given its name beside the file */
    PICLOCK_STEP_HEADER,     /* rekey: the new header is written over the old */
    PICLOCK_STEP_DONE,       /* rekey: the kept header is removed */
    PICLOCK_STEP_REMOVE      /* remove: something of the source is taken away */
};

typedef int (*piclock_container_hook)(void *ctx, int step);

void piclock_container_set_hook(piclock_container_hook hook, void *ctx);

#endif
