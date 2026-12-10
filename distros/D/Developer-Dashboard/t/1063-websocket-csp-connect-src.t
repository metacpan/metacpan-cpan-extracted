use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use HTTP::Request::Common qw(GET);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;
use Local::PSGITest;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Developer::Dashboard::Web::DancerApp;
use Developer::Dashboard::Web::Server;

# Item 84, the browser-cell defect (Faye's cell verdict, 9 Dec
# 2026, accepted by Ryan): the app serves its pages under a
# Content Security Policy of default-src 'self' with no
# connect-src, so a real browser refuses the page's WebSocket
# connection to the configured endpoint - a different origin by
# port - before any network traffic. The Node drivers cannot see
# CSP and the Perl probe sends no policy, so only the real
# browser cell caught it. These pins hold the ruled fix at the
# served-response level: the policy gains a connect-src of
# exactly 'self' plus the ws and wss forms of the endpoint built
# from the request's host and the configured websocket_port, the
# value follows configuration, nothing else in the policy moves,
# and the header is asserted through both constructions that can
# serve it (Web::Server's psgi_app, and DancerApp built directly
# with the defaults the server passes it) so the two cannot
# drift apart on this directive.
#
# Fixture discipline: each scenario runs entirely inside its own
# made home, with $ENV{HOME} localised to that home for the whole
# scenario - build and serving alike - so each app reads its own
# configuration and no run of this file can write into the
# machine's real dashboard configuration.

# Capture the default headers Web::Server hands DancerApp, by
# wrapping the builder for this process and delegating.
my %captured_defaults;
my $real_build = \&Developer::Dashboard::Web::DancerApp::build_psgi_app;
{
    no warnings 'redefine';
    *Developer::Dashboard::Web::DancerApp::build_psgi_app = sub {
        my ( $class, %args ) = @_;
        %captured_defaults = %{ $args{default_headers} || {} };
        return $real_build->( $class, %args );
    };
}

sub parse_csp {
    my ($header) = @_;
    my %directives;
    return \%directives if !defined $header;
    for my $part ( split /;/, $header ) {
        $part =~ s/^\s+//;
        $part =~ s/\s+$//;
        next if $part eq '';
        my ( $name, @tokens ) = split /\s+/, $part;
        $directives{$name} = \@tokens;
    }
    return \%directives;
}

sub served_csp {
    my ( $psgi_app, $url ) = @_;
    my $csp;
    Local::PSGITest::test_psgi $psgi_app, sub {
        my ($cb) = @_;
        my $res = $cb->( GET $url );
        $csp = $res->header('Content-Security-Policy');
    };
    return $csp;
}

sub served_csp_host {
    my ( $psgi_app, $url, $host ) = @_;
    my $csp;
    Local::PSGITest::test_psgi $psgi_app, sub {
        my ($cb) = @_;
        my $res = $cb->( GET $url, Host => $host );
        $csp = $res->header('Content-Security-Policy');
    };
    return $csp;
}

# One whole scenario inside its own home: build the app and the
# server chain with the given websocket_port, serve the asset
# page under two request hosts, and serve it again through a
# DancerApp built directly with the captured server defaults.
# Returns the three CSP header values.
sub scenario {
    my ($ws_port) = @_;
    my $home = Local::WebSocketProbe::make_home();
    local $ENV{HOME} = $home;
    my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
    Local::WebSocketProbe::set_web_config( $config, { websocket_port => $ws_port } );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
        config   => $config,
        pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
        prompt   => Developer::Dashboard::Prompt->new(
            paths      => $paths,
            indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
        ),
        runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    my $server = Developer::Dashboard::Web::Server->new(
        app   => $app,
        paths => $paths,
        host  => '127.0.0.1',
        port  => 7891,
    );
    my $psgi_app = $server->psgi_app;
    my $csp_main  = served_csp( $psgi_app, 'http://dash.test:7891/js/websocket.js' );
    my $csp_other = served_csp( $psgi_app, 'http://other.test:7891/js/websocket.js' );
    my $direct_app = $real_build->(
        'Developer::Dashboard::Web::DancerApp',
        app             => $app,
        default_headers => {%captured_defaults},
        paths           => $paths,
    );
    my $csp_direct = served_csp( $direct_app, 'http://dash.test:7891/js/websocket.js' );
    my $csp_semi  = served_csp_host( $psgi_app, 'http://127.0.0.1:7891/js/websocket.js', 'evil.com;script-src:*' );
    my $csp_comma = served_csp_host( $psgi_app, 'http://127.0.0.1:7891/js/websocket.js', 'evil.com,script-src:*' );
    return ( $csp_main, $csp_other, $csp_direct, $csp_semi, $csp_comma );
}

