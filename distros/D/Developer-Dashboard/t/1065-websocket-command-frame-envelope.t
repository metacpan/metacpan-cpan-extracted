use strict;
use warnings;

# NAME: websocket-command-frame-envelope - item 87 acceptance
# pins, server half: the wire shape of command output frames
# and of subscription refusals.
#
# PURPOSE: Pin the frame contract that fixes the unrouted
# command text defect. Every frame a producer sends on an
# identity reaches the wire only inside a JSON envelope
# carrying the subscription's identity and the payload - a
# command's lines, a collector's lines, the collectors
# snapshot, the status snapshot, priming frames alike - the
# payload keeping its nature (text stays a string, a JSON
# snapshot stays a JSON value, never double-encoded), so a
# client routes on the envelope identity alone. A refusal
# answering a subscription attempt is framed the same way,
# naming the identity it answers, so a client can deliver it
# to that subscription's handlers rather than to every
# handler on the connection.
#
# WHY IT EXISTS: In 6.44 a command producer's lines travel as
# bare text with no identity on the wire; the shipped client
# therefore delivers every command frame to every command
# handler, and two concurrent command subscriptions hear each
# other in full (reproduced live against the 6.44 release:
# each of two handlers received both producers' complete
# output, interleaved). Refusals are likewise bare text and
# are broadcast to all handlers.
#
# WHEN TO USE: Run when the WebSocket frame shape, the
# producer output path or the subscription refusal path
# changes.
#
# HOW TO USE: prove -Ilib t/1065-websocket-command-frame-envelope.t
#
# WHAT USES IT: The item 87 TDD branch and the AMD64 proof
# over it. The client half of the contract is pinned in
# t/1066; the protocol error for unsupported frames in
# t/1067.
#
# EXAMPLES: One connection holds ws:cmd@wsroute.aaa and
# ws:cmd@wsroute.bbb; every frame on the wire is an envelope
# whose identity names the producer of its text, in either
# arrival order. A session-less connection from a non-loopback
# peer subscribing ws:cmd@wsroute.aaa receives one envelope
# naming that identity, its text the helper-login refusal
# (the presentation is item 92's: a loopback peer is exempt).
#
# EXPECTED STATE: Red at the item 85 head: command frames
# arrive as bare text and the refusal arrives as bare text,
# so the envelope assertions fail while the streaming
# controls pass. On the implemented head every assertion
# passes.

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET ();
use JSON::PP ();
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::WebSocket;

my $JSON = JSON::PP->new->allow_nonref;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

sub _write {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh;
}

my $skill_dir = $paths->skill_root('wsroute');
make_path( File::Spec->catdir( $skill_dir, 'cli' ) );
_write( File::Spec->catfile( $skill_dir, 'SKILL.md' ), "# wsr\n" );
for my $cmd ( [ 'aaa', 'AAA' ], [ 'bbb', 'BBB' ] ) {
    my ( $name, $tag ) = @$cmd;
    _write( File::Spec->catfile( $skill_dir, 'cli', $name ),
            "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
          . "my \$n = 0;\nwhile (1) { \$n++; print \"$tag line \$n\\n\"; select(undef, undef, undef, 0.3); }\n" );
    chmod 0755, File::Spec->catfile( $skill_dir, 'cli', $name );
}

my $COOKIE;
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name      => 'indrun',
    command   => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd       => 'home',
    interval  => 1,
    indicator => { name => 'indrun', icon => 'I', priority => 1 },
};
$store->write_job($job);
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $runner->start_loop($job);
    push @started_loops, 'indrun';
}
Time::HiRes::sleep(2.4);

my $server  = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
my $started = eval { $server->start; 1 };
ok( $started, 'setup: the WebSocket server starts' );

my $AAA = 'ws:cmd@wsroute.aaa';
my $BBB = 'ws:cmd@wsroute.bbb';

sub conn {
    my (%opts) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return $sock;
}

sub collect_frames {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        push @frames, $payload;
    }
    return \@frames;
}

sub envelope {
    my ($frame) = @_;
    my $obj = eval { $JSON->decode($frame) };
    return undef if !$obj || ref $obj ne 'HASH';
    return undef if !defined $obj->{identity} || !exists $obj->{payload};
    return $obj;
}

