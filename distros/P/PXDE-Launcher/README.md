# PXDE::Launcher

Find, search, and start Linux desktop apps from Perl. This library is part
of PXDE, but it does not need the PXDE panel.

## Requirements

Linux, X11, Perl 5.36 or newer, PXDE::DesktopEntry 0.001, PXDE::IconTheme
0.001, Linux::Event 0.120, and RmlUi 0.06 or newer. Install the PXDE
libraries from their GitHub repositories if they are not yet on CPAN.

## Build and test

    perl Makefile.PL
    make test

To run the graphical tests on your desktop:

    PXDE_LAUNCHER_TEST_WINDOW=1 make test

Or use a private X11 display:

    PXDE_LAUNCHER_TEST_WINDOW=1 LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a make test

## Try the launcher

    perl -Mblib examples/launcher.pl --theme Tango --terminal xfce4-terminal

Choose your installed icon theme. The default is hicolor. On XFCE, check
your current theme with:

    xfconf-query -c xsettings -p /Net/IconThemeName

Type to search. Click a category to narrow the list. Click an app or use
the Up and Down keys and press Enter. Escape hides the launcher. The
standalone example stays open after starting an app so you can test more
apps and the event loop can collect child exit status. It reports nonzero
exit codes and signals in your terminal. Escape or closing the window
ends the example. Add --hide-on-launch to restore the one-shot behavior.
The reusable window still hides on launch by default.
Add `--timing` to print the time spent in each startup step, in milliseconds.
It reports icon lookup, markup generation, native DOM creation and layout
separately, and tells you if batch icon lookup is available.
The app list uses batch icon lookup when available; it also works with
older PXDE::IconTheme versions.

The app list respects desktop file visibility rules. Search matches names,
descriptions, keywords, and categories. Apps can appear in more than one
category. PNG and SVG icons are supported. Missing icons show a placeholder.
The launcher does not run a shell to start apps.

## Use the library

    use v5.36;
    use PXDE::Launcher;
    use Linux::Event::Loop;
    my $loop = Linux::Event::Loop->new;
    my $launcher = PXDE::Launcher->new(loop => $loop, theme => 'Tango');
    say $_->name for $launcher->applications(query => 'editor');

To start an app, call launch with the desktop file ID. Keep the loop
running to collect the child's exit status. Terminal apps need a terminal
command prefix, for example ['xfce4-terminal', '--disable-server', '--execute'].

## Add a window to an existing application

    use PXDE::Launcher::Window;
    my $ui = PXDE::Launcher::Window->new(launcher => $launcher);
    $ui->show;

If RmlUi already has a native window, the launcher opens a second one.
The host must pump SDL events for all windows and update and draw each
visible window when needed. The launcher does not create its own loop
or thread. It can be hidden and shown again. Call watch to enable live desktop-file and icon-folder
updates, and call draw when needs_redraw is true and the window is visible.
Pass `defer_build => 1` to new if you will start the watches before show.
This avoids building the app list twice. Call refresh to rescan manually. Call close to destroy just the launcher.

See examples/launcher.pl for a Linux::Event driver using the shared
SDL event descriptor and a 50 ms fallback deadline. The descriptor
is only a readiness hint. SDL owns it; never read or close it yourself.

## Current limits

D-Bus activation is not yet supported. The launcher uses the Exec fallback
provided by PXDE::DesktopEntry. Apps without a usable Exec command may fail
to start. Icon theme selection is explicit. The standalone example watches desktop files and icon folders using
inotify, with no periodic scans. The search and selected app are kept
when possible. Icons whose paths change are refreshed; a file replaced
at the same path may remain in RmlUi's image cache until the window is
recreated. This is the first release of the launcher.

Run perldoc PXDE::Launcher and perldoc PXDE::Launcher::Window for method
guides.

MIT license. Copyright 2026 Joshua S. Day.

## Use the shared desktop service

Install PXDE::Service 0.001 or newer. Start the
service in a separate terminal:

```sh
pxde-service --icon-theme Tango --terminal xfce4-terminal
```

Run the launcher from its source tree:

```sh
perl -Mblib examples/launcher.pl --service --timing
```

Service mode reads the catalog and icon paths from the running service.
It does not scan desktop files or start local file watchers. Search
uses a local copy. Change events refresh that copy through IPC.
Launches go through the service; the window hides only on success.

The service chooses the icon theme and terminal. Without --service,
the example still uses standalone mode. If the service is unavailable,
the launcher reports an error rather than falling back silently.
After disconnect the old list remains visible but launches fail.
Compare --timing in both modes after starting the service.
When running in PXDE::Session, use the existing service rather than starting
a second one. Run the launcher from a terminal inside that session so it
inherits the correct display and runtime directory.
