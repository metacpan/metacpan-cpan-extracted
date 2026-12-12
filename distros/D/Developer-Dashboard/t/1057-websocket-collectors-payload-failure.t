use strict;
use warnings;

use Capture::Tiny qw(capture_stderr);
use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use Config ();
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Collector;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;

# Q finding on PR 203 (Ryan, 9 Dec 2026): the WebSocket module's
# _status_payload wraps the /system/status payload builder in an
# eval and returns undef with no diagnostic when it throws, so a
# broken builder leaves a subscriber with no snapshot and no push
# until a row changes - and with the Ajax poll gone, the page's
# indicators stay blank with nothing in any log. The fix's shape,
# pinned here: when the payload builder throws, a warning naming
# the failure is emitted, and still no snapshot is sent; when the
# builder recovers, snapshots flow again.
#
# The builder is made to throw by corrupting the fixture
# collector's indicator record (status.json under an indicators
# root): the sync's decode of that file is not eval-guarded, so the
# throw propagates out of the payload builder exactly as a real
# breakage would.

my $LOADED = eval { require Developer::Dashboard::WebSocket; 1 };

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $port = Local::WebSocketProbe::free_port();

my $job = {
    name      => 'indrun',
    command   => q{perl -e "print qq(tick ), time(), qq(\n)"},
    cwd       => 'home',
    interval  => 1,
    indicator => { name => 'indrun', icon => 'R', priority => 1 },
};
$config->save_global( { %{ $config->load_global }, collectors => [$job] } );
Local::WebSocketProbe::set_web_config( $config, { websocket_port => $port } );
Developer::Dashboard::Collector->new( paths => $paths )->write_job($job);

my $server = $LOADED ? Developer::Dashboard::WebSocket->new( paths => $paths ) : undef;
my $started = $server && eval { $server->start; 1 };
SKIP: {
    skip 'this perl is built without interpreter threads', 1
      if !$Config::Config{useithreads};
    ok( $started, 'the WebSocket server starts' );
}

my $JSON = JSON::PP->new;
sub read_snapshot {
    my ( $sock, $seconds ) = @_;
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
          if $decoded && ref($decoded) eq 'HASH' && $decoded->{hash} && $decoded->{hash}{indrun};
    }
    return undef;
}
sub slurp {
    my ($file) = @_;
    open my $fh, '<', $file or return undef;
    local $/;
    my $raw = <$fh>;
    close $fh;
    return $raw;
}
sub write_file {
    my ( $file, $raw ) = @_;
    open my $fh, '>', $file or die "cannot write $file: $!";
    print $fh $raw;
    close $fh;
}

SKIP: {
    skip 'server did not start', 5 if !$started;

    # Control: with the builder healthy, a subscription is answered
    # with the snapshot.
    my ( $one, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $one, 'ws:collectors' );
    my $snapshot = read_snapshot( $one, 8 );
    ok( $snapshot, 'control: a healthy builder answers with the snapshot' );
    close $one;

    # Break the builder: corrupt indrun's indicator record wherever
    # it stands under the indicators roots.
    my @record_files = grep { -f $_ }
      map { File::Spec->catfile( $_, 'indrun', 'status.json' ) } $paths->indicators_roots;
    ok( scalar(@record_files) >= 1, 'the fixture indicator record exists to corrupt' )
      or diag 'roots: ' . join( ', ', $paths->indicators_roots );
    my %original = map { $_ => slurp($_) } @record_files;
    write_file( $_, "this is not json\n" ) for @record_files;

    # A fresh subscription now gets no snapshot - and the failure
    # must not be silent: a warning naming it reaches the server's
    # stderr during the attempt.
    my ( $two, undef ) = Local::WebSocketProbe::ws_handshake($port);
    my $no_snapshot;
    my $captured = capture_stderr {
        Local::WebSocketProbe::ws_send_text( $two, 'ws:collectors' );
        $no_snapshot = !read_snapshot( $two, 8 );
    };
    ok( $no_snapshot, 'with the builder broken, no snapshot is sent' );
    like( $captured, qr/status payload|indicator|websocket/i,
        'a warning naming the failure is emitted while the builder is broken' )
      or diag 'captured stderr: ' . substr( $captured // '', 0, 400 );
    close $two;

    # Recovery: restore the record, and snapshots flow again.
    write_file( $_, $original{$_} ) for @record_files;
    my ( $three, undef ) = Local::WebSocketProbe::ws_handshake($port);
    Local::WebSocketProbe::ws_send_text( $three, 'ws:collectors' );
    my $recovered = read_snapshot( $three, 8 );
    ok( $recovered, 'with the record restored, the snapshot flows again' );
    close $three;
}

$server->stop if $server && $started;

done_testing();

__END__

=head1 NAME

t/1057-websocket-collectors-payload-failure.t - a throwing status payload builder warns instead of failing silent

=head1 PURPOSE

Pins the fix shape for the PR 203 Q finding on the ws:collectors
snapshot path: when the /system/status payload builder throws, the
WebSocket module emits a warning naming the failure and sends no
snapshot, rather than returning undef in silence; when the builder
recovers, snapshots flow again.

=head1 WHY IT EXISTS

With the Ajax poll removed, the WebSocket stream is the indicators'
only update path. A silently swallowed builder failure leaves the
page blank with nothing in any log - the worst failure shape this
feature can have. This file breaks the builder for real, by
corrupting the fixture collector's indicator record so the sync's
decode throws, and proves the failure is loud and the recovery is
clean.

=head1 WHEN TO USE

Run when changing the ws:collectors producer, its payload builder
call, or its error handling in the WebSocket module.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home, corrupts and restores the indicator record on disk,
and captures the server process's stderr around the broken window.

=head1 WHAT USES IT

The item 82 TDD branch; Robin's fix for the silent snapshot failure
is verified against it.

=head1 EXAMPLES

With indrun's status.json replaced by non-JSON text, a fresh
ws:collectors subscription receives no frame within the window,
and the captured stderr carries a warning about the status
payload failure; restoring the file restores the snapshot.

=head1 EXPECTED STATE

At the PR 203 head the no-snapshot half already holds but the
warning assertion fails, because the failure is silent; it passes
once the builder's throw is warned on.

=cut
