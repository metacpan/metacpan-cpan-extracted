/*
 * webview-cocoa-menu.c - the default menu bar and the quit path on macOS
 *
 * Included by webview-cocoa.c after get_nsstring(). The menus come from the
 * table in webview-default-menu.h: the application menu, Edit and Window.
 *
 * The default menu is installed only when NSApp has no main menu, or has this
 * one already: a menu from a nib or one installed by the application is left
 * alone.
 *
 * Quit, from the menu, Cmd+Q or the Dock, reaches NSApp's terminate:, which asks
 * the application delegate first. ChandraAppDelegate answers "cancel" and ends
 * the main webview's event loop instead, the same way the window's close button
 * does, so Chandra::App::run returns through its normal path rather than the
 * process exiting inside AppKit. webview_exit() then calls terminate: itself,
 * and that one is let through.
 *
 * Everything here uses the runtime's C API through objc_msgSend, like the rest
 * of the Cocoa backend, and no blocks, so it can be compiled and exercised
 * against a stand-in runtime (xt/cocoa_menu/).
 */

#define WEBVIEW_NSTerminateCancel 0UL
#define WEBVIEW_NSTerminateNow    1UL
#define WEBVIEW_NSEventTypeKeyDown 10UL

/* The menu bar this file installed, retained while it exists */
static id webview_cocoa_default_menubar = NULL;
/* The window whose event loop a quit ends */
static struct webview *webview_cocoa_main_webview = NULL;
/* Set by webview_exit(): the next terminate: is the real one */
static int webview_cocoa_exiting = 0;
static id webview_cocoa_app_delegate = NULL;

static id webview_cocoa_nsapp(void) {
  return ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
}

static const char *webview_cocoa_utf8(id str) {
  if (!str) return NULL;
  return ((const char *(*)(id, SEL))objc_msgSend)(str, sel_registerName("UTF8String"));
}

/* The bundle's name when there is a bundle (Chandra::Pack builds one), else the
 * process name */
static id webview_cocoa_app_name(void) {
  id name = NULL;
  id bundle = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSBundle"), sel_registerName("mainBundle"));
  if (bundle) {
    name = ((id(*)(id, SEL, id))objc_msgSend)(
        bundle, sel_registerName("objectForInfoDictionaryKey:"),
        get_nsstring("CFBundleName"));
  }
  if (!name) {
    id info = ((id(*)(id, SEL))objc_msgSend)(
        (id)objc_getClass("NSProcessInfo"), sel_registerName("processInfo"));
    name = ((id(*)(id, SEL))objc_msgSend)(info, sel_registerName("processName"));
  }
  return name;
}

/* "Quit %s" with the app name, without a format string from data */
static id webview_cocoa_menu_title(const char *title, const char *app) {
  const char *mark = strstr(title, "%s");
  char buf[512];
  size_t pre, applen, rest;
  if (!mark) return get_nsstring(title);
  pre = (size_t)(mark - title);
  applen = app ? strlen(app) : 0;
  rest = strlen(mark + 2);
  if (pre + applen + rest + 1 > sizeof(buf)) return get_nsstring(title);
  memcpy(buf, title, pre);
  if (applen) memcpy(buf + pre, app, applen);
  memcpy(buf + pre + applen, mark + 2, rest + 1);
  return get_nsstring(buf);
}

/* A menu item with a +1 retain count, for the caller to release once added */
static id webview_cocoa_default_item(const struct webview_default_menu_item *it,
                                     const char *app) {
  id item;
  if (!it->title) {
    item = ((id(*)(id, SEL))objc_msgSend)(
        (id)objc_getClass("NSMenuItem"), sel_registerName("separatorItem"));
    return ((id(*)(id, SEL))objc_msgSend)(item, sel_registerName("retain"));
  }
  item = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSMenuItem"), sel_registerName("alloc"));
  item = ((id(*)(id, SEL, id, SEL, id))objc_msgSend)(
      item, sel_registerName("initWithTitle:action:keyEquivalent:"),
      webview_cocoa_menu_title(it->title, app),
      sel_registerName(it->action), get_nsstring(it->key));
  if (it->key[0]) {
    /* NSEventModifierFlags is an NSUInteger: pass it as one */
    ((void(*)(id, SEL, unsigned long))objc_msgSend)(
        item, sel_registerName("setKeyEquivalentModifierMask:"), it->mods);
  }
  return item;
}

/* Builds the menu bar from the table and makes it NSApp's main menu.
 * Returns the menu bar with a retain the caller keeps. */
