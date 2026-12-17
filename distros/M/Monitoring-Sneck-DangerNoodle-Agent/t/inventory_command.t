#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON;
# Loaded first, so the exit of the commands it runs is caught.
use App::Cmd::Tester;
use Monitoring::Sneck::DangerNoodle::Agent;
use Monitoring::Sneck::DangerNoodle::Agent::App;

my %given;
my $collects = 0;
no warnings qw(redefine once);
local *Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect = sub {
	%given = @_;
	$collects++;
	return { host => { name => 'web-01' } };
};
use warnings qw(redefine once);

my $app      = 'Monitoring::Sneck::DangerNoodle::Agent::App';
my $base     = tempdir( CLEANUP => 1 );
my %identity = (
	endpoint => 'https://dn.example.org',
	slug     => 'www',
	group    => 'web',
	instance => 'web-01',
	api_key  => 'k' x 40,
);

# not registered, the defaults
my $result = test_app( $app => [ '-b', $base, 'inventory' ] );
is( $result->exit_code, 0, 'collected before registering' );
is_deeply( decode_json( $result->stdout ), { host => { name => 'web-01' } }, 'printed' );
is_deeply( \%given,                        {},                               'with the defaults' );

# registered, the settings of agent.json, as a push gives them
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json",
	{ %identity, inventory_skip => ['host.fru'], inventory_trust => 0 } );
$result = test_app( $app => [ '-b', $base, 'inventory' ] );
is( $result->exit_code, 0, 'collected once registered' );
is_deeply( $given{skip}, ['host.fru'], 'inventory_skip used' );
is( $given{trust}, 0, 'and the agent\'s own settings' );
ok( exists( $given{trust_settings} ), 'with what the trust report needs' );
ok( !-e "$base/inventory.json",       'only printed, not kept as a push would' );

# a setting that is gone fails as a push would
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", { %identity, inventory_listening => 0 } );
$collects = 0;
$result   = test_app( $app => [ '-b', $base, 'inventory' ] );
is( $result->exit_code, 1, 'a setting that is gone fails' );
like( $result->stderr, qr/inventory_listening is no longer a setting/, 'saying why' );
is( $collects, 0, 'nothing collected' );

# agent.json there but not valid
Monitoring::Sneck::DangerNoodle::Agent::save_state( "$base/agent.json", { slug => 'www' } );
$result = test_app( $app => [ '-b', $base, 'inventory' ] );
is( $result->exit_code, 1, 'a broken agent.json fails, not falling back to the defaults' );
like( $result->stderr, qr/"endpoint" missing/, 'saying why' );

done_testing;
