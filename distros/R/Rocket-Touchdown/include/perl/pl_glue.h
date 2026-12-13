#ifndef PL_GLUE_H
#define PL_GLUE_H

/* Perl's side of the library: objects, hashes, croak. It decides nothing. Numbers go
 * out as the integers they are or as numbers to draw with, and come in as text. */

/* perl 5.14 has the one that is not told where the string ends. What is
 * read here is what SvPVutf8 gave, which ends in a NUL. */
#ifndef utf8_to_uvchr_buf
#define utf8_to_uvchr_buf(s, e, n)   utf8_to_uvchr(s, n)
#endif

#define PL_NV(x)        ((NV)(x) / 4294967296.0)

static SV *pl_sv(pTHX_ rt_fx x, int raw) {
    return raw ? newSViv((IV)x) : newSVnv(PL_NV(x));
}

#define PL_PUT(hv, name, sv) (void)hv_store(hv, name, sizeof(name) - 1, sv, 0)
#define PL_FX(hv, name, x)   PL_PUT(hv, name, pl_sv(aTHX_ (x), raw))
#define PL_IV(hv, name, x)   PL_PUT(hv, name, newSViv((IV)(x)))
#define PL_PV(hv, name, x)   PL_PUT(hv, name, newSVpv((x), 0))

/* A list, which asked for as one thing is how long it is. */
#define PL_LIST(n)      if (GIMME_V == G_SCALAR) XSRETURN_IV(n); EXTEND(SP, n)

static void pl_store(pTHX_ HV *hv, const char *name, SV *sv) {
    (void)hv_store(hv, name, (I32)strlen(name), sv, 0);
}

/* An object is a struct on the heap and its address in a blessed scalar. */
static SV *pl_wrap(pTHX_ const char *class, void *p) {
    SV *ref = newSV(0);
    sv_setref_pv(ref, class, p);
    SvREADONLY_on(SvRV(ref));
    return ref;
}

static void *pl_unwrap(pTHX_ SV *sv, const char *class) {
    if (!sv_isobject(sv) || !sv_derived_from(sv, class) || !SvIOK(SvRV(sv)))
        croak("not a %s", class);
    return INT2PTR(void *, SvIV(SvRV(sv)));
}

/* Text in; nothing is the text "". */
static rt_word pl_word(pTHX_ SV *sv) {
    rt_word w = { "", 0 };
    STRLEN n;
    if (!SvOK(sv)) return w;
    w.s = SvPV_const(sv, n);
    w.length = n;
    return w;
}

/* How much of a message says what was wrong: without " at FILE line N." and without
 * ", <$fh> line N", which perl puts between when something has been read. */
static size_t pl_plain(const char *s, size_t length) {
    size_t n = length, all;
    if (!n || s[n - 1] != '\n') return length;
    all = --n;
    if (n && s[n - 1] == '.') n--;
    for (;;) {
        size_t at = n;
        while (at && s[at - 1] >= '0' && s[at - 1] <= '9') at--;
        if (at == n || at < 7 || memcmp(s + at - 6, " line ", 6)) return all;
        at -= 6;
        if (s[at - 1] != '>') {
            while (at && s[at - 1] != ' ') at--;
            return at > 3 && !memcmp(s + at - 4, " at ", 4) ? at - 4 : all;
        }
        while (at > 2 && memcmp(s + at - 3, ", <", 3)) at--;
        if (at < 3) return all;
        n = at - 3;
    }
}

/* And a name, which when there is none is called that. */
static rt_word pl_name(pTHX_ SV *sv) {
    return SvOK(sv) ? pl_word(aTHX_ sv) : rt_word_of("name");
}

static const rt_model *pl_model(pTHX_ SV *sv) {
    rt_word w = pl_name(aTHX_ sv);
    const rt_model *m = rt_model_named(w.s, w.length);
    if (!m) croak("there is no %.*s to fly", (int)w.length, w.s);
    return m;
}

static int pl_dims(pTHX_ SV *sv) {
    rt_word w = pl_word(aTHX_ sv);
    if (!rt_word_is(w, "2") && !rt_word_is(w, "3")) croak("the dimensions are 2 or 3");
    return w.s[0] - '0';
}

/* A run, as the arguments after the first ask; those that are a session's are not the
 * run's. */
