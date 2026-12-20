#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "ppport.h"
#include "struct_shared.h"

#define ST_CLASS "Data::Struct::Shared"

static int st_magic_free(pTHX_ SV *sv, MAGIC *mg) {
    PERL_UNUSED_ARG(sv);
    if (mg->mg_ptr) st_release((StructHandle *)mg->mg_ptr);
    return 0;
}

static MGVTBL st_vtbl = { .svt_free = st_magic_free };

static MAGIC *st_magic(SV *object) {
    if (!SvROK(object) || !SvMAGICAL(SvRV(object))) return NULL;
    return mg_findext(SvRV(object), PERL_MAGIC_ext, &st_vtbl);
}

static SV *st_object(pTHX_ const char *class, MAGIC **mg) {
    SV *ref = sv_2mortal(newRV_noinc(newSV(0)));
    sv_bless(ref, gv_stashpv(class, GV_ADD));
    *mg = sv_magicext(SvRV(ref), NULL, PERL_MAGIC_ext, &st_vtbl, NULL, 0);
    (*mg)->mg_len = -1;
    return ref;
}

static StructHandle *st_handle(pTHX_ SV *self) {
    SvGETMAGIC(self);
    if (SvGMAGICAL(self)) self = sv_2mortal(newSVsv_nomg(self));
    if (!sv_isobject(self) || !sv_derived_from(self, ST_CLASS))
        croak("Expected a " ST_CLASS " object");
    MAGIC *mg = st_magic(self);
    if (!mg || !mg->mg_ptr) croak("Attempted to use a destroyed " ST_CLASS " object");
    return (StructHandle *)mg->mg_ptr;
}

static void st_check(pTHX_ SV *self, SV *owner, StructHandle *h) {
    MAGIC *mg = st_magic(owner);
    if (!SvROK(self) || SvRV(self) != SvRV(owner) || !mg || mg->mg_ptr != (char *)h)
        croak(ST_CLASS " object replaced or destroyed during the call");
}

#define ST_EXTRACT \
    StructHandle *h = st_handle(aTHX_ self)
#define ST_GUARD \
    ST_EXTRACT; \
    SV *owner = sv_2mortal(newRV_inc(SvRV(self)))
#define ST_CHECK st_check(aTHX_ self, owner, h)
#define ST_FIELD(kind, who) \
    st_field_arg(aTHX_ self, owner, h, name, kind, who)

enum { ST_ANY_FIELD, ST_SCALAR_FIELD, ST_ARRAY_FIELD, ST_INTEGER_FIELD };

static void *st_buffer(pTHX_ size_t size) {
    SV *sv = sv_2mortal(newSV(0));
    SvUPGRADE(sv, SVt_PV);
    return SvGROW(sv, size + 1);
}

static const char *st_arg_bytes(pTHX_ SV *arg, STRLEN *len) {
    SV *copy = sv_2mortal(newSVsv(arg));
    return SvPVbyte(copy, *len);
}

static const char *st_label(pTHX_ SV *arg, const char *who) {
    SV *copy = sv_2mortal(newSVsv(arg));
    if (!SvOK(copy)) return NULL;
    STRLEN len;
    const char *p = SvPVbyte(copy, len);
    if (memchr(p, 0, len)) croak(ST_CLASS "->%s: embedded NUL in name or path", who);
    return p;
}

static int st_decimal(const char **p, const char *end, uint64_t max, uint64_t *value) {
    const char *s = *p;
    if (s == end || *s < '0' || *s > '9') return 0;
    uint64_t n = 0;
    do {
        unsigned digit = (unsigned)(*s - '0');
        if (n > max / 10 || (n == max / 10 && digit > max % 10)) return 0;
        n = n * 10 + digit;
        s++;
    } while (s < end && *s >= '0' && *s <= '9');
    *p = s;
    *value = n;
    return 1;
}

static uint64_t st_uint(pTHX_ SV *arg, uint64_t max, const char *who, const char *what) {
    STRLEN len;
    const char *s = st_arg_bytes(aTHX_ arg, &len);
    const char *end = s + len;
    uint64_t n;
    if (!st_decimal(&s, end, max, &n) || s != end)
        croak(ST_CLASS "->%s: invalid %s", who, what);
    return n;
}

