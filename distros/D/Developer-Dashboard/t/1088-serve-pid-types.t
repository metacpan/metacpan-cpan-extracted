use strict;
use warnings;

# A socket send on a connection the peer has already closed must
# not kill this test process before the assertion that names the
# failure runs.
$SIG{PIPE} = 'IGNORE';

use Test::More;
use File::Spec;
use FindBin qw($Bin);
use lib File::Spec->catdir( $Bin, 'lib' );
use lib File::Spec->catdir( $Bin, '..', 'lib' );

use Local::WebSocketProbe ();

require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::RuntimeManager;
require Developer::Dashboard::JSON;
Developer::Dashboard::JSON->import(qw(json_encode));

# ----------------------------------------------------------------
# Item 106. The serve status output - the JSON d2 serve prints,
# built by RuntimeManager::serve_all - carries its pid fields as
# JSON numbers on both paths: the web pid and every collector
# pid, whether the process was freshly spawned by this call or
# adopted already running. Today the encoded type follows
# provenance: a spawn returns a number, while the web start
# stringifies its pid on the way through (the pidfile write) and
# adoption hands back whatever the pidfile or the process table
# held, a string - so the same field is a number on one run and
# a quoted string on the next, and a consumer of the output sees
# two shapes for the same fact.
#
# The assertions read the encoded output itself, which is the
# contract a consumer sees: every "pid" field in it must carry
# digits with no quotes. (Scalar flags were considered and
# rejected as the oracle: a pid's flags change as other code
# handles the value, which is the defect's own nature - the wire
# is stable.) This pin drives serve_all twice over one fixture
# home: the first call spawns, the second runs against the
# already-running service and adopts its collector loops.
# ----------------------------------------------------------------

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

my $home = Local::WebSocketProbe::make_home();
my ( $paths, $config );
{
    # The registry binds to $ENV{HOME} at construction, so the
    # fixture home must be the ambient home while it is built.
    local $ENV{HOME} = $home;
    ( $paths, $config ) = Local::WebSocketProbe::paths_and_config($home);
}
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );

my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files      => $files,
    indicators => Developer::Dashboard::IndicatorStore->new( paths => $paths ),
    paths      => $paths,
);

# One plain collector job, declared in the global config the same
# way a user's own collector is.
{
    my $global = $config->load_global;
    $global->{collectors} = [
        { name => 'pidstat', command => 'true', interval => 3600 },
    ];
    $config->save_global($global);
}

my $http_port = Local::WebSocketProbe::free_port();
my $ws_port   = Local::WebSocketProbe::free_port();
Local::WebSocketProbe::set_web_config( $config,
    { host => '127.0.0.1', port => $http_port, websocket_port => $ws_port } );

sub _manager {
    return Developer::Dashboard::RuntimeManager->new(
        app_builder => sub { die "the background path never builds in the parent\n" },
        config      => $config,
        files       => $files,
        paths       => $paths,
        runner      => $runner,
    );
}

# Every pid field in one encoded serve output, as the raw token
# the encoder emitted for it: digits for a number, a quoted
# string for a string.
sub _wire_pids {
    my ($result) = @_;
    my $wire = json_encode($result);
    my @tokens = $wire =~ /"pid"\s*:\s*("[^"]*"|\d+)/g;
    return ( $wire, @tokens );
}

sub _check_serve_output {
    my ( $result, $label, $expected_fields ) = @_;
    my ( $wire, @tokens ) = _wire_pids($result);
    is( scalar @tokens, $expected_fields,
        "$label: the serve output carries $expected_fields pid fields" )
      or diag "wire: $wire";
    for my $i ( 0 .. $#tokens ) {
        like( $tokens[$i], qr/\A\d+\z/, "$label: pid field " . ( $i + 1 ) . ' is a JSON number' )
          or diag "wire: $wire";
    }
    return $wire;
}

my $manager1 = _manager();
my $spawned  = eval { $manager1->serve_all( host => '127.0.0.1', port => $http_port, workers => 1 ) };
my $spawn_error = $@;
ok( $spawned, 'the first serve_all returns a result' ) or diag "serve_all failed: $spawn_error";
my $expected_fields = $spawned ? 1 + scalar @{ $spawned->{collectors} || [] } : 0;
ok( $expected_fields >= 3, 'the serve output carries a web pid and the collector pids' );
_check_serve_output( $spawned, 'freshly spawned', $expected_fields ) if $spawned;

# The second serve, from a fresh manager over the same home,
# runs against the already-running service: its collector loops
# are adopted from their pidfiles, and its web pid is reported
# again. The output shape must not change with the path.
my $manager2 = _manager();
my $running  = eval { $manager2->serve_all( host => '127.0.0.1', port => $http_port, workers => 1 ) };
my $running_error = $@;
ok( $running, 'the second serve_all returns a result' ) or diag "serve_all failed: $running_error";
_check_serve_output( $running, 'already running', $expected_fields ) if $running;

eval { $manager2->stop_collectors };
eval { $manager2->stop_web };
ok( 1, 'teardown issued' );

done_testing();

__END__

=pod

=head1 NAME

t/1088-serve-pid-types.t - the serve status output carries pid fields as numbers

=head1 PURPOSE

Pins item 106: every pid field in the serve status output - the web
pid and every collector pid in the structure RuntimeManager::serve_all
returns and d2 serve prints - encodes as a JSON number, for freshly
spawned and for already-running (adopted) processes alike.

=head1 WHY IT EXISTS

The encoded pid type followed provenance: a spawn returns a number,
while the web start stringifies its pid on the way through and
adopting an already-running collector hands back the pidfile's
string, so the same field encoded as a JSON number on one run and a
quoted string on the next. A consumer of the serve output saw two
shapes for the same fact depending on whether the service happened
to be running already.

=head1 WHEN TO USE

Run it when serve_all, start_web, the collector loop's adoption
path, or the serve output's shape changes.

=head1 HOW TO USE

Run with prove in the usual way. It serves one fixture home twice -
the first serve_all spawns the web service and the collector loops,
the second runs against the already-running service - and asserts
every pid field in each encoded output is a JSON number, then stops
everything it started.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1088-serve-pid-types.t

=head1 EXPECTED STATE

At the item 106 fix: all tests pass. At the master the item opened
on, the freshly spawned web pid already encodes as a string (the
start stringifies it on the way through) and the adopted collector
pids encode as the pidfiles' strings, so both serve outputs fail
their pid-field assertions.

=cut
