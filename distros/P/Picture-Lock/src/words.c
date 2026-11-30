#include "piclock/words.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include "piclock/piclock.h"
#include "piclock/portable.h"

/* ---- text that grows ------------------------------------------------------ */

void piclock_text_begin(piclock_text *t)
{
    t->none[0] = '\0';
    t->text    = t->none;
    t->len     = 0;
    t->room    = 0;
    t->cut     = 0;
}

void piclock_text_add_bytes(piclock_text *t, const void *bytes, size_t len)
{
    char *grown;
    size_t room;

    if (t->cut || !len)
        return;
    if (len >= t->room - t->len) {
        room  = (t->len + len) * 2 + 64;
        grown = (char *)realloc(t->room ? t->text : NULL, room);
        if (!grown) {
            t->cut = 1;
            return;
        }
        if (!t->room)
            grown[0] = '\0';
        t->text = grown;
        t->room = room;
    }
    memcpy(t->text + t->len, bytes, len);
    t->len += len;
    t->text[t->len] = '\0';
}

void piclock_text_add(piclock_text *t, const char *words)
{
    piclock_text_add_bytes(t, words, strlen(words));
}

void piclock_text_add_number(piclock_text *t, uint64_t number)
{
    char digits[20];
    size_t count = 0;

    do {
        digits[sizeof digits - ++count] = (char)('0' + number % 10);
        number /= 10;
    } while (number);
    piclock_text_add_bytes(t, digits + sizeof digits - count, count);
}

void piclock_text_add_path(piclock_text *t, const void *path, size_t len, int slashes)
{
    static const char hex[] = "0123456789abcdef";
    const unsigned char *p = (const unsigned char *)path;
    char written[4];
    size_t i, from = 0;

    written[0] = '\\';
    written[1] = 'x';
    for (i = 0; i < len; i++) {
        if (p[i] >= 0x20 && p[i] != 0x7F && !(slashes && p[i] == '\\'))
            continue;
        piclock_text_add_bytes(t, p + from, i - from);
        written[2] = hex[p[i] >> 4];
        written[3] = hex[p[i] & 15];
        piclock_text_add_bytes(t, written, sizeof written);
        from = i + 1;
    }
    piclock_text_add_bytes(t, p + from, len - from);
}

void piclock_text_free(piclock_text *t)
{
    if (t->room)
        free(t->text);
    piclock_text_begin(t);
}

/* ---- what a walk told of -------------------------------------------------- */

void piclock_notes_begin(piclock_notes *n)
{
    n->list  = NULL;
    n->count = 0;
    n->room  = 0;
}

void piclock_notes_note(void *ctx, int kind, const uint8_t *path, size_t len, int why)
{
    piclock_notes *n = (piclock_notes *)ctx;
    piclock_noted *grown;

    if (n->count == n->room) {
        grown = (piclock_noted *)realloc(n->list, (n->room * 2 + 16) * sizeof *grown);
        if (!grown)
            return;
        n->list = grown;
        n->room = n->room * 2 + 16;
    }
    n->list[n->count].path = (uint8_t *)malloc(len ? len : 1);
    if (!n->list[n->count].path)
        return;
    if (len)
        memcpy(n->list[n->count].path, path, len);
    n->list[n->count].kind = kind;
    n->list[n->count].why  = why;
    n->list[n->count].len  = len;
    n->count++;
}

void piclock_notes_free(piclock_notes *n)
{
    size_t i;

    for (i = 0; i < n->count; i++)
        free(n->list[i].path);
    free(n->list);
    piclock_notes_begin(n);
}

