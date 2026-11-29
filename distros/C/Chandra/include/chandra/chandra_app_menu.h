/*
 * chandra_app_menu.h - Chandra::Menu: an app's menu bar on the shared menu
 * model (chandra_menu.h) and the native bar (chandra_menubar.h)
 *
 * A Chandra::Menu is a hash:
 *
 *   app           the Chandra::App, held weakly (the app holds its menu)
 *   _items        canonical items: the menus of the bar, with their items
 *   _next_id, _handlers, _on_activate   as every owner of the model has them
 *   _wanted       install was asked for: the bar shows this menu whenever the
 *                 app runs and the menu has items
 *   _check        the accelerators are still to be checked against the page's
 *                 keys and Chandra::Shortcut (once per install)
 *
 * The window's PerlChandra says which menu its bar shows (menubar_owner, a weak
 * reference): the one that last went native. Everything that changes a menu
 * ends in chandra_app_menu_sync, which makes the native bar follow.
 */

#ifndef CHANDRA_APP_MENU_H
#define CHANDRA_APP_MENU_H

#define CHANDRA_APP_MENU_WHERE "Chandra::Menu"

#if defined(__APPLE__)
#  define CHANDRA_APP_MENU_MAC 1
#else
#  define CHANDRA_APP_MENU_MAC 0
#endif

/* ---- the standard menus, as data ---------------------------------------------- */

#define CHANDRA_STD_ALL         0
#define CHANDRA_STD_MAC         1   /* on macOS only */
#define CHANDRA_STD_OTHER       2   /* everywhere but macOS */
#define CHANDRA_STD_ASKED       3   /* when asked for (toggledevtools: or the app debugs) */
#define CHANDRA_STD_ASKED_OTHER 4   /* when asked for, not on macOS */

typedef struct { const char *role; int where; } chandra_std_item;   /* role NULL: a separator */

static const chandra_std_item chandra_std_app_items[] = {
    { "about", 0 }, { NULL, 0 }, { "hide", 0 }, { "hideothers", 0 }, { "unhide", 0 },
    { NULL, 0 }, { "quit", 0 }
};
static const chandra_std_item chandra_std_file_items[] = {
    { "close", CHANDRA_STD_MAC }, { "quit", CHANDRA_STD_OTHER }
};
static const chandra_std_item chandra_std_edit_items[] = {
    { "undo", 0 }, { "redo", 0 }, { NULL, 0 }, { "cut", 0 }, { "copy", 0 }, { "paste", 0 },
    { "pasteandmatchstyle", CHANDRA_STD_MAC }, { "delete", 0 }, { NULL, 0 }, { "selectall", 0 }
};
static const chandra_std_item chandra_std_view_items[] = {
    { "reload", 0 }, { "forcereload", 0 }, { "toggledevtools", CHANDRA_STD_ASKED }, { NULL, 0 },
    { "resetzoom", 0 }, { "zoomin", 0 }, { "zoomout", 0 }, { NULL, 0 }, { "togglefullscreen", 0 }
};
static const chandra_std_item chandra_std_window_items[] = {
    { "minimize", 0 }, { "zoom", 0 }, { NULL, CHANDRA_STD_MAC }, { "front", CHANDRA_STD_MAC },
    { "close", CHANDRA_STD_OTHER }
};
static const chandra_std_item chandra_std_help_items[] = {
    { "about", CHANDRA_STD_ASKED_OTHER }
};

typedef struct {
    const char *which;
    const char *label;     /* NULL: the app's title */
    int mac_only;
    const chandra_std_item *items;
    int count;
} chandra_std_menu;

#define CHANDRA_STD_COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static const chandra_std_menu chandra_std_menus[] = {
    { "app",    NULL,     1, chandra_std_app_items,    CHANDRA_STD_COUNT(chandra_std_app_items) },
    { "file",   "File",   0, chandra_std_file_items,   CHANDRA_STD_COUNT(chandra_std_file_items) },
    { "edit",   "Edit",   0, chandra_std_edit_items,   CHANDRA_STD_COUNT(chandra_std_edit_items) },
    { "view",   "View",   0, chandra_std_view_items,   CHANDRA_STD_COUNT(chandra_std_view_items) },
    { "window", "Window", 0, chandra_std_window_items, CHANDRA_STD_COUNT(chandra_std_window_items) },
    { "help",   "Help",   0, chandra_std_help_items,   CHANDRA_STD_COUNT(chandra_std_help_items) },
};

