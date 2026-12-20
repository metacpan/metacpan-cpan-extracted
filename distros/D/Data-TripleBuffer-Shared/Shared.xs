#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "triplebuffer.h"

#define TB_CLASS "Data::TripleBuffer::Shared"

#define EXTRACT(sv) \
    if (!sv_isobject(sv) || !sv_derived_from(sv, TB_CLASS)) \
        croak("Expected a " TB_CLASS " object"); \
    SV *referent = sv_2mortal(SvREFCNT_inc(SvRV(sv))); \
    TbHandle *h = INT2PTR(TbHandle *, SvIV(referent)); \
    if (!h) croak("Attempted to use a destroyed " TB_CLASS " object"); \
    TbHandle *h0 = h; PERL_UNUSED_VAR(h0)

#define REEXTRACT(sv) \
    if (!SvROK(sv) || SvRV(sv) != referent || INT2PTR(TbHandle *, SvIV(referent)) != h0) \
        croak(TB_CLASS " object replaced or destroyed during the call")

#ifdef HAVE_PDL
#include <pdlcore.h>
static const pdl_datatypes tb_pdl_types[TB_NTYPES] =
    { PDL_D, PDL_F, PDL_LL, PDL_L, PDL_S, PDL_SB, PDL_ULL, PDL_UL, PDL_US, PDL_B };

static void tb_pdl_nofree(pdl *p, Size_t param) {
    dTHX;
    p->data = NULL;
    SvREFCNT_dec(INT2PTR(SV *, param));
}

static Core *tb_boot_pdl(pTHX) {
    perl_require_pv("PDL/Lite.pm");
    if (SvTRUE(ERRSV)) croak("%s", SvPV_nolen(ERRSV));
    SV *coresv = get_sv("PDL::SHARE", 0);
    if (!coresv) croak(TB_CLASS ": PDL::Core not loadable (needed for as_pdl_alias)");
    Core *core = INT2PTR(Core *, SvIV(coresv));
    if (!core) croak(TB_CLASS ": got a NULL PDL Core pointer");
    if (core->Version != PDL_CORE_VERSION)
        croak(TB_CLASS ": please rebuild against the installed PDL (Core version mismatch)");
    return core;
}
#endif

static int tb_decimal(const char **p, const char *end, uint64_t max, uint64_t *out) {
    const char *s = *p;
    uint64_t value = 0;
    while (s < end && *s >= '0' && *s <= '9') {
        unsigned digit = (unsigned)(*s - '0');
        if (value > max / 10 || (value == max / 10 && digit > max % 10)) return 0;
        value = value * 10 + digit;
        s++;
    }
    if (s == *p) return 0;
    *p = s;
    *out = value;
    return 1;
}

static UV tb_uint_nomg(pTHX_ SV *sv, UV max, const char *name) {
    if (SvIOK(sv)) {
        if ((SvIsUV(sv) || SvIVX(sv) >= 0) && SvUVX(sv) <= max) return SvUVX(sv);
    } else if (SvOK(sv)) {
        STRLEN len;
        const char *str = SvPV_nomg(sv, len);
        const char *end = str + len;
        uint64_t value;
        if (tb_decimal(&str, end, max, &value) && str == end) return (UV)value;
    }
    croak("%s must be an integer between 0 and %" UVuf, name, max);
}

static UV tb_uint(pTHX_ SV *sv, UV max, const char *name) {
    SvGETMAGIC(sv);
    return tb_uint_nomg(aTHX_ sv, max, name);
}

static double tb_number(pTHX_ SV *sv, const char *name) {
    if (!SvOK(sv) || !looks_like_number(sv))
        croak("%s must be a finite number", name);
    double value = (double)SvNV_nomg(sv);
    if (!isfinite(value)) croak("%s must be a finite number", name);
    return value;
}

static double tb_timeout(pTHX_ SV *sv, double fallback) {
    if (!sv) return fallback;
    SvGETMAGIC(sv);
    if (!SvOK(sv)) return fallback;
    double value = tb_number(aTHX_ sv, "timeout");
    if (value < 0) croak("timeout must be >= 0");
    return value;
}

static const char *tb_label(pTHX_ SV *sv) {
    SV *label = sv_2mortal(newSVsv(sv));
    if (!SvOK(label)) return NULL;
    STRLEN len;
    const char *str = SvPVbyte(label, len);
    if (memchr(str, '\0', len)) croak("path or name contains a null byte");
    return str;
}