static int st_parse_type(StructField *f, const char *s, size_t len) {
    StructDesc *d = &f->desc;
    const char *end = s + len;
    const char *bracket = memchr(s, '[', len);
    size_t base_len = bracket ? (size_t)(bracket - s) : len;
    for (d->dtype = 0; d->dtype < ST_NTYPES; d->dtype++)
        if (strlen(st_types[d->dtype]) == base_len && !memcmp(s, st_types[d->dtype], base_len))
            break;
    if (d->dtype == ST_NTYPES) return 0;
    if (!bracket) return d->dtype != ST_STR;

    s = bracket + 1;
    uint64_t n;
    if (d->dtype == ST_STR) {
        if (s == end || *s == '0' || !st_decimal(&s, end, ST_MAX_STR, &n)) return 0;
        d->str_cap = (uint32_t)n;
    } else {
        for (;;) {
            if (d->ndim == ST_MAX_DIMS || s == end || *s == '0' ||
                !st_decimal(&s, end, PTRDIFF_MAX, &n)) return 0;
            f->dims[d->ndim++] = n;
            if (s == end || *s != ',') break;
            s++;
        }
    }
    return end - s == 1 && *s == ']';
}

static StructLayout *st_layout_arg(pTHX_ SV *arg, const char *who, char *errbuf) {
    SV *copy = sv_2mortal(newSVsv(arg));
    if (!SvOK(copy)) return NULL;
    if (!SvROK(copy) || SvTYPE(SvRV(copy)) != SVt_PVAV)
        croak(ST_CLASS "->%s: layout must be an array reference", who);
    AV *av = (AV *)SvRV(copy);
    SSize_t last = av_len(av);
    if (last < 1 || last >= 2 * ST_MAX_FIELDS || !(last & 1))
        croak(ST_CLASS "->%s: layout must contain 1 to %d name/type pairs", who, ST_MAX_FIELDS);

    uint32_t count = (uint32_t)(last + 1) / 2;
    size_t size = st_layout_size(count);
    StructLayout *layout = st_buffer(aTHX_ size);
    memset(layout, 0, size);
    layout->nfields = count;
    layout->page_align = st_page_size();
    if (!layout->page_align) croak(ST_CLASS "->%s: unsupported page size", who);
    for (uint32_t i = 0; i < count; i++) {
        StructField *f = &layout->fields[i];
        SV **argp = av_fetch(av, 2 * i, 0);
        STRLEN len;
        const char *p = argp ? st_arg_bytes(aTHX_ *argp, &len) : NULL;
        if (!p || !len || len > ST_MAX_NAME || memchr(p, 0, len))
            croak(ST_CLASS "->%s: invalid field name", who);
        memcpy(f->name, p, len);
        f->desc.name_len = (uint16_t)len;
        argp = av_fetch(av, 2 * i + 1, 0);
        p = argp ? st_arg_bytes(aTHX_ *argp, &len) : NULL;
        if (!p || !st_parse_type(f, p, len))
            croak(ST_CLASS "->%s: invalid type for '%s'", who, f->name);
    }
    if (!st_geometry(layout, layout->page_align, errbuf)) croak(ST_CLASS "->%s: %s", who, errbuf);
    return layout;
}

static uint32_t st_field_arg(pTHX_ SV *self, SV *owner, StructHandle *h, SV *arg,
                             int kind, const char *who) {
    STRLEN len;
    const char *name = st_arg_bytes(aTHX_ arg, &len);
    ST_CHECK;
    int i = st_find(h->layout, h->layout->nfields, name, len);
    if (i < 0) croak(ST_CLASS "->%s: unknown field '%s'", who, name);
    const StructDesc *d = &h->layout->fields[i].desc;
    if (kind == ST_SCALAR_FIELD && d->ndim)
        croak(ST_CLASS "->%s: '%s' is an array field", who, name);
    if (kind == ST_ARRAY_FIELD && !d->ndim)
        croak(ST_CLASS "->%s: '%s' is a scalar field", who, name);
    if (kind == ST_INTEGER_FIELD && (d->ndim || d->dtype > ST_U64))
        croak(ST_CLASS "->%s: '%s' is not an integer scalar", who, name);
    return (uint32_t)i;
}

