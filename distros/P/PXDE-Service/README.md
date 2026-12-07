# PXDE::Service

PXDE::Service is a shared desktop service for PXDE. It runs as the desktop user
and helps desktop programs share work. It uses Linux::Event and a local Unix
socket. No X11 server or graphical library is needed for headless use.

## Build and test

You need Linux, Perl 5.36 or newer, Linux::Event 0.120 or newer, PXDE::DesktopEntry 0.001 or newer, and PXDE::IconTheme 0.002 or newer.
If the PXDE dependencies are not yet on CPAN, install their required versions from GitHub first.

```sh
perl Makefile.PL
make
make test
```

Run the tests as a normal user, not root. The socket tests use private temporary
directories. They do not touch your desktop session.

## Start the service

```sh
perl -Mblib bin/pxde-service
```

The service runs in the foreground. Press Ctrl+C to stop it, or send SIGTERM.
It listens at `$XDG_RUNTIME_DIR/pxde-service.sock`. The runtime directory must
already exist, belong to you, and have mode 0700. Use `--runtime-dir DIR` for
an isolated test. Do not start the service with sudo.

The socket has mode 0600. The service checks each client's Linux user ID.
It accepts at most 32 clients. A lock prevents a second service from using
the same endpoint. The lock file stays in the runtime directory; this is
normal. A socket left by a crash is removed only when a connection attempt
shows it is no longer listening.

## Protocol

A four-byte unsigned big-endian length comes before each UTF-8 JSON object.
The maximum payload is 2 MiB. The service closes a connection if the frame
or request is invalid, or if output builds up past the queue watermark.

The first request is:

```json
{"v":1,"type":"request","id":1,"method":"ping","args":[]}
```

The reply has the same ID:

```json
{"v":1,"type":"result","id":1,"status":"ok","value":{"pong":true,"version":"0.001"}}
```

Unknown methods and bad arguments return an error reply. The client supports request timers and event subscriptions.

## Connect from an application

```perl
use v5.36;
use Linux::Event::Loop;
use PXDE::Service::Client;

my $loop = Linux::Event::Loop->new;
my $client = PXDE::Service::Client->new(
    loop => $loop,
    on_ready => sub ($c) {
        $c->ping(sub ($c, $reply) {
            say $reply->{status};
            $c->close;
        });
    },
    on_close => sub ($c) { $loop->stop },
);
$loop->run if $client->state eq 'connecting' || $client->state eq 'ready';
```

Run the service first. The client connects and sends requests without
waiting for the replies. You can send up to 64 requests at once.
The default timeout is 10 seconds per request. A lost connection or
timeout reports unknown results for all unanswered requests. Do not
automatically retry them; they may have already taken effect.

Use `$client->subscribe('service.status')` to receive events through
`on_event`. A subscription starts when the server processes the request.
The server can publish events using `$server->publish('service.status', $value)`.
This topic is for testing the subscription system. Other topics report
application, icon and desktop changes. Clients cannot publish events.
Subscriptions end when the connection closes.

## Shared applications

The service loads the desktop-entry catalog at startup and keeps a
sorted list of visible applications in memory. One set of file watches
keeps it up to date. Searches and category requests do not read desktop
files again.

Subscribe to `applications.changed` before requesting the first list.
Use these client methods when the connection is ready:

```perl
$client->subscribe('applications.changed');
$client->applications('', '', 0, 256, sub ($c, $reply) {
    return unless $reply->{status} eq 'ok';
    say $_->{name} for @{$reply->{value}{applications}};
});
$client->categories;
```

The list arguments are search text, category ID, offset and page size.
Use empty strings for all applications and all categories. The default
page size is 256. A list reply has applications, total, offset, revision
and live. Each record includes its desktop ID, name, description,
icon name, categories, menu groups, keywords and terminal flag.

For larger lists, request the next offset until you reach total. If
the revision changes between pages, start again at zero. Change events
include added, removed and updated IDs and a new revision. A reset
event means reload the list. If live is false, the catalog is no longer
being watched; its last known list may be stale.

## Shared icons

The service warms its icon path cache with application icons before it
starts listening. It watches icon theme directories and clears the cache
when icons change. Only filenames are shared; each application still
renders its own images.

Set the theme and icon size when starting the service:

```sh
perl -Mblib bin/pxde-service --icon-theme Tango --icon-size 32
```

The defaults are hicolor and 32 pixels. The service supports PNG and SVG.
It does not yet read desktop theme settings or switch themes at runtime.

```perl
$client->subscribe('icons.changed');
$client->icons(['folder', 'utilities-terminal'], sub ($c, $reply) {
    return unless $reply->{status} eq 'ok';
    my $paths = $reply->{value}{paths};
    say $paths->{folder} // 'Not found';
});
$client->icon_info;
```

