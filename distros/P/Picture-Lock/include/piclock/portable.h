/* portable.h - what a tree holds that another system will not take.
 *
 * A locked file opens wherever this builds, and what is in it is then made
 * on that system's disk, by that disk's rules. A Mac takes Readme and README
 * for one name. Windows has no name that ends in a dot. A machine whose
 * clock is 32 bits has no year 2040. None of that is in the locked file,
 * which keeps a name as the bytes it was and a time as it was, and none of
 * it shows on a system that has other rules.
 *
 * So this looks at the entries of a tree and says what each would meet
 * somewhere else. It reads names and numbers, touches no disk, and says the
 * same on every system. It is asked for. Nothing is refused for what it
 * tells of, and a tree that will only ever be opened where it was locked
 * need not care.
 *
 * It cannot promise that a tree it says nothing about opens everywhere: a
 * disk may keep less of a time than a clock holds, or have a table of
 * letters of its own. What it tells of is what is known to be met. */
#ifndef PICLOCK_PORTABLE_H
#define PICLOCK_PORTABLE_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/archive.h"

/* What is told of an entry. */
enum {
    PICLOCK_PORTABLE_SAME = 1,      /* it and another are one name where capital and small letters, or
                                       two ways of writing an accented letter, are not told apart */
    PICLOCK_PORTABLE_BYTES,         /* its name is not UTF-8 */
    PICLOCK_PORTABLE_CHARACTER,     /* its name has a character Windows allows in no name */
    PICLOCK_PORTABLE_ENDING,        /* its name ends in a dot or a space */
    PICLOCK_PORTABLE_DEVICE,        /* its name is one Windows keeps for a device */
    PICLOCK_PORTABLE_LONG,          /* its path is longer than Windows opens without long paths */
    PICLOCK_PORTABLE_LINK,          /* it is a link */
    PICLOCK_PORTABLE_TIME           /* its time is one a clock of 32 bits cannot hold */
};

/* Told once for each thing found, with the path of the entry. other is the
 * path of the entry it is one name with, for PICLOCK_PORTABLE_SAME, and
 * NULL for the rest. The earlier of two in the tree is other. */
typedef void (*piclock_portable_note)(void *ctx, int kind, const uint8_t *path, size_t path_len,
                                      const uint8_t *other, size_t other_len);

typedef struct piclock_portable piclock_portable;

/* begin, then every entry of a tree in the order a locked file has them,
 * then end, which says how many things were told in all. Two names that are
 * one are told when the directory they are in has had its last entry, so
 * some are told by end. free may be called at any time. It holds the names
 * of the directories it is inside and of what is in them, and wipes them.
 *
 * PICLOCK_E_MEMORY, and PICLOCK_E_ARCHIVE for entries that are not in the
 * order of a tree, which a reader of archive.h never hands on. */
int  piclock_portable_begin(piclock_portable **made, piclock_portable_note note, void *ctx);
int  piclock_portable_entry(piclock_portable *p, const piclock_tree_entry *entry);
int  piclock_portable_end(piclock_portable *p, uint64_t *told);
void piclock_portable_free(piclock_portable *p);

/* One file, which is in no tree: the name it kept, name_len bytes of it or
 * none, and its time, each looked at as an entry's is and told by the name.
 * PICLOCK_E_MEMORY, and otherwise PICLOCK_OK. */
int piclock_portable_file(const uint8_t *name, size_t name_len, int64_t seconds,
                          piclock_portable_note note, void *ctx);

/* A word for a kind, "same" or "link", and the sentence that says what it
 * means. Neither is NULL. */
const char *piclock_portable_word(int kind);
const char *piclock_portable_means(int kind);

/* ---- the rules one at a time --------------------------------------------- */

/* The form of a name in which two names are equal exactly when a disk that
 * does not tell capital from small letters, or one spelling of an accented
 * letter from another, takes them for one: every letter taken apart into
 * its base and its marks, each folded to one case, and taken apart again.
 * It is what Unicode calls canonical caseless matching, and it is what APFS
 * does. Windows has a table of its own that differs from it for a few
 * letters.
 *
 * 1 with *folded the caller's to give to piclock_free. 0 for a name that is
 * not UTF-8, whose form is then a byte no UTF-8 has and the name as it is,
 * so that it is one name with nothing but itself. -1 for no memory. */
int piclock_name_folded(const uint8_t *name, size_t len, uint8_t **folded, size_t *folded_len);

/* Why Windows cannot hold a name: 0, or PICLOCK_PORTABLE_CHARACTER, _ENDING
 * or _DEVICE. A name here is one component of a path, and a backslash in it
 * is a character Windows does not allow. */
int piclock_name_windows(const uint8_t *name, size_t len);

/* 1 where a clock that counts seconds in 32 bits holds this time. */
int piclock_time_small(int64_t seconds);

/* The version of Unicode the tables are of, as "16.0.0". */
const char *piclock_portable_unicode(void);

#endif
