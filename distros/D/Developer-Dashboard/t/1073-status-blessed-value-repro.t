# t/1073-status-blessed-value-repro.t
#
# Item 91 reproduction pins, written before any fix: on the
# shipped code a status payload carrying a blessed scalar value
# kills the request that tries to encode it. Under the live
# server the /system/status route answers 500 with the JSON::XS
# error "encountered object 1, but neither allow_blessed,
# convert_blessed nor allow_tags settings are enabled (or
# TO_JSON/FREEZE method missing)" from the encode call in
# Developer::Dashboard::JSON, while a direct harness on the same
# code returns 200 because the value never reaches its payload.
#
# These pins proved the failure shape exists, nothing more.
# The blessed scalar sits in a representative field of a
# status-shaped payload; which field carries such a value in a
# live request was a separate isolation, and it has since named
# the origin (a boolean-shaped value inside an indicator
# definition, pinned as the fixed contract in
# t/1074-status-boolean-normalization.t).
#
# THE SETTLEMENT (recorded so this file's history reads
# honestly): as reproduction, tests 3, 4 and 6 originally
# asserted success - the encode completes, the route returns
# 200. The settled contract contradicts that for a value handed
# to the encoder outside the normalized boundary: an unsupported
# object that still reaches the encoder produces the actionable,
# located error, naming the field path and the class, never the
# value and never the bare JSON::XS text. Tests 3, 4 and 6 are
# re-pinned to that contract: the direct encode fails located,
# and the route - whose fixture here bypasses the boundary, as
# the live value did - surfaces the same located failure. The
# fixture and the controls are unchanged from the reproduction.
# The two paths the value can take into the encoder are both
# driven: the payload path (the payload itself encoded through
# Developer::Dashboard::JSON::json_encode) and the route path
# (the /system/status route, whose payload build encodes the
# configured collector inventory for its signature before it
# encodes the payload).
#
# HOW TO USE: prove -Ilib t/1073-status-blessed-value-repro.t

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Scalar::Util qw(blessed);
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

plan tests => 6;

# The reported object: a blessed scalar whose value is 1.
my $one         = 1;
my $blessed_one = bless \$one, 'Item91BlessedScalar';
ok( blessed($blessed_one) && $$blessed_one == 1,
    'fixture: the blessed scalar carries the value 1' );

# Control: a plain status-shaped payload encodes cleanly, so
# the harness itself is sound - the shape of the report's 200.
my $plain_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok' } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};
my $plain_json = eval { json_encode($plain_payload) };
ok( $plain_json && eval { JSON::PP->new->decode($plain_json); 1 },
    'control: a plain status-shaped payload encodes to valid JSON' );

# The payload path: the same shape with the blessed scalar in a
# representative field of one row, handed straight to the
# encoder, outside the normalized boundary. Under the settled
# contract the encode fails with the located error.
my $blessed_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok', flag => $blessed_one } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};
my $blessed_json = eval { json_encode($blessed_payload) };
my $encode_error = $@;
ok( !defined $blessed_json && $encode_error =~ /flag/ && $encode_error =~ /Item91BlessedScalar/,
    'payload path: the encode fails with a located error naming the field path and the class' );
ok( $encode_error && $encode_error !~ /neither allow_blessed/ && $encode_error !~ /SCALAR\(0x/,
    'payload path: the error is not the bare JSON::XS text and does not dump the object' );

# The route path. The app is built the ordinary way over a
# temporary home; its config is a real Config re-blessed into a
# fixture subclass whose indicator inventory carries the
# blessed scalar in one job, so the value reaches the encoder
# through the route's own payload build, as it does live.
my $home = Local::WebSocketProbe::make_home();
local $ENV{HOME} = $home;
my ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );

sub build_app {
    my ($cfg) = @_;
    return Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( paths => $paths, files => $files ),
        config   => $cfg,
        pages    => Developer::Dashboard::PageStore->new( paths => $paths ),
        prompt   => Developer::Dashboard::Prompt->new( paths => $paths, indicators => $indicators ),
        runtime  => Developer::Dashboard::PageRuntime->new( paths => $paths ),
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
}

