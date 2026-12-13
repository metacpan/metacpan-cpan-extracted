/* The library with no perl about it: seeds flown, and nonsense put in, and the
 * fingerprints printed. xt/engine.t builds it every way there is.
 *
 *     engine FROM TO [wild|tame [TYPE [DIMENSIONS]]]
 *     engine keep FILE          a flight flown, saved, linked, replayed and watched */

#include <stdio.h>
#include <stdlib.h>
#include "rt/rt_session.h"
#include "view/rv_view.h"

static rt_flight f;

/* Everything that keeps a flight, in C. */
static int keep(const char *file) {
    rt_why why;
    rt_setting set[2];
    rt_text link = { NULL, 0, 0 };
    rt_record *r, *again;
    rt_session s;
    rv_view view;
    char says[200];
    rt_run *run;
    set[0].name = rt_word_of("wind"); set[0].text = rt_word_of("9.5");
    set[1].name = rt_word_of("crosswind"); set[1].text = rt_word_of("-7");
    run = rt_run_new(rt_model_named("lander", 6), 3, 12, set, 2, &why);
    if (!run) { puts(why.text); return 1; }
    rt_run_frames(run, 100);
    if (!rt_run_input(run, rt_word_of("engine"), rt_word_of("2"), &why)) { puts(why.text); return 1; }
    if (rt_run_input(run, rt_word_of("sail"), rt_word_of("2"), &why)) return 2;
    rt_run_fly(run);
    r = rt_record_of(run);
    if (!rt_record_save(r, file, &why)) { puts(why.text); return 3; }
    again = rt_record_load(file, &why);
    if (!again || !rt_record_verify(again, &why)) { puts(why.text); return 4; }
    rt_record_link(r, &link);
    rt_record_free(again);
    again = rt_record_from_link(link.text, link.length, &why);
    if (!again || !rt_record_verify(again, &why)) { puts(why.text); return 5; }
    memset(&s, 0, sizeof s);
    memset(&view, 0, sizeof view);
    if (!rt_session_replay(&s, again, &why)) { puts(why.text); return 6; }
    rv_begin(&view, s.run);
    while (rt_session_advance(&s, &why) > 0) rv_update(&view);
    rv_says(&s.run->f, says, sizeof says);
    if (s.run->f.hash != run->f.hash) return 7;
    printf("%s\n%s\n", link.text, says);
    rv_end(&view);
    rt_session_end(&s);
    rt_record_free(r); rt_record_free(again);
    rt_text_end(&link);
    rt_run_drop(run);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "keep")) return keep(argv[2]);
    {
    int from = atoi(argv[1]), to = atoi(argv[2]), wild = argc > 3 && argv[3][0] == 'w', s;
    const rt_model *m = rt_models + (argc > 4 ? atoi(argv[4]) : 0);
    int dims = argc > 5 ? atoi(argv[5]) : 2;
    for (s = from; s < to; s++) {
        rt_fx start[RT_START];
        rt_rng r;
        rt_start_of(m, (uint64_t)s, start);
        rt_rng_seed(&r, (uint64_t)s + 777);
        if (wild) {
            start[RT_HEIGHT]    = rt_rng_range(&r, RT_I(100), RT_I(5000));
            start[RT_SPEED]     = rt_rng_range(&r, 0, RT_I(250));
            start[RT_DOWNRANGE] = rt_rng_range(&r, RT_I(-1000), RT_I(1000));
            start[RT_DRIFT]     = rt_rng_range(&r, RT_I(-60), RT_I(60));
            start[RT_LEAN]      = rt_rng_range(&r, -RT_DEG(30), RT_DEG(30));
            start[RT_FUEL]      = rt_rng_range(&r, RT_I(100), RT_I(8000));
            start[RT_WIND]      = rt_rng_range(&r, RT_I(-40), RT_I(40));
            start[RT_GUSTS]     = rt_rng_range(&r, 0, RT_ONE);
            if (dims == 3) {
                start[RT_CROSSRANGE] = rt_rng_range(&r, RT_I(-1000), RT_I(1000));
                start[RT_CROSSDRIFT] = rt_rng_range(&r, RT_I(-60), RT_I(60));
                start[RT_CROSSLEAN]  = rt_rng_range(&r, -RT_DEG(30), RT_DEG(30));
                start[RT_CROSSWIND]  = rt_rng_range(&r, RT_I(-40), RT_I(40));
            }
        }
        rt_flight_begin(&f, m, dims, (uint64_t)s, start);
        while (!f.outcome) {
            if (wild && (rt_rng_next(&r) & 63) == 0) {
                int kind = (int)(rt_rng_next(&r) % (uint64_t)(dims == 2 ? RT_INPUTS2 : RT_INPUTS));
                rt_fx most = RT_I(40), v;
                switch (kind) {
                case RT_IN_WIND: case RT_IN_KICK: case RT_IN_CROSSWIND: case RT_IN_CROSSKICK: v = rt_rng_range(&r, -most, most); break;
                case RT_IN_GUSTS:  v = rt_rng_range(&r, 0, RT_ONE); break;
                case RT_IN_STICK: case RT_IN_CROSSSTICK: v = rt_rng_range(&r, -RT_DEG(20), RT_DEG(20)); break;
                case RT_IN_THRUST: v = rt_rng_range(&r, RT_ONE / 4, RT_ONE); break;
                case RT_IN_ENGINE: v = RT_I((int)(rt_rng_next(&r) & 3) % (m->engines + 1)); break;
                default:           v = RT_I((int)(rt_rng_next(&r) & 1)); break;
                }
                rt_flight_input(&f, kind, v);
            }
            rt_flight_frame(&f);
        }
        printf("%d %d %d %08lx%08lx\n", s, f.outcome, f.frame,
               (unsigned long)(f.hash >> 32), (unsigned long)(f.hash & 0xffffffffu));
    }
    return 0;
    }
}
