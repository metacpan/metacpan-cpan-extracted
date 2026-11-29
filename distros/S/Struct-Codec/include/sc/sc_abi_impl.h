#ifndef SC_ABI_IMPL_H
#define SC_ABI_IMPL_H

/* The table behind Struct::Codec::_abi_ptr. Needs sc_abi.h and sc_codec.h. */

/* fails to compile if this and sc_abi.h disagree (C89 has no static_assert) */
#define SC_ABI_IMPL_VERSION 1
typedef char sc_abi_assert_version[(SC_ABI_IMPL_VERSION == SC_ABI_VERSION) ? 1 : -1];

static const sc_abi SC_ABI = {
    SC_ABI_VERSION,
    sc_encode,
    sc_encode_to,
    sc_decode
};

/* ---- the selftest: a structure built in C, through every entry of the
 * table, with each answer handed back in a hash for t/20-abi.t to check
 * (keys: version, data, bytes, decoded, short_got/need, exact_got/need/exact,
 * tiny_got/tiny). ---- */

static HV *sc_abi_selftest(pTHX) {
    const sc_abi *A = &SC_ABI;
    HV *r = newHV();
    HV *h = newHV();
    AV *shared = newAV();
    HV *obj = newHV();
    SV *in, *bytes, *buf;
    char small[8];
    STRLEN need = 0, blen, got;

    /* the structure: every kind, a shared referent, and an object */
    (void)hv_stores(h, "s",   newSVpvs("hello"));
    {
        SV *u = newSVpvs("caf\xc3\xa9");
        SvUTF8_on(u);
        (void)hv_stores(h, "u", u);
    }
    (void)hv_stores(h, "n",   newSViv(-5));
    (void)hv_stores(h, "big", newSVuv(UV_MAX));
    (void)hv_stores(h, "f",   newSVnv(1.5));
    /* on a wide-NV perl a third takes the decimal-digits path */
    (void)hv_stores(h, "w",   newSVnv((NV)1 / (NV)3));
    (void)hv_stores(h, "un",  newSV(0));
    av_push(shared, newSViv(1));
    av_push(shared, newSVpvs("two"));
    (void)hv_stores(h, "a",  newRV_inc((SV *)shared));
    (void)hv_stores(h, "a2", newRV_inc((SV *)shared));
    (void)hv_stores(obj, "k", newSViv(7));
    (void)hv_stores(h, "obj", sv_bless(newRV_inc((SV *)obj), gv_stashpvs("Struct::Codec::SelfTest", GV_ADD)));
    SvREFCNT_dec((SV *)shared);
    SvREFCNT_dec((SV *)obj);
    in = newRV_noinc((SV *)h);
    (void)hv_stores(r, "data", in);            /* r owns it from here */

    (void)hv_stores(r, "version", newSViv(A->abi_version));

    bytes = (A->encode)(aTHX_ in);
    (void)hv_stores(r, "bytes", bytes);
    (void)hv_stores(r, "decoded", (A->decode)(aTHX_ SvPVX(bytes), SvCUR(bytes)));

    /* a mortal's buffer stands in for caller memory */
    blen = SvCUR(bytes);
    buf  = sv_2mortal(newSV(blen + 1));
    got  = (A->encode_to)(aTHX_ in, SvPVX(buf), blen - 1, &need);
    (void)hv_stores(r, "short_got",  newSVuv((UV)got));
    (void)hv_stores(r, "short_need", newSVuv((UV)need));
    need = 0;
    got  = (A->encode_to)(aTHX_ in, SvPVX(buf), blen, &need);
    (void)hv_stores(r, "exact_got",  newSVuv((UV)got));
    (void)hv_stores(r, "exact_need", newSVuv((UV)need));
    (void)hv_stores(r, "exact",      newSVpvn(SvPVX(buf), got));

    {
        SV *five = sv_2mortal(newSViv(5));
        got = (A->encode_to)(aTHX_ five, small, sizeof small, NULL);
        (void)hv_stores(r, "tiny_got", newSVuv((UV)got));
        (void)hv_stores(r, "tiny",     newSVpvn(small, got));
    }
    return r;
}

#endif /* SC_ABI_IMPL_H */
