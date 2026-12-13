#ifndef RT_NAMES_H
#define RT_NAMES_H

/* What may be set and put in, by name: what each is, what it may be, and the one
 * value and the one text of what was given. */

#include "rt_flight.h"
#include "rt_text.h"

static const char *const rt_outcomes[RT_OUTCOMES] =
    { "flying", "landed", "missed", "hard", "tipped", "gone" };
static const char *const rt_statuses[] = { "good", "short", "hard", "dry" };

/* What a bound is when it is the vehicle's. */
enum { RT_PLAIN, RT_OF_FUEL, RT_OF_ENGINES, RT_OF_THROTTLE };

typedef struct {
    const char *name;
    rt_fx least, most;              /* as they are written, so degrees are degrees */
    int   bound, whole;
    const char *unit, *help;
} rt_rule;

static const rt_rule rt_settings[RT_START] = {
    { "height",     RT_I(100),   RT_I(5000), RT_PLAIN, 0, "m",   "height of the feet above the pad" },
    { "speed",      0,           RT_I(250),  RT_PLAIN, 0, "m/s", "speed downwards" },
    { "downrange",  -RT_I(1000), RT_I(1000), RT_PLAIN, 0, "m",   "distance from the pad, to the right" },
    { "drift",      -RT_I(60),   RT_I(60),   RT_PLAIN, 0, "m/s", "speed to the right" },
    { "lean",       -RT_I(30),   RT_I(30),   RT_PLAIN, 0, "deg", "lean to the right" },
    { "fuel",       0,           0,          RT_OF_FUEL, 0, "kg", "fuel left" },
    { "wind",       -RT_I(40),   RT_I(40),   RT_PLAIN, 0, "m/s", "wind to the right, 200 m up" },
    { "gusts",      0,           RT_ONE,     RT_PLAIN, 0, "",    "gusts, as a share of the wind" },
    { "crossrange", -RT_I(1000), RT_I(1000), RT_PLAIN, 0, "m",   "distance from the pad, away" },
    { "crossdrift", -RT_I(60),   RT_I(60),   RT_PLAIN, 0, "m/s", "speed away" },
    { "crosslean",  -RT_I(30),   RT_I(30),   RT_PLAIN, 0, "deg", "lean away" },
    { "crosswind",  -RT_I(40),   RT_I(40),   RT_PLAIN, 0, "m/s", "wind away, 200 m up" },
};

static const rt_rule rt_inputs[RT_INPUTS] = {
    { "wind",   -RT_I(40), RT_I(40), RT_PLAIN, 0, "m/s", "wind to the right, 200 m up" },
    { "gusts",  0,         RT_ONE,   RT_PLAIN, 0, "",    "gusts, as a share of the wind" },
    { "kick",   -RT_I(40), RT_I(40), RT_PLAIN, 0, "m/s", "one gust, at its peak" },
    { "engine", 0, 0, RT_OF_ENGINES, 1, "", "an engine out, from 1; 0 has them all back" },
    { "gimbal", 0, RT_ONE, RT_PLAIN, 1, "", "the gimbal jammed, or free" },
    { "valve",  0, RT_ONE, RT_PLAIN, 1, "", "the throttle stuck, or free" },
    { "manual", 0, RT_ONE, RT_PLAIN, 1, "", "the viewer flies, or the guidance" },
    { "stick",  -RT_I(20), RT_I(20), RT_PLAIN, 0, "deg", "the lean to hold, flying by hand" },
    { "thrust", 0, RT_ONE, RT_OF_THROTTLE, 0, "", "the throttle to hold, flying by hand" },
    { "crosswind",  -RT_I(40), RT_I(40), RT_PLAIN, 0, "m/s", "wind away, 200 m up" },
    { "crosskick",  -RT_I(40), RT_I(40), RT_PLAIN, 0, "m/s", "one gust away, at its peak" },
    { "crossstick", -RT_I(20), RT_I(20), RT_PLAIN, 0, "deg", "the lean away to hold, flying by hand" },
};

/* How many of either there are. */
static int rt_settings_of(int dims) { return dims == 2 ? RT_START2 : RT_START; }
static int rt_inputs_of(int dims) { return dims == 2 ? RT_INPUTS2 : RT_INPUTS; }

static void rt_bounds(const rt_rule *r, const rt_model *m, rt_fx *least, rt_fx *most) {
    *least = r->bound == RT_OF_THROTTLE ? m->throttle_least
           : r->bound == RT_OF_FUEL ? m->fuel_most / 80 : r->least;
    *most = r->bound == RT_OF_FUEL ? m->fuel_most
          : r->bound == RT_OF_ENGINES ? RT_I(m->engines) : r->most;
}

static int rt_rule_named(const rt_rule *rules, int n, rt_word name) {
    int i;
    for (i = 0; i < n; i++) if (rt_word_is(name, rules[i].name)) return i;
    return -1;
}

/* The value and the text of what is given for a name: which one it is, or -1 and
 * a sentence. */
static int rt_given(const rt_rule *rules, int n, const rt_model *m, rt_word name, rt_word text,
                    rt_fx *value, char *spelt, rt_why *why) {
    int i = rt_rule_named(rules, n, name);
    char from[RT_NUMBER], to[RT_NUMBER];
    rt_fx least, most;
    if (i < 0) {
        rt_fail(why, "there is no %.*s to set", (int)name.length, name.s);
        return -1;
    }
    rt_bounds(rules + i, m, &least, &most);
    if (!rt_parse(text.s, text.length, value)) {
        rt_fail(why, "%s is not a number", rules[i].name);
        return -1;
    }
    if (*value < least || *value > most) {
        rt_spell(least, from); rt_spell(most, to);
        rt_fail(why, "%s is not between %s and %s", rules[i].name, from, to);
        return -1;
    }
    rt_spell(*value, spelt);
    if (rules[i].whole && strchr(spelt, '.')) {
        rt_fail(why, "%s is not a whole number", rules[i].name);
        return -1;
    }
    if (rules[i].unit[0] == 'd') *value = rt_mul(*value, RT_DEG(1));
    return i;
}

#endif
