#ifndef RT_RECORD_H
#define RT_RECORD_H

/* A record: a flight written down. The seed, what was given of the start, what was
 * put in and when, how it came out, and enough hashes to say where another one
 * parts from it. Read, it is believed in nothing but its form: what it says may be
 * set is found out by flying it. */

#include <errno.h>
#include "rt_run.h"

#define RT_FORMAT       1
#define RT_WORD         16          /* room for a name */
#define RT_FIELDS       32          /* of a start, at most */

typedef struct { char name[RT_WORD], text[RT_NUMBER]; } rt_field_text;
typedef struct { int frame; char name[RT_WORD], text[RT_NUMBER]; } rt_entry;

typedef struct {
    uint64_t engine, seed, hash;
    int      has_engine, has_seed, has_hash;
    char     vehicle[RT_WORD];              /* empty for the first type */
    int      dims;
    rt_field_text start[RT_FIELDS];
    int      starts, frames;
    rt_entry *inputs;
    rt_check *checks;
    int      entries, room, checked, space;
    char     outcome[RT_WORD];
} rt_record;

static rt_record *rt_record_new(void) {
    rt_record *r = (rt_record *)RT_ALLOC(1, sizeof *r);
    r->dims = 2;
    return r;
}

static void rt_record_free(rt_record *r) {
    RT_FREE(r->inputs);
    RT_FREE(r->checks);
    RT_FREE(r);
}

static rt_entry *rt_record_entry(rt_record *r) {
    if (r->entries == r->room) {
        r->room = 2 * r->room + 16;
        r->inputs = (rt_entry *)RT_AGAIN(r->inputs, r->room * sizeof *r->inputs);
    }
    return r->inputs + r->entries++;
}

static rt_check *rt_record_check(rt_record *r) {
    if (r->checked == r->space) {
        r->space = 2 * r->space + 16;
        r->checks = (rt_check *)RT_AGAIN(r->checks, r->space * sizeof *r->checks);
    }
    return r->checks + r->checked++;
}

static rt_record *rt_record_copy(const rt_record *from) {
    rt_record *r = rt_record_new();
    int i;
    *r = *from;
    r->inputs = NULL; r->checks = NULL;
    r->entries = r->room = r->checked = r->space = 0;
    for (i = 0; i < from->entries; i++) *rt_record_entry(r) = from->inputs[i];
    for (i = 0; i < from->checked; i++) *rt_record_check(r) = from->checks[i];
    return r;
}

/* Names in order, so that the same start is written one way. */
static void rt_record_sort(rt_record *r) {
    int i, j;
    for (i = 1; i < r->starts; i++) {
        rt_field_text f = r->start[i];
        for (j = i; j > 0 && strcmp(r->start[j - 1].name, f.name) > 0; j--) r->start[j] = r->start[j - 1];
        r->start[j] = f;
    }
}

/* The record of a run, as far as it has been flown. */
static rt_record *rt_record_of(const rt_run *run) {
    const rt_model *m = run->f.v.m;
    rt_record *r = rt_record_new();
    int i;
    r->engine = RT_ENGINE; r->seed = run->f.seed; r->hash = run->f.hash;
    r->has_engine = r->has_seed = r->has_hash = 1;
    r->dims = run->f.v.dims;
    if (m != rt_models) strcpy(r->vehicle, m->name);
    for (i = 0; i < RT_START; i++)
        if (run->given[i][0]) {
            strcpy(r->start[r->starts].name, rt_settings[i].name);
            strcpy(r->start[r->starts++].text, run->given[i]);
        }
    rt_record_sort(r);
    for (i = 0; i < run->puts; i++) {
        rt_entry *e = rt_record_entry(r);
        e->frame = run->log[i].frame;
        strcpy(e->name, rt_inputs[run->log[i].kind].name);
        strcpy(e->text, run->log[i].text);
    }
    for (i = 0; i < run->checked; i++) *rt_record_check(r) = run->checks[i];
    r->frames = run->f.frame;
    strcpy(r->outcome, rt_outcomes[run->f.outcome]);
    return r;
}

/* ---- as text ----------------------------------------------------------- */

static void rt_record_text(const rt_record *r, rt_text *t) {
    char hash[RT_NUMBER];
    int i;
    rt_text_put(t, "rocket-touchdown %d\nengine %lu\nseed %lu\n", RT_FORMAT,
                (unsigned long)r->engine, (unsigned long)r->seed);
    if (r->vehicle[0]) rt_text_put(t, "vehicle %s\n", r->vehicle);
    if (r->dims == 3) rt_text_put(t, "dimensions 3\n");
    for (i = 0; i < r->starts; i++) rt_text_put(t, "start %s %s\n", r->start[i].name, r->start[i].text);
    for (i = 0; i < r->entries; i++)
        rt_text_put(t, "input %d %s %s\n", r->inputs[i].frame, r->inputs[i].name, r->inputs[i].text);
    for (i = 0; i < r->checked; i++) {
        rt_spell_hash(r->checks[i].hash, hash);
        rt_text_put(t, "check %d %s\n", r->checks[i].frame, hash);
    }
    rt_spell_hash(r->hash, hash);
    rt_text_put(t, "end %d %s %s\n", r->frames, r->outcome, hash);
}

