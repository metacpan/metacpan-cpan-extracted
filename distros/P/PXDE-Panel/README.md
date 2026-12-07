# PXDE Panel

A Perl desktop panel for Linux and X11. PXDE is being developed under XFCE4/XFWM4.
This is the first release of the PXDE panel.

## Install and try

Requires Perl 5.36+, an X11 session, Linux::Event 0.120+, RmlUi 0.05+
(with its SDL3/OpenGL backend), PXDE::XCB 0.001+ and PXDE::X11 0.002+.
Install the required library versions from their main branches if they are
not available on CPAN yet:

- https://github.com/haxmeister/perl-PXDE-XCB
- https://github.com/haxmeister/perl-PXDE-X11
- https://github.com/haxmeister/perl-RmlUi

```sh
cpanm --installdeps .
perl Makefile.PL
make test
perl -Ilib bin/pxde-panel --edge top --no-reserve
```

Stop with Ctrl+C in the terminal. Once installed, run pxde-panel directly.

The default is a 36-pixel panel along the bottom edge of the X screen with
screen-space reservation enabled. Choose a free edge in XFCE4; use
--no-reserve for the first test or while another panel occupies that edge.

    perl -Ilib bin/pxde-panel --edge top --height 36

## Application icons

Task buttons show the application's EWMH icon when available. The X11 worker
validates icon properties, selects a small image, and caches it until the
window changes its icon or disappears. The panel shares identical images,
keeps images across workspace changes, and reuses a bounded pool of native
image slots without writing temporary image files. Missing or invalid icons
use a small generic indicator. Icon-theme and legacy pixmap lookup remain
future work.

## Taskbar and workspaces

The taskbar shows application windows on the current workspace, including
minimized windows. Windows assigned to all workspaces remain visible.
Windows with no workspace assignment are also shown. Windows marked
skip-taskbar are excluded. If the current workspace is unknown, all
non-skipped windows are shown.

- Click an inactive or minimized task to activate or restore it.
- Click the active, visible task to minimize it.
- The active task is highlighted; minimized tasks have dimmer text.
- Click a workspace name to switch. Missing names use numbers starting at 1.
- Titles, window lists, workspace names and highlights follow desktop changes.

Long labels are shortened. The full title or workspace name is retained in
the button's title attribute. Crowded task and workspace rows scroll
horizontally; the clock keeps its space.

A successful control request means it was sent to X11. Highlights change
only when a later snapshot reports the desktop change. Requests rejected by
the worker are printed in the terminal. If the worker fails, the panel
clears its controls and shows "Desktop unavailable"; the clock keeps running.
Restart the panel to reconnect. It does not replay requests.

## Architecture

PXDE::Panel owns the lifecycle, view and geometry. PXDE::Panel::X11 uses
PXDE::XCB for geometry and dock properties before the panel is shown, then
closes that connection. X11::Protocol is no longer needed.

At runtime, PXDE::X11::Client launches a dedicated worker for desktop
monitoring and controls. X11 round trips stay outside the graphical event
loop. Snapshots update the RmlUi view outside click callbacks. The panel
closes the client and drives Linux::Event until the worker is reaped,
including after a graphical error.

A 50 ms Linux::Event timer pumps SDL events and renders the UI. The clock
has its own timer. Unchanged snapshots do not rebuild buttons. The dock
uses an input hint to leave focus with the application when clicked.

The panel spans one X root screen, not individual RandR monitors. Live
screen resizing, launchers, trays, configuration persistence and plugin
APIs remain future work.

## Tests

    prove -lv t

Policy tests run without graphical dependencies. Native tests run when
the relevant Perl modules are installed. X11 tests start their own Xvfb
when available and never modify the user's desktop. To include the full
SDL/OpenGL window and shutdown test:

    PXDE_PANEL_TEST_WINDOW=1 prove -lv t

CI runs policy tests on threaded Perl 5.36, 5.40 and 5.44. A separate
threaded Perl 5.44 job requires the native dependencies and Xvfb, tests real
RmlUi events and X11 messages, and checks normal and failed graphical shutdown. A synthetic
EWMH desktop checks protocol behavior; it does not replace XFWM4 testing.

## XFCE4 acceptance test

1. Run on a free edge with --no-reserve. Check position, decorations and clock.
2. Open and close several applications; change a terminal title. Verify the
   taskbar follows each change and excludes the panel itself.
3. Click an inactive task, click it again to minimize, then click to restore.
   Confirm focus goes to the application and the highlight follows it.
4. Switch workspaces from the panel and XFCE's shortcuts. Check the current
   workspace highlight and visible tasks. Move a window between workspaces
   and try a window set to appear on all workspaces.
5. Rename, add and remove workspaces in XFCE settings. Check labels and count.
6. Try many windows, long titles, Unicode and titles containing <, > and &.
7. Restart with reservation enabled. A maximized window should respect the
   panel's edge. Repeat on the opposite edge.
8. Stop with Ctrl+C. Confirm the panel, reservation and X11 worker disappear.

The dock, taskbar, workspace switcher and application icons have been
verified on the maintainer's XFCE4 desktop. The service-backed panel also
works in an independent PXDE session inside Xephyr. Repeat this acceptance test
when changing the native desktop or panel integration.

## Use the shared desktop service

Start PXDE::Service with X11 enabled, then run the panel:

```sh
perl -Mblib bin/pxde-panel --service --edge top --no-reserve
```

Install PXDE::Service 0.001 or newer first.
The panel uses the service for taskbar state, workspace changes, icons
and window controls. It does not start a private X11 worker in this mode.
It still uses its own brief XCB connection to set up its dock window.

Closing the panel leaves the service and its worker running. If the
service goes away, the clock stays visible and desktop controls clear.
Restart the panel to reconnect. Without --service the panel uses its
original private worker.