static SV *tb_object(pTHX_ HV *stash, TbHandle *h) {
    SV *ref = newRV_noinc(newSViv(PTR2IV(h)));
    return sv_bless(ref, stash);
}

static const char *tb_arg_bytes(pTHX_ SV *sv, STRLEN *len) {
    SV *copy = sv_2mortal(newSVsv(sv));
    *len = 0;
    return SvOK(copy) ? SvPVbyte(copy, *len) : NULL;
}

static void tb_shape_arg(pTHX_ TbLayout *layout, SV *shape, const char *who) {
    SvGETMAGIC(shape);
    if (!SvROK(shape) || SvTYPE(SvRV(shape)) != SVt_PVAV)
        croak("%s: shape must be an array reference", who);
    AV *dims = (AV *)sv_2mortal(SvREFCNT_inc(SvRV(shape)));
    SSize_t last = av_len(dims);
    if (last < 0 || last >= TB_MAX_DIMS)
        croak("%s: shape must have between 1 and %d dimensions", who, TB_MAX_DIMS);
    layout->ndim = (uint32_t)(last + 1);
    for (uint32_t i = 0; i < layout->ndim; i++) {
        SV **entry = av_fetch(dims, i, 0);
        if (!entry) croak("%s: missing dimension", who);
        layout->shape[i] = tb_uint(aTHX_ *entry, UV_MAX, "dimension");
        if (!layout->shape[i]) croak("%s: dimensions must be >= 1", who);
    }
}

static int tb_parse_type(TbField *f, const char *type, size_t len, const char *who) {
    const char *end = type + len;
    const char *bracket = memchr(type, '[', len);
    size_t base_len = bracket ? (size_t)(bracket - type) : len;
    if (base_len == 3 && !memcmp(type, "str", 3))
        croak("%s: str[N] is not supported in frame layouts", who);
    int dtype = tb_dtype_from_name(type, base_len);
    if (dtype < 0) return 0;
    f->dtype = (uint8_t)dtype;
    if (!bracket) return 1;

    const char *p = bracket + 1;
    for (;;) {
        if (f->ndim == TB_MAX_DIMS || p == end || *p == '0' ||
            !tb_decimal(&p, end, UINT64_MAX, &f->shape[f->ndim])) return 0;
        f->ndim++;
        if (p == end || *p != ',') break;
        p++;
    }
    return end - p == 1 && *p == ']';
}

static void tb_layout_arg(pTHX_ TbGeometry *geo, AV *av, const char *who) {
    SSize_t last = av_len(av);
    if (last < 1 || last >= 2 * TB_MAX_FIELDS || !(last & 1))
        croak("%s: layout must contain 1 to %d name/type pairs", who, TB_MAX_FIELDS);
    geo->nfields = (uint32_t)(last + 1) / 2;
    size_t bytes = geo->nfields * sizeof(TbField);
    SV *storage = sv_2mortal(newSV(0));
    SvUPGRADE(storage, SVt_PV);
    geo->fields = (TbField *)SvGROW(storage, bytes + 1);
    memset(geo->fields, 0, bytes);
    for (uint32_t i = 0; i < geo->nfields; i++) {
        TbField *f = &geo->fields[i];
        SV **entry = av_fetch(av, 2 * i, 0);
        STRLEN len;
        const char *name = entry ? tb_arg_bytes(aTHX_ *entry, &len) : NULL;
        if (!name || !len || len > TB_MAX_NAME || memchr(name, 0, len))
            croak("%s: invalid field name", who);
        memcpy(f->name, name, len);
        f->name_len = (uint16_t)len;
        entry = av_fetch(av, 2 * i + 1, 0);
        const char *type = entry ? tb_arg_bytes(aTHX_ *entry, &len) : NULL;
        if (!type || !tb_parse_type(f, type, len, who))
            croak("%s: invalid type for '%s'", who, f->name);
    }
}