const char *piclock_note_kind(int kind)
{
    switch (kind) {
    case PICLOCK_NOTE_DEVICE:       return "device";
    case PICLOCK_NOTE_SOCKET:       return "socket";
    case PICLOCK_NOTE_PIPE:         return "pipe";
    case PICLOCK_NOTE_UNREADABLE:   return "unreadable";
    case PICLOCK_NOTE_NAME:         return "name";
    case PICLOCK_NOTE_DEEP:         return "deep";
    case PICLOCK_NOTE_TARGET:       return "target";
    case PICLOCK_NOTE_CHANGED:      return "changed";
    case PICLOCK_NOTE_MANY_NAMES:   return "many names";
    case PICLOCK_NOTE_LEFT_OUT:     return "left out";
    case PICLOCK_NOTE_TIME:         return "time";
    case PICLOCK_NOTE_COLLIDED:     return "collided";
    case PICLOCK_NOTE_KEPT_CHANGED: return "kept, not what was locked";
    case PICLOCK_NOTE_KEPT_HOLDING: return "kept, not empty";
    case PICLOCK_NOTE_UNHELD:       return "name";
    case PICLOCK_NOTE_UNLINKED:     return "link";
    default:                        return "other";
    }
}

/* ---- what will not carry to another system ---------------------------------- */

void piclock_carried_begin(piclock_carried *c)
{
    c->list  = NULL;
    c->count = 0;
    c->room  = 0;
    c->lost  = 0;
}

static uint8_t *bytes_kept(const uint8_t *bytes, size_t len)
{
    uint8_t *kept = (uint8_t *)malloc(len ? len : 1);

    if (kept && len)
        memcpy(kept, bytes, len);
    return kept;
}

void piclock_carried_note(void *ctx, int kind, const uint8_t *path, size_t len,
                          const uint8_t *other, size_t other_len)
{
    piclock_carried *c = (piclock_carried *)ctx;
    piclock_carry *grown, *one;

    if (c->count == c->room) {
        grown = (piclock_carry *)realloc(c->list, (c->room * 2 + 16) * sizeof *grown);
        if (!grown) {
            c->lost++;
            return;
        }
        c->list = grown;
        c->room = c->room * 2 + 16;
    }
    one = c->list + c->count;
    one->kind      = kind;
    one->len       = len;
    one->other_len = other ? other_len : 0;
    one->path      = bytes_kept(path, len);
    one->other     = other ? bytes_kept(other, other_len) : NULL;
    if (!one->path || (other && !one->other)) {
        free(one->path);
        free(one->other);
        c->lost++;
        return;
    }
    c->count++;
}

void piclock_carried_free(piclock_carried *c)
{
    size_t i;

    for (i = 0; i < c->count; i++) {
        free(c->list[i].path);
        free(c->list[i].other);
    }
    free(c->list);
    piclock_carried_begin(c);
}

void piclock_carry_says(piclock_text *out, const piclock_carry *one)
{
    piclock_text_add(out, piclock_portable_word(one->kind));
    piclock_text_add(out, ": ");
    if (one->len)
        piclock_text_add_path(out, one->path, one->len, 1);
    else
        piclock_text_add(out, ".");
    if (one->other) {
        piclock_text_add(out, ", ");
        piclock_text_add_path(out, one->other, one->other_len, 1);
    }
}

/* ---- the sentence for a refusal ------------------------------------------- */

