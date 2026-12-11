use strict;
use warnings;

# Issue 256 pins: the global header loses its standalone
# WebSocket connection label.
#
# The shared dashboard header renders a connection-state
# element (id status-ws-state) whose text reads connected,
# and the header's inline script rewires that element from
# the WebSocket library's state callback as the socket moves
# between connected and stale. The issue takes the element
# and that wiring out of the shared header. The header's
# regular status indicators stay, rendered and updated as
# today; the transport is untouched.
#
# These pins render the dashboard home page through the
# product's own Web::App, in process, and hold the header's
# rendered shape: no connection label element, no label
# wiring, the indicators and their live-update wiring
# present. The behaviour half - the page feature still
# connecting, subscribing and updating with the label gone -
# is pinned in t/1091 through the header driver.

use File::Spec;
use FindBin qw($Bin);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );

my $auth = Developer::Dashboard::Auth->new( paths => $paths, files => $files );
$auth->add_user(
    username => 'ws-helper',
    password => 'ws-helper-password',
    role     => 'helper',
);
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $session  = $sessions->create(
    username    => 'ws-helper',
    role        => 'helper',
    remote_addr => '127.0.0.1',
);
my $app = Developer::Dashboard::Web::App->new(
    auth   => $auth,
    config => $config,
    pages  => Developer::Dashboard::PageStore->new( paths => $paths ),
    prompt => Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    ),
    runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
    sessions => $sessions,
);

my $response = $app->handle(
    path        => '/',
    query       => '',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1:7890' },
);
my ( $status, undef, $body ) = $response ? @{$response} : ();
my $page = ( $status // 0 ) == 200 ? ( $body // '' ) : '';
ok( $page ne '', 'setup: the dashboard home page renders' );

# The label itself: no connection-state element, and no
# connected label text in the header's indicators area.
ok( $page !~ /id="status-ws-state"/,
    'header: no connection-state element is rendered' );
ok( $page !~ />connected</,
    'header: no standalone connected text label is rendered' );

# The label's wiring: nothing in the page addresses the
# element, so no script can rewrite it between connected
# and stale.
ok( $page !~ /status-ws-state/,
    'header: no page wiring addresses a connection-state element' );

# The regular indicators stay: the top-status area, the
# server context and the clock all render.
ok( $page =~ /id="status-on-top"/, 'header: the top status area still renders' );
ok( $page =~ /id="status-server"/, 'header: the server context still renders' );
ok( $page =~ /id="status-datetime"/, 'header: the datetime still renders' );

# Their live-update wiring stays: the header script still
# connects the library and subscribes to the collectors
# stream, and still paints the top status area from it.
ok( $page =~ /D2WS\.connect\(/, 'header: the page still connects the WebSocket library' );
ok( $page =~ /D2WS\.subscribe\('ws:collectors'/,
    'header: the page still subscribes to the collectors stream' );
ok( $page =~ /getElementById\('status-on-top'\)/,
    'header: the page still paints the top status area from the stream' );

done_testing();

__END__

=head1 NAME

1090-header-ws-label - issue 256 pins for the global header without its WebSocket connection label

=head1 PURPOSE

Pin the rendered shape of the shared dashboard header once the
standalone WebSocket connection label is removed: no
connection-state element, no connected or stale text label, no
wiring that could rewrite one, and the regular status indicators
still rendered with their live-update wiring intact.

=head1 WHY IT EXISTS

Issue 256: the header's connection label duplicated what the
indicators already show and read as one more status to check. The
removal must not take the indicators or their updates with it, so
the absence and the preservation are pinned together, from a page
rendered through the product's own web application.

=head1 WHEN TO USE

Run when the shared header markup, its inline script, or the
WebSocket library's place in the page changes.

=head1 HOW TO USE

prove -Ilib t/1090-header-ws-label.t

=head1 WHAT USES IT

The issue 256 TDD branch and the AMD64 proof over it; the
behaviour half of the same acceptance lives in
t/1091-header-ws-label-driver.t.

=head1 EXAMPLES

At the branch base the label assertions fail - the header still
renders the element and its wiring - while the indicator and
wiring guards pass. On the implemented head every assertion
passes.

=cut
