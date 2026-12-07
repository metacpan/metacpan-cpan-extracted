# PXDE::X11

Watch and control windows and workspaces on an X11 desktop. PXDE::X11
uses the existing window manager, such as XFWM4. It is not a window manager.

## Install

Requires Linux, Perl 5.36 or newer, Linux::Event 0.120 and PXDE::XCB 0.001.
Install those modules first. If the required releases are not on CPAN yet,
use their GitHub main branches. Then build and install:

```sh
perl Makefile.PL
make
make test
make install
```

Xvfb is optional for ordinary use. Install it for the full test suite.

## Use from an application

Use PXDE::X11::Client for graphical applications. It starts a worker
process that talks to X11, so slow X11 operations do not stop the UI loop.

```perl
use v5.36;
use Linux::Event::Loop;
use PXDE::X11::Client;

my $loop = Linux::Event::Loop->new;
my $desktop = PXDE::X11::Client->new(
    loop => $loop,
    on_change => sub ($client, $state) {
        say scalar(@{$state->{windows}}), " windows";
        say "Workspace: ", $state->{current_workspace} // 'unknown';
    },
    on_result => sub ($client, $result) {
        say "$result->{id}: $result->{status}";
    },
    on_error => sub ($client, $error) { warn $error },
    on_exit => sub ($client, $status) { $loop->stop },
);
$SIG{INT} = sub { $desktop->close };
$loop->run;
```

The first snapshot means the client is ready. Read the cached state using
snapshot. Send requests with activate_window, minimize_window, close_window,
switch_workspace and move_window. They return request IDs, not confirmation
that the window manager acted. The on_result callback reports delivery,
errors or an unknown outcome; later snapshots show actual changes.
Workspace numbers start at zero.

Closing the client does not wait for the worker. Keep running the loop
until on_exit fires. If the worker fails, its cache is cleared. Create a
new client after exit to reconnect. Requests are never replayed automatically.

## Application icons

Since 0.002, each window snapshot has an optional icon hash containing
width, height and rgba_base64. Decode the latter with MIME::Base64 to get
straight-alpha, row-major RGBA bytes. Icons are reduced to at most 24 by
24 pixels and cached until changed or removed. Missing or invalid icons
are undef. The property read is limited to 1 MiB and icons are considered
for at most 512 managed windows. Icon-theme and legacy pixmap lookup are
not performed.

## Try it on your desktop

```sh
perl -Mblib examples/watch-worker.pl
```

Open and close applications, switch workspaces and change focus. The example
prints JSON snapshots and the worker PID. Press Ctrl+C to stop.

The direct monitor and control examples are useful for diagnostics:

```sh
perl -Mblib examples/watch-desktop.pl
perl -Mblib examples/desktop-control.pl list
perl -Mblib examples/desktop-control.pl switch 1
perl -Mblib examples/desktop-control.pl activate XID
perl -Mblib examples/desktop-control.pl minimize XID
perl -Mblib examples/desktop-control.pl move XID 0
perl -Mblib examples/desktop-control.pl close XID
```

Replace XID with a decimal window ID from the list. Use an unused window
for close testing. Set DISPLAY to select a different display.

## Testing

With Xvfb installed, make test starts private test servers automatically.
Without it, the module-load and icon decoder tests still run. To require integration tests:

```sh
PXDE_X11_REQUIRE_XVFB=1 make test
prove -b xt/worker-stress.t
# From the Git repository:
sh maint/test-dist.sh
```

PXDE_X11_XVFB can point to a private Xvfb binary. PXDE_X11_TEST_DISPLAY
overrides automatic startup only if explicitly set; use it ONLY with a
disposable X server, never your live desktop. The tests modify root properties.

The stress test exercises repeated worker startup/shutdown, request IDs,
live changes, reference lifetimes, descriptor counts and loop resources.
Increase PXDE_X11_STRESS_CYCLES or PXDE_X11_STRESS_REQUESTS for longer runs.
RSS samples are supplementary, not proof of memory safety.
With Valgrind installed, run the following after make in the Git repository:

```sh
sh maint/test-memory.sh
```

This instruments the parent and its Perl workers, with no project-specific
suppressions. Xvfb is not instrumented. Definite and indirect leaks and
invalid memory accesses fail the check. The default Valgrind workload is
smaller than the ordinary stress run.

## Design and documentation

PXDE::X11 is the direct monitor/controller. It uses Linux::Event readiness
notifications and PXDE::XCB, with asynchronous property reads. Checked
X11 operations can block. PXDE::X11::Client uses a separate Perl process
and private Unix socket with bounded length-prefixed JSON messages. There
is no shared system daemon, periodic desktop polling, or automatic restart.

See perldoc PXDE::X11::Client for the application API and perldoc PXDE::X11
for the direct API. Internal IPC and worker modules are not public APIs.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to help. Report security
problems privately as described in [SECURITY.md](SECURITY.md).

## License

PXDE::X11 is released under the [MIT License](LICENSE).