static rt_run *pl_begin(pTHX_ I32 ax, I32 items, int session) {
    rt_setting set[2 * RT_START];
    const rt_model *m = rt_models;
    uint64_t seed = 1;
    rt_why why;
    rt_run *run;
    int dims = 2, n = 0, i;
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_name(aTHX_ ST(i));
        if (session && (rt_word_is(name, "record") || rt_word_is(name, "chaos"))) continue;
        if (!SvOK(ST(i + 1))) continue;
        if (rt_word_is(name, "seed")) {
            if (!rt_word_count(pl_word(aTHX_ ST(i + 1)), RT_SEED_DIGITS, &seed))
                croak("the seed is not a whole number below 1e18");
        }
        else if (rt_word_is(name, "vehicle")) m = pl_model(aTHX_ ST(i + 1));
        else if (rt_word_is(name, "dimensions")) dims = pl_dims(aTHX_ ST(i + 1));
        else if (n < 2 * RT_START) {
            set[n].name = name;
            set[n++].text = pl_word(aTHX_ ST(i + 1));
        }
    }
    run = rt_run_new(m, dims, seed, set, n, &why);
    if (!run) croak("%s", why.text);
    return run;
}

/* ---- structs whose members are numbers --------------------------------- */

typedef struct { const char *name; size_t at; } pl_field;

#define PL_F(type, member) { #member, offsetof(type, member) }

static const pl_field pl_vehicle_fields[] = {
    PL_F(rt_vehicle, x), PL_F(rt_vehicle, z), PL_F(rt_vehicle, vx), PL_F(rt_vehicle, vz),
    PL_F(rt_vehicle, y), PL_F(rt_vehicle, vy),
    PL_F(rt_vehicle, pitch), PL_F(rt_vehicle, rate), PL_F(rt_vehicle, fuel),
    PL_F(rt_vehicle, level), PL_F(rt_vehicle, gimbal), PL_F(rt_vehicle, gimbal_y), { NULL, 0 }
};

static const pl_field pl_problem_fields[] = {
    PL_F(rt_problem, x), PL_F(rt_problem, z), PL_F(rt_problem, vx), PL_F(rt_problem, vz),
    PL_F(rt_problem, y), PL_F(rt_problem, vy),
    PL_F(rt_problem, mass), PL_F(rt_problem, fuel), PL_F(rt_problem, exhaust), PL_F(rt_problem, tmin),
    PL_F(rt_problem, tmax), PL_F(rt_problem, treserve), PL_F(rt_problem, vfz),
    PL_F(rt_problem, tilt), PL_F(rt_problem, tilt_end), PL_F(rt_problem, tilt_rate),
    PL_F(rt_problem, slope), PL_F(rt_problem, slope_slack), PL_F(rt_problem, along),
    PL_F(rt_problem, across), PL_F(rt_problem, broad), PL_F(rt_problem, wind), PL_F(rt_problem, wind_y),
    { NULL, 0 }
};

static rt_fx pl_number(pTHX_ const char *name, SV *sv) {
    rt_word w = pl_word(aTHX_ sv);
    rt_fx v;
    if (!rt_parse(w.s, w.length, &v)) croak("%s is not a number", name);
    return v;
}

static void pl_fill(pTHX_ void *to, const pl_field *f, const char *what, SV *name, SV *value) {
    const char *s = SvPV_nolen(name);
    rt_fx v = pl_number(aTHX_ s, value);
    for (; f->name; f++)
        if (strEQ(f->name, s)) {
            *(rt_fx *)((char *)to + f->at) = v;
            return;
        }
    croak("%s is not a field of a %s", s, what);
}

static HV *pl_read(pTHX_ const void *from, const pl_field *f, int raw) {
    HV *hv = (HV *)sv_2mortal((SV *)newHV());
    for (; f->name; f++)
        pl_store(aTHX_ hv, f->name, pl_sv(aTHX_ *(const rt_fx *)((const char *)from + f->at), raw));
    return hv;
}

/* ---- a plan, by itself ------------------------------------------------- */

typedef struct { rt_problem p; rt_plan plan, kept; int solved; } pl_solver;

static void pl_nodes(pTHX_ HV *hv, const char *name, const rt_fx *a, int n, int raw) {
    AV *av = newAV();
    int k;
    for (k = 0; k < n; k++) av_push(av, pl_sv(aTHX_ a[k], raw));
    pl_store(aTHX_ hv, name, newRV_noinc((SV *)av));
}

