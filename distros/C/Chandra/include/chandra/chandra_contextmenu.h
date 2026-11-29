#ifndef CHANDRA_CONTEXTMENU_H
#define CHANDRA_CONTEXTMENU_H

/*
 * chandra_contextmenu.h - Chandra::ContextMenu on the shared menu model
 * (chandra_menu.h)
 *
 * The menu's items are canonical menu items in _items, their handlers in
 * _handlers (_actions is the same hash, its name before 0.32). A dynamic menu
 * (a callback attached to a selector, or globally) gives its items per
 * right-click: they live in _popup, an owner of their own that the next
 * right-click replaces, with ids from the menu's counter so they never meet a
 * static item's. The page is given the items as JSON, each time it shows the
 * menu, and sends back {type:'action', id}; the click goes through
 * chandra_menu_dispatch, a checkable item's handler getting its new state.
 */

#define CHANDRA_CM "Chandra::ContextMenu"

/* Replaces the menu's items with the canonical form of items_sv (a list; else
 * no items), their handlers filed afresh */
static void
chandra_cm_set_items(pTHX_ HV *cm, SV *items_sv)
{
    AV *items = chandra_menu_normalize_items(aTHX_ items_sv, CHANDRA_CM);
    SV *handlers = chandra_menu_get(aTHX_ cm, "_handlers");
    (void)hv_stores(cm, "_items", newRV_noinc((SV *)items));
    if (chandra_menu_is_hash(handlers)) hv_clear((HV *)SvRV(handlers));
    chandra_menu_assign_ids(aTHX_ cm, items, CHANDRA_CM);
}

/* Evaluates JavaScript in the menu's app, when it has one */
static void
chandra_cm_eval(pTHX_ HV *cm, SV *js)
{
    SV *app = chandra_menu_get(aTHX_ cm, "app");
    if (app) {
        dSP;
        ENTER; SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(app);
        XPUSHs(js);
        PUTBACK;
        call_method("eval", G_DISCARD);
        FREETMPS; LEAVE;
    }
}

/* Shows items at x, y in the page */
static void
chandra_cm_show(pTHX_ HV *cm, NV x, NV y, AV *items)
{
    SV *json = chandra_menu_to_js(aTHX_ items);
    SV *js = sv_2mortal(newSVpvf("window.__chandraCtxShow(%" NVgf ",%" NVgf ",%" SVf ");",
                                 x, y, SVfARG(json)));
    SvREFCNT_dec(json);
    chandra_cm_eval(aTHX_ cm, js);
}

/* The items a dynamic callback gave become the popup's, replacing the last
 * ones; returns them */
static AV *
chandra_cm_set_popup(pTHX_ HV *cm, SV *items_sv)
{
    HV *popup = newHV();
    AV *items = chandra_menu_normalize_items(aTHX_ items_sv, CHANDRA_CM);
    SV **next = hv_fetchs(cm, "_next_id", 1);
    (void)hv_stores(popup, "_items", newRV_noinc((SV *)items));
    (void)hv_stores(popup, "_next_id", newSVsv(*next));
    chandra_menu_assign_ids(aTHX_ popup, items, CHANDRA_CM);
    /* the menu's counter moves on past them */
    sv_setsv(*next, *hv_fetchs(popup, "_next_id", 0));
    (void)hv_stores(cm, "_popup", newRV_noinc((SV *)popup));
    return items;
}

/* Whether an owner's menu has an item with that id */
static int
chandra_cm_has(pTHX_ SV *owner_sv, SV *id)
{
    SV *items = chandra_menu_get(aTHX_ (HV *)SvRV(owner_sv), "_items");
    STRLEN len;
    const char *key = SvPV(id, len);
    return chandra_menu_is_array(items)
        && chandra_menu_find_by(aTHX_ (AV *)SvRV(items), "id", key, len) != NULL;
}

/* {type:'action', id, chk}: the click, on the static menu or the popup that has
 * the id. chk, when the page sends it, is the state a checkable item takes. */
static void
chandra_cm_action(pTHX_ SV *self, HV *event)
{
    HV *cm = (HV *)SvRV(self);
    SV *id = chandra_menu_get(aTHX_ event, "id");
    SV *chk = chandra_menu_get(aTHX_ event, "chk");
    SV *owner = NULL;
    int changed;

    if (!id) return;
    if (chandra_cm_has(aTHX_ self, id)) {
        owner = self;
    } else {
        SV *popup = chandra_menu_get(aTHX_ cm, "_popup");
        if (chandra_menu_is_hash(popup) && chandra_cm_has(aTHX_ popup, id)) owner = popup;
    }
    if (owner)
        (void)chandra_menu_dispatch(aTHX_ owner, SvIV(id), CHANDRA_MENU_ARGS_CHECKED, chk,
                                    &changed, CHANDRA_CM);
}

#endif /* CHANDRA_CONTEXTMENU_H */
