MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::View

SV *
new(const char *class, ...)
  PREINIT:
    pl_view *p;
    SV *flight = NULL;
    rt_run *run;
    int i;
  CODE:
    for (i = 1; i + 1 < items; i += 2)
        if (rt_word_is(pl_word(aTHX_ ST(i)), "flight")) flight = ST(i + 1);
    if (!flight) croak("a view is of a flight");
    run = (rt_run *)pl_unwrap(aTHX_ flight, "Rocket::Touchdown::Flight");
    Newxz(p, 1, pl_view);
    RETVAL = pl_wrap(aTHX_ class, p);
    rv_begin(&p->v, run);
    pl_looked(aTHX_ p);
  OUTPUT:
    RETVAL

void
reset(pl_view *p, rt_run *run)
  PPCODE:
    rv_begin(&p->v, run);
    pl_looked(aTHX_ p);
    XSRETURN(1);

void
update(pl_view *p)
  PPCODE:
    rv_update(&p->v);
    pl_looked(aTHX_ p);
    XSRETURN(1);

SV *
flight(pl_view *p)
  CODE:
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Flight", rt_run_hold(p->v.run));
  OUTPUT:
    RETVAL

SV *
state(pl_view *p)
  CODE:
    RETVAL = SvREFCNT_inc(p->state);
  OUTPUT:
    RETVAL

SV *
path(pl_view *p)
  CODE:
    RETVAL = rv_planning(&p->v) ? pl_path(aTHX_ p->v.run) : newSVpvs("");
  OUTPUT:
    RETVAL

SV *
plan(pl_view *p)
  CODE:
    if (!p->plan) p->plan = rv_planning(&p->v) ? pl_points(aTHX_ (const float (*)[RV_POINT])p->v.now) : newRV_noinc((SV *)newAV());
    RETVAL = SvREFCNT_inc(p->plan);
  OUTPUT:
    RETVAL

SV *
ghosts(pl_view *p)
  PREINIT:
    AV *av;
    int i;
  CODE:
    av = newAV();
    for (i = 0; i < p->v.ghosts; i++) av_push(av, pl_points(aTHX_ (const float (*)[RV_POINT])p->v.ghost[i]));
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT:
    RETVAL

SV *
trail(pl_view *p)
  PREINIT:
    AV *av;
    int i;
  CODE:
    av = newAV();
    for (i = 0; i < p->v.places; i++) {
        AV *place = newAV();
        av_push(place, newSVnv(p->v.trail[i].x));
        av_push(place, newSVnv(p->v.trail[i].z));
        av_push(place, newSVnv(p->v.trail[i].y));
        av_push(av, newRV_noinc((SV *)place));
    }
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT:
    RETVAL

SV *
past(pl_view *p)
  PREINIT:
    AV *av;
    int i;
  CODE:
    av = newAV();
    for (i = 0; i < p->v.moments; i++) {
        AV *moment = newAV();
        av_push(moment, newSVnv(p->v.past[i].frame / (NV)(1 << RT_FRAME_SHIFT)));
        av_push(moment, newSVnv(p->v.past[i].level));
        av_push(av, newRV_noinc((SV *)moment));
    }
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT:
    RETVAL

SV *
history(pl_view *p, int gauge, int most, int every)
  PREINIT:
    AV *av;
    int i;
  CODE:
    if (gauge < 0 || gauge >= RV_GAUGES || every < 1) croak("there is no such history");
    av = newAV();
    /* the same moments each time, whichever the last one is */
    i = p->v.moments - 1;
    i -= i % every + (most - 1) * every;
    for (; i < p->v.moments; i += every)
        if (i >= 0) av_push(av, newSVnv(p->v.past[i].share[gauge]));
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT:
    RETVAL

NV
between(AV *was, AV *is)
  PREINIT:
    rv_plan p[2];
    AV *from[2];
    int n[2], i, j, k;
  CODE:
    from[0] = was; from[1] = is;
    memset(p, 0, sizeof p);
    for (i = 0; i < 2; i++) {
        n[i] = (int)av_len(from[i]) + 1;
        if (n[i] > RT_N + 1) croak("a plan has no more than %d points", RT_N + 1);
        for (j = 0; j < n[i]; j++) {
            SV **point = av_fetch(from[i], j, 0), **at;
            if (!point || !SvROK(*point) || SvTYPE(SvRV(*point)) != SVt_PVAV) croak("a point is a list");
            for (k = 0; k < RV_POINT; k++)
                if ((at = av_fetch((AV *)SvRV(*point), k, 0))) p[i][j][k] = (float)SvNV(*at);
        }
    }
    RETVAL = rv_between((const float (*)[RV_POINT])p[0], n[0], (const float (*)[RV_POINT])p[1], n[1]);
  OUTPUT:
    RETVAL

NV
moved(pl_view *p)
  ALIAS:
    apart = 1
  CODE:
    RETVAL = ix ? rv_apart(&p->v) : p->v.moved;
  OUTPUT:
    RETVAL

SV *
ignition(pl_view *p)
  PREINIT:
    int k;
  CODE:
    k = rv_ignition(&p->v);
    RETVAL = newSV(0);
    if (k) {
        HV *hv = newHV();
        PL_PUT(hv, "x", newSVnv(p->v.now[k][0]));
        PL_PUT(hv, "z", newSVnv(p->v.now[k][1]));
        PL_PUT(hv, "y", newSVnv(p->v.now[k][4]));
        PL_PUT(hv, "in", newSVnv(k * rv_apart(&p->v)));
        sv_setsv(RETVAL, sv_2mortal(newRV_noinc((SV *)hv)));
    }
  OUTPUT:
    RETVAL

void
aim(pl_view *p)
  PPCODE:
    if (!rv_planning(&p->v)) XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHn(p->v.now[RT_N][0]);
    mPUSHn(p->v.now[RT_N][4]);

void
gauges(pl_view *p)
  PREINIT:
    rv_gauge g[RV_GAUGES];
    int i;
  PPCODE:
    rv_gauges(&p->v.run->f, p->v.moved, g);
    PL_LIST(RV_GAUGES);
    for (i = 0; i < RV_GAUGES; i++) {
        HV *hv = newHV();
        PL_PV(hv, "name", g[i].name); PL_PV(hv, "label", g[i].label);
        PL_PV(hv, "unit", g[i].unit); PL_PV(hv, "text", g[i].text);
        PL_PUT(hv, "value", newSVnv(g[i].value)); PL_PUT(hv, "share", newSVnv(g[i].share));
        PL_IV(hv, "warn", g[i].warn);
        mPUSHs(newRV_noinc((SV *)hv));
    }

SV *
says(pl_view *p)
  PREINIT:
    char text[200];
  CODE:
    rv_says(&p->v.run->f, text, sizeof text);
    RETVAL = newSVpv(text, 0);
  OUTPUT:
    RETVAL

void
faults(pl_view *p)
  PREINIT:
    char text[32];
    const char *fault;
    int i;
  PPCODE:
    for (i = 0; (fault = rv_fault(&p->v.run->f.v, i, text, sizeof text)); i++)
        mXPUSHp(fault, strlen(fault));

void
DESTROY(pl_view *p)
  CODE:
    rv_end(&p->v);
    SvREFCNT_dec(p->state);
    SvREFCNT_dec(p->plan);
    Safefree(p);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