static SV *tb_construct(pTHX_ I32 ax, I32 items, int memfd) {
    const char *who = memfd ? TB_CLASS "->new_memfd" : TB_CLASS "->new";
    HV *stash = gv_stashsv(ST(0), GV_ADD);
    SV *spec = sv_2mortal(newSVsv(ST(2)));
    int attach = !SvOK(spec);
    int structured = SvROK(spec) && SvTYPE(SvRV(spec)) == SVt_PVAV;
    I32 first_opt = attach || structured ? 3 : 4;
    if (items < first_opt || (items - first_opt) % 2)
        croak("%s: expected key/value options", who);
    if (attach && memfd) croak("%s: dtype and shape or layout required", who);

    TbGeometry geo = { .layout = { .slots = 3, .keep = 1 } };
    STRLEN len;
    if (structured) {
        tb_layout_arg(aTHX_ &geo, (AV *)SvRV(spec), who);
    } else if (!attach) {
        const char *name = SvPVbyte(spec, len);
        int dtype = tb_dtype_from_name(name, len);
        if (dtype < 0) croak("%s: unknown dtype", who);
        geo.layout.dtype = (uint32_t)dtype;
        tb_shape_arg(aTHX_ &geo.layout, ST(3), who);
    }

    mode_t mode = 0600;
    int auto_notify = 0, have_slots = 0, have_keep = 0;
    for (I32 i = first_opt; i < items; i += 2) {
        const char *key = SvPVbyte(ST(i), len);
        if (len == 5 && memcmp(key, "slots", 5) == 0) {
            geo.layout.slots = (uint32_t)tb_uint(aTHX_ ST(i + 1), TB_MAX_SLOTS, "slots");
            have_slots = 1;
        } else if (len == 4 && memcmp(key, "keep", 4) == 0) {
            geo.layout.keep = (uint32_t)tb_uint(aTHX_ ST(i + 1), TB_MAX_SLOTS, "keep");
            have_keep = 1;
        } else if (len == 4 && memcmp(key, "mode", 4) == 0)
            mode = (mode_t)tb_uint(aTHX_ ST(i + 1), 0777, "file mode");
        else if (len == 6 && memcmp(key, "notify", 6) == 0)
            auto_notify = SvTRUE(ST(i + 1));
        else
            croak("%s: unknown option '%s'", who, key);
    }
    char errbuf[TB_ERR_BUFLEN];
    if (!attach && !tb_geometry(&geo, 0, errbuf)) croak("%s: %s", who, errbuf);
    const char *label = tb_label(aTHX_ ST(1));
    TbHandle *h = memfd ? tb_create_memfd(label, &geo, auto_notify, errbuf)
                        : tb_create(label, attach ? NULL : &geo, mode, auto_notify, errbuf);
    if (!h) croak("%s: %s", who, errbuf);
    if (attach && ((have_slots && geo.layout.slots != h->geo.layout.slots) ||
                   (have_keep && geo.layout.keep != h->geo.layout.keep))) {
        tb_destroy(h);
        croak("%s: triple buffer geometry mismatch", who);
    }
    return tb_object(aTHX_ stash, h);
}

static unsigned tb_slot(pTHX_ TbHandle *h, UV slot) {
    if (slot >= h->geo.layout.slots) croak("slot out of range");
    tb_refresh_pid(h);
    return (unsigned)slot;
}

static void tb_need_claim(pTHX_ TbHandle *h, unsigned slot) {
    if (h->claimed != (int)slot) croak("slot is not claimed for writing");
}

static void tb_need_pin(pTHX_ TbHandle *h, unsigned slot) {
    if (!h->depth[slot]) croak("slot is not held for reading");
}

static void tb_need_view(pTHX_ TbHandle *h, unsigned slot) {
    if (h->claimed != (int)slot && !h->depth[slot])
        croak("slot is not claimed or held");
}

static const TbField *tb_named_field(pTHX_ TbHandle *h, const char *name, STRLEN len,
                                     const char *who) {
    const TbField *f = tb_find_field(&h->geo, h->geo.nfields, name, len);
    if (!f) croak("%s: unknown field '%s'", who, name);
    return f;
}

#define FIELD_ARG(sv, who) \
    STRLEN name_len; \
    const char *name = (sv) ? tb_arg_bytes(aTHX_ (sv), &name_len) : NULL; \
    REEXTRACT(self); \
    const TbField *field = name ? tb_named_field(aTHX_ h, name, name_len, who) : NULL

