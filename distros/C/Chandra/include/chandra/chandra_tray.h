/*
 * chandra_tray.h - Chandra::Tray on the shared menu model (chandra_menu.h)
 *
 * The tray's items are canonical menu items: show and _sync build the C tree
 * the native tray is made from directly from them, and a click reaches
 * chandra_menu_dispatch through a code reference that holds the tray weakly.
 *
 * The C tree, icon path and tooltip live in the PerlChandra's struct
 * webview_tray and are freed with chandra_tray_teardown (remove, _tray_destroy,
 * DESTROY) or when replaced.
 */

#ifndef CHANDRA_TRAY_H
#define CHANDRA_TRAY_H

/* ---- what the native tray is given ----------------------------------------- */

static void
chandra_tray_free_tree(struct webview_tray *t)
{
    if (t->items) chandra_menu_free_c(t->items, t->item_count);
    t->items = NULL;
    t->item_count = 0;
}

static void
chandra_tray_free_text(struct webview_tray *t)
{
    Safefree(t->icon_path);
    Safefree(t->tooltip);
    t->icon_path = NULL;
    t->tooltip = NULL;
}

static void
chandra_tray_set_text(pTHX_ struct webview_tray *t, const char *icon, const char *tooltip)
{
    chandra_tray_free_text(t);
    t->icon_path = savepv(icon);
    t->tooltip = savepv(tooltip);
}

/* Gives the tray the C tree of items. With update the native menu is rebuilt
 * from it; the tree it had is freed after that, once nothing points into it. */
static void
chandra_tray_install_items(pTHX_ PerlChandra *pc, AV *items, int update)
{
    struct webview_menu_item *old = pc->tray.items;
    int old_count = pc->tray.item_count;
    pc->tray.items = chandra_menu_build_c(aTHX_ items, &pc->tray.item_count);
    if (update) webview_tray_update(&pc->tray);
    if (old) chandra_menu_free_c(old, old_count);
}

/* Takes the tray down and frees all it had */
static void
chandra_tray_teardown(pTHX_ PerlChandra *pc)
{
    if (pc->tray_active) {
        webview_tray_destroy(&pc->tray);
        pc->tray_active = 0;
    }
    chandra_tray_free_tree(&pc->tray);
    chandra_tray_free_text(&pc->tray);
    if (pc->tray_callback) {
        SvREFCNT_dec(pc->tray_callback);
        pc->tray_callback = NULL;
    }
}

/* The items of a menu given as JSON to the low-level _tray_create and
 * _tray_update: a list of items as Chandra::Tray takes them, with the ids they
 * give. Anything but a JSON list is an empty menu. A new mortal list. */
static AV *
chandra_tray_items_from_json(pTHX_ const char *json)
{
    SV *decoded;
    AV *items;
    dSP;

    load_module(PERL_LOADMOD_NOIMPORT, newSVpvs("Cpanel::JSON::XS"), NULL);
    ENTER; SAVETMPS;
    PUSHMARK(SP);
    XPUSHs(sv_2mortal(newSVpv(json, 0)));
    PUTBACK;
    /* G_SCALAR: one value back, undef when it died */
    call_pv("Cpanel::JSON::XS::decode_json", G_SCALAR | G_EVAL);
    SPAGAIN;
    decoded = newSVsv(POPs);
    PUTBACK;
    FREETMPS; LEAVE;

    if (chandra_menu_is_array(decoded)) {
        items = chandra_menu_normalize_items(aTHX_ decoded, "Chandra");
    } else {
        warn("Chandra: a tray menu is a JSON list of items; this one is empty");
        items = newAV();
    }
    SvREFCNT_dec(decoded);
    return (AV *)sv_2mortal((SV *)items);
}

/* ---- keeping the native tray up to date --------------------------------------- */

static void chandra_tray_sync(pTHX_ SV *tray_sv);

/* A waiting sync that never ran: its weak reference to the tray goes */
static void
chandra_tray_sync_forget(void *arg)
{
    dTHX;
    SvREFCNT_dec((SV *)arg);
}

/* A sync that waited for the event loop's next turn; arg is the tray, weakly */
static void
chandra_tray_sync_deferred(struct webview *w, void *arg)
{
    dTHX;
    PerlChandra *pc = (PerlChandra *)((char *)w - offsetof(PerlChandra, wv));
    SV *tray = (SV *)arg;
    pc->tray_sync_pending = 0;
    if (SvROK(tray)) chandra_tray_sync(aTHX_ tray);
    SvREFCNT_dec(tray);
}

/* Brings the native tray up to date with a Chandra::Tray that is shown. From
 * inside a click on an initialised window it waits for the event loop's next
 * turn, once however many changes come before it: rebuilding the menu there
 * would free the native item that is calling. */