static uint64_t st_encode_numeric(pTHX_ uint8_t dtype, SV *v) {
    SvGETMAGIC(v);
    if (dtype == ST_F32) {
        float n = (float)SvNV_nomg(v);
        uint32_t bits;
        memcpy(&bits, &n, sizeof(n));
        return bits;
    }
    if (dtype == ST_F64) {
        double n = (double)SvNV_nomg(v);
        uint64_t bits;
        memcpy(&bits, &n, sizeof(n));
        return bits;
    }
    return dtype <= ST_I64 ? (uint64_t)SvIV_nomg(v) : (uint64_t)SvUV_nomg(v);
}

static SV *st_decode_numeric(pTHX_ uint8_t dtype, uint64_t bits) {
    switch (dtype) {
        case ST_I8:  return newSViv((int8_t)bits);
        case ST_I16: return newSViv((int16_t)bits);
        case ST_I32: return newSViv((int32_t)bits);
        case ST_I64: return newSViv((int64_t)bits);
        case ST_U8:  return newSVuv((uint8_t)bits);
        case ST_U16: return newSVuv((uint16_t)bits);
        case ST_U32: return newSVuv((uint32_t)bits);
        case ST_U64: return newSVuv(bits);
        case ST_F32: {
            uint32_t raw = (uint32_t)bits;
            float n;
            memcpy(&n, &raw, sizeof(n));
            return newSVnv(n);
        }
        case ST_F64: {
            double n;
            memcpy(&n, &bits, sizeof(n));
            return newSVnv(n);
        }
    }
    return &PL_sv_undef;
}

static void st_encode_scalar(pTHX_ const StructDesc *d, SV *arg, StructValue *out,
                              const char *who) {
    if (d->dtype != ST_STR) {
        out->bits = st_encode_numeric(aTHX_ d->dtype, arg);
        return;
    }
    STRLEN len;
    const char *p = st_arg_bytes(aTHX_ arg, &len);
    if (len > d->str_cap)
        croak(ST_CLASS "->%s: string exceeds %u bytes", who, (unsigned)d->str_cap);
    out->bits = len;
    memset(out->bytes, 0, st_align(len, 8));
    memcpy(out->bytes, p, len);
}

static SV *st_decode_scalar(pTHX_ const StructField *f, const StructValue *value) {
    return f->desc.dtype == ST_STR ? newSVpvn(value->bytes, value->bits)
                                  : st_decode_numeric(aTHX_ f->desc.dtype, value->bits);
}

typedef struct {
    uint32_t field;
    size_t offset;
} StructItem;

static size_t st_plan(StructHandle *h, StructItem *list, size_t n) {
    size_t bytes = 0;
    for (size_t i = 0; i < n; i++) {
        list[i].offset = bytes;
        bytes += st_value_size(&h->layout->fields[list[i].field]);
    }
    return bytes;
}

static void st_snapshot(pTHX_ SV *self, SV *owner, StructHandle *h, const StructItem *list,
                        size_t n, char *values) {
    uint64_t seq;
    uint32_t abandoned;
    do {
        while (st_read_begin(h, &seq, &abandoned) < 0) {
            if (errno != EINTR) croak("futex wait: %s", strerror(errno));
            PERL_ASYNC_CHECK();
            ST_CHECK;
        }
        for (size_t i = 0; i < n; i++)
            st_read_scalar(h, &h->layout->fields[list[i].field],
                           (StructValue *)(values + list[i].offset));
    } while (!st_read_valid(h, seq, abandoned));
}

static void st_update(pTHX_ SV *self, SV *owner, StructHandle *h, const StructItem *list,
                      size_t n, const char *values) {
    uint64_t seq;
    while (st_write_begin(h, &seq) < 0) {
        if (errno != EINTR) croak("futex wait: %s", strerror(errno));
        PERL_ASYNC_CHECK();
        ST_CHECK;
    }
    for (size_t i = 0; i < n; i++)
        st_write_scalar(h, &h->layout->fields[list[i].field],
                        (const StructValue *)(values + list[i].offset));
    st_write_end(h, seq);
    st_touch(h);
}