/* Whether the hash has key set to something true */
static int
chandra_app_menu_flag(pTHX_ HV *hv, const char *key)
{
    SV *sv = chandra_menu_get(aTHX_ hv, key);
    return (sv && SvTRUE(sv)) ? 1 : 0;
}

/* The app, while it exists: a reference to its hash, else NULL */
static SV *
chandra_app_menu_app(pTHX_ HV *menu)
{
    SV *app = chandra_menu_get(aTHX_ menu, "app");
    return chandra_menu_is_hash(app) ? app : NULL;
}

/* Whether the app debugs or has its developer tools: the View menu then has
 * Toggle Developer Tools */
static int
chandra_app_menu_debugs(pTHX_ SV *app)
{
    PerlChandra *pc;
    if (!app) return 0;
    if (chandra_menu_get(aTHX_ (HV *)SvRV(app), "_devtools")) return 1;
    pc = CHANDRA_PC_FROM_APP(app);
    return (pc && pc->wv.debug) ? 1 : 0;
}

/* A standard menu as an item to normalise (a new hash), or NULL for the
 * application menu outside macOS. opts (may be NULL): label, name, items (more
 * items at the end), and a role's name: a code reference is its handler, a
 * false value leaves the item out, anything else keeps it (and asks for
 * toggledevtools, or about in Help outside macOS). */
static HV *
chandra_app_menu_standard(pTHX_ const chandra_std_menu *spec, HV *opts, SV *app, int mac)
{
    HV *out, *item;
    AV *list;
    SV *sv;
    int i, last_sep = 1;

    if (spec->mac_only && !mac) return NULL;
    out = newHV();
    list = newAV();

    for (i = 0; i < spec->count; i++) {
        const chandra_std_item *s = &spec->items[i];
        SV **optp;
        int want;
        if (s->where == CHANDRA_STD_MAC && !mac) continue;
        if ((s->where == CHANDRA_STD_OTHER || s->where == CHANDRA_STD_ASKED_OTHER) && mac) continue;
        if (!s->role) {
            /* no separator first, or two together */
            if (!last_sep) {
                item = newHV();
                (void)hv_stores(item, "separator", newSViv(1));
                av_push(list, newRV_noinc((SV *)item));
                last_sep = 1;
            }
            continue;
        }
        optp = opts ? hv_fetch(opts, s->role, (I32)strlen(s->role), 0) : NULL;
        if (optp) {
            want = SvTRUE(*optp) ? 1 : 0;
        } else if (s->where == CHANDRA_STD_ASKED) {
            want = chandra_app_menu_debugs(aTHX_ app);
        } else {
            want = s->where != CHANDRA_STD_ASKED_OTHER;
        }
        if (!want) continue;
        item = newHV();
        (void)hv_stores(item, "role", newSVpv(s->role, 0));
        (void)hv_stores(item, "name", newSVpv(s->role, 0));
        if (optp && chandra_menu_is_code(*optp))
            (void)hv_stores(item, "handler", newSVsv(*optp));
        av_push(list, newRV_noinc((SV *)item));
        last_sep = 0;
    }
    /* nor one last */
    if (last_sep && av_len(list) >= 0) SvREFCNT_dec(av_pop(list));

    sv = opts ? chandra_menu_get(aTHX_ opts, "items") : NULL;
    if (chandra_menu_is_array(sv)) {
        AV *more = (AV *)SvRV(sv);
        SSize_t k, n = av_len(more) + 1;
        for (k = 0; k < n; k++) {
            SV **svp = av_fetch(more, k, 0);
            av_push(list, svp ? newSVsv(*svp) : newSV(0));
        }
    }

    sv = opts ? chandra_menu_get(aTHX_ opts, "label") : NULL;
    if (sv) {
        (void)hv_stores(out, "label", newSVsv(sv));
    } else if (spec->label) {
        (void)hv_stores(out, "label", newSVpv(spec->label, 0));
    } else {
        /* the application menu: macOS shows the app's name there anyway */
        PerlChandra *pc = app ? CHANDRA_PC_FROM_APP(app) : NULL;
        SV *title = app ? chandra_menu_get(aTHX_ (HV *)SvRV(app), "title") : NULL;
        if (pc) (void)hv_stores(out, "label", newSVpv(pc->wv.title, 0));
        else if (title) (void)hv_stores(out, "label", newSVsv(title));   /* a window's */
        else (void)hv_stores(out, "label", newSVpvs("Application"));
    }
    sv = opts ? chandra_menu_get(aTHX_ opts, "name") : NULL;
    (void)hv_stores(out, "name", sv ? newSVsv(sv) : newSVpv(spec->which, 0));
    (void)hv_stores(out, "submenu", newRV_noinc((SV *)list));
    return out;
}

