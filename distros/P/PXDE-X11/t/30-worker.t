use v5.36;
use Test::More;
use Linux::Event::Loop;
use Linux::Event::Kernel::Timer;
use PXDE::XCB qw(WINDOW CARDINAL);
use PXDE::X11::Client;
use MIME::Base64 qw(decode_base64);
use POSIX qw(SIGSTOP);
use Time::HiRes qw(time);
use File::Temp qw(tempfile);
use lib 't';
use PXDETestServer;
my $server = PXDETestServer->start;
my $display = $server->display;
my $wm = PXDE::XCB->new(display => $display);
my $root = $wm->screen->{root};
my $window = $wm->create_window($root, 100, 50);
my %a = map { $_ => $wm->intern_atom($_) } qw(_NET_CLIENT_LIST
    _NET_NUMBER_OF_DESKTOPS _NET_WM_NAME UTF8_STRING _NET_ACTIVE_WINDOW _NET_WM_ICON);
$wm->change_property($root, $a{_NET_CLIENT_LIST}, WINDOW, 32, pack('L', $window));
$wm->change_property($root, $a{_NET_NUMBER_OF_DESKTOPS}, CARDINAL, 32, pack('L', 2));
$wm->change_property($window, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, 'Initial');
$wm->change_property($window, $a{_NET_WM_ICON}, CARDINAL, 32, pack('L3', 1, 1, 0x80402010));
$wm->select_input($root, 1 << 20);
my $loop = Linux::Event::Loop->new;
my (@snapshots, @results, @errors, @exits);
sub client (%opts) {
    return PXDE::X11::Client->new(loop => $loop, display => $display,
        timeout => 2,
        on_change => sub ($c, $s) { push @snapshots, $s },
        on_result => sub ($c, $r) { push @results, $r },
        on_error => sub ($c, $e) { push @errors, $e },
        on_exit => sub ($c, $e) { push @exits, $e }, %opts);
}
sub until_ok ($label, $condition) {
    my $end = time + 8;
    $loop->run_for(0.05) while !$condition->() && time < $end;
    ok($condition->(), $label) or BAIL_OUT("Timed out: $label");
}
my $c = client();
ok($c->pid != $$, 'separate process');
until_ok('worker initial snapshot', sub { $c->state eq 'ready' });
is($c->snapshot->{windows}[0]{title}, 'Initial', 'title from child');
is(unpack('H*', decode_base64($c->snapshot->{windows}[0]{icon}{rgba_base64})), '40201080', 'binary icon survives IPC');
$wm->change_property($window, $a{_NET_WM_ICON}, CARDINAL, 32, pack('L3', 1, 1, 0xffaabbcc));
until_ok('worker publishes icon change', sub {
    my $icon = $c->snapshot->{windows}[0]{icon};
    $icon && unpack('H*', decode_base64($icon->{rgba_base64})) eq 'aabbccff'
});
$snapshots[-1]{windows}[0]{title} = 'edited';
is($c->snapshot->{windows}[0]{title}, 'Initial', 'cache is owned');
$wm->change_property($window, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, 'Updated');
until_ok('worker sends live changes', sub { ($c->snapshot->{windows}[0]{title} // '') eq 'Updated' });
my $id = $c->activate_window($window, 123);
until_ok('control result', sub { @results });
is($results[-1]{id}, $id, 'correlated id');
is($results[-1]{status}, 'sent', 'control accepted by X server');
my $e = $wm->poll_event;
is($e->{message_type}, $a{_NET_ACTIVE_WINDOW}, 'client request reached X11');
my $bad = $c->switch_workspace(99);
until_ok('validation result', sub { @results == 2 });
is($results[-1]{id}, $bad, 'error correlated');
is($results[-1]{status}, 'error', 'invalid control rejected in worker');
is($c->state, 'ready', 'validation error nonfatal');
$c->close;
$c->close;
until_ok('normal worker reaped', sub { $c->is_reaped });
is($c->state, 'closed', 'normal shutdown state');
is($exits[-1]{exit_code}, 0, 'normal exit');
is($c->snapshot, undef, 'cache invalidated');

# Stall the child and show that the caller's timer still fires and request
# timeout is handled without waiting synchronously for the X11 worker.
my $stalled = client(timeout => 1);
until_ok('fresh worker ready', sub { $stalled->state eq 'ready' });
kill SIGSTOP, $stalled->pid or die "cannot stop test worker: $!";
my $pending = $stalled->activate_window($window);
my $tick = 0;
my $timer = Linux::Event::Kernel::Timer->new(loop => $loop, after => 0.05,
    on_timer => sub ($t) { $tick = 1 });
until_ok('caller loop stays responsive', sub { $tick });
until_ok('stalled worker reaped', sub { $stalled->is_reaped });
is($stalled->state, 'failed', 'timeout fails client');
is($results[-1]{id}, $pending, 'lost request id');
is($results[-1]{status}, 'unknown', 'do not assume a lost request never ran');
like($errors[-1], qr/timed out/, 'timeout reported');
is($stalled->snapshot, undef, 'failed worker cache invalidated');

my $recovered = client();
until_ok('explicit recovery creates fresh worker', sub { $recovered->state eq 'ready' });
$recovered->close;
until_ok('recovered worker reaped', sub { $recovered->is_reaped });
# Capture only this intentional failure's stderr. The real child inherits
# fd 2 during spawn; restore the parent's descriptor immediately.
my ($log) = tempfile(UNLINK => 1);
open my $saved_stderr, '>&', \*STDERR or die $!;
open STDERR, '>&', $log or die $!;
my $invalid = eval { client(display => 'invalid-display-name') };
my $spawn_error = $@;
open STDERR, '>&', $saved_stderr or die $!;
close $saved_stderr;
die $spawn_error unless $invalid;
until_ok('failed startup reaped', sub { $invalid->is_reaped });
is($invalid->state, 'failed', 'failed startup reported');
seek $log, 0, 0;
my $diagnostic = do { local $/; <$log> };
like($diagnostic, qr/Cannot connect to X11 display/, 'expected child error captured');
$wm->close;
done_testing;
