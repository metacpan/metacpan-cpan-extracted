MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Session

SV *
new(SV *self, ...)
  ALIAS:
    restart = 1
  PREINIT:
    rt_session *s;
    SV *record = NULL;
    int chaos = 0, i;
    rt_why why;
  CODE:
    if (ix) {
        s = (rt_session *)pl_unwrap(aTHX_ self, "Rocket::Touchdown::Session");
        RETVAL = newSVsv(self);
    }
    else {
        Newxz(s, 1, rt_session);
        RETVAL = pl_wrap(aTHX_ SvPV_nolen(self), s);
    }
    sv_2mortal(RETVAL);
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i));
        if (rt_word_is(name, "record")) record = ST(i + 1);
        if (rt_word_is(name, "chaos")) chaos = SvTRUE(ST(i + 1)) ? 1 : 0;
    }
    if (!record || !SvOK(record)) rt_session_live(s, pl_begin(aTHX_ ax, items, 1), chaos);
    else if (!rt_session_replay(s, (rt_record *)pl_unwrap(aTHX_ record, "Rocket::Touchdown::Record"), &why))
        croak("%s", why.text);
    SvREFCNT_inc(RETVAL);
  OUTPUT:
    RETVAL

void
again(rt_session *s)
  ALIAS:
    take_over = 1
  PPCODE:
    if (ix) rt_session_take_over(s);
    else rt_session_again(s);
    XSRETURN(1);

SV *
flight(rt_session *s)
  CODE:
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Flight", rt_run_hold(s->run));
  OUTPUT:
    RETVAL

SV *
record(rt_session *s)
  CODE:
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Record", rt_record_of(s->run));
  OUTPUT:
    RETVAL

IV
over(rt_session *s)
  ALIAS:
    replaying = 1
    finished = 2
  CODE:
    RETVAL = ix == 0 ? s->run->f.outcome != RT_FLYING : ix == 1 ? s->of != NULL : rt_session_finished(s);
  OUTPUT:
    RETVAL

void
trouble(rt_session *s)
  PPCODE:
    if (!s->which) XSRETURN_EMPTY;
    EXTEND(SP, 2);
    mPUSHi(s->when);
    mPUSHi(s->which);

IV
input(rt_session *s, SV *name, SV *value)
  PREINIT:
    rt_why why;
  CODE:
    RETVAL = rt_session_input(s, pl_name(aTHX_ name), pl_word(aTHX_ value), &why);
    if (RETVAL < 0) croak("%s", why.text);
  OUTPUT:
    RETVAL

IV
advance(rt_session *s)
  PREINIT:
    rt_why why;
  CODE:
    RETVAL = rt_session_advance(s, &why);
    if (RETVAL < 0) croak("%s", why.text);
  OUTPUT:
    RETVAL

void
DESTROY(rt_session *s)
  CODE:
    rt_session_end(s);
    Safefree(s);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
