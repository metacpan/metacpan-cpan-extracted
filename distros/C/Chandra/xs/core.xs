MODULE = Chandra    PACKAGE = Chandra

PROTOTYPES: DISABLE

PerlChandra *
new(class, ...)
    const char *class
PREINIT:
    HV *opts = NULL;
    SV **val;
    const char *title = "Chandra";
    const char *url = "about:blank";
    int width = 800;
    int height = 600;
    int resizable = 1;
    int debug = 0;
    SV *callback = NULL;
CODE:
    /* Parse hash arguments */
    if (items > 1) {
        int i;
        if (items % 2 == 0) {
            croak("Odd number of arguments to new()");
        }
        for (i = 1; i < items; i += 2) {
            const char *key = SvPV_nolen(ST(i));
            SV *value = ST(i + 1);
            
            if (strEQ(key, "title")) {
                title = SvPV_nolen(value);
            } else if (strEQ(key, "url")) {
                url = SvPV_nolen(value);
            } else if (strEQ(key, "width")) {
                width = SvIV(value);
            } else if (strEQ(key, "height")) {
                height = SvIV(value);
            } else if (strEQ(key, "resizable")) {
                resizable = SvIV(value);
            } else if (strEQ(key, "debug")) {
                debug = SvIV(value);
            } else if (strEQ(key, "callback")) {
                callback = value;
            }
        }
    }
    
    Newxz(RETVAL, 1, PerlChandra);
    RETVAL->wv.title = savepv(title);
    RETVAL->wv.url = savepv(url);
    RETVAL->wv.width = width;
    RETVAL->wv.height = height;
    RETVAL->wv.resizable = resizable;
    RETVAL->wv.debug = debug;
    RETVAL->initialized = 0;
    RETVAL->menubar.pc = RETVAL;
    
    /* Set up callback if provided */
    # uncoverable condition right count:2
    # uncoverable condition right count:3
    if (callback && SvOK(callback) && SvROK(callback)) {
        perl_callback = SvREFCNT_inc(callback);
        RETVAL->callback = perl_callback;
        RETVAL->wv.external_invoke_cb = external_invoke_cb;
        my_perl_interp = PERL_GET_THX;
    } else {
        RETVAL->wv.external_invoke_cb = NULL;
        RETVAL->callback = NULL;
    }
OUTPUT:
    RETVAL

void
# uncoverable subroutine
run(self)
    PerlChandra *self
CODE:
    # uncoverable statement
    webview_run(self->wv.title, self->wv.url, self->wv.width, self->wv.height, self->wv.resizable);

void
init(self)
    PerlChandra *self
CODE:
{
    SV *self_sv = ST(0);

    if (self->initialized) return;

    /* Set up Bind registry + dispatch callback directly in C */
    chandra_init_bind(aTHX_ self_sv);

    /* Initialize webview */
    # uncoverable branch true
    # uncoverable condition left count:1
    if (webview_init(&self->wv) != 0) {
        # uncoverable statement
        croak("Failed to initialize webview");
    }
    self->initialized = 1;

    /* Inject bridge JS directly from C constant */
    webview_eval(&self->wv, CHANDRA_BRIDGE_JS);
}

SV *
bind(self_sv, name_sv, callback)
    SV *self_sv
    SV *name_sv
    SV *callback
CODE:
{
    /* Register binding directly in C */
    STRLEN nlen;
    const char *name = SvPV(name_sv, nlen);
    chandra_app_bind(aTHX_ self_sv, name, nlen, callback);
    RETVAL = SvREFCNT_inc(self_sv);
}
OUTPUT:
    RETVAL

int
loop(self, ...)
    PerlChandra *self
PREINIT:
    int blocking = 1;
CODE:
    # uncoverable branch false
    # uncoverable condition right count:1
    if (items > 1) {
        blocking = SvIV(ST(1));
    }
    RETVAL = webview_loop(&self->wv, blocking);
OUTPUT:
    RETVAL

int
eval_js(self, js)
    PerlChandra *self
    const char *js
CODE:
    RETVAL = webview_eval(&self->wv, js);
OUTPUT:
    RETVAL

void
dispatch_eval_js(self, js)
    PerlChandra *self
    const char *js
CODE:
    webview_dispatch_with_free(&self->wv, deferred_eval_cb, strdup(js), free);

