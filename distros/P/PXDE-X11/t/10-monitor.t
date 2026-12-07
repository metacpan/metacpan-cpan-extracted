use v5.36;
use Test::More;
use Linux::Event::Loop;
use PXDE::XCB qw(WINDOW CARDINAL STRING ATOM);
use PXDE::X11;
use MIME::Base64 qw(decode_base64);
use lib 't';
use PXDETestServer;
my $server = PXDETestServer->start;
my $display = $server->display;
my $x = PXDE::XCB->new(display => $display);
my $root = $x->screen->{root};
my $window = $x->create_window($root, 100, 50);
my %a = map { $_ => $x->intern_atom($_) } qw(_NET_CLIENT_LIST _NET_ACTIVE_WINDOW
    _NET_NUMBER_OF_DESKTOPS _NET_CURRENT_DESKTOP _NET_DESKTOP_NAMES
    _NET_WM_NAME _NET_WM_DESKTOP _NET_WM_STATE _NET_WM_STATE_HIDDEN _NET_WM_ICON UTF8_STRING);
sub nums ($w, $key, $type, @values) {
    $x->change_property($w, $a{$key}, $type, 32, pack('L*', @values));
}
nums($root, '_NET_CLIENT_LIST', WINDOW, $window);
nums($root, '_NET_ACTIVE_WINDOW', WINDOW, $window);
nums($root, '_NET_NUMBER_OF_DESKTOPS', CARDINAL, 2);
nums($root, '_NET_CURRENT_DESKTOP', CARDINAL, 0);
nums($window, '_NET_WM_DESKTOP', CARDINAL, 0);
$x->change_property($root, $a{_NET_DESKTOP_NAMES}, $a{UTF8_STRING}, 8, "One\0Two\0");
$x->change_property($window, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, "First");
nums($window, '_NET_WM_ICON', CARDINAL, 1, 1, 0x80402010);
my $loop = Linux::Event::Loop->new;
my @states;
my $desktop = PXDE::X11->new(loop => $loop, display => $display,
    on_change => sub ($self, $state) { push @states, $state; $loop->stop });
sub await_change {
    my $before = @states;
    $loop->run_for(3);
    ok(@states > $before, 'received state update') or BAIL_OUT('monitor timed out');
    return $states[-1];
}
my $s = await_change();
is($s->{windows}[0]{title}, 'First', 'initial title');
is(unpack('H*', decode_base64($s->{windows}[0]{icon}{rgba_base64})), '40201080', 'initial icon');
nums($window, '_NET_WM_ICON', CARDINAL, 1, 1, 0xff112233);
$s = await_change();
is(unpack('H*', decode_base64($s->{windows}[0]{icon}{rgba_base64})), '112233ff', 'icon change');
nums($window, '_NET_WM_ICON', CARDINAL, 0xffffffff, 0xffffffff);
$s = await_change();
is($s->{windows}[0]{icon}, undef, 'malformed replacement is harmless');
nums($window, '_NET_WM_ICON', CARDINAL, 1, 1, 0xffaabbcc);
$s = await_change();
ok($s->{windows}[0]{icon}, 'valid icon restored');
$x->delete_property($window, $a{_NET_WM_ICON});
$s = await_change();
is($s->{windows}[0]{icon}, undef, 'deleted icon cleared');
is($s->{active_window}, $window, 'initial focus');
is_deeply($s->{workspace_names}, ['One','Two'], 'workspace names');
is($s->{workspace_count}, 2, 'workspace count');
$s->{windows}[0]{title} = 'modified copy';
is($desktop->snapshot->{windows}[0]{title}, 'First', 'snapshot ownership');
$x->change_property($window, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, "Changed");
$s = await_change();
is($s->{windows}[0]{title}, 'Changed', 'title change');
nums($root, '_NET_CURRENT_DESKTOP', CARDINAL, 1);
nums($window, '_NET_WM_DESKTOP', CARDINAL, 1);
nums($window, '_NET_WM_STATE', ATOM, $a{_NET_WM_STATE_HIDDEN});
# A snapshot can be followed by another if notifications arrive mid-refresh.
$s = await_change();
is($s->{current_workspace}, 1, 'workspace change');
is($s->{windows}[0]{workspace}, 1, 'window workspace');
ok($s->{windows}[0]{hidden}, 'hidden flag');
$x->destroy_window($window);
nums($root, '_NET_CLIENT_LIST', WINDOW);
nums($root, '_NET_ACTIVE_WINDOW', WINDOW, 0);
$s = await_change();
is_deeply($s->{windows}, [], 'window removed');
my $second = $x->create_window($root, 50, 50);
$x->change_property($second, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, "Second");
nums($root, '_NET_CLIENT_LIST', WINDOW, $second);
nums($root, '_NET_ACTIVE_WINDOW', WINDOW, $second);
$s = await_change();
is($s->{windows}[0]{xid}, $second, 'new window added');
is($s->{windows}[0]{title}, 'Second', 'new title');
is($s->{active_window}, $second, 'new focus');
my $before = @states;
$loop->run_for(0.1);
is(scalar @states, $before, 'unchanged snapshots not published');
$desktop->close;
$desktop->close;
$x->close;
done_testing;
