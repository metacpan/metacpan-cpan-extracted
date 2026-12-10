# t/1074-status-boolean-normalization.t
#
# Item 91 behaviour pins, written against the settled fix shape
# after the isolation named the origin: a boolean-shaped value
# from a foreign boolean class, carried inside a collector's
# indicator definition, reaches the status payload path
# unnormalized and kills the encode. The disable flag elsewhere
# in the config already has a normalizer for the house boolean
# class; the indicator hash never got one.
#
# The settled shape the pins assert:
# 1. Normalize at the boundary. Where config-derived indicator
#    data enters the payload path (the inventory projection and
#    the store candidate build), a value that presents as a
#    boolean - a blessed object with boolean behaviour - is
#    converted to the canonical boolean class the encoder
#    supports, so its JSON type survives as true or false,
#    exactly as the source config wrote it.
# 2. Locate on failure. The central encoder, when it still
#    meets a blessed value it cannot encode, fails with an
#    actionable error naming the path to the first offending
#    value and its class - never the value itself - instead of
#    the bare JSON::XS text. No stringification of anything, no
#    allow_blessed, no permissive switch.
#
# The fixture config supplies the config snapshot the real
# projection consumes, because a foreign boolean object cannot
# be written into a JSON config file; the projection, the
# signature encode, the store sync and the payload encode all
# run as production code.
#
# HOW TO USE: prove -Ilib t/1074-status-boolean-normalization.t

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;

use lib File::Spec->catdir( $Bin, 'lib' );
use Local::WebSocketProbe;

use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

plan tests => 12;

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

sub fixture_config_for {
    my ($job) = @_;
    my $cfg = bless $config, 'Item91BoundaryConfig';
    $cfg->{_fixture_cfg} = { collectors => [$job] };
    return $cfg;
}

sub job_with_indicator_field {
    my ( $name, $value ) = @_;
    return {
        name      => $name,
        command   => 'echo tick',
        cwd       => 'home',
        interval  => 5,
        indicator => { name => $name, icon => 'D', priority => 1, macmenu => $value },
    };
}

sub record_text_for {
    my ($name) = @_;
    for my $root ( $paths->indicators_roots ) {
        my $file = File::Spec->catfile( $root, $name, 'status.json' );
        next if !-f $file;
        open my $fh, '<', $file or next;
        local $/;
        my $text = <$fh>;
        close $fh;
        return $text;
    }
    return undef;
}

# (a) A foreign boolean object, value 1, in an indicator field
# of a config-shaped collector, driven through the route.
my $foreign_bool = Item91ForeignBool->new(1);
my ( $resp_a, $err_a ) = status_route(
    build_app( fixture_config_for( job_with_indicator_field( 'boolcase', $foreign_bool ) ) ) );
ok( $resp_a && $resp_a->[0] == 200,
    '(a) the route returns 200 with a foreign boolean in an indicator field' );
ok( $resp_a && eval { JSON::PP->new->decode( $resp_a->[2] ); 1 },
    '(a) the route body is valid JSON' );
my $record_a = record_text_for('boolcase');
ok( defined $record_a,
    '(a) the store write on the same path wrote the indicator record' );
ok( defined $record_a && $record_a =~ /"macmenu"\s*:\s*true/,
    '(a) the field is rendered as JSON true in the written record' );
