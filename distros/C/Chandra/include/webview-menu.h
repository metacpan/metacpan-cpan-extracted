/*
 * webview-menu.h - the types of native menus and the system tray
 *
 * No platform headers: webview.h includes it for every backend, and the
 * stand-in Objective-C runtime of xt/cocoa_menu/ builds the Cocoa menu and
 * tray code against it on any machine. webview-menu-common.h has the code
 * the backends share.
 */

#ifndef WEBVIEW_MENU_H
#define WEBVIEW_MENU_H

/* The accelerator grammar and the keys of each platform (plain C) */
#include "chandra/chandra_accel.h"

struct webview;

typedef void (*webview_tray_cb)(struct webview *w, int item_id);

/* ---- Menu items: one tree for the tray, the menu bar and popups ---- */

enum webview_menu_kind {
  WEBVIEW_MENU_NORMAL = 0,
  WEBVIEW_MENU_CHECKBOX = 1,
  WEBVIEW_MENU_RADIO = 2,
  WEBVIEW_MENU_SEPARATOR = 3,
  WEBVIEW_MENU_SUBMENU = 4
};

/* Accelerator modifiers, the values of CHANDRA_MOD_* (chandra_accel.h) */
#define WEBVIEW_MENU_MOD_CTRL  0x1u
#define WEBVIEW_MENU_MOD_SHIFT 0x2u
#define WEBVIEW_MENU_MOD_ALT   0x4u
#define WEBVIEW_MENU_MOD_META  0x8u  /* Cmd on macOS */

struct webview_menu_item {
  int id;                 /* what the click reports, 0 for none */
  const char *label;      /* UTF-8 */
  int is_separator;       /* kind == WEBVIEW_MENU_SEPARATOR */
  int is_disabled;
  int is_checked;
  int submenu_count;
  struct webview_menu_item *submenu;
  int kind;               /* enum webview_menu_kind */
  const char *role;       /* a standard item ("copy", "quit", ...), or NULL */
  unsigned accel_mods;    /* WEBVIEW_MENU_MOD_* */
  const char *accel_key;  /* canonical key ("s", "f5", "arrowup", "+"), or NULL */
  int radio_group;        /* radio items of one group share a number, 0 for none */
  int has_handler;        /* the owner runs code for it: a role item with one is
                             not done natively but reported like any other */
};

/* The tray's items are menu items */
#define webview_tray_item webview_menu_item

/* What a native menu built from items calls when one is chosen */
typedef void (*webview_menu_cb)(void *ctx, int item_id);

/* A window's menu bar: the items (owned by the caller, kept alive until the
 * bar is replaced or removed) and where a chosen item is reported. Each
 * backend's webview_priv has one, next to the native handles. */
struct webview_menubar {
  struct webview_menu_item *items;
  int count;
  webview_menu_cb cb;
  void *ctx;
};

/* What webview_menubar_activate did with an id */
#define WEBVIEW_MENU_ACTIVATE_NONE   0   /* no such item, or one that does nothing */
#define WEBVIEW_MENU_ACTIVATE_CB     1   /* reported to the callback */
#define WEBVIEW_MENU_ACTIVATE_NATIVE 2   /* a role the backend did itself */

struct webview_tray {
  struct webview *w;
  const char *icon_path;
  const char *tooltip;
  webview_tray_cb menu_cb;
  int item_count;
  struct webview_tray_item *items;   /* owned by the caller, any number */
  void *_priv;   /* platform-specific tray handle */
};

/* ---- menu bars (each backend's webview-*-menu.c) ---- */

/* A window with a menu bar: defined for each backend in webview.h */
struct webview_menubar_host;

/* The window's menu bar, built from items the caller keeps alive until the bar
 * is replaced or removed. A chosen item calls cb(ctx, id), unless it is a role
 * the backend does itself (webview_menu_role_native) and has no handler. On
 * macOS the bar is the application's main menu while its window is key;
 * removing the main window's brings the default menu back. Returns 0, or -1
 * without a window (or once it is gone). */
WEBVIEW_API int webview_menubar_host_set(struct webview_menubar_host *h,
                                         struct webview_menu_item *items, int count,
                                         webview_menu_cb cb, void *ctx);
WEBVIEW_API void webview_menubar_host_remove(struct webview_menubar_host *h);
/* What choosing the item with this id does, as a click or its accelerator:
 * WEBVIEW_MENU_ACTIVATE_NONE, _CB or _NATIVE */
WEBVIEW_API int webview_menubar_host_activate(struct webview_menubar_host *h, int id);
/* Whether this backend does a role itself, and doing it in a window */
WEBVIEW_API int webview_menu_role_native(const char *role);
WEBVIEW_API void webview_menu_role_perform(struct webview_menubar_host *h, const char *role);

/* The main window's menu bar (w->priv.host) */
WEBVIEW_API int webview_menubar_set(struct webview *w, struct webview_menu_item *items,
                                    int count, webview_menu_cb cb, void *ctx);
WEBVIEW_API void webview_menubar_remove(struct webview *w);
WEBVIEW_API int webview_menubar_activate(struct webview *w, int id);

#endif /* WEBVIEW_MENU_H */
