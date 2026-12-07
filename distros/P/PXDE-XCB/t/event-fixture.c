/* Independent X11 client used to exercise events this small binding cannot send. */
#include <xcb/xcb.h>
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    xcb_connection_t *c;
    xcb_window_t w;
    xcb_generic_error_t *e;
    xcb_get_input_focus_reply_t *reply;
    xcb_mapping_notify_event_t unknown;
    char raw[32] = {0};
    uint32_t values[] = { (uint32_t)-17, 22, 200, 100 };
    if (argc != 3) return 2;
    c = xcb_connect(argv[1], NULL);
    if (xcb_connection_has_error(c)) { xcb_disconnect(c); return 3; }
    w = (xcb_window_t)strtoul(argv[2], NULL, 10);
    memset(&unknown, 0, sizeof(unknown));
    unknown.response_type = XCB_MAPPING_NOTIFY;
    unknown.request = XCB_MAPPING_KEYBOARD;
    memcpy(raw, &unknown, sizeof(unknown));
    xcb_send_event(c, 0, w, XCB_EVENT_MASK_STRUCTURE_NOTIFY, raw);
    xcb_map_window(c, w);
    xcb_configure_window(c, w, XCB_CONFIG_WINDOW_X | XCB_CONFIG_WINDOW_Y |
        XCB_CONFIG_WINDOW_WIDTH | XCB_CONFIG_WINDOW_HEIGHT, values);
    xcb_set_input_focus(c, XCB_INPUT_FOCUS_POINTER_ROOT, w, XCB_CURRENT_TIME);
    xcb_unmap_window(c, w);
    reply = xcb_get_input_focus_reply(c, xcb_get_input_focus(c), &e);
    free(reply);
    if (e) { free(e); xcb_disconnect(c); return 4; }
    xcb_disconnect(c);
    return 0;
}