# The wire shape: two command producers on one connection,
# every frame an envelope naming its own producer.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, $AAA );
    Local::WebSocketProbe::ws_send_text( $c, $BBB );
    my $frames = collect_frames( $c, 5 );

    my @aaa = grep { /AAA line/ } @$frames;
    my @bbb = grep { /BBB line/ } @$frames;
    ok( @aaa >= 3, 'control: the aaa producer streams on the shared connection' );
    ok( @bbb >= 3, 'control: the bbb producer streams on the shared connection' );

    my @envelopes = map { envelope($_) } @$frames;
    ok( ( grep { defined } @envelopes ) == @$frames && @$frames > 0,
        'envelope: every command frame on the wire is a JSON envelope with identity and text' );

    my $crossed = 0;
    for my $env ( grep { defined } @envelopes ) {
        $crossed++ if $env->{identity} eq $AAA && ( ref $env->{payload} || $env->{payload} !~ /AAA line/ );
        $crossed++ if $env->{identity} eq $BBB && ( ref $env->{payload} || $env->{payload} !~ /BBB line/ );
        $crossed++ if $env->{identity} ne $AAA && $env->{identity} ne $BBB;
    }
    ok( $crossed == 0, 'envelope: each envelope names the producer of its own text, no other identity' );

    my @order = map { $_->{identity} eq $AAA ? 'A' : 'B' } grep { defined } @envelopes;
    my $alternates = ( join( '', @order ) =~ /ABA|BAB/ ) ? 1 : 0;
    ok( $alternates, 'envelope: the two producers interleave on the wire in either order' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# The envelope is universal: collector lines, the collectors
# snapshot and the status snapshot travel in it too, each
# payload keeping its nature.
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collector:indrun' );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collectors' );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:cmd@d2.ws.status' );
    my $frames = collect_frames( $c, 6 );
    my @envelopes = grep { defined } map { envelope($_) } @$frames;
    ok( ( grep { !defined } map { envelope($_) } @$frames ) == 0 && @$frames > 0,
        'universal: no frame on any of the three identities travels outside an envelope' );

    my @lines = grep { $_->{identity} eq 'ws:collector:indrun' } @envelopes;
    ok( @lines >= 2 && ( grep { !ref $_->{payload} && $_->{payload} =~ /indrun tick/ } @lines ) == @lines,
        'universal: collector lines arrive in envelopes naming the collector identity, the line as a string payload' );

    my @snaps = grep { $_->{identity} eq 'ws:collectors' } @envelopes;
    ok( @snaps >= 1 && ( grep { ref $_->{payload} eq 'HASH' && $_->{payload}{array} } @snaps ) >= 1,
        'universal: the collectors snapshot arrives in an envelope, its payload the snapshot value itself, not a string' );

    my @status = grep { $_->{identity} eq 'ws:cmd@d2.ws.status' } @envelopes;
    ok( @status >= 2 && ( grep { ref $_->{payload} eq 'HASH' } @status ) == @status,
        'universal: status frames arrive in envelopes naming the status identity, their payloads JSON values' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# The machine's non-loopback interface address, or undef,
# through the t/1077 presentation mechanism: an address only
# counts when a listener on this machine can actually be
# reached at it within a few seconds, probed by a spawned
# helper so its timeout cannot hang this file.
sub lan_ip {
    my $s = IO::Socket::INET->new(
        PeerAddr => '192.0.2.1', PeerPort => 9, Proto => 'udp' );
    return undef if !$s;
    my $ip = $s->sockhost;
    return undef if !$ip || $ip eq '127.0.0.1' || $ip eq '0.0.0.0';
    my $listener = IO::Socket::INET->new(
        LocalAddr => '0.0.0.0', LocalPort => 0,
        Proto => 'tcp', Listen => 1, ReuseAddr => 1,
    );
    return undef if !$listener;
    my $lport = $listener->sockport;
    require Developer::Dashboard::GoRoutine;
    my $probe = "use IO::Socket::INET (); my \$c = IO::Socket::INET->new( PeerAddr => '$ip', PeerPort => $lport, Proto => 'tcp', Timeout => 3 ); exit( \$c ? 0 : 1 );";
    my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, '-e', $probe ], {} );
    my $deadline = time() + 8;
    my $exited;
    while ( time() < $deadline ) {
        if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) { $exited = 1; last }
        Time::HiRes::sleep(0.1);
    }
    if ( !$exited ) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        close $listener;
        return undef;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid);
    close $listener;
    return ( defined $status && $status == 0 ) ? $ip : undef;
}

