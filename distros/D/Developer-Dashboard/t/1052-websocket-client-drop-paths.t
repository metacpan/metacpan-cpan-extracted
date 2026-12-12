use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use IO::Socket::INET;
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Item 80, PR 200 Q round: the client drop paths and the serving
# loop's crash surface.
# Finding 1: a client whose socket fails on write is dropped - the
#   overflow case below makes the failure concrete: a subscriber
#   that never reads lets the stream overflow its out-buffer, the
#   flush attempts fail, and the client must be dropped (entry
#   removed, socket closed, its producer left empty and idle-stamped)
#   instead of being retried for ever. A live but slow client is
#   untouched.
# Finding 2: dropping a client whose socket is already closed still
#   removes its real entry - no zombie keyed on a dead fd.
# Finding 4: a serving-loop failure is surfaced as a warning naming
#   the error, not swallowed by the eval in _serve.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

use JSON::PP ();
my $JSON = JSON::PP->new->allow_nonref;

# Item 87 re-pin helper: the payloads of the envelopes for one
# identity, in arrival order. A frame that is not an envelope for
# that identity becomes the sentinel string, so shape assertions
# fail on it by name.
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}

# Finding 4, as a source pin (the serving loop runs on the engine
# thread; its crash cannot be provoked from the wire): the _serve
# body must surface the caught error as a warning naming the error.
# The error may reach the warning directly ($@ on the warn line) or
# through a lexical captured from $@ inside the body - the capture
# shape is the adjudicated one (the error is read into a lexical
# immediately after the eval, so nothing can reset the global
# before the warning reads it). What the pin forbids is a warning
# that stops naming the error at all.
{
    my $source = do {
        my $path = File::Spec->catfile( Local::WebSocketProbe::repo_root(),
            'lib', 'Developer', 'Dashboard', 'WebSocket.pm' );
        open my $fh, '<', $path or die "cannot read WebSocket.pm: $!";
        local $/;
        <$fh>;
    };
    my ($serve_body) = $source =~ /sub _serve \{(.*?)\n\}/s;
    my $names_error = 0;
    if ($serve_body) {
        $names_error = 1
          if $serve_body =~ /warn[^\n]*\$\@|carp[^\n]*\$\@/;
        if ( !$names_error
            && $serve_body =~ /my\s+\$([A-Za-z_]\w*)\s*=\s*\$\@/ )
        {
            my $captured = $1;
            $names_error = 1
              if $serve_body =~ /warn[^\n]*\$$captured\b|carp[^\n]*\$$captured\b/;
        }
    }
    ok( $names_error,
        'finding 4: _serve surfaces a serving-loop failure as a warning naming the error' );
}

# Finding 1, from the wire.
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $tick_job = {
    name     => 'ws.demo',
    command  => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
my $firehose_job = {
    name     => 'ws.firehose',
    command  => q{perl -e "print q(x) x 1048576, qq(\n)"},
    cwd      => 'home',
    interval => 1,
};
$store->write_job($tick_job);
$store->write_job($firehose_job);
# Finding 2, at the module's own seam: the serving state lives on the
# engine thread and no wire sequence drops the same client twice, so
# the invariant is pinned where it lives - a client record built by
# the module's own accept step, its socket then closed behind its
# back, must still be removed whole by the drop step. The state
# carries a real auth object, as the production state always does
# (item 96): since item 92 the accept step takes its peer decision
# through Auth, so a state without one is outside the accept step's
# contract and dies on the first connection. The block sits after
# the wire fixture's own setup and builds its auth from that
# fixture's paths and files, as production builds it: the folder
# registry behind paths_and_config is a process-wide singleton
# settled by the first home it sees, so a second fixture home in
# the same process would poison the wire fixture's paths.
{
    my $listener = IO::Socket::INET->new(
        LocalAddr => '127.0.0.1', LocalPort => 0,
        Listen => 5, Proto => 'tcp', ReuseAddr => 1,
    );
    ok( $listener, 'finding 2: fixture listener opens' );
    require Developer::Dashboard::Auth;
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    my $peer = IO::Socket::INET->new(
        PeerAddr => '127.0.0.1', PeerPort => $listener->sockport,
        Proto => 'tcp', Timeout => 5,
    );
    $listener->blocking(0);
    my $state = { listener => $listener, clients => {}, producers => {}, auth => $auth };
    Developer::Dashboard::WebSocket::_accept_clients( {}, $state );
    my ($fd) = keys %{ $state->{clients} };
    my $record = $fd ? $state->{clients}{$fd} : undef;
    ok( $record, 'finding 2: the accept step registered the client' );
    SKIP: {
        skip 'accept step did not register a client', 3 if !$record;
        $state->{producers}{'ws:collector:gone'} =
          { subscribers => { $fd => $record }, last_empty_at => undef };
        $record->{subs} = { 'ws:collector:gone' => 1 };
        close $record->{sock};
        Developer::Dashboard::WebSocket::_drop_client( {}, $state, $record );
        is( scalar keys %{ $state->{clients} }, 0,
            'finding 2: dropping a client whose socket is already closed removes its real entry' );
        is( scalar keys %{ $state->{producers}{'ws:collector:gone'}{subscribers} }, 0,
            'finding 2: the drop leaves the producer with no subscribers' );
        ok( $state->{producers}{'ws:collector:gone'}{last_empty_at},
            'finding 2: the producer it fed is idle-stamped' );
    }
    close $peer if $peer;
    close $listener;
}

my @loop_pids;
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    push @loop_pids, $runner->start_loop($tick_job);
    push @loop_pids, $runner->start_loop($firehose_job);
}
ok( @loop_pids == 2, 'finding 1: both fixture collector loops start' );
Time::HiRes::sleep(2.4);

