# PXDE

[![CI](https://github.com/haxmeister/perl-PXDE/actions/workflows/ci.yml/badge.svg)](https://github.com/haxmeister/perl-PXDE/actions/workflows/ci.yml)

PXDE is a Linux desktop environment for X11, written mainly in Perl.
Its goal is to provide a simple, fast desktop with small, reusable parts.

## Install PXDE

You need Linux and Perl 5.36 or newer. A full desktop needs X11, XFWM4,
OpenGL, a user D-Bus session, and the native libraries used by the Perl
modules. You may need a compiler and other build tools to install the native
libraries.

    cpanm PXDE

If you already have PXDE installed, run `cpanm 'PXDE@0.002'` to get
this release.

This installs the Perl parts of the desktop. CPAN does not install your
system packages. Use your Linux distribution's package manager for
missing system tools and libraries. Do not run the desktop itself as root.

## Check your installation

    pxde --version
    pxde --components
    pxde --doctor

The component list shows the version you have and the version you need.
Doctor checks that Perl can load each module and find the main programs.
It also checks settings passed to programs when you log in. WARN means an optional tool or login setting
is missing; ERROR means a required module or program is missing or broken.
Doctor returns a nonzero exit status if a required check fails. It does
not open a window or prove that your graphics driver works.

## Set up the desktop

    pxde --setup
    pxde --session --check

Setup writes session.json and pxde.desktop under
$XDG_CONFIG_HOME/pxde (or ~/.config/pxde). Existing files are kept.
The settings use XFWM4, the shared service, and the panel. They also let
apps start at login (autostart). Setup saves full program paths when it
can find them. This helps if you use Perlbrew.
Review the files before using them. Setup does not change your login
manager, install system packages, or start the desktop.

The session preview prints settings without starting anything.
Do not start PXDE on a display already managed by XFCE or another
window manager. Test first in a private X display.

## Try PXDE inside your current desktop

From a GitHub checkout of PXDE, with the required Perl modules installed,
run:

    ./tools/nested-session.sh

For a different display number and window size:

    ./tools/nested-session.sh 101 1600x900

Install Xephyr, xauth, xdpyinfo, mcookie, dbus-run-session and xterm first
if they are missing. The helper starts XFWM4, PXDE::Service, PXDE::Panel
and a test terminal on a private X11 display with its own D-Bus session.
It uses a temporary home and settings folder instead of your normal login
files. It uses Tango icons and software OpenGL rendering for testing.
Run `pxde-session --logout` in the nested terminal to stop the desktop.
The helper also prints a logout command for your normal desktop terminal.
The temporary folders are removed when the helper exits.
The launcher is not yet part of the panel. To test it separately, run
`perl -Mblib examples/launcher.pl --service` from a built PXDE::Launcher
source folder, using the terminal inside Xephyr. Use the full path to
that source folder because Xephyr uses a temporary home folder.

This tool keeps test settings separate. Apps still run as your user and
can access your files. It is not a security sandbox. It is available
in the GitHub repository only, not in the CPAN archive or installed
commands. Your existing desktop and system login settings are unchanged.

## Log in and out

To add PXDE to a graphical login screen, copy the generated
pxde.desktop file into the X11 session directory used by your login
manager (often /usr/share/xsessions). This step is manual and may
need administrator permission. Keep your existing desktop entry.

The login manager must be able to run your installed Perl and find the
PXDE modules. Setup uses the absolute path to pxde and
the command adds its own program folder and Perl folder to PATH.
If you use extra Perl library paths, make them available to the login
environment too. Paths with spaces or special characters need a
manually written session entry. Actual display manager login still
needs testing.

Select PXDE at login, or run pxde --session on a fresh X11 display.
Use pxde --logout from a terminal inside PXDE to request shutdown.
This stops managed children; it does not ask apps to save documents.
The launcher is available as a library and source-tree example for
now. A launcher button and desktop background manager are future work.

## Components

| Project | Minimum | Purpose |
| --- | --- | --- |
| [PXDE::XCB](https://github.com/haxmeister/perl-PXDE-XCB) | 0.002 | Native XCB bindings |
| [PXDE::X11](https://github.com/haxmeister/perl-PXDE-X11) | 0.004 | X11 desktop integration |
| [PXDE::DesktopEntry](https://github.com/haxmeister/perl-PXDE-DesktopEntry) | 0.001 | Read desktop app entries |
| [PXDE::IconTheme](https://github.com/haxmeister/perl-PXDE-IconTheme) | 0.002 | Find icon files |
| [PXDE::Service](https://github.com/haxmeister/perl-PXDE-Service) | 0.001 | Share app lists, icons and X11 state |
| [PXDE::Panel](https://github.com/haxmeister/PXDE-Panel) | 0.01 | Taskbar, workspaces and clock |
| [PXDE::Launcher](https://github.com/haxmeister/perl-PXDE-Launcher) | 0.001 | Find and launch apps |
| [PXDE::Session](https://github.com/haxmeister/perl-PXDE-Session) | 0.001 | Start and supervise the desktop |

PXDE uses Linux::Event 0.121 or newer for events and RmlUi 0.06 or
newer with SDL3 and OpenGL for its user interface. Each component is
also available separately.

## Build and test

    cpanm --installdeps .
    perl Makefile.PL
    make
    make test

The tests use private folders and do not start your desktop.
Run `perldoc PXDE` for help with PXDE and `perldoc PXDE::Setup` for
the Perl setup methods.

To build the release archive from a clean source checkout:

    make distcheck
    make disttest
    make dist

Use PXDE-0.002.tar.gz for both GitHub and CPAN. The Xephyr helper is
left out of this archive on purpose.

## Namespace policy

The PXDE and PXDE::* names are intended for official PXDE components.
Please open an issue to discuss new modules under this namespace before
publishing to CPAN. This is a project convention, not a claim of PAUSE
permissions for every package name.

## License

MIT. See [LICENSE](LICENSE).
