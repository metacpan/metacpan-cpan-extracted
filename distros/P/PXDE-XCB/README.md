# PXDE::XCB

A small Linux-only Perl XS binding to libxcb, developed for PXDE.
It uses handwritten bindings and has no event loop or desktop policy.
It does not depend on Linux::Event or another Perl X11 binding.

## Install

```
cpanm PXDE::XCB
```

To install from a source checkout:

```
perl Makefile.PL
make
make test
make install
```

You need Perl 5.20 or newer, a C compiler, make, Perl development files,
and the system `libxcb.so.1` runtime library. The runtime package is
`libxcb1` on Debian/Ubuntu and `libxcb` on Fedora, Arch and Alpine.
Choose an installation prefix you can write to if you do not want a
system-wide Perl install (`perl Makefile.PL INSTALL_BASE=/your/path`).

XCB development packages, Python, pkg-config and xcb-proto are not needed.
Public headers are included, with upstream licenses and provenance in
`vendor/`. Installation does not download or compile libxcb. The linker
uses `-l:libxcb.so.1`, without the development `libxcb.so` symlink.
Configuration checks all required XCB symbols.

## Start

```perl
use PXDE::XCB;
my $x = PXDE::XCB->new;  # uses DISPLAY and normal X11 authentication
my $screen = $x->screen;
printf "Root %u: %dx%d\n", $screen->{root},
    $screen->{width_in_pixels}, $screen->{height_in_pixels};
$x->close;
```

Connections belong to one process and one Perl interpreter. Open a new
connection after fork or inside a new thread. Explicit close is idempotent;
otherwise destruction releases the connection. Do not close the borrowed
file descriptor yourself or read/write the X11 socket directly.

Connection setup and flush may block. This is not a fully nonblocking binding.
See the module POD for the public API and `TESTING.md` for validation.

## Atoms, properties and events

```perl
use PXDE::XCB qw(PROPERTY_CHANGE STRING);
my $x = PXDE::XCB->new;
my $window = $x->create_window($x->screen->{root}, 100, 50);
my $name = $x->intern_atom('_PXDE_EXAMPLE');
$x->select_input($window, PROPERTY_CHANGE);
$x->change_property($window, $name, STRING, 8, 'hello');
print $x->get_property($window, $name)->{value}, "\n";
while (my $event = $x->poll_event) {
    print "$event->{name}\n";
}
$x->destroy_window($window);
$x->close;
```

The binding also provides window trees, geometry, attributes, client messages,
and checked asynchronous replies. `request()` returns an object with `poll`,
`wait` and `discard`. Poll returns undef only while pending; completed results
separate replies, protocol errors and connection failures. Request objects keep
the connection alive until consumed or discarded. Explicit close cancels them.

Run `perl -Mblib examples/async.pl` for a finite batch, or
`perl -Mblib examples/watch-properties.pl` to watch root property changes.
Both accept an optional display name. Read the POD with
`perldoc lib/PXDE/XCB.pm`. It lists argument defaults, result fields, byte
formats, blocking behavior, and how to drain XCB's internal queues.