sub status_route {
    my ($app) = @_;
    my $response = eval {
        $app->handle(
            path        => '/system/status',
            query       => {},
            remote_addr => '127.0.0.1',
            headers     => { host => '127.0.0.1' },
        );
    };
    my $error = $@;
    return ( $response, $error );
}

# Control: the route over a plain inventory returns 200 - the
# harness fact from the report, reproduced in this file.
my ($plain_response) = status_route( build_app($config) );
ok( $plain_response && $plain_response->[0] == 200,
    'control: /system/status returns 200 over a plain inventory' );

# Route path: the inventory carries the blessed scalar, and
# this fixture overrides the inventory outright, bypassing the
# normalized boundary as the live value did. Under the settled
# contract the route surfaces the same located failure rather
# than succeeding or dying with the bare encoder text.
my $fixture_config = bless $config, 'Item91FixtureConfig';
$fixture_config->{_fixture_jobs} = [
    {
        name      => 'demo',
        command   => 'echo tick',
        cwd       => 'home',
        interval  => 5,
        indicator => { name => 'demo', icon => 'D', priority => 1 },
        flag      => $blessed_one,
    },
];
my ( $route_response, $route_error ) = status_route( build_app($fixture_config) );
ok( !$route_response && $route_error =~ /flag/ && $route_error =~ /Item91BlessedScalar/
      && $route_error !~ /neither allow_blessed/,
    'route path: /system/status surfaces the located failure when a blessed scalar bypasses the boundary' );

package Item91FixtureConfig;

use parent 'Developer::Dashboard::Config';

# The fixture inventory: the real Config's other behaviour is
# untouched; only the collector inventory is the fixture's, and
# it is the inventory the route's payload build consumes.
sub indicator_collectors { return $_[0]->{_fixture_jobs} }
sub collectors           { return $_[0]->{_fixture_jobs} }

1;

__END__

=head1 NAME

t/1073-status-blessed-value-repro.t - reproduction pins for a blessed scalar value killing the status payload encode

=head1 PURPOSE

Proves the reported failure shape exists in the shipped code: a status-shaped payload carrying a blessed scalar of value 1 cannot be encoded by Developer::Dashboard::JSON, and the /system/status route dies the same way when the configured collector inventory carries such a value into the payload build. As reproduction the pins asserted success and failed with the encoder's own reported error; under the settled contract (unsupported objects that reach the encoder fail with a located, actionable error) the three behaviour assertions are re-pinned to that contract, as the file's header comment records.

=head1 WHY IT EXISTS

A user report against the current release showed the status route and dashboard pages returning 500 under the live server with the JSON::XS blessed-object error, while a direct harness returned 200. The reproduction had to drive the value through both paths it can take into the encoder - the payload itself and the route's payload build - so the fix, whatever shape it takes, has a failing test that names the former failure.

=head1 WHEN TO USE

Run it when changing Developer::Dashboard::JSON, the /system/status payload build in Developer::Dashboard::Web::App, or the collector inventory handling, to confirm a blessed value in the payload can no longer kill the request.

=head1 HOW TO USE

prove -Ilib t/1073-status-blessed-value-repro.t - the payload-path assertions drive Developer::Dashboard::JSON::json_encode directly; the route-path assertions drive the real /system/status handler over a temporary home, with a fixture config whose inventory carries the blessed scalar.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::JSON, Developer::Dashboard::Web::App and the Local::WebSocketProbe fixture helpers.

=head1 EXAMPLES

prove -Ilib t/1073-status-blessed-value-repro.t

=head1 EXPECTED STATE

On the originally shipped code the two payload-path assertions and the route-path assertion failed with the bare JSON::XS blessed-object error while the fixture and control assertions passed. Under the settled contract all six assertions pass: the direct encode and the boundary-bypassing route both fail with the located error naming the field path and the class, and the controls still pass.

=cut
