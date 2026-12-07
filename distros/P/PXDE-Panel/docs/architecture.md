# PXDE direction

PXDE targets a complete X11 desktop environment with independently runnable
components. Perl owns application and desktop policy; native libraries
provide rendering, event handling and X11 communication.

## Boundaries

- Panel: lifecycle, document, taskbar, workspace switcher, clock and geometry.
- PXDE::X11::Client: asynchronous desktop snapshots and control requests.
  Its worker owns runtime XCB connections and potentially blocking operations.
- PXDE::Panel::X11: a short-lived XCB connection for root geometry and dock
  properties before the window is mapped. It closes before the UI loop runs.
- RmlUi and Linux::Event: general-purpose libraries. Neither depends on PXDE.
- Future session components: startup, settings, background, notifications and
  window management remain separate responsibilities.

The panel does not own the X server or window manager. Use standard EWMH
and ICCCM so it works under XFWM4 now and a future PXDE session later.

## Desktop updates and controls

The client delivers snapshots. The next UI frame applies the latest snapshot
before processing input. Task and workspace containers use delegated click
listeners; changing their contents does not accumulate listeners. Only changed
markup is replaced. Desktop names and titles are escaped before entering RML.

Task clicks activate/restore inactive or hidden windows, or minimize the
active visible window. Workspace clicks use zero-based indices. The view
never changes active state in anticipation of a successful request. Actual
state comes from the next worker snapshot.

Worker errors clear the controls without stopping the clock. There is no
reconnect or request replay. On shutdown, UI timers stop first, then the
client closes and the loop runs until its worker is reaped. RmlUi shuts down
last. The same cleanup runs when a UI operation throws.

## Next checkpoints

1. Verify the taskbar and workspace switcher under XFCE4, including focus,
   minimization/restoration, long lists and cleanup.
2. Improve SDL wake integration and measure idle cost.
3. Add application launching and shared configuration/theming when needed.

Do not introduce a custom IPC bus, plugin framework, configuration daemon
or session manager merely to support this panel.
