#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include <xcb/xcb.h>
#include <xcb/xcbext.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>

typedef struct px_pending {
    unsigned int sequence;
    int kind;
    struct px_pending *next;
} px_pending;

typedef struct {
    px_pending *pending;
    unsigned long requests;
    xcb_connection_t *conn;
    pid_t pid;
    int fd;
    int screen;
#ifdef MULTIPLICITY
    PerlInterpreter *interp;
#endif
} px_conn;

static void px_clear(px_conn *p) {
    while (p->pending) {
        px_pending *q = p->pending;
        p->pending = q->next;
        Safefree(q);
    }
}

/* Native state lives in extension magic, never in a Perl-visible integer. */
static int px_free(pTHX_ SV *sv, MAGIC *mg) {
    px_conn *p = (px_conn *)mg->mg_ptr;
    PERL_UNUSED_ARG(sv);
    if (p) {
        if (p->conn) {
            if (p->pid == getpid()) xcb_disconnect(p->conn);
            else if (p->fd >= 0) close(p->fd);
            /* A fork child must not enter inherited libxcb mutexes. Its copy
               of the libxcb heap is deliberately left to process teardown. */
        }
        px_clear(p);
        Safefree(p);
        mg->mg_ptr = NULL;
    }
    return 0;
}
#ifdef USE_ITHREADS
static int px_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *param) {
    PERL_UNUSED_ARG(param);
    mg->mg_ptr = NULL;
    return 0;
}
#endif
static MGVTBL px_vtbl = {
    0, 0, 0, 0, px_free, 0,
#ifdef USE_ITHREADS
    px_dup,
#else
    0,
#endif
    0
};
static px_conn *px_get(pTHX_ SV *self, int closed_ok) {
    MAGIC *mg;
    px_conn *p;
    if (!SvROK(self) || !(mg = mg_findext(SvRV(self), PERL_MAGIC_ext, &px_vtbl))
        || !(p = (px_conn *)mg->mg_ptr))
        croak("Not a PXDE::XCB connection (connections cannot cross ithreads)");
    if (p->pid != getpid()) croak("Cannot use an inherited XCB connection after fork; open a new connection");
#ifdef MULTIPLICITY
    if (p->interp != aTHX) croak("Cannot share XCB connections between Perl interpreters");
#endif
    if (!closed_ok && !p->conn) croak("XCB connection is closed");
    return p;
}
static void px_put(pTHX_ HV *h, const char *key, UV value) {
    hv_store(h, key, (I32)strlen(key), newSVuv(value), 0);
}
static xcb_screen_t *px_screen(pTHX_ px_conn *p) {
    xcb_screen_iterator_t it;
    int n = p->screen;
    const xcb_setup_t *setup = xcb_get_setup(p->conn);
    if (!setup || xcb_connection_has_error(p->conn)) croak("XCB connection has failed");
    it = xcb_setup_roots_iterator(setup);
    while (n-- && it.rem) xcb_screen_next(&it);
    if (!it.rem) croak("Selected X11 screen does not exist");
    return it.data;
}

/* Inputs are plain byte strings and decimal integers. Reject magic/references
   so validation cannot call back into Perl while native state is borrowed. */
