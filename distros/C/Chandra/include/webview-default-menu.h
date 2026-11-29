/*
 * webview-default-menu.h - the menu bar a Chandra app gets on macOS when it
 * declares none.
 *
 * Plain data, no Objective-C, so the specification can be checked on every
 * platform (Chandra::_xs_test_default_menu) while webview-cocoa-menu.c builds
 * the NSMenu from it on macOS.
 *
 * Before this table the Cocoa backend installed the application menu alone.
 * A key equivalent only exists when a menu item carries it, so without an Edit
 * menu Cmd+C, Cmd+V, Cmd+X, Cmd+A and Cmd+Z never reached the WKWebView.
 *
 * The edit and window items have no target, so the action travels the responder
 * chain: copy: reaches the focused WKWebView, performMiniaturize: the key
 * window, terminate: NSApp (and from there the application delegate).
 *
 * Key equivalents follow Apple's MainMenu template: an upper-case key implies
 * Shift ("Z" with Command is Shift+Command+Z).
 */

#ifndef WEBVIEW_DEFAULT_MENU_H
#define WEBVIEW_DEFAULT_MENU_H

/* The values of NSEventModifierFlag*, so the mask goes to AppKit unchanged */
#define WEBVIEW_MOD_SHIFT   (1UL << 17)
#define WEBVIEW_MOD_CONTROL (1UL << 18)
#define WEBVIEW_MOD_OPTION  (1UL << 19)
#define WEBVIEW_MOD_COMMAND (1UL << 20)

enum webview_default_menu_role {
  WEBVIEW_DEFAULT_MENU_APP = 0,   /* the application menu, titled by the app */
  WEBVIEW_DEFAULT_MENU_EDIT = 1,
  WEBVIEW_DEFAULT_MENU_WINDOW = 2 /* also NSApp's windowsMenu */
};

struct webview_default_menu_item {
  const char *title;     /* NULL: a separator. "%s" takes the app name */
  const char *action;    /* selector name, sent to the first responder */
  const char *key;       /* key equivalent, "" for none */
  unsigned long mods;    /* WEBVIEW_MOD_* */
};

struct webview_default_menu {
  const char *title;     /* NULL for the application menu */
  int role;              /* enum webview_default_menu_role */
  const struct webview_default_menu_item *items;
  int count;
};

static const struct webview_default_menu_item webview_default_app_items[] = {
  { "About %s",    "orderFrontStandardAboutPanel:", "",  0 },
  { NULL,          NULL,                            NULL, 0 },
  { "Hide %s",     "hide:",                         "h", WEBVIEW_MOD_COMMAND },
  { "Hide Others", "hideOtherApplications:",        "h", WEBVIEW_MOD_COMMAND | WEBVIEW_MOD_OPTION },
  { "Show All",    "unhideAllApplications:",        "",  0 },
  { NULL,          NULL,                            NULL, 0 },
  /* NSApp asks its delegate first; Chandra's delegate ends the event loop */
  { "Quit %s",     "terminate:",                    "q", WEBVIEW_MOD_COMMAND },
};

static const struct webview_default_menu_item webview_default_edit_items[] = {
  { "Undo",                  "undo:",             "z", WEBVIEW_MOD_COMMAND },
  { "Redo",                  "redo:",             "Z", WEBVIEW_MOD_COMMAND },
  { NULL,                    NULL,                NULL, 0 },
  { "Cut",                   "cut:",              "x", WEBVIEW_MOD_COMMAND },
  { "Copy",                  "copy:",             "c", WEBVIEW_MOD_COMMAND },
  { "Paste",                 "paste:",            "v", WEBVIEW_MOD_COMMAND },
  { "Paste and Match Style", "pasteAsPlainText:", "V", WEBVIEW_MOD_COMMAND | WEBVIEW_MOD_OPTION },
  { "Delete",                "delete:",           "",  0 },
  { "Select All",            "selectAll:",        "a", WEBVIEW_MOD_COMMAND },
};

static const struct webview_default_menu_item webview_default_window_items[] = {
  { "Minimize",           "performMiniaturize:", "m", WEBVIEW_MOD_COMMAND },
  { "Zoom",               "performZoom:",        "",  0 },
  { "Close",              "performClose:",       "w", WEBVIEW_MOD_COMMAND },
  { NULL,                 NULL,                  NULL, 0 },
  { "Bring All to Front", "arrangeInFront:",     "",  0 },
};

#define WEBVIEW_DEFAULT_MENU_COUNT(a) ((int)(sizeof(a) / sizeof((a)[0])))

static const struct webview_default_menu webview_default_menus[] = {
  { NULL,     WEBVIEW_DEFAULT_MENU_APP,    webview_default_app_items,
    WEBVIEW_DEFAULT_MENU_COUNT(webview_default_app_items) },
  { "Edit",   WEBVIEW_DEFAULT_MENU_EDIT,   webview_default_edit_items,
    WEBVIEW_DEFAULT_MENU_COUNT(webview_default_edit_items) },
  { "Window", WEBVIEW_DEFAULT_MENU_WINDOW, webview_default_window_items,
    WEBVIEW_DEFAULT_MENU_COUNT(webview_default_window_items) },
};

#define WEBVIEW_DEFAULT_MENUS_COUNT WEBVIEW_DEFAULT_MENU_COUNT(webview_default_menus)

#endif /* WEBVIEW_DEFAULT_MENU_H */