static id webview_cocoa_build_default_menubar(void) {
  id app = webview_cocoa_nsapp();
  id app_name = webview_cocoa_app_name();
  const char *app_utf8 = webview_cocoa_utf8(app_name);
  id windows_menu = NULL;
  int m, i;

  id menubar = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSMenu"), sel_registerName("alloc"));
  menubar = ((id(*)(id, SEL, id))objc_msgSend)(
      menubar, sel_registerName("initWithTitle:"), get_nsstring(""));

  for (m = 0; m < WEBVIEW_DEFAULT_MENUS_COUNT; m++) {
    const struct webview_default_menu *spec = &webview_default_menus[m];
    id title = spec->title ? get_nsstring(spec->title) : app_name;
    id top, sub;

    top = ((id(*)(id, SEL))objc_msgSend)(
        (id)objc_getClass("NSMenuItem"), sel_registerName("alloc"));
    top = ((id(*)(id, SEL, id, SEL, id))objc_msgSend)(
        top, sel_registerName("initWithTitle:action:keyEquivalent:"),
        title, (SEL)NULL, get_nsstring(""));
    sub = ((id(*)(id, SEL))objc_msgSend)(
        (id)objc_getClass("NSMenu"), sel_registerName("alloc"));
    sub = ((id(*)(id, SEL, id))objc_msgSend)(
        sub, sel_registerName("initWithTitle:"), title);

    for (i = 0; i < spec->count; i++) {
      id item = webview_cocoa_default_item(&spec->items[i], app_utf8);
      ((void(*)(id, SEL, id))objc_msgSend)(sub, sel_registerName("addItem:"), item);
      ((void(*)(id, SEL))objc_msgSend)(item, sel_registerName("release"));
    }

    ((void(*)(id, SEL, id))objc_msgSend)(top, sel_registerName("setSubmenu:"), sub);
    ((void(*)(id, SEL, id))objc_msgSend)(menubar, sel_registerName("addItem:"), top);
    if (spec->role == WEBVIEW_DEFAULT_MENU_WINDOW) windows_menu = sub;
    /* the menu bar owns them now */
    ((void(*)(id, SEL))objc_msgSend)(sub, sel_registerName("release"));
    ((void(*)(id, SEL))objc_msgSend)(top, sel_registerName("release"));
  }

  ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setMainMenu:"), menubar);
  if (windows_menu) {
    ((void(*)(id, SEL, id))objc_msgSend)(
        app, sel_registerName("setWindowsMenu:"), windows_menu);
  }
  return menubar;
}

/* Installs the default menu bar unless NSApp has a menu of its own.
 * Returns 1 when the default menu is the main menu afterwards. */
static int webview_cocoa_install_default_menu(void) {
  id app = webview_cocoa_nsapp();
  id current = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  if (current) {
    return (webview_cocoa_default_menubar && current == webview_cocoa_default_menubar) ? 1 : 0;
  }
  if (webview_cocoa_default_menubar) {
    ((void(*)(id, SEL))objc_msgSend)(webview_cocoa_default_menubar, sel_registerName("release"));
  }
  webview_cocoa_default_menubar = webview_cocoa_build_default_menubar();
  return 1;
}

/* -applicationShouldTerminate: of ChandraAppDelegate */
static unsigned long webview_cocoa_should_terminate(id self, SEL cmd, id sender) {
  (void)self; (void)cmd; (void)sender;
  if (webview_cocoa_exiting || !webview_cocoa_main_webview) {
    return WEBVIEW_NSTerminateNow;
  }
  webview_terminate(webview_cocoa_main_webview);
  return WEBVIEW_NSTerminateCancel;
}

/* Sets ChandraAppDelegate as NSApp's delegate, unless it has one already (the
 * host's, or this one). The class is registered once per process. */
static void webview_cocoa_install_app_delegate(void) {
  id app = webview_cocoa_nsapp();
  id current = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("delegate"));
  Class cls;
  if (current) return;
  cls = (Class)objc_getClass("ChandraAppDelegate");
  if (!cls) {
    Protocol *proto;
    cls = objc_allocateClassPair((Class)objc_getClass("NSObject"), "ChandraAppDelegate", 0);
    if (!cls) return;
    proto = objc_getProtocol("NSApplicationDelegate");
    if (proto) class_addProtocol(cls, proto);
    class_addMethod(cls, sel_registerName("applicationShouldTerminate:"),
                    (IMP)webview_cocoa_should_terminate, "Q@:@");
    objc_registerClassPair(cls);
  }
  if (!webview_cocoa_app_delegate) {
    /* NSApp holds its delegate weakly: this reference keeps it alive */
    webview_cocoa_app_delegate = ((id(*)(id, SEL))objc_msgSend)(
        (id)cls, sel_registerName("new"));
  }
  ((void(*)(id, SEL, id))objc_msgSend)(
      app, sel_registerName("setDelegate:"), webview_cocoa_app_delegate);
}

/* ---- menus from struct webview_menu_item trees ---- */

#define WEBVIEW_NSControlStateValueOn 1L

/* An NSMenu, with a +1 retain count, from items: the tray's menu now, the menu
 * bar's later. An item that runs something sends action to target with its id
 * as the tag. The items say whether they are enabled, so the menu does not
 * decide it itself. */
