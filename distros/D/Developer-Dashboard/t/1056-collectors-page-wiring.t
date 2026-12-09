use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

# The indicators commission, AC1 (page half), AC4 and AC6 (page
# half): the dashboard page's top-status script opens exactly one
# WebSocket connection carrying the ws:collectors subscription, the
# Ajax polling of /system/status for the top indicators is gone from
# that script, and the script carries a reconnect path for when the
# socket drops. These are behaviour-plus-wiring pins on the shipped
# page, on the pattern accepted for item 80's AC9: the page's script
# cannot be executed by this harness, so its wiring is pinned where
# it ships, in Developer::Dashboard::Web::App.

my $app_pm = File::Spec->catfile( $Bin, '..', 'lib', 'Developer', 'Dashboard', 'Web', 'App.pm' );
open my $fh, '<', $app_pm or die "cannot read $app_pm: $!";
my $source = do { local $/; <$fh> };
close $fh;

# The top-status script block: from the renderTopStatus definition
# back to its opening script tag and forward to the closing tag.
my $anchor = index( $source, 'function renderTopStatus' );
ok( $anchor >= 0, 'the page still ships its top-status script' );
my $block = '';
if ( $anchor >= 0 ) {
    my $start = rindex( $source, '<script>', $anchor );
    my $end   = index( $source, '</script>', $anchor );
    $block = substr( $source, $start, $end - $start ) if $start >= 0 && $end > $start;
}

my $ws_count = () = $block =~ /new WebSocket\(/g;
is( $ws_count, 1, 'the top-status script opens exactly one WebSocket connection (AC1)' );
like( $block, qr/ws:collectors/, 'the one connection carries the ws:collectors subscription' );
like( $block, qr/7531|websocket/i, 'the script addresses the WebSocket server' );
like( $block, qr/onmessage|addEventListener\(\s*.message./,
    'the script paints from stream messages' );
like( $block, qr/getElementById\(\s*.status-on-top.\s*\)|status-on-top/,
    'the stream still paints into the top-status element' );
like( $block, qr/onclose|addEventListener\(\s*.close./,
    'the script handles a dropped socket with a reconnect path (AC6)' );
unlike( $block, qr{/system/status}, 'the top-status script no longer names the Ajax status endpoint (AC4)' );
unlike( $block, qr/fetch\(/, 'the top-status script performs no Ajax fetch at all (AC4)' );

# Q finding on PR 203 (Ryan, 9 Dec 2026): the connection line
# hardcodes the ws scheme, so on a page served over HTTPS - the
# product's SSL front-proxy shape - the browser blocks the socket
# as mixed content and the indicators never update. The script must
# derive the scheme from the page's own protocol, wss on an https
# page and ws on a plain one.
unlike( $block, qr/['"]ws:\/\//, 'the connection line hardcodes no ws scheme (mixed content)' );
like( $block, qr/location\.protocol/, 'the scheme is derived from the page protocol' );
like( $block, qr/wss/, 'the derived scheme has a wss form for https pages' );

done_testing();

__END__

=head1 NAME

t/1056-collectors-page-wiring.t - the dashboard page's indicator wiring moves to the WebSocket

=head1 PURPOSE

Pins the page half of AC1, AC4 and the page half of AC6 of the
indicators commission, as behaviour-plus-wiring source pins on the
shipped page script in Developer::Dashboard::Web::App: exactly one
WebSocket connection with the ws:collectors subscription, no Ajax
polling of /system/status for the top indicators, and a reconnect
path when the socket drops.

=head1 WHY IT EXISTS

The commission removes the page's five-second Ajax poll for the top
collector indicators and makes the WebSocket stream their only
update path. The page's script cannot be executed by the test
harness, so - on the pattern accepted for item 80's AC9 - the wiring
is pinned where it ships: if the poll creeps back, or a second
connection opens per page, or the reconnect path is lost, this file
goes red.

=head1 WHEN TO USE

Run when changing the dashboard page's top-status script or the
indicator update path in the web application.

=head1 HOW TO USE

Run with prove from the repository root. The file reads the web
application's source and asserts on its top-status script block
only; it starts no server.

=head1 WHAT USES IT

The indicators commission TDD branch; Robin's page-side
implementation is verified against it.

=head1 EXAMPLES

The shipped script block at the commissioning base polls
fetch('/system/status') on a five-second interval and opens no
WebSocket, so the connection and Ajax assertions fail there; they
pass once the block subscribes to ws:collectors instead.

=head1 EXPECTED STATE

Red at the commissioning base for the reasons in EXAMPLES; green
once the page's indicator wiring moves to the stream.

=cut
