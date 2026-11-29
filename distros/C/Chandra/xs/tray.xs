MODULE = Chandra    PACKAGE = Chandra

 # ============================================================
 # The low-level tray on a Chandra window: a menu given as JSON
 # and a code reference called with the id of a click
 # ============================================================

int
_tray_create(self, icon_path, tooltip, menu_json, callback)
    PerlChandra *self
    const char *icon_path
    const char *tooltip
    const char *menu_json
    SV *callback
CODE:
    /* a tray this window shows already is taken down, not left behind */
    if (self->tray_active) {
        webview_tray_destroy(&self->tray);
        self->tray_active = 0;
    }
    self->tray.w = &self->wv;
    chandra_tray_set_text(aTHX_ &self->tray, icon_path, tooltip);
    chandra_tray_install_items(aTHX_ self, chandra_tray_items_from_json(aTHX_ menu_json), 0);
    if (chandra_menu_is_code(callback)) {
        SvREFCNT_dec(self->tray_callback);
        self->tray_callback = newSVsv(callback);
        self->tray.menu_cb = tray_menu_cb;
    } else {
        /* without a callback a click does nothing; one given before is kept */
        self->tray.menu_cb = NULL;
    }
    RETVAL = webview_tray_create(&self->tray);
    self->tray_active = (RETVAL == 0);
OUTPUT:
    RETVAL

void
_tray_update(self, icon_path, tooltip, menu_json)
    PerlChandra *self
    const char *icon_path
    const char *tooltip
    const char *menu_json
CODE:
    if (!self->tray_active) return;
    chandra_tray_set_text(aTHX_ &self->tray, icon_path, tooltip);
    chandra_tray_install_items(aTHX_ self, chandra_tray_items_from_json(aTHX_ menu_json), 1);

void
_tray_destroy(self)
    PerlChandra *self
CODE:
    chandra_tray_teardown(aTHX_ self);

int
_tray_active(self)
    PerlChandra *self
CODE:
    RETVAL = self->tray_active;
OUTPUT:
    RETVAL

 # ============================================================
 # Chandra::Tray - its items are menu items of the shared model
 # (include/chandra/chandra_menu.h, include/chandra/chandra_tray.h)
 # ============================================================

MODULE = Chandra    PACKAGE = Chandra::Tray

PROTOTYPES: DISABLE

SV *
new(class, ...)
    const char *class
CODE:
{
    HV *hv = newHV();
    I32 i;

    (void)hv_stores(hv, "app", newSV(0));
    (void)hv_stores(hv, "icon", newSVpvs(""));
    (void)hv_stores(hv, "tooltip", newSVpvs(""));
    for (i = 1; i + 1 < items; i += 2) {
        const char *key = SvPV_nolen(ST(i));
        if (strEQ(key, "app") || strEQ(key, "icon") || strEQ(key, "tooltip"))
            (void)hv_store(hv, key, (I32)strlen(key), newSVsv(ST(i + 1)), 0);
    }
    (void)hv_stores(hv, "_items", newRV_noinc((SV *)newAV()));
    (void)hv_stores(hv, "_next_id", newSViv(1));
    (void)hv_stores(hv, "_handlers", newRV_noinc((SV *)newHV()));
    (void)hv_stores(hv, "_on_click", newSV(0));
    (void)hv_stores(hv, "_active", newSViv(0));
    (void)hv_stores(hv, "_pending", newSViv(0));

    RETVAL = sv_bless(newRV_noinc((SV *)hv), gv_stashpv(class, GV_ADD));
}
OUTPUT:
    RETVAL

 # ---- add_item($label, $handler) or add_item(\%item) ----

SV *
add_item(self, label_sv, ...)
    SV *self
    SV *label_sv
