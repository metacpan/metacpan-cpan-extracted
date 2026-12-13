#ifndef RT_TEXT_H
#define RT_TEXT_H

/* Text, memory, and what went wrong: what keeping a flight takes that flying one
 * does not. */

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "rt_fixed.h"

#ifndef RT_ALLOC                    /* zeroed; whoever includes this may say */
#define RT_ALLOC(n, size)   calloc(n, size)
#define RT_AGAIN(p, size)   realloc(p, size)
#define RT_FREE(p)          free(p)
#endif

/* What went wrong, for a person. */
typedef struct { char text[320]; } rt_why;

/* Always 0, so that what fails can return it. */
static int rt_fail(rt_why *why, const char *form, ...) {
    va_list args;
    va_start(args, form);
    vsnprintf(why->text, sizeof why->text, form, args);
    va_end(args);
    return 0;
}

/* ---- text that grows --------------------------------------------------- */

typedef struct { char *text; size_t length, room; } rt_text;

static void rt_text_end(rt_text *t) { RT_FREE(t->text); memset(t, 0, sizeof *t); }

/* Room for so much more, and a nought. */
static char *rt_text_more(rt_text *t, size_t more) {
    if (t->length + more + 1 > t->room) {
        t->room = 2 * t->room + more + 256;
        t->text = (char *)RT_AGAIN(t->text, t->room);
    }
    return t->text + t->length;
}

static void rt_text_add(rt_text *t, const char *s, size_t length) {
    char *to = rt_text_more(t, length);
    memcpy(to, s, length);
    t->length += length;
    t->text[t->length] = 0;
}

static void rt_text_put(rt_text *t, const char *form, ...) {
    char line[256];
    va_list args;
    va_start(args, form);
    vsnprintf(line, sizeof line, form, args);
    va_end(args);
    rt_text_add(t, line, strlen(line));
}

/* ---- words ------------------------------------------------------------- */

/* A piece of a text that is somewhere else. */
typedef struct { const char *s; size_t length; } rt_word;

static rt_word rt_word_of(const char *s) {
    rt_word w;
    w.s = s; w.length = strlen(s);
    return w;
}

static int rt_word_is(rt_word w, const char *s) {
    return w.length == strlen(s) && !memcmp(w.s, s, w.length);
}

/* What there is before a character, taken off the front with it; all of it, when
 * there is none. Returns whether there was. */
static int rt_word_until(rt_word *from, char c, rt_word *to) {
    const char *at = from->length ? (const char *)memchr(from->s, c, from->length) : NULL;
    *to = *from;
    if (!at) { from->s += from->length; from->length = 0; return 0; }
    to->length = (size_t)(at - from->s);
    from->s = at + 1; from->length -= to->length + 1;
    return 1;
}

/* How many characters at the front are from one to another. */
static size_t rt_word_run(rt_word w, char low, char high) {
    size_t n = 0;
    while (n < w.length && w.s[n] >= low && w.s[n] <= high) n++;
    return n;
}

/* Digits and nothing else, so many at most. */
static int rt_word_count(rt_word w, size_t most, uint64_t *n) {
    size_t i;
    if (!w.length || w.length > most || rt_word_run(w, '0', '9') != w.length) return 0;
    for (*n = 0, i = 0; i < w.length; i++) *n = *n * 10 + (uint64_t)(w.s[i] - '0');
    return 1;
}

static int rt_word_letters(rt_word w) { return w.length && rt_word_run(w, 'a', 'z') == w.length; }

/* Copied to where there is so much room, when there is. */
static int rt_word_copy(rt_word w, char *to, size_t room) {
    if (w.length >= room) return 0;
    memcpy(to, w.s, w.length);
    to[w.length] = 0;
    return 1;
}

/* ---- numbers ----------------------------------------------------------- */

#define RT_NUMBER       24          /* room for one */

/* The one spelling of a number: no sign on a nought, no noughts at the end. */
static void rt_spell(rt_fx v, char *to) {
    int64_t u = rt_to_micro(v);
    uint64_t a = (uint64_t)(u < 0 ? -u : u);
    char *end;
    snprintf(to, RT_NUMBER, "%s%ld.%06ld", u < 0 ? "-" : "", (long)(a / RT_MICRO), (long)(a % RT_MICRO));
    for (end = to + strlen(to) - 1; *end == '0'; end--) *end = 0;
    if (*end == '.') *end = 0;
}

/* A hash, as sixteen digits, and back. */
static void rt_spell_hash(uint64_t h, char *to) {
    snprintf(to, RT_NUMBER, "%08lx%08lx", (unsigned long)(h >> 32), (unsigned long)(h & 0xffffffffu));
}

static int rt_read_hash(rt_word w, uint64_t *h) {
    size_t i;
    if (w.length != 16) return 0;
    for (*h = 0, i = 0; i < 16; i++) {
        char c = w.s[i];
        int n = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1;
        if (n < 0) return 0;
        *h = *h << 4 | (uint64_t)n;
    }
    return 1;
}

#endif
