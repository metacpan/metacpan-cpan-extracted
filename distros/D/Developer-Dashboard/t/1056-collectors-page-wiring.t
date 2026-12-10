use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

# Item 82 AC1 (page half), AC4 and AC6 (page half), re-pointed by
# item 84's J7 (Ryan's plan of record, 9 Dec 2026): the indicators
# page no longer hand-rolls its socket work - it loads the shipped
# bridge library at /js/websocket.js and subscribes through D2WS,
# which owns the one connection, the scheme derivation and the
# reconnect. So this file now pins the library wiring: the page
# loads the library, the top-status script subscribes to
# ws:collectors through D2WS and paints what it receives into
# status-on-top, and the page's own script contains no socket
# construction, no hand-rolled reconnect, no Ajax poll and no
# fetch. The scheme facts moved to t/1058, where the library
# itself is pinned; the behaviour facts live in t/1059. The
# server pins t/1054 and t/1055 stand untouched, as the plan
# requires.
#
# The block under test is the page's top-status script: from the
# '<script>' that precedes 'function renderTopStatus' to the
# first '</script>' after it, read from the shipped module source.

my $app_pm = File::Spec->catfile( $Bin, '..', 'lib', 'Developer', 'Dashboard', 'Web', 'App.pm' );
open my $fh, '<', $app_pm or die "cannot read $app_pm: $!";
local $/;
my $source = <$fh>;
close $fh;

my $anchor = index( $source, 'function renderTopStatus' );
ok( $anchor >= 0, 'the top-status renderer is present in the page source' );
my $start = $anchor >= 0 ? rindex( $source, '<script>', $anchor ) : -1;
my $end   = $anchor >= 0 ? index( $source, '</script>', $anchor ) : -1;
my $block = ( $start >= 0 && $end > $start ) ? substr( $source, $start, $end - $start ) : '';
ok( length($block) > 0, 'the top-status script block is extractable' );

like( $source, qr{/js/websocket\.js}, 'the page loads the shipped bridge library (J7)' );
like( $block, qr/D2WS/, 'the top-status script works through the D2WS bridge (J7)' );
like( $block, qr/subscribe/, 'the top-status script subscribes through the bridge (J7)' );
like( $block, qr/ws:collectors/, 'the one subscription is the all-collectors identity (AC1, AC2)' );
like( $block, qr/status-on-top/, 'received payloads paint into the status-on-top block (AC3)' );
unlike( $block, qr/new WebSocket\(/, 'the page constructs no socket of its own - the library owns it (J7)' );
unlike( $block, qr/connectTopStatus/, 'the hand-rolled connection function is gone (J7)' );
unlike( $block, qr{/system/status}, 'the top-status script no longer names the Ajax status endpoint (AC4)' );
unlike( $block, qr/fetch\(/, 'the top-status script performs no Ajax fetch at all (AC4)' );

done_testing();

__END__

=head1 NAME

t/1056-collectors-page-wiring.t - the indicators page runs on the bridge library

=head1 PURPOSE

Pins the page half of item 82's AC1, AC4 and AC6 as re-pointed
by item 84's J7: the dashboard page loads /js/websocket.js and
its top-status script subscribes to ws:collectors through the
D2WS bridge and paints into status-on-top, with no socket
construction, no hand-rolled reconnect, no Ajax endpoint and no
fetch left in the page's own script.

=head1 WHY IT EXISTS

The migration of the indicators page onto the library is item
84's proof of reuse: if the page kept any of its ad hoc socket
machinery, the library would be an addition rather than the
generalisation Michael commissioned. This file reads the wiring
from the shipped module source, in the item 80 AC9 pattern; the
library's own serving and scheme facts are pinned in t/1058 and
its behaviour in t/1059.

=head1 WHEN TO USE

Run when changing the dashboard page's top-status script, its
script includes, or the bridge library's page-facing API.

=head1 HOW TO USE

Run with prove from the repository root. The file reads the
Web::App module source directly and needs no fixture or server.

=head1 WHAT USES IT

The item 82 and item 84 TDD branches; the indicators migration
is verified against it.

=head1 EXAMPLES

At the item 84 base the page still hand-rolls its socket: it
never loads /js/websocket.js and its script constructs its own
WebSocket through connectTopStatus, so the J7 assertions fail
while the AC4 controls pass.

=head1 EXPECTED STATE

Red on the J7 assertions at the item 84 base; green once the
page runs on the library.

=cut
