MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Solver

SV *
new(const char *class, ...)
  PREINIT:
    rt_problem p;
    pl_solver *s;
    SV *flight = NULL;
    int i, dims = 0;
  CODE:
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i));
        if (rt_word_is(name, "flight")) flight = ST(i + 1);
        if (rt_word_is(name, "dimensions")) dims = pl_dims(aTHX_ ST(i + 1));
    }
    if (flight && SvOK(flight))
        rt_problem_of(&((rt_run *)pl_unwrap(aTHX_ flight, "Rocket::Touchdown::Flight"))->f, &p);
    else {
        rt_why why;
        rt_run *run = rt_run_new(rt_models, dims ? dims : 2, 1, NULL, 0, &why);
        rt_problem_of(&run->f, &p);
        rt_run_drop(run);
    }
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i));
        if (rt_word_is(name, "flight") || rt_word_is(name, "dimensions")) continue;
        pl_fill(aTHX_ &p, pl_problem_fields, "problem", ST(i), ST(i + 1));
    }
    Newxz(s, 1, pl_solver);
    s->p = p;
    RETVAL = pl_wrap(aTHX_ class, s);
  OUTPUT:
    RETVAL

void
set(pl_solver *s, ...)
  PREINIT:
    int i;
  PPCODE:
    for (i = 1; i + 1 < items; i += 2)
        pl_fill(aTHX_ &s->p, pl_problem_fields, "problem", ST(i), ST(i + 1));
    XSRETURN(1);

void
cold(pl_solver *s, int passes = RT_COLD_PASSES, int evals = RT_COLD_EVALS)
  PPCODE:
    rt_gfold_cold(&s->p, &s->plan);
    rt_gfold_solve(&s->p, &s->plan, &s->kept, passes, evals);
    s->solved = 1;
    XSRETURN(1);

void
warm(pl_solver *s, SV *later = NULL, int passes = RT_WARM_PASSES, int evals = RT_WARM_EVALS)
  PREINIT:
    rt_fx dt;
  PPCODE:
    dt = later && SvOK(later) ? pl_number(aTHX_ "later", later) : RT_FRAME_TIME;
    if (!s->solved) croak("nothing to start warm from");
    rt_gfold_shift(&s->plan, dt);
    rt_gfold_solve(&s->p, &s->plan, &s->kept, passes, evals);
    XSRETURN(1);

HV *
problem(pl_solver *s, int raw = 0)
  CODE:
    RETVAL = pl_read(aTHX_ &s->p, pl_problem_fields, raw);
    PL_IV(RETVAL, "dimensions", s->p.dims);
  OUTPUT:
    RETVAL

HV *
plan(pl_solver *s, int raw = 0)
  CODE:
    if (!s->solved) croak("nothing has been solved");
    RETVAL = pl_plan(aTHX_ &s->plan, raw);
  OUTPUT:
    RETVAL

void
DESTROY(pl_solver *s)
  CODE:
    Safefree(s);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