static const char *px_bytes(pTHX_ SV *sv, STRLEN *len) {
    if (!SvOK(sv) || SvROK(sv) || SvMAGICAL(sv)) croak("Expected a plain byte string");
    return SvPVbyte(sv, *len);
}
static uint32_t px_uint(pTHX_ SV *sv, uint32_t max) {
    STRLEN len, i;
    const char *s = px_bytes(aTHX_ sv, &len);
    uint32_t v = 0;
    if (!len) croak("Expected an unsigned integer");
    for (i = 0; i < len; i++) {
        unsigned digit = (unsigned char)s[i] - '0';
        if (digit > 9 || v > max / 10 || (v == max / 10 && digit > max % 10))
            croak("Integer outside permitted range 0..%lu", (unsigned long)max);
        v = v * 10 + digit;
    }
    return v;
}
static void px_owned_free(pTHX_ void *ptr) { PERL_UNUSED_CONTEXT; free(ptr); }
static void px_text(pTHX_ HV *h, const char *key, const char *s, STRLEN len) {
    hv_store(h, key, (I32)strlen(key), newSVpvn(s, len), 0);
}
static void px_signed(pTHX_ HV *h, const char *key, IV v) {
    hv_store(h, key, (I32)strlen(key), newSViv(v), 0);
}
static HV *px_hash(pTHX) { return (HV *)sv_2mortal((SV *)newHV()); }
static void px_limit(pTHX_ px_conn *p) {
    if (xcb_connection_has_error(p->conn)) croak("XCB connection has failed");
    /* Stay far below the ambiguous half-range of the public 32-bit cookies.
       All application request paths pass here. Reconnect for a fresh epoch. */
    if (p->requests >= 0x1fffffffUL) croak("XCB request limit reached; reconnect before sequence rollover");
    p->requests++;
}
static void px_error(pTHX_ HV *h, xcb_generic_error_t *e) {
    px_put(aTHX_ h, "error_code", e->error_code);
    px_put(aTHX_ h, "major_code", e->major_code);
    px_put(aTHX_ h, "minor_code", e->minor_code);
    px_put(aTHX_ h, "resource_id", e->resource_id);
    px_put(aTHX_ h, "sequence", e->sequence);
    px_put(aTHX_ h, "full_sequence", e->full_sequence);
}
enum { PX_ATOM, PX_NAME, PX_PROPERTY, PX_TREE, PX_GEOMETRY, PX_ATTRIBUTES };
static void px_decode(pTHX_ HV *h, int kind, void *reply) {
#ifdef PXDE_XCB_TEST_FAULTS
    /* Maintainer-only fault injection; absent from normal builds. */
    if (getenv("PXDE_XCB_FAIL_DECODE")) croak("Injected reply decode exception");
#endif
    switch (kind) {
    case PX_ATOM:
        px_put(aTHX_ h, "atom", ((xcb_intern_atom_reply_t *)reply)->atom);
        break;
    case PX_NAME: {
        xcb_get_atom_name_reply_t *r = reply;
        if ((uint64_t)r->name_len > (uint64_t)r->length * 4) croak("Truncated atom name reply");
        px_text(aTHX_ h, "name", xcb_get_atom_name_name(r), xcb_get_atom_name_name_length(r));
        break;
    }
    case PX_PROPERTY: {
        xcb_get_property_reply_t *r = reply;
        size_t bytes;
        if (r->format != 0 && r->format != 8 && r->format != 16 && r->format != 32)
            croak("Invalid property format received from X11 server");
        bytes = (size_t)r->value_len * (r->format / 8);
        if (r->value_len && bytes / r->value_len != r->format / 8)
            croak("Property size overflow");
        if (bytes > (uint64_t)r->length * 4) croak("Truncated property reply");
        px_put(aTHX_ h, "type", r->type);
        px_put(aTHX_ h, "format", r->format);
        px_put(aTHX_ h, "bytes_after", r->bytes_after);
        px_put(aTHX_ h, "value_len", r->value_len);
        px_text(aTHX_ h, "value", xcb_get_property_value(r), bytes);
        break;
    }
    case PX_TREE: {
        xcb_query_tree_reply_t *r = reply;
        xcb_window_t *children = xcb_query_tree_children(r);
        AV *a = (AV *)sv_2mortal((SV *)newAV());
        unsigned i;
        if ((uint64_t)r->children_len > r->length) croak("Truncated tree reply");
        px_put(aTHX_ h, "root", r->root);
        px_put(aTHX_ h, "parent", r->parent);
        for (i = 0; i < r->children_len; i++) av_push(a, newSVuv(children[i]));
        hv_store(h, "children", 8, newRV_inc((SV *)a), 0);
        break;
    }
    case PX_GEOMETRY: {
        xcb_get_geometry_reply_t *r = reply;
        px_put(aTHX_ h, "root", r->root);
        px_put(aTHX_ h, "depth", r->depth);
        px_signed(aTHX_ h, "x", r->x);
        px_signed(aTHX_ h, "y", r->y);
        px_put(aTHX_ h, "width", r->width);
        px_put(aTHX_ h, "height", r->height);
        px_put(aTHX_ h, "border_width", r->border_width);
        break;
    }
    case PX_ATTRIBUTES: {
        xcb_get_window_attributes_reply_t *r = reply;
        if (r->length < 3) croak("Truncated window attributes reply");
        px_put(aTHX_ h, "visual", r->visual);
        px_put(aTHX_ h, "class", r->_class);
        px_put(aTHX_ h, "map_state", r->map_state);
        px_put(aTHX_ h, "override_redirect", r->override_redirect);
        px_put(aTHX_ h, "all_event_masks", r->all_event_masks);
        px_put(aTHX_ h, "your_event_mask", r->your_event_mask);
        px_put(aTHX_ h, "do_not_propagate_mask", r->do_not_propagate_mask);
        px_put(aTHX_ h, "colormap", r->colormap);
        px_put(aTHX_ h, "backing_store", r->backing_store);
        px_put(aTHX_ h, "backing_planes", r->backing_planes);
        px_put(aTHX_ h, "backing_pixel", r->backing_pixel);
        px_put(aTHX_ h, "save_under", r->save_under);
        px_put(aTHX_ h, "map_is_installed", r->map_is_installed);
        px_put(aTHX_ h, "bit_gravity", r->bit_gravity);
        px_put(aTHX_ h, "win_gravity", r->win_gravity);
        break;
    }
    }
}
static px_pending **px_find(pTHX_ px_conn *p, unsigned seq) {
    px_pending **q = &p->pending;
    while (*q && (*q)->sequence != seq) q = &(*q)->next;
    if (!*q) croak("Unknown or already consumed XCB request");
    return q;
}
static void px_check(pTHX_ px_conn *p, xcb_void_cookie_t cookie) {
    xcb_generic_error_t *e;
    ENTER;
    e = xcb_request_check(p->conn, cookie);
    if (e) {
        SAVEDESTRUCTOR_X(px_owned_free, e);
        croak("X11 protocol error %u (request %u.%u, resource %lu)",
            e->error_code, e->major_code, e->minor_code, (unsigned long)e->resource_id);
    }
    LEAVE;
    if (xcb_connection_has_error(p->conn)) croak("XCB connection has failed");
}