static void
chandra_tray_sync(pTHX_ SV *tray_sv)
{
    HV *hv = (HV *)SvRV(tray_sv);
    SV *active = chandra_menu_get(aTHX_ hv, "_active");
    SV *app = chandra_menu_get(aTHX_ hv, "app");
    SV *icon, *tooltip;
    PerlChandra *pc;

    if (!active || !SvIV(active) || !app) return;
    pc = CHANDRA_PC_FROM_APP(app);
    if (!pc || !pc->tray_active) return;

    if (pc->tray_in_callback && pc->initialized) {
        if (!pc->tray_sync_pending) {
            SV *weak = newSVsv(tray_sv);
            sv_rvweaken(weak);
            pc->tray_sync_pending = 1;
            webview_dispatch_with_free(&pc->wv, chandra_tray_sync_deferred, weak,
                                       chandra_tray_sync_forget);
        }
        return;
    }

    icon = chandra_menu_get(aTHX_ hv, "icon");
    tooltip = chandra_menu_get(aTHX_ hv, "tooltip");
    chandra_tray_set_text(aTHX_ &pc->tray, icon ? SvPV_nolen(icon) : "",
                          tooltip ? SvPV_nolen(tooltip) : "");
    chandra_tray_install_items(aTHX_ pc, (AV *)SvRV(*hv_fetchs(hv, "_items", 0)), 1);
}

/* ---- a click -------------------------------------------------------------------- */

/* The code a shown tray is called through: with an item id it dispatches that
 * item, with -1 (the icon itself) it runs on_click. Whatever changed state is
 * shown by a sync. */
static XS(xs_chandra_tray_dispatch_closure)
{
    dXSARGS;
    SV *owner = chandra_menu_closure_owner(aTHX_ cv);
    IV id = (items > 0) ? SvIV(ST(0)) : 0;

    if (owner && id == -1) {
        SV *click = chandra_menu_get(aTHX_ (HV *)SvRV(owner), "_on_click");
        if (chandra_menu_is_code(click)) {
            SV *args[1];
            args[0] = sv_2mortal(newSVsv(owner));
            chandra_menu_call(aTHX_ click, args, 1, "Chandra::Tray", "the icon");
        }
    } else if (owner) {
        int changed;
        (void)chandra_menu_dispatch(aTHX_ owner, id, CHANDRA_MENU_ARGS_ITEM, NULL,
                                    &changed, "Chandra::Tray");
        if (changed) chandra_tray_sync(aTHX_ owner);
    }
    XSRETURN_EMPTY;
}

/* ---- the Chandra::Tray methods' work ------------------------------------------- */

/* Adds an item (a hash reference in any form chandra_menu_normalize_item takes) */
static void
chandra_tray_add(pTHX_ SV *tray_sv, SV *item_rv)
{
    HV *hv = (HV *)SvRV(tray_sv);
    AV *list = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    av_push(list, newRV_noinc((SV *)chandra_menu_normalize_item(aTHX_ item_rv, "Chandra::Tray")));
    chandra_menu_assign_ids(aTHX_ hv, list, "Chandra::Tray");
    chandra_tray_sync(aTHX_ tray_sv);
}

/* update_item: the item takes its changes (chandra_menu_merge_update's src) */
static void
chandra_tray_replace_item(pTHX_ SV *tray_sv, HV *item, HV *src)
{
    chandra_menu_replace_item(aTHX_ (HV *)SvRV(tray_sv), item, src, "Chandra::Tray");
    chandra_tray_sync(aTHX_ tray_sv);
}

/* show: before the app runs, the tray waits (_pending) for run() to show it */
static void
chandra_tray_show(pTHX_ SV *tray_sv)
{
    HV *hv = (HV *)SvRV(tray_sv);
    SV *active = chandra_menu_get(aTHX_ hv, "_active");
    SV *app = chandra_menu_get(aTHX_ hv, "app");
    SV *started, *icon, *tooltip;
    PerlChandra *pc;

    if ((active && SvIV(active)) || !app || !SvROK(app)) return;
    started = chandra_menu_get(aTHX_ (HV *)SvRV(app), "_started");
    if (!started || !SvTRUE(started)) {
        (void)hv_stores(hv, "_pending", newSViv(1));
        return;
    }
    (void)hv_stores(hv, "_pending", newSViv(0));
    pc = CHANDRA_PC_FROM_APP(app);
    if (!pc) return;

    /* a low-level tray on the window goes first */
    chandra_tray_teardown(aTHX_ pc);
    icon = chandra_menu_get(aTHX_ hv, "icon");
    tooltip = chandra_menu_get(aTHX_ hv, "tooltip");
    pc->tray.w = &pc->wv;
    chandra_tray_set_text(aTHX_ &pc->tray, icon ? SvPV_nolen(icon) : "",
                          tooltip ? SvPV_nolen(tooltip) : "");
    chandra_tray_install_items(aTHX_ pc, (AV *)SvRV(*hv_fetchs(hv, "_items", 0)), 0);
    pc->tray_callback = chandra_menu_closure(aTHX_ tray_sv, xs_chandra_tray_dispatch_closure);
    pc->tray.menu_cb = tray_menu_cb;
    pc->tray_active = (webview_tray_create(&pc->tray) == 0);
    (void)hv_stores(hv, "_active", newSViv(pc->tray_active));
}

/* remove: the tray leaves the window, and what it had is freed */
static void
chandra_tray_remove(pTHX_ SV *tray_sv)
{
    HV *hv = (HV *)SvRV(tray_sv);
    SV *active = chandra_menu_get(aTHX_ hv, "_active");
    SV *app;
    PerlChandra *pc;

    if (!active || !SvIV(active)) return;
    (void)hv_stores(hv, "_active", newSViv(0));
    app = chandra_menu_get(aTHX_ hv, "app");
    pc = app ? CHANDRA_PC_FROM_APP(app) : NULL;
    if (pc) chandra_tray_teardown(aTHX_ pc);
}

#endif /* CHANDRA_TRAY_H */
