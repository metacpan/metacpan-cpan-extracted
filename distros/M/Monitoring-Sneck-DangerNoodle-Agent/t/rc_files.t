#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use Monitoring::Sneck::DangerNoodle::Agent::RcFiles;

my %SCRIPTS = %Monitoring::Sneck::DangerNoodle::Agent::RcFiles::SCRIPTS;

my %files = (
	freebsd => 'rc/freebsd/agent_dangernoodle',
	openrc  => 'rc/openrc/agent_dangernoodle',
	openwrt => 'rc/openwrt/agent_dangernoodle',
	systemd => 'rc/systemd/agent_dangernoodle.service',
);

is_deeply( [ sort keys %SCRIPTS ], [ sort keys %files ], 'every script in rc/ is in RcFiles.pm' );

foreach my $key ( sort keys %files ) {
	my $content = read_file( $files{$key} );
	ok( $SCRIPTS{$key} eq $content, $key . ' matches ' . $files{$key} )
		or diag('RcFiles.pm is stale, run tools/build_rc_files');
}

# The OpenWrt script makes the base dir and links what is kept into it,
# with procd stubbed out, as it is not here.
SKIP: {
	skip( 'no /bin/sh', 7 ) if !-x '/bin/sh';

	my $test_dir    = tempdir( CLEANUP => 1 );
	my $base_dir    = $test_dir . '/var/db/dangernoodle_agent';
	my $persist_dir = $test_dir . '/etc/dangernoodle_agent';
	mkdir( $test_dir . '/etc' );
	mkdir($persist_dir);
	my $start_service = sub {
		my $shell
			= 'procd_open_instance() { :; }; procd_set_param() { :; }; procd_close_instance() { :; }; '
			. '. "$SCRIPT"; BASE_DIR="$TEST_BASE_DIR"; PERSIST_DIR="$TEST_PERSIST_DIR"; '
			. 'PERSIST="agent.json keyring.json signed_jobs.json"; start_service 2>/dev/null';
		local $ENV{SCRIPT}           = 'rc/openwrt/agent_dangernoodle';
		local $ENV{TEST_BASE_DIR}    = $base_dir;
		local $ENV{TEST_PERSIST_DIR} = $persist_dir;
		return system( '/bin/sh', '-c', $shell );
	}; ## end $start_service = sub

	isnt( $start_service->(), 0, 'refuses to start until registered in PERSIST_DIR' );

	write_file( $persist_dir . '/agent.json', '{}' );
	is( $start_service->(),                    0,                            'start_service runs' );
	is( ( stat($base_dir) )[2] & oct('7777'),  oct('0700'),                  'the base dir is made, 0700' );
	is( readlink( $base_dir . '/agent.json' ), $persist_dir . '/agent.json', 'agent.json linked' );
	is(
		readlink( $base_dir . '/keyring.json' ),
		$persist_dir . '/keyring.json',
		'keyring.json linked, though not there yet'
	);

	unlink( $base_dir . '/signed_jobs.json' );
	write_file( $base_dir . '/signed_jobs.json', '{}' );
	is( $start_service->(), 0, 'start_service runs again' );
	ok( !-l $base_dir . '/signed_jobs.json', 'what is already there is left alone' );
} ## end SKIP:

done_testing();
