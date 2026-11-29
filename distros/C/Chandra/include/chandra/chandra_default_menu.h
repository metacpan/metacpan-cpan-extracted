/*
 * chandra_default_menu.h - Perl views of the default macOS menu bar
 *
 * Used by the test doors in xs/core.xs: the specification in
 * webview-default-menu.h on every platform, and on macOS the menu AppKit
 * actually has, read back from NSApp.
 */

#ifndef CHANDRA_DEFAULT_MENU_H
#define CHANDRA_DEFAULT_MENU_H

/* A modifier mask as a list of names, in a fixed order */
static AV *
chandra_default_menu_mods(pTHX_ unsigned long mods)
{
    AV *av = newAV();
    if (mods & WEBVIEW_MOD_COMMAND) av_push(av, newSVpvs("command"));
    if (mods & WEBVIEW_MOD_OPTION)  av_push(av, newSVpvs("option"));
    if (mods & WEBVIEW_MOD_CONTROL) av_push(av, newSVpvs("control"));
    if (mods & WEBVIEW_MOD_SHIFT)   av_push(av, newSVpvs("shift"));
    return av;
}

/* One item as a hash: { separator => 1 } or { title, action, key, mods }.
 * The strings are never NULL for an item that is not a separator: the table
 * has them all, and AppKit gives "" rather than nil. */
static SV *
chandra_default_menu_item_sv(pTHX_ const char *title, const char *action,
                             const char *key, unsigned long mods, int separator)
{
    HV *hv = newHV();
    if (separator) {
        (void)hv_stores(hv, "separator", newSViv(1));
    } else {
        (void)hv_stores(hv, "title", newSVpv(title, 0));
        (void)hv_stores(hv, "action", newSVpv(action, 0));
        (void)hv_stores(hv, "key", newSVpv(key, 0));
        (void)hv_stores(hv, "mods",
            newRV_noinc((SV *)chandra_default_menu_mods(aTHX_ mods)));
    }
    return newRV_noinc((SV *)hv);
}

/* The specification: [ { title, role, items => [...] }, ... ] */
static SV *
chandra_default_menu_spec(pTHX)
{
    static const char *roles[] = { "app", "edit", "window" };
    AV *menus = newAV();
    int m, i;
    for (m = 0; m < WEBVIEW_DEFAULT_MENUS_COUNT; m++) {
        const struct webview_default_menu *spec = &webview_default_menus[m];
        HV *menu = newHV();
        AV *items = newAV();
        for (i = 0; i < spec->count; i++) {
            const struct webview_default_menu_item *it = &spec->items[i];
            av_push(items, chandra_default_menu_item_sv(aTHX_ it->title,
                it->action, it->key, it->mods, it->title == NULL));
        }
        (void)hv_stores(menu, "title",
            spec->title ? newSVpv(spec->title, 0) : newSV(0));
        (void)hv_stores(menu, "role", newSVpv(roles[spec->role], 0));
        (void)hv_stores(menu, "items", newRV_noinc((SV *)items));
        av_push(menus, newRV_noinc((SV *)menu));
    }
    return newRV_noinc((SV *)menus);
}

#ifdef WEBVIEW_COCOA

/* Collects what webview_cocoa_menu_visit() reports into the same shape */
typedef struct {
    AV *menus;
    AV *items;   /* the items of the last menu seen */
} chandra_default_menu_collect;

static void
chandra_default_menu_collect_cb(void *ctx_v, int depth, const char *title,
                                const char *action, const char *key,
                                unsigned long mods, int separator)
{
    dTHX;
    chandra_default_menu_collect *ctx = (chandra_default_menu_collect *)ctx_v;
    if (depth == 0) {
        HV *menu = newHV();
        ctx->items = newAV();
        (void)hv_stores(menu, "title", newSVpv(title, 0));
        (void)hv_stores(menu, "items", newRV_noinc((SV *)ctx->items));
        av_push(ctx->menus, newRV_noinc((SV *)menu));
        return;
    }
    /* a menu's items always follow its title (depth 0) */
    av_push(ctx->items, chandra_default_menu_item_sv(aTHX_ title, action,
        key, mods, separator));
}

#endif /* WEBVIEW_COCOA */

#endif /* CHANDRA_DEFAULT_MENU_H */