static uint64_t tb_encode_numeric(pTHX_ uint8_t dtype, SV *sv) {
    SvGETMAGIC(sv);
    if (dtype == TB_F32) {
        float value = (float)SvNV_nomg(sv);
        uint32_t bits;
        memcpy(&bits, &value, sizeof bits);
        return bits;
    }
    if (dtype == TB_F64) {
        double value = (double)SvNV_nomg(sv);
        uint64_t bits;
        memcpy(&bits, &value, sizeof bits);
        return bits;
    }
    return dtype <= TB_I8 ? (uint64_t)SvIV_nomg(sv) : (uint64_t)SvUV_nomg(sv);
}

static SV *tb_decode_numeric(pTHX_ uint8_t dtype, const char *data) {
    uint64_t bits = 0;
    memcpy(&bits, data, tb_itemsize_tab[dtype]);
    switch (dtype) {
        case TB_I8:  return newSViv((int8_t)bits);
        case TB_I16: return newSViv((int16_t)bits);
        case TB_I32: return newSViv((int32_t)bits);
        case TB_I64: return newSViv((int64_t)bits);
        case TB_U8:  return newSVuv((uint8_t)bits);
        case TB_U16: return newSVuv((uint16_t)bits);
        case TB_U32: return newSVuv((uint32_t)bits);
        case TB_U64: return newSVuv(bits);
        case TB_F32: {
            uint32_t raw = (uint32_t)bits;
            float value;
            memcpy(&value, &raw, sizeof value);
            return newSVnv(value);
        }
        case TB_F64: {
            double value;
            memcpy(&value, &bits, sizeof value);
            return newSVnv(value);
        }
    }
    return &PL_sv_undef;
}

static int tb_acquire_frames(pTHX_ TbHandle *h, UV n, TbAcquired *frames) {
    tb_refresh_pid(h);
    unsigned limit = n < h->geo.layout.keep ? (unsigned)n : h->geo.layout.keep;
    int count = tb_acquire(h, limit, frames);
    if (count == -1) croak("no free reader slots");
    if (count == -2) croak("invalid published frame sequence");
    if (count == -3) croak("too many acquires of the same slot");
    return count;
}

static AV *tb_shape_av(pTHX_ TbHandle *h) {
    AV *shape = newAV();
    for (unsigned i = 0; i < h->geo.layout.ndim; i++)
        av_push(shape, newSVuv((UV)h->geo.layout.shape[i]));
    return shape;
}

static SV *tb_layout_sv(pTHX_ TbHandle *h) {
    if (!h->geo.nfields) return &PL_sv_undef;
    AV *av = newAV();
    av_extend(av, 2 * h->geo.nfields - 1);
    for (uint32_t i = 0; i < h->geo.nfields; i++) {
        const TbField *f = &h->geo.fields[i];
        SV *type = newSVpv(tb_name_tab[f->dtype], 0);
        if (f->ndim) {
            for (uint8_t j = 0; j < f->ndim; j++)
                sv_catpvf(type, "%c%" UVuf, j ? ',' : '[', (UV)f->shape[j]);
            sv_catpvs(type, "]");
        }
        av_push(av, newSVpvn(f->name, f->name_len));
        av_push(av, type);
    }
    return newRV_noinc((SV *)av);
}

MODULE = Data::TripleBuffer::Shared  PACKAGE = Data::TripleBuffer::Shared

PROTOTYPES: DISABLE

SV *
new(class, label, spec, ...)
    SV *class
    SV *label
    SV *spec
  ALIAS:
    new_memfd = 1
  CODE:
    PERL_UNUSED_VAR(class);
    PERL_UNUSED_VAR(label);
    PERL_UNUSED_VAR(spec);
    RETVAL = tb_construct(aTHX_ ax, items, ix);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fdsv)
    SV *class
    SV *fdsv
  CODE:
    char errbuf[TB_ERR_BUFLEN];
    HV *stash = gv_stashsv(class, GV_ADD);
    int fd = (int)tb_uint(aTHX_ fdsv, INT_MAX, "fd");
    TbHandle *h = tb_open_fd(fd, errbuf);
    if (!h) croak(TB_CLASS "->new_from_fd: %s", errbuf);
    RETVAL = tb_object(aTHX_ stash, h);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (!sv_isobject(self) || !sv_derived_from(self, TB_CLASS)) return;
    TbHandle *h = INT2PTR(TbHandle *, SvIV(SvRV(self)));
    if (!h) return;
    sv_setiv(SvRV(self), 0);
    tb_destroy(h);