/* A plan as a hash: its numbers, and its nodes as arrays. */
static HV *pl_plan(pTHX_ const rt_plan *s, int raw) {
    static const char *const u[] = { "ux", "uz", "uy" }, *const r[] = { "x", "z", "y" };
    static const char *const v[] = { "vx", "vz", "vy" };
    static const char *const miss[] = { "miss_x", "miss_z", "miss_y" };
    static const char *const miss_v[] = { "miss_vx", "miss_vz", "miss_vy" };
    HV *hv = (HV *)sv_2mortal((SV *)newHV());
    int a;
    PL_FX(hv, "tf", s->tf); PL_FX(hv, "fuel", s->fuel); PL_FX(hv, "dv", s->dv);
    PL_PV(hv, "status", rt_statuses[s->status]);
    PL_IV(hv, "passes", s->passes); PL_IV(hv, "evals", s->evals); PL_IV(hv, "rows", s->rows);
    PL_IV(hv, "dimensions", s->dims);
    for (a = 0; a < s->dims; a++) {
        pl_store(aTHX_ hv, miss[a], pl_sv(aTHX_ s->miss[a], raw));
        pl_store(aTHX_ hv, miss_v[a], pl_sv(aTHX_ s->miss_v[a], raw));
        pl_nodes(aTHX_ hv, u[a], s->u[a], RT_N, raw);
        pl_nodes(aTHX_ hv, r[a], s->r[a], RT_N + 1, raw);
        pl_nodes(aTHX_ hv, v[a], s->v[a], RT_N + 1, raw);
    }
    pl_nodes(aTHX_ hv, "sigma", s->sg, RT_N, raw);
    pl_nodes(aTHX_ hv, "lo", s->lo, RT_N, raw);
    pl_nodes(aTHX_ hv, "hi", s->hi, RT_N, raw);
    pl_nodes(aTHX_ hv, "edge", s->ez, RT_N, raw);
    return hv;
}

/* ---- a flight ---------------------------------------------------------- */

/* Which way it points: its axes and its nozzle, each across, away and up; and how
 * that leans and turns, in space. */
static void pl_axis(pTHX_ HV *hv, const rt_vehicle *v, int raw) {
    static const char *const names[] = { "body_x", "body_y", "axis", "nozzle" };
    rt_fx R[4][3], t[3];
    int i, j;
    if (v->dims == 2) {
        rt_fx s, c;
        memset(R, 0, sizeof R);
        rt_sincos(v->pitch, &s, &c);
        R[0][0] = R[2][2] = c; R[0][2] = -s; R[2][0] = s; R[1][1] = RT_ONE;
        rt_sincos(v->pitch + v->gimbal, &R[3][0], &R[3][2]);
    }
    else {
        rt_axes(v, R);
        rt_nozzle(v, t);
        for (i = 0; i < 3; i++)
            R[3][i] = rt_mul(t[0], R[0][i]) + rt_mul(t[1], R[1][i]) + rt_mul(t[2], R[2][i]);
        PL_FX(hv, "pitch", rt_lean(R[2][0], R[2][2]));
        PL_FX(hv, "rate", v->spin[1]);
    }
    PL_FX(hv, "crosspitch", v->dims == 2 ? 0 : rt_lean(R[2][1], R[2][2]));
    PL_FX(hv, "crossrate", -v->spin[0]);
    PL_FX(hv, "roll", v->spin[2]);
    for (i = 0; i < 4; i++) {
        AV *av = newAV();
        for (j = 0; j < 3; j++) av_push(av, pl_sv(aTHX_ R[i][j], raw));
        pl_store(aTHX_ hv, names[i], newRV_noinc((SV *)av));
    }
}

