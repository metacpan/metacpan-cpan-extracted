 # ============================================================
 # Chandra::Menu - an app's native menu bar, on the shared menu
 # model (include/chandra/chandra_app_menu.h)
 # ============================================================

MODULE = Chandra    PACKAGE = Chandra::Menu

PROTOTYPES: DISABLE

 # ---- new(app => $app, items => \@items, on_activate => \&code) ----

SV *
new(class, ...)
    const char *class
CODE:
{
    HV *hv = newHV();
    SV *app = NULL, *win = NULL, *items_sv = NULL, *on_activate = NULL;
    AV *list;
    I32 i;

    if (items % 2 == 0)
        croak("%s->new takes key => value pairs", class);
    for (i = 1; i + 1 < items; i += 2) {
        const char *key = SvPV_nolen(ST(i));
        if (strEQ(key, "app"))              app = ST(i + 1);
        else if (strEQ(key, "window"))      win = ST(i + 1);
        else if (strEQ(key, "items"))       items_sv = ST(i + 1);
        else if (strEQ(key, "on_activate")) on_activate = ST(i + 1);
        else warn("%s: new ignores %s", CHANDRA_APP_MENU_WHERE, key);
    }
    if (app && SvOK(app) && !chandra_menu_is_hash(app))
        croak("%s: app is a Chandra::App", CHANDRA_APP_MENU_WHERE);
    if (win && SvOK(win) && !(sv_isobject(win) && sv_derived_from(win, "Chandra::Window")))
        croak("%s: window is a Chandra::Window", CHANDRA_APP_MENU_WHERE);
    if (chandra_menu_is_hash(app) && win && SvOK(win))
        croak("%s: a menu is for an app or for a window, not both", CHANDRA_APP_MENU_WHERE);
    /* the app (or window) holds its menu: the menu holds it weakly */
    if (chandra_menu_is_hash(app)) {
        SV *weak = newSVsv(app);
        sv_rvweaken(weak);
        (void)hv_stores(hv, "app", weak);
    } else {
        (void)hv_stores(hv, "app", newSV(0));
    }
    if (win && SvOK(win)) {
        SV *weak = newSVsv(win);
        sv_rvweaken(weak);
        (void)hv_stores(hv, "window", weak);
    }
    (void)hv_stores(hv, "_next_id", newSViv(1));
    (void)hv_stores(hv, "_handlers", newRV_noinc((SV *)newHV()));
    (void)hv_stores(hv, "_on_activate",
        chandra_menu_is_code(on_activate) ? newSVsv(on_activate) : newSV(0));
    (void)hv_stores(hv, "_wanted", newSViv(0));
    (void)hv_stores(hv, "_check", newSViv(0));
    if (items_sv && SvOK(items_sv)) {
        list = chandra_menu_normalize_items(aTHX_
            chandra_app_menu_expand(aTHX_ items_sv, chandra_app_menu_target(aTHX_ hv)),
            CHANDRA_APP_MENU_WHERE);
    } else {
        list = newAV();
    }
    (void)hv_stores(hv, "_items", newRV_noinc((SV *)list));
    chandra_menu_assign_ids(aTHX_ hv, list, CHANDRA_APP_MENU_WHERE);
    RETVAL = sv_bless(newRV_noinc((SV *)hv), gv_stashpv(class, GV_ADD));
}
OUTPUT:
    RETVAL

 # ---- add_menu($label, \@items, %item) - a menu of the bar ----

SV *
add_menu(self, label_sv, items_sv, ...)
    SV *self
    SV *label_sv
    SV *items_sv
CODE:
{
    HV *src = newHV();
    SV *src_rv = sv_2mortal(newRV_noinc((SV *)src));
    I32 i;
    for (i = 3; i + 1 < items; i += 2) {
        STRLEN klen;
        const char *key = SvPV(ST(i), klen);
        (void)hv_store(src, key, (I32)klen, newSVsv(ST(i + 1)), 0);
    }
    (void)hv_stores(src, "label", newSVsv(label_sv));
    (void)hv_stores(src, "submenu", newSVsv(chandra_app_menu_expand(aTHX_ items_sv,
        chandra_app_menu_target(aTHX_ (HV *)SvRV(self)))));
    chandra_app_menu_append(aTHX_ self,
        (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0)), src_rv);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- add_standard($which, %opts) - app, file, edit, view, window or help ----

