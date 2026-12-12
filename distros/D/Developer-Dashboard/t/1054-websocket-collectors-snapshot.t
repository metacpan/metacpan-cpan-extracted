use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# The indicators commission, AC1 (server half) and AC2: one
# all-collectors subscription, ws:collectors, is accepted as its own
# identity - a status stream, not a log - and on subscribe the server
# sends an initial snapshot carrying every registered collector's
# current status in the same fields the /system/status Ajax endpoint
# returns today, keyed by collector name. The grammar keeps the
# shipped shapes apart: ws:collectors takes no arguments, and
# ws:collector:all still means a collector named all.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();

my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store = Developer::Dashboard::Collector->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $indicators,
    paths      => $paths,
);

# Fixture teardown: every loop this file starts is reaped at
# interpreter end, pass or fail. A collector daemon left behind
# outlives its temporary home and loads the box the proofs are
# timed on (Peter's sweep of the AMD64 leg, 9 Dec 2026).
my @started_loops;
END { for my $name (@started_loops) { eval { $runner->stop_loop($name) } } }

# The fixture collectors: indrun runs (a long tick, so it stays in its
# working state), indstop is registered and never started, and all is
# a collector literally named all, present to prove the status
# identity cannot collide with it.
my @jobs = (
    {
        name      => 'indrun',
        command   => q{perl -e "print qq(tick ), time(), qq(\n); sleep 30"},
        cwd       => 'home',
        interval  => 1,
        indicator => { name => 'indrun', icon => 'R', priority => 1 },
    },
    {
        name      => 'indstop',
        command   => q{perl -e "print qq(tick ), time(), qq(\n)"},
        cwd       => 'home',
        interval  => 1,
        indicator => { name => 'indstop', icon => 'S', priority => 2 },
    },
    {
        name      => 'all',
        command   => q{perl -e "print qq(alltick ), time(), qq(\n)"},
        cwd       => 'home',
        interval  => 1,
        indicator => { name => 'all', icon => 'A', priority => 3 },
    },
);
$config->save_global( { %{ $config->load_global }, collectors => \@jobs } );
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
$store->write_job($_) for @jobs;

my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);

my $JSON = JSON::PP->new;

# Item 87 re-pin helper: the payloads of the envelopes for one
# identity, in arrival order. A frame that is not an envelope for
# that identity becomes the sentinel string, so shape assertions
# fail on it by name.
my $JSON_ANY = JSON::PP->new->allow_nonref;
sub payloads_of {
    my ( $identity, @frames ) = @_;
    my @out;
    for my $frame (@frames) {
        my $env = eval { $JSON_ANY->decode($frame) };
        push @out,
          ( $env && ref $env eq 'HASH' && ( $env->{identity} // '' ) eq $identity
              && defined $env->{payload} && !ref $env->{payload} )
          ? $env->{payload}
          : '__NOT_AN_ENVELOPE__';
    }
    return @out;
}
sub ajax_payload {
    my $response = $app->handle(
        path        => '/system/status',
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    return undef if !$response || $response->[0] != 200;
    return eval { $JSON->decode( $response->[2] ) };
}

# Start indrun and all; leave indstop registered and stopped. Wait
# until the Ajax payload itself shows indrun and indstop with
# different status fields, so the state the snapshot must carry is
# settled before anyone subscribes.
{
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    $runner->start_loop( $jobs[0] );
    push @started_loops, $jobs[0]{name};
    $runner->start_loop( $jobs[2] );
    push @started_loops, $jobs[2]{name};
}
my $settled;
for ( 1 .. 40 ) {
    my $payload = ajax_payload();
    if (   $payload
        && $payload->{hash}{indrun}
        && $payload->{hash}{indstop}
        && $payload->{hash}{indrun}{status} ne $payload->{hash}{indstop}{status} )
    {
        $settled = $payload;
        last;
    }
    Time::HiRes::sleep(0.5);
}
ok( $settled, 'the Ajax payload settles with indrun and indstop in different states' )
  or diag 'the fixture collectors did not reach distinguishable states';

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

sub read_snapshot {
    my ($sock, $seconds) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 2 );
        next if !defined $payload;
        my $decoded = eval { $JSON->decode($payload) };
        # Item 87 re-pin: the snapshot travels as the payload of the
        # frame envelope, so the snapshot shape is read there, and
        # only there - a bare snapshot frame is not a snapshot.
        $decoded = ( $decoded && ref($decoded) eq 'HASH' && exists $decoded->{identity} )
          ? $decoded->{payload}
          : undef;
        return $decoded
          if $decoded && ref($decoded) eq 'HASH' && $decoded->{array} && $decoded->{hash};
        return { refusal => $payload } if $payload =~ /refus/i;
    }
    return undef;
}

