package PXDE::XCB;
use 5.020;
use strict;
use warnings;
our $VERSION = '0.002';
use Exporter 'import';
our @EXPORT_OK = qw(PROPERTY_CHANGE STRUCTURE_NOTIFY SUBSTRUCTURE_NOTIFY
    FOCUS_CHANGE EXPOSURE ATOM CARDINAL STRING WINDOW REPLACE PREPEND APPEND);
use constant {
    PROPERTY_CHANGE => 1 << 22, STRUCTURE_NOTIFY => 1 << 17,
    SUBSTRUCTURE_NOTIFY => 1 << 19, FOCUS_CHANGE => 1 << 21,
    EXPOSURE => 1 << 15, ATOM => 4, CARDINAL => 6, STRING => 31, WINDOW => 33,
    REPLACE => 0, PREPEND => 1, APPEND => 2,
};
require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);
sub new {
    my ($class, %args) = @_;
    die "Unknown connection option: $_\n" for grep { $_ ne 'display' } keys %args;
    return $class->_connect($args{display});
}
sub CLONE_SKIP { 1 }

sub request {
    my ($self, $op, @args) = @_;
    if (defined($op) && $op eq 'intern_atom') {
        push @args, 0 if @args == 1;
    } elsif (defined($op) && $op eq 'get_property') {
        my @defaults = (undef, undef, 0, 0, 16384, 0);
        push @args, @defaults[@args .. $#defaults] if @args >= 2 && @args < 6;
    }
    my $sequence = $self->_request($op, @args);
    return bless { connection => $self, sequence => $sequence }, 'PXDE::XCB::Request';
}
sub _sync {
    my ($self, $op, @args) = @_;
    my $result = $self->request($op, @args)->wait;
    if ($result->{status} eq 'error') {
        my $e = $result->{error};
        die "X11 protocol error $e->{error_code} (request $e->{major_code}.$e->{minor_code}, resource $e->{resource_id})\n";
    }
    die "XCB connection has failed ($result->{connection_error})\n"
        if $result->{status} eq 'connection_error';
    return $result->{reply};
}
sub intern_atom { my $s = shift; $s->_sync('intern_atom', @_)->{atom} }
sub get_atom_name { my $s = shift; $s->_sync('get_atom_name', @_)->{name} }
sub get_property { my $s = shift; $s->_sync('get_property', @_) }
sub query_tree { my $s = shift; $s->_sync('query_tree', @_) }
sub get_geometry { my $s = shift; $s->_sync('get_geometry', @_) }
sub get_window_attributes { my $s = shift; $s->_sync('get_window_attributes', @_) }
sub change_property {
    my ($s, @a) = @_;
    push @a, 0 if @a == 5;
    push @a, 1 if @a == 6;
    $s->_change_property(@a);
}
sub send_client_message {
    my ($s, @a) = @_;
    push @a, 0 if @a == 5;
    push @a, 0 if @a == 6;
    $s->_send_client_message(@a);
}
sub poll_event { $_[0]->_poll_event(0) }
sub poll_queued_event { $_[0]->_poll_event(1) }

package PXDE::XCB::Request;
use strict;
use warnings;
sub CLONE_SKIP { 1 }
sub _take {
    my ($self, $wait) = @_;
    die "Request already consumed or discarded\n" if $self->{done};
    my $result = $self->{connection}->_reply($self->{sequence}, $wait);
    if (defined $result) { $self->{done} = 1; delete $self->{connection} }
    return $result;
}
sub poll { $_[0]->_take(0) }
sub wait { $_[0]->_take(1) }
sub discard {
    my ($self) = @_;
    return if $self->{done};
    $self->{connection}->_discard($self->{sequence});
    $self->{done} = 1;
    delete $self->{connection};
}
sub DESTROY {
    my ($self) = @_;
    local $@;
    eval { $self->discard } unless $self->{done};
}
package PXDE::XCB;
1;

__END__

=head1 NAME

PXDE::XCB - Small native XCB binding for Linux

=head1 SYNOPSIS

 use PXDE::XCB;
 my $x = PXDE::XCB->new(display => ':0');
 my $screen = $x->screen;
 print "$screen->{width_in_pixels} x $screen->{height_in_pixels}\n";
 $x->close;

=head1 CONNECTIONS

=head2 new(display => $name)

Connect to an X11 server. Omit display, or pass undef, to use DISPLAY.
An invalid display or failed connection throws an exception. Connection
setup may block. The selected screen comes from the display name.

=head2 close

Release the connection with xcb_disconnect. Calling close again is harmless.
Other operations on a closed connection throw an exception. Destruction also
releases an open connection, including when Perl unwinds after an exception.

=head2 has_error

Return XCB's connection error code, or zero if no failure has been detected.
This does not actively probe the server. A failure may be detected by later I/O.

=head2 file_descriptor

Return the borrowed connection descriptor for readiness monitoring. Do not
close it, change its flags, or read or write it directly. Only XCB may do I/O.

=head2 screen

Return a new hash reference containing C<number>, C<root>, C<width_in_pixels>,
C<height_in_pixels>, C<width_in_millimeters>, C<height_in_millimeters>,
C<root_depth>, C<root_visual>, C<black_pixel> and C<white_pixel>.
This is a copy of setup data. It is not updated when a display is resized.

=head2 flush

Send buffered requests. Returns a positive value on success and zero or a
negative value on failure. This may block under backpressure.

=head1 ATOMS AND PROPERTIES

=head2 intern_atom($name, $only_if_exists = 0)

Return the atom ID for a byte-string name, at most 65535 bytes. If
only_if_exists is 1, return zero when the atom does not exist. This waits
for a reply. Names are not automatically encoded as UTF-8.

=head2 get_atom_name($atom)

Return the atom's name as bytes. This waits for a reply.

=head2 get_property($window, $property, $type = 0, $offset = 0, $length = 16384, $delete = 0)

Return a hash with C<type>, C<format>, C<value>, C<value_len> and C<bytes_after>.
C<value> is a byte string. C<value_len> counts items of the returned format.
C<bytes_after> counts bytes left unread. Type zero accepts any property type.
A missing property has type and format zero and an empty value.

Offset and length are in four-byte units, even for format 8 or 16. Length
is capped at 1048576 units (4 MiB). Read larger properties in chunks. The
server deletes a property only when delete is 1, its type matches, and the
read reaches its end. This operation waits for a reply.

=head2 change_property($window, $property, $type, $format, $bytes, $mode = REPLACE, $checked = 1)

Write bytes with format 8, 16 or 32. Byte length must be a multiple of the
item size. For 16-bit values use C<pack('S*', @values)>; for 32-bit values use
C<pack('L*', @values)>. These use native byte order and fixed-width items.
Do not use C<pack('J*', ...)> or C<pack('L!*', ...)> for X11 format 32.
Use C<unpack> with the same templates to read values back. Format 8 accepts
arbitrary bytes, including NUL. Encode text yourself, for example with Encode.

Mode is REPLACE (0), PREPEND (1), or APPEND (2). Each call is limited to
4 MiB and the server's maximum request size, whichever is smaller. Use
smaller append chunks for large properties. The binding does not split them.

Checked writes wait for the server and throw on protocol errors. Pass checked
0 to send without a roundtrip; protocol errors then appear in the event
queue. Request submission and querying the server's size limit may block.

=head2 delete_property($window, $property)

Delete a property. This is a checked operation and may wait.

=head1 WINDOW INFORMATION

=head2 query_tree($window)

Wait for and return a hash with C<root>, C<parent>, and C<children> (an array
reference of window IDs).

=head2 get_geometry($drawable)

Wait for and return C<root>, C<depth>, C<x>, C<y>, C<width>, C<height>, and
C<border_width>. Coordinates are signed. The drawable may be a window or pixmap.

=head2 get_window_attributes($window)

Wait for and return C<visual>, C<class>, C<map_state>, C<override_redirect>,
C<all_event_masks>, C<your_event_mask>, C<do_not_propagate_mask>, C<colormap>,
C<backing_store>, C<backing_planes>, C<backing_pixel>, C<save_under>,
C<map_is_installed>, C<bit_gravity> and C<win_gravity>.

=head2 create_window($parent, $width, $height)

Create a simple unmapped InputOutput child at (0,0), inheriting depth and
visual from its parent, with no border. Return its ID. Dimensions must be
1..65535. This checked helper is useful for small clients and tests; it is
not a full window-creation interface. The server owns the resource. Closing
the connection destroys windows it created.

=head2 destroy_window($window)

Destroy a window with a checked request. A later request for that window may
fail: always handle errors because other clients can destroy windows too.

=head1 EVENTS

=head2 select_input($window, $mask)

Replace this connection's event mask for a window. OR masks together to
subscribe to several kinds of events. This checked operation may wait.
It does not change another client's subscription.

=head2 poll_event

Return one event hash, or undef if no event is available. Read already
available socket data without waiting for new data. A detected connection
failure throws. The function may queue replies while it reads events.

=head2 poll_queued_event

Return one event already buffered inside XCB, or undef. This does not read
the socket. Check this queue before sleeping on descriptor readiness.

Every event has C<name>, C<type> (opcode without the synthetic bit),
C<synthetic> (0 or 1), C<sequence> (16-bit wire value), C<full_sequence>
(XCB's 32-bit value), and C<raw> (a copy of the first 32 wire bytes).
KeymapNotify does not have a wire sequence; for that unsupported event,
ignore the common sequence field. The raw bytes remain available.

Decoded events and their extra fields are:

=over 4

=item PropertyNotify

window, atom, time, state (0 = new value, 1 = deleted).

=item ClientMessage

window, message_type (atom), format, data (20 native-order bytes).

=item ConfigureNotify

event, window, x, y, width, height, border_width, above_sibling, override_redirect.

=item CreateNotify

parent, window, x, y, width, height, border_width, override_redirect.

=item DestroyNotify

event, window.

=item MapNotify / UnmapNotify

event, window; MapNotify adds override_redirect; UnmapNotify adds from_configure.

=item ReparentNotify

event, window, parent, x, y, override_redirect.

=item FocusIn / FocusOut

event, detail, mode.

=item Expose

window, x, y, width, height, count.

=item Error

error_code, major_code, minor_code, resource_id, sequence, full_sequence.
These are protocol errors from unchecked requests. Checked reply errors
are returned to their request; checked write errors throw an exception.

=item Unknown

Unsupported core and extension events keep the common fields and raw bytes.
Generic extension events also provide extension, event_type and extra
(the copied payload following the first 32 bytes). XCB's added full_sequence
word is not included in raw or extra. Extension payloads are not decoded.

=back

=head2 send_client_message($destination, $window, $type, $format, $bytes, $mask = 0, $propagate = 0)

Send a checked client message. Destination is the window used for routing;
window is the ID carried inside the message. Type is an atom. Format must
be 8, 16 or 32; bytes must contain exactly 20 bytes. For five 32-bit values,
use C<pack('L5', @values)>. Mask and propagate control normal X11 routing.
The receiver sees C<synthetic = 1>. This does not implement EWMH policy.

=head1 ASYNCHRONOUS REPLIES

=head2 request($operation, @arguments)

Submit a request and return a PXDE::XCB::Request object. Supported operations:
C<intern_atom>, C<get_atom_name>, C<get_property>, C<query_tree>,
C<get_geometry>, C<get_window_attributes>. Arguments and defaults are the
same as the synchronous methods. The request keeps its connection alive.

 my $a = $x->request('intern_atom', '_NET_CLIENT_LIST');
 my $b = $x->request('query_tree', $x->screen->{root});
 $x->flush;
 # Later, poll both requests. Replies can be collected in either order.
 my $result = $a->poll;

No reply wait happens during submission, but XCB may block when sending
under backpressure. Flush explicitly after submitting a batch. All replies
are checked; protocol errors go to the matching request.

=head2 $request->poll

Return undef while pending. Otherwise consume the request and return one of:

 { status => 'reply', reply => { ... } }
 { status => 'error', error => {
     error_code => ..., major_code => ..., minor_code => ...,
     resource_id => ..., sequence => ..., full_sequence => ...
 } }
 { status => 'connection_error', connection_error => ... }

The reply hash matches the synchronous return, except intern_atom returns
C<{ atom =E<gt> $id }> and get_atom_name returns C<{ name =E<gt> $bytes }>.
A zero atom or empty property is still a successful reply. Poll does not
wait for new data. Invalid usage and use after explicit close throw.

=head2 $request->wait

Wait until this request completes, then return the same result shape as
poll. This is the explicit blocking alternative.

=head2 $request->discard

Stop waiting and tell XCB to discard the reply. Repeated discard is harmless.
Discard does not undo a request already sent to the server. Destroying an
unfinished request discards it automatically. Poll or wait after completion
or discard throws. Explicit connection close cancels all outstanding native
state; request objects then reject use. Requests cannot cross forks or threads.

Cookies are private implementation details. Treat request objects as opaque.
The binding tracks each cookie and its decoder until consumption or discard.
It uses XCB's public 32-bit cookie APIs and caps submissions to fewer than
2^29 per connection to avoid ambiguous sequence rollover. Reconnect when
that limit is reached. Crossing the 16-bit wire sequence boundary is supported.

=head1 EVENT-LOOP INTEGRATION

Watch file_descriptor for readability. Flush outgoing batches, drain events,
and poll pending replies before sleeping. XCB may buffer events while reading
replies, and replies while reading events. Recheck the queued-event API after
polling replies. Socket readiness alone is not enough. Use a processing budget
so a busy X11 server does not starve other work.

The examples directory has a finite batch example and a select-based property
watcher. Adapt the same readiness pattern to Linux::Event or another loop;
this distribution does not own or run that loop.

=head1 BLOCKING AND ERRORS

Connection setup, synchronous reply methods, request wait, checked writes,
request submission under backpressure, maximum-size negotiation, and flush
may block. Event polling and reply polling do not wait for new input.

Synchronous protocol failures throw. Asynchronous failures have explicit
result states. No callbacks run inside the native binding. Native replies,
events and errors are freed through Perl's unwind stack, including when
reply decoding throws. Returned hashes and byte strings are independent copies.

IDs and masks must be plain unsigned decimal integers in 0..4294967295;
booleans must be 0 or 1. Native string arguments must be plain byte scalars.
References, tied/magical scalar inputs, out-of-range values and wide character
strings are rejected. Validate numeric array elements before packing them,
since Perl's pack can truncate values before this binding receives the bytes.

=head1 CONSTANTS

Nothing is exported by default. Optional constants: PROPERTY_CHANGE,
STRUCTURE_NOTIFY, SUBSTRUCTURE_NOTIFY, FOCUS_CHANGE, EXPOSURE, ATOM, CARDINAL,
STRING, WINDOW, REPLACE, PREPEND, APPEND. Other core masks and atom IDs may
be passed numerically; this is deliberately a small set.

=head1 OWNERSHIP

Native pointers are never returned to Perl. Connections are held in private
XS magic; copied Perl references share one connection. Changing an object's
blessing does not remove its native cleanup.

Every operation, including close, rejects connections inherited through fork.
Open a new connection in the child. When an inherited object is destroyed in
the child, only its copied descriptor is closed. Inherited libxcb heap memory
is left for process exit, because entering inherited mutexes is unsafe. Close
before fork when the child will be long-lived and does not need this copy.

Connections cannot be cloned into ithreads (CLONE_SKIP). Each thread must
open its own. Internal magic also clears native state during interpreter
cloning as a second safeguard. Never share a connection between interpreters.

=head1 REQUIREMENTS

Linux, Perl 5.20 or later, a Perl XS build toolchain, and libxcb.so.1 with the
required public symbols. Bundled headers come from upstream 1.17.0. That is
not a claim that runtime 1.17.0 is required. See vendor/README.md for provenance
and TESTING.md for tested runtimes. No XCB development package is needed.

=head1 LICENSE

Copyright (c) 2026 Joshua S. Day. This binding uses the MIT license.
Bundled XCB headers retain their upstream licenses in the vendor directory.

=cut