MODULE = PXDE::XCB PACKAGE = PXDE::XCB
PROTOTYPES: DISABLE

SV *
_connect(class, display)
    SV *class
    SV *display
  PREINIT:
    px_conn *p;
    SV *inner;
    SV *obj;
    MAGIC *mg;
    const char *name = NULL;
    STRLEN len;
    int error;
  CODE:
    if (SvROK(class) || !SvOK(class)) croak("Class must be a string");
    if (SvOK(display)) {
        if (SvROK(display)) croak("Display must be a string or undef");
        name = SvPVbyte(display, len);
        if (strlen(name) != len) croak("Display must not contain NUL bytes");
    }
    inner = sv_2mortal(newSV(0));
    obj = sv_2mortal(newRV_inc(inner));
    sv_bless(obj, gv_stashsv(class, GV_ADD));
    mg = sv_magicext(inner, NULL, PERL_MAGIC_ext, &px_vtbl, NULL, 0);
    Newxz(p, 1, px_conn);
    mg->mg_ptr = (char *)p;
#ifdef USE_ITHREADS
    mg->mg_flags |= MGf_DUP;
#endif
    p->pid = getpid();
    p->fd = -1;
#ifdef MULTIPLICITY
    p->interp = aTHX;
#endif
    p->conn = xcb_connect(name, &p->screen);
    error = p->conn ? xcb_connection_has_error(p->conn) : XCB_CONN_ERROR;
    if (error) {
        if (p->conn) xcb_disconnect(p->conn);
        p->conn = NULL;
        croak("Cannot connect to X11 display (XCB connection error %d)", error);
    }
    p->fd = xcb_get_file_descriptor(p->conn);
    (void)px_screen(aTHX_ p);
    RETVAL = newSVsv(obj);
  OUTPUT: RETVAL

void
close(self)
    SV *self
  PREINIT:
    px_conn *p;
  CODE:
    p = px_get(aTHX_ self, 1);
    if (p->conn) {
        xcb_disconnect(p->conn);
        p->conn = NULL;
        p->fd = -1;
        px_clear(p);
    }

int
has_error(self)
    SV *self
  CODE:
    RETVAL = xcb_connection_has_error(px_get(aTHX_ self, 0)->conn);
  OUTPUT: RETVAL

int
file_descriptor(self)
    SV *self
  CODE:
    RETVAL = px_get(aTHX_ self, 0)->fd;
  OUTPUT: RETVAL

