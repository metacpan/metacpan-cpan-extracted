# PXDE::Session

Start and supervise a PXDE desktop session. This first release provides
a working X11 session using XFWM4, the shared service and the panel.

Requires Linux, Perl 5.36 or newer, and Linux::Event 0.121 or newer.
No graphical libraries are required. The session unblocks SIGINT and SIGTERM in its
children without changing the parent's signal watch.

## Build and test

    perl Makefile.PL
    make
    make test

Core tests use mock Perl child processes. Optional X11 tests start a
window manager on a private Xvfb display with its own D-Bus session.
Neither test suite connects to your running desktop.

## Check settings

    perl -Mblib bin/pxde-session --check

The default action prints settings without starting any program.
Settings come from $XDG_CONFIG_HOME/pxde/session.json, or
~/.config/pxde/session.json if XDG_CONFIG_HOME is not an absolute path.
If that file is missing, built-in defaults are used. An explicit missing
file is an error. Use --config FILE to choose a different file.

Example settings:

    {
      "window_manager": ["xfwm4"],
      "shutdown_timeout": 5
    }

The command is a list of arguments, not a shell command. The timeout
is in seconds and must be between 0.01 and 60. The other settings are
x11 (default 0) and startup_timeout (default 10 seconds).

## Safe lifecycle test

Create a temporary file with a mock command:

    config=$(mktemp)
    printf '%s\n' '{"window_manager":["/bin/sleep","60"],"shutdown_timeout":1}' > "$config"
    perl -Mblib bin/pxde-session --config "$config" --run
    rm -f "$config"

Press Ctrl+C to stop the mock. The session sends TERM and waits for its
exit event. If the child does not exit in time, the session sends KILL
using the child's pidfd. No periodic checks are needed.

The development command --run requires an explicit config file.
Do not run XFWM4 on your current display. Real X11 tests will use a
disposable Xvfb server. X11 mode checks for an existing window manager before launch.

## Development status

The session manages the foreground window manager, optional service and
configured desktop components and optional autostart apps. It can restart
configured components within a fixed limit. It does not manage child
descendants. A display manager entry is provided for manual installation.

See perldoc PXDE::Session and perldoc PXDE::Session::Config for the API.

## License

MIT. Copyright 2026 Joshua S. Day.

## Test a real window manager

Install PXDE::XCB 0.001 or newer, Xvfb, xfwm4, Xfconf and dbus-daemon.
The native binding is only needed when x11 is enabled. The X11 tests
create their own Xvfb server, D-Bus session and settings folders.
They never use DISPLAY or the D-Bus session from your desktop.

    PXDE_SESSION_REQUIRE_X11=1 make test

To start the manager manually, use a private display only:

    sandbox=$(mktemp -d)
    mkdir -m 700 "$sandbox/runtime"
    printf '%s\n' '{"x11":1,"window_manager":["xfwm4","--compositor=off"],"startup_timeout":10}' > "$sandbox/session.json"
    env -u SESSION_MANAGER -u DBUS_SESSION_BUS_ADDRESS -u WAYLAND_DISPLAY \
        XDG_CONFIG_HOME="$sandbox/config" XDG_CACHE_HOME="$sandbox/cache" \
        XDG_DATA_HOME="$sandbox/data" XDG_RUNTIME_DIR="$sandbox/runtime" \
        xvfb-run -a dbus-run-session -- perl -Mblib bin/pxde-session \
        --config "$sandbox/session.json" --run
    rm -rf -- "$sandbox"

Press Ctrl+C to stop. X11 mode is opt-in for now. It refuses to start
if another client already holds the window manager redirect mask.
It waits for the root and child EWMH support properties to agree and
for the root redirect mask to be set. A failed start ends with a nonzero
status. No recurring timer checks X11. Never use --replace on a live desktop.

## Start the shared desktop service

Install PXDE::Service 0.001 or newer (with --notify-ready). Set service_command in the session settings to enable it:

    {
      "x11": 1,
      "window_manager": ["xfwm4"],
      "service_command": ["pxde-service", "--icon-theme", "Tango"],
      "startup_timeout": 10,
      "shutdown_timeout": 5
    }

