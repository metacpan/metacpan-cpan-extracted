use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use PXDE::Session;
use PXDE::Session::Config;
use Linux::Event::Kernel::Timer;
use Linux::Event::Kernel::Process;
use Linux::Event::Loop;
use JSON::PP ();
use lib 't';
use PXDESessionTestDisplay;
use PXDESessionTestBus;

unless (eval { require PXDE::XCB; PXDE::XCB->VERSION('0.001'); 1 }) {
    die "PXDE::XCB required\n" if $ENV{PXDE_SESSION_REQUIRE_X11};
    plan skip_all => 'Install PXDE::XCB for X11 tests';
}
my ($wm) = grep { -f $_ && -x $_ }
    map { "$_/xfwm4" } split /:/, ($ENV{PATH} // '');
unless ($wm) {
    die "xfwm4 required\n" if $ENV{PXDE_SESSION_REQUIRE_X11};
    plan skip_all => 'Install xfwm4 for X11 tests';
}
my $home = tempdir(CLEANUP => 1);
local $ENV{HOME} = $home;
local $ENV{XDG_CONFIG_HOME} = "$home/config";
local $ENV{XDG_CACHE_HOME} = "$home/cache";
local $ENV{XDG_DATA_HOME} = "$home/data";
local $ENV{XDG_RUNTIME_DIR} = "$home/runtime";
mkdir $ENV{XDG_RUNTIME_DIR}, 0700 or die $!;
local $ENV{DBUS_SESSION_BUS_ADDRESS};
delete $ENV{DBUS_SESSION_BUS_ADDRESS};
local $ENV{DBUS_SESSION_BUS_PID};
delete $ENV{DBUS_SESSION_BUS_PID};
local $ENV{DBUS_STARTER_ADDRESS};
delete $ENV{DBUS_STARTER_ADDRESS};
local $ENV{DBUS_STARTER_BUS_TYPE};
delete $ENV{DBUS_STARTER_BUS_TYPE};
local $ENV{XFCONF_RUN_IN_TEST_MODE} = 0;
delete $ENV{XFCONF_RUN_IN_TEST_MODE};
local $ENV{SESSION_MANAGER};
delete $ENV{SESSION_MANAGER};
local $ENV{XAUTHORITY};
delete $ENV{XAUTHORITY};
# Xfconf needs a working bus, but must never use the live desktop bus.
my $display = PXDESessionTestDisplay->start;
local $ENV{DISPLAY} = $display->display;
local $ENV{WAYLAND_DISPLAY};
delete $ENV{WAYLAND_DISPLAY};
my $bus = PXDESessionTestBus->start;
local $ENV{DBUS_SESSION_BUS_ADDRESS} = $bus->address;

sub config ($cmd, $timeout = 10) {
    PXDE::Session::Config->new(x11 => 1, window_manager => $cmd,
        startup_timeout => $timeout, shutdown_timeout => 0.2)
}

my $s = PXDE::Session->new(config => config([$^X, '-e', 'sleep 60'], 0.05));
is($s->run, 1, 'missing manager readiness times out');
is($s->child_pid, undef, 'timed out child collected');

$s = PXDE::Session->new(config => config([$^X, '-e', 'exit 0']));
is($s->run, 1, 'exit before readiness fails');

my $other = PXDE::XCB->new;
$other->select_input($other->screen->{root}, 1 << 20);
$s = PXDE::Session->new(config => config([$^X, '-e', 'die "must not run"']));
ok(!eval { $s->start; 1 }, 'existing manager refused');
like("$@", qr/already running/, 'specific preflight error');
is($s->child_pid, undef, 'no child started');
$other->close;

my $ready = 0;
$s = PXDE::Session->new(config => config([$wm, '--compositor=off']),
    on_ready => sub ($session) {
        $ready++;
        is($session->state, 'running', 'real XFWM4 became ready');
        $session->stop;
    });
$s->start;
is($s->state, 'starting', 'wait for X11 readiness');
is($s->run, 0, 'real XFWM4 shutdown');
is($ready, 1, 'ready called exactly once');
is($s->child_pid, undef, 'real manager reaped');
my ($service) = grep { -f $_ && -x $_ }
    map { "$_/pxde-service" } split /:/, ($ENV{PATH} // '');
SKIP: {
    unless ($service && eval { require PXDE::Service::Client; 1 } && $< != 0) {
        die "Development PXDE::Service required\n" if $ENV{PXDE_SESSION_REQUIRE_SERVICE};
        skip 'Development PXDE::Service not installed', 4;
    }
    my $cfg = PXDE::Session::Config->new(x11 => 1,
        window_manager => [$wm, '--compositor=off'], service_command => [$service],
        startup_timeout => 20, shutdown_timeout => 5);
    my $called = 0;
    $s = PXDE::Session->new(config => $cfg, on_ready => sub ($session) {
        $called++;
        $session->stop;
    });
    is($s->run, 0, 'combined X11 and service session');
    is($called, 1, 'combined session reached readiness');
    is($s->service_pid, undef, 'combined service reaped');
    is($s->child_pid, undef, 'combined manager reaped');
}
SKIP: {
    skip 'Set PXDE_SESSION_REQUIRE_PANEL=1 for real panel test', 6
        unless $ENV{PXDE_SESSION_REQUIRE_PANEL};
    my ($panel) = grep { -f $_ && -x $_ }
        map { "$_/pxde-panel" } split /:/, ($ENV{PATH} // '');
    die "Install PXDE::Panel and PXDE::Service for graphical test\n"
        unless $panel && $service && eval { require PXDE::Panel; require PXDE::Service::Client; 1 };
    local $ENV{LIBGL_ALWAYS_SOFTWARE} = 1;
    my $cfg = PXDE::Session::Config->new(x11 => 1,
        window_manager => [$wm, '--compositor=off'], service_command => [$service],
        components => [{name => 'panel', command => [$panel, '--service']}],
        startup_timeout => 20, shutdown_timeout => 5);
    $s = PXDE::Session->new(config => $cfg);
    my $x = PXDE::XCB->new;
    my $root = $x->screen->{root};
    my $list = $x->intern_atom('_NET_CLIENT_LIST');
    my $type = $x->intern_atom('_NET_WM_WINDOW_TYPE');
    my $dock = $x->intern_atom('_NET_WM_WINDOW_TYPE_DOCK');
    $x->select_input($root, PXDE::XCB::PROPERTY_CHANGE() | PXDE::XCB::SUBSTRUCTURE_NOTIFY());
    my $window;
    my $check = sub {
        return if $window || $s->state ne 'running';
        my $prop = $x->get_property($root, $list);
        return unless $prop->{format} == 32;
        for my $id (unpack 'L*', $prop->{value}) {
            my $p = eval { $x->get_property($id, $type) };
            next unless $p && $p->{format} == 32 && grep { $_ == $dock } unpack 'L*', $p->{value};
            my $attr = eval { $x->get_window_attributes($id) };
            next unless $attr && $attr->{map_state} == 2;
            $window = $id;
            ok($s->component_pid('panel'), 'real mapped panel is supervised');
            $s->stop;
            last;
        }
    };
    # Test-only X11 observer, not part of session supervision.
    my $w = $s->loop->watch(fd => $x->file_descriptor, read => sub ($w) {
        1 while $x->poll_event;
        $check->();
        # A checked query can also have buffered more events.
        if ($x->poll_queued_event) {
            1 while $x->poll_queued_event;
            $check->();
        }
    });
    my $guard = Linux::Event::Kernel::Timer->new(loop => $s->loop, after => 45,
        on_timer => sub ($t) { $s->stop });
    my $status = $s->run;
    $guard->cancel;
    $w->cancel;
    fail('real mapped panel is supervised') unless $window;
    ok($window, 'real panel dock became visible on Xvfb');
    is($status, 0, 'graphical session shuts down');
    is($s->component_pid('panel'), undef, 'real panel reaped');
    is($s->service_pid, undef, 'graphical service reaped');
    is($s->child_pid, undef, 'graphical window manager reaped');
    $x->close;
}
SKIP: {
    skip 'Login control requires a normal user', 6 if !$< || !$> || $< != $>;
    my $config = "$home/login.json";
    my $marker = "$home/login-environment";
    open my $fh, '>', $config or die $!;
    print {$fh} JSON::PP->new->encode({
        window_manager => [$wm, '--compositor=off'],
        service_command => undef, autostart => 0,
        components => [{name => 'probe', command => [$^X, '-e', q{
            open my $f, '>', $ARGV[0] or die $!;
            print {$f} join('|', @ENV{qw(XDG_CURRENT_DESKTOP XDG_SESSION_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE)});
            close $f or die $!;
            sleep 60;
        }, $marker]}], shutdown_timeout => 1,
    });
    close $fh or die $!;
    my $loop = Linux::Event::Loop->new;
    my $status;
    my $p = Linux::Event::Kernel::Process->spawn(loop => $loop,
        command => [$^X, '-Ilib', 'bin/pxde-session', '--session', '--config', $config],
        on_exit => sub ($child) { $status = $child->exit_code; $loop->stop });
    my $requested = 0;
    my $watch = Linux::Event::Kernel::Timer->new(loop => $loop, every => 0.05,
        on_timer => sub ($t) {
            return unless -e $marker && -S "$ENV{XDG_RUNTIME_DIR}/pxde-session.sock";
            $t->cancel;
            $requested = eval { require PXDE::Session::Control; PXDE::Session::Control->logout; 1 } // 0;
        });
    my $guard = Linux::Event::Kernel::Timer->new(loop => $loop, after => 30,
        on_timer => sub ($t) { $p->signal(15) });
    $loop->run;
    $watch->cancel;
    $guard->cancel;
    ok($requested, 'display manager mode accepted logout');
    is($status, 0, 'display manager mode exited cleanly');
    my $env;
    if (open my $read, '<', $marker) { local $/; $env = <$read>; close $read }
    is($env, 'PXDE|pxde|pxde|x11', 'desktop identity reaches managed components');
    ok(!-e "$ENV{XDG_RUNTIME_DIR}/pxde-session.sock", 'login socket removed');
    my $x = PXDE::XCB->new;
    my $attr = $x->get_window_attributes($x->screen->{root});
    ok(!($attr->{all_event_masks} & (1 << 20)), 'window manager released redirect mask');
    $x->close;
    ok(-f "$ENV{XDG_RUNTIME_DIR}/pxde-session.sock.lock", 'login lock retained');
}
$bus->stop;
$display->stop;
done_testing;
