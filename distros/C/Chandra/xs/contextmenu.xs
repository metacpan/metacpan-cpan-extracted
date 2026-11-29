MODULE = Chandra    PACKAGE = Chandra::ContextMenu

PROTOTYPES: DISABLE

 # Chandra::ContextMenu on the shared menu model: include/chandra/chandra_menu.h
 # and include/chandra/chandra_contextmenu.h. The menu is drawn by the page (HTML).

SV *
new(class, ...)
    const char *class
CODE:
{
    HV *hv = newHV();
    HV *handlers = newHV();
    SV *given = NULL;
    I32 i;

    for (i = 1; i + 1 < items; i += 2) {
        const char *key = SvPV_nolen(ST(i));
        SV *val = ST(i + 1);
        if (strEQ(key, "app") || strEQ(key, "mode"))
            (void)hv_store(hv, key, (I32)strlen(key), newSVsv(val), 0);
        else if (strEQ(key, "items"))
            given = val;
    }
    if (!hv_exists(hv, "mode", 4)) (void)hv_stores(hv, "mode", newSVpvs("html"));
    /* _actions is the name the handlers had before 0.32: the same hash */
    (void)hv_stores(hv, "_handlers", newRV_noinc((SV *)handlers));
    (void)hv_stores(hv, "_actions", newRV_inc((SV *)handlers));
    (void)hv_stores(hv, "_next_id", newSViv(1));
    (void)hv_stores(hv, "_attachments", newRV_noinc((SV *)newHV()));
    (void)hv_stores(hv, "_enabled", newSViv(1));
    (void)hv_stores(hv, "_injected", newSViv(0));
    (void)hv_stores(hv, "_dispatch_bound", newSViv(0));
    (void)hv_stores(hv, "_global", newSViv(0));
    /* items that are not a list are no items */
    chandra_cm_set_items(aTHX_ hv, chandra_menu_is_array(given) ? given
                                   : sv_2mortal(newRV_noinc((SV *)newAV())));

    RETVAL = sv_bless(newRV_noinc((SV *)hv), gv_stashpv(class, GV_ADD));
}
OUTPUT:
    RETVAL

 # ---- attach(selector, [dynamic_cb]) ----

SV *
attach(self, selector, ...)
    SV *self
    SV *selector
