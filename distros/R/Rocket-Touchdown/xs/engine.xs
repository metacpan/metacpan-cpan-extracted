MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown

BOOT:
{
    HV *fixed  = gv_stashpvs("Rocket::Touchdown::Fixed", GV_ADD);
    HV *flight = gv_stashpvs("Rocket::Touchdown::Flight", GV_ADD);
    HV *record = gv_stashpvs("Rocket::Touchdown::Record", GV_ADD);
    HV *view   = gv_stashpvs("Rocket::Touchdown::View", GV_ADD);
    HV *raster = gv_stashpvs("Rocket::Touchdown::CLI::Raster", GV_ADD);
    newCONSTSUB(raster, "ACROSS", newSViv(TERM_W));
    newCONSTSUB(raster, "DOWN", newSViv(TERM_H));
    newCONSTSUB(raster, "MOST", newSViv(TERM_MOST));
    newCONSTSUB(fixed, "ONE", newSViv((IV)RT_ONE));
    newCONSTSUB(flight, "EVERY", newSViv(RT_EVERY));
    newCONSTSUB(flight, "NODE", newSViv(16));
    newCONSTSUB(record, "FORMAT", newSViv(RT_FORMAT));
    newCONSTSUB(view, "TRAIL", newSViv(RV_TRAIL));
    newCONSTSUB(view, "GHOST", newSViv(RV_GHOST));
    newCONSTSUB(view, "GHOSTS", newSViv(RV_GHOSTS));
    newCONSTSUB(view, "PAST", newSViv(RV_PAST));
}

IV
engine_version()
  CODE:
    RETVAL = RT_ENGINE;
  OUTPUT:
    RETVAL

SV *
plainly(SV *error)
  PREINIT:
    rt_word w;
  CODE:
    w = pl_word(aTHX_ error);
    w.length = pl_plain(w.s, w.length);
    RETVAL = newSVpvn_utf8(w.s, w.length, SvUTF8(error) ? 1 : 0);
  OUTPUT:
    RETVAL

void
vehicles()
  PREINIT:
    int i;
  PPCODE:
    PL_LIST(RT_MODELS);
    for (i = 0; i < RT_MODELS; i++) {
        HV *hv = newHV();
        PL_PV(hv, "name", rt_models[i].name);
        PL_PV(hv, "says", rt_models[i].says);
        mPUSHs(newRV_noinc((SV *)hv));
    }

HV *
constants(SV *vehicle = NULL)
  PREINIT:
    const rt_model *m;
    AV *place;
    int raw = 0, i;
  CODE:
    m = vehicle ? pl_model(aTHX_ vehicle) : rt_models;
    RETVAL = newHV();
    sv_2mortal((SV *)RETVAL);
    PL_PV(RETVAL, "vehicle", m->name);
    PL_FX(RETVAL, "gravity", RT_G);
    PL_FX(RETVAL, "exhaust", m->exhaust);
    PL_FX(RETVAL, "dry", m->dry);
    PL_FX(RETVAL, "fuel_most", m->fuel_most);
    PL_IV(RETVAL, "engines", m->engines);
    PL_FX(RETVAL, "thrust", m->thrust * m->engines);
    PL_FX(RETVAL, "throttle_least", m->throttle_least);
    PL_FX(RETVAL, "throttle_slew", m->throttle_slew);
    PL_FX(RETVAL, "gimbal_most", m->gimbal_most);
    PL_FX(RETVAL, "gimbal_slew", m->gimbal_slew);
    PL_FX(RETVAL, "length", m->length);
    PL_FX(RETVAL, "radius", m->radius);
    PL_FX(RETVAL, "foot_out", m->foot_out);
    PL_FX(RETVAL, "foot_down", m->foot_down);
    PL_FX(RETVAL, "pad_half", RT_PAD_HALF);
    PL_FX(RETVAL, "plan_above", m->plan_above);
    PL_FX(RETVAL, "plan_least", m->plan_least);
    PL_FX(RETVAL, "plan_most", m->plan_most);
    PL_FX(RETVAL, "slope", RT_SLOPE);
    PL_FX(RETVAL, "slope_slack", RT_SLOPE_SLACK);
    PL_FX(RETVAL, "safe_down", m->safe_down);
    PL_FX(RETVAL, "safe_side", m->safe_side);
    PL_FX(RETVAL, "safe_tilt", m->safe_tilt);
    PL_FX(RETVAL, "air_along", m->along);
    PL_FX(RETVAL, "air_across", m->across);
    PL_FX(RETVAL, "air_broad", m->broad);
    PL_IV(RETVAL, "nodes", RT_N);
    PL_IV(RETVAL, "frames", 1 << RT_FRAME_SHIFT);
    PL_IV(RETVAL, "steps", 1 << RT_STEP_SHIFT);
    place = newAV();
    for (i = 0; i < 2 * m->engines; i++) av_push(place, pl_sv(aTHX_ m->place[i / 2][i & 1], 0));
    PL_PUT(RETVAL, "places", newRV_noinc((SV *)place));
  OUTPUT:
    RETVAL