SV *
add_standard(self, which, ...)
    SV *self
    const char *which
CODE:
{
    const chandra_std_menu *spec = chandra_app_menu_std_find(which);
    if (!spec) {
        warn("%s: there is no standard menu \"%s\" (app, file, edit, view, window, help)",
             CHANDRA_APP_MENU_WHERE, which);
    } else {
        HV *opts = (HV *)sv_2mortal((SV *)newHV());
        HV *std;
        I32 i;
        for (i = 2; i + 1 < items; i += 2) {
            STRLEN klen;
            const char *key = SvPV(ST(i), klen);
            (void)hv_store(opts, key, (I32)klen, newSVsv(ST(i + 1)), 0);
        }
        std = chandra_app_menu_standard(aTHX_ spec, opts,
            chandra_app_menu_target(aTHX_ (HV *)SvRV(self)), CHANDRA_APP_MENU_MAC);
        /* the application menu is macOS's alone */
        if (std) {
            chandra_app_menu_append(aTHX_ self,
                (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0)),
                sv_2mortal(newRV_noinc((SV *)std)));
        }
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- add_item($menu, \%item) or add_item($menu, $label, \&handler) - an item
 # at the end of a menu (an id, name, label or 'File/Recent' path), or of the
 # bar itself with an undef or empty $menu

SV *
add_item(self, ...)
    SV *self
ALIAS:
    add_separator = 1
CODE:
{
    HV *hv = (HV *)SvRV(self);
    AV *list = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    SV *path_sv = items > 1 ? ST(1) : &PL_sv_undef;
    SV *item_sv = items > 2 ? ST(2) : &PL_sv_undef;
    SV *item = item_sv;
    int ok = 1;

    if (ix == 0 && items < 3)
        croak("Usage: $menu->add_item($menu_key, \\%%item) or add_item($menu_key, $label, \\&handler)");
    if (ix == 1) {
        HV *src = newHV();
        (void)hv_stores(src, "separator", newSViv(1));
        item = sv_2mortal(newRV_noinc((SV *)src));
    } else if (!chandra_menu_is_hash(item_sv)) {
        HV *src = newHV();
        (void)hv_stores(src, "label", newSVsv(item_sv));
        if (items > 3) (void)hv_stores(src, "handler", newSVsv(ST(3)));
        item = sv_2mortal(newRV_noinc((SV *)src));
    }
    if (SvOK(path_sv) && sv_len(path_sv) > 0) {
        HV *menu = chandra_app_menu_lookup(aTHX_ self, path_sv);
        AV *sub = menu ? chandra_menu_submenu_of(aTHX_ menu) : NULL;
        if (menu && !sub)
            warn("%s: \"%" SVf "\" is an item, not a menu", CHANDRA_APP_MENU_WHERE, SVfARG(path_sv));
        if (sub) list = sub;
        else ok = 0;
    }
    if (ok) chandra_app_menu_append(aTHX_ self, list, item);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- update_item($key, key => value, ...) ----

SV *
update_item(self, key_sv, ...)
    SV *self
    SV *key_sv
CODE:
{
    HV *item = chandra_app_menu_lookup(aTHX_ self, key_sv);
    if (item) {
        HV *src = chandra_menu_merge_update(aTHX_ item, &ST(2), (int)(items - 2),
                                            CHANDRA_APP_MENU_WHERE);
        chandra_menu_replace_item(aTHX_ (HV *)SvRV(self), item, src, CHANDRA_APP_MENU_WHERE);
        chandra_app_menu_sync(aTHX_ self);
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- remove_item($key) / remove_menu($key) - with its submenu ----

SV *
remove_item(self, key_sv)
    SV *self
    SV *key_sv
ALIAS:
    remove_menu = 1
CODE:
{
    HV *item = chandra_app_menu_lookup(aTHX_ self, key_sv);
    PERL_UNUSED_VAR(ix);
    if (item) {
        chandra_menu_remove_item(aTHX_ (HV *)SvRV(self), item);
        chandra_app_menu_sync(aTHX_ self);
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- find($key) - the item (read it; change it with update_item), or undef ----

SV *
find(self, key_sv)
    SV *self
    SV *key_sv
CODE:
{
    HV *item = chandra_menu_find(aTHX_ (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0)), key_sv);
    RETVAL = item ? newRV_inc((SV *)item) : &PL_sv_undef;
}
OUTPUT:
    RETVAL

 # ---- items() - the menus of the bar, a copy of the list ----

SV *
items(self)
    SV *self
CODE:
{
    AV *src = (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0));
    AV *copy = newAV();
    SSize_t i, n = av_len(src) + 1;
    for (i = 0; i < n; i++) av_push(copy, newSVsv(*av_fetch(src, i, 0)));
    RETVAL = newRV_noinc((SV *)copy);
}
OUTPUT:
    RETVAL

 # ---- on_activate(\&code) - for the items without a handler ----

SV *
on_activate(self, handler)
    SV *self
    SV *handler
CODE:
    (void)hv_stores((HV *)SvRV(self), "_on_activate",
        chandra_menu_is_code(handler) ? newSVsv(handler) : newSV(0));
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

 # ---- install() / remove() / is_installed() ----

SV *
install(self)
    SV *self
ALIAS:
    remove = 1
CODE:
    if (ix) chandra_app_menu_remove(aTHX_ self);
    else    chandra_app_menu_install(aTHX_ self);
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

int
is_installed(self)
    SV *self
CODE:
    RETVAL = chandra_app_menu_is_installed(aTHX_ self);
OUTPUT:
    RETVAL

 # ---- _sync() - the native bar follows the menu ----

void
_sync(self)
    SV *self
CODE:
    chandra_app_menu_sync(aTHX_ self);

SV *
_menu_json(self)
    SV *self
CODE:
    RETVAL = chandra_menu_to_json(aTHX_ (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0)));
OUTPUT:
    RETVAL

 # ---- _make_dispatch_callback() - what the native bar calls, with an item id ----

SV *
_make_dispatch_callback(self)
    SV *self
CODE:
    RETVAL = chandra_menu_closure(aTHX_ self, xs_chandra_app_menu_dispatch_closure);
OUTPUT:
    RETVAL

 # ---- _xs_test_standard($which, $mac, $app, \%opts) - a standard menu as the
 # item it becomes, for either platform

SV *
_xs_test_standard(which, mac, app, opts)
    const char *which
    int mac
    SV *app
    SV *opts
CODE:
{
    const chandra_std_menu *spec = chandra_app_menu_std_find(which);
    HV *std = spec ? chandra_app_menu_standard(aTHX_ spec,
        chandra_menu_is_hash(opts) ? (HV *)SvRV(opts) : NULL,
        chandra_menu_is_hash(app) ? app : NULL, mac) : NULL;
    RETVAL = std ? newRV_noinc((SV *)std) : &PL_sv_undef;
}
OUTPUT:
    RETVAL

 # ---- the checks made when a menu goes native, for an app and items as given:
 # keys taken from the page, and Chandra::Shortcut's

void
_xs_test_check(app, items_sv)
    SV *app
    SV *items_sv
CODE:
    if (chandra_menu_is_hash(app) && chandra_menu_is_array(items_sv))
        chandra_app_menu_check(aTHX_ app, (AV *)SvRV(items_sv));

 # ---- DESTROY() - a menu that goes takes its bar with it ----

void
DESTROY(self)
    SV *self
CODE:
    /* in global destruction the window may be gone first */
    if (!PL_dirty)
        chandra_app_menu_take_down(aTHX_ chandra_app_menu_state(aTHX_ (HV *)SvRV(self)), self);

 # ============================================================
 # A child window's menu bar: Chandra::Window->menu
 # ============================================================

MODULE = Chandra    PACKAGE = Chandra::Window

 # ---- menu() - the window's menu bar, a Chandra::Menu made on first use and
 # shown at once; menu(\@items) and menu($menu) install another, menu(undef)
 # takes the bar away. set_menu is menu with an argument. ----

SV *
menu(self, ...)
    SV *self
ALIAS:
    set_menu = 1
CODE:
{
    HV *hv = (HV *)SvRV(self);
    SV *current = chandra_menu_get(aTHX_ hv, "_menu");
    SV *arg = items > 1 ? ST(1) : NULL;
    if (ix == 1 && !arg)
        croak("Usage: $window->set_menu(\\@items | $menu | undef)");
    if (!arg && chandra_menu_is_hash(current)) {
        RETVAL = newSVsv(current);
    } else if (arg && !SvOK(arg)) {
        if (chandra_menu_is_hash(current)) chandra_app_menu_remove(aTHX_ current);
        CHANDRA_MENU_DELETE(hv, "_menu");
        RETVAL = &PL_sv_undef;
    } else if (arg && sv_isobject(arg) && sv_derived_from(arg, "Chandra::Menu")) {
        HV *menu_hv = (HV *)SvRV(arg);
        SV *owner = chandra_app_menu_target(aTHX_ menu_hv);
        if (owner && SvRV(owner) != SvRV(self))
            croak("Chandra::Window::menu: that Chandra::Menu belongs to another app or window");
        if (!owner) {
            /* a menu made without a window becomes this one's */
            SV *weak = newSVsv(self);
            sv_rvweaken(weak);
            (void)hv_stores(menu_hv, "window", weak);
        }
        chandra_app_menu_install(aTHX_ arg);
        RETVAL = newSVsv(arg);
    } else if (!arg || chandra_menu_is_array(arg)) {
        dSP;
        int count;
        SV *menu;
        load_module(PERL_LOADMOD_NOIMPORT, newSVpvs("Chandra::Menu"), NULL);
        ENTER; SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 5);
        PUSHs(sv_2mortal(newSVpvs("Chandra::Menu")));
        PUSHs(sv_2mortal(newSVpvs("window")));
        PUSHs(self);
        PUSHs(sv_2mortal(newSVpvs("items")));
        PUSHs(arg ? arg : &PL_sv_undef);
        PUTBACK;
        count = call_method("new", G_SCALAR);
        SPAGAIN;
        /* G_SCALAR gives one value */
        menu = count > 0 ? newSVsv(POPs) : newSV(0); /* # uncoverable condition right count:1 */
        PUTBACK;
        FREETMPS; LEAVE;
        chandra_app_menu_install(aTHX_ menu);
        RETVAL = menu;
    } else {
        croak("Chandra::Window::menu takes a list of items, a Chandra::Menu or undef");
    }
}
OUTPUT:
    RETVAL

 # ---- test doors: the window's bar as a choice reaches it, and as GTK has it ----

int
_xs_test_menubar_activate(self, id)
    SV *self
    int id
CODE:
{
    struct webview_menubar_host *h = chandra_window_host(aTHX_ self);
    RETVAL = WEBVIEW_MENU_ACTIVATE_NONE;
    if (h) RETVAL = webview_menubar_host_activate(h, id);
}
OUTPUT:
    RETVAL

int
_xs_test_menubar_pending(self)
    SV *self
CODE:
{
    chandra_menubar_state *s = chandra_window_menubar(aTHX_ self, 0);
    RETVAL = CHANDRA_MENUBAR_NONE;
    if (s) RETVAL = s->next_op;
}
OUTPUT:
    RETVAL

#ifdef WEBVIEW_GTK

SV *
_xs_test_menubar_native(self)
    SV *self
CODE:
{
    struct webview_menubar_host *h = chandra_window_host(aTHX_ self);
    if (h && h->menubar_widget) {
        AV *list = newAV();
        webview_menu_gtk_visit(h->menubar_widget, chandra_menu_gtk_collect, list);
        RETVAL = newRV_noinc((SV *)list);
    } else {
        RETVAL = &PL_sv_undef;
    }
}
OUTPUT:
    RETVAL

SV *
_xs_test_menubar_geometry(self)
    SV *self
CODE:
{
    struct webview_menubar_host *h = chandra_window_host(aTHX_ self);
    HV *out = newHV();
    if (h) {
        GtkAllocation a;
        int width = 0, height = 0;
        gtk_window_get_size(GTK_WINDOW(h->window), &width, &height);
        gtk_widget_get_allocation(gtk_widget_get_parent(h->webview), &a);
        (void)hv_stores(out, "window", newSViv(height));
        (void)hv_stores(out, "page", newSViv(a.height));
        (void)hv_stores(out, "menubar", newSViv(webview_gtk_menubar_height(h)));
    }
    RETVAL = newRV_noinc((SV *)out);
}
OUTPUT:
    RETVAL

#endif