void
set_title(self, title)
    PerlChandra *self
    const char *title
CODE:
    webview_set_title(&self->wv, title);
    Safefree((char*)self->wv.title);
    self->wv.title = savepv(title);

void
terminate(self)
    PerlChandra *self
CODE:
    webview_terminate(&self->wv);

void
exit(self)
    PerlChandra *self
CODE:
    # uncoverable branch false class:ignore_covered_err
    # uncoverable condition right count:1
    if (self->initialized) {
        webview_exit(&self->wv);
    }

void
DESTROY(self)
    PerlChandra *self
CODE:
    if (self->callback) {
        SvREFCNT_dec(self->callback);
        perl_callback = NULL;
    }
    # uncoverable branch false
    # uncoverable condition right count:1
    if (self->wv.title) {
        Safefree((char*)self->wv.title);
    }
    # uncoverable branch false
    # uncoverable condition right count:1
    if (self->wv.url) {
        Safefree((char*)self->wv.url);
    }
    /* the tray, its menu's C tree, icon path, tooltip and callback */
    chandra_tray_teardown(aTHX_ self);
    /* the menu bar, its C trees and callback */
    chandra_menubar_teardown(aTHX_ &self->menubar);
#ifdef WEBVIEW_COCOA
    /* a quit must not end the loop of a window that is gone */
    webview_cocoa_menu_detach(&self->wv);
#endif
    /* nothing may reach the freed memory: the calls still waiting for the
     * event loop (a deferred tray sync, dispatch_eval_js) are dropped, the
     * window's signal handlers and delegates let go, and the window goes */
    webview_forget(&self->wv);
    Safefree(self);

