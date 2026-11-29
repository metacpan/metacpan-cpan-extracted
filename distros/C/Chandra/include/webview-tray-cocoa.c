/*
 * webview-tray-cocoa.c - macOS system tray (NSStatusBar) backend
 *
 * Uses the Objective-C runtime via objc_msgSend, matching the pattern
 * established in webview-cocoa.c. The menu is built by
 * webview_menu_cocoa_build (webview-cocoa-menu.c); its items send
 * trayMenuAction: to the tray's delegate with their id as the tag.
 */

/* NSStatusBar constants */
#define NSVariableStatusItemLength (-1.0)
#define NSSquareStatusItemLength   (-2.0)

/* Private data for the cocoa tray */
struct webview_tray_cocoa {
  id status_item;    /* NSStatusItem, retained */
  id menu;           /* NSMenu, retained */
  id delegate_class; /* Registered ObjC class for click handling */
  id delegate;       /* Instance, retained */
};

/* The delegate's trayMenuAction: - the tray is an associated object of the
 * delegate, the item's id the sender's tag */
static void tray_menu_item_action(id self, SEL cmd, id sender) {
  struct webview_tray *t;
  long item_id;
  (void)cmd;
  t = (struct webview_tray *)objc_getAssociatedObject(self, "webview_tray");
  item_id = ((long(*)(id, SEL))objc_msgSend)(sender, sel_registerName("tag"));
  if (t && t->menu_cb) {
    t->menu_cb(t->w, (int)item_id);
  }
}

static id tray_cocoa_build_menu(struct webview_tray *t) {
  struct webview_tray_cocoa *priv = (struct webview_tray_cocoa *)t->_priv;
  return webview_menu_cocoa_build("", t->items, t->item_count, priv->delegate,
                                  sel_registerName("trayMenuAction:"));
}

static void tray_cocoa_set_icon(struct webview_tray_cocoa *priv, const char *path) {
  id icon = ((id(*)(id, SEL, id))objc_msgSend)(
      ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSImage"),
                                     sel_registerName("alloc")),
      sel_registerName("initWithContentsOfFile:"), get_nsstring(path));
  if (icon) {
    id button;
    CGSize sz = {18, 18};
    /* Template image adapts to dark/light menu bar; menu bar size 18x18 */
    ((void(*)(id, SEL, BOOL))objc_msgSend)(icon, sel_registerName("setTemplate:"), YES);
    ((void(*)(id, SEL, CGSize))objc_msgSend)(icon, sel_registerName("setSize:"), sz);
    button = ((id(*)(id, SEL))objc_msgSend)(priv->status_item, sel_registerName("button"));
    if (button) {
      ((void(*)(id, SEL, id))objc_msgSend)(button, sel_registerName("setImage:"), icon);
    }
    /* the button holds it now */
    ((void(*)(id, SEL))objc_msgSend)(icon, sel_registerName("release"));
  }
}

static void tray_cocoa_set_tooltip(struct webview_tray_cocoa *priv, const char *tooltip) {
  id button = ((id(*)(id, SEL))objc_msgSend)(priv->status_item, sel_registerName("button"));
  if (button) {
    ((void(*)(id, SEL, id))objc_msgSend)(button, sel_registerName("setToolTip:"),
                                         get_nsstring(tooltip));
  }
}

