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

my $app  = 'Monitoring::Sneck::DangerNoodle::Agent::App';
my $base = tempdir( CLEANUP => 1 );
Monitoring::Sneck::DangerNoodle::Agent::save_state(
	"$base/agent.json",
	{
		endpoint          => 'https://dn.example.org',
		slug              => 'www',
		group             => 'web',
		instance          => 'web-01',
		api_key           => 'k' x 40,
		api_key_new       => 'n' x 40,
		file_paths        => [ '/etc/nginx/**', '/etc/hosts' ],
		inventory_options => { packages => { all => JSON::true() } },
		cmdb_pull         => JSON::false(),
	}
);

my $result = test_app( $app => [ '-b', $base, 'status' ] );
is( $result->exit_code, 0, 'status ok' );
my $stdout = $result->stdout;
unlike( $stdout, qr/(?:ARRAY|HASH)\(0x/, 'no refs printed as such' );
like( $stdout, qr/^file_paths\s+\["\/etc\/nginx\/\*\*","\/etc\/hosts"\]$/m, 'an array as JSON' );
like( $stdout, qr/^inventory_options\s+\{"packages":\{"all":true\}\}$/m,    'a hash as JSON' );
like( $stdout, qr/^cmdb_pull\s+false$/m,                                    'a boolean as before' );
like( $stdout, qr/^slug\s+www$/m,                                           'a string as before' );
like( $stdout, qr/^api_key_pending\s+yes$/m,                                'a pending key noted' );
unlike( $stdout, qr/k{40}|n{40}/, 'but no API keys' );

done_testing;