int
flush(self)
    SV *self
  CODE:
    RETVAL = xcb_flush(px_get(aTHX_ self, 0)->conn);
  OUTPUT: RETVAL

SV *
screen(self)
    SV *self
  PREINIT:
    px_conn *p;
    xcb_screen_t *s;
    HV *h;
  CODE:
    p = px_get(aTHX_ self, 0);
    s = px_screen(aTHX_ p);
    h = (HV *)sv_2mortal((SV *)newHV());
    px_put(aTHX_ h, "number", p->screen);
    px_put(aTHX_ h, "root", s->root);
    px_put(aTHX_ h, "width_in_pixels", s->width_in_pixels);
    px_put(aTHX_ h, "height_in_pixels", s->height_in_pixels);
    px_put(aTHX_ h, "width_in_millimeters", s->width_in_millimeters);
    px_put(aTHX_ h, "height_in_millimeters", s->height_in_millimeters);
    px_put(aTHX_ h, "root_depth", s->root_depth);
    px_put(aTHX_ h, "root_visual", s->root_visual);
    px_put(aTHX_ h, "black_pixel", s->black_pixel);
    px_put(aTHX_ h, "white_pixel", s->white_pixel);
    RETVAL = newRV_inc((SV *)h);
  OUTPUT: RETVAL

UV
_request(self, operation, ...)
    SV *self
    SV *operation
  PREINIT:
    px_conn *p;
    px_pending *q;
    STRLEN len, name_len = 0;
    const char *op;
    const char *name = NULL;
    uint32_t v[6] = {0,0,0,0,0,0};
    int kind, count, i;
  CODE:
    op = px_bytes(aTHX_ operation, &len);
    if (strlen(op) != len) croak("Invalid operation");
    if (strEQ(op, "intern_atom")) { kind = PX_ATOM; count = 2; }
    else if (strEQ(op, "get_atom_name")) { kind = PX_NAME; count = 1; }
    else if (strEQ(op, "get_property")) { kind = PX_PROPERTY; count = 6; }
    else if (strEQ(op, "query_tree")) { kind = PX_TREE; count = 1; }
    else if (strEQ(op, "get_geometry")) { kind = PX_GEOMETRY; count = 1; }
    else if (strEQ(op, "get_window_attributes")) { kind = PX_ATTRIBUTES; count = 1; }
    else croak("Unknown XCB reply operation");
    if (items != count + 2) croak("Wrong argument count for %s", op);
    if (kind == PX_ATOM) {
        name = px_bytes(aTHX_ ST(2), &name_len);
        if (name_len > 65535) croak("Atom name exceeds 65535 bytes");
        v[0] = px_uint(aTHX_ ST(3), 1);
    } else {
        for (i = 0; i < count; i++) v[i] = px_uint(aTHX_ ST(i+2), UINT32_MAX);
        if (kind == PX_PROPERTY && v[5] > 1) croak("delete must be 0 or 1");
        if (kind == PX_PROPERTY && v[4] > 1048576) croak("Property read exceeds 4 MiB limit; use chunks");
    }
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    Newxz(q, 1, px_pending);
    q->kind = kind;
    q->next = p->pending;
    p->pending = q;
    switch (kind) {
    case PX_ATOM: q->sequence = xcb_intern_atom(p->conn, v[0], (uint16_t)name_len, name).sequence; break;
    case PX_NAME: q->sequence = xcb_get_atom_name(p->conn, v[0]).sequence; break;
    case PX_PROPERTY: q->sequence = xcb_get_property(p->conn, v[5], v[0], v[1], v[2], v[3], v[4]).sequence; break;
    case PX_TREE: q->sequence = xcb_query_tree(p->conn, v[0]).sequence; break;
    case PX_GEOMETRY: q->sequence = xcb_get_geometry(p->conn, v[0]).sequence; break;
    case PX_ATTRIBUTES: q->sequence = xcb_get_window_attributes(p->conn, v[0]).sequence; break;
    }
    RETVAL = q->sequence;
  OUTPUT: RETVAL