my %SHIPPED = (
    'default-src'     => [qw('self' 'unsafe-inline' data:)],
    'img-src'         => [qw('self' data:)],
    'style-src'       => [qw('self' 'unsafe-inline')],
    'script-src'      => [qw('self' 'unsafe-inline')],
    'frame-ancestors' => [qw('none')],
    'base-uri'        => [qw('self')],
    'form-action'     => [qw('self')],
);

my $SHIPPED_DEFAULT =
    q{default-src 'self' 'unsafe-inline' data:; img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'};

# The main case: websocket_port 7539, page requested as dash.test.
my ( $csp, $csp_other, $csp_direct, $csp_semi, $csp_comma ) = scenario(7539);
ok( defined $csp && length $csp, 'the served page carries a Content-Security-Policy header' );
my $d = parse_csp($csp);
ok( $d->{'connect-src'}, 'the policy carries a connect-src directive' );
is_deeply(
    $d->{'connect-src'},
    [ "'self'", 'ws://dash.test:7539', 'wss://dash.test:7539' ],
    'connect-src is exactly self plus the ws and wss forms of the endpoint from the request host and the configured port'
);
ok( $csp !~ /(?:^|[;\s])wss?:(?!\/\/)/ && $csp !~ /\*/,
    'no bare ws or wss scheme token and no wildcard anywhere in the policy' );
my %rest = %$d;
delete $rest{'connect-src'};
is_deeply( \%rest, \%SHIPPED, 'every other directive stands exactly as shipped' );

# The host follows the request: the same app under another Host
# names that host in the endpoint.
my $d_other = parse_csp($csp_other);
is_deeply(
    $d_other->{'connect-src'},
    [ "'self'", 'ws://other.test:7539', 'wss://other.test:7539' ],
    'the endpoint host follows the request host'
);

# The port follows configuration: a differently configured app,
# in its own home, names its own port, and not the first one's.
my ($csp_2) = scenario(7541);
my $d_2 = parse_csp($csp_2);
is_deeply(
    $d_2->{'connect-src'},
    [ "'self'", 'ws://dash.test:7541', 'wss://dash.test:7541' ],
    'the endpoint port follows the configured websocket_port'
);

# The drift guard: DancerApp built directly with the defaults
# the server passes it serves the same connect-src, so the two
# constructions cannot disagree on this directive.
my $d_direct = parse_csp($csp_direct);
is_deeply(
    $d_direct->{'connect-src'},
    [ "'self'", 'ws://dash.test:7539', 'wss://dash.test:7539' ],
    'the directly built DancerApp serves the same connect-src as the server chain'
);

# The Q finding (PR 207, CWE-116): the widening embeds the
# request Host in the policy, so a Host carrying CSP delimiter
# characters outside the hostname class must receive the policy
# UNWIDENED - byte-identical to the shipped default, no
# connect-src added - never a policy with an injected directive.
is( $csp_semi, $SHIPPED_DEFAULT,
    'a Host carrying a semicolon receives the shipped policy byte-identical, unwidened' );
is( $csp_comma, $SHIPPED_DEFAULT,
    'a Host carrying a comma receives the shipped policy byte-identical, unwidened' );

done_testing();

__END__

=head1 NAME

t/1063-websocket-csp-connect-src.t - the served CSP permits the configured WebSocket endpoint

=head1 PURPOSE

Pins the fix for the browser-cell defect of item 84: the app's
Content Security Policy must carry a connect-src of 'self' plus
the ws and wss forms of the WebSocket endpoint built from the
request's host and the configured websocket_port, following
configuration exactly, with no other directive loosened, asserted
on real served responses through both serving constructions.

=head1 WHY IT EXISTS

A real browser enforces the page's CSP and refused the shipped
library's connection outright; no Node driver or Perl probe could
see it. The policy has to widen by exactly the endpoint the
configuration names, and the two places the header flows through
(Web::Server's defaults and DancerApp's application of them) must
not be able to drift apart on it.

=head1 WHEN TO USE

Run when changing the security headers, the WebSocket endpoint
configuration, or the serving chain.

=head1 HOW TO USE

Run with prove from the repository root. The file builds the real
serving chain in process, each scenario inside its own fixture
home, and reads the header off served responses through a PSGI
test client.

=head1 WHAT USES IT

The item 84 branch; Robin's CSP fix is verified against it, and
the browser cell re-run confirms the behaviour in a real browser.

=head1 EXAMPLES

At the item 84 head the policy has no connect-src at all, so the
connect-src assertions fail while the header's presence and the
untouched directives pass as controls.

=head1 EXPECTED STATE

Red at e7c81cf4 for the missing connect-src; green at the CSP fix
head with the pins' own two expression repairs (the bare-scheme
assertion and the per-scenario home scoping).

=cut