/* The standard menu called which, NULL for none */
static const chandra_std_menu *
chandra_app_menu_std_find(const char *which)
{
    int i;
    for (i = 0; i < CHANDRA_STD_COUNT(chandra_std_menus); i++)
        if (strcmp(chandra_std_menus[i].which, which) == 0) return &chandra_std_menus[i];
    return NULL;
}

/* The standard menu an item stands for with its role ("editMenu", any case),
 * NULL for an item that is not one */
static const chandra_std_menu *
chandra_app_menu_std_role(pTHX_ SV *item_sv)
{
    SV *role;
    STRLEN len;
    const char *r;
    char which[16];
    size_t i;
    if (!chandra_menu_is_hash(item_sv)) return NULL;
    role = chandra_menu_get(aTHX_ (HV *)SvRV(item_sv), "role");
    if (!role) return NULL;
    r = SvPV(role, len);
    if (len < 5 || len - 4 >= sizeof(which)) return NULL;
    for (i = 0; i < len; i++) {
        char c = r[i];
        if (c >= 'A' && c <= 'Z') c = (char)(c + 32);
        if (i >= len - 4) {
            if (c != "menu"[i - (len - 4)]) return NULL;
        } else {
            which[i] = c;
        }
    }
    which[len - 4] = '\0';
    return chandra_app_menu_std_find(which);
}

/* A list of items as given, with each { role => 'editMenu', ... } item made
 * the standard menu (its other keys are the options); the application menu
 * outside macOS is left out. Anything but a list is given back as it is, for
 * the model to warn about. A new mortal reference. */
static SV *
chandra_app_menu_expand(pTHX_ SV *items_sv, SV *app)
{
    AV *src, *out;
    SSize_t i, n;
    if (!chandra_menu_is_array(items_sv)) return items_sv;
    src = (AV *)SvRV(items_sv);
    out = newAV();
    n = av_len(src) + 1;
    for (i = 0; i < n; i++) {
        SV **svp = av_fetch(src, i, 0);
        SV *item = svp ? *svp : &PL_sv_undef;
        const chandra_std_menu *spec = chandra_app_menu_std_role(aTHX_ item);
        if (spec) {
            HV *std = chandra_app_menu_standard(aTHX_ spec, (HV *)SvRV(item), app,
                                                CHANDRA_APP_MENU_MAC);
            if (std) av_push(out, newRV_noinc((SV *)std));
        } else {
            av_push(out, newSVsv(item));
        }
    }
    return sv_2mortal(newRV_noinc((SV *)out));
}

/* ---- the native bar follows the menu ---------------------------------------------- */

/* The Chandra::Window the menu is for, while it exists, else NULL */
static SV *
chandra_app_menu_win(pTHX_ HV *menu)
{
    SV *win = chandra_menu_get(aTHX_ menu, "window");
    return chandra_menu_is_hash(win) ? win : NULL;
}

/* What the menu is for: its window, else its app; NULL when that is gone */
static SV *
chandra_app_menu_target(pTHX_ HV *menu)
{
    SV *win = chandra_app_menu_win(aTHX_ menu);
    return win ? win : chandra_app_menu_app(aTHX_ menu);
}

/* A child window's menu bar state, in its Chandra::Window, made on first use
 * (with make, for a window that has its wid); NULL for none */
static chandra_menubar_state *
chandra_window_menubar(pTHX_ SV *win, int make)
{
    HV *whv = (HV *)SvRV(win);
    SV *sv = chandra_menu_get(aTHX_ whv, "_menubar");
    chandra_menubar_state *s;
    if (sv) return INT2PTR(chandra_menubar_state *, SvIV(sv));
    if (!make) return NULL;
    Newxz(s, 1, chandra_menubar_state);
    s->wid = (int)SvIV(*hv_fetchs(whv, "wid", 0));
    (void)hv_stores(whv, "_menubar", newSViv(PTR2IV(s)));
    return s;
}

/* A child window's menu bar goes with it (close, DESTROY): the bar, the trees,
 * the callback and the change that waits */
static void
chandra_window_menubar_free(pTHX_ HV *whv)
{
    SV *sv = chandra_menu_get(aTHX_ whv, "_menubar");
    chandra_menubar_state *s;
    if (!sv) return;
    s = INT2PTR(chandra_menubar_state *, SvIV(sv));
    chandra_menubar_teardown(aTHX_ s);
    Safefree(s);
    CHANDRA_MENU_DELETE(whv, "_menubar");
}

