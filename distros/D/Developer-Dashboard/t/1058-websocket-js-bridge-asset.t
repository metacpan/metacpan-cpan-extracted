use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Item 84 part 1, acceptance J1 and J6 (Ryan's plan of record,
# 9 Dec 2026), pinned as source and serving facts - the two bridge
# criteria behaviour cannot speak for. J1: the web app serves the
# reusable bridge library at /js/websocket.js, from the built-in
# assets beside /js/jquery.js, with a JavaScript content type. J6:
# the library carries no hardcoded ws:// or wss:// literal; its
# scheme derives from the page's own protocol (the item 82 Q
# lesson: a hardcoded scheme is mixed content waiting to happen).
# The behaviour criteria J2 to J5 are pinned against the real
# server by the Node harness in t/1059.

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $app = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
    config   => $config,
    pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt   => Developer::Dashboard::Prompt->new(
        paths => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);

sub serve {
    my ($path) = @_;
    my $response = $app->handle(
        path        => $path,
        query       => '',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    return $response ? @$response : ();
}

my ( $jquery_status, $jquery_type, $jquery_body ) = serve('/js/jquery.js');
is( $jquery_status, 200, 'control: the bundled jquery asset serves today (J1)' );

my ( $status, $type, $body ) = serve('/js/websocket.js');
is( $status, 200, 'GET /js/websocket.js serves the bridge library (J1)' );
like( $type // '', qr{^application/javascript}, 'the library serves with a JavaScript content type (J1)' );
ok( defined $body && length($body) > 0, 'the library body is non-empty (J1)' );
like( $body // '', qr/D2WS/, 'the served library is the D2WS bridge (J1)' );

unlike( $body // '', qr{ws://},  'the library contains no hardcoded ws:// literal (J6)' );
unlike( $body // '', qr{wss://}, 'the library contains no hardcoded wss:// literal (J6)' );
like( $body // '', qr/location\.protocol/, 'the library derives its scheme from the page protocol (J6)' );

done_testing();

__END__

=head1 NAME

t/1058-websocket-js-bridge-asset.t - the websocket.js bridge asset is served, scheme-clean

=head1 PURPOSE

Pins item 84 criteria J1 and J6: the web app serves the D2WS
bridge library at /js/websocket.js from the built-in assets with a
JavaScript content type, and the library derives its WebSocket
scheme from the page protocol with no hardcoded ws:// or wss://
literal anywhere in it.

=head1 WHY IT EXISTS

J1 and J6 are serving and source facts that the Node behaviour
harness in t/1059 cannot speak for: a library can behave perfectly
in a harness and still be unserved in the product, or carry the
hardcoded scheme that the item 82 Q loop caught on the indicators
page. This file reads both through the real request handler.

=head1 WHEN TO USE

Run when changing the built-in asset routes, the bundled public
assets, or the bridge library's connection code.

=head1 HOW TO USE

Run with prove from the repository root. The file builds its own
fixture home and drives the web app handler in-process, with the
shipped jquery asset as the control.

=head1 WHAT USES IT

The item 84 TDD branch; Robin's bridge implementation and the
indicators migration are verified against it.

=head1 EXAMPLES

At the item 84 base the jquery control serves 200 while
/js/websocket.js does not serve at all, so every J1 assertion and
the J6 derivation assertion fail on the missing library.

=head1 EXPECTED STATE

Red at the item 84 base (no such asset); green once the library is
served from the built-in assets with its scheme derived.

=cut
