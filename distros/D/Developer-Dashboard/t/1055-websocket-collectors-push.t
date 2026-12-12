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

# The indicators commission, AC3, AC5 and AC7, under Ryan's ruling
# of 9 Dec 2026: the push contract is the /system/status payload's
# own transitions - when a collector's row in that payload changes,
# the change is pushed on the ws:collectors stream at the moment it
# happens. Two listeners on the identity share one producer, and a
# collector whose row does not change is never pushed.
#
# The probed status semantics this file is built on (Faye, 9 Dec
# 2026, through the real /system/status handler): a registered
# collector that has never run shows the alert icon; when its first
# tick begins the row moves to the in-flight icon; when the first
# tick completes it moves to the green icon and stays there between
# ticks. Stopping a collector's loop produces NO row transition in
# either state - mid-tick the in-flight icon stood unchanged across
# 8 seconds of polls, and after completion the green icon stood
# unchanged across 10 seconds - because the indicator record is
# driven by run records and a killed loop writes none. So a stop
# that changes no row pushes nothing, and the legs below are the
# transitions that exist: start, then first completion.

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

# indrun's tick prints, then sleeps three seconds, so its in-flight
# window is wide enough to observe before the completion lands.
# indstop is registered and never started: its row must never move.
my @jobs = (
    {
        name      => 'indrun',
        command   => q{perl -e "print qq(tick ), time(), qq(\n); sleep 3"},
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
sub ajax_status_of {
    my ($name) = @_;
    my $payload = ajax_payload();
    return $payload && $payload->{hash}{$name} ? $payload->{hash}{$name}{status} : undef;
}
sub wait_ajax_status {
    my ( $name, $want, $seconds ) = @_;
    my $deadline = time() + $seconds;
    while ( time() < $deadline ) {
        my $status = ajax_status_of($name);
        return $status if defined $status && defined $want && $status eq $want;
        return $status if defined $status && !defined $want;
        Time::HiRes::sleep(0.4);
    }
    return undef;
}
sub start_loop {
    my ($job) = @_;
    no warnings qw(redefine once);
    local *Developer::Dashboard::CollectorRunner::sleep = sub {
        my ($seconds) = @_;
        return Time::HiRes::sleep($seconds) if !defined $seconds;
        return Time::HiRes::sleep( $seconds < 1 ? $seconds : 1 );
    };
    push @started_loops, $job->{name};
    return $runner->start_loop($job);
}

# Settle: both rows present, indrun still at its never-run status.
my $alert_status = wait_ajax_status( 'indrun', undef, 20 );
my $settled = defined $alert_status && defined ajax_status_of('indstop');
ok( $settled, 'the fixture settles with both collectors at their never-run status' );

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

sub read_until {
    my ( $sock, $seconds, $want ) = @_;
    my $deadline = time() + $seconds;
    my @seen;
    while ( time() < $deadline ) {
        my ( $opcode, $payload ) = Local::WebSocketProbe::ws_recv_frame( $sock, 2 );
        next if !defined $payload;
        push @seen, $payload;
        my $decoded = eval { $JSON->decode($payload) };
        next if !$decoded || ref($decoded) ne 'HASH';
        # Item 87 re-pin: the snapshot and row shapes travel as the
        # payload of the frame envelope, so they are read there, and
        # only there - a bare shape frame is not a push.
        next if !exists $decoded->{identity};
        $decoded = $decoded->{payload};
        next if !$decoded || ref($decoded) ne 'HASH';
        return ( $decoded, \@seen ) if $want->($decoded);
    }
    return ( undef, \@seen );
}
sub names_status {
    my ( $decoded, $name, $status ) = @_;
    return 0 if !defined $status;
    return 1 if $decoded->{hash} && $decoded->{hash}{$name}
      && defined $decoded->{hash}{$name}{status} && $decoded->{hash}{$name}{status} eq $status;
    return 1 if defined $decoded->{prog} && $decoded->{prog} eq $name
      && defined $decoded->{status} && $decoded->{status} eq $status;
    return 0;
}
sub is_snapshot {
    my ($decoded) = @_;
    return $decoded->{array} && $decoded->{hash} && $decoded->{hash}{indrun} ? 1 : 0;
}

SKIP: {
    skip 'server did not start or the fixture did not settle', 8 if !$started || !$settled;

    my ( $one, undef ) = Local::WebSocketProbe::ws_handshake($port);
    my ( $two, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $one, 'ws:collectors' );
    Local::WebSocketProbe::ws_send_text( $two, 'ws:collectors' );
    my ($snap1) = read_until( $one, 8, \&is_snapshot );
    my ($snap2) = read_until( $two, 8, \&is_snapshot );
    ok( $snap1 && $snap2, 'both listeners receive the initial snapshot' );
    is( $server->producer_count('ws:collectors'), 1,
        'two listeners on the all-collectors identity share one producer (AC5)' );

    # Leg one, the start transition: starting indrun moves its row
    # from the never-run status to the in-flight status, and the
    # stream pushes that row to both listeners with no client
    # traffic in between.
    start_loop( $jobs[0] );
    my $flying_status;
    for ( 1 .. 40 ) {
        my $status = ajax_status_of('indrun');
        if ( defined $status && $status ne $alert_status ) { $flying_status = $status; last; }
        Time::HiRes::sleep(0.4);
    }
    ok( defined $flying_status, 'the Ajax payload shows the in-flight status after the start' );
    my ( $push1, $seen1 ) = read_until( $one, 15,
        sub { names_status( $_[0], 'indrun', $flying_status ) } );
    my ( $push2, $seen2 ) = read_until( $two, 15,
        sub { names_status( $_[0], 'indrun', $flying_status ) } );
    ok( $push1, 'the start transition is pushed to the first listener (AC3)' )
      or diag 'frames seen: ' . join( ' | ', @{ $seen1 || [] } );
    ok( $push2, 'the start transition is pushed to the second listener on the shared producer' )
      or diag 'frames seen: ' . join( ' | ', @{ $seen2 || [] } );

    # Leg two, the completion transition: the first tick completes
    # and the row moves to its completed status; that change is
    # pushed the same way.
    my $done_status;
    for ( 1 .. 50 ) {
        my $status = ajax_status_of('indrun');
        if ( defined $status && defined $flying_status && $status ne $flying_status && $status ne $alert_status ) {
            $done_status = $status;
            last;
        }
        Time::HiRes::sleep(0.4);
    }
    ok( defined $done_status, 'the Ajax payload shows the completed status after the first tick' );
    my ( $push3, $seen3 ) = read_until( $one, 15,
        sub { names_status( $_[0], 'indrun', $done_status ) } );
    ok( $push3, 'the completion transition is pushed as it happens' )
      or diag 'frames seen: ' . join( ' | ', @{ $seen3 || [] } );

    # indstop's row never changed, so no frame may carry it at any
    # status other than its never-run one.
    my @moved_stop = grep {
        my $d = eval { $JSON->decode($_) };
        $d && ref($d) eq 'HASH' && $d->{hash} && $d->{hash}{indstop}
          && defined $d->{hash}{indstop}{status}
          && $d->{hash}{indstop}{status} ne $alert_status;
    } @{ $seen1 || [] }, @{ $seen2 || [] }, @{ $seen3 || [] };
    is( scalar(@moved_stop), 0, 'indstop is never pushed: its row never changed' );

    close $one;
    close $two;
}

$runner->stop_loop('indrun');
$server->stop if $server && $started;

done_testing();

__END__

=head1 NAME

t/1055-websocket-collectors-push.t - status transitions pushed on the all-collectors stream

=head1 PURPOSE

Pins AC3, AC5 and AC7 of the indicators commission under Ryan's
ruling of 9 Dec 2026: the push contract is the /system/status
payload's own transitions. Two listeners on ws:collectors share one
producer, and when a collector's row in that payload changes, the
change is pushed on the one stream to both listeners at the moment
it happens, without any client traffic and without polling by the
listeners; a collector whose row does not change is never pushed.

=head1 WHY IT EXISTS

The indicators page must update the moment a collector's displayed
status changes, from the stream alone. The status semantics were
probed before this file was written (see the header comment): the
rows move on start and on first completion, and a stop moves no
row, so a stop pushes nothing. If the push needed a client prompt,
a second subscription or a per-indicator poll, the Ajax removal
would leave the page stale; this file proves the event path end to
end against the Ajax endpoint's own view of the same changes.

=head1 WHEN TO USE

Run when changing the all-collectors producer, its lifecycle hooks,
the indicator status derivation, or the producer sharing rules.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home, drives collector state through CollectorRunner, reads
the expected rows from the real /system/status handler, and reads
the stream through the Local::WebSocketProbe client.

=head1 WHAT USES IT

The indicators commission TDD branch; Robin's implementation of
the ws:collectors push path is verified against it, and the probed
semantics in the header are part of his brief.

=head1 EXAMPLES

Starting the fixture collector indrun produces, on both subscribed
sockets, a JSON frame naming indrun with the in-flight status the
/system/status endpoint then reports; when its first tick
completes, a second frame carries the completed status. Stopping
the loop afterwards produces no frame, because its row does not
change.

=head1 EXPECTED STATE

At the commissioning base the ws:collectors subscription is refused
as malformed, so the snapshot and push assertions fail; they pass
once the all-collectors producer ships.

=cut
