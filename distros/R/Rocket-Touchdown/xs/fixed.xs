MODULE = Rocket::Touchdown  PACKAGE = Rocket::Touchdown::Fixed

IV
mul(IV a, IV b)
  ALIAS:
    div   = 1
    hypot = 2
    lean  = 3
  CODE:
    switch (ix) {
    case 0:  RETVAL = (IV)rt_mul(a, b); break;
    case 1:
        if (!b) croak("division by zero");
        RETVAL = (IV)rt_div(a, b);
        break;
    case 2:  RETVAL = (IV)rt_hypot(a, b); break;
    default: RETVAL = (IV)rt_lean(a, b); break;
    }
  OUTPUT:
    RETVAL

IV
sqrt(IV a)
  ALIAS:
    exp     = 1
    density = 2
    sin     = 3
    cos     = 4
  PREINIT:
    rt_fx s, c;
  CODE:
    switch (ix) {
    case 0:  RETVAL = (IV)rt_sqrt(a); break;
    case 1:  RETVAL = (IV)rt_exp(a); break;
    case 2:  RETVAL = (IV)rt_density(a); break;
    default:
        rt_sincos(a, &s, &c);
        RETVAL = (IV)(ix == 3 ? s : c);
        break;
    }
  OUTPUT:
    RETVAL

UV
isqrt(UV a)
  CODE:
    RETVAL = (UV)rt_isqrt(a);
  OUTPUT:
    RETVAL

void
unit(IV x, IV y)
  PREINIT:
    rt_fx ex, ey, n;
  PPCODE:
    n = rt_unit(x, y, &ex, &ey);
    EXTEND(SP, 3);
    mPUSHi((IV)n);
    mPUSHi((IV)ex);
    mPUSHi((IV)ey);

SV *
parse(SV *text)
  PREINIT:
    STRLEN len;
    const char *s;
    rt_fx v;
  CODE:
    s = SvPV_const(text, len);
    RETVAL = rt_parse(s, len, &v) ? newSViv((IV)v) : newSV(0);
  OUTPUT:
    RETVAL

IV
to_micro(IV a)
  CODE:
    RETVAL = (IV)rt_to_micro(a);
  OUTPUT:
    RETVAL

SV *
text(IV a)
  PREINIT:
    char spelt[RT_NUMBER];
  CODE:
    rt_spell(a, spelt);
    RETVAL = newSVpv(spelt, 0);
  OUTPUT:
    RETVAL

void
read_text(SV *text)
  PREINIT:
    rt_word w;
    rt_fx v;
    char spelt[RT_NUMBER];
  PPCODE:
    w = pl_word(aTHX_ text);
    if (!rt_parse(w.s, w.length, &v)) XSRETURN_EMPTY;
    rt_spell(v, spelt);
    EXTEND(SP, 2);
    mPUSHi((IV)v);
    mPUSHp(spelt, strlen(spelt));

NV
number(IV a)
  CODE:
    RETVAL = PL_NV(a);
  OUTPUT:
    RETVAL

void
random(UV seed, IV count)
  ALIAS:
    normal = 1
  PREINIT:
    rt_rng r;
    IV i;
  PPCODE:
    rt_rng_seed(&r, seed);
    EXTEND(SP, count);
    for (i = 0; i < count; i++) {
        if (ix) mPUSHi((IV)rt_rng_normal(&r));
        else    mPUSHu((UV)rt_rng_next(&r));
    }

UV
hash(...)
  PREINIT:
    uint64_t h = RT_HASH_START;
    int i;
  CODE:
    for (i = 0; i < items; i++) h = rt_hash(h, SvIV(ST(i)));
    RETVAL = (UV)h;
  OUTPUT:
    RETVAL
