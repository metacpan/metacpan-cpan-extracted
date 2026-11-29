MODULE = Chandra    PACKAGE = Chandra

 # ============================================================
 # The low-level menu bar on a Chandra window: menu items of the
 # shared model (include/chandra/chandra_menubar.h), and a code
 # reference called with the id of a chosen item
 # ============================================================

 # ---- _menubar_set(\@items, $callback) - the items in canonical form, with
 # their ids, or undef without a window. Without a code reference the callback
 # given before is kept.

SV *
_menubar_set(self, items_sv, callback = NULL)
    PerlChandra *self
    SV *items_sv
    SV *callback
CODE:
{
    AV *items = chandra_menu_normalize_items(aTHX_ items_sv, "Chandra");
    HV *owner = (HV *)sv_2mortal((SV *)newHV());
    /* the bar is not a Chandra::Menu's from now on, nor are its choices */
    if (self->menubar.owner) {
        SvREFCNT_dec(self->menubar.callback);
        self->menubar.callback = NULL;
    }
    chandra_menubar_forget_owner(aTHX_ &self->menubar);
    chandra_menu_assign_ids(aTHX_ owner, items, "Chandra");
    chandra_menubar_warn_taken(aTHX_ items, "Chandra");
    if (chandra_menu_is_code(callback)) {
        SvREFCNT_dec(self->menubar.callback);
        self->menubar.callback = newSVsv(callback);
    }
    if (chandra_menubar_set_items(aTHX_ &self->menubar, items) == 0) {
        RETVAL = newRV_noinc((SV *)items);
    } else {
        SvREFCNT_dec((SV *)items);
        RETVAL = &PL_sv_undef;
    }
}
OUTPUT:
    RETVAL

void
_menubar_remove(self)
    PerlChandra *self
CODE:
    chandra_menubar_forget_owner(aTHX_ &self->menubar);
    chandra_menubar_change(aTHX_ &self->menubar, CHANDRA_MENUBAR_REMOVE, NULL, 0);

int
_menubar_active(self)
    PerlChandra *self
CODE:
    RETVAL = self->menubar.active;
OUTPUT:
    RETVAL

 # ============================================================
 # Test doors
 # ============================================================

 # ---- what choosing an item does, as a click or its accelerator: 0 nothing,
 # 1 the callback, 2 a role the backend did itself

int
_xs_test_menubar_activate(self, id)
    PerlChandra *self
    int id
CODE:
    RETVAL = webview_menubar_activate(&self->wv, id);
OUTPUT:
    RETVAL

 # ---- the same decision for items without a window: [ what, the id the
 # callback got (0 for none) ]. Nothing native is done.

SV *
_xs_test_menu_activate(items_sv, id)
    SV *items_sv
    int id
CODE:
{
    AV *items = (AV *)sv_2mortal((SV *)chandra_menu_normalize_items(aTHX_ items_sv, "Chandra"));
    HV *owner = (HV *)sv_2mortal((SV *)newHV());
    struct webview_menu_item *tree;
    int count, got = 0, what;
    AV *out = newAV();
    chandra_menu_assign_ids(aTHX_ owner, items, "Chandra");
    tree = chandra_menu_build_c(aTHX_ items, &count);
    what = webview_menu_activate(NULL, tree, count, id, chandra_menubar_test_cb, &got, 0);
    chandra_menu_free_c(tree, count);
    av_push(out, newSViv(what));
    av_push(out, newSViv(got));
    RETVAL = newRV_noinc((SV *)out);
}
OUTPUT:
    RETVAL

 # ---- whether this platform's backend does a role itself

int
_xs_test_menu_role_native(role)
    const char *role
CODE:
    RETVAL = webview_menu_role_native(role);
OUTPUT:
    RETVAL

 # ---- the C tree the native bar shows, and the change that waits (undef for none)

SV *
_xs_test_menubar_tree(self, next = 0)
    PerlChandra *self
    int next
CODE:
{
    struct webview_menu_item *tree = next ? self->menubar.next : self->menubar.items;
    int count = next ? self->menubar.next_count : self->menubar.count;
    RETVAL = tree ? newRV_noinc((SV *)chandra_menu_c_dump(aTHX_ tree, count)) : &PL_sv_undef;
}
OUTPUT:
    RETVAL

int
_xs_test_menubar_pending(self)
    PerlChandra *self
CODE:
    RETVAL = self->menubar.next_op;
OUTPUT:
    RETVAL

 # ---- the warning about keys taken from the page, for a list as it is given
 # (_menubar_set gives it canonical items)

void
_xs_test_menubar_warn_taken(items_sv)
    SV *items_sv
CODE:
    if (chandra_menu_is_array(items_sv))
        chandra_menubar_warn_taken(aTHX_ (AV *)SvRV(items_sv), "Chandra");

 # ---- calls the callback as the native side does for a choice

void
_xs_test_menubar_cb(self, id)
    PerlChandra *self
    int id
CODE:
    chandra_menubar_cb(&self->menubar, id);

#ifdef WEBVIEW_GTK

 # ---- the GtkMenuBar as GTK has it (undef without one), and the heights of
 # the window's parts

SV *
_xs_test_menubar_native(self)
    PerlChandra *self
CODE:
{
    if (self->wv.priv.host.menubar_widget) {
        AV *list = newAV();
        webview_menu_gtk_visit(self->wv.priv.host.menubar_widget, chandra_menu_gtk_collect, list);
        RETVAL = newRV_noinc((SV *)list);
    } else {
        RETVAL = &PL_sv_undef;
    }
}
OUTPUT:
    RETVAL

SV *
_xs_test_menubar_geometry(self)
    PerlChandra *self
CODE:
{
    HV *hv = newHV();
    int width = 0, height = 0;
    if (self->wv.priv.host.vbox) {
        GtkAllocation a;
        gtk_window_get_size(GTK_WINDOW(self->wv.priv.window), &width, &height);
        gtk_widget_get_allocation(self->wv.priv.scroller, &a);
        (void)hv_stores(hv, "page", newSViv(a.height));
        (void)hv_stores(hv, "page_width", newSViv(a.width));
    }
    (void)hv_stores(hv, "window", newSViv(height));
    (void)hv_stores(hv, "window_width", newSViv(width));
    (void)hv_stores(hv, "menubar", newSViv(webview_gtk_menubar_height(&self->wv.priv.host)));
    RETVAL = newRV_noinc((SV *)hv);
}
OUTPUT:
    RETVAL

#endif
