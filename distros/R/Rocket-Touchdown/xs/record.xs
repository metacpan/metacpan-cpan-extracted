MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Record

SV *
of(const char *class, rt_run *run)
  CODE:
    RETVAL = pl_wrap(aTHX_ class, rt_record_of(run));
  OUTPUT:
    RETVAL

SV *
parse(const char *class, SV *text)
  ALIAS:
    from_link = 1
    load = 2
  PREINIT:
    rt_word w;
    rt_why why;
    rt_record *r;
  CODE:
    w = pl_word(aTHX_ text);
    r = ix == 0 ? rt_record_parse(w.s, w.length, &why)
      : ix == 1 ? rt_record_from_link(w.s, w.length, &why) : rt_record_load(w.s, &why);
    if (!r) croak("%s", why.text);
    RETVAL = pl_wrap(aTHX_ class, r);
  OUTPUT:
    RETVAL

UV
engine(rt_record *r)
  ALIAS:
    seed = 1
    frames = 2
    dimensions = 3
  CODE:
    RETVAL = ix == 0 ? (UV)r->engine : ix == 1 ? (UV)r->seed : ix == 2 ? (UV)r->frames : (UV)r->dims;
  OUTPUT:
    RETVAL

const char *
vehicle(rt_record *r)
  ALIAS:
    outcome = 1
  CODE:
    RETVAL = ix ? r->outcome : r->vehicle[0] ? r->vehicle : rt_models[0].name;
  OUTPUT:
    RETVAL

SV *
hash(rt_record *r)
  PREINIT:
    char hash[RT_NUMBER];
  CODE:
    rt_spell_hash(r->hash, hash);
    RETVAL = newSVpv(hash, 0);
  OUTPUT:
    RETVAL

HV *
start(rt_record *r)
  PREINIT:
    int i;
  CODE:
    RETVAL = (HV *)sv_2mortal((SV *)newHV());
    for (i = 0; i < r->starts; i++) pl_store(aTHX_ RETVAL, r->start[i].name, newSVpv(r->start[i].text, 0));
  OUTPUT:
    RETVAL

void
inputs(rt_record *r)
  PREINIT:
    int i;
  PPCODE:
    PL_LIST(r->entries);
    for (i = 0; i < r->entries; i++) {
        AV *av = newAV();
        av_push(av, newSViv(r->inputs[i].frame));
        av_push(av, newSVpv(r->inputs[i].name, 0));
        av_push(av, newSVpv(r->inputs[i].text, 0));
        mPUSHs(newRV_noinc((SV *)av));
    }

void
checks(rt_record *r)
  PREINIT:
    int i;
  PPCODE:
    PL_LIST(r->checked);
    for (i = 0; i < r->checked; i++) {
        AV *av = newAV();
        char hash[RT_NUMBER];
        rt_spell_hash(r->checks[i].hash, hash);
        av_push(av, newSViv(r->checks[i].frame));
        av_push(av, newSVpv(hash, 0));
        mPUSHs(newRV_noinc((SV *)av));
    }

SV *
text(rt_record *r)
  ALIAS:
    link = 1
  PREINIT:
    rt_text t = { NULL, 0, 0 };
  CODE:
    if (ix) rt_record_link(r, &t);
    else rt_record_text(r, &t);
    RETVAL = newSVpvn(t.text, t.length);
    rt_text_end(&t);
  OUTPUT:
    RETVAL

void
save(rt_record *r, const char *file)
  PREINIT:
    rt_why why;
  PPCODE:
    if (!rt_record_save(r, file, &why)) croak("%s", why.text);
    XSRETURN(1);

SV *
begin(rt_record *r)
  PREINIT:
    rt_why why;
    rt_run *run;
  CODE:
    run = rt_record_begin(r, &why);
    if (!run) croak("%s", why.text);
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Flight", run);
  OUTPUT:
    RETVAL

SV *
replay(rt_record *r, SV *to = NULL)
  PREINIT:
    rt_why why;
    rt_run *run;
  CODE:
    run = rt_record_replay(r, to && SvOK(to) ? (int)SvIV(to) : r->frames, &why);
    if (!run) croak("%s", why.text);
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Flight", run);
  OUTPUT:
    RETVAL

void
compare(rt_record *r, rt_run *run)
  PREINIT:
    rt_why says;
    int same;
  PPCODE:
    same = rt_record_compare(r, run, &says);
    EXTEND(SP, 2);
    mPUSHi(same);
    mPUSHp(says.text, strlen(says.text));

void
verify(rt_record *r)
  PREINIT:
    rt_why says;
    int same;
  PPCODE:
    same = rt_record_verify(r, &says);
    EXTEND(SP, 2);
    mPUSHi(same);
    mPUSHp(says.text, strlen(says.text));

void
DESTROY(rt_record *r)
  CODE:
    rt_record_free(r);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
