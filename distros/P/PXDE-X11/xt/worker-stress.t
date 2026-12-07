use v5.36;
use Test::More;
use Time::HiRes qw(time);
use Scalar::Util qw(weaken);
use Linux::Event::Loop;
use PXDE::X11::Client;
use PXDE::XCB qw(WINDOW CARDINAL);
use lib 't';
use PXDETestServer;

my $server = PXDETestServer->start;
my $display = $server->display;
my $wm = PXDE::XCB->new(display => $display);
my $root = $wm->screen->{root};
my $window = $wm->create_window($root, 20, 20);
my %a = map { $_ => $wm->intern_atom($_) } qw(_NET_CLIENT_LIST
    _NET_NUMBER_OF_DESKTOPS _NET_WM_NAME UTF8_STRING);
$wm->change_property($root, $a{_NET_CLIENT_LIST}, WINDOW, 32, pack('L', $window));
$wm->change_property($root, $a{_NET_NUMBER_OF_DESKTOPS}, CARDINAL, 32, pack('L', 2));
my $loop = Linux::Event::Loop->new;
my $cycles = $ENV{PXDE_X11_STRESS_CYCLES} // 100;
my $requests = $ENV{PXDE_X11_STRESS_REQUESTS} // 1000;
die "Invalid stress counts\n" unless $cycles =~ /\A[1-9][0-9]*\z/ && $requests =~ /\A[1-9][0-9]*\z/;

sub until_true ($condition, $label) {
    my $deadline = time + 30;
    while (!$condition->() && time < $deadline) { $loop->run_for(0.01) }
    die "Timed out: $label\n" unless $condition->();
}
sub make_client (%args) {
    return PXDE::X11::Client->new(loop => $loop, display => $display,
        timeout => 20, on_error => sub ($c, $e) { die $e }, %args);
}
sub fds { my @fds = glob '/proc/self/fd/*'; scalar @fds }
sub rss {
    open my $fh, '<', '/proc/self/status' or return 'unavailable';
    while (<$fh>) { return $1 if /^VmRSS:\s+(.*)/ }
    return 'unavailable';
}
# Warm up lazy loop resources before measuring descriptor/resource baselines.
{
    my $c = make_client();
    until_true(sub { $c->state eq 'ready' }, 'warmup ready');
    $c->close;
    until_true(sub { $c->is_reaped }, 'warmup reaped');
}
my $fd_before = fds();
my $count_before = $loop->count;
diag "Initial RSS: " . rss();
for my $i (1 .. $cycles) {
    my $exit;
    my $c = make_client(on_exit => sub ($c, $status) { $exit = $status });
    until_true(sub { $c->state eq 'ready' }, "cycle $i ready");
    die "Missing managed window\n" unless $c->snapshot->{windows}[0]{xid} == $window;
    $c->close;
    until_true(sub { $c->is_reaped }, "cycle $i reaped");
    die "Worker exit failure\n" unless defined($exit->{exit_code}) && $exit->{exit_code} == 0;
    my $weak = $c;
    weaken($weak);
    undef $c;
    die "Client object retained after shutdown\n" if defined $weak;
    die "Descriptor or loop resource leak at cycle $i\n"
        unless fds() == $fd_before && $loop->count == $count_before;
}
pass("$cycles worker cycles: no retained clients, descriptor or loop resource growth");

my %results;
my $c = make_client(on_result => sub ($c, $r) {
    die "Duplicate result $r->{id}\n" if exists $results{$r->{id}};
    die "Unexpected status $r->{status}\n" unless $r->{status} eq 'sent';
    $results{$r->{id}} = 1;
});
until_true(sub { $c->state eq 'ready' }, 'request stress ready');
for (my $i = 0; $i < $requests;) {
    my @ids;
    for (1 .. 32) {
        last if $i >= $requests;
        push @ids, $c->activate_window($window);
        $i++;
    }
    until_true(sub { !grep { !$results{$_} } @ids }, 'request batch');
}
is(scalar keys %results, $requests, 'all request IDs returned exactly once');
for my $i (1 .. 30) {
    my $title = "Changed $i";
    $wm->change_property($window, $a{_NET_WM_NAME}, $a{UTF8_STRING}, 8, $title);
    until_true(sub { $c->snapshot->{windows}[0]{title} eq $title }, "snapshot $i");
}
pass('30 live state updates');
$c->close;
until_true(sub { $c->is_reaped }, 'request worker reaped');
undef $c;
is(fds(), $fd_before, 'descriptors restored after request stress');
is($loop->count, $count_before, 'loop resources restored after request stress');

# Destruction without explicit close must still release IPC and reap the child.
{
    my $drop = make_client();
    until_true(sub { $drop->state eq 'ready' }, 'drop ready');
    my $pid = $drop->pid;
    my $weak = $drop;
    weaken($weak);
    undef $drop;
    ok(!defined($weak), 'dropping client does not leave a reference cycle');
    until_true(sub { !-e "/proc/$pid" && $loop->count == $count_before }, 'dropped worker reaped');
}
is(fds(), $fd_before, 'descriptors restored after implicit shutdown');
diag "Final RSS: " . rss();
$wm->close;
done_testing;