SV *
_reply(self, sequence, wait)
    SV *self
    SV *sequence
    SV *wait
  PREINIT:
    px_conn *p;
    px_pending **slot, *q;
    unsigned seq, blocking;
    void *reply = NULL;
    xcb_generic_error_t *error = NULL;
    int ready, kind, conn_error;
    HV *h, *detail;
  CODE:
    seq = px_uint(aTHX_ sequence, UINT32_MAX);
    blocking = px_uint(aTHX_ wait, 1);
    p = px_get(aTHX_ self, 0);
    slot = px_find(aTHX_ p, seq);
    ENTER;
    if (blocking) {
        reply = xcb_wait_for_reply(p->conn, seq, &error);
        ready = 1;
    } else ready = xcb_poll_for_reply(p->conn, seq, &reply, &error);
    /* Register all native allocations before any Perl allocation or croak. */
    if (reply) SAVEDESTRUCTOR_X(px_owned_free, reply);
    if (error) SAVEDESTRUCTOR_X(px_owned_free, error);
    conn_error = xcb_connection_has_error(p->conn);
    if (!ready && !conn_error) RETVAL = &PL_sv_undef;
    else {
        q = *slot; kind = q->kind; *slot = q->next; Safefree(q);
        h = px_hash(aTHX);
        if (error) {
            detail = px_hash(aTHX);
            px_error(aTHX_ detail, error);
            px_text(aTHX_ h, "status", "error", 5);
            hv_store(h, "error", 5, newRV_inc((SV *)detail), 0);
        } else if (!reply) {
            px_text(aTHX_ h, "status", "connection_error", 16);
            px_put(aTHX_ h, "connection_error", conn_error ? conn_error : XCB_CONN_ERROR);
        } else {
            px_text(aTHX_ h, "status", "reply", 5);
            detail = px_hash(aTHX);
            px_decode(aTHX_ detail, kind, reply);
            hv_store(h, "reply", 5, newRV_inc((SV *)detail), 0);
        }
        RETVAL = newRV_inc((SV *)h);
    }
    LEAVE;
  OUTPUT: RETVAL

void
_discard(self, sequence)
    SV *self
    SV *sequence
  PREINIT:
    px_conn *p;
    px_pending **slot, *q;
    unsigned seq;
  CODE:
    seq = px_uint(aTHX_ sequence, UINT32_MAX);
    p = px_get(aTHX_ self, 0);
    slot = px_find(aTHX_ p, seq);
    q = *slot;
    xcb_discard_reply(p->conn, seq);
    *slot = q->next;
    Safefree(q);

void
select_input(self, window, mask)
    SV *self
    SV *window
    SV *mask
  PREINIT:
    px_conn *p;
    uint32_t w, m;
  CODE:
    w = px_uint(aTHX_ window, UINT32_MAX);
    m = px_uint(aTHX_ mask, UINT32_MAX);
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    px_check(aTHX_ p, xcb_change_window_attributes_checked(p->conn, w, XCB_CW_EVENT_MASK, &m));

void
_change_property(self, window, property, type, format, data, mode, checked)
    SV *self
    SV *window
    SV *property
    SV *type
    SV *format
    SV *data
    SV *mode
    SV *checked
  PREINIT:
    px_conn *p;
    uint32_t w, a, t, f, m, check;
    STRLEN len;
    const char *bytes;
    xcb_void_cookie_t cookie;
    uint64_t words;
  CODE:
    w = px_uint(aTHX_ window, UINT32_MAX);
    a = px_uint(aTHX_ property, UINT32_MAX);
    t = px_uint(aTHX_ type, UINT32_MAX);
    f = px_uint(aTHX_ format, 32);
    m = px_uint(aTHX_ mode, 2);
    check = px_uint(aTHX_ checked, 1);
    if (f != 8 && f != 16 && f != 32) croak("Property format must be 8, 16 or 32");
    bytes = px_bytes(aTHX_ data, &len);
    if (len % (f/8)) croak("Property byte length is not a multiple of its format");
    if (len > 4194304) croak("Property write exceeds 4 MiB limit; use append chunks");
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    words = (len + 3) / 4 + 7; /* include extended length word, conservatively */
    if (words > xcb_get_maximum_request_length(p->conn)) croak("Property exceeds server request limit");
    cookie = check ? xcb_change_property_checked(p->conn, m, w, a, t, f, (uint32_t)(len/(f/8)), bytes)
                   : xcb_change_property(p->conn, m, w, a, t, f, (uint32_t)(len/(f/8)), bytes);
    if (check) px_check(aTHX_ p, cookie);