SV *
writer_slot(self, timeoutsv = NULL)
    SV *self
    SV *timeoutsv
  PREINIT:
    EXTRACT(self);
  CODE:
    double timeout = tb_timeout(aTHX_ timeoutsv, 0);
    REEXTRACT(self);
    double deadline = timeout > 0 ? tb_now() + timeout : 0;
    TbHeader *hdr = &h->shared->hdr;
    int slot;
    for (;;) {
        if (UNLIKELY(PL_sig_pending)) {
            PERL_ASYNC_CHECK();
            REEXTRACT(self);
        }
        tb_refresh_pid(h);
        uint32_t observed = __atomic_load_n(&hdr->slot_wake, __ATOMIC_ACQUIRE);
        slot = tb_try_writer(h, observed);
        if (slot >= 0 || !timeout || h->claimed >= 0) break;
        double remaining = deadline - tb_now();
        if (remaining <= 0) break;
        if (tb_wait(&hdr->slot_wake, observed, remaining) < 0 &&
            errno != EAGAIN && errno != ETIMEDOUT && errno != EINTR)
            croak("futex wait: %s", strerror(errno));
    }
    if (slot < 0) __atomic_add_fetch(&hdr->claims_failed, 1, __ATOMIC_RELAXED);
    RETVAL = slot < 0 ? &PL_sv_undef : newSViv(slot);
  OUTPUT:
    RETVAL

UV
publish(self, slotsv, tssv)
    SV *self
    SV *slotsv
    SV *tssv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    SvGETMAGIC(tssv);
    double timestamp = tb_number(aTHX_ tssv, "timestamp");
    REEXTRACT(self);
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_claim(aTHX_ h, slot);
    uint64_t seq = tb_seq(h);
    if (seq == UINT64_MAX) croak("publish sequence exhausted");
    tb_publish(h, slot, ++seq, timestamp);
    RETVAL = (UV)seq;
  OUTPUT:
    RETVAL

void
abort(self, slotsv)
    SV *self
    SV *slotsv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    REEXTRACT(self);
    tb_need_claim(aTHX_ h, tb_slot(aTHX_ h, raw));
    tb_end_claim(h);

