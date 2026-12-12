use strict;
use warnings;

# NAME: websocket-liveness - item 87 acceptance pins: the
# connection liveness heartbeat.
#
# PURPOSE: Pin the liveness contract. The server sends a
# liveness frame on every connection at a 15 second cadence,
# enveloped like every other frame under the reserved
# connection identity ws:liveness, its payload an object
# carrying a rising sequence number. Any frame on the
# connection resets the liveness clock - the heartbeat only
# guarantees the floor, so a connection with traffic of its
# own receives no heartbeats. The reserved identity is not
# subscribable.
#
# WHY IT EXISTS: Before this contract a healthy dashboard
# and a dead one look the same from the browser's side: the
# collectors stream speaks only on lifecycle changes, so a
# fully configured dashboard sits silent indefinitely, and a
# user cannot tell "connected, nothing to report" from "not
# working" (the silent-indicators observation against the
# 6.44 release). A guaranteed minimum frame rate makes
# silence itself meaningful: 45 seconds without any frame
# (three missed beats) is a stale connection, pinned on the
# client side in t/1069.
#
# WHEN TO USE: Run when the server loop cadence, the frame
# shape or the reserved identities change.
#
# HOW TO USE: prove -Ilib t/1068-websocket-liveness.t
#
# WHAT USES IT: The item 87 TDD branch and the AMD64 proof
# over it.
#
# EXAMPLES: A connection that subscribes nothing receives
# its first liveness envelope inside 16 seconds and a second
# within a further 17. A connection streaming a fast command
# receives none. Subscribing ws:liveness is refused.
#
# EXPECTED STATE: Red at the item 85 head: no liveness
# frames exist, so the cadence assertions fail while the
# streaming controls pass. On the implemented head every
# assertion passes.

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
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

my $store  = Developer::Dashboard::Collector->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);
my $job = {
    name     => 'indrun',
    command  => q{perl -e "print qq(indrun tick ), time(), qq(\n)"},
    cwd      => 'home',
    interval => 1,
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

my $server  = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 300 );
my $started = eval { $server->start; 1 };
ok( $started, 'setup: the WebSocket server starts' );

sub conn {
    my (%opts) = @_;
    my ( $sock, undef ) = Local::WebSocketProbe::ws_handshake( $port, %opts );
    return $sock;
}

sub envelope {
    my ($frame) = @_;
    my $obj = eval { $JSON->decode($frame) };
    return undef if !$obj || ref $obj ne 'HASH';
    return undef if !defined $obj->{identity} || !exists $obj->{payload};
    return $obj;
}

# Timed collection: returns the frames with their arrival
# offsets from the start of the window.
sub collect_timed {
    my ( $sock, $seconds ) = @_;
    my @frames;
    my $t0       = Time::HiRes::time();
    my $deadline = $t0 + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 1 );
        next if !defined $opcode || $opcode != 1;
        push @frames, [ Time::HiRes::time() - $t0, $payload ];
    }
    return \@frames;
}

sub liveness {
    my ($frames) = @_;
    return [ grep { my $e = envelope( $_->[1] ); $e && $e->{identity} eq 'ws:liveness' } @$frames ];
}

# The cadence on a quiet connection.
{
    my $c = conn();
    my $frames = collect_timed( $c, 36 );
    my $beats  = liveness($frames);
    ok( @$beats >= 2, 'cadence: a quiet connection receives at least two liveness frames in 36 seconds' );
    ok( @$beats && $beats->[0][0] <= 17, 'cadence: the first liveness frame arrives within 17 seconds of connect' );
    my $gap_ok = 1;
    for my $i ( 1 .. $#$beats ) { $gap_ok = 0 if $beats->[$i][0] - $beats->[ $i - 1 ][0] > 17; }
    ok( $gap_ok, 'cadence: consecutive liveness frames are never more than 17 seconds apart' );
    my $first = @$beats ? envelope( $beats->[0][1] ) : undef;
    my $last  = @$beats ? envelope( $beats->[-1][1] ) : undef;
    ok( $first && ref $first->{payload} eq 'HASH' && defined $first->{payload}{seq},
        'shape: the liveness payload is an object carrying a sequence number' );
    ok( $first && $last && ( $last->{payload}{seq} // 0 ) > ( $first->{payload}{seq} // 0 ),
        'shape: the sequence rises between beats' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# The floor only: a busy connection receives no heartbeats,
# because its own traffic keeps resetting the liveness clock.
{
    my $c = conn();
    Local::WebSocketProbe::ws_send_text( $c, 'ws:collector:indrun' );
    my $frames = collect_timed( $c, 20 );
    my @ticks = grep { $_->[1] =~ /indrun tick/ } @$frames;
    ok( @ticks >= 10, 'control: the collector stream is busy throughout the window' );
    ok( @{ liveness($frames) } == 0,
        'floor: no liveness frame arrives while the connection has traffic of its own' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# The reserved identity sits outside the subscription
# grammar, so no client can subscribe to it by name: the
# attempt is answered by the grammar-failure refusal enveloped
# under the attempted identity - that shape alone, tightened
# on the PR 221 ruling (Ryan, on Robin's evidence, 9 Dec
# 2026) - never accepted as a subscription.
{
    my $c = conn();
    Local::WebSocketProbe::ws_send_text( $c, 'ws:liveness' );
    my $frames = collect_timed( $c, 4 );
    my @answers = grep {
        my $e = envelope( $_->[1] );
        $e && ( $e->{identity} // '' ) eq 'ws:liveness'
          && defined $e->{payload} && !ref $e->{payload} && $e->{payload} =~ /refus/i;
    } @$frames;
    ok( @answers >= 1,
        'reserved: subscribing the liveness identity is answered by a refusal envelope naming it, and it cannot be subscribed by name' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

$server->stop;
done_testing();

__END__

=head1 NAME

websocket-liveness - item 87 acceptance pins: the connection liveness heartbeat

=head1 PURPOSE

Pin the liveness contract: a liveness envelope under the
reserved ws:liveness identity at a 15 second cadence on
every connection, any other frame resetting the clock, the
reserved identity not subscribable.

=head1 WHY IT EXISTS

A stream that speaks only on lifecycle changes leaves a
healthy dashboard indistinguishable from a dead one; a
guaranteed minimum frame rate makes 45 seconds of silence
a meaningful stale signal on the client side.

=head1 WHEN TO USE

Run when the server loop cadence, the frame shape or the
reserved identities change.

=head1 HOW TO USE

prove -Ilib t/1068-websocket-liveness.t

=head1 WHAT USES IT

The item 87 TDD branch and the AMD64 proof over it. The
client half is pinned in t/1069.

=head1 EXAMPLES

A quiet connection receives liveness envelopes at the
cadence with rising sequence numbers; a busy connection
receives none; subscribing ws:liveness is refused.

=head1 EXPECTED STATE

Red at the item 85 head on the cadence and shape assertions;
green whole on the implemented head.

=cut