static HV *pl_state(pTHX_ const rt_flight *f, int raw) {
    const rt_vehicle *v = &f->v;
    HV *hv = pl_read(aTHX_ v, pl_vehicle_fields, raw);
    char hash[RT_NUMBER];
    rt_spell_hash(f->hash, hash);
    pl_axis(aTHX_ hv, v, raw);
    PL_PV(hv, "vehicle", v->m->name); PL_IV(hv, "dimensions", v->dims);
    PL_PV(hv, "hash", hash);
    PL_IV(hv, "frame", f->frame); PL_IV(hv, "final", f->final);
    PL_IV(hv, "engines", rt_alive(v)); PL_IV(hv, "out", v->out);
    PL_IV(hv, "jammed", v->jammed); PL_IV(hv, "stuck", v->stuck);
    PL_IV(hv, "manual", f->manual);
    PL_FX(hv, "stick", f->stick); PL_FX(hv, "crossstick", f->stick_y);
    PL_FX(hv, "thrust", f->thrust);
    PL_PV(hv, "outcome", rt_outcomes[f->outcome]);
    PL_FX(hv, "mass", rt_mass(v)); PL_FX(hv, "com", rt_com(v));
    PL_FX(hv, "altitude", rt_clearance(v));
    PL_FX(hv, "offset", rt_foot_x(v)); PL_FX(hv, "crossoffset", rt_foot_y(v));
    PL_FX(hv, "wind", rt_wind_at(&f->w, v->z)); PL_FX(hv, "crosswind", rt_wind_at(&f->wy, v->z));
    PL_FX(hv, "wind_mean", f->w.mean); PL_FX(hv, "crosswind_mean", f->wy.mean);
    PL_FX(hv, "gusts", f->w.gusts);
    PL_FX(hv, "felt", f->felt); PL_FX(hv, "crossfelt", f->felt_y);
    PL_FX(hv, "relax", f->relax);
    PL_FX(hv, "want_pitch", f->want.pitch);
    PL_FX(hv, "throttle", f->throttle);
    PL_FX(hv, "command", f->gimbal); PL_FX(hv, "crosscommand", f->gimbal_y);
    PL_FX(hv, "tf", f->plan.tf);
    PL_FX(hv, "plan_fuel", f->plan.fuel); PL_FX(hv, "first_fuel", f->first);
    PL_FX(hv, "plan_miss", f->plan.miss[0]); PL_FX(hv, "plan_crossmiss", f->plan.miss[2]);
    PL_PV(hv, "status", rt_statuses[f->plan.status]);
    PL_IV(hv, "passes", f->plan.passes); PL_IV(hv, "evals", f->plan.evals);
    return hv;
}

/* A plan to draw, as bytes: for each node its numbers as floats, least significant
 * byte first; four of them in the plane and six in space. */
static SV *pl_path(pTHX_ const rt_run *run) {
    int n = run->f.v.dims == 2 ? 4 : RV_POINT, k, i, j;
    unsigned char out[(RT_N + 1) * RV_POINT * 4], *to = out;
    rv_plan plan;
    rv_points(run, plan);
    for (k = 0; k <= RT_N; k++)
        for (i = 0; i < n; i++) {
            uint32_t bits;
            memcpy(&bits, &plan[k][i], 4);
            for (j = 0; j < 4; j++) *to++ = (unsigned char)(bits >> 8 * j);
        }
    return newSVpvn((const char *)out, to - out);
}

/* A view, and the state that was seen. */
typedef struct { rv_view v; SV *state, *plan; } pl_view;

static SV *pl_points(pTHX_ const rv_plan plan) {
    AV *av = newAV();
    int k, i;
    for (k = 0; k <= RT_N; k++) {
        AV *point = newAV();
        for (i = 0; i < RV_POINT; i++) av_push(point, newSVnv(plan[k][i]));
        av_push(av, newRV_noinc((SV *)point));
    }
    return newRV_noinc((SV *)av);
}

static void pl_looked(pTHX_ pl_view *p) {
    SvREFCNT_dec(p->state);
    SvREFCNT_dec(p->plan);
    p->plan = NULL;
    p->state = newRV_inc((SV *)pl_state(aTHX_ &p->v.run->f, 0));
}

/* A rule as a hash. */
static SV *pl_rule(pTHX_ const rt_rule *r, const rt_model *m) {
    HV *hv = newHV();
    rt_fx least, most;
    rt_bounds(r, m, &least, &most);
    PL_PV(hv, "name", r->name);
    PL_PUT(hv, "min", newSVnv(PL_NV(least))); PL_PUT(hv, "max", newSVnv(PL_NV(most)));
    PL_PV(hv, "unit", r->unit); PL_PV(hv, "help", r->help);
    if (r->whole) PL_IV(hv, "whole", 1);
    return newRV_noinc((SV *)hv);
}

#endif