void
acquire_latest(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    if (GIMME_V != G_LIST) croak("acquire_latest requires list context");
    TbAcquired frames[TB_MAX_SLOTS];
    if (tb_acquire_frames(aTHX_ h, 1, frames)) {
        SP = PL_stack_base + ax - 1;
        EXTEND(SP, 3);
        PUSHs(sv_2mortal(newSViv(frames[0].slot)));
        PUSHs(sv_2mortal(newSVuv((UV)frames[0].seq)));
        PUSHs(sv_2mortal(newSVnv((NV)frames[0].timestamp)));
    }

void
acquire_recent(self, countsv)
    SV *self
    SV *countsv
  PREINIT:
    EXTRACT(self);
  PPCODE:
    if (GIMME_V != G_LIST) croak("acquire_recent requires list context");
    UV n = tb_uint(aTHX_ countsv, UV_MAX, "frame count");
    REEXTRACT(self);
    TbAcquired frames[TB_MAX_SLOTS];
    int count = tb_acquire_frames(aTHX_ h, n, frames);
    SP = PL_stack_base + ax - 1;
    EXTEND(SP, count);
    for (int i = 0; i < count; i++) {
        AV *frame = newAV();
        av_push(frame, newSViv(frames[i].slot));
        av_push(frame, newSVuv((UV)frames[i].seq));
        av_push(frame, newSVnv((NV)frames[i].timestamp));
        PUSHs(sv_2mortal(newRV_noinc((SV *)frame)));
    }

void
release(self, slotsv)
    SV *self
    SV *slotsv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    REEXTRACT(self);
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_pin(aTHX_ h, slot);
    tb_release(h, slot);

UV
ptr(self, slotsv, namesv = NULL)
    SV *self
    SV *slotsv
    SV *namesv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    FIELD_ARG(namesv, "ptr");
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_view(aTHX_ h, slot);
    RETVAL = PTR2UV(tb_data(h, slot) + (field ? field->offset : 0));
  OUTPUT:
    RETVAL

SV *
get(self, slotsv, namesv)
    SV *self
    SV *slotsv
    SV *namesv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    FIELD_ARG(namesv, "get");
    if (!field) croak("get: field name required");
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_view(aTHX_ h, slot);
    const char *data = tb_data(h, slot) + field->offset;
    RETVAL = field->ndim ? newSVpvn(data, field->bytes)
                        : tb_decode_numeric(aTHX_ field->dtype, data);
  OUTPUT:
    RETVAL

void
set(self, slotsv, namesv, value)
    SV *self
    SV *slotsv
    SV *namesv
    SV *value
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    FIELD_ARG(namesv, "set");
    if (!field) croak("set: field name required");
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_claim(aTHX_ h, slot);
    uint64_t bits;
    STRLEN len = field->bytes;
    const char *data = (const char *)&bits;
    if (field->ndim)
        data = SvPVbyte(value, len);
    else
        bits = tb_encode_numeric(aTHX_ field->dtype, value);
    REEXTRACT(self);
    slot = tb_slot(aTHX_ h, raw);
    tb_need_claim(aTHX_ h, slot);
    if (len != field->bytes)
        croak("set: expected %" UVuf " bytes, got %" UVuf, (UV)field->bytes, (UV)len);
    memcpy(tb_data(h, slot) + field->offset, data, len);

SV *
read(self, slotsv)
    SV *self
    SV *slotsv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    REEXTRACT(self);
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_pin(aTHX_ h, slot);
    RETVAL = newSVpvn(tb_data(h, slot), h->geo.frame_bytes);
  OUTPUT:
    RETVAL

UV
write(self, slotsv, bytes)
    SV *self
    SV *slotsv
    SV *bytes
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    STRLEN len;
    const char *data = SvPVbyte(bytes, len);
    REEXTRACT(self);
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_claim(aTHX_ h, slot);
    if (len != h->geo.frame_bytes)
        croak("write: expected %" UVuf " bytes, got %" UVuf, (UV)h->geo.frame_bytes, (UV)len);
    memcpy(tb_data(h, slot), data, len);
    RETVAL = (UV)len;
  OUTPUT:
    RETVAL

bool
built_with_pdl()
  CODE:
#ifdef HAVE_PDL
    RETVAL = 1;
#else
    RETVAL = 0;
#endif
  OUTPUT:
    RETVAL

SV *
as_pdl_alias(self, slotsv, namesv = NULL)
    SV *self
    SV *slotsv
    SV *namesv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV raw = tb_uint(aTHX_ slotsv, UV_MAX, "slot");
    FIELD_ARG(namesv, "as_pdl_alias");
    if (!field && h->geo.nfields) croak("as_pdl_alias: field name required for a layout frame");
#ifdef HAVE_PDL
    unsigned slot = tb_slot(aTHX_ h, raw);
    tb_need_view(aTHX_ h, slot);
    Core *core = tb_boot_pdl(aTHX);
    REEXTRACT(self);
    slot = tb_slot(aTHX_ h, raw);
    tb_need_view(aTHX_ h, slot);
    PDL_Indx dims[TB_MAX_DIMS];
    unsigned nd = field ? field->ndim : h->geo.layout.ndim;
    const uint64_t *shape = field ? field->shape : h->geo.layout.shape;
    for (unsigned i = 0; i < nd; i++) dims[i] = (PDL_Indx)shape[nd - 1 - i];
    pdl *p = core->pdlnew();
    if (!p) croak(TB_CLASS ": PDL->pdlnew failed");
    p->datatype = tb_pdl_types[field ? field->dtype : h->geo.layout.dtype];
    pdl_error err = core->setdims(p, dims, (PDL_Indx)nd);
    if (err.error) {
        core->destroy(p);
        croak(TB_CLASS ": PDL->setdims failed");
    }
    p->data = tb_data(h, slot) + (field ? field->offset : 0);
    p->nbytes = (PDL_Indx)(field ? field->bytes : h->geo.frame_bytes);
    p->state |= PDL_DONTTOUCHDATA | PDL_ALLOCATED;
    if (h->claimed != (int)slot) p->state |= PDL_READONLY;
    SV *owner = newSVsv(self);
    err = core->add_deletedata_magic(p, tb_pdl_nofree, (Size_t)PTR2UV(owner));
    if (err.error) {
        SvREFCNT_dec(owner);
        core->destroy(p);
        croak(TB_CLASS ": PDL->add_deletedata_magic failed");
    }
    RETVAL = newSV(0);
    core->SetSV_PDL(RETVAL, p);
#else
    PERL_UNUSED_VAR(raw);
    croak(TB_CLASS ": as_pdl_alias needs the module built with PDL installed");
    RETVAL = &PL_sv_undef;
#endif
  OUTPUT:
    RETVAL

SV *
wait_for_publish(self, seqsv, timeoutsv = NULL)
    SV *self
    SV *seqsv
    SV *timeoutsv
  PREINIT:
    EXTRACT(self);
  CODE:
    UV expected = tb_uint(aTHX_ seqsv, UV_MAX, "sequence");
    double timeout = tb_timeout(aTHX_ timeoutsv, -1);
    REEXTRACT(self);
    double deadline = timeout > 0 ? tb_now() + timeout : 0;
    uint32_t *wake = &h->shared->hdr.pub_wake;
    RETVAL = &PL_sv_undef;
    for (;;) {
        if (UNLIKELY(PL_sig_pending)) {
            PERL_ASYNC_CHECK();
            REEXTRACT(self);
        }
        uint32_t observed = __atomic_load_n(wake, __ATOMIC_ACQUIRE);
        uint64_t seq = tb_seq(h);
        if (seq > expected) {
            RETVAL = newSVuv((UV)seq);
            break;
        }
        if (!timeout) break;
        double remaining = timeout < 0 ? -1 : deadline - tb_now();
        if (timeout > 0 && remaining <= 0) break;
        if (tb_wait(wake, observed, remaining) < 0 &&
            errno != EAGAIN && errno != ETIMEDOUT && errno != EINTR)
            croak("futex wait: %s", strerror(errno));
    }
  OUTPUT:
    RETVAL

UV
seq(self)
    SV *self
  ALIAS:
    slots       = 1
    keep        = 2
    frame_bytes = 3
    itemsize    = 4
  PREINIT:
    EXTRACT(self);
  CODE:
    switch (ix) {
        case 1: RETVAL = h->geo.layout.slots; break;
        case 2: RETVAL = h->geo.layout.keep; break;
        case 3: RETVAL = (UV)h->geo.frame_bytes; break;
        case 4:
            if (h->geo.nfields) croak("itemsize: layout frames have no single element size");
            RETVAL = tb_itemsize_tab[h->geo.layout.dtype];
            break;
        default: RETVAL = (UV)tb_seq(h); break;
    }
  OUTPUT:
    RETVAL

SV *
dtype(self, namesv = NULL)
    SV *self
    SV *namesv
  PREINIT:
    EXTRACT(self);
  CODE:
    FIELD_ARG(namesv, "dtype");
    if (!field && h->geo.nfields) croak("dtype: field name required for a layout frame");
    RETVAL = newSVpv(tb_name_tab[field ? field->dtype : h->geo.layout.dtype], 0);
  OUTPUT:
    RETVAL

void
shape(self, namesv = NULL)
    SV *self
    SV *namesv
  PREINIT:
    EXTRACT(self);
  PPCODE:
    FIELD_ARG(namesv, "shape");
    if (!field && h->geo.nfields) croak("shape: field name required for a layout frame");
    unsigned nd = field ? field->ndim : h->geo.layout.ndim;
    const uint64_t *dims = field ? field->shape : h->geo.layout.shape;
    SP = PL_stack_base + ax - 1;
    EXTEND(SP, nd);
    for (unsigned i = 0; i < nd; i++)
        PUSHs(sv_2mortal(newSVuv((UV)dims[i])));

void
fields(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  PPCODE:
    SP = PL_stack_base + ax - 1;
    EXTEND(SP, h->geo.nfields);
    for (uint32_t i = 0; i < h->geo.nfields; i++) {
        const TbField *f = &h->geo.fields[i];
        PUSHs(sv_2mortal(newSVpvn(f->name, f->name_len)));
    }

SV *
layout(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = tb_layout_sv(aTHX_ h);
  OUTPUT:
    RETVAL

SV *
path(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->path ? newSVpv(h->path, 0) : &PL_sv_undef;
  OUTPUT:
    RETVAL

IV
memfd(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->backing_fd;
  OUTPUT:
    RETVAL

IV
eventfd(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = tb_create_eventfd(h);
    if (RETVAL < 0) croak("eventfd: %s", strerror(errno));
  OUTPUT:
    RETVAL

void
eventfd_set(self, fdsv)
    SV *self
    SV *fdsv
  PREINIT:
    EXTRACT(self);
  CODE:
    SvGETMAGIC(fdsv);
    int fd = -1;
    if (!(SvIOK(fdsv) && !SvIsUV(fdsv) && SvIVX(fdsv) == -1))
        fd = (int)tb_uint_nomg(aTHX_ fdsv, INT_MAX, "fd");
    REEXTRACT(self);
    if (fd >= 0) {
        int flags = fcntl(fd, F_GETFL);
        if (flags < 0) croak("fcntl: %s", strerror(errno));
        if (!(flags & O_NONBLOCK) || fd == h->backing_fd)
            croak("eventfd_set: expected a nonblocking eventfd");
    }
    if (h->notify_fd >= 0 && h->notify_fd != fd) close(h->notify_fd);
    h->notify_fd = fd;

IV
fileno(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = h->notify_fd;
  OUTPUT:
    RETVAL

bool
notify(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    RETVAL = tb_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    uint64_t count;
    RETVAL = tb_consume(h, &count) ? newSVuv((UV)count) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
sync(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    if (msync(h->shared, h->geo.total_size, MS_SYNC) != 0)
        croak("msync: %s", strerror(errno));

void
unlink(self_or_class, ...)
    SV *self_or_class
  CODE:
    const char *path;
    if (sv_isobject(self_or_class) && sv_derived_from(self_or_class, TB_CLASS)) {
        if (items != 1) croak("Usage: $tb->unlink()");
        TbHandle *h = INT2PTR(TbHandle *, SvIV(SvRV(self_or_class)));
        if (!h) croak("Attempted to use a destroyed " TB_CLASS " object");
        path = h->path;
    } else {
        if (items != 2) croak("Usage: ...->unlink($path)");
        path = tb_label(aTHX_ ST(1));
    }
    if (!path) croak("cannot unlink anonymous or memfd object");
    if (unlink(path) != 0 && errno != ENOENT) croak("unlink(%s): %s", path, strerror(errno));

SV *
stats(self)
    SV *self
  PREINIT:
    EXTRACT(self);
  CODE:
    HV *hv = newHV();
    TbHeader *hdr = &h->shared->hdr;
    unsigned readers = 0;
    for (unsigned i = 0; i < TB_READER_SLOTS; i++)
        readers += __atomic_load_n(&h->shared->readers[i].mask, __ATOMIC_RELAXED) != 0;
    uint64_t seq = tb_seq(h);
    hv_stores(hv, "seq", newSVuv((UV)seq));
    hv_stores(hv, "published", newSVuv((UV)seq));
    hv_stores(hv, "slots", newSVuv(h->geo.layout.slots));
    hv_stores(hv, "keep", newSVuv(h->geo.layout.keep));
    if (h->geo.nfields) {
        hv_stores(hv, "layout", tb_layout_sv(aTHX_ h));
        hv_stores(hv, "dtype", newSV(0));
        hv_stores(hv, "shape", newSV(0));
        hv_stores(hv, "itemsize", newSV(0));
    } else {
        hv_stores(hv, "dtype", newSVpv(tb_name_tab[h->geo.layout.dtype], 0));
        hv_stores(hv, "shape", newRV_noinc((SV *)tb_shape_av(aTHX_ h)));
        hv_stores(hv, "itemsize", newSVuv(tb_itemsize_tab[h->geo.layout.dtype]));
    }
    hv_stores(hv, "frame_bytes", newSVuv((UV)h->geo.frame_bytes));
    hv_stores(hv, "claims_failed", newSVuv((UV)__atomic_load_n(&hdr->claims_failed, __ATOMIC_RELAXED)));
    hv_stores(hv, "recoveries", newSVuv((UV)__atomic_load_n(&hdr->recoveries, __ATOMIC_RELAXED)));
    hv_stores(hv, "readers", newSVuv(readers));
    RETVAL = newRV_noinc((SV *)hv);
  OUTPUT:
    RETVAL