const char *
title(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.title;
OUTPUT:
    RETVAL

const char *
url(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.url;
OUTPUT:
    RETVAL

int
width(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.width;
OUTPUT:
    RETVAL

int
height(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.height;
OUTPUT:
    RETVAL

void
resize(self, width, height)
    PerlChandra *self
    int width
    int height
CODE:
    webview_set_size(&self->wv, width, height);

void
_set_callback(self, callback)
    PerlChandra *self
    SV *callback
CODE:
    if (self->callback) {
        SvREFCNT_dec(self->callback);
        perl_callback = NULL;
    }
    if (SvOK(callback) && SvROK(callback)) {
        perl_callback = SvREFCNT_inc(callback);
        self->callback = perl_callback;
        self->wv.external_invoke_cb = external_invoke_cb;
        my_perl_interp = PERL_GET_THX;
    } else {
        self->wv.external_invoke_cb = NULL;
        self->callback = NULL;
    }

int
resizable(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.resizable;
OUTPUT:
    RETVAL

int
debug(self)
    PerlChandra *self
CODE:
    RETVAL = self->wv.debug;
OUTPUT:
    RETVAL

SV *
# uncoverable subroutine
dialog(self, dlgtype, flags, title, arg)
    PerlChandra *self
    int dlgtype
    int flags
    const char *title
    const char *arg
PREINIT:
    char result[4096];
CODE:
    # uncoverable statement
    memset(result, 0, sizeof(result));
    # uncoverable statement
    webview_dialog(&self->wv, dlgtype, flags, title, arg, result, sizeof(result));
    # uncoverable statement
    # uncoverable branch true
    # uncoverable branch false
    # uncoverable condition left count:1
    # uncoverable condition right count:1
    if (strlen(result) > 0) {
        # uncoverable statement
        RETVAL = newSVpv(result, 0);
    } else {
        # uncoverable statement
        RETVAL = &PL_sv_undef;
    }
OUTPUT:
    RETVAL

int
inject_css(self, css)
    PerlChandra *self
    const char *css
CODE:
    RETVAL = webview_inject_css(&self->wv, css);
OUTPUT:
    RETVAL

void
set_fullscreen(self, fullscreen)
    PerlChandra *self
    int fullscreen
CODE:
    webview_set_fullscreen(&self->wv, fullscreen);

void
set_color(self, r, g, b, a)
    PerlChandra *self
    int r
    int g
    int b
    int a
CODE:
    webview_set_color(&self->wv, (uint8_t)r, (uint8_t)g, (uint8_t)b, (uint8_t)a);

void
_xs_dispatch(json_str)
    SV *json_str
CODE:
{
    SV *bind = get_sv("Chandra::_xs_bind", 0);
    # uncoverable condition left count:1
    if (!bind || !SvOK(bind)) XSRETURN_EMPTY;

    {
        dSP;
        int count;
        SV *result;

        ENTER; SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(bind);
        XPUSHs(json_str);
        PUTBACK;
        count = call_method("dispatch", G_SCALAR);
        SPAGAIN;
        # uncoverable condition right count:1
        result = (count > 0) ? POPs : &PL_sv_undef;

        # uncoverable branch false
        # uncoverable condition right count:1
        # uncoverable condition right count:2
        # uncoverable condition right count:3
        if (SvOK(result) && SvROK(result) && SvTYPE(SvRV(result)) == SVt_PVHV) {
            HV *res_hv = (HV *)SvRV(result);
            SV **id_svp = hv_fetchs(res_hv, "id", 0);

            # uncoverable condition right count:2
            if (id_svp && SvOK(*id_svp)) {
                HV *bind_hv = (HV *)SvRV(bind);
                SV **app_svp = hv_fetchs(bind_hv, "app", 0);

                # uncoverable condition right count:1
                if (app_svp && SvOK(*app_svp)) {
                    SV **result_svp = hv_fetchs(res_hv, "result", 0);
                    SV **error_svp = hv_fetchs(res_hv, "error", 0);

                    /* Build JS resolve string directly in C */
                    int id_int = (int)SvIV(*id_svp);
                    SV *js_sv = chandra_bind_js_resolve(aTHX_ id_int,
                        result_svp ? *result_svp : &PL_sv_undef,
                        error_svp ? *error_svp : &PL_sv_undef);

                    # uncoverable branch false
                    # uncoverable condition right count:1
                    if (js_sv) {
                        /* Dispatch eval directly via webview */
                        PerlChandra *pc = CHANDRA_PC_FROM_APP(*app_svp);
                        # uncoverable condition right count:1
                        if (pc && pc->initialized) {
                            chandra_dispatch_eval_js(aTHX_ pc, SvPV_nolen(js_sv));
                        }
                        SvREFCNT_dec(js_sv);
                    }
                }
            }
        }

        FREETMPS; LEAVE;
    }
}

void
_xs_init_bind(self)
    SV *self
CODE:
{
    SV *bind = get_sv("Chandra::_xs_bind", 0);
    int need_new = 1;

    # uncoverable condition right count:1
    # uncoverable condition right count:3
    if (bind && SvOK(bind) && SvROK(bind)) {
        HV *bind_hv = (HV *)SvRV(bind);
        SV **app_svp = hv_fetchs(bind_hv, "app", 0);
        # uncoverable condition right count:1
        # uncoverable condition right count:2
        if (app_svp && SvOK(*app_svp)
            && SvRV(*app_svp) == SvRV(self)) {
            /* Same app object - reuse existing bind */
            (void)hv_stores(bind_hv, "app", newSVsv(self));
            need_new = 0;
        }
    }

    if (need_new) {
        /* Create Chandra::Bind hash directly in C */
        HV *bind_hv = newHV();
        (void)hv_stores(bind_hv, "app", newSVsv(self));
        SV *new_bind = sv_bless(newRV_noinc((SV *)bind_hv),
                                gv_stashpvs("Chandra::Bind", GV_ADD));
        sv_setsv(get_sv("Chandra::_xs_bind", GV_ADD), new_bind);
        SvREFCNT_dec(new_bind);
    }

    /* Set callback directly on PerlChandra struct */
    {
        PerlChandra *pc = INT2PTR(PerlChandra *, SvIV(SvRV(self)));
        CV *dispatch_cv = get_cv("Chandra::_xs_dispatch", 0);
        SV *callback = newRV_inc((SV *)dispatch_cv);

        if (pc->callback) {
            SvREFCNT_dec(pc->callback);
            perl_callback = NULL;
        }
        perl_callback = SvREFCNT_inc(callback);
        pc->callback = perl_callback;
        pc->wv.external_invoke_cb = external_invoke_cb;
        my_perl_interp = PERL_GET_THX;
        SvREFCNT_dec(callback);
    }
}

void
_xs_bind_method(self, name, sub)
    SV *self
    SV *name
    SV *sub
CODE:
{
    SV *bind = get_sv("Chandra::_xs_bind", 0);

    /* Ensure bind exists */
    if (!bind || !SvOK(bind)) {
        /* Create Chandra::Bind hash directly in C */
        HV *bind_hv = newHV();
        (void)hv_stores(bind_hv, "app", newSVsv(self));
        SV *new_bind = sv_bless(newRV_noinc((SV *)bind_hv),
                                gv_stashpvs("Chandra::Bind", GV_ADD));
        sv_setsv(get_sv("Chandra::_xs_bind", GV_ADD), new_bind);
        SvREFCNT_dec(new_bind);
        bind = get_sv("Chandra::_xs_bind", 0);
    }

    /* Register directly in the bind registry */
    {
        STRLEN nlen;
        const char *nstr = SvPV(name, nlen);
        chandra_bind_register(aTHX_ nstr, nlen, sub);
    }
}

 # ---- Test doors: run the webview callbacks without a webview ----

void
_xs_test_invoke(self, arg)
    PerlChandra *self
    const char *arg
CODE:
    external_invoke_cb(&self->wv, arg);

void
_xs_test_tray_menu(self, item_id)
    PerlChandra *self
    int item_id
CODE:
    tray_menu_cb(&self->wv, item_id);

SV *
_xs_test_tray_menu_parse(menu_json)
    const char *menu_json
CODE:
{
    /* what a low-level tray is given for its JSON menu */
    int count = 0;
    struct webview_menu_item *c = chandra_menu_build_c(aTHX_
        chandra_tray_items_from_json(aTHX_ menu_json), &count);
    RETVAL = newRV_noinc((SV *)chandra_menu_c_dump(aTHX_ c, count));
    chandra_menu_free_c(c, count);
}
OUTPUT:
    RETVAL

 # ---- Test doors: the default macOS menu bar ----
 # The specification (webview-default-menu.h) is data and is read on every
 # platform. The _xs_test_cocoa_* doors exist on macOS only: they read the menu
 # AppKit has, send key equivalents to it and ask the application delegate.

SV *
_xs_test_default_menu()
CODE:
    RETVAL = chandra_default_menu_spec(aTHX);
OUTPUT:
    RETVAL

SV *
_xs_test_default_menu_mods(mods)
    UV mods
CODE:
    RETVAL = newRV_noinc((SV *)chandra_default_menu_mods(aTHX_ (unsigned long)mods));
OUTPUT:
    RETVAL

#ifdef WEBVIEW_COCOA

SV *
_xs_test_cocoa_main_menu()
CODE:
{
    chandra_default_menu_collect ctx;
    HV *hv = newHV();
    int state;
    ctx.menus = newAV();
    ctx.items = NULL;
    state = webview_cocoa_menu_visit(chandra_default_menu_collect_cb, &ctx);
    (void)hv_stores(hv, "state", newSViv(state));
    (void)hv_stores(hv, "menus", newRV_noinc((SV *)ctx.menus));
    RETVAL = newRV_noinc((SV *)hv);
}
OUTPUT:
    RETVAL

int
_xs_test_cocoa_install_default_menu()
CODE:
    RETVAL = webview_cocoa_install_default_menu();
OUTPUT:
    RETVAL

int
_xs_test_cocoa_key(chars, mods)
    const char *chars
    UV mods
CODE:
    RETVAL = webview_cocoa_menu_perform_key(chars, (unsigned long)mods);
OUTPUT:
    RETVAL

void
_xs_test_cocoa_focus(self)
    PerlChandra *self
CODE:
    webview_cocoa_menu_focus_webview(&self->wv);

IV
_xs_test_cocoa_ask_terminate()
CODE:
    RETVAL = (IV)webview_cocoa_menu_ask_terminate();
OUTPUT:
    RETVAL

#endif

 # ---- Test doors: key combinations and the menu model ----
 # chandra_accel.h and chandra_menu.h, the pieces Chandra::Menu, Chandra::Tray and
 # Chandra::ContextMenu share, reached without a window.

SV *
_xs_test_combo_normalize(combo, primary_is_meta = 0)
    SV *combo
    int primary_is_meta
CODE:
{
    STRLEN len;
    const char *s = SvPV(combo, len);
    char out[1024];
    size_t n = chandra_combo_normalize(s, len,
        primary_is_meta ? CHANDRA_MOD_META : CHANDRA_MOD_CTRL, out, sizeof(out));
    RETVAL = newSVpvn(out, n);
}
OUTPUT:
    RETVAL

SV *
_xs_test_accel(accel, mac = 0)
    SV *accel
    int mac
CODE:
{
    STRLEN len;
    const char *s = SvPV(accel, len);
    chandra_combo c;
    HV *hv = newHV();
    int err = chandra_accel_parse(s, len, mac ? CHANDRA_MOD_META : CHANDRA_MOD_CTRL, &c);
    (void)hv_stores(hv, "error", newSVpv(chandra_accel_error(err), 0));
    (void)hv_stores(hv, "ok", newSViv(err == CHANDRA_ACCEL_OK));
    if (err == CHANDRA_ACCEL_OK) {
        char buf[256];
        chandra_accel_key_facts f;
        SV *display;
        chandra_combo_format(&c, buf, sizeof(buf), 0);
        (void)hv_stores(hv, "canonical", newSVpv(buf, 0));
        (void)hv_stores(hv, "key", newSVpv(c.key, 0));
        (void)hv_stores(hv, "mods", newSVuv(c.mods));
        chandra_accel_key_lookup(c.key, &f);
        (void)hv_stores(hv, "cocoa", newSVuv(f.cocoa));
        (void)hv_stores(hv, "gdk", newSVpv(f.gdk, 0));
        (void)hv_stores(hv, "vk", newSViv(f.vk));
        chandra_accel_display(&c, mac, buf, sizeof(buf));
        display = newSVpv(buf, 0);
        SvUTF8_on(display);
        (void)hv_stores(hv, "display", display);
    }
    RETVAL = newRV_noinc((SV *)hv);
}
OUTPUT:
    RETVAL

SV *
_xs_test_accel_key(key)
    const char *key
CODE:
{
    /* what a platform is told for a key, valid or not */
    chandra_accel_key_facts f;
    HV *hv = newHV();
    chandra_accel_key_lookup(key, &f);
    (void)hv_stores(hv, "cocoa", newSVuv(f.cocoa));
    (void)hv_stores(hv, "gdk", newSVpv(f.gdk, 0));
    (void)hv_stores(hv, "vk", newSViv(f.vk));
    RETVAL = newRV_noinc((SV *)hv);
}
OUTPUT:
    RETVAL

SV *
_xs_test_menu_roles()
CODE:
{
    AV *av = newAV();
    int i;
    for (i = 0; i < CHANDRA_MENU_ROLE_COUNT; i++) {
        const chandra_menu_role *r = &chandra_menu_roles[i];
        HV *hv = newHV();
        (void)hv_stores(hv, "name", newSVpv(r->name, 0));
        (void)hv_stores(hv, "label", newSVpv(r->label, 0));
        (void)hv_stores(hv, "accel_mac", newSVpv(r->accel_mac, 0));
        (void)hv_stores(hv, "accel_other", newSVpv(r->accel_other, 0));
        (void)hv_stores(hv, "accel", newSVpv(chandra_menu_role_accel(r), 0));
        (void)hv_stores(hv, "selector", r->selector ? newSVpv(r->selector, 0) : newSV(0));
        (void)hv_stores(hv, "edit", newSViv(r->edit));
        av_push(av, newRV_noinc((SV *)hv));
    }
    RETVAL = newRV_noinc((SV *)av);
}
OUTPUT:
    RETVAL

SV *
_xs_test_menu_normalize(items)
    SV *items
CODE:
    RETVAL = newRV_noinc((SV *)chandra_menu_normalize_items(aTHX_ items, "Chandra::Menu"));
OUTPUT:
    RETVAL

void
_xs_test_menu_assign_ids(owner, items)
    SV *owner
    SV *items
CODE:
    chandra_menu_assign_ids(aTHX_ (HV *)SvRV(owner), (AV *)SvRV(items), "Chandra::Menu");

SV *
_xs_test_menu_build(items)
    SV *items
CODE:
{
    int count = 0;
    struct webview_menu_item *c = chandra_menu_build_c(aTHX_ (AV *)SvRV(items), &count);
    RETVAL = newRV_noinc((SV *)chandra_menu_c_dump(aTHX_ c, count));
    chandra_menu_free_c(c, count);
}
OUTPUT:
    RETVAL

SV *
_xs_test_menu_find(items, key)
    SV *items
    SV *key
CODE:
{
    HV *found = chandra_menu_find(aTHX_ (AV *)SvRV(items), key);
    RETVAL = found ? newRV_inc((SV *)found) : newSV(0);
}
OUTPUT:
    RETVAL

SV *
_xs_test_menu_json(items)
    SV *items
CODE:
    RETVAL = chandra_menu_to_json(aTHX_ (AV *)SvRV(items));
OUTPUT:
    RETVAL

 # ---- Test doors: dispatch, and the tray's native menu ----

void
_xs_test_menu_dispatch(owner, id, style = 0, checked = NULL)
    SV *owner
    IV id
    int style
    SV *checked
PPCODE:
{
    int changed = 0;
    int ran = chandra_menu_dispatch(aTHX_ owner, id, style,
        (checked && SvOK(checked)) ? checked : NULL, &changed, "Chandra::Menu");
    mXPUSHi(ran);
    mXPUSHi(changed);
}

SV *
_xs_test_menu_closure(owner)
    SV *owner
CODE:
    RETVAL = chandra_menu_closure(aTHX_ owner, xs_chandra_menu_dispatch_closure);
OUTPUT:
    RETVAL

 # ---- Test doors: calls waiting for the event loop (webview_dispatch) ----

void
_xs_test_dispatch_probe(self)
    PerlChandra *self
CODE:
    webview_dispatch_with_free(&self->wv, chandra_dispatch_probe_cb, NULL,
                               chandra_dispatch_probe_free);

SV *
_xs_test_dispatch_counts(reset = 0)
    int reset
CODE:
{
    AV *av = newAV();
    av_push(av, newSViv(chandra_dispatch_probe_ran));
    av_push(av, newSViv(chandra_dispatch_probe_freed));
    if (reset) chandra_dispatch_probe_ran = chandra_dispatch_probe_freed = 0;
    RETVAL = newRV_noinc((SV *)av);
}
OUTPUT:
    RETVAL

 # webview_forget without freeing the object, to watch the window let go

void
_xs_test_forget(self)
    PerlChandra *self
CODE:
    webview_forget(&self->wv);

#ifdef WEBVIEW_GTK

 # the titles of the GTK windows there are

SV *
_xs_test_toplevels()
CODE:
{
    AV *av = newAV();
    GList *all = gtk_window_list_toplevels(), *l;
    for (l = all; l; l = l->next) {
        /* undef for a window without a title */
        av_push(av, newSVpv(gtk_window_get_title(GTK_WINDOW(l->data)), 0));
    }
    g_list_free(all);
    RETVAL = newRV_noinc((SV *)av);
}
OUTPUT:
    RETVAL

#endif

 # the calls waiting for this window, or (as a class method) for every one

int
_xs_test_dispatch_pending(self_sv)
    SV *self_sv
CODE:
{
    if (sv_isobject(self_sv)) {
        PerlChandra *pc = INT2PTR(PerlChandra *, SvIV(SvRV(self_sv)));
        /* the window's own calls, and its menu bar's */
        RETVAL = webview_dispatch_pending(&pc->wv) + webview_dispatch_pending(&pc->menubar);
    } else {
        RETVAL = webview_dispatch_pending(NULL);
    }
}
OUTPUT:
    RETVAL

IV
_xs_test_tray_sync_pending(self)
    PerlChandra *self
CODE:
    RETVAL = self->tray_sync_pending;
OUTPUT:
    RETVAL

#ifdef WEBVIEW_GTK

SV *
_xs_test_tray_native(self)
    PerlChandra *self
CODE:
{
    /* the GtkMenu the tray pops up, as GTK has it */
    struct webview_tray_gtk *priv = (struct webview_tray_gtk *)self->tray._priv;
    AV *list = newAV();
    /* a tray that is shown always has its menu */
    if (priv) webview_menu_gtk_visit(priv->menu, chandra_menu_gtk_collect, list);
    RETVAL = newRV_noinc((SV *)list);
}
OUTPUT:
    RETVAL

#endif
