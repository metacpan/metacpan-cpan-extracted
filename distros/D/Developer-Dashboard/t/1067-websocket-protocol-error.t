use strict;
use warnings;

# NAME: websocket-protocol-error - item 87 acceptance pins:
# a stable protocol error for unsupported or malformed
# client frames.
#
# PURPOSE: Pin the error contract for client frames the
# protocol does not support. Any frame that is not a
# subscription, an unsubscribe, a send or another supported
# operation draws one protocol error frame beginning
# "Protocol error:" and naming the problem, the connection
# stays open, and the connection remains fully usable for
# supported frames afterwards. The error is its own stable
# shape, distinct from a subscription refusal.
#
# WHY IT EXISTS: On the 6.44 line an unsupported frame falls
# through into subscription parsing and is answered as a
# malformed subscription, which misdescribes the problem (a
# client that sent a well-formed frame of an unsupported
# kind is told its subscription was malformed) and gives
# clients no stable error to handle. Reproduced live against
# the 6.44 release with the client's own send frame. Item 85
# gives send its operation; this pin covers every remaining
# unsupported or malformed frame shape.
#
# WHEN TO USE: Run when the client frame grammar or the
# server frame dispatch changes.
#
# HOW TO USE: prove -Ilib t/1067-websocket-protocol-error.t
#
# WHAT USES IT: The item 87 TDD branch and the AMD64 proof
# over it.
#
# EXAMPLES: A connection sends "frobnicate xyz" and receives
# one "Protocol error:" frame; it then subscribes a command
# on the same connection and streams normally. A second
# unsupported frame draws a second protocol error.
#
# EXPECTED STATE: Red at the item 85 head: the unsupported
# frame is answered as a malformed subscription, so the
# protocol error assertions fail while the connection
# controls pass. On the implemented head every assertion
# passes.

use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use Time::HiRes ();

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::WebSocket;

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
_write( File::Spec->catfile( $skill_dir, 'cli', 'aaa' ),
        "#!$^X\nuse strict;\nuse warnings;\n\$| = 1;\n"
      . "my \$n = 0;\nwhile (1) { \$n++; print \"AAA line \$n\\n\"; select(undef, undef, undef, 0.3); }\n" );
chmod 0755, File::Spec->catfile( $skill_dir, 'cli', 'aaa' );

my $COOKIE;
{
    my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
    $auth->add_user( username => 'ws-helper', password => 'ws-helper-password' );
    my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
    my $session  = $sessions->create( username => 'ws-helper', remote_addr => '127.0.0.1' );
    $COOKIE = 'dashboard_session=' . $session->{session_id};
}

my $server  = Developer::Dashboard::WebSocket->new( paths => $paths, idle_seconds => 30 );
my $started = eval { $server->start; 1 };
ok( $started, 'setup: the WebSocket server starts' );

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

{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'frobnicate xyz' );
    my $frames = collect_frames( $c, 3 );
    my @errors = grep { /^Protocol error:/ } @$frames;
    ok( @errors == 1, 'protocol error: an unsupported frame draws exactly one protocol error frame' );
    ok( ( $errors[0] // '' ) =~ /not a supported|unsupported/i,
        'protocol error: the error names the problem - the frame is not a supported operation' );
    ok( ( grep { /^Subscription refused/ } @$frames ) == 0,
        'protocol error: the answer is not dressed as a subscription refusal' );

    Local::WebSocketProbe::ws_send_text( $c, 'teleport ws:collectors' );
    my $frames2 = collect_frames( $c, 3 );
    ok( ( grep { /^Protocol error:/ } @$frames2 ) == 1,
        'protocol error: a second unsupported frame draws its own protocol error' );

    Local::WebSocketProbe::ws_send_text( $c, 'ws:cmd@wsroute.aaa' );
    my $frames3 = collect_frames( $c, 4 );
    ok( ( grep { /AAA line/ } @$frames3 ) >= 2,
        'control: the same connection still subscribes and streams after the errors' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

# A send frame with no identity token at all cannot be parsed
# as a send: there is no identity to answer for, so it belongs
# to this file's class - exactly one bare protocol error frame,
# never an enveloped refusal and never a null identity on the
# wire - and the connection stays usable (Q point on PR 221,
# ruled by Ryan on Robin's evidence, 9 Dec 2026).
{
    my $c = conn( cookie => $COOKIE );
    Local::WebSocketProbe::ws_send_text( $c, 'send   ' );
    my $frames = collect_frames( $c, 3 );
    ok( ( grep { /^Protocol error:/ } @$frames ) == 1,
        'protocol error: a send frame with no identity token draws exactly one protocol error frame' );
    ok( ( grep { /"identity":null|Subscription refused/ } @$frames ) == 0,
        'protocol error: the tokenless send draws no enveloped refusal and no null identity' );
    Local::WebSocketProbe::ws_send_text( $c, 'ws:cmd@wsroute.aaa' );
    my $frames2 = collect_frames( $c, 4 );
    ok( ( grep { /AAA line/ } @$frames2 ) >= 2,
        'control: the connection still subscribes and streams after the tokenless send' );
    Local::WebSocketProbe::ws_send_close($c);
    close $c;
}

$server->stop;
done_testing();

__END__

=head1 NAME

websocket-protocol-error - item 87 acceptance pins: the protocol error

=head1 PURPOSE

Pin the stable error for unsupported or malformed client
frames: one frame beginning "Protocol error:" naming the
problem, distinct from a subscription refusal, the
connection left open and usable.

=head1 WHY IT EXISTS

On the 6.44 line an unsupported frame falls through into
subscription parsing and is answered as a malformed
subscription, misdescribing the problem and giving clients
no stable error to handle.

=head1 WHEN TO USE

Run when the client frame grammar or the server frame
dispatch changes.

=head1 HOW TO USE

prove -Ilib t/1067-websocket-protocol-error.t

=head1 WHAT USES IT

The item 87 TDD branch and the AMD64 proof over it.

=head1 EXAMPLES

"frobnicate xyz" draws one protocol error; the same
connection then subscribes a command and streams normally.

=head1 EXPECTED STATE

Red at the item 85 head on the protocol error assertions,
the connection controls passing; green whole on the
implemented head.

=cut