WEBVIEW_API int webview_tray_create(struct webview_tray *t) {
  struct webview_tray_cocoa *priv = (struct webview_tray_cocoa *)calloc(1, sizeof(*priv));
  id status_bar;
  if (!priv) return -1;
  t->_priv = priv;

  /* The delegate class handles menu actions. The runtime refuses to allocate
   * a class whose name is registered already, so a tray created after an
   * earlier one was destroyed reuses the class. */
  priv->delegate_class = (Class)objc_getClass("ChandraTrayDelegate");
  if (!priv->delegate_class) {
    priv->delegate_class = objc_allocateClassPair(
        (Class)objc_getClass("NSObject"), "ChandraTrayDelegate", 0);
    if (priv->delegate_class) {
      class_addMethod(priv->delegate_class, sel_registerName("trayMenuAction:"),
                      (IMP)tray_menu_item_action, "v@:@");
      objc_registerClassPair(priv->delegate_class);
    }
  }
  priv->delegate = ((id(*)(id, SEL))objc_msgSend)(
      ((id(*)(id, SEL))objc_msgSend)(priv->delegate_class, sel_registerName("alloc")),
      sel_registerName("init"));

  /* Store tray pointer as associated object on delegate */
  objc_setAssociatedObject(priv->delegate, "webview_tray",
                           (id)(uintptr_t)t, OBJC_ASSOCIATION_ASSIGN);

  /* Get system status bar and create status item */
  status_bar = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSStatusBar"), sel_registerName("systemStatusBar"));
  priv->status_item = ((id(*)(id, SEL, double))objc_msgSend)(status_bar,
      sel_registerName("statusItemWithLength:"), NSVariableStatusItemLength);
  /* Retain it so it doesn't get released */
  ((void(*)(id, SEL))objc_msgSend)(priv->status_item, sel_registerName("retain"));

  if (t->tooltip) {
    tray_cocoa_set_tooltip(priv, t->tooltip);
  }

  if (t->icon_path && strlen(t->icon_path) > 0) {
    tray_cocoa_set_icon(priv, t->icon_path);
  } else {
    /* No icon - use tooltip text as title */
    id button = ((id(*)(id, SEL))objc_msgSend)(priv->status_item, sel_registerName("button"));
    if (button) {
      ((void(*)(id, SEL, id))objc_msgSend)(button, sel_registerName("setTitle:"),
          get_nsstring(t->tooltip && t->tooltip[0] ? t->tooltip : "App"));
    }
  }

  /* Build and attach menu */
  priv->menu = tray_cocoa_build_menu(t);
  ((void(*)(id, SEL, id))objc_msgSend)(priv->status_item, sel_registerName("setMenu:"), priv->menu);

  return 0;
}

WEBVIEW_API void webview_tray_update(struct webview_tray *t) {
  struct webview_tray_cocoa *priv;
  id old;
  if (!t || !t->_priv) return;
  priv = (struct webview_tray_cocoa *)t->_priv;

  if (t->tooltip) {
    tray_cocoa_set_tooltip(priv, t->tooltip);
  }
  if (t->icon_path && strlen(t->icon_path) > 0) {
    tray_cocoa_set_icon(priv, t->icon_path);
  }

  /* Rebuild the menu; the status item lets go of the old one */
  old = priv->menu;
  priv->menu = tray_cocoa_build_menu(t);
  ((void(*)(id, SEL, id))objc_msgSend)(priv->status_item, sel_registerName("setMenu:"), priv->menu);
  ((void(*)(id, SEL))objc_msgSend)(old, sel_registerName("release"));
}

WEBVIEW_API void webview_tray_destroy(struct webview_tray *t) {
  struct webview_tray_cocoa *priv;
  id status_bar;
  if (!t || !t->_priv) return;
  priv = (struct webview_tray_cocoa *)t->_priv;

  /* Remove status item from status bar */
  status_bar = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSStatusBar"), sel_registerName("systemStatusBar"));
  ((void(*)(id, SEL, id))objc_msgSend)(status_bar,
      sel_registerName("removeStatusItem:"), priv->status_item);
  ((void(*)(id, SEL, id))objc_msgSend)(priv->status_item, sel_registerName("setMenu:"), (id)NULL);
  ((void(*)(id, SEL))objc_msgSend)(priv->status_item, sel_registerName("release"));
  ((void(*)(id, SEL))objc_msgSend)(priv->menu, sel_registerName("release"));
  /* the delegate no longer answers for this tray */
  objc_setAssociatedObject(priv->delegate, "webview_tray", (id)NULL, OBJC_ASSOCIATION_ASSIGN);
  ((void(*)(id, SEL))objc_msgSend)(priv->delegate, sel_registerName("release"));

  free(priv);
  t->_priv = NULL;
}