ok( !defined $record_a || $record_a !~ /"macmenu"\s*:\s*(1\b|")/,
    '(a) the field is not rendered as a number or a string' );

# (b) A non-boolean blessed object in the same place: the
# failure locates the field and the class, is not the bare
# encoder text, and prints no value.
my $secret = 'XYZZY-NEVER-PRINT';
my $non_bool = bless \$secret, 'Item91NonBool';
my ( $resp_b, $err_b ) = status_route(
    build_app( fixture_config_for( job_with_indicator_field( 'nonbool', $non_bool ) ) ) );
ok( !$resp_b && $err_b,
    '(b) a non-boolean blessed object in the same field still fails the request' );
ok( $err_b && $err_b =~ /macmenu/,
    '(b) the failure names the field path' );
ok( $err_b && $err_b =~ /Item91NonBool/,
    '(b) the failure names the class of the offending value' );
ok( $err_b && $err_b !~ /neither allow_blessed/,
    '(b) the failure is not the bare JSON::XS text' );
ok( $err_b && $err_b !~ /XYZZY-NEVER-PRINT/,
    '(b) the failure prints no value' );

# (c) Guards. A house-decoded boolean in the same field
# encodes clean, as today.
my $house_bool = json_decode('{"macmenu":true}')->{macmenu};
my ( $resp_c, $err_c ) = status_route(
    build_app( fixture_config_for( job_with_indicator_field( 'housecase', $house_bool ) ) ) );
ok( $resp_c && $resp_c->[0] == 200,
    '(c) a house-decoded boolean in the same field encodes clean' );

# A clean payload encodes byte-identically to today.
my $plain_payload = {
    array  => [ { prog => 'demo', alias => 'D', status => 'ok' } ],
    hash   => { demo => { prog => 'demo', alias => 'D', status => 'ok' } },
    status => {},
};
my $golden = <<'GOLDEN';
{
   "array" : [
      {
         "alias" : "D",
         "prog" : "demo",
         "status" : "ok"
      }
   ],
   "hash" : {
      "demo" : {
         "alias" : "D",
         "prog" : "demo",
         "status" : "ok"
      }
   },
   "status" : {}
}
GOLDEN
is( json_encode($plain_payload), $golden,
    '(c) a clean payload encodes byte-identically to today' );

package Item91ForeignBool;

# A boolean-shaped object from no library on the stack: bool,
# string and numeric behaviour over a stored value, the shape
# the reported live value presented (its string form was 1).
use overload
  bool     => sub { $_[0]->{value} ? 1 : 0 },
  '""'     => sub { $_[0]->{value} ? '1' : '0' },
  '0+'     => sub { $_[0]->{value} ? 1 : 0 },
  fallback => 1;

sub new { my ( $class, $value ) = @_; return bless { value => $value }, $class }

package Item91NonBool;

# A blessed object with no boolean behaviour and no
# stringification: nothing about it is encodable, and its
# value must never appear in an error.

package Item91BoundaryConfig;

use parent 'Developer::Dashboard::Config';

# The fixture data source: the snapshot the real projection
# consumes. Everything downstream of it is production code.
sub _collector_config_snapshot { return ( $_[0]->{_fixture_cfg}, [] ) }

1;

__END__

=head1 NAME

t/1074-status-boolean-normalization.t - behaviour pins for boolean normalization at the status payload boundary

=head1 PURPOSE

Pins the settled contract for status payloads carrying blessed values in collector indicator fields: a boolean-shaped foreign object is normalized to the canonical boolean class so the route returns 200 and the field is written as JSON true; a non-boolean blessed object fails with an error naming the field path and the class, never the value and never the bare encoder text; house booleans and clean payloads behave exactly as today, byte for byte.

=head1 WHY IT EXISTS

The item 91 isolation showed the reported 500 came from a boolean-shaped object inside an indicator definition reaching the encoder unnormalized, while the same value in another config field had a normalizer. These pins hold the boundary the fix establishes, on both sides: what must now succeed, and how what still cannot be encoded must fail.

=head1 WHEN TO USE

Run it when changing the collector inventory projection, the indicator store candidate build, or Developer::Dashboard::JSON's handling of blessed values.

=head1 HOW TO USE

prove -Ilib t/1074-status-boolean-normalization.t - the route assertions drive the real /system/status handler over a temporary home, with a fixture config supplying the snapshot the real projection consumes.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test. It uses Developer::Dashboard::JSON, Developer::Dashboard::Web::App, Developer::Dashboard::IndicatorStore and the Local::WebSocketProbe fixture helpers.

=head1 EXAMPLES

prove -Ilib t/1074-status-boolean-normalization.t

=head1 EXPECTED STATE

On the shipped code the (a) block and the locating assertions of the (b) block fail while the (c) guards pass. Once the settled fix is in, all twelve assertions pass.

=cut