/* A number as a record has it: digits, and digits after a point if there is one. */
static int rt_numeral(rt_word w) {
    size_t n;
    if (w.length && *w.s == '-') { w.s++; w.length--; }
    n = rt_word_run(w, '0', '9');
    if (!n || n == w.length) return n != 0;
    if (w.s[n] != '.') return 0;
    w.s += n + 1; w.length -= n + 1;
    return w.length && rt_word_run(w, '0', '9') == w.length;
}

static int rt_record_frame(rt_word w, int *frame) {
    uint64_t n;
    if (!rt_word_count(w, 9, &n)) return 0;
    *frame = (int)n;
    return 1;
}

/* A line, as words. Returns 0, with a sentence when it is one of its own. */
static int rt_record_line(rt_record *r, rt_word *w, int words, rt_why *why) {
    int second = rt_word_is(w[0], "engine") ? r->has_engine : rt_word_is(w[0], "seed") ? r->has_seed : 0;
    int i;
    if (words == 2 && (rt_word_is(w[0], "engine") || rt_word_is(w[0], "seed"))) {
        uint64_t n;
        if (!rt_word_count(w[1], RT_SEED_DIGITS, &n)) return 0;
        if (second) return rt_fail(why, "a second %.*s", (int)w[0].length, w[0].s);
        if (rt_word_is(w[0], "engine")) { r->engine = n; r->has_engine = 1; }
        else { r->seed = n; r->has_seed = 1; }
        return 1;
    }
    if (words == 2 && rt_word_is(w[0], "vehicle") && rt_word_letters(w[1])) {
        if (r->vehicle[0]) return rt_fail(why, "a second vehicle");
        return rt_word_copy(w[1], r->vehicle, RT_WORD);
    }
    if (words == 2 && rt_word_is(w[0], "dimensions") && (rt_word_is(w[1], "2") || rt_word_is(w[1], "3"))) {
        r->dims = w[1].s[0] - '0';
        return 1;
    }
    if (words == 3 && rt_word_is(w[0], "start") && rt_word_letters(w[1]) && rt_numeral(w[2])) {
        for (i = 0; i < r->starts; i++)
            if (rt_word_is(w[1], r->start[i].name))
                return rt_fail(why, "a second %s", r->start[i].name);
        if (r->starts == RT_FIELDS) return 0;
        r->starts++;
        return rt_word_copy(w[1], r->start[i].name, RT_WORD) && rt_word_copy(w[2], r->start[i].text, RT_NUMBER);
    }
    if (words == 4 && rt_word_is(w[0], "input") && rt_word_letters(w[2]) && rt_numeral(w[3])) {
        rt_entry e;
        if (!rt_record_frame(w[1], &e.frame) || !rt_word_copy(w[2], e.name, RT_WORD)
            || !rt_word_copy(w[3], e.text, RT_NUMBER)) return 0;
        *rt_record_entry(r) = e;
        return 1;
    }
    if (words == 3 && rt_word_is(w[0], "check")) {
        rt_check c;
        if (!rt_record_frame(w[1], &c.frame) || !rt_read_hash(w[2], &c.hash)) return 0;
        *rt_record_check(r) = c;
        return 1;
    }
    if (words == 4 && rt_word_is(w[0], "end") && rt_word_letters(w[2]))
        return r->has_hash = rt_record_frame(w[1], &r->frames) && rt_read_hash(w[3], &r->hash)
                          && rt_word_copy(w[2], r->outcome, RT_WORD);
    return 0;
}

/* What every record has to be, however it was written down. */
static int rt_record_whole(const rt_record *r, rt_why *why) {
    int i, last = 0;
    if (!r->has_engine || !r->has_seed || !r->has_hash)
        return rt_fail(why, "the record has no %s", !r->has_engine ? "engine" : !r->has_seed ? "seed" : "hash");
    for (i = 0; i < r->entries; i++) {
        if (r->inputs[i].frame < last)
            return rt_fail(why, "the input at frame %d is out of order", r->inputs[i].frame);
        last = r->inputs[i].frame;
    }
    if (last > r->frames) return rt_fail(why, "the input at frame %d is after the end", last);
    return 1;
}