static id webview_menu_cocoa_build(const char *title, struct webview_menu_item *items,
                                   int count, id target, SEL action) {
  int i;
  id menu = ((id(*)(id, SEL))objc_msgSend)(
      (id)objc_getClass("NSMenu"), sel_registerName("alloc"));
  menu = ((id(*)(id, SEL, id))objc_msgSend)(
      menu, sel_registerName("initWithTitle:"), get_nsstring(title ? title : ""));
  ((void(*)(id, SEL, BOOL))objc_msgSend)(
      menu, sel_registerName("setAutoenablesItems:"), (BOOL)0);

  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    int is_sub = it->kind == WEBVIEW_MENU_SUBMENU || it->submenu_count > 0;
    id mi;
    if (it->is_separator) {
      ((void(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("addItem:"),
          ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenuItem"),
                                         sel_registerName("separatorItem")));
      continue;
    }
    mi = ((id(*)(id, SEL))objc_msgSend)(
        (id)objc_getClass("NSMenuItem"), sel_registerName("alloc"));
    mi = ((id(*)(id, SEL, id, SEL, id))objc_msgSend)(
        mi, sel_registerName("initWithTitle:action:keyEquivalent:"),
        get_nsstring(it->label ? it->label : ""), is_sub ? (SEL)NULL : action,
        get_nsstring(""));
    if (!is_sub) {
      ((void(*)(id, SEL, id))objc_msgSend)(mi, sel_registerName("setTarget:"), target);
      ((void(*)(id, SEL, long))objc_msgSend)(mi, sel_registerName("setTag:"), (long)it->id);
    }
    if (it->is_disabled) {
      ((void(*)(id, SEL, BOOL))objc_msgSend)(mi, sel_registerName("setEnabled:"), (BOOL)0);
    }
    if (it->is_checked) {
      ((void(*)(id, SEL, long))objc_msgSend)(mi, sel_registerName("setState:"),
                                             WEBVIEW_NSControlStateValueOn);
    }
    if (is_sub) {
      id sub = webview_menu_cocoa_build(it->label, it->submenu, it->submenu_count,
                                        target, action);
      ((void(*)(id, SEL, id))objc_msgSend)(mi, sel_registerName("setSubmenu:"), sub);
      ((void(*)(id, SEL))objc_msgSend)(sub, sel_registerName("release"));
    }
    ((void(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("addItem:"), mi);
    ((void(*)(id, SEL))objc_msgSend)(mi, sel_registerName("release"));
  }
  return menu;
}

/* ---- menu bars: the main window's and the child windows' ---- */

/* The windows that can have a menu bar. On macOS the bar of the key window is
 * NSApp's main menu; a window without one shows the main window's, or the
 * default menu. */
#define WEBVIEW_COCOA_HOSTS_MAX 72
static struct webview_menubar_host *webview_cocoa_hosts[WEBVIEW_COCOA_HOSTS_MAX];

static void webview_cocoa_host_register(struct webview_menubar_host *h) {
  int i;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++) if (webview_cocoa_hosts[i] == h) return;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++) {
    if (!webview_cocoa_hosts[i]) {
      webview_cocoa_hosts[i] = h;
      return;
    }
  }
}

static void webview_cocoa_host_unregister(struct webview_menubar_host *h) {
  int i;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++) if (webview_cocoa_hosts[i] == h) webview_cocoa_hosts[i] = NULL;
}

/* The host of a window, NULL for none */
static struct webview_menubar_host *webview_cocoa_host_of(id window) {
  int i;
  if (!window) return NULL;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++)
    if (webview_cocoa_hosts[i] && webview_cocoa_hosts[i]->window == window) return webview_cocoa_hosts[i];
  return NULL;
}

/* The main window's host while it has a bar */
static struct webview_menubar_host *webview_cocoa_main_host(void) {
  int i;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++)
    if (webview_cocoa_hosts[i] && webview_cocoa_hosts[i]->is_main && webview_cocoa_hosts[i]->menubar_menu)
      return webview_cocoa_hosts[i];
  return NULL;
}

/* Whether NSApp's main menu is one of the hosts' bars */
static int webview_cocoa_main_menu_is_a_bar(id menu) {
  int i;
  if (!menu) return 0;
  for (i = 0; i < WEBVIEW_COCOA_HOSTS_MAX; i++)
    if (webview_cocoa_hosts[i] && webview_cocoa_hosts[i]->menubar_menu == menu) return 1;
  return 0;
}

/* The bar a window shows: its own, else the main window's, else the default
 * menu. The default menu comes back only in place of a bar of ours (leaving
 * is one that is going): a main menu of the host application stays. */
static void webview_cocoa_show_bar_for(struct webview_menubar_host *h, id leaving) {
  id app = webview_cocoa_nsapp();
  id current = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  struct webview_menubar_host *show = (h && h->menubar_menu) ? h : webview_cocoa_main_host();
  if (show) {
    if (current != show->menubar_menu) {
      ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setMainMenu:"), show->menubar_menu);
    }
    return;
  }
  if (current && current != leaving && !webview_cocoa_main_menu_is_a_bar(current)) return;
  ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setMainMenu:"), (id)NULL);
  webview_cocoa_install_default_menu();
}

/* -windowDidBecomeKey: of the windows' delegates: the key window's bar */
static void webview_cocoa_window_became_key(id self, SEL cmd, id notification) {
  id window = ((id(*)(id, SEL))objc_msgSend)(notification, sel_registerName("object"));
  (void)self; (void)cmd;
  webview_cocoa_show_bar_for(webview_cocoa_host_of(window), NULL);
}