static size_t st_element(pTHX_ SV *self, SV *owner, StructHandle *h, uint32_t i,
                         I32 ax, I32 n, const char *who) {
    const StructField *f = &h->layout->fields[i];
    if (n != f->desc.ndim)
        croak(ST_CLASS "->%s: expected %u indices, got %d", who, (unsigned)f->desc.ndim, (int)n);
    size_t index = 0;
    for (I32 d = 0; d < n; d++) {
        uint64_t j = st_uint(aTHX_ ST(d + 2), UINT64_MAX, who, "index");
        ST_CHECK;
        if (j >= f->dims[d]) croak(ST_CLASS "->%s: index %d out of range", who, (int)d);
        index = index * f->dims[d] + j;
    }
    return index * st_width[f->desc.dtype];
}

#ifdef HAVE_PDL
#include <pdlcore.h>
static Core *PDL;

static void st_pdl_nofree(pdl *p, Size_t param) {
    p->data = NULL;
    st_release(INT2PTR(StructHandle *, param));
}

static Core *st_boot_pdl(pTHX) {
    perl_require_pv("PDL/Lite.pm");
    if (SvTRUE(ERRSV))
        croak(ST_CLASS "->as_pdl_alias: PDL not loadable: %" SVf, SVfARG(ERRSV));
    Core *core = __atomic_load_n(&PDL, __ATOMIC_ACQUIRE);
    if (core) return core;
    SV *coresv = get_sv("PDL::SHARE", 0);
    core = coresv ? INT2PTR(Core *, SvIV(coresv)) : NULL;
    if (!core) croak(ST_CLASS "->as_pdl_alias: PDL Core not available");
    if (core->Version != PDL_CORE_VERSION)
        croak(ST_CLASS "->as_pdl_alias: please rebuild against the installed PDL (Core version mismatch)");
    __atomic_store_n(&PDL, core, __ATOMIC_RELEASE);
    return core;
}
#endif

MODULE = Data::Struct::Shared  PACKAGE = Data::Struct::Shared

PROTOTYPES: DISABLE

SV *
new(class, label, layout_sv = &PL_sv_undef, ...)
    const char *class
    SV *label
    SV *layout_sv
  ALIAS:
    new_memfd = 1
  CODE:
    const char *who = ix ? "new_memfd" : "new";
    char errbuf[ST_ERR_BUFLEN] = {0};
    mode_t mode = 0600;
    int notify = 0;
    MAGIC *mg;
    RETVAL = st_object(aTHX_ class, &mg);
    if (items > 3 && (items & 1) == 0) croak(ST_CLASS "->%s: expected option/value pairs", who);
    for (I32 i = 3; i < items; i += 2) {
        STRLEN len;
        const char *key = st_arg_bytes(aTHX_ ST(i), &len);
        if (len == 6 && !memcmp(key, "notify", len))
            notify = SvTRUE(ST(i + 1));
        else if (!ix && len == 4 && !memcmp(key, "mode", len))
            mode = (mode_t)st_uint(aTHX_ ST(i + 1), 0777, who, "mode");
        else
            croak(ST_CLASS "->%s: unknown option '%s'", who, key);
    }
    const char *path = st_label(aTHX_ label, who);
    StructLayout *layout = st_layout_arg(aTHX_ layout_sv, who, errbuf);
    StructHandle *h = ix ? st_create_memfd(path, layout, errbuf) : st_create(path, layout, mode, errbuf);
    if (!h) croak(ST_CLASS "->%s: %s", who, errbuf);
    h->auto_notify = notify;
    mg->mg_ptr = (char *)h;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