/* A Chandra::Window's native window, NULL without one (or once it is gone) */
static struct webview_menubar_host *
chandra_window_host(pTHX_ SV *win)
{
    SV *wid = chandra_menu_get(aTHX_ (HV *)SvRV(win), "wid");
    if (!wid) return NULL;
    return cwin_menubar_host((int)SvIV(wid));
}

/* The menu bar state of the window the menu is for, while it can show a bar:
 * the app's main window once the app runs, or the child window while it is
 * there; else NULL */
static chandra_menubar_state *
chandra_app_menu_state(pTHX_ HV *menu)
{
    SV *win = chandra_app_menu_win(aTHX_ menu);
    SV *app;
    PerlChandra *pc;
    if (win) return chandra_window_host(aTHX_ win) ? chandra_window_menubar(aTHX_ win, 1) : NULL;
    app = chandra_app_menu_app(aTHX_ menu);
    if (!app || !chandra_app_menu_flag(aTHX_ (HV *)SvRV(app), "_started")) return NULL;
    pc = CHANDRA_PC_FROM_APP(app);
    return (pc && pc->initialized) ? &pc->menubar : NULL;
}

/* Whether the bar is this menu's. (A menu that goes takes its bar down in
 * DESTROY; only global destruction leaves the weak reference empty.) */
static int
chandra_app_menu_owns(pTHX_ chandra_menubar_state *s, SV *menu_sv)
{
    return s->owner && SvROK(s->owner) && SvRV(s->owner) == SvRV(menu_sv); /* # uncoverable condition right count:2 */
}

/* Takes this menu's bar off the window */
static void
chandra_app_menu_take_down(pTHX_ chandra_menubar_state *s, SV *menu_sv)
{
    if (!s || !chandra_app_menu_owns(aTHX_ s, menu_sv)) return;
    chandra_menubar_forget_owner(aTHX_ s);
    chandra_menubar_change(aTHX_ s, CHANDRA_MENUBAR_REMOVE, NULL, 0);
}

/* Warns for each accelerator that Chandra::Shortcut binds too: the menu takes
 * the key before the page does, so the shortcut does not run. The editing
 * roles without a handler leave their keys to the page, and are passed over. */
static void
chandra_app_menu_warn_shortcuts(pTHX_ HV *bindings, AV *items)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *accel, *role;
        AV *sub;
        if (!item) continue;
        accel = chandra_menu_get(aTHX_ item, "accel");
        role = chandra_menu_get(aTHX_ item, "role");
        if (accel && !(role && webview_menu_role_is_edit(SvPV_nolen(role))
                       && !chandra_menu_is_code(chandra_menu_get(aTHX_ item, "handler")))) {
            STRLEN len;
            const char *text = SvPV(accel, len);
            char combo[256];
            size_t clen = chandra_combo_normalize(text, len, CHANDRA_MOD_PRIMARY, combo, sizeof(combo));
            if (hv_exists(bindings, combo, (I32)clen)) {
                char what[320];
                my_snprintf(what, sizeof(what),
                    "the accelerator %s is a Chandra::Shortcut too: the menu takes the key"
                    " first, so the shortcut does not run", text);
                chandra_menu_warn(aTHX_ CHANDRA_APP_MENU_WHERE, item, what);
            }
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) chandra_app_menu_warn_shortcuts(aTHX_ bindings, sub);
    }
}

/* The checks made once per install, as the menu goes native: keys taken from
 * the page, and (for an app's menu) Chandra::Shortcut's */
static void
chandra_app_menu_check(pTHX_ SV *app, AV *items)
{
    SV *sc = app ? chandra_menu_get(aTHX_ (HV *)SvRV(app), "_shortcut") : NULL;
    chandra_menubar_warn_taken(aTHX_ items, CHANDRA_APP_MENU_WHERE);
    if (chandra_menu_is_hash(sc)) {
        SV *bindings = chandra_menu_get(aTHX_ (HV *)SvRV(sc), "bindings");
        if (chandra_menu_is_hash(bindings))
            chandra_app_menu_warn_shortcuts(aTHX_ (HV *)SvRV(bindings), items);
    }
}

static XS(xs_chandra_app_menu_dispatch_closure);