CODE:
{
    SV *item = label_sv;
    if (!chandra_menu_is_hash(label_sv)) {
        HV *src = newHV();
        (void)hv_stores(src, "label", newSVsv(label_sv));
        if (items > 2) (void)hv_stores(src, "handler", newSVsv(ST(2)));
        item = sv_2mortal(newRV_noinc((SV *)src));
    }
    chandra_tray_add(aTHX_ self, item);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
add_separator(self)
    SV *self
CODE:
{
    HV *src = newHV();
    (void)hv_stores(src, "separator", newSViv(1));
    chandra_tray_add(aTHX_ self, sv_2mortal(newRV_noinc((SV *)src)));
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- add_submenu($label, \@items): a submenu that is not a list is ignored ----

SV *
add_submenu(self, label_sv, sub_items_sv)
    SV *self
    SV *label_sv
    SV *sub_items_sv
CODE:
{
    if (chandra_menu_is_array(sub_items_sv)) {
        HV *src = newHV();
        (void)hv_stores(src, "label", newSVsv(label_sv));
        (void)hv_stores(src, "submenu", newSVsv(sub_items_sv));
        chandra_tray_add(aTHX_ self, sv_2mortal(newRV_noinc((SV *)src)));
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
set_icon(self, ...)
    SV *self
ALIAS:
    set_tooltip = 1
CODE:
{
    HV *hv = (HV *)SvRV(self);
    SV *val = (items > 1 && SvOK(ST(1))) ? newSVsv(ST(1)) : newSVpvs("");
    if (ix) (void)hv_stores(hv, "tooltip", val);
    else    (void)hv_stores(hv, "icon", val);
    chandra_tray_sync(aTHX_ self);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- update_item($id_or_name_or_label, key => value, ...) ----

SV *
update_item(self, key_sv, ...)
    SV *self
    SV *key_sv
CODE:
{
    HV *hv = (HV *)SvRV(self);
    AV *list = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    HV *item = chandra_menu_find(aTHX_ list, key_sv);
    if (item) {
        HV *src = chandra_menu_merge_update(aTHX_ item, &ST(2), (int)(items - 2), "Chandra::Tray");
        chandra_tray_replace_item(aTHX_ self, item, src);
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
on_click(self, handler)
    SV *self
    SV *handler
CODE:
    (void)hv_stores((HV *)SvRV(self), "_on_click", newSVsv(handler));
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

 # ---- items() - a copy of the list, without its holes ----

SV *
items(self)
    SV *self
CODE:
{
    AV *src = (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0));
    AV *copy = newAV();
    SSize_t i, n = av_len(src) + 1;
    for (i = 0; i < n; i++) {
        SV **elem = av_fetch(src, i, 0);
        if (elem) av_push(copy, newSVsv(*elem));
    }
    RETVAL = newRV_noinc((SV *)copy);
}
OUTPUT:
    RETVAL

int
item_count(self)
    SV *self
CODE:
    RETVAL = (int)(av_len((AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0))) + 1);
OUTPUT:
    RETVAL

int
is_active(self)
    SV *self
CODE:
{
    SV *active = chandra_menu_get(aTHX_ (HV *)SvRV(self), "_active");
    RETVAL = (active && SvIV(active)) ? 1 : 0;
}
OUTPUT:
    RETVAL

 # ---- show() - the tray appears once the app runs ----

SV *
show(self)
    SV *self
CODE:
    chandra_tray_show(aTHX_ self);
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

SV *
remove(self)
    SV *self
CODE:
    chandra_tray_remove(aTHX_ self);
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

 # ---- _sync() - the native tray follows a change ----

void
_sync(self)
    SV *self
CODE:
    chandra_tray_sync(aTHX_ self);

 # ---- _menu_json() - the items as JSON ----

SV *
_menu_json(self)
    SV *self
CODE:
    RETVAL = chandra_menu_to_json(aTHX_ (AV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_items", 0)));
OUTPUT:
    RETVAL

 # ---- _make_dispatch_callback() - what a click calls, with an item id or -1 ----

SV *
_make_dispatch_callback(self)
    SV *self
CODE:
    RETVAL = chandra_menu_closure(aTHX_ self, xs_chandra_tray_dispatch_closure);
OUTPUT:
    RETVAL

 # ---- DESTROY() - a tray that goes away while shown takes its icon with it ----

void
DESTROY(self)
    SV *self
CODE:
    /* in global destruction the window may be gone first */
    if (!PL_dirty) chandra_tray_remove(aTHX_ self);
