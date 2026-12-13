#ifndef RT_RUN_H
#define RT_RUN_H

/* A run: a flight, what was given of its start, what was put into it and when, and
 * its fingerprint every so often. All there is to know of it, and counted, since a
 * session and a view may hold the one that somebody else does. */

#include "rt_names.h"

#define RT_EVERY        320         /* frames between the hashes kept */
#define RT_SEED_DIGITS  18

typedef struct { int frame, kind; char text[RT_NUMBER]; } rt_put;
typedef struct { int frame; uint64_t hash; } rt_check;

typedef struct {
    int       refs;
    rt_flight f;
    char      given[RT_START][RT_NUMBER];   /* empty when it is the seed's */
    rt_put   *log;
    rt_check *checks;
    int       puts, room, checked, space;
} rt_run;

/* Something to set, before the flight there is. */
typedef struct { rt_word name, text; } rt_setting;

static rt_run *rt_run_hold(rt_run *r) { r->refs++; return r; }

static void rt_run_drop(rt_run *r) {
    if (--r->refs) return;
    RT_FREE(r->log);
    RT_FREE(r->checks);
    RT_FREE(r);
}

/* A flight that has not begun, or nothing and a sentence. */
static rt_run *rt_run_new(const rt_model *m, int dims, uint64_t seed,
                          const rt_setting *set, int n, rt_why *why) {
    rt_fx start[RT_START];
    rt_run *r = (rt_run *)RT_ALLOC(1, sizeof *r);
    int i;
    r->refs = 1;
    rt_start_of(m, seed, start);
    for (i = 0; i < n; i++) {
        char spelt[RT_NUMBER];
        rt_fx value;
        int which = rt_given(rt_settings, rt_settings_of(dims), m, set[i].name, set[i].text,
                             &value, spelt, why);
        if (which < 0) { rt_run_drop(r); return NULL; }
        start[which] = value;
        memcpy(r->given[which], spelt, sizeof spelt);
    }
    rt_flight_begin(&r->f, m, dims, seed, start);
    return r;
}

/* The same one, from the start and with nothing put in. */
static rt_run *rt_run_again(const rt_run *from) {
    rt_run *r = (rt_run *)RT_ALLOC(1, sizeof *r);
    r->refs = 1;
    memcpy(r->given, from->given, sizeof r->given);
    rt_flight_begin(&r->f, from->f.v.m, from->f.v.dims, from->f.seed, from->f.start);
    return r;
}

static int rt_run_input(rt_run *r, rt_word name, rt_word text, rt_why *why) {
    rt_put put;
    rt_fx value;
    if (r->f.outcome) return rt_fail(why, "the flight is over");
    put.frame = r->f.frame;
    put.kind = rt_given(rt_inputs, rt_inputs_of(r->f.v.dims), r->f.v.m, name, text, &value, put.text, why);
    if (put.kind < 0) return 0;
    rt_flight_input(&r->f, put.kind, value);
    if (r->puts == r->room) {
        r->room = 2 * r->room + 16;
        r->log = (rt_put *)RT_AGAIN(r->log, r->room * sizeof *r->log);
    }
    r->log[r->puts++] = put;
    return 1;
}

/* So many frames, or as many as there are. Returns how many. */
static int64_t rt_run_frames(rt_run *r, int64_t count) {
    int64_t flown = 0;
    while (flown < count && !r->f.outcome) {
        rt_flight_frame(&r->f);
        flown++;
        if (r->f.frame % RT_EVERY) continue;
        if (r->checked == r->space) {
            r->space = 2 * r->space + 16;
            r->checks = (rt_check *)RT_AGAIN(r->checks, r->space * sizeof *r->checks);
        }
        r->checks[r->checked].frame = r->f.frame;
        r->checks[r->checked++].hash = r->f.hash;
    }
    return flown;
}

static void rt_run_fly(rt_run *r) { while (!r->f.outcome) rt_run_frames(r, RT_EVERY); }

#endif
