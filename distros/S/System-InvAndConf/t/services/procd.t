#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp ();
use File::Slurp qw(read_file write_file);
use FindBin     qw($Bin);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::procd;

my $S = 'System::InvAndConf::Services';
my $P = 'System::InvAndConf::Services::backends::Linux::procd';

is( $S->backend( os => 'linux', init => 'procd' ), $P, 'procd backend' );
is( $P->can_manage, 0, 'can not change services yet' );

my $ubus = read_file( $Bin . '/../data/ubus-service-list.json' );
is_deeply(
	$P->can('parse_service_list')->($ubus),
	{
		dnsmasq  => 2962,
		dropbear => 4286,
		log      => 1440,
		network  => 1852,
		odhcpd   => 1972,
		rpcd     => 1494,
		sysntpd  => 2618,
		ubus     => 1066,
		uhttpd   => 2208,
		urngd    => 1103,
	},
	'ubus service list, stopped and instanceless left out'
);
is( $P->can('parse_service_list')->(undef),      undef, 'no ubus output' );
is( $P->can('parse_service_list')->('[]'),       undef, 'ubus output not an object' );
is( $P->can('parse_service_list')->('not json'), undef, 'bad ubus output' );

my $init_dir = File::Temp::tempdir( CLEANUP => 1 );
my $rc_dir   = File::Temp::tempdir( CLEANUP => 1 );
foreach my $name (qw(boot cron dnsmasq dropbear sysntpd)) {
	write_file( $init_dir . '/' . $name, "#!/bin/sh /etc/rc.common\n" );
}
write_file( $init_dir . '/.hidden', '' );
foreach my $link (qw(S10boot S19dnsmasq S19dropbear S98sysntpd K50dropbear)) {
	symlink( $init_dir . '/x', $rc_dir . '/' . $link );
}
is_deeply( $P->can('script_names')->($init_dir), [qw(boot cron dnsmasq dropbear sysntpd)], 'init scripts' );
is( $P->can('script_names')->( $init_dir . '/nope' ), undef, 'no init dir' );
is_deeply(
	$P->can('enabled_names')->($rc_dir),
	{ boot => 1, dnsmasq => 1, dropbear => 1, sysntpd => 1 },
	'start links, kill links ignored'
);

{
	local $System::InvAndConf::Services::backends::Linux::procd::INIT_DIR = $init_dir;
	local $System::InvAndConf::Services::backends::Linux::procd::RC_DIR   = $rc_dir;
	my @ran;
	my $ubus_output = $ubus;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $ubus_output;
	};

	my %listed = map { $_->{name} => $_ } @{ $P->list( {} ) };
	is_deeply(
		$listed{dnsmasq},
		{
			name            => 'dnsmasq',
			enabled         => 1,
			default_enabled => undef,
			running         => 1,
			description     => undef,
			pid             => 2962,
			rcvar           => undef,
		},
		'running and enabled'
	);
	is( $listed{boot}{running}, 0, 'oneshot script not running' );
	is( $listed{boot}{enabled}, 1, 'oneshot script enabled' );
	is( $listed{cron}{enabled}, 0, 'not enabled' );
	is( $ran[0], 'ubus call service list', 'ubus asked' );

	is_deeply( $P->enabled, [qw(boot dnsmasq dropbear sysntpd)], 'enabled' );
	is_deeply( $P->running, [qw(dnsmasq dropbear log network odhcpd rpcd sysntpd ubus uhttpd urngd)], 'running' );
	is_deeply(
		$P->status( {}, [qw(sysntpd cron nope)] ),
		{
			sysntpd => { exists => 1, enabled => 1, running => 1, masked => 0 },
			cron    => { exists => 1, enabled => 0, running => 0, masked => 0 },
			nope    => { exists => 0, enabled => 0, running => 0, masked => 0 },
		},
		'status'
	);

	$ubus_output = undef;
	is( $P->list( {} )->[0]{running}, undef, 'running unknown when ubus fails' );
	is( $P->running,                  undef, 'running undef when ubus fails' );
	is_deeply( $P->status( {}, ['sysntpd'] ), { sysntpd => undef }, 'status undef when ubus fails' );
}

done_testing;