static rt_record *rt_record_parse(const char *s, size_t length, rt_why *why) {
    rt_record *r = rt_record_new();
    rt_word text, line;
    uint64_t form;
    int at, good = 1;
    text.s = s; text.length = length;
    for (at = 1; good && (text.length || at == 1); at++) {
        rt_word w[5];
        rt_why own;
        int words = 0;
        own.text[0] = 0;
        rt_word_until(&text, '\n', &line);
        if (line.length && line.s[line.length - 1] == '\r') line.length--;
        if (at == 1) {
            rt_word first;
            rt_word_until(&line, ' ', &first);
            if (!rt_word_is(first, "rocket-touchdown") || !rt_word_count(line, 18, &form))
                good = rt_fail(why, "line 1: this is not a flight");
            else if (form > RT_FORMAT)
                good = rt_fail(why, "line 1: format %lu is newer than this Rocket::Touchdown", (unsigned long)form);
            continue;
        }
        if (!line.length) continue;
        while (words < 4 && rt_word_until(&line, ' ', w + words)) words++;
        if (words < 4) words++;             /* the last, which has nothing after it */
        else { w[4] = line; words = 5; }
        if (r->has_hash) good = rt_fail(why, "line %d: there is something after the end", at);
        else if (!rt_record_line(r, w, words, &own))
            good = rt_fail(why, "line %d: %s", at, own.text[0] ? own.text : "this is not understood");
    }
    if (good && rt_record_whole(r, why)) {
        rt_record_sort(r);
        return r;
    }
    rt_record_free(r);
    return NULL;
}

/* ---- as a link --------------------------------------------------------- */

/* Only characters that mean nothing in a URL. */
static void rt_record_link(const rt_record *r, rt_text *t) {
    char hash[RT_NUMBER];
    int i;
    rt_text_put(t, "%d~%lu~%lu", RT_FORMAT, (unsigned long)r->engine, (unsigned long)r->seed);
    if (r->vehicle[0]) rt_text_put(t, "_%s", r->vehicle);
    if (r->dims == 3) rt_text_put(t, "_3d");
    rt_text_put(t, "~");
    for (i = 0; i < r->starts; i++)
        rt_text_put(t, "%s%s%s", i ? "_" : "", r->start[i].name, r->start[i].text);
    rt_text_put(t, "~");
    for (i = 0; i < r->entries; i++)
        rt_text_put(t, "%s%d%s%s", i ? "_" : "", r->inputs[i].frame, r->inputs[i].name, r->inputs[i].text);
    rt_spell_hash(r->hash, hash);
    rt_text_put(t, "~%d%s~%s", r->frames, r->outcome, hash);
}

/* The front of a word that is letters, or digits, taken off it. */
static rt_word rt_word_take(rt_word *from, char low, char high) {
    rt_word w = *from;
    w.length = rt_word_run(w, low, high);
    from->s += w.length; from->length -= w.length;
    return w;
}

/* A line for each piece of a part of a link. */
static void rt_link_part(rt_text *t, const char *what, rt_word part, int framed) {
    while (part.length) {
        rt_word piece, frame, name;
        rt_word_until(&part, '_', &piece);
        frame = rt_word_take(&piece, '0', framed ? '9' : '/');
        name = rt_word_take(&piece, 'a', 'z');
        rt_text_add(t, what, strlen(what));
        if (framed) { rt_text_add(t, " ", 1); rt_text_add(t, frame.s, frame.length); }
        rt_text_add(t, " ", 1); rt_text_add(t, name.s, name.length);
        rt_text_add(t, " ", 1); rt_text_add(t, piece.s, piece.length);
        rt_text_add(t, "\n", 1);
    }
}

/* A link is a record's lines with the words run together. */
static rt_record *rt_record_from_link(const char *s, size_t length, rt_why *why) {
    rt_record *r = NULL;
    rt_text t = { NULL, 0, 0 };
    rt_word link, part[7], piece, frames;
    int n = 0, good = 1;
    link.s = s; link.length = length;
    while (n < 6 && rt_word_until(&link, '~', part + n)) n++;
    if (n == 6) {
        part[6] = link;
        rt_text_put(&t, "rocket-touchdown ");
        rt_text_add(&t, part[0].s, part[0].length);
        rt_text_put(&t, "\nengine ");
        rt_text_add(&t, part[1].s, part[1].length);
        rt_word_until(&part[2], '_', &piece);
        rt_text_put(&t, "\nseed ");
        rt_text_add(&t, piece.s, piece.length);
        rt_text_put(&t, "\n");
        while (part[2].length) {
            rt_word_until(&part[2], '_', &piece);
            if (rt_word_is(piece, "3d")) rt_text_put(&t, "dimensions 3\n");
            else {
                rt_text_put(&t, "vehicle ");
                rt_text_add(&t, piece.s, piece.length);
                rt_text_put(&t, "\n");
            }
        }
        rt_link_part(&t, "start", part[3], 0);
        rt_link_part(&t, "input", part[4], 1);
        frames = rt_word_take(&part[5], '0', '9');
        rt_text_put(&t, "end ");
        rt_text_add(&t, frames.s, frames.length);
        rt_text_add(&t, " ", 1); rt_text_add(&t, part[5].s, part[5].length);
        rt_text_add(&t, " ", 1); rt_text_add(&t, part[6].s, part[6].length);
        good = !memchr(s, '\n', length);
        if (good) r = rt_record_parse(t.text, t.length, why);
    }
    if (!r) rt_fail(why, "this is not a link to a flight");
    rt_text_end(&t);
    return r;
}

