MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Flight

SV *
new(const char *class, ...)
  CODE:
    RETVAL = pl_wrap(aTHX_ class, pl_begin(aTHX_ ax, items, 0));
  OUTPUT:
    RETVAL

void
settings(...)
  ALIAS:
    inputs = 1
  PREINIT:
    const rt_model *m = rt_models;
    int dims = 2, i, n;
  PPCODE:
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i));
        if (rt_word_is(name, "vehicle")) m = pl_model(aTHX_ ST(i + 1));
        else if (rt_word_is(name, "dimensions")) dims = pl_dims(aTHX_ ST(i + 1));
        else croak("there is no %.*s to ask of", (int)name.length, name.s);
    }
    n = ix ? rt_inputs_of(dims) : rt_settings_of(dims);
    PL_LIST(n);
    for (i = 0; i < n; i++) mPUSHs(pl_rule(aTHX_ (ix ? rt_inputs : rt_settings) + i, m));

UV
seed(rt_run *run)
  ALIAS:
    frame = 1
    dimensions = 2
    over = 3
  CODE:
    RETVAL = ix == 0 ? (UV)run->f.seed : ix == 1 ? (UV)run->f.frame
           : ix == 2 ? (UV)run->f.v.dims : (UV)(run->f.outcome != RT_FLYING);
  OUTPUT:
    RETVAL

const char *
vehicle(rt_run *run)
  ALIAS:
    outcome = 1
  CODE:
    RETVAL = ix ? rt_outcomes[run->f.outcome] : run->f.v.m->name;
  OUTPUT:
    RETVAL

NV
time(rt_run *run)
  CODE:
    RETVAL = run->f.frame / (NV)(1 << RT_FRAME_SHIFT);
  OUTPUT:
    RETVAL

HV *
given(rt_run *run)
  PREINIT:
    int i;
  CODE:
    RETVAL = (HV *)sv_2mortal((SV *)newHV());
    for (i = 0; i < RT_START; i++)
        if (run->given[i][0]) pl_store(aTHX_ RETVAL, rt_settings[i].name, newSVpv(run->given[i], 0));
  OUTPUT:
    RETVAL

HV *
start(rt_run *run)
  PREINIT:
    int i;
  CODE:
    RETVAL = (HV *)sv_2mortal((SV *)newHV());
    for (i = 0; i < rt_settings_of(run->f.v.dims); i++)
        pl_store(aTHX_ RETVAL, rt_settings[i].name,
            newSVnv(run->f.start[i] / (NV)(rt_settings[i].unit[0] == 'd' ? RT_DEG(1) : RT_ONE)));
  OUTPUT:
    RETVAL

void
log(rt_run *run)
  PREINIT:
    int i;
  PPCODE:
    PL_LIST(run->puts);
    for (i = 0; i < run->puts; i++) {
        AV *av = newAV();
        av_push(av, newSViv(run->log[i].frame));
        av_push(av, newSVpv(rt_inputs[run->log[i].kind].name, 0));
        av_push(av, newSVpv(run->log[i].text, 0));
        mPUSHs(newRV_noinc((SV *)av));
    }

void
checks(rt_run *run)
  PREINIT:
    int i;
  PPCODE:
    PL_LIST(run->checked);
    for (i = 0; i < run->checked; i++) {
        AV *av = newAV();
        char hash[RT_NUMBER];
        rt_spell_hash(run->checks[i].hash, hash);
        av_push(av, newSViv(run->checks[i].frame));
        av_push(av, newSVpv(hash, 0));
        mPUSHs(newRV_noinc((SV *)av));
    }

void
input(rt_run *run, SV *name, SV *value)
  PREINIT:
    rt_why why;
  PPCODE:
    if (!rt_run_input(run, pl_name(aTHX_ name), pl_word(aTHX_ value), &why)) croak("%s", why.text);
    XSRETURN(1);

IV
frames(rt_run *run, SV *count = NULL)
  CODE:
    RETVAL = (IV)rt_run_frames(run, count && SvOK(count) ? (int64_t)SvIV(count) : 1);
  OUTPUT:
    RETVAL

void
fly(rt_run *run)
  PPCODE:
    rt_run_fly(run);
    XSRETURN(1);

HV *
state(rt_run *run, int raw = 0)
  CODE:
    RETVAL = pl_state(aTHX_ &run->f, raw);
  OUTPUT:
    RETVAL

HV *
plan(rt_run *run, int raw = 0)
  CODE:
    RETVAL = pl_plan(aTHX_ &run->f.plan, raw);
  OUTPUT:
    RETVAL

HV *
problem(rt_run *run)
  PREINIT:
    rt_problem p;
  CODE:
    rt_problem_of(&run->f, &p);
    RETVAL = pl_read(aTHX_ &p, pl_problem_fields, 1);
    PL_IV(RETVAL, "dimensions", p.dims);
  OUTPUT:
    RETVAL

SV *
path(rt_run *run)
  CODE:
    RETVAL = pl_path(aTHX_ run);
  OUTPUT:
    RETVAL

SV *
hash(rt_run *run)
  PREINIT:
    char hash[RT_NUMBER];
  CODE:
    rt_spell_hash(run->f.hash, hash);
    RETVAL = newSVpv(hash, 0);
  OUTPUT:
    RETVAL

SV *
record(rt_run *run)
  CODE:
    RETVAL = pl_wrap(aTHX_ "Rocket::Touchdown::Record", rt_record_of(run));
  OUTPUT:
    RETVAL

void
DESTROY(rt_run *run)
  CODE:
    rt_run_drop(run);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