void
delete_property(self, window, property)
    SV *self
    SV *window
    SV *property
  PREINIT:
    px_conn *p;
    uint32_t w, a;
  CODE:
    w = px_uint(aTHX_ window, UINT32_MAX);
    a = px_uint(aTHX_ property, UINT32_MAX);
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    px_check(aTHX_ p, xcb_delete_property_checked(p->conn, w, a));

UV
create_window(self, parent, width, height)
    SV *self
    SV *parent
    SV *width
    SV *height
  PREINIT:
    px_conn *p;
    uint32_t par, w, h, id;
  CODE:
    par = px_uint(aTHX_ parent, UINT32_MAX);
    w = px_uint(aTHX_ width, 65535);
    h = px_uint(aTHX_ height, 65535);
    if (!w || !h) croak("Window dimensions must be positive");
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    id = xcb_generate_id(p->conn);
    if (id == UINT32_MAX) croak("XCB resource IDs exhausted");
    px_check(aTHX_ p, xcb_create_window_checked(p->conn, XCB_COPY_FROM_PARENT, id,
        par, 0, 0, w, h, 0, XCB_WINDOW_CLASS_INPUT_OUTPUT, XCB_COPY_FROM_PARENT, 0, NULL));
    RETVAL = id;
  OUTPUT: RETVAL

void
destroy_window(self, window)
    SV *self
    SV *window
  PREINIT:
    px_conn *p;
    uint32_t w;
  CODE:
    w = px_uint(aTHX_ window, UINT32_MAX);
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    px_check(aTHX_ p, xcb_destroy_window_checked(p->conn, w));

void
_send_client_message(self, destination, window, type, format, data, mask, propagate)
    SV *self
    SV *destination
    SV *window
    SV *type
    SV *format
    SV *data
    SV *mask
    SV *propagate
  PREINIT:
    px_conn *p;
    uint32_t d, m, prop;
    STRLEN len;
    const char *bytes;
    xcb_client_message_event_t event;
  CODE:
    memset(&event, 0, sizeof(event));
    d = px_uint(aTHX_ destination, UINT32_MAX);
    event.window = px_uint(aTHX_ window, UINT32_MAX);
    event.type = px_uint(aTHX_ type, UINT32_MAX);
    event.format = px_uint(aTHX_ format, 32);
    if (event.format != 8 && event.format != 16 && event.format != 32) croak("Client message format must be 8, 16 or 32");
    m = px_uint(aTHX_ mask, UINT32_MAX);
    prop = px_uint(aTHX_ propagate, 1);
    bytes = px_bytes(aTHX_ data, &len);
    if (len != 20) croak("Client message data must be exactly 20 bytes");
    event.response_type = XCB_CLIENT_MESSAGE;
    memcpy(&event.data, bytes, 20);
    p = px_get(aTHX_ self, 0);
    px_limit(aTHX_ p);
    px_check(aTHX_ p, xcb_send_event_checked(p->conn, prop, d, m, (const char *)&event));