/* ---- in a file --------------------------------------------------------- */

static int rt_record_save(const rt_record *r, const char *file, rt_why *why) {
    rt_text t = { NULL, 0, 0 };
    FILE *to = fopen(file, "wb");
    int good;
    if (!to) return rt_fail(why, "cannot write %s: %s", file, strerror(errno));
    rt_record_text(r, &t);
    good = fwrite(t.text, 1, t.length, to) == t.length;
    good = !fclose(to) && good;
    rt_text_end(&t);
    return good ? 1 : rt_fail(why, "cannot write %s: %s", file, strerror(errno));
}

static rt_record *rt_record_load(const char *file, rt_why *why) {
    rt_text t = { NULL, 0, 0 };
    rt_why own;
    rt_record *r;
    FILE *from = fopen(file, "rb");
    size_t n;
    if (!from) { rt_fail(why, "cannot read %s: %s", file, strerror(errno)); return NULL; }
    while ((n = fread(rt_text_more(&t, 4096), 1, 4096, from)) > 0) t.length += n;
    fclose(from);
    r = rt_record_parse(t.text, t.length, &own);
    rt_text_end(&t);
    if (!r) rt_fail(why, "%.*s: %s", 200, file, own.text);
    return r;
}

/* ---- flown again ------------------------------------------------------- */

/* The flight it was, not begun. */
static rt_run *rt_record_begin(const rt_record *r, rt_why *why) {
    rt_setting set[RT_FIELDS];
    const rt_model *m = r->vehicle[0] ? rt_model_named(r->vehicle, strlen(r->vehicle)) : rt_models;
    int i;
    if (r->engine != RT_ENGINE) {
        rt_fail(why, "this flight was flown by engine %lu, and this is engine %d", (unsigned long)r->engine, RT_ENGINE);
        return NULL;
    }
    if (!m) { rt_fail(why, "there is no %s to fly", r->vehicle); return NULL; }
    for (i = 0; i < r->starts; i++) {
        set[i].name = rt_word_of(r->start[i].name);
        set[i].text = rt_word_of(r->start[i].text);
    }
    return rt_run_new(m, r->dims, r->seed, set, r->starts, why);
}

static int rt_record_put(const rt_record *r, int i, rt_run *run, rt_why *why) {
    return rt_run_input(run, rt_word_of(r->inputs[i].name), rt_word_of(r->inputs[i].text), why);
}

/* As far as a frame, or to its end. What was put in at the frame asked for is not in
 * yet, unless that was the last. */
static rt_run *rt_record_replay(const rt_record *r, int to, rt_why *why) {
    rt_run *run = rt_record_begin(r, why);
    int i;
    if (!run) return NULL;
    if (to > r->frames) to = r->frames;
    for (i = 0; i < r->entries; i++) {
        int at = r->inputs[i].frame;
        if (at > to || (at == to && to < r->frames)) break;
        rt_run_frames(run, at - run->f.frame);
        if (!rt_record_put(r, i, run, why)) { rt_run_drop(run); return NULL; }
    }
    rt_run_frames(run, to - run->f.frame);
    return run;
}

/* Whether a run is this one, and its outcome or what is wrong. */
static int rt_record_compare(const rt_record *r, const rt_run *run, rt_why *says) {
    int i, j;
    for (i = 0; i < r->checked; i++) {
        for (j = 0; j < run->checked && run->checks[j].frame != r->checks[i].frame; j++) continue;
        if (j == run->checked || run->checks[j].hash != r->checks[i].hash)
            return rt_fail(says, "it is another flight by frame %d", r->checks[i].frame);
    }
    if (run->f.frame != r->frames || run->f.hash != r->hash)
        return rt_fail(says, "it is another flight by frame %d", r->frames);
    if (strcmp(rt_outcomes[run->f.outcome], r->outcome))
        return rt_fail(says, "it was %s, not %s", rt_outcomes[run->f.outcome], r->outcome);
    rt_fail(says, "%s", r->outcome);
    return 1;
}

static int rt_record_verify(const rt_record *r, rt_why *says) {
    rt_run *run = rt_record_replay(r, r->frames, says);
    int same;
    if (!run) return 0;
    same = rt_record_compare(r, run, says);
    rt_run_drop(run);
    return same;
}

#endif
