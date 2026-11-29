/*
 * chandra_menubar.h - the native menu bar of a Chandra window
 *
 * Items of the shared model (chandra_menu.h) become a C tree that the backend
 * builds the native menu bar from (webview_menubar_host_set). A
 * chandra_menubar_state owns the tree while the bar shows it: the main
 * window's is in its PerlChandra, a child window's belongs to its
 * Chandra::Window. A chosen item reaches the state's callback with its id,
 * unless it is a role the backend does itself.
 *
 * A callback that changes the bar (a checkbox's state, a new label) runs inside
 * the native menu's own code, so the bar it was chosen from is not rebuilt
 * there: the change waits for the event loop's next turn, once however many
 * come before it.
 */

#ifndef CHANDRA_MENUBAR_H
#define CHANDRA_MENUBAR_H

#define CHANDRA_MENUBAR_NONE   0
#define CHANDRA_MENUBAR_SET    1
#define CHANDRA_MENUBAR_REMOVE 2

/* The window the bar is in: the main window once initialised, or the child
 * window while it is there; NULL otherwise */
static struct webview_menubar_host *
chandra_menubar_host(chandra_menubar_state *s)
{
    if (s->pc) return s->pc->initialized ? &s->pc->wv.priv.host : NULL;
    return cwin_menubar_host(s->wid);
}

/* ---- a chosen item, from the native side ---------------------------------------- */

/* Calls the menu bar callback with the id under G_EVAL: an error must not
 * unwind through GTK, AppKit or a window procedure */
static void
chandra_menubar_cb(void *ctx, int id)
{
    dTHX;
    chandra_menubar_state *s = (chandra_menubar_state *)ctx;
    dSP;
    SV *cb;
    if (!s->callback) return;
    ENTER; SAVETMPS;
    /* a copy: the callback may replace itself while it runs */
    cb = sv_2mortal(newSVsv(s->callback));
    s->in_callback++;
    PUSHMARK(SP);
    EXTEND(SP, 1);
    PUSHs(sv_2mortal(newSViv(id)));
    PUTBACK;
    call_sv(cb, G_DISCARD | G_EVAL);
    s->in_callback--;
    /* SvTRUE tests its argument for NULL first, and ERRSV never is */
    if (SvTRUE(ERRSV)) { /* # uncoverable condition right count:1 */
        warn("Chandra: the menu bar callback died: %" SVf, SVfARG(ERRSV));
        sv_setpvs(ERRSV, "");
    }
    FREETMPS; LEAVE;
}

/* What _xs_test_menu_activate's callback does: ctx is an int for the id */
static void
chandra_menubar_test_cb(void *ctx, int id)
{
    *(int *)ctx = id;
}

/* ---- showing a tree --------------------------------------------------------------- */

/* The native bar shows tree (count items), which the state owns from now on;
 * the tree it showed is freed once nothing points into it. Without a window
 * the tree is freed and the bar is off. */
static void
chandra_menubar_install(pTHX_ chandra_menubar_state *s, struct webview_menu_item *tree, int count)
{
    struct webview_menubar_host *h = chandra_menubar_host(s);
    struct webview_menu_item *old = s->items;
    int old_count = s->count;
    if (h && webview_menubar_host_set(h, tree, count, chandra_menubar_cb, s) == 0) {
        s->items = tree;
        s->count = count;
        s->active = 1;
    } else {
        /* the window is gone: nothing may point into either tree */
        if (h) webview_menubar_host_remove(h);
        chandra_menu_free_c(tree, count);
        s->items = NULL;
        s->count = 0;
        s->active = 0;
    }
    if (old) chandra_menu_free_c(old, old_count);
}

/* Takes the bar off the window and frees its tree */
static void
chandra_menubar_uninstall(pTHX_ chandra_menubar_state *s)
{
    struct webview_menubar_host *h = chandra_menubar_host(s);
    if (s->active && h) webview_menubar_host_remove(h);
    s->active = 0;
    if (s->items) chandra_menu_free_c(s->items, s->count);
    s->items = NULL;
    s->count = 0;
}

/* The change that waited for the event loop's next turn */
static void
chandra_menubar_deferred(void *arg)
{
    dTHX;
    chandra_menubar_state *s = (chandra_menubar_state *)arg;
    int op = s->next_op;
    s->dispatched = 0;
    s->next_op = CHANDRA_MENUBAR_NONE;
    if (op == CHANDRA_MENUBAR_SET) {
        struct webview_menu_item *tree = s->next;
        s->next = NULL;
        chandra_menubar_install(aTHX_ s, tree, s->next_count);
    } else if (op == CHANDRA_MENUBAR_REMOVE) {
        chandra_menubar_uninstall(aTHX_ s);
    }
}

