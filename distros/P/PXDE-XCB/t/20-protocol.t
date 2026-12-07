use strict;
use warnings;
use Test::More;
use Time::HiRes qw(time sleep);
use lib 't';
use Server;
use PXDE::XCB;
my $server = Server->start;
my $x = PXDE::XCB->new(display => $server->display);
my $root = $x->screen->{root};
my $atom = $x->intern_atom('_PXDE_TEST');
ok($atom, 'intern atom');
is($x->get_atom_name($atom), '_PXDE_TEST', 'atom name');
is($x->intern_atom('_PXDE_DOES_NOT_EXIST', 1), 0, 'only-if-exists');
my $win = $x->create_window($root, 123, 45);
ok(grep($_ == $win, @{$x->query_tree($root)->{children}}), 'tree contains window');
is($x->query_tree($win)->{parent}, $root, 'parent');
is($x->get_geometry($win)->{width}, 123, 'geometry width');
is($x->get_geometry($win)->{height}, 45, 'geometry height');
is($x->get_window_attributes($win)->{map_state}, 0, 'unmapped');
$x->select_input($win, (1<<22) | (1<<17));
is($x->get_window_attributes($win)->{your_event_mask}, (1<<22) | (1<<17), 'event masks');
for my $format (8, 16, 32) {
    my $value = $format == 8 ? "abc\0\xff" : $format == 16
        ? pack('S*', 0, 256, 65535) : pack('L*', 0, 2147483648, 4294967295);
    $x->change_property($win, $atom, $atom, $format, $value);
    my $p = $x->get_property($win, $atom);
    is($p->{format}, $format, 'format');
    is($p->{type}, $atom, 'property type');
    is($p->{value}, $value, 'property bytes round-trip');
    is($p->{value_len}, length($value)/($format/8), 'element count');
    is($p->{bytes_after}, 0, 'complete property');
}
$x->change_property($win, $atom, $atom, 8, 'abcdefgh');
my $partial = $x->get_property($win, $atom, 0, 0, 1);
is($partial->{value}, 'abcd', 'partial read');
is($partial->{bytes_after}, 4, 'remaining bytes');
is($x->get_property($win, $atom, 0, 1, 1)->{value}, 'efgh', 'offset is 32-bit units');
$x->change_property($win, $atom, $atom, 8, 'ij', 2);
is($x->get_property($win, $atom)->{value}, 'abcdefghij', 'append');
$x->change_property($win, $atom, $atom, 8, '00', 1);
is($x->get_property($win, $atom)->{value}, '00abcdefghij', 'prepend');
$x->delete_property($win, $atom);
is($x->get_property($win, $atom)->{format}, 0, 'missing property');
my @events;
while (my $e = $x->poll_queued_event) { push @events, $e }
ok(@events >= 6, 'synchronous roundtrips left internally queued events');
ok(!grep($_->{synthetic}, @events), 'ordinary property events');
is($events[0]{name}, 'PropertyNotify', 'property decoded');
is($events[0]{atom}, $atom, 'event atom');
is(length($events[0]{raw}), 32, 'raw copy retained');
my $bytes = pack('L5', 1, 2, 3, 0x80000000, 0xffffffff);
$x->send_client_message($win, $win, $atom, 32, $bytes);
my $event = $x->poll_event;
is($event->{name}, 'ClientMessage', 'client message decoded');
ok($event->{synthetic}, 'synthetic bit preserved');
is($event->{data}, $bytes, 'client message bytes');
is($event->{message_type}, $atom, 'client message atom');
is($event->{format}, 32, 'client message format');

# Poll before flushing must not confuse not-ready with failure.
my $pending = $x->request('intern_atom', '_PXDE_ASYNC');
is($pending->poll, undef, 'not ready before flush');
$x->flush;
my $deadline = time + 5;
my $result;
until ($result = $pending->poll) { die 'reply timeout' if time > $deadline; sleep 0.001 }
is($result->{status}, 'reply', 'async completed');
ok($result->{reply}{atom}, 'async atom');
eval { $pending->poll };
like($@, qr/already consumed/, 'reply is single-use');
my @pending = map { $x->request('intern_atom', "_PXDE_MANY_$_") } 1..100;
$x->flush;
my @results = map { $_->wait } reverse @pending;
is(scalar(grep { $_->{status} eq 'reply' } @results), 100, 'out-of-order collection');
my $discard = $x->request('intern_atom', '_PXDE_DISCARD');
$discard->discard; $discard->discard;
eval { $discard->wait };
like($@, qr/discarded/, 'discard idempotent; wait forbidden');
for (1..50) { my $unused = $x->request('query_tree', $root) }
is($x->get_geometry($root)->{width}, 800, 'automatic discard leaves connection usable');
my $error = $x->request('get_geometry', 0)->wait;
is($error->{status}, 'error', 'protocol failure differs from pending');
is($error->{error}{error_code}, 9, 'BadDrawable');
eval { $x->get_geometry(0) };
like($@, qr/protocol error 9/, 'sync error throws');
eval { $x->change_property(0, $atom, $atom, 8, 'bad') };
like($@, qr/protocol error 3/, 'checked void request throws BadWindow');
$x->change_property(0, $atom, $atom, 8, 'bad', 0, 0);
$x->get_geometry($root); # roundtrip makes unchecked error available
my $err_event = $x->poll_event;
is($err_event->{name}, 'Error', 'unchecked error delivered as event');
is($err_event->{error_code}, 3, 'error event code');

for my $case (
    [sub { $x->get_geometry(-1) }, qr/range/],
    [sub { $x->get_geometry(4294967296) }, qr/range/],
    [sub { $x->get_geometry(1.5) }, qr/range/],
    [sub { $x->get_geometry([]) }, qr/plain/],
    [sub { $x->intern_atom('x' x 65536) }, qr/65535/],
    [sub { $x->change_property($win, $atom, $atom, 7, '') }, qr/format/],
    [sub { $x->change_property($win, $atom, $atom, 16, 'a') }, qr/multiple/],
    [sub { $x->change_property($win, $atom, $atom, 32, 'abc') }, qr/multiple/],
    [sub { $x->change_property($win, $atom, $atom, 8, "\x{100}") }, qr/Wide character/],
    [sub { $x->get_property($win, $atom, 0, 0, 1048577) }, qr/4 MiB/],
    [sub { $x->request('oops') }, qr/Unknown/],
    [sub { $x->request('query_tree', $root, 1) }, qr/count/],
    [sub { $x->send_client_message($win, $win, $atom, 32, '') }, qr/20 bytes/],
) {
    eval { $case->[0]->() };
    like($@, $case->[1], 'invalid input rejected');
}
$x->destroy_window($win);
eval { $x->get_geometry($win) };
like($@, qr/protocol error/, 'destroyed window');
my @outstanding = map { $x->request('query_tree', $root) } 1..100;
$x->close;
eval { $outstanding[0]->poll };
like($@, qr/closed/, 'outstanding request rejects explicit close');
@outstanding = ();
pass('outstanding request destructors survive close');
my $lost = PXDE::XCB->new(display => $server->display);
my $lost_request = $lost->request('query_tree', $root);
$server->stop;
$lost->flush;
my $failed = $lost_request->wait;
is($failed->{status}, 'connection_error', 'server death differs from pending/protocol error');
ok($lost->has_error, 'connection error detected');
eval { $lost->poll_event };
like($@, qr/failed/, 'event poll reports disconnect');
$lost->close;
done_testing;