SV *
_poll_event(self, queued_only)
    SV *self
    SV *queued_only
  PREINIT:
    px_conn *p;
    xcb_generic_event_t *e;
    HV *h;
    unsigned queued, type;
    const char *name = "Unknown";
  CODE:
    queued = px_uint(aTHX_ queued_only, 1);
    p = px_get(aTHX_ self, 0);
    ENTER;
    e = queued ? xcb_poll_for_queued_event(p->conn) : xcb_poll_for_event(p->conn);
    if (!e) {
        if (xcb_connection_has_error(p->conn)) croak("XCB connection has failed");
        RETVAL = &PL_sv_undef;
    } else {
        SAVEDESTRUCTOR_X(px_owned_free, e);
        h = px_hash(aTHX);
        type = e->response_type & 0x7f;
        px_put(aTHX_ h, "type", type);
        px_put(aTHX_ h, "synthetic", !!(e->response_type & 0x80));
        px_put(aTHX_ h, "sequence", e->sequence);
        px_put(aTHX_ h, "full_sequence", e->full_sequence);
        px_text(aTHX_ h, "raw", (const char *)e, 32);
        switch (type) {
        case 0: name = "Error"; px_error(aTHX_ h, (xcb_generic_error_t *)e); break;
        case XCB_PROPERTY_NOTIFY: {
            xcb_property_notify_event_t *r = (void *)e;
            name = "PropertyNotify";
            px_put(aTHX_ h, "window", r->window); px_put(aTHX_ h, "atom", r->atom);
            px_put(aTHX_ h, "time", r->time); px_put(aTHX_ h, "state", r->state); break;
        }
        case XCB_CLIENT_MESSAGE: {
            xcb_client_message_event_t *r = (void *)e;
            name = "ClientMessage";
            px_put(aTHX_ h, "window", r->window); px_put(aTHX_ h, "message_type", r->type);
            px_put(aTHX_ h, "format", r->format);
            px_text(aTHX_ h, "data", (const char *)&r->data, 20); break;
        }
        case XCB_CONFIGURE_NOTIFY: {
            xcb_configure_notify_event_t *r = (void *)e;
            name = "ConfigureNotify";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "window", r->window);
            px_signed(aTHX_ h, "x", r->x); px_signed(aTHX_ h, "y", r->y);
            px_put(aTHX_ h, "width", r->width); px_put(aTHX_ h, "height", r->height);
            px_put(aTHX_ h, "border_width", r->border_width);
            px_put(aTHX_ h, "above_sibling", r->above_sibling);
            px_put(aTHX_ h, "override_redirect", r->override_redirect); break;
        }
        case XCB_CREATE_NOTIFY: {
            xcb_create_notify_event_t *r = (void *)e; name = "CreateNotify";
            px_put(aTHX_ h, "parent", r->parent); px_put(aTHX_ h, "window", r->window);
            px_signed(aTHX_ h, "x", r->x); px_signed(aTHX_ h, "y", r->y);
            px_put(aTHX_ h, "width", r->width); px_put(aTHX_ h, "height", r->height);
            px_put(aTHX_ h, "border_width", r->border_width);
            px_put(aTHX_ h, "override_redirect", r->override_redirect); break;
        }
        case XCB_DESTROY_NOTIFY: {
            xcb_destroy_notify_event_t *r = (void *)e; name = "DestroyNotify";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "window", r->window); break;
        }
        case XCB_MAP_NOTIFY: {
            xcb_map_notify_event_t *r = (void *)e; name = "MapNotify";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "window", r->window);
            px_put(aTHX_ h, "override_redirect", r->override_redirect); break;
        }
        case XCB_UNMAP_NOTIFY: {
            xcb_unmap_notify_event_t *r = (void *)e; name = "UnmapNotify";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "window", r->window);
            px_put(aTHX_ h, "from_configure", r->from_configure); break;
        }
        case XCB_REPARENT_NOTIFY: {
            xcb_reparent_notify_event_t *r = (void *)e; name = "ReparentNotify";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "window", r->window);
            px_put(aTHX_ h, "parent", r->parent);
            px_signed(aTHX_ h, "x", r->x); px_signed(aTHX_ h, "y", r->y);
            px_put(aTHX_ h, "override_redirect", r->override_redirect); break;
        }
        case XCB_FOCUS_IN: case XCB_FOCUS_OUT: {
            xcb_focus_in_event_t *r = (void *)e; name = type == XCB_FOCUS_IN ? "FocusIn" : "FocusOut";
            px_put(aTHX_ h, "event", r->event); px_put(aTHX_ h, "detail", r->detail);
            px_put(aTHX_ h, "mode", r->mode); break;
        }
        case XCB_EXPOSE: {
            xcb_expose_event_t *r = (void *)e; name = "Expose";
            px_put(aTHX_ h, "window", r->window); px_put(aTHX_ h, "x", r->x); px_put(aTHX_ h, "y", r->y);
            px_put(aTHX_ h, "width", r->width); px_put(aTHX_ h, "height", r->height);
            px_put(aTHX_ h, "count", r->count); break;
        }
        case XCB_GE_GENERIC: {
            xcb_ge_generic_event_t *r = (void *)e;
            px_put(aTHX_ h, "extension", r->extension);
            px_put(aTHX_ h, "event_type", r->event_type);
            if (r->length > ((STRLEN)~(STRLEN)0 - 36) / 4) croak("Generic event size overflow");
            px_text(aTHX_ h, "extra", (const char *)e + 36, (STRLEN)r->length * 4); break;
        }
        }
        px_text(aTHX_ h, "name", name, strlen(name));
        RETVAL = newRV_inc((SV *)h);
    }
    LEAVE;
  OUTPUT: RETVAL
