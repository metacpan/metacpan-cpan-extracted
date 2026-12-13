#ifndef RT_SESSION_H
#define RT_SESSION_H

/* A session: a flight being watched, a frame at a time. It is live, and may be put
 * into, or it is a record that plays until it is over or taken over. Asked for, it
 * has trouble coming. */

#include "rt_record.h"

typedef struct {
    rt_run    *run;
    rt_record *of;                  /* while it is being replayed */
    int        next;                /* of what the record has to be put in */
    int        chaos, when, which;  /* trouble: the frame, and the engine; 0 is none */
} rt_session;

/* What goes wrong, and when: an engine, between two and nine seconds in. */
static void rt_trouble(rt_session *s) {
    rt_rng r;
    rt_rng_seed(&r, s->run->f.seed ^ 426823544691u);
    s->when = 64 + (int)(rt_rng_next(&r) % 224);
    s->which = 1 + (int)(rt_rng_next(&r) % (uint64_t)s->run->f.v.m->engines);
}

static void rt_session_end(rt_session *s) {
    if (s->run) rt_run_drop(s->run);
    if (s->of) rt_record_free(s->of);
    s->run = NULL; s->of = NULL;
}

/* Watch a run, which is the session's from here. */
static void rt_session_live(rt_session *s, rt_run *run, int chaos) {
    rt_session_end(s);
    s->run = run;
    s->next = s->when = s->which = 0;
    s->chaos = chaos;
    if (chaos) rt_trouble(s);
}

/* Watch a record. */
static int rt_session_replay(rt_session *s, const rt_record *of, rt_why *why) {
    rt_run *run = rt_record_begin(of, why);
    rt_record *copy;
    if (!run) return 0;
    copy = rt_record_copy(of);      /* it may be the session's own */
    rt_session_live(s, run, 0);
    s->of = copy;
    return 1;
}

/* The same again from the start, which it can be since it was. */
static void rt_session_again(rt_session *s) {
    rt_why why;
    if (s->of) rt_session_replay(s, s->of, &why);
    else rt_session_live(s, rt_run_again(s->run), s->chaos);
}

static int rt_session_finished(const rt_session *s) {
    return s->run->f.outcome || (s->of && s->run->f.frame >= s->of->frames);
}

static void rt_session_take_over(rt_session *s) {
    if (s->of) rt_record_free(s->of);
    s->of = NULL;
    s->which = 0;
}

/* Put something in: 1 when it went in, 0 when nothing may, and -1 with a sentence. */
static int rt_session_input(rt_session *s, rt_word name, rt_word text, rt_why *why) {
    if (s->of || s->run->f.outcome) return 0;
    return rt_run_input(s->run, name, text, why) ? 1 : -1;
}

/* A frame, with what was to be put in before it: 1, or 0 when there are no more, or
 * -1 and a sentence. */
static int rt_session_advance(rt_session *s, rt_why *why) {
    if (rt_session_finished(s)) return 0;
    for (; s->of && s->next < s->of->entries && s->of->inputs[s->next].frame <= s->run->f.frame; s->next++)
        if (!rt_record_put(s->of, s->next, s->run, why)) return -1;
    if (s->which && s->when <= s->run->f.frame) {
        char text[RT_NUMBER];
        rt_spell(RT_I(s->which), text);
        s->which = 0;
        rt_run_input(s->run, rt_word_of("engine"), rt_word_of(text), why);
    }
    return (int)rt_run_frames(s->run, 1);
}

#endif
