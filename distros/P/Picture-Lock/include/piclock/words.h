/* words.h - what is said to a person, in one place.
 *
 * The functions that lock and unlock answer with a number and a report. A
 * person wants a sentence that names the path it is about. The module's
 * binding croaks with that sentence and the command prints it, and both get
 * it here, so that they cannot come to say different things.
 *
 * Nothing here is the engine's allocator's: a test that fails the engine's
 * requests for memory in turn must still be told what was refused. */
#ifndef PICLOCK_WORDS_H
#define PICLOCK_WORDS_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/container.h"

/* Text that grows. text is never NULL after begin and always ends with a
 * zero byte that len does not count. cut is 1 when there was no memory for
 * all of it: what is there is then the start of what was meant. */
typedef struct {
    char  *text;
    size_t len, room;
    int    cut;
    char   none[1];
} piclock_text;

void piclock_text_begin(piclock_text *t);
void piclock_text_add(piclock_text *t, const char *words);
void piclock_text_add_bytes(piclock_text *t, const void *bytes, size_t len);
void piclock_text_add_number(piclock_text *t, uint64_t number);

/* A path as it is shown: its bytes, with the ones a terminal would act on
 * written as \xHH. With slashes, a backslash is written that way too, so
 * that what is shown can be told from what was written out. */
void piclock_text_add_path(piclock_text *t, const void *path, size_t len, int slashes);
void piclock_text_free(piclock_text *t);

/* What a walk told of, kept until it is over. piclock_notes_note is a
 * piclock_tree_note, with a piclock_notes as its context. A note for which
 * there is no memory is dropped. */
typedef struct {
    int      kind, why;
    size_t   len;
    uint8_t *path;
} piclock_noted;

typedef struct {
    piclock_noted *list;
    size_t         count, room;
} piclock_notes;

void piclock_notes_begin(piclock_notes *n);
void piclock_notes_note(void *ctx, int kind, const uint8_t *path, size_t len, int why);
void piclock_notes_free(piclock_notes *n);

/* A word or two for a kind of note: "device", "many names", "left out". */
const char *piclock_note_kind(int kind);

/* What portable.h told of, kept until the whole of a file has proved sound.
 * piclock_carried_note is a piclock_portable_note, with a piclock_carried as
 * its context. A thing for which there is no memory is dropped, and lost
 * counts those. other is NULL but for two names that are one. */
typedef struct {
    int      kind;
    size_t   len, other_len;
    uint8_t *path, *other;
} piclock_carry;

typedef struct {
    piclock_carry *list;
    size_t         count, room, lost;
} piclock_carried;

void piclock_carried_begin(piclock_carried *c);
void piclock_carried_note(void *ctx, int kind, const uint8_t *path, size_t len,
                          const uint8_t *other, size_t other_len);
void piclock_carried_free(piclock_carried *c);

/* One of them as a line: its word, a colon, its path, and for two names
 * that are one the other of them after a comma. No end of line. */
void piclock_carry_says(piclock_text *out, const piclock_carry *one);

/* The sentence for what piclock_lock, piclock_unlock, piclock_verify or
 * piclock_rekey refused. why is errno as it was when they answered and
 * why_said the system's words for it, which are the caller's to get: the
 * module and the command do not ask the system the same way. source, file
 * and to are the names the call was given, and any may be NULL. memory_kib
 * is what a new header asked for, or 0. Adds to out. */
void piclock_refusal_says(piclock_text *out, int code, int why, const char *why_said,
                          const piclock_report *report, const piclock_notes *notes,
                          const char *source, const char *file, const char *to,
                          unsigned long memory_kib);

/* The sentence for what an unlock that went well could not give back as it
 * was: the times this system's clock cannot hold, with the paths they were
 * told by. Adds nothing where report->times is 0. */
void piclock_times_say(piclock_text *out, const piclock_report *report, const piclock_notes *notes);

#endif
