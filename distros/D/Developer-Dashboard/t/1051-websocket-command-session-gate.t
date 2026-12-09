use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, Hugo scan loop F1 part B (Michael's ruling, 8 Dec 2026): a
# command subscription requires the helper-login session on EVERY
# bind, including the default loopback bind - not only under
# 0.0.0.0. Collector subscriptions keep the shape they have: no
# session is required for them on the loopback bind.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

# The fixture skill command, in the t/1046 shape.
{
    my $skill_dir = $paths->skill_root('wsfixture');
    my $cli_dir   = File::Spec->catdir( $skill_dir, 'cli' );
    make_path($cli_dir);
    my $script = File::Spec->catfile( $cli_dir, 'lines' );
    open my $fh, '>', $script or die "cannot write fixture command: $!";
    print {$fh} "#!$^X\n";
    print {$fh} "use strict; use warnings;\n";
    print {$fh} "print 'pid ', \$\$, \"\\n\";\n";
    print {$fh} "print 'args: ', join( ' ', \@ARGV ), \"\\n\";\n";
    print {$fh} "for my \$i ( 1 .. 30 ) { print \"line \$i\\n\"; select( undef, undef, undef, 0.2 ); }\n";
    close $fh;
    chmod 0755, $script;
}

# The fixture collector, in the t/1045 shape.
my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($job);
my $loop_pid;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $loop_pid = $runner->start_loop($job);
}
ok( $loop_pid, 'the fixture collector loop starts' );
Time::HiRes::sleep(2.4);

# The helper session, through the product's own Auth and SessionStore.
my $COOKIE;
{
    require Developer::Dashboard::Auth;
    require Developer::Dashboard::SessionStore;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

# Each case uses its own arguments, hence its own identity, so no
# case inherits another case's producer.
my $CMD = 'ws:cmd:demo:wsfixture.lines?alpha';

sub _subscribe_on {
    my ( $on_port, $subscription, $with_session ) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake(
        $on_port,
        $with_session ? ( cookie => $COOKIE ) : (),
    );
    return undef if !$sock;
    Local::WebSocketProbe::ws_send_text( $sock, $subscription );
    return $sock;
}

# The loopback bind: the gate applies here now.
{
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    ok( $started, 'the loopback server starts for the part B gate checks' );

    SKIP: {
        skip 'loopback server did not start', 5 if !$started;

        my $anon = _subscribe_on( $port, $CMD, 0 );
        my ( undef, $refusal ) = Local::WebSocketProbe::ws_recv_frame( $anon, 5 );
        like( $refusal // '', qr/refus/i,
            'loopback: a command subscription without a session is refused' );
        like( $refusal // '', qr/login|helper|session/i,
            'loopback: the refusal names the helper login as the cause' );
        is( $server->producer_count($CMD), 0,
            'loopback: no producer starts for the refused command subscription' );
        close $anon;

        my $logged = _subscribe_on( $port, 'ws:cmd:demo:wsfixture.lines?beta', 1 );
        my @lines = Local::WebSocketProbe::ws_collect_text( $logged, 2 );
        ok( ( grep { $_ eq 'args: beta' } @lines ),
            'loopback: a command subscription with a valid session runs' );
        close $logged;

        my $coll = _subscribe_on( $port, 'ws:collector:ws.demo', 0 );
        my @ticks = Local::WebSocketProbe::ws_collect_text( $coll, 2 );
        ok( ( grep { /^tick \d+$/ } @ticks ),
            'loopback: a collector subscription without a session still streams (its shape is unchanged)' );
        close $coll;
    }
    eval { $server->stop } if $server;
}

# The wide bind: the same gate, the same shape as before.
{
    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $server  = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
    my $started = $server && eval { $server->start; 1 };
    ok( $started, 'the wide-bind server starts for the part B gate checks' );

    SKIP: {
        skip 'wide server did not start', 2 if !$started;

        my $anon = _subscribe_on( $wide_port, 'ws:cmd:demo:wsfixture.lines?gamma', 0 );
        my ( undef, $refusal ) = Local::WebSocketProbe::ws_recv_frame( $anon, 5 );
        like( $refusal // '', qr/login|helper|session/i,
            'wide bind: a command subscription without a session is refused, naming the login' );
        close $anon;

        my $logged = _subscribe_on( $wide_port, 'ws:cmd:demo:wsfixture.lines?delta', 1 );
        my @lines = Local::WebSocketProbe::ws_collect_text( $logged, 2 );
        ok( ( grep { $_ eq 'args: delta' } @lines ),
            'wide bind: a command subscription with a valid session runs' );
        close $logged;
    }
    eval { $server->stop } if $server;
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
}
eval { $runner->stop_loop('ws.demo') } if $loop_pid;

done_testing();

__END__

=head1 NAME

t/1051-websocket-command-session-gate.t - pins for the command subscription session gate on every bind (Hugo scan loop F1 part B)

=head1 PURPOSE

Prove that a command subscription requires the helper-login session
on every bind, the default loopback bind included: without a session
it is refused with the login named as the cause and no producer
starts; with a valid session it runs, on loopback and on a wide bind
alike. A collector subscription on the loopback bind keeps the shape
it has always had and streams without a session.

=head1 WHY IT EXISTS

Hugo's last-minute scan of PR 200 found that the session gate only
ran under a 0.0.0.0 bind, so on the default loopback bind a command
subscription ran a catalogued dotted command with caller arguments
and no credential checked - and a WebSocket is not same-origin-bound,
so any page in the user's browser could reach it. Michael ruled the
full fix: part A closed the handshake (t/1048), and part B, ruled in
on 8 Dec 2026, extends the helper-login requirement for command
subscriptions to every bind, beyond the security model originally
specified for item 80. Collector subscriptions were deliberately
left as they are. These pins hold that line exactly where it was
drawn: commands gated everywhere, collectors unchanged.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's subscription
routing or the session gate changes.

=head1 HOW TO USE

prove -Ilib t/1051-websocket-command-session-gate.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home and the wire shapes, the
product's own Auth and SessionStore for the helper session, and the
product's own Collector and CollectorRunner for the control
collector.

=head1 EXAMPLES

The loopback cases subscribe to a wsfixture.lines command with no
cookie (refused, login named, producer count stays zero) and with
the dashboard_session cookie (the command runs and its args line
streams); the wide-bind cases repeat the pair; the control
subscribes to ws:collector:ws.demo with no cookie and receives tick
lines. Each case uses its own command arguments, hence its own
identity, so no case inherits another case's producer.

=head1 EXPECTED STATE

Against code with the wide-only gate, the loopback refusal cases
fail (the command runs with no session); with part B implemented,
every assertion passes.

=cut
