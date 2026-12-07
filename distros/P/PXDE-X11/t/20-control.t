use v5.36;
use Test::More;
use Linux::Event::Loop;
use PXDE::XCB qw(WINDOW CARDINAL);
use PXDE::X11;
use lib 't';
use PXDETestServer;
my $server = PXDETestServer->start;
my $display = $server->display;
my $wm = PXDE::XCB->new(display => $display);
my $root = $wm->screen->{root};
my $window = $wm->create_window($root, 100, 50);
my %atom = map { $_ => $wm->intern_atom($_) } qw(_NET_CLIENT_LIST
    _NET_NUMBER_OF_DESKTOPS _NET_ACTIVE_WINDOW _NET_CURRENT_DESKTOP
    _NET_WM_DESKTOP _NET_CLOSE_WINDOW WM_CHANGE_STATE);
$wm->change_property($root, $atom{_NET_CLIENT_LIST}, WINDOW, 32, pack('L', $window));
$wm->change_property($root, $atom{_NET_NUMBER_OF_DESKTOPS}, CARDINAL, 32, pack('L', 3));
$wm->select_input($root, 1 << 20); # mock WM, only redirect mask
my $loop = Linux::Event::Loop->new;
my $desktop = PXDE::X11->new(loop => $loop, display => $display,
    on_change => sub ($self, $state) { $loop->stop });
eval { $desktop->activate_window($window) };
like($@, qr/not ready/, 'reject control before snapshot');
$loop->run_for(3);
ok($desktop->snapshot->{managed}, 'managed snapshot') or BAIL_OUT('no managed state');

sub message ($label, $target, $name, $words, $send) {
    is($send->(), 1, "$label sent");
    my $e = $wm->poll_event;
    is($e->{name}, 'ClientMessage', "$label event");
    ok($e->{synthetic}, "$label synthetic");
    is($e->{window}, $target, "$label target");
    is($e->{message_type}, $atom{$name}, "$label atom");
    is($e->{format}, 32, "$label format");
    is_deeply([unpack('L5', $e->{data})], $words, "$label payload");
}
message('activate', $window, '_NET_ACTIVE_WINDOW', [2, 1234, 0, 0, 0],
    sub { $desktop->activate_window($window, 1234) });
message('minimize', $window, 'WM_CHANGE_STATE', [3, 0, 0, 0, 0],
    sub { $desktop->minimize_window($window) });
message('close', $window, '_NET_CLOSE_WINDOW', [5678, 2, 0, 0, 0],
    sub { $desktop->close_window($window, 5678) });
message('switch', $root, '_NET_CURRENT_DESKTOP', [2, 42, 0, 0, 0],
    sub { $desktop->switch_workspace(2, 42) });
message('move', $window, '_NET_WM_DESKTOP', [1, 2, 0, 0, 0],
    sub { $desktop->move_window($window, 1) });
message('all workspaces', $window, '_NET_WM_DESKTOP', [0xffffffff, 2, 0, 0, 0],
    sub { $desktop->move_window($window, 0xffffffff) });
for my $case (
    [sub { $desktop->activate_window(0) }, qr/not in/],
    [sub { $desktop->minimize_window($root) }, qr/not in/],
    [sub { $desktop->close_window(-1) }, qr/Invalid/],
    [sub { $desktop->switch_workspace(3) }, qr/outside/],
    [sub { $desktop->switch_workspace(0xffffffff) }, qr/outside/],
    [sub { $desktop->move_window($window, 1.5) }, qr/Invalid/],
    [sub { $desktop->activate_window($window, 4294967296) }, qr/Invalid/],
) {
    eval { $case->[0]->() };
    like($@, $case->[1], 'invalid request rejected');
}
is($wm->poll_event, undef, 'invalid requests send no messages');
is($desktop->snapshot->{windows}[0]{xid}, $window, 'close did not remove cached window');
is($wm->get_geometry($window)->{width}, 100, 'close did not destroy window');
$desktop->close;
eval { $desktop->switch_workspace(0) };
like($@, qr/closed/, 'closed monitor rejects control');
$wm->close;
done_testing;