# Give a producer started by a wrongly-accepting gate its
# short idle window to die, so this file never leaves one
# behind on any path. Cleanup only, never an assertion.
sub drain_producer {
    my ( $server, $identity ) = @_;
    my $deadline = time() + 6;
    while ( time() < $deadline && $server->producer_count($identity) > 0 ) {
        Time::HiRes::sleep(0.2);
    }
}

# The refusal shape: a session-less command subscription is
# refused in an envelope naming the identity it answers.
# Item 92 re-pin: a loopback peer is exempt from the gate, so
# the control is presented from a non-loopback peer, against a
# wide-bind server with a short idle window, through the
# t/1077 presentation mechanism; where no such peer can be
# presented, the control skips by name. The refusal assertions
# are unchanged in substance.
SKIP: {
    my $lan = lan_ip();
    skip 'a non-loopback peer could not be presented in this environment', 3 if !$lan;

    my $wide_port = Local::WebSocketProbe::free_port();
    Local::WebSocketProbe::set_web_config( $config,
        { host => '0.0.0.0', websocket_port => $wide_port } );
    my $wide = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 );
    my $wide_started = eval { $wide->start; 1 };

    SKIP: {
        skip 'the wide-bind server did not start', 3 if !$wide_started;

        my ( $probe_sock, undef ) = Local::WebSocketProbe::ws_handshake( $wide_port, host => $lan );
        my $presented = 0;
        if ($probe_sock) {
            Local::WebSocketProbe::ws_send_text( $probe_sock, $AAA );
            my ( $op, undef ) = eval { Local::WebSocketProbe::ws_recv_frame( $probe_sock, 5 ) };
            $presented = defined $op;
            close $probe_sock;
            drain_producer( $wide, $AAA );
        }
        skip 'a non-loopback peer could not be presented in this environment', 3 if !$presented;

        local $SIG{PIPE} = 'IGNORE';
        my ( $c, undef ) = Local::WebSocketProbe::ws_handshake( $wide_port, host => $lan );
        Local::WebSocketProbe::ws_send_text( $c, $AAA );
        my $frames = collect_frames( $c, 4 );
        my @refusals = grep { /refus/i } @$frames;
        ok( @refusals >= 1, 'control: the session-less command subscription is refused' );
        my $env = @refusals ? envelope( $refusals[0] ) : undef;
        ok( $env && $env->{identity} eq $AAA,
            'refusal: the refusal is an envelope naming the identity it answers' );
        ok( $env && !ref $env->{payload} && $env->{payload} =~ /helper login is required/,
            'refusal: the envelope payload names the cause' );
        Local::WebSocketProbe::ws_send_close($c);
        close $c;
        drain_producer( $wide, $AAA );
    }
    eval { $wide->stop } if $wide_started;
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
}

$server->stop;
done_testing();

__END__

=head1 NAME

websocket-command-frame-envelope - item 87 acceptance pins, server half

=head1 PURPOSE

Pin the wire shape of command output frames and command
subscription refusals: a JSON envelope carrying identity and
text, so a client can route every frame to its own handler.

=head1 WHY IT EXISTS

In 6.44 command output travels as bare text with no identity
on the wire, so the shipped client delivers every command
frame to every command handler; refusals are likewise bare
and broadcast. Reproduced live against the 6.44 release.

=head1 WHEN TO USE

Run when the WebSocket frame shape, the producer output path
or the subscription refusal path changes.

=head1 HOW TO USE

prove -Ilib t/1065-websocket-command-frame-envelope.t

=head1 WHAT USES IT

The item 87 TDD branch and the AMD64 proof over it. The
client half is pinned in t/1066, the protocol error in
t/1067.

=head1 EXAMPLES

One connection holding ws:cmd@wsroute.aaa and
ws:cmd@wsroute.bbb receives only envelopes naming their own
producer; a session-less subscription from a non-loopback
peer receives an envelope naming the attempted identity and
the refusal cause.

=head1 EXPECTED STATE

Red at the item 85 head on the envelope and refusal-shape
assertions, the streaming controls passing; green whole on
the implemented head.

=cut