static void webview_cocoa_menubar_release_delegate(struct webview_menubar_host *h);

/* A window with a bar went: its bar goes from NSApp if it showed there, and
 * the delegate its items had as target */
static void webview_cocoa_window_gone(id window) {
  struct webview_menubar_host *h = webview_cocoa_host_of(window);
  if (!h) return;
  if (h->menubar_menu) webview_menubar_host_remove(h);
  webview_cocoa_menubar_release_delegate(h);
  webview_cocoa_host_unregister(h);
}

/* A menu bar item's target: ChandraMenuDelegate, one per window, with its
 * host as an associated object. Its items carry their id as the tag. */
static struct webview_menubar_host *webview_cocoa_menubar_owner(id self) {
  return (struct webview_menubar_host *)objc_getAssociatedObject(self, "webview_host");
}

/* -chandraMenuAction: an item chosen, by click or key equivalent */
static void webview_cocoa_menubar_action(id self, SEL cmd, id sender) {
  struct webview_menubar_host *h = webview_cocoa_menubar_owner(self);
  long tag = ((long(*)(id, SEL))objc_msgSend)(sender, sel_registerName("tag"));
  (void)cmd;
  if (h) webview_menubar_host_activate(h, (int)tag);
}

/* -validateMenuItem: an item of ours is enabled unless the tree says it is not
 * (role items without a target are validated by the responder chain) */
static BOOL webview_cocoa_menubar_validate(id self, SEL cmd, id item) {
  struct webview_menubar_host *h = webview_cocoa_menubar_owner(self);
  long tag = ((long(*)(id, SEL))objc_msgSend)(item, sel_registerName("tag"));
  struct webview_menu_item *it;
  (void)cmd;
  if (!h) return (BOOL)0;
  it = webview_menu_find_id(h->menubar.items, h->menubar.count, (int)tag);
  return (BOOL)(it && !it->is_disabled);
}