SV *
new_from_fd(class, fd, ...)
    const char *class
    SV *fd
  CODE:
    int notify = 0;
    MAGIC *mg;
    RETVAL = st_object(aTHX_ class, &mg);
    if (items != 2) {
        STRLEN len;
        if (items != 4) croak(ST_CLASS "->new_from_fd: expected notify => value");
        const char *key = st_arg_bytes(aTHX_ ST(2), &len);
        if (len != 6 || memcmp(key, "notify", len))
            croak(ST_CLASS "->new_from_fd: expected notify => value");
        notify = SvTRUE(ST(3));
    }
    int n = (int)st_uint(aTHX_ fd, INT_MAX, "new_from_fd", "file descriptor");
    char errbuf[ST_ERR_BUFLEN];
    StructHandle *h = st_open_fd(n, errbuf);
    if (!h) croak(ST_CLASS "->new_from_fd: %s", errbuf);
    h->auto_notify = notify;
    mg->mg_ptr = (char *)h;
    SvREFCNT_inc_simple_void_NN(RETVAL);
  OUTPUT:
    RETVAL

void
DESTROY(self)
    SV *self
  CODE:
    if (st_magic(self)) sv_unmagicext(SvRV(self), PERL_MAGIC_ext, &st_vtbl);

SV *
get(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    StructItem item = { ST_FIELD(ST_SCALAR_FIELD, "get"), 0 };
    const StructField *f = &h->layout->fields[item.field];
    if (f->desc.dtype != ST_STR) {
        RETVAL = st_decode_numeric(aTHX_ f->desc.dtype, st_load(st_data(h, f), f->bytes));
    } else {
        char *value = st_buffer(aTHX_ st_value_size(f));
        st_snapshot(aTHX_ self, owner, h, &item, 1, value);
        RETVAL = st_decode_scalar(aTHX_ f, (const StructValue *)value);
    }
  OUTPUT:
    RETVAL

void
set_many(self, ...)
    SV *self
  ALIAS:
    set = 1
  PREINIT:
    ST_GUARD;
  CODE:
    const char *who = ix ? "set" : "set_many";
    if (items < 3 || !(items & 1) || (ix && items != 3))
        croak(ST_CLASS "->%s: expected %s", who, ix ? "a name/value pair" : "name/value pairs");
    size_t n = (size_t)(items - 1) / 2;
    StructItem *list = st_buffer(aTHX_ n * sizeof(*list));
    for (size_t i = 0; i < n; i++)
        list[i].field = st_field_arg(aTHX_ self, owner, h, ST(2 * i + 1), ST_SCALAR_FIELD, who);
    char *values = st_buffer(aTHX_ st_plan(h, list, n));
    for (size_t i = 0; i < n; i++) {
        StructDesc d = h->layout->fields[list[i].field].desc;
        st_encode_scalar(aTHX_ &d, ST(2 * i + 2), (StructValue *)(values + list[i].offset), who);
        ST_CHECK;
    }
    st_update(aTHX_ self, owner, h, list, n, values);

void
snapshot(self, ...)
    SV *self
  PREINIT:
    ST_GUARD;
  PPCODE:
    size_t n = items > 1 ? (size_t)(items - 1) : h->layout->nscalars;
    StructItem *list = st_buffer(aTHX_ n * sizeof(*list));
    if (items > 1) {
        for (size_t i = 0; i < n; i++)
            list[i].field = st_field_arg(aTHX_ self, owner, h, ST(i + 1), ST_SCALAR_FIELD, "snapshot");
    } else {
        for (uint32_t i = 0, j = 0; i < h->layout->nfields; i++)
            if (!h->layout->fields[i].desc.ndim) list[j++].field = i;
    }
    char *values = st_buffer(aTHX_ st_plan(h, list, n));
    if (n) st_snapshot(aTHX_ self, owner, h, list, n, values);
    SP = PL_stack_base + ax - 1;
    if (items > 1) {
        EXTEND(SP, n);
        for (size_t i = 0; i < n; i++) {
            const StructField *f = &h->layout->fields[list[i].field];
            PUSHs(sv_2mortal(st_decode_scalar(aTHX_ f, (const StructValue *)(values + list[i].offset))));
        }
    } else {
        HV *hash = newHV();
        for (size_t i = 0; i < n; i++) {
            const StructField *f = &h->layout->fields[list[i].field];
            hv_store(hash, f->name, f->desc.name_len,
                     st_decode_scalar(aTHX_ f, (const StructValue *)(values + list[i].offset)), 0);
        }
        XPUSHs(sv_2mortal(newRV_noinc((SV *)hash)));
    }

SV *
add(self, name, delta)
    SV *self
    SV *name
    SV *delta
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_INTEGER_FIELD, "add")];
    uint64_t value = st_encode_numeric(aTHX_ f->desc.dtype, delta);
    ST_CHECK;
    value = st_add(st_data(h, f), f->bytes, value);
    st_touch(h);
    RETVAL = st_decode_numeric(aTHX_ f->desc.dtype, value);
  OUTPUT:
    RETVAL

