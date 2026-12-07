use v5.36;
use Test::More;
use Time::HiRes qw(time);
use MIME::Base64 qw(decode_base64);
use PXDE::Panel;
BEGIN {
    eval { require PXDE::Panel::X11; require PXDE::X11::Client;
        require Linux::Event::Loop; 1 } or do {
        die $@ if $ENV{PXDE_PANEL_REQUIRE_NATIVE};
        plan skip_all => 'PXDE::XCB and PXDE::X11 needed for desktop tests';
    };
}
use lib 't/lib';
use PanelTestServer;
my $server = PanelTestServer->start;
local $ENV{DISPLAY} = $server->display;
my $x = PXDE::XCB->new;
my $root = $x->screen->{root};
my $win = $x->create_window($root, 800, 36);
my $dock = PXDE::Panel::X11->new;
my $g = $dock->geometry(edge => 'bottom', height => 36);
is_deeply [@$g{qw(width height x y)}], [800, 36, 0, 564], 'root geometry via XCB';
sub values32 ($window, $name) {
    return [unpack 'L*', $x->get_property($window, $x->intern_atom($name))->{value}];
}
$dock->configure_dock($win, $g, 1);
is_deeply values32($win, '_NET_WM_WINDOW_TYPE'),
    [$x->intern_atom('_NET_WM_WINDOW_TYPE_DOCK')], 'dock type';
is_deeply values32($win, 'WM_HINTS'), [1, (0) x 8], 'input hint preserves application focus';
is_deeply values32($win, '_MOTIF_WM_HINTS'), [2, 0, 0, 0, 0], 'no decorations';
is_deeply values32($win, '_NET_WM_DESKTOP'), [0xffffffff], 'sticky dock';
is_deeply values32($win, '_NET_WM_STATE'),
    [map { $x->intern_atom("_NET_WM_STATE_$_") } qw(SKIP_TASKBAR SKIP_PAGER STICKY ABOVE)], 'dock states';
is_deeply values32($win, '_NET_WM_STRUT_PARTIAL'), $g->{strut}, 'bottom partial strut';
is_deeply values32($win, '_NET_WM_STRUT'), [@{$g->{strut}}[0..3]], 'legacy strut';
$g = $dock->geometry(edge => 'top', height => 36);
$dock->configure_dock($win, $g, 1);
is_deeply values32($win, '_NET_WM_STRUT_PARTIAL'), $g->{strut}, 'top partial strut';
$dock->configure_dock($win, $g, 0);
is_deeply values32($win, '_NET_WM_STRUT_PARTIAL'), [], 'no-reserve clears partial strut';
is_deeply values32($win, '_NET_WM_STRUT'), [], 'no-reserve clears legacy strut';
$dock->close;
$dock->close;

# Publish a disposable EWMH desktop. This checks protocol, not WM policy.
sub property ($window, $name, $type, @values) {
    $x->change_property($window, $x->intern_atom($name), $x->intern_atom($type), 32, pack('L*', @values));
}
property($root, '_NET_CLIENT_LIST', 'WINDOW', $win);
property($root, '_NET_ACTIVE_WINDOW', 'WINDOW', $win);
property($root, '_NET_NUMBER_OF_DESKTOPS', 'CARDINAL', 2);
property($root, '_NET_CURRENT_DESKTOP', 'CARDINAL', 0);
property($win, '_NET_WM_STATE', 'ATOM');
property($win, '_NET_WM_DESKTOP', 'CARDINAL', 0);
property($win, '_NET_WM_ICON', 'CARDINAL', 1, 1, 0x80402010);
$x->select_input($root, 1 << 20);
my $loop = Linux::Event::Loop->new;
my ($state, @results, @errors);
my $client = PXDE::X11::Client->new(loop => $loop,
    on_change => sub ($c, $s) { $state = $s },
    on_result => sub ($c, $r) { push @results, $r },
    on_error => sub ($c, $e) { push @errors, $e });
sub until_ok ($label, $condition) {
    my $deadline = time + 8;
    $loop->run_for(0.02) until $condition->() || time >= $deadline;
    ok $condition->(), $label or BAIL_OUT("Timed out: $label");
}
until_ok('worker initial snapshot', sub { $state });
is_deeply [map { $_->{xid} } PXDE::Panel::View->tasks($state)], [$win], 'worker snapshot feeds task policy';
is unpack('H*', decode_base64($state->{windows}[0]{icon}{rgba_base64})), '40201080', 'worker sends icon pixels to panel';
my $view = bless { state => $state }, 'PXDE::Panel::View';
for my $case (
    ["task-$win", 'WM_CHANGE_STATE', 3],
    ['workspace-1', '_NET_CURRENT_DESKTOP', 1],
) {
    my ($method, @args) = $view->action($case->[0]);
    my $id = $client->$method(@args);
    until_ok('worker control result', sub { @results && $results[-1]{id} == $id });
    is $results[-1]{status}, 'sent', 'request sent, not optimistically applied';
    my $event = $x->poll_event;
    is $event->{message_type}, $x->intern_atom($case->[1]), 'correct EWMH/ICCCM message';
    is((unpack 'L5', $event->{data})[0], $case->[2], 'correct control payload');
}
property($win, '_NET_WM_STATE', 'ATOM', $x->intern_atom('_NET_WM_STATE_HIDDEN'));
until_ok('hidden state arrives', sub { $state->{windows}[0]{hidden} });
$view->{state} = $state;
my ($method, @args) = $view->action("task-$win");
my $id = $client->$method(@args);
until_ok('restore request sent', sub { $results[-1]{id} == $id });
is $x->poll_event->{message_type}, $x->intern_atom('_NET_ACTIVE_WINDOW'), 'restore uses activation';
property($root, '_NET_CURRENT_DESKTOP', 'CARDINAL', 1);
until_ok('workspace snapshot arrives', sub { $state->{current_workspace} == 1 });
is_deeply [PXDE::Panel::View->tasks($state)], [], 'task leaves visible workspace';
PXDE::Panel->new->_close_desktop($client, $loop);
ok $client->is_reaped, 'panel shutdown reaps worker';
is_deeply \@errors, [], 'normal lifecycle has no worker errors';

# A stopped worker still gets killed and reaped by the panel cleanup path.
$client = PXDE::X11::Client->new(loop => $loop);
until_ok('second worker ready', sub { $client->state eq 'ready' });
kill 'STOP', $client->pid or die "stop worker: $!";
my $start = time;
PXDE::Panel->new->_close_desktop($client, $loop);
ok $client->is_reaped, 'stalled worker reaped';
cmp_ok time - $start, '<', 5, 'cleanup runs the client kill timeout';
$x->close;
done_testing;