my $server = $LOADED
  ? Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 2 )
  : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'finding 1: the WebSocket server starts' );
}

SKIP: {
    skip 'server did not start', 4 if !$started;

    # The slow client first, while the server is fresh: it reads,
    # pauses, and reads again, and is never dropped.
    my ( $slow, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $slow, 'ws:collector:ws.demo' );
    my @early = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $slow, 1.5 ) );
    ok( ( grep { /^tick \d+$/ } @early ), 'finding 1: the slow client receives its stream' );
    Time::HiRes::sleep(3);
    my @later = payloads_of( 'ws:collector:ws.demo', Local::WebSocketProbe::ws_collect_text( $slow, 1.5 ) );
    ok( ( grep { /^tick \d+$/ } @later ),
        'finding 1: a live but slow client is untouched - still subscribed after a pause' );
    is( $server->producer_count('ws:collector:ws.demo'), 1,
        'finding 1: the slow client producer is still registered' );
    close $slow;

    # The overflow client: it subscribes to the firehose and never
    # reads. Its out-buffer overflows, the flush attempts fail, and
    # the drop must follow: producer emptied, idle-stamped and reaped,
    # and the socket closed by the server.
    my ( $dead, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $dead, 'ws:collector:ws.firehose' );
    my $dropped = 0;
    for ( 1 .. 40 ) {
        Time::HiRes::sleep(0.5);
        if ( $server->producer_count('ws:collector:ws.firehose') == 0 ) { $dropped = 1; last; }
    }
    ok( $dropped,
        'finding 1: a client whose socket fails on write is dropped and its producer reaped' );
    ok( $dropped && Local::WebSocketProbe::ws_socket_closed( $dead, 5 ),
        'finding 1: the dropped client socket is closed by the server' );
    close $dead;
}
eval { $server->stop } if $server;
eval { $runner->stop_loop('ws.demo') }     if @loop_pids;
eval { $runner->stop_loop('ws.firehose') } if @loop_pids;

done_testing();

__END__

=head1 NAME

t/1052-websocket-client-drop-paths.t - pins for the WebSocket client drop paths and the serving crash surface (PR 200 Q round)

=head1 PURPOSE

Prove three behaviours the Q review of PR 200 found missing: a
client whose socket fails on write is dropped whole (entry removed,
socket closed, producers it fed left empty and idle-stamped) while a
live but slow client is untouched; dropping a client whose socket is
already closed still removes its real entry; and a serving-loop
failure is surfaced as a warning naming the error.

=head1 WHY IT EXISTS

The Q review found the write-error leak in _flush_client (on a
syswrite failure the buffer was at most cleared and the client never
dropped, so a dead socket stayed in the table and the loop retried
the same failed write for ever), the null-fd zombie in _drop_client
(it re-took fileno of the socket and guarded on that key, so for an
already-closed socket the guard tested the empty slot and the real
entry was never removed), and the silent eval in _serve (a crashed
serving loop stopped the server with no warning and no log). Each
pin states the behaviour, not the fix shape.

=head1 WHEN TO USE

Run with the item 80 pin set whenever WebSocket.pm's flush, drop,
accept or serving code changes.

=head1 HOW TO USE

prove -Ilib t/1052-websocket-client-drop-paths.t

=head1 WHAT USES IT

Nothing imports this file; it is a test. It uses
Local::WebSocketProbe for the fixture home and the wire shapes, and
the product's own Collector and CollectorRunner for the fixture
collectors. The finding 2 case also calls the module's own accept
and drop steps directly, because the serving state lives on the
engine thread and no wire sequence drops the same client twice; the
record it drops was built by the module's own accept step, so the
pin follows whatever fields the implementation keeps on it.

=head1 EXAMPLES

The firehose collector prints a one-megabyte line every second; the
overflow case subscribes and never reads, then polls producer_count
until the drop and the idle reap show, and checks the server closed
the socket. The slow control subscribes to the one-line-per-second
collector, pauses its reading for three seconds, and is still
subscribed afterwards.

=head1 EXPECTED STATE

Against the code the Q review read, the finding 1 drop case, the
finding 2 removal cases and the finding 4 source case fail; with
the fixes, every assertion passes, including the slow-client
control.

=cut