static id webview_cocoa_menubar_delegate(struct webview_menubar_host *h) {
  Class cls;
  if (h->menubar_delegate) return h->menubar_delegate;
  cls = (Class)objc_getClass("ChandraMenuDelegate");
  if (!cls) {
    cls = objc_allocateClassPair((Class)objc_getClass("NSObject"), "ChandraMenuDelegate", 0);
    if (!cls) return NULL;
    class_addMethod(cls, sel_registerName("chandraMenuAction:"),
                    (IMP)webview_cocoa_menubar_action, "v@:@");
    class_addMethod(cls, sel_registerName("validateMenuItem:"),
                    (IMP)webview_cocoa_menubar_validate, "c@:@");
    objc_registerClassPair(cls);
  }
  h->menubar_delegate = ((id(*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("new"));
  objc_setAssociatedObject(h->menubar_delegate, "webview_host", (id)(uintptr_t)h,
                           OBJC_ASSOCIATION_ASSIGN);
  return h->menubar_delegate;
}

/* A host lets go of its delegate (a window that goes) */
static void webview_cocoa_menubar_release_delegate(struct webview_menubar_host *h) {
  if (!h->menubar_delegate) return;
  objc_setAssociatedObject(h->menubar_delegate, "webview_host", (id)NULL, OBJC_ASSOCIATION_ASSIGN);
  ((void(*)(id, SEL))objc_msgSend)(h->menubar_delegate, sel_registerName("release"));
  h->menubar_delegate = NULL;
}

/* The key equivalent of an accelerator: its character as a string (the
 * function keys are characters of Unicode's private area) and the modifier
 * mask. Returns 0 for an item without one. */
static int webview_cocoa_key_equivalent(const struct webview_menu_item *it, char out[8],
                                        unsigned long *mask) {
  chandra_accel_key_facts f;
  unsigned long c;
  if (!it->accel_key) return 0;
  chandra_accel_key_lookup(it->accel_key, &f);
  c = f.cocoa;
  if (!c) return 0;
  if (c < 0x80) {
    out[0] = (char)c;
    out[1] = '\0';
  } else if (c < 0x800) {
    out[0] = (char)(0xc0 | (c >> 6));
    out[1] = (char)(0x80 | (c & 0x3f));
    out[2] = '\0';
  } else {
    out[0] = (char)(0xe0 | (c >> 12));
    out[1] = (char)(0x80 | ((c >> 6) & 0x3f));
    out[2] = (char)(0x80 | (c & 0x3f));
    out[3] = '\0';
  }
  *mask = 0;
  if (it->accel_mods & WEBVIEW_MENU_MOD_CTRL)  *mask |= WEBVIEW_MOD_CONTROL;
  if (it->accel_mods & WEBVIEW_MENU_MOD_SHIFT) *mask |= WEBVIEW_MOD_SHIFT;
  if (it->accel_mods & WEBVIEW_MENU_MOD_ALT)   *mask |= WEBVIEW_MOD_OPTION;
  if (it->accel_mods & WEBVIEW_MENU_MOD_META)  *mask |= WEBVIEW_MOD_COMMAND;
  return 1;
}

/* Whether the tree has an item with this key equivalent (a default item
 * with the same one would take it first) */
static int webview_cocoa_tree_has_key(const struct webview_menu_item *items, int count,
                                      const char *key, unsigned long mask) {
  int i;
  for (i = 0; i < count; i++) {
    char k[8];
    unsigned long m;
    if (items[i].is_separator) continue;
    if (items[i].submenu &&
        webview_cocoa_tree_has_key(items[i].submenu, items[i].submenu_count, key, mask)) return 1;
    if (webview_cocoa_key_equivalent(&items[i], k, &m) && m == mask && strcmp(k, key) == 0) return 1;
  }
  return 0;
}

/* Whether the tree has an item with one of the roles */
static int webview_cocoa_tree_has_role(const struct webview_menu_item *items, int count,
                                       const char *const *roles, int deep) {
  int i, r;
  for (i = 0; i < count; i++) {
    if (items[i].is_separator) continue;
    for (r = 0; items[i].role && roles[r]; r++)
      if (strcmp(items[i].role, roles[r]) == 0) return 1;
    if (deep && items[i].submenu &&
        webview_cocoa_tree_has_role(items[i].submenu, items[i].submenu_count, roles, deep)) return 1;
  }
  return 0;
}

static id webview_cocoa_new_menu(const char *title) {
  id menu = ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenu"), sel_registerName("alloc"));
  return ((id(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("initWithTitle:"),
                                           get_nsstring(title ? title : ""));
}

/* Adds item (+1) to menu under a new top-level item titled title; returns the
 * menu, which the menu bar holds */
static id webview_cocoa_add_top(id bar, id title, id menu) {
  id top = ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenuItem"), sel_registerName("alloc"));
  top = ((id(*)(id, SEL, id, SEL, id))objc_msgSend)(
      top, sel_registerName("initWithTitle:action:keyEquivalent:"), title, (SEL)NULL,
      get_nsstring(""));
  ((void(*)(id, SEL, id))objc_msgSend)(top, sel_registerName("setSubmenu:"), menu);
  ((void(*)(id, SEL, id))objc_msgSend)(bar, sel_registerName("addItem:"), top);
  ((void(*)(id, SEL))objc_msgSend)(menu, sel_registerName("release"));
  ((void(*)(id, SEL))objc_msgSend)(top, sel_registerName("release"));
  return menu;
}

/* A menu of the default table (webview-default-menu.h), leaving out the items
 * whose key equivalent the tree has; +1 */
static id webview_cocoa_default_menu(const struct webview_default_menu *spec, id title,
                                     const char *app, struct webview_menu_item *items,
                                     int count) {
  id menu = ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenu"), sel_registerName("alloc"));
  int i;
  menu = ((id(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("initWithTitle:"), title);
  for (i = 0; i < spec->count; i++) {
    const struct webview_default_menu_item *d = &spec->items[i];
    id item;
    if (d->title && d->key[0]) {
      char key[2];
      unsigned long mask = d->mods;
      key[0] = d->key[0];
      key[1] = '\0';
      if (key[0] >= 'A' && key[0] <= 'Z') {   /* an upper-case key implies Shift */
        key[0] = (char)(key[0] + 32);
        mask |= WEBVIEW_MOD_SHIFT;
      }
      if (webview_cocoa_tree_has_key(items, count, key, mask)) continue;
    }
    item = webview_cocoa_default_item(d, app);
    ((void(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("addItem:"), item);
    ((void(*)(id, SEL))objc_msgSend)(item, sel_registerName("release"));
  }
  return menu;
}

/* Appends the items to menu. An item AppKit does itself (a role with a
 * selector, no handler, enabled) goes to the first responder; any other
 * sends chandraMenuAction: to the delegate with its id as the tag. */
static void webview_cocoa_menubar_fill(id menu, struct webview_menu_item *items, int count,
                                       id delegate) {
  int i;
  for (i = 0; i < count; i++) {
    struct webview_menu_item *it = &items[i];
    const struct webview_menu_role *role = it->role ? webview_menu_role_find(it->role) : NULL;
    int native = role && role->selector && !it->has_handler && !it->is_disabled;
    int is_sub = webview_menu_is_submenu(it);
    char key[8] = "";
    unsigned long mask = 0;
    int has_key = !is_sub && webview_cocoa_key_equivalent(it, key, &mask);
    id mi;

    if (it->is_separator) {
      ((void(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("addItem:"),
          ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenuItem"),
                                         sel_registerName("separatorItem")));
      continue;
    }
    mi = ((id(*)(id, SEL))objc_msgSend)((id)objc_getClass("NSMenuItem"), sel_registerName("alloc"));
    mi = ((id(*)(id, SEL, id, SEL, id))objc_msgSend)(
        mi, sel_registerName("initWithTitle:action:keyEquivalent:"),
        get_nsstring(it->label ? it->label : ""),
        is_sub ? (SEL)NULL
               : sel_registerName(native ? role->selector : "chandraMenuAction:"),
        get_nsstring(key));
    if (has_key) {
      ((void(*)(id, SEL, unsigned long))objc_msgSend)(
          mi, sel_registerName("setKeyEquivalentModifierMask:"), mask);
    }
    if (!is_sub && !native) {
      ((void(*)(id, SEL, id))objc_msgSend)(mi, sel_registerName("setTarget:"), delegate);
      ((void(*)(id, SEL, long))objc_msgSend)(mi, sel_registerName("setTag:"), (long)it->id);
    }
    if (it->is_checked) {
      ((void(*)(id, SEL, long))objc_msgSend)(mi, sel_registerName("setState:"),
                                             WEBVIEW_NSControlStateValueOn);
    }
    if (is_sub) {
      id sub = webview_cocoa_new_menu(it->label);
      webview_cocoa_menubar_fill(sub, it->submenu, it->submenu_count, delegate);
      ((void(*)(id, SEL, id))objc_msgSend)(mi, sel_registerName("setSubmenu:"), sub);
      ((void(*)(id, SEL))objc_msgSend)(sub, sel_registerName("release"));
    }
    ((void(*)(id, SEL, id))objc_msgSend)(menu, sel_registerName("addItem:"), mi);
    ((void(*)(id, SEL))objc_msgSend)(mi, sel_registerName("release"));
  }
}

static const char *const webview_cocoa_app_roles[] = {
  "about", "hide", "hideothers", "unhide", "quit", NULL
};
static const char *const webview_cocoa_edit_roles[] = {
  "undo", "redo", "cut", "copy", "paste", "pasteandmatchstyle", "delete", "selectall", NULL
};

/* The menu bar, +1. The first menu is the application menu when it has one
 * of its roles; otherwise the default application menu comes first. A tree
 * without any editing role gets the default Edit menu after it, less the key
 * equivalents the tree has, so Cmd+C, Cmd+V, Cmd+X, Cmd+A and Cmd+Z keep
 * reaching the web view. Top-level items titled "Window" and "Help" become
 * NSApp's windows and help menus. */
static id webview_cocoa_build_menubar(struct webview_menubar_host *h) {
  struct webview_menu_item *items = h->menubar.items;
  int count = h->menubar.count;
  id app = webview_cocoa_nsapp();
  id app_name = webview_cocoa_app_name();
  const char *app_utf8 = webview_cocoa_utf8(app_name);
  id delegate = webview_cocoa_menubar_delegate(h);
  id bar = webview_cocoa_new_menu("");
  int i, first = 1;
  int own_app = count > 0 && webview_menu_is_submenu(&items[0]) &&
                webview_cocoa_tree_has_role(items[0].submenu, items[0].submenu_count,
                                            webview_cocoa_app_roles, 0);
  int edit_pending = !webview_cocoa_tree_has_role(items, count, webview_cocoa_edit_roles, 1);
  id edit_title = get_nsstring(webview_default_menus[WEBVIEW_DEFAULT_MENU_EDIT].title);

  if (!own_app) {
    webview_cocoa_add_top(bar, app_name,
        webview_cocoa_default_menu(&webview_default_menus[WEBVIEW_DEFAULT_MENU_APP],
                                   app_name, app_utf8, items, count));
  }
  for (i = 0; i <= count; i++) {
    struct webview_menu_item *it;
    const char *label;
    id sub;
    /* the default Edit menu, when it is wanted, after the application menu */
    if (edit_pending && (!own_app || i == 1)) {
      webview_cocoa_add_top(bar, edit_title,
          webview_cocoa_default_menu(&webview_default_menus[WEBVIEW_DEFAULT_MENU_EDIT],
                                     edit_title, app_utf8, items, count));
      edit_pending = 0;
    }
    if (i == count) break;
    it = &items[i];
    if (it->is_separator) continue;   /* a menu bar has no separators */
    label = it->label ? it->label : "";
    sub = webview_cocoa_new_menu(label);
    if (webview_menu_is_submenu(it)) {
      webview_cocoa_menubar_fill(sub, it->submenu, it->submenu_count, delegate);
    } else {
      /* an item of its own in the bar: a menu with that one item */
      webview_cocoa_menubar_fill(sub, it, 1, delegate);
    }
    webview_cocoa_add_top(bar, (own_app && first) ? app_name : get_nsstring(label), sub);
    first = 0;
    if (strcmp(label, "Window") == 0) {
      ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setWindowsMenu:"), sub);
    } else if (strcmp(label, "Help") == 0) {
      ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setHelpMenu:"), sub);
    }
  }
  return bar;
}

/* Whether NSApp should show a host's bar now: its window is key, or it is the
 * main window's and the key window has no bar of its own */
static int webview_cocoa_bar_shows_now(struct webview_menubar_host *h) {
  id key = ((id(*)(id, SEL))objc_msgSend)(webview_cocoa_nsapp(), sel_registerName("keyWindow"));
  struct webview_menubar_host *key_host;
  if (key == h->window) return 1;
  if (!h->is_main) return 0;
  key_host = webview_cocoa_host_of(key);
  return !(key_host && key_host->menubar_menu);
}

WEBVIEW_API int webview_menubar_host_set(struct webview_menubar_host *h,
                                         struct webview_menu_item *items, int count,
                                         webview_menu_cb cb, void *ctx) {
  id app = webview_cocoa_nsapp();
  id old = h->menubar_menu;
  id current;
  if (!h->window) return -1;
  webview_cocoa_host_register(h);
  h->menubar.items = items;
  h->menubar.count = count;
  h->menubar.cb = cb;
  h->menubar.ctx = ctx;
  h->menubar_menu = webview_cocoa_build_menubar(h);
  current = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  if ((old && current == old) || webview_cocoa_bar_shows_now(h)) {
    ((void(*)(id, SEL, id))objc_msgSend)(app, sel_registerName("setMainMenu:"), h->menubar_menu);
  }
  if (old) ((void(*)(id, SEL))objc_msgSend)(old, sel_registerName("release"));
  return 0;
}

/* The bar goes; NSApp shows what the key window shows without it (the main
 * window's bar, or the default menu) */
WEBVIEW_API void webview_menubar_host_remove(struct webview_menubar_host *h) {
  id app = webview_cocoa_nsapp();
  id old = h->menubar_menu;
  id current;
  memset(&h->menubar, 0, sizeof(h->menubar));
  if (!old) return;
  h->menubar_menu = NULL;
  current = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  if (current == old) {
    id key = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("keyWindow"));
    struct webview_menubar_host *key_host = webview_cocoa_host_of(key);
    /* the bar of the key window, if it is another one with its own */
    webview_cocoa_show_bar_for(key_host != h ? key_host : NULL, old);
  }
  ((void(*)(id, SEL))objc_msgSend)(old, sel_registerName("release"));
}

/* ---- roles ---- */

/* What AppKit does: every role with a selector, and the zoom of the page;
 * the developer tools are Perl's */
WEBVIEW_API int webview_menu_role_native(const char *role) {
  const struct webview_menu_role *r = webview_menu_role_find(role);
  if (!r) return 0;
  return r->selector || strcmp(role, "zoomin") == 0 || strcmp(role, "zoomout") == 0 ||
         strcmp(role, "resetzoom") == 0;
}

WEBVIEW_API void webview_menu_role_perform(struct webview_menubar_host *h, const char *role) {
  const struct webview_menu_role *r = webview_menu_role_find(role);
  id view = h->webview;
  if (!r) return;
  if (r->selector) {
    /* to the first responder, as the menu item itself would send it */
    ((BOOL(*)(id, SEL, SEL, id, id))objc_msgSend)(
        webview_cocoa_nsapp(), sel_registerName("sendAction:to:from:"),
        sel_registerName(r->selector), (id)NULL, (id)NULL);
    return;
  }
  if (!view) return;
  if (((BOOL(*)(id, SEL, SEL))objc_msgSend)(view, sel_registerName("respondsToSelector:"),
                                            sel_registerName("setPageZoom:"))) {
    double zoom = 1.0;
    if (role[0] != 'r') {
      zoom = ((double(*)(id, SEL))objc_msgSend)(view, sel_registerName("pageZoom"));
      zoom = role[4] == 'i' ? zoom * 1.1 : zoom / 1.1;
      if (zoom < 0.25) zoom = 0.25;
      if (zoom > 5.0) zoom = 5.0;
    }
    ((void(*)(id, SEL, double))objc_msgSend)(view, sel_registerName("setPageZoom:"), zoom);
  } else {
    /* before macOS 11: the view's magnification */
    CGPoint centre = {0, 0};
    double zoom = 1.0;
    if (role[0] != 'r') {
      zoom = ((double(*)(id, SEL))objc_msgSend)(view, sel_registerName("magnification"));
      zoom = role[4] == 'i' ? zoom * 1.1 : zoom / 1.1;
      if (zoom < 0.25) zoom = 0.25;
      if (zoom > 5.0) zoom = 5.0;
    }
    ((void(*)(id, SEL, double, CGPoint))objc_msgSend)(
        view, sel_registerName("setMagnification:centeredAtPoint:"), zoom, centre);
  }
}

/* ---- entry points for webview-cocoa.c, chandra_window.h and Chandra.xs ---- */

/* webview_init(): this window's loop is the one a quit ends; the window can
 * have a menu bar */
static void webview_cocoa_menu_attach(struct webview *w) {
  webview_cocoa_main_webview = w;
  webview_cocoa_exiting = 0;
  w->priv.host.window = w->priv.window;
  w->priv.host.webview = w->priv.webview;
  w->priv.host.is_main = 1;
  webview_cocoa_host_register(&w->priv.host);
  webview_cocoa_install_app_delegate();
  webview_cocoa_install_default_menu();
}

/* The webview is going away (Chandra's DESTROY, webview_exit): its menu
 * bar goes first, then the delegate its items had as target */
static void webview_cocoa_menu_detach(struct webview *w) {
  if (webview_cocoa_main_webview == w) webview_cocoa_main_webview = NULL;
  if (w->priv.host.menubar_menu) webview_menubar_host_remove(&w->priv.host);
  webview_cocoa_menubar_release_delegate(&w->priv.host);
  webview_cocoa_host_unregister(&w->priv.host);
}

/* webview_exit(): its own terminate: must go through */
static void webview_cocoa_menu_begin_exit(struct webview *w) {
  webview_cocoa_exiting = 1;
  webview_cocoa_menu_detach(w);
}

/* ---- used by the test doors ---- */

typedef void (*webview_cocoa_menu_visit_fn)(void *ctx, int depth, const char *title,
                                            const char *action, const char *key,
                                            unsigned long mods, int separator);

/* Walks NSApp's main menu, the bar (depth 0) and each menu's items (depth 1).
 * Returns -1 without a main menu, 1 when it is the default menu, else 0. */
static int webview_cocoa_menu_visit(webview_cocoa_menu_visit_fn fn, void *ctx) {
  id app = webview_cocoa_nsapp();
  id bar = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  long n, i, k, m;
  if (!bar) return -1;
  n = ((long(*)(id, SEL))objc_msgSend)(bar, sel_registerName("numberOfItems"));
  for (i = 0; i < n; i++) {
    id top = ((id(*)(id, SEL, long))objc_msgSend)(bar, sel_registerName("itemAtIndex:"), i);
    id sub = ((id(*)(id, SEL))objc_msgSend)(top, sel_registerName("submenu"));
    fn(ctx, 0, webview_cocoa_utf8(((id(*)(id, SEL))objc_msgSend)(top, sel_registerName("title"))),
       NULL, NULL, 0, 0);
    if (!sub) continue;
    m = ((long(*)(id, SEL))objc_msgSend)(sub, sel_registerName("numberOfItems"));
    for (k = 0; k < m; k++) {
      id item = ((id(*)(id, SEL, long))objc_msgSend)(sub, sel_registerName("itemAtIndex:"), k);
      BOOL sep = ((BOOL(*)(id, SEL))objc_msgSend)(item, sel_registerName("isSeparatorItem"));
      SEL action;
      if (sep) { fn(ctx, 1, NULL, NULL, NULL, 0, 1); continue; }
      action = ((SEL(*)(id, SEL))objc_msgSend)(item, sel_registerName("action"));
      fn(ctx, 1,
         webview_cocoa_utf8(((id(*)(id, SEL))objc_msgSend)(item, sel_registerName("title"))),
         action ? sel_getName(action) : "",
         webview_cocoa_utf8(((id(*)(id, SEL))objc_msgSend)(item, sel_registerName("keyEquivalent"))),
         ((unsigned long(*)(id, SEL))objc_msgSend)(item, sel_registerName("keyEquivalentModifierMask")),
         0);
    }
  }
  return (webview_cocoa_default_menubar && bar == webview_cocoa_default_menubar) ? 1 : 0;
}

/* Sends a key-down with the given characters and modifiers to the main menu,
 * as AppKit does for a key equivalent. Returns whether a menu item took it. */
static int webview_cocoa_menu_perform_key(const char *chars, unsigned long mods) {
  id app = webview_cocoa_nsapp();
  id bar = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("mainMenu"));
  id key_window = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("keyWindow"));
  long window_number = key_window
      ? ((long(*)(id, SEL))objc_msgSend)(key_window, sel_registerName("windowNumber")) : 0;
  CGPoint where = {0, 0};
  id event;
  if (!bar) return 0;
  event = ((id(*)(id, SEL, unsigned long, CGPoint, unsigned long, double, long, id,
                  id, id, BOOL, unsigned short))objc_msgSend)(
      (id)objc_getClass("NSEvent"),
      sel_registerName("keyEventWithType:location:modifierFlags:timestamp:"
                       "windowNumber:context:characters:"
                       "charactersIgnoringModifiers:isARepeat:keyCode:"),
      WEBVIEW_NSEventTypeKeyDown, where, mods, 0.0, window_number, (id)NULL,
      get_nsstring(chars), get_nsstring(chars), (BOOL)0, (unsigned short)0);
  if (!event) return 0;
  return ((BOOL(*)(id, SEL, id))objc_msgSend)(
      bar, sel_registerName("performKeyEquivalent:"), event) ? 1 : 0;
}

/* Makes the window key and its WKWebView the first responder, where copy:,
 * paste: and selectAll: land */
static void webview_cocoa_menu_focus_webview(struct webview *w) {
  id app = webview_cocoa_nsapp();
  ((void(*)(id, SEL, BOOL))objc_msgSend)(
      app, sel_registerName("activateIgnoringOtherApps:"), (BOOL)1);
  ((void(*)(id, SEL, id))objc_msgSend)(
      w->priv.window, sel_registerName("makeKeyAndOrderFront:"), (id)NULL);
  ((BOOL(*)(id, SEL, id))objc_msgSend)(
      w->priv.window, sel_registerName("makeFirstResponder:"), w->priv.webview);
}

/* Asks the application delegate, as terminate: would */
static long webview_cocoa_menu_ask_terminate(void) {
  id app = webview_cocoa_nsapp();
  id delegate = ((id(*)(id, SEL))objc_msgSend)(app, sel_registerName("delegate"));
  if (!delegate) return -1;
  return (long)((unsigned long(*)(id, SEL, id))objc_msgSend)(
      delegate, sel_registerName("applicationShouldTerminate:"), app);
}