SKIP: {
    skip 'server did not start or the fixture did not settle', 11 if !$started || !$settled;

    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake($port);
    ok( $sock, 'a client connects' );
    Local::WebSocketProbe::ws_send_text( $sock, 'ws:collectors' );
    is( $server->producer_count('ws:collectors'), 1,
        'the all-collectors subscription creates its one producer' );
    my $snapshot = read_snapshot( $sock, 8 );
    ok( $snapshot && !$snapshot->{refusal}, 'the subscription is answered with a snapshot, not a refusal' )
      or diag 'first frame: ' . ( $snapshot ? $JSON->encode($snapshot) : 'none' );
    # The deep compares run on a snapshot and an Ajax read that
    # agree. The fixture rows keep moving - a row crosses its
    # in-flight beat between the setup's settled read and this
    # subscription - so the pair is re-read until a snapshot and
    # a fresh Ajax payload agree exactly, bounded at six further
    # snapshots. A genuine divergence (a field one path drops or
    # renames) never agrees, and the compares below then fail on
    # the final pair with both sides shown: the assertion keeps
    # its full strength, the race does not.
    my $ajax_now = ajax_payload();
    if ( $snapshot && !$snapshot->{refusal} ) {
        my $canon = JSON::PP->new->canonical(1);
        my $sorted = sub {
            my ($payload) = @_;
            return undef if !$payload || !$payload->{array};
            return [ sort { $a->{prog} cmp $b->{prog} } @{ $payload->{array} } ];
        };
        my $agree = sub {
            return 0 if !$ajax_now;
            return $canon->encode( $snapshot->{hash} ) eq $canon->encode( $ajax_now->{hash} )
              && $canon->encode( $sorted->($snapshot) ) eq $canon->encode( $sorted->($ajax_now) )
              && $canon->encode( $snapshot->{status} ) eq $canon->encode( $ajax_now->{status} );
        };
        my $tries = 0;
        while ( !$agree->() && $tries++ < 6 ) {
            my $next = read_snapshot( $sock, 3 );
            last if !$next || $next->{refusal};
            $snapshot = $next;
            $ajax_now = ajax_payload();
        }
    }
    is_deeply(
        $snapshot ? $snapshot->{hash} : undef,
        $ajax_now ? $ajax_now->{hash} : undef,
        'the snapshot hash carries every collector status, keyed by name, in the Ajax fields'
    );
    is_deeply(
        $snapshot ? [ sort { $a->{prog} cmp $b->{prog} } @{ $snapshot->{array} } ] : undef,
        $ajax_now ? [ sort { $a->{prog} cmp $b->{prog} } @{ $ajax_now->{array} } ] : undef,
        'the snapshot array carries the same rows as the Ajax payload'
    );
    is_deeply(
        $snapshot ? $snapshot->{status} : undef,
        $ajax_now ? $ajax_now->{status} : undef,
        'the snapshot carries the same status map as the Ajax payload'
    );
    close $sock;

    # AC6, server half: a fresh subscription after a drop is answered
    # with a fresh snapshot of the current state.
    my ( $again, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $again, 'ws:collectors' );
    my $second = read_snapshot( $again, 8 );
    ok( $second && $second->{hash} && $second->{hash}{indrun},
        'a re-subscription after a drop receives a fresh snapshot' );
    close $again;

    # The identity takes no arguments.
    my ( $arg, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $arg, 'ws:collectors?x=1' );
    my ( undef, $arg_frame ) = Local::WebSocketProbe::ws_recv_frame( $arg, 5 );
    like( $arg_frame // '', qr/refus/i, 'arguments on ws:collectors are refused' );
    close $arg;

    # ws:collector:all is the log of the collector named all, not the
    # status stream: its frames are that collector's log lines.
    my ( $all, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $all, 'ws:collector:all' );
    my @lines = payloads_of( 'ws:collector:all', Local::WebSocketProbe::ws_collect_text( $all, 5 ) );
    ok( ( grep { /^alltick \d+$/ } @lines ) >= 1,
        'ws:collector:all streams the log of the collector named all' )
      or diag 'received: ' . join( ' | ', @lines );
    close $all;
}

$runner->stop_loop('indrun');
$runner->stop_loop('all');
$server->stop if $server && $started;

done_testing();

__END__

=head1 NAME

t/1054-websocket-collectors-snapshot.t - the all-collectors status snapshot over the WebSocket

=head1 PURPOSE

Pins the server half of AC1 and AC2 of the indicators commission: the
ws:collectors identity is accepted as its own subscription, and
subscribing sends an initial snapshot of every registered collector's
status in the /system/status payload shape, keyed by collector name.

=head1 WHY IT EXISTS

The dashboard's top collector indicators move from Ajax polling to
item 80's WebSocket server. The page can only paint from the stream if
the first frame on the all-collectors identity is a complete snapshot
in exactly the fields the Ajax endpoint returns today; this file
proves that shape against the endpoint's own output for the same
fixture state, and proves the new identity cannot collide with a
collector literally named all.

=head1 WHEN TO USE

Run when changing the WebSocket subscription grammar, the
all-collectors producer, or the indicator payload builder.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home and compares the snapshot with the real /system/status
handler's payload for the same home; no network beyond loopback.

=head1 WHAT USES IT

The indicators commission TDD branch; Robin's implementation of the
ws:collectors producer is verified against it.

=head1 EXAMPLES

A subscription to ws:collectors is answered with one JSON frame whose
hash maps indrun, indstop and all to their {prog, alias, status}
rows; ws:collector:all in the same fixture streams alltick log lines.

=head1 EXPECTED STATE

At the commissioning base the ws:collectors subscription is refused
as malformed, so the snapshot assertions fail; they pass once the
all-collectors producer ships.

=cut