CODE:
{
    HV *att = (HV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_attachments", 0));
    STRLEN len;
    const char *sel;

    if (!SvOK(selector))
        croak("attach() requires a CSS selector string");
    sel = SvPV(selector, len);
    /* a dynamic callback, or 1 for the menu's own items */
    (void)hv_store(att, sel, (I32)len,
        (items > 2 && chandra_menu_is_code(ST(2))) ? newSVsv(ST(2)) : newSViv(1), 0);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
detach(self, selector)
    SV *self
    SV *selector
CODE:
{
    HV *att = (HV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_attachments", 0));
    STRLEN len;
    const char *sel = SvPV(selector, len);
    (void)hv_delete(att, sel, (I32)len, G_DISCARD);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
attach_global(self, ...)
    SV *self
CODE:
{
    HV *hv = (HV *)SvRV(self);
    (void)hv_stores(hv, "_global", newSViv(1));
    if (items > 1 && chandra_menu_is_code(ST(1)))
        (void)hv_stores(hv, "_global_dynamic", newSVsv(ST(1)));
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
detach_global(self)
    SV *self
CODE:
{
    HV *hv = (HV *)SvRV(self);
    (void)hv_stores(hv, "_global", newSViv(0));
    (void)hv_delete(hv, "_global_dynamic", 15, G_DISCARD);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- show_at(x, y): the menu's items, shown there ----

SV *
show_at(self, x, y)
    SV *self
    NV x
    NV y
CODE:
{
    HV *hv = (HV *)SvRV(self);
    (void)hv_stores(hv, "_show_x", newSVnv(x));
    (void)hv_stores(hv, "_show_y", newSVnv(y));
    chandra_cm_show(aTHX_ hv, x, y, (AV *)SvRV(*hv_fetchs(hv, "_items", 0)));
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- set_item($key, key => value, ...): by label, name, id or path ----

SV *
set_item(self, key_sv, ...)
    SV *self
    SV *key_sv
CODE:
{
    HV *hv = (HV *)SvRV(self);
    HV *item;
    if (!SvOK(key_sv))
        croak("set_item() requires a label");
    item = chandra_menu_find(aTHX_ (AV *)SvRV(*hv_fetchs(hv, "_items", 0)), key_sv);
    if (item)
        chandra_menu_replace_item(aTHX_ hv, item,
            chandra_menu_merge_update(aTHX_ item, &ST(2), (int)(items - 2), CHANDRA_CM), CHANDRA_CM);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
add_item(self, item)
    SV *self
    SV *item
CODE:
{
    HV *hv = (HV *)SvRV(self);
    AV *list = (AV *)SvRV(*hv_fetchs(hv, "_items", 0));
    if (!chandra_menu_is_hash(item))
        croak("add_item() requires a hashref");
    av_push(list, newRV_noinc((SV *)chandra_menu_normalize_item(aTHX_ item, CHANDRA_CM)));
    chandra_menu_assign_ids(aTHX_ hv, list, CHANDRA_CM);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

SV *
remove_item(self, key_sv)
    SV *self
    SV *key_sv
CODE:
{
    HV *hv = (HV *)SvRV(self);
    HV *item = chandra_menu_find(aTHX_ (AV *)SvRV(*hv_fetchs(hv, "_items", 0)), key_sv);
    if (item) chandra_menu_remove_item(aTHX_ hv, item);
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL

 # ---- items() - the menu's items ----

SV *
get_items(self)
    SV *self
ALIAS:
    items = 1
CODE:
    PERL_UNUSED_VAR(ix);
    RETVAL = SvREFCNT_inc(*hv_fetchs((HV *)SvRV(self), "_items", 0));
OUTPUT:
    RETVAL

void
attachments(self)
    SV *self
PPCODE:
{
    HV *att = (HV *)SvRV(*hv_fetchs((HV *)SvRV(self), "_attachments", 0));
    HE *entry;
    hv_iterinit(att);
    while ((entry = hv_iternext(att)) != NULL)
        XPUSHs(sv_2mortal(newSVsv(hv_iterkeysv(entry))));
}

SV *
enable(self)
    SV *self
ALIAS:
    disable = 1
CODE:
    (void)hv_stores((HV *)SvRV(self), "_enabled", newSViv(ix ? 0 : 1));
    RETVAL = SvREFCNT_inc(self);
OUTPUT:
    RETVAL

int
is_enabled(self)
    SV *self
CODE:
{
    SV *en = chandra_menu_get(aTHX_ (HV *)SvRV(self), "_enabled");
    RETVAL = (en && SvTRUE(en)) ? 1 : 0;
}
OUTPUT:
    RETVAL

 # ---- js_code() - the script that draws the menu in the page ----

SV *
js_code(self)
    SV *self
CODE:
{
    HV *hv = (HV *)SvRV(self);
    HV *att = (HV *)SvRV(*hv_fetchs(hv, "_attachments", 0));
    AV *sels = (AV *)sv_2mortal((SV *)newAV());
    SV *global = chandra_menu_get(aTHX_ hv, "_global");
    SV *part;
    HE *entry;
    SV *js = newSVpvs(
        "(function(){\n"
        "if(window.__chandraCtxMenu)return;\n"
        "window.__chandraCtxMenu=1;\n"
        "var sels=");

    /* the selectors and the items as JSON: escaped, whatever they hold */
    hv_iterinit(att);
    while ((entry = hv_iternext(att)) != NULL)
        av_push(sels, newSVsv(hv_iterkeysv(entry)));
    part = chandra_menu_encode(aTHX_ sv_2mortal(newRV_inc((SV *)sels)), 1);
    sv_catsv(js, part);
    SvREFCNT_dec(part);
    sv_catpvs(js, ";\nvar items=");
    part = chandra_menu_to_js(aTHX_ (AV *)SvRV(*hv_fetchs(hv, "_items", 0)));
    sv_catsv(js, part);
    SvREFCNT_dec(part);
    sv_catpvf(js, ";\nvar isGlobal=%d;\n", (global && SvTRUE(global)) ? 1 : 0);

    /* CSS for menu */
    sv_catpvs(js,
        "var style=document.createElement('style');\n"
        "style.textContent='"
        ".chandra-ctx-menu{"
            "position:fixed;z-index:999999;min-width:160px;"
            "background:#fff;border:1px solid #ccc;border-radius:6px;"
            "box-shadow:0 4px 16px rgba(0,0,0,.18);padding:4px 0;"
            "font:13px/1.4 -apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif;"
            "color:#222;user-select:none;opacity:0;transform:scale(.96);"
            "transition:opacity .12s,transform .12s;"
        "}"
        ".chandra-ctx-menu.show{opacity:1;transform:scale(1);}"
        ".chandra-ctx-item{"
            "padding:6px 32px 6px 28px;cursor:pointer;white-space:nowrap;"
            "display:flex;align-items:center;position:relative;"
        "}"
        ".chandra-ctx-item:hover{background:#e8f0fe;}"
        ".chandra-ctx-item.disabled{color:#999;pointer-events:none;}"
        ".chandra-ctx-sep{height:1px;background:#e0e0e0;margin:4px 8px;}"
        ".chandra-ctx-icon{width:20px;margin-right:6px;text-align:center;}"
        ".chandra-ctx-sc{margin-left:auto;padding-left:24px;color:#888;font-size:12px;}"
        ".chandra-ctx-check{position:absolute;left:8px;}"
        ".chandra-ctx-sub-arrow{margin-left:auto;padding-left:16px;color:#888;}"
        ".chandra-ctx-sub{position:fixed;}"
        "@media(prefers-color-scheme:dark){"
            ".chandra-ctx-menu{background:#2d2d2d;border-color:#555;color:#e0e0e0;}"
            ".chandra-ctx-item:hover{background:#404040;}"
            ".chandra-ctx-sep{background:#555;}"
            ".chandra-ctx-sc,.chandra-ctx-sub-arrow{color:#888;}"
            ".chandra-ctx-item.disabled{color:#666;}"
        "}"
        "';\n"
        "document.head.appendChild(style);\n"
    );

    /* Menu rendering and event handling: the items are canonical menu items */
    sv_catpvs(js,
        "var openMenus=[];\n"

        "function closeAll(){"
            "openMenus.forEach(function(m){m.remove()});"
            "openMenus=[];"
        "}\n"

        "function buildMenu(items,x,y,depth){"
            "var m=document.createElement('div');"
            "m.className='chandra-ctx-menu';"

            "items.forEach(function(it){"
                "if(it.type==='separator'){"
                    "var s=document.createElement('div');"
                    "s.className='chandra-ctx-sep';"
                    "m.appendChild(s);return;"
                "}"
                "var row=document.createElement('div');"
                "row.className='chandra-ctx-item'+(it.disabled?' disabled':'');"

                /* Check mark: a checkbox's tick, a radio item's dot */
                "if(it.type==='checkbox'||it.type==='radio'){"
                    "var ck=document.createElement('span');"
                    "ck.className='chandra-ctx-check';"
                    "ck.textContent=it.checked?(it.type==='radio'?'\\u25cf':'\\u2713'):'';"
                    "row.appendChild(ck);"
                "}"

                /* Icon */
                "if(it.icon){"
                    "var ic=document.createElement('span');"
                    "ic.className='chandra-ctx-icon';"
                    "ic.textContent=it.icon;"
                    "row.appendChild(ic);"
                "}"

                /* Label */
                "var lb=document.createElement('span');"
                "lb.textContent=it.label||'';"
                "row.appendChild(lb);"

                /* Shortcut hint: as given, or the accelerator as this platform shows it */
                "var hint=it.shortcut||it.accel_display;"
                "if(hint){"
                    "var sh=document.createElement('span');"
                    "sh.className='chandra-ctx-sc';"
                    "sh.textContent=hint;"
                    "row.appendChild(sh);"
                "}"

                /* Submenu arrow + hover */
                "if(it.type==='submenu'){"
                    "var ar=document.createElement('span');"
                    "ar.className='chandra-ctx-sub-arrow';"
                    "ar.textContent='\\u25b6';"
                    "row.appendChild(ar);"
                    "var subTimer=null,subMenu=null;"
                    "row.addEventListener('mouseenter',function(){"
                        "clearTimeout(subTimer);"
                        "if(!subMenu){"
                            "subTimer=setTimeout(function(){"
                                "var r=row.getBoundingClientRect();"
                                "subMenu=buildMenu(it.submenu||[],r.right,r.top,(depth||0)+1);"
                                "subMenu.addEventListener('mouseleave',function(ev){"
                                    "if(ev.relatedTarget&&row.contains(ev.relatedTarget))return;"
                                    "subMenu.remove();"
                                    "var idx=openMenus.indexOf(subMenu);"
                                    "if(idx>=0)openMenus.splice(idx,1);"
                                    "subMenu=null;"
                                "});"
                            "},150);"
                        "}"
                    "});"
                    "row.addEventListener('mouseleave',function(ev){"
                        "if(ev.relatedTarget&&subMenu&&subMenu.contains(ev.relatedTarget))return;"
                        "clearTimeout(subTimer);"
                        "if(subMenu){subMenu.remove();"
                        "var idx=openMenus.indexOf(subMenu);"
                        "if(idx>=0)openMenus.splice(idx,1);"
                        "subMenu=null;}"
                    "});"
                "}"

                /* Click: the item's id; the state of a checkable one is the server's */
                "else if(it.id!=null&&!it.disabled){"
                    "row.addEventListener('click',function(e){"
                        "e.stopPropagation();"
                        "closeAll();"
                        "window.chandra.invoke('__chandraContextMenuBridge',"
                            "[JSON.stringify({type:'action',id:it.id})]);"
                    "});"
                "}"

                "m.appendChild(row);"
            "});\n"

            "m.style.left=x+'px';m.style.top=y+'px';"
            "document.body.appendChild(m);"
            "openMenus.push(m);"

            /* Reposition if off-screen */
            "var br=m.getBoundingClientRect();"
            "if(br.right>window.innerWidth)m.style.left=(x-br.width)+'px';"
            "if(br.bottom>window.innerHeight)m.style.top=(y-br.height)+'px';"

            "requestAnimationFrame(function(){m.classList.add('show');});"
            "return m;"
        "}\n"

        /* Dismiss on click outside or Escape */
        "document.addEventListener('click',function(){closeAll();});\n"
        "document.addEventListener('keydown',function(e){"
            "if(e.key==='Escape')closeAll();"
        "});\n"

        /* Context menu handler */
        "document.addEventListener('contextmenu',function(e){"
            "var t=e.target;"

            /* Check selectors */
            "var matched=false;"
            "for(var i=0;i<sels.length;i++){"
                "if(t.matches(sels[i])||t.closest(sels[i])){"
                    "matched=true;break;"
                "}"
            "}"
            "if(!matched&&!isGlobal)return;\n"

            "e.preventDefault();"
            "closeAll();"

            /* The server answers with the items to show. The target is the
               element the selector matched, not the one inside it that was
               clicked: a list item's id, not its <b>'s */
            "var el=matched?t.closest(sels[i]):t;"
            "var tdata={id:el.id||'',class:el.className||'',tag:el.tagName||''"
                ",sel:matched?sels[i]:''};\n"
            "var payload=JSON.stringify({type:'contextmenu'"
                ",x:e.clientX,y:e.clientY,target:tdata});\n"
            "window.chandra.invoke('__chandraContextMenuBridge',[payload]);\n"
        "});\n"

        /* The server shows a menu: its items, or the ones the page was given */
        "window.__chandraCtxShow=function(x,y,showItems){"
            "closeAll();"
            "buildMenu(showItems||items,x,y,0);"
        "};\n"

    "})();\n"
    );

    RETVAL = js;
}
OUTPUT:
    RETVAL

 # ---- _dispatch(json_sv) - what the page sends ----

void
_dispatch(self, json_sv)
    SV *self
    SV *json_sv
CODE:
{
    HV *hv = (HV *)SvRV(self);
    SV *enabled = chandra_menu_get(aTHX_ hv, "_enabled");
    SV *event_sv;
    HV *event;
    SV *type_sv;
    const char *type;

    if (!enabled || !SvTRUE(enabled)) return;

    /* Decode JSON: G_SCALAR gives one value back, undef when it died */
    {
        dSP;
        ENTER; SAVETMPS;
        PUSHMARK(SP);
        XPUSHs(json_sv);
        PUTBACK;
        call_pv("Cpanel::JSON::XS::decode_json", G_SCALAR | G_EVAL);
        SPAGAIN;
        event_sv = newSVsv(POPs);
        PUTBACK;
        FREETMPS; LEAVE;
        sv_2mortal(event_sv);   /* after FREETMPS, which would free it at once */
    }
    if (!chandra_menu_is_hash(event_sv)) return;
    event = (HV *)SvRV(event_sv);
    type_sv = chandra_menu_get(aTHX_ event, "type");
    if (!type_sv) return;
    type = SvPV_nolen(type_sv);

    if (strEQ(type, "action")) {
        chandra_cm_action(aTHX_ self, event);
    }
    else if (strEQ(type, "contextmenu")) {
        SV *x_sv = chandra_menu_get(aTHX_ event, "x");
        SV *y_sv = chandra_menu_get(aTHX_ event, "y");
        SV *target = chandra_menu_get(aTHX_ event, "target");
        NV x = x_sv ? SvNV(x_sv) : 0;
        NV y = y_sv ? SvNV(y_sv) : 0;
        SV *dynamic_cb = NULL;

        /* a dynamic callback: the target's selector's, else the global one */
        if (chandra_menu_is_hash(target)) {
            SV *sel = chandra_menu_get(aTHX_ (HV *)SvRV(target), "sel");
            if (sel) {
                HV *att = (HV *)SvRV(*hv_fetchs(hv, "_attachments", 0));
                STRLEN len;
                const char *s = SvPV(sel, len);
                SV **cb = hv_fetch(att, s, (I32)len, 0);
                if (cb && chandra_menu_is_code(*cb)) dynamic_cb = *cb;
            }
        }
        if (!dynamic_cb) {
            SV *global = chandra_menu_get(aTHX_ hv, "_global_dynamic");
            if (chandra_menu_is_code(global)) dynamic_cb = global;
        }

        if (dynamic_cb) {
            SV *dyn_items;
            dSP;
            ENTER; SAVETMPS;
            PUSHMARK(SP);
            EXTEND(SP, 1);
            if (target) PUSHs(target);
            PUTBACK;
            call_sv(dynamic_cb, G_SCALAR | G_EVAL);
            SPAGAIN;
            dyn_items = newSVsv(POPs);
            PUTBACK;
            FREETMPS; LEAVE;
            sv_2mortal(dyn_items);
            /* SvTRUE tests its argument for NULL first, and ERRSV never is */
            if (SvTRUE(ERRSV)) { /* # uncoverable condition right count:1 */
                warn("ContextMenu dynamic callback error: %" SVf, SVfARG(ERRSV));
                sv_setpvs(ERRSV, "");
                return;
            }
            if (chandra_menu_is_array(dyn_items))
                chandra_cm_show(aTHX_ hv, x, y, chandra_cm_set_popup(aTHX_ hv, dyn_items));
        } else {
            chandra_cm_show(aTHX_ hv, x, y, (AV *)SvRV(*hv_fetchs(hv, "_items", 0)));
        }
    }
}

 # ---- inject() - bind dispatch + inject JS ----

SV *
inject(self)
    SV *self
CODE:
{
    HV *hv = (HV *)SvRV(self);
    SV *injected = chandra_menu_get(aTHX_ hv, "_injected");
    if (!injected || !SvTRUE(injected)) {
        SV *app = chandra_menu_get(aTHX_ hv, "app");
        SV *bound = chandra_menu_get(aTHX_ hv, "_dispatch_bound");
        (void)hv_stores(hv, "_injected", newSViv(1));

        /* Bind __chandraContextMenuBridge to a trampoline holding the menu weakly */
        if (app && !(bound && SvTRUE(bound))) {
            SV *cm_self_ref = newSVsv(self);
            CV *wrapper_cv;
            dSP;
            sv_rvweaken(cm_self_ref);
            wrapper_cv = newXS(NULL, XS_Chandra__ContextMenu__dispatch_trampoline, __FILE__);
            CvXSUBANY(wrapper_cv).any_ptr = (void *)cm_self_ref;
            ENTER; SAVETMPS;
            PUSHMARK(SP);
            XPUSHs(app);
            XPUSHs(sv_2mortal(newSVpvs("__chandraContextMenuBridge")));
            XPUSHs(sv_2mortal(newRV_noinc((SV *)wrapper_cv)));
            PUTBACK;
            call_method("bind", G_DISCARD);
            FREETMPS; LEAVE;
            (void)hv_stores(hv, "_dispatch_bound", newSViv(1));
        }

        /* $self->js_code, through the method (a subclass may have its own) */
        {
            SV *js;
            dSP;
            ENTER; SAVETMPS;
            PUSHMARK(SP);
            XPUSHs(self);
            PUTBACK;
            call_method("js_code", G_SCALAR);
            SPAGAIN;
            js = newSVsv(POPs);
            PUTBACK;
            FREETMPS; LEAVE;
            chandra_cm_eval(aTHX_ hv, sv_2mortal(js));
        }
    }
    RETVAL = SvREFCNT_inc(self);
}
OUTPUT:
    RETVAL
