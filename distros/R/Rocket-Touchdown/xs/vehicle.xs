MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Vehicle

SV *
new(const char *class, ...)
  PREINIT:
    rt_vehicle v, *p;
    rt_fx across = 0, away = 0;
    int i;
  CODE:
    memset(&v, 0, sizeof v);
    v.m = rt_models;
    v.dims = 2;
    for (i = 1; i + 1 < items; i += 2) {
        rt_word name = pl_word(aTHX_ ST(i));
        if (rt_word_is(name, "type")) v.m = pl_model(aTHX_ ST(i + 1));
        else if (rt_word_is(name, "dimensions")) v.dims = pl_dims(aTHX_ ST(i + 1));
        else if (rt_word_is(name, "crosspitch")) away = pl_number(aTHX_ "crosspitch", ST(i + 1));
        else if (rt_word_is(name, "crossrate")) v.spin[0] = -pl_number(aTHX_ "crossrate", ST(i + 1));
        else if (rt_word_is(name, "roll")) v.spin[2] = pl_number(aTHX_ "roll", ST(i + 1));
        else if (rt_word_is(name, "out")) v.out = (int)(pl_number(aTHX_ "out", ST(i + 1)) >> 32);
        else pl_fill(aTHX_ &v, pl_vehicle_fields, "vehicle", ST(i), ST(i + 1));
    }
    if (v.dims == 3) {
        across = v.pitch;
        v.spin[1] = v.rate;
        v.pitch = v.rate = 0;
        rt_lean_to(&v, across, away);
    }
    Newx(p, 1, rt_vehicle);
    *p = v;
    RETVAL = pl_wrap(aTHX_ class, p);
  OUTPUT:
    RETVAL

void
step(rt_vehicle *v, ...)
  ALIAS:
    hold = 1
  PREINIT:
    static const char *const names[] =
        { "throttle", "gimbal", "crossgimbal", "wind", "crosswind", "pitch", "crosspitch", "lift" };
    rt_fx with[8];
    IV steps = 1;
    int i, j;
  PPCODE:
    memset(with, 0, sizeof with);
    for (i = 1; i + 1 < items; i += 2) {
        const char *name = SvPV_nolen(ST(i));
        rt_fx n;
        if (strEQ(name, "steps")) { steps = SvIV(ST(i + 1)); continue; }
        n = pl_number(aTHX_ name, ST(i + 1));
        for (j = 0; j < 8 && strNE(name, names[j]); j++) continue;
        if (j == 8) croak("%s is nothing to fly with", name);
        with[j] = n;
    }
    if (ix) {
        rt_flight f;                /* as much of one as points and steps */
        Zero(&f, 1, rt_flight);
        f.v = *v;
        while (steps-- > 0) {
            f.want.lift = with[7];
            if (v->dims == 2) {
                f.want.pitch = with[5];
                rt_step_plane(&f.v, rt_throttle_for(&f.v, &f.want), rt_gimbal_for(&f.v, &f.want, 0), with[3]);
            }
            else {
                rt_point(&f, with[5], with[6]);
                rt_gimbals_for(&f.v, &f.want, 0, &f.gimbal, &f.gimbal_y);
                rt_step_space(&f.v, rt_throttle_for(&f.v, &f.want), f.gimbal, f.gimbal_y, with[3], with[4]);
            }
        }
        *v = f.v;
    }
    else while (steps-- > 0) {
        if (v->dims == 2) rt_step_plane(v, with[0], with[1], with[3]);
        else rt_step_space(v, with[0], with[1], with[2], with[3], with[4]);
    }
    XSRETURN(1);

HV *
state(rt_vehicle *v, int raw = 0)
  CODE:
    RETVAL = pl_read(aTHX_ v, pl_vehicle_fields, raw);
    PL_FX(RETVAL, "mass", rt_mass(v));
    PL_FX(RETVAL, "com", rt_com(v));
    PL_FX(RETVAL, "inertia", rt_inertia(v));
    PL_FX(RETVAL, "clearance", rt_clearance(v));
    PL_FX(RETVAL, "foot_x", rt_foot_x(v));
    PL_FX(RETVAL, "foot_y", rt_foot_y(v));
    PL_FX(RETVAL, "ax", v->ax);
    PL_FX(RETVAL, "az", v->az);
    PL_FX(RETVAL, "ay", v->ay);
    pl_axis(aTHX_ RETVAL, v, raw);
    PL_PV(RETVAL, "outcome", rt_outcomes[rt_judge(v)]);
  OUTPUT:
    RETVAL

void
DESTROY(rt_vehicle *v)
  CODE:
    Safefree(v);

IV
CLONE_SKIP(...)
  CODE:
    RETVAL = 1;
  OUTPUT:
    RETVAL