Each lookup accepts up to 256 names. Results contain theme, size,
revision, live and paths. Missing icons return null. The service caches
up to 4096 named hits or misses. Absolute icon filenames are checked
on each request; they are not watched. When the cache reaches its limit
it is cleared to keep memory use bounded.

After an icons.changed event, clients should request paths again.
If live is false, monitoring stopped and requests use fresh lookups.
Warming and invalidation run in the service loop;
large themes may briefly delay requests.

## Launch applications

Set the terminal program when starting the service if you need terminal
applications. The default is xterm. XFCE users can use:

```sh
perl -Mblib bin/pxde-service --icon-theme Tango --terminal xfce4-terminal
```

The service launches visible applications by desktop ID. It uses the
desktop entry's Exec command, not a shell command supplied by a client.
D-Bus activation uses Exec fallback for now.

```perl
$client->subscribe('applications.exited');
$client->launch('example.desktop', {}, sub ($c, $reply) {
    return unless $reply->{status} eq 'ok';
    say $reply->{value}{pid};
});
$client->running;
```

The options may include files (absolute paths), urls, or action (a
desktop action ID). The terminal command and environment are set on the
service, not by clients. A launch reply includes a launch ID and PID.
Up to 256 direct children are tracked at once. Exit events contain
the launch ID, desktop ID, PID, exit code and signal.

Closing the launcher window or its IPC connection does not stop an
application. Stopping the service does not send signals to apps.
Linux::Event reaps direct children during normal service operation.
Apps can start other processes or hand work to an existing instance,
so this is not a list of all desktop windows or all running apps.

Child input and output go to /dev/null rather than an IPC pipe.
This avoids tying child output to a short-lived launcher. It also
means application stderr is not collected by this version.

## X11 desktop state

Install PXDE::X11 0.004 (and its PXDE::XCB dependency) to use X11.
The executable enables X11 when DISPLAY is set. Use --no-x11 for a
headless service, or --x11 --display :1 to select a display explicitly.
The embedded server API enables X11 only with x11 => 1.

One private X11 worker handles all window and workspace monitoring.
The service loop does not make blocking X11 calls.

```perl
$client->subscribe('desktop.changed');
$client->desktop_snapshot(0, 128, sub ($c, $reply) {
    return unless $reply->{status} eq 'ok';
    my $state = $reply->{value};
    return unless $state->{state} eq 'ready';
    say $_->{title} for @{$state->{windows}};
});
```

Snapshots contain window data (including optional small window icons),
workspace information, active window, revision, total and offset.
Fetch additional pages if needed. If the revision changes, start again.
Events contain the new revision and state, not the entire window list.

Use activate_window, minimize_window, close_window, switch_workspace
and move_window to send control requests. A sent result only means the
X server accepted the request. Watch the next snapshot to confirm changes.
A worker failure clears the desktop snapshot and leaves other service
functions available. Restart the service to start a new worker.
On shutdown the executable waits for the X11 worker to be reaped,
but not for launched desktop applications.

## What comes next

The service already keeps one application catalog and set of file watchers.
It now also maintains a shared icon cache. It can now launch applications and track their direct child processes. It also owns one PXDE::X11 client per desktop service instead of
one per panel or launcher. That client will still run its X11 worker in a
separate process, so a blocked X11 request cannot stop the main service loop.

The launcher and panel both have optional service-backed modes. PXDE::Session
can start and supervise the service as part of a desktop session.

## Measure service overhead

Run this from the service source tree after make:

```sh
perl -Mblib tools/benchmark.pl --icon-theme Tango --seconds 10
```

The tool starts a separate service in a private temporary runtime directory.
It does not stop or replace your running service. It measures time to the
first successful ping, time to X11 readiness, and memory and CPU use of the
service and its worker. Use --no-x11 for a comparison without the worker.
The tool shuts down its own service when it finishes.

RSS is resident memory. PSS divides shared memory among the processes that
use it; total PSS is a better estimate of the memory cost than adding RSS.
CPU percent is measured against one CPU core during the sample, not the
whole machine. Zero CPU ticks means no measurable CPU use during the sample,
not proof of absolutely zero work. Desktop activity can affect the result.
The benchmark uses Linux /proc and is not part of normal service operation.
It does not measure the panel or launcher processes themselves.

## License

MIT. See LICENSE.

## Start under a session supervisor

Pass `--notify-ready` to write one line, `PXDE-SERVICE-READY 1`, to
standard output after the Unix listener is ready. The line is flushed
immediately. It does not mean that the X11 worker has finished starting.
Use the client ping and desktop.info requests, and desktop.changed events,
to check those stages. Normal startup does not write this notification.