bool
cas(self, name, old, new_value)
    SV *self
    SV *name
    SV *old
    SV *new_value
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_INTEGER_FIELD, "cas")];
    uint8_t dtype = f->desc.dtype;
    uint64_t expected = st_encode_numeric(aTHX_ dtype, old);
    uint64_t value = st_encode_numeric(aTHX_ dtype, new_value);
    ST_CHECK;
    RETVAL = st_cas(st_data(h, f), f->bytes, expected, value);
    if (RETVAL) st_touch(h);
  OUTPUT:
    RETVAL

UV
ptr(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_ARRAY_FIELD, "ptr")];
    RETVAL = PTR2UV(st_data(h, f));
  OUTPUT:
    RETVAL

SV *
get_bytes(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_ARRAY_FIELD, "get_bytes")];
    RETVAL = newSVpvn(st_data(h, f), f->bytes);
  OUTPUT:
    RETVAL

void
set_bytes(self, name, bytes)
    SV *self
    SV *name
    SV *bytes
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_ARRAY_FIELD, "set_bytes")];
    STRLEN len;
    const char *p = st_arg_bytes(aTHX_ bytes, &len);
    ST_CHECK;
    if (len != f->bytes) croak(ST_CLASS "->set_bytes: expected %" UVuf " bytes", (UV)f->bytes);
    memmove(st_data(h, f), p, len);
    st_touch(h);

SV *
get_at(self, name, ...)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    uint32_t i = ST_FIELD(ST_ARRAY_FIELD, "get_at");
    size_t offset = st_element(aTHX_ self, owner, h, i, ax, items - 2, "get_at");
    const StructField *f = &h->layout->fields[i];
    uint64_t bits = st_load(st_data(h, f) + offset, st_width[f->desc.dtype]);
    RETVAL = st_decode_numeric(aTHX_ f->desc.dtype, bits);
  OUTPUT:
    RETVAL

void
set_at(self, name, ...)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    uint32_t i = ST_FIELD(ST_ARRAY_FIELD, "set_at");
    size_t offset = st_element(aTHX_ self, owner, h, i, ax, items - 3, "set_at");
    const StructField *f = &h->layout->fields[i];
    uint64_t bits = st_encode_numeric(aTHX_ f->desc.dtype, ST(items - 1));
    ST_CHECK;
    st_store(st_data(h, f) + offset, st_width[f->desc.dtype], bits);
    st_touch(h);

void
shape(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  PPCODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_ARRAY_FIELD, "shape")];
    SP = PL_stack_base + ax - 1;
    EXTEND(SP, f->desc.ndim);
    for (uint8_t i = 0; i < f->desc.ndim; i++) PUSHs(sv_2mortal(newSVuv(f->dims[i])));