The session uses XDG_RUNTIME_DIR for the service socket. Use an empty,
private directory owned by your user with mode 0700 for tests. Do not
use your live desktop's runtime directory in a test. Do not supply
--runtime-dir, --display, --x11, --no-x11 or --notify-ready in the command.
The session adds the runtime and X11 settings itself. The service is disabled
by default. It starts after the manager, and stops before the manager.
The session waits for a successful ping and, in X11 mode, the first ready
state of the service's desktop worker. Each startup stage has its own
one-shot deadline. An unexpected service exit ends the session with an error.
Desktop components start next, if configured.

Run the service integration tests with:

    PXDE_SESSION_REQUIRE_SERVICE=1 make test

These tests use a private runtime directory and headless service. The X11
suite also tests the combined session when the service is installed.

## Start the panel and other desktop components

Install PXDE::Panel 0.01 or newer if you want a graphical panel. Add a components list to the settings:

    {
      "x11": 1,
      "window_manager": ["xfwm4"],
      "service_command": ["pxde-service", "--icon-theme", "Tango"],
      "components": [
        {"name": "panel", "command": ["pxde-panel", "--service"]}
      ]
    }

Each component has a unique name and a command argument list. The session
starts them in list order after the window manager and optional service
are ready. A component must stay in the foreground. Starting a process
is not proof that its graphical window is ready. By default, an unexpected
exit or failed start shuts down the session. You can enable limited restarts
for individual components.
On logout, components receive TERM in reverse list order and share one
shutdown deadline. The service and then the window manager stop only
after all components have been reaped. The session itself does not load
RmlUi. Use the isolated Xvfb command above for manual graphical tests.

For a full graphical test, install PXDE::Panel 0.01 or newer
and its RmlUi dependencies. Run:

    PXDE_SESSION_REQUIRE_X11=1 PXDE_SESSION_REQUIRE_SERVICE=1 \
        PXDE_SESSION_REQUIRE_PANEL=1 make test

The graphical test waits for a real mapped dock window on the private
Xvfb display, then stops the panel, service and window manager. The
ordinary CI suite runs mock component and real service lifecycle tests
without requiring graphical libraries.

## Start apps automatically at login

Set `"autostart": 1` in the session settings to enable this feature.
It is off by default so development tests never start your usual login apps.
Install PXDE::DesktopEntry 0.001 or newer first.

The session reads `autostart` folders under XDG_CONFIG_HOME (or ~/.config)
and XDG_CONFIG_DIRS (or /etc/xdg). The first file with each filename wins.
A user file with Hidden=true disables the matching system file. OnlyShowIn,
NotShowIn and TryExec are checked for PXDE. NoDisplay does not stop autostart.
Apps start once, after the configured desktop components. A failed app or
normal app exit does not stop the session. A live direct child receives TERM
at logout and KILL after the shared component shutdown deadline if needed.
Apps that fork into the background are not tracked after their parent exits.

Terminal apps use `autostart_terminal`, a list such as
`["xfce4-terminal", "--disable-server", "--execute"]`. The default is
`["xterm", "-e"]`. The desktop file's Path sets its working folder.
Programs receive XDG_CURRENT_DESKTOP=PXDE and use Exec (including as a
fallback for D-Bus activation). Vendor-specific conditions and delays,
removable-media autorun, and D-Bus activation itself are not implemented.
For safe tests, set both XDG_CONFIG_HOME and XDG_CONFIG_DIRS to private
folders, not the folders used by your live desktop.

## Recover from a desktop component crash

Add a restart limit and delay to a component if you want it to restart:

    {"name":"panel", "command":["pxde-panel","--service"],
     "restart_limit":3, "restart_delay":1}

The limit is the total number of restart attempts in one session (0 to 10,
default 0). The first launch does not count. The delay is 0.1 to 60 seconds
(default 1). A one-shot event timer schedules each restart. The session
stays running during the delay. Any unexpected exit, including exit 0,
can trigger a restart. Failed replacement launches count toward the limit.
If the limit runs out, or the first launch fails, the session shuts down
with an error. Logout cancels all pending restarts. The window manager and
shared service remain critical and are not restarted. Autostart apps are
not restarted either. This avoids endless crash loops.