void piclock_refusal_says(piclock_text *out, int code, int why, const char *why_said,
                          const piclock_report *report, const piclock_notes *notes,
                          const char *source, const char *file, const char *to,
                          unsigned long memory_kib)
{
    const char *about = report->at == PICLOCK_AT_SOURCE ? source
                      : report->at == PICLOCK_AT_FILE || report->at == PICLOCK_AT_BACKUP ? file : to;
    size_t i, shown = 0;

    if (!about)
        about = "";
    switch (code) {
    case PICLOCK_E_EXISTS:
        piclock_text_add_path(out, about, strlen(about), 0);
        piclock_text_add(out, report->at == PICLOCK_AT_PARTIAL
                         ? ".partial is there: a run that did not finish left it. Look at it, and remove it"
                         : " is there already");
        break;
    case PICLOCK_E_FILE:
        piclock_text_add(out, why == ENOSYS ? "this build cannot do that with "
                            : report->at == PICLOCK_AT_SOURCE || report->at == PICLOCK_AT_FILE ? "cannot read "
                            : report->at == PICLOCK_AT_TARGET ? "cannot make " : "cannot write ");
        piclock_text_add_path(out, about, strlen(about), 0);
        if (report->at == PICLOCK_AT_PARTIAL)
            piclock_text_add(out, ".partial");
        if (report->at == PICLOCK_AT_BACKUP)
            piclock_text_add(out, ".header-backup");
        piclock_text_add(out, ": ");
        piclock_text_add(out, why_said ? why_said : "");
        break;
    case PICLOCK_E_TREE:
    case PICLOCK_E_CHANGED:
    case PICLOCK_E_COLLISION:
    case PICLOCK_E_NAME:
    case PICLOCK_E_LINK:
        piclock_text_add(out, piclock_error_message(code));
        for (i = 0; notes && i < notes->count; i++) {
            if (notes->list[i].kind >= PICLOCK_NOTE_MANY_NAMES && notes->list[i].kind != PICLOCK_NOTE_COLLIDED
                && notes->list[i].kind != PICLOCK_NOTE_UNHELD && notes->list[i].kind != PICLOCK_NOTE_UNLINKED)
                continue;
            if (shown == 20) {
                piclock_text_add(out, ", and more");
                break;
            }
            piclock_text_add(out, shown ? ", " : ": ");
            if (code == PICLOCK_E_TREE) {
                piclock_text_add(out, piclock_note_kind(notes->list[i].kind));
                piclock_text_add(out, " ");
            }
            piclock_text_add_path(out, notes->list[i].path, notes->list[i].len, 0);
            shown++;
        }
        break;
    case PICLOCK_E_VERIFY:
        piclock_text_add(out, piclock_error_message(code));
        if (report->inner != PICLOCK_OK) {
            piclock_text_add(out, " (");
            piclock_text_add(out, piclock_error_message(report->inner));
            piclock_text_add(out, ")");
        }
        break;
    case PICLOCK_E_MEMORY:
        if (memory_kib) {
            piclock_text_add_number(out, memory_kib);
            piclock_text_add(out, " KiB of memory is needed and could not be had");
        } else {
            piclock_text_add(out, piclock_error_message(code));
        }
        break;
    default:
        if (code == PICLOCK_E_DAMAGED && report->in_chunks) {
            piclock_text_add(out, "damaged at chunk ");
            piclock_text_add_number(out, report->chunk);
        } else if (report->in_chunks) {
            piclock_text_add(out, piclock_error_message(code));
            piclock_text_add(out, ", at chunk ");
            piclock_text_add_number(out, report->chunk);
        } else {
            piclock_text_add(out, piclock_error_message(code));
        }
        break;
    }
}

/* ---- what went well, but not wholly ---------------------------------------- */

void piclock_times_say(piclock_text *out, const piclock_report *report, const piclock_notes *notes)
{
    size_t i, shown = 0;

    if (!report->times)
        return;
    if (report->holds == PICLOCK_HOLDS_FILE) {
        piclock_text_add(out, "the file's time is past what this system's clock holds, and was set to the nearest it does");
        return;
    }
    piclock_text_add_number(out, report->times);
    piclock_text_add(out, report->times == 1 ? " time is past what this system's clock holds, and was set to the nearest it does"
                                             : " times are past what this system's clock holds, and each was set to the nearest it does");
    for (i = 0; notes && i < notes->count; i++) {
        if (notes->list[i].kind != PICLOCK_NOTE_TIME)
            continue;
        if (shown == 20) {
            piclock_text_add(out, ", and more");
            break;
        }
        piclock_text_add(out, shown ? ", " : ": ");
        if (notes->list[i].len)
            piclock_text_add_path(out, notes->list[i].path, notes->list[i].len, 0);
        else
            piclock_text_add(out, ".");
        shown++;
    }
}