SV *
dtype(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    const StructField *f = &h->layout->fields[ST_FIELD(ST_ANY_FIELD, "dtype")];
    RETVAL = newSVpv(st_types[f->desc.dtype], 0);
  OUTPUT:
    RETVAL

SV *
as_pdl_alias(self, name)
    SV *self
    SV *name
  PREINIT:
    ST_GUARD;
  CODE:
    uint32_t i = ST_FIELD(ST_ARRAY_FIELD, "as_pdl_alias");
#ifdef HAVE_PDL
    static const pdl_datatypes types[] = {
        PDL_SB, PDL_S, PDL_L, PDL_LL, PDL_B, PDL_US, PDL_UL, PDL_ULL, PDL_F, PDL_D
    };
    Core *core = st_boot_pdl(aTHX);
    ST_CHECK;
    const StructField *f = &h->layout->fields[i];
    size_t itemsize = st_width[f->desc.dtype];
    if ((size_t)core->howbig(types[f->desc.dtype]) != itemsize)
        croak(ST_CLASS "->as_pdl_alias: PDL type size mismatch for %s", st_types[f->desc.dtype]);
    PDL_Indx dims[ST_MAX_DIMS];
    for (uint8_t j = 0; j < f->desc.ndim; j++) dims[j] = (PDL_Indx)f->dims[f->desc.ndim - j - 1];

    pdl *p = core->pdlnew();
    if (!p) croak(ST_CLASS "->as_pdl_alias: PDL->pdlnew failed");
    p->datatype = types[f->desc.dtype];
    pdl_error err = core->setdims(p, dims, f->desc.ndim);
    if (err.error) { core->destroy(p); croak(ST_CLASS "->as_pdl_alias: PDL->setdims failed"); }
    p->data = st_data(h, f);
    p->nbytes = (PDL_Indx)f->bytes;
    p->state |= PDL_DONTTOUCHDATA | PDL_ALLOCATED;
    __atomic_add_fetch(&h->refs, 1, __ATOMIC_RELAXED);
    err = core->add_deletedata_magic(p, st_pdl_nofree, (Size_t)PTR2UV(h));
    if (err.error) {
        st_release(h);
        core->destroy(p);
        croak(ST_CLASS "->as_pdl_alias: PDL->add_deletedata_magic failed");
    }
    RETVAL = newSV(0);
    core->SetSV_PDL(RETVAL, p);
#else
    PERL_UNUSED_VAR(i);
    croak(ST_CLASS "->as_pdl_alias: unavailable (built without PDL)");
    RETVAL = &PL_sv_undef;
#endif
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

void
fields(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  PPCODE:
    EXTEND(SP, h->layout->nfields);
    for (uint32_t i = 0; i < h->layout->nfields; i++) {
        const StructField *f = &h->layout->fields[i];
        PUSHs(sv_2mortal(newSVpvn(f->name, f->desc.name_len)));
    }

SV *
layout(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    AV *av = newAV();
    av_extend(av, 2 * h->layout->nfields - 1);
    for (uint32_t i = 0; i < h->layout->nfields; i++) {
        const StructField *f = &h->layout->fields[i];
        SV *type = newSVpv(st_types[f->desc.dtype], 0);
        if (f->desc.dtype == ST_STR) {
            sv_catpvf(type, "[%u]", (unsigned)f->desc.str_cap);
        } else if (f->desc.ndim) {
            for (uint8_t j = 0; j < f->desc.ndim; j++)
                sv_catpvf(type, "%c%" UVuf, j ? ',' : '[', (UV)f->dims[j]);
            sv_catpvs(type, "]");
        }
        av_push(av, newSVpvn(f->name, f->desc.name_len));
        av_push(av, type);
    }
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT:
    RETVAL

UV
generation(self)
    SV *self
  ALIAS:
    touch = 1
  PREINIT:
    ST_EXTRACT;
  CODE:
    RETVAL = ix ? st_touch(h) : st_generation(h);
  OUTPUT:
    RETVAL

SV *
wait_for_change(self, gen, timeout = &PL_sv_undef)
    SV *self
    SV *gen
    SV *timeout
  PREINIT:
    ST_GUARD;
  CODE:
    uint32_t before = (uint32_t)st_uint(aTHX_ gen, UINT32_MAX, "wait_for_change", "generation");
    SV *t = sv_2mortal(newSVsv(timeout));
    double seconds = -1;
    if (SvOK(t)) {
        if (!looks_like_number(t)) croak(ST_CLASS "->wait_for_change: invalid timeout");
        seconds = SvNV(t);
        if (!isfinite(seconds) || (seconds < 0 && seconds != -1))
            croak(ST_CLASS "->wait_for_change: invalid timeout");
    }
    ST_CHECK;
    uint32_t changed = st_generation(h);
    int result = changed != before;
    if (!result && seconds != 0) {
        struct timespec dl;
        if (seconds > 0) st_make_deadline(seconds, &dl);
        while ((result = st_wait_change(h, before, seconds > 0 ? &dl : NULL, &changed)) < 0) {
            if (errno != EINTR) croak("futex wait: %s", strerror(errno));
            PERL_ASYNC_CHECK();
            ST_CHECK;
        }
    }
    RETVAL = result ? newSVuv(changed) : &PL_sv_undef;
  OUTPUT:
    RETVAL

IV
eventfd(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    RETVAL = st_eventfd(h);
    if (RETVAL < 0) croak("eventfd: %s", strerror(errno));
  OUTPUT:
    RETVAL

void
eventfd_set(self, fd)
    SV *self
    SV *fd
  PREINIT:
    ST_GUARD;
  CODE:
    STRLEN len;
    const char *p = st_arg_bytes(aTHX_ fd, &len);
    const char *end = p + len;
    int n = -1;
    if (len != 2 || memcmp(p, "-1", 2)) {
        uint64_t v;
        if (!st_decimal(&p, end, INT_MAX, &v) || p != end)
            croak(ST_CLASS "->eventfd_set: invalid file descriptor");
        n = (int)v;
    }
    ST_CHECK;
    if (n >= 0) {
        int flags = fcntl(n, F_GETFL);
        if (n == h->backing_fd || flags < 0)
            croak(ST_CLASS "->eventfd_set: invalid file descriptor");
        if (!(flags & O_NONBLOCK))
            croak(ST_CLASS "->eventfd_set: descriptor must be nonblocking");
    }
    if (h->notify_fd >= 0 && h->notify_fd != n) close(h->notify_fd);
    h->notify_fd = n;

IV
fileno(self)
    SV *self
  ALIAS:
    memfd = 1
  PREINIT:
    ST_EXTRACT;
  CODE:
    RETVAL = ix ? h->backing_fd : h->notify_fd;
  OUTPUT:
    RETVAL

bool
notify(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    RETVAL = st_notify(h);
  OUTPUT:
    RETVAL

SV *
eventfd_consume(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    uint64_t count;
    RETVAL = st_consume(h, &count) ? newSVuv(count) : &PL_sv_undef;
  OUTPUT:
    RETVAL

SV *
path(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    RETVAL = h->path ? newSVpv(h->path, 0) : &PL_sv_undef;
  OUTPUT:
    RETVAL

void
sync(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    if (msync(h->hdr, h->layout->total, MS_SYNC) != 0)
        croak("msync: %s", strerror(errno));

void
unlink(self, ...)
    SV *self
  CODE:
    const char *path;
    if (items == 1) {
        StructHandle *h = st_handle(aTHX_ self);
        path = h->path;
        if (!path) croak("cannot unlink anonymous or memfd object");
    } else if (items == 2 && !sv_isobject(self)) {
        path = st_label(aTHX_ ST(1), "unlink");
        if (!path) croak(ST_CLASS "->unlink: path is required");
    } else {
        croak("Usage: " ST_CLASS "->unlink($path) or $obj->unlink");
    }
    if (unlink(path) != 0 && errno != ENOENT) croak("unlink(%s): %s", path, strerror(errno));

SV *
stats(self)
    SV *self
  PREINIT:
    ST_EXTRACT;
  CODE:
    HV *hash = newHV();
    hv_stores(hash, "fields", newSVuv(h->layout->nfields));
    hv_stores(hash, "scalars", newSVuv(h->layout->nscalars));
    hv_stores(hash, "arrays", newSVuv(h->layout->nfields - h->layout->nscalars));
    hv_stores(hash, "mmap_size", newSVuv(h->layout->total));
    hv_stores(hash, "generation", newSVuv(st_generation(h)));
    hv_stores(hash, "sequence", newSVuv(__atomic_load_n(&h->hdr->seq, __ATOMIC_ACQUIRE)));
    RETVAL = newRV_noinc((SV *)hash);
  OUTPUT:
    RETVAL