## Request logout

Start the session with `--control` to allow a logout request from another
program in the same private XDG_RUNTIME_DIR:

    pxde-session --config /path/to/session.json --run --control
    # From a terminal in that session:
    pxde-session --logout

This sends one local request to the session manager. It does not require
PXDE::Service or a panel. A successful command means the request was sent,
not that logout has finished. The session cancels pending restarts, stops
its direct autostart and component children, then stops the service and
window manager. SIGINT and SIGTERM still request the same shutdown.
The socket is removed when the session ends; a private lock file remains.
Only one control-enabled session can use a runtime directory at a time.
Use a separate private XDG_RUNTIME_DIR for tests and never use root.
Programs launched elsewhere or detached descendants are not managed by
this logout command. It does not ask applications to save documents.

## Add PXDE to the login screen

The source package includes share/xsessions/pxde.desktop. This is an X11
session entry, not a normal app launcher. Install the PXDE modules and
executables first, along with XFWM4. Check the login defaults without
starting any program:

    pxde-session --session --check

The login mode starts XFWM4, the shared service, the panel (with up to
three restarts), and XDG autostart. It enables logout control. A settings
file at ~/.config/pxde/session.json, or under XDG_CONFIG_HOME, overrides
these defaults. See examples/session.json. X11 must remain enabled.

The login mode sets XDG_CURRENT_DESKTOP=PXDE, XDG_SESSION_DESKTOP=pxde,
DESKTOP_SESSION=pxde and XDG_SESSION_TYPE=x11 for its children. It keeps
the display, X authority and D-Bus settings supplied by the login manager.
It requires a private XDG_RUNTIME_DIR from the login system.

Do not install the entry until you have tested PXDE on a private Xvfb
server. When ready, copy share/xsessions/pxde.desktop to the X11 session
folder used by your display manager (often /usr/share/xsessions). This
requires administrator permission on most systems. No ordinary make
install step changes that folder or selects PXDE as the default.

The login manager must be able to find the installed pxde-session,
pxde-service and pxde-panel programs and their Perl modules. If you use
Perlbrew or another private Perl install, the login environment may not
have your shell's PATH. Adjust Exec and TryExec to the absolute installed
session executable and arrange the required PATH or use absolute paths
in your settings. Check that the installed executable uses the correct
Perl interpreter. Do not run the session itself as root.

After installation, select PXDE from the login screen's session menu.
Log out with pxde-session --logout. Keep your existing desktop entry so
you can select it again. Remove only the PXDE entry to undo installation.
This has been designed for X11 login managers; actual login-screen
compatibility still needs testing. It is not a Wayland session.

## Try an independent PXDE desktop inside XFCE

Install Xephyr, xauth, xdpyinfo, dbus-run-session, mcookie and xterm. Install
PXDE::Service and PXDE::Panel from their releases first.
Build PXDE::Session, then run this from its source folder:

    sh tools/nested-session.sh

If display :100 is busy, use a different number and optional size:

    sh tools/nested-session.sh 101 1440x900

This opens a nested X11 window, with XFWM4, the service, the panel and a
test xterm. It keeps your current desktop running outside the window.
The helper creates private X authority, D-Bus, home, config and runtime
folders. It does not run your normal autostart files or change the login
screen. It retains your current PATH so Perlbrew executables can be found.
It asks SDL to use X11 and Mesa to use software rendering. Xephyr builds
without working OpenGL support may not be able to display the panel.

Use the command printed by the helper to log out from a second host
terminal. The helper closes Xephyr and removes the temporary folders once
PXDE exits. Check that the panel shows the test terminal, that new windows
can be opened and activated, and that the host desktop remains unchanged.
If you have the service-backed launcher installed, use it from the nested
terminal. This is a development test, not a security sandbox: programs
still run as your user and may access files outside the temporary home.