/* Forgets a change that is waiting */
static void
chandra_menubar_forget_next(pTHX_ chandra_menubar_state *s)
{
    if (s->next) chandra_menu_free_c(s->next, s->next_count);
    s->next = NULL;
    s->next_count = 0;
    s->next_op = CHANDRA_MENUBAR_NONE;
}

/* A change (op, with its tree for a set) now, or from inside the callback at
 * the event loop's next turn; the last change made there wins */
static void
chandra_menubar_change(pTHX_ chandra_menubar_state *s, int op, struct webview_menu_item *tree, int count)
{
    if (s->in_callback) {
        chandra_menubar_forget_next(aTHX_ s);
        s->next = tree;
        s->next_count = count;
        s->next_op = op;
        if (!s->dispatched) {
            s->dispatched = 1;
            /* the state cancels it when it goes (chandra_menubar_teardown) */
            webview_call_later(s, chandra_menubar_deferred, s, NULL);
        }
        return;
    }
    /* a change made now supersedes one that waits */
    chandra_menubar_forget_next(aTHX_ s);
    if (op == CHANDRA_MENUBAR_SET) chandra_menubar_install(aTHX_ s, tree, count);
    else chandra_menubar_uninstall(aTHX_ s);
}

/* Gives the window's bar canonical items with their ids. Returns 0 (from
 * inside the callback: the change waits), or -1 without a window or when it
 * is gone. */
static int
chandra_menubar_set_items(pTHX_ chandra_menubar_state *s, AV *items)
{
    struct webview_menu_item *tree;
    int count;
    if (!chandra_menubar_host(s)) return -1;
    tree = chandra_menu_build_c(aTHX_ items, &count);
    chandra_menubar_change(aTHX_ s, CHANDRA_MENUBAR_SET, tree, count);
    return (s->in_callback || s->active) ? 0 : -1;
}

/* The bar is no Chandra::Menu's any more (the low-level calls, a remove) */
static void
chandra_menubar_forget_owner(pTHX_ chandra_menubar_state *s)
{
    if (s->owner) {
        SvREFCNT_dec(s->owner);
        s->owner = NULL;
    }
}

/* The window is going away: its bar, trees, callback, owner and the change
 * that waits */
static void
chandra_menubar_teardown(pTHX_ chandra_menubar_state *s)
{
    webview_call_cancel(s);
    s->dispatched = 0;
    chandra_menubar_forget_next(aTHX_ s);
    chandra_menubar_uninstall(aTHX_ s);
    if (s->callback) {
        SvREFCNT_dec(s->callback);
        s->callback = NULL;
    }
    chandra_menubar_forget_owner(aTHX_ s);
}

/* ---- accelerators that take a key from the page ---------------------------------- */

/* Warns for each item without a role whose accelerator is one the web view
 * edits text with: the menu takes the key first, so copy, paste, select all or
 * undo stop working in the page's text fields. A role item (copy with the
 * platform's Copy) and a role item with a handler (a deliberate override) are
 * not warned about. */
static void
chandra_menubar_warn_taken(pTHX_ AV *items, const char *where)
{
    SSize_t i, n = av_len(items) + 1;
    for (i = 0; i < n; i++) {
        HV *item = chandra_menu_item_at(aTHX_ items, i);
        SV *accel;
        AV *sub;
        if (!item) continue;
        accel = chandra_menu_get(aTHX_ item, "accel");
        if (accel && !chandra_menu_get(aTHX_ item, "role")) {
            chandra_combo c;
            STRLEN len;
            const char *text = SvPV(accel, len);
            if (chandra_accel_parse(text, len, CHANDRA_MOD_PRIMARY, &c) == CHANDRA_ACCEL_OK
                && c.key[1] == '\0'
                && ((c.mods == CHANDRA_MOD_PRIMARY && strchr("acvxz", c.key[0]))
                    || (c.mods == (CHANDRA_MOD_PRIMARY | CHANDRA_MOD_SHIFT) && c.key[0] == 'z'))) {
                char what[200];
                my_snprintf(what, sizeof(what),
                    "the accelerator %s takes the key from the page, where it edits text", text);
                chandra_menu_warn(aTHX_ where, item, what);
            }
        }
        sub = chandra_menu_submenu_of(aTHX_ item);
        if (sub) chandra_menubar_warn_taken(aTHX_ sub, where);
    }
}

#endif /* CHANDRA_MENUBAR_H */