/* Makes the native bar show the menu, when it is wanted and its window can
 * show a bar. A menu without items shows no bar. The first time a menu goes
 * native after install it takes the bar (and the callback) over, and its
 * accelerators are checked. From inside a choice the native change waits for
 * the loop's next turn (chandra_menubar_change). */
static void
chandra_app_menu_sync(pTHX_ SV *menu_sv)
{
    HV *hv = (HV *)SvRV(menu_sv);
    chandra_menubar_state *s;
    AV *items;

    if (!chandra_app_menu_flag(aTHX_ hv, "_wanted")) return;
    s = chandra_app_menu_state(aTHX_ hv);
    if (!s) return;
    items = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    if (av_len(items) < 0) {
        chandra_app_menu_take_down(aTHX_ s, menu_sv);
        return;
    }
    if (!chandra_app_menu_owns(aTHX_ s, menu_sv)) {
        SV *weak = newSVsv(menu_sv);
        sv_rvweaken(weak);
        chandra_menubar_forget_owner(aTHX_ s);
        s->owner = weak;
        SvREFCNT_dec(s->callback);
        s->callback = chandra_menu_closure(aTHX_ menu_sv, xs_chandra_app_menu_dispatch_closure);
    }
    if (chandra_app_menu_flag(aTHX_ hv, "_check")) {
        (void)hv_stores(hv, "_check", newSViv(0));
        chandra_app_menu_check(aTHX_ chandra_app_menu_win(aTHX_ hv) ? NULL : chandra_app_menu_app(aTHX_ hv),
                               items);
    }
    (void)chandra_menubar_set_items(aTHX_ s, items);
}

/* install: this is the menu of its app (or its window) from now on, which
 * holds it, shown while it can show a bar; the menu it had goes */
static void
chandra_app_menu_install(pTHX_ SV *menu_sv)
{
    HV *hv = (HV *)SvRV(menu_sv);
    SV *holder = chandra_app_menu_target(aTHX_ hv);
    SV *prev;
    if (!holder) {
        warn("%s: a menu is installed in an app or a window: give new() one (app => $app or window => $window)",
             CHANDRA_APP_MENU_WHERE);
        return;
    }
    prev = chandra_menu_get(aTHX_ (HV *)SvRV(holder), "_menu");
    if (chandra_menu_is_hash(prev) && SvRV(prev) != SvRV(menu_sv)) {
        (void)hv_stores((HV *)SvRV(prev), "_wanted", newSViv(0));
        chandra_app_menu_take_down(aTHX_ chandra_app_menu_state(aTHX_ hv), prev);
    }
    (void)hv_stores((HV *)SvRV(holder), "_menu", newSVsv(menu_sv));
    (void)hv_stores(hv, "_wanted", newSViv(1));
    (void)hv_stores(hv, "_check", newSViv(1));
    chandra_app_menu_sync(aTHX_ menu_sv);
}

/* remove: the bar goes; install shows the menu again */
static void
chandra_app_menu_remove(pTHX_ SV *menu_sv)
{
    HV *hv = (HV *)SvRV(menu_sv);
    (void)hv_stores(hv, "_wanted", newSViv(0));
    chandra_app_menu_take_down(aTHX_ chandra_app_menu_state(aTHX_ hv), menu_sv);
}

/* Whether the window's bar shows the menu. (A change made from a choice
 * waits for the loop's next turn, but a choice comes from an active bar, so
 * the bar is active until then.) */
static int
chandra_app_menu_is_installed(pTHX_ SV *menu_sv)
{
    chandra_menubar_state *s = chandra_app_menu_state(aTHX_ (HV *)SvRV(menu_sv));
    return (s && chandra_app_menu_owns(aTHX_ s, menu_sv) && s->active) ? 1 : 0;
}

/* run() and init() of an app: its menu goes native */
static void
chandra_app_menu_activate(pTHX_ SV *app)
{
    SV *menu = chandra_menu_get(aTHX_ (HV *)SvRV(app), "_menu");
    if (chandra_menu_is_hash(menu)) chandra_app_menu_sync(aTHX_ menu);
}

/* ---- a choice ------------------------------------------------------------------------- */

/* Toggle Developer Tools without a handler opens the app's Chandra::DevTools.
 * Returns 1 when the item was that one. */
static int
chandra_app_menu_builtin(pTHX_ SV *menu_sv, IV id)
{
    HV *hv = (HV *)SvRV(menu_sv);
    AV *items = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    char key[32];
    int klen = my_snprintf(key, sizeof(key), "%" IVdf, id);
    HV *item = chandra_menu_find_by(aTHX_ items, "id", key, (STRLEN)klen);
    SV *role, *app;
    if (!item) return 0;
    role = chandra_menu_get(aTHX_ item, "role");
    if (!role || strNE(SvPV_nolen(role), "toggledevtools")) return 0;
    /* a handler of its own runs instead */
    if (chandra_menu_is_code(chandra_menu_get(aTHX_ item, "handler"))) return 0;
    /* a window's menu has no developer tools: on_activate, if any, runs */
    app = chandra_app_menu_app(aTHX_ hv);
    if (!app) return 0;
    if (!chandra_app_menu_flag(aTHX_ item, "disabled")) {
        dSP;
        int count;
        SV *dt;
        ENTER; SAVETMPS;
        PUSHMARK(SP);
        EXTEND(SP, 1);
        PUSHs(app);
        PUTBACK;
        count = call_method("devtools", G_SCALAR | G_EVAL);
        SPAGAIN;
        /* G_SCALAR gives one value, undef when it died */
        dt = count > 0 ? POPs : &PL_sv_undef; /* # uncoverable condition right count:1 */
        PUTBACK;
        if (!SvTRUE(ERRSV) && SvROK(dt)) {
            PUSHMARK(SP);
            EXTEND(SP, 1);
            PUSHs(dt);
            PUTBACK;
            call_method("toggle", G_DISCARD | G_EVAL);
        }
        /* SvTRUE tests its argument for NULL first, and ERRSV never is */
        if (SvTRUE(ERRSV)) /* # uncoverable condition right count:1 */
            chandra_menu_report(aTHX_ CHANDRA_APP_MENU_WHERE, "Toggle Developer Tools");
        FREETMPS; LEAVE;
    }
    return 1;
}

/* What the native bar calls with the id of a choice: the item's handler with
 * ($item, $menu), or the menu's on_activate; a state that changed is shown */
static XS(xs_chandra_app_menu_dispatch_closure)
{
    dXSARGS;
    SV *owner = chandra_menu_closure_owner(aTHX_ cv);
    IV id = (items > 0) ? SvIV(ST(0)) : 0;
    int changed;
    if (owner && !chandra_app_menu_builtin(aTHX_ owner, id)) {
        (void)chandra_menu_dispatch(aTHX_ owner, id, CHANDRA_MENU_ARGS_ITEM, NULL,
                                    &changed, CHANDRA_APP_MENU_WHERE);
        if (changed) chandra_app_menu_sync(aTHX_ owner);
    }
    XSRETURN_EMPTY;
}

/* ---- the methods' work ------------------------------------------------------------ */

/* Appends an item given as it comes (a hash, or a { role => 'editMenu' }) to
 * list, gives it its ids and shows the change */
static void
chandra_app_menu_append(pTHX_ SV *menu_sv, AV *list, SV *item_sv)
{
    HV *hv = (HV *)SvRV(menu_sv);
    AV *one = (AV *)sv_2mortal((SV *)newAV());
    SV *expanded;
    SSize_t i, n;
    av_push(one, newSVsv(item_sv));
    expanded = chandra_app_menu_expand(aTHX_ sv_2mortal(newRV_inc((SV *)one)),
                                       chandra_app_menu_target(aTHX_ hv));
    n = av_len((AV *)SvRV(expanded)) + 1;
    for (i = 0; i < n; i++) {
        /* a hash: the item given, or one made from a label or a standard menu */
        HV *item = chandra_menu_normalize_item(aTHX_ *av_fetch((AV *)SvRV(expanded), i, 0),
                                               CHANDRA_APP_MENU_WHERE);
        av_push(list, newRV_noinc((SV *)item));
    }
    chandra_menu_assign_ids(aTHX_ hv, (AV *)SvRV(*hv_fetchs(hv, "_items", 0)), CHANDRA_APP_MENU_WHERE);
    chandra_app_menu_sync(aTHX_ menu_sv);
}

/* The item a key finds (an id, a name, a label or a path of labels), with a
 * warning when there is none */
static HV *
chandra_app_menu_lookup(pTHX_ SV *menu_sv, SV *key_sv)
{
    AV *items = (AV *)SvRV(*hv_fetchs((HV *)SvRV(menu_sv), "_items", 0));
    HV *item = chandra_menu_find(aTHX_ items, key_sv);
    if (!item)
        warn("%s: no item \"%" SVf "\"", CHANDRA_APP_MENU_WHERE, SVfARG(key_sv));
    return item;
}

#endif /* CHANDRA_APP_MENU_H */
