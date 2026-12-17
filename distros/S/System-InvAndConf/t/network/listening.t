#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use JSON;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Network::Inventory::Listening;
use System::InvAndConf::Network::Inventory::Listening::backends::FreeBSD;
use System::InvAndConf::Network::Inventory::Listening::backends::Linux;

my $L = 'System::InvAndConf::Network::Inventory::Listening';
my $F = 'System::InvAndConf::Network::Inventory::Listening::backends::FreeBSD';
my $X = 'System::InvAndConf::Network::Inventory::Listening::backends::Linux';

is_deeply( [ $L->split_address('192.0.2.1:22') ],      [ '192.0.2.1',   22 ],  'IPv4' );
is_deeply( [ $L->split_address('[::]:22') ],           [ '::',          22 ],  'bracketed IPv6' );
is_deeply( [ $L->split_address('[FE80::1]%em0:546') ], [ 'fe80::1%em0', 546 ], 'bracketed with interface' );
is_deeply( [ $L->split_address('fe80::1%em0:123') ],   [ 'fe80::1%em0', 123 ], 'bare IPv6' );
is_deeply( [ $L->split_address('*:*') ],               [], 'no port' );

# FreeBSD, a socket per fd, the same port from two processes, and ones to drop
my $sockstat_socket = sub {
	my ( $user, $command, $pid, $protocol, @locals ) = @_;
	my %socket = (
		proto   => $protocol,
		fd      => 3,
		local   => @locals > 1 ? \@locals : $locals[0],
		foreign => { address => '*', port => 0 },
	);
	# sockstat leaves out an owner it does not know.
	$socket{user}    = $user    if defined($user);
	$socket{command} = $command if defined($command);
	$socket{pid}     = $pid     if defined($pid);
	return \%socket;
};
my $sockstat_json = sub {
	return JSON->new->encode( { sockstat => { socket => [ map { $sockstat_socket->( @{$_} ) } @_ ] } } );
};
my @sockstat_rows = (
	[ '_turnserver', 'turnserver', 54933, 'tcp4',  { address => '192.0.2.42',  port => 3478 } ],
	[ '_turnserver', 'turnserver', 54933, 'tcp4',  { address => '192.0.2.42',  port => 3478 } ],
	[ '_turnserver', 'turnserver', 54933, 'udp4',  { address => '192.0.2.42',  port => 3478 } ],
	[ '_turnserver', 'turnserver', 54933, 'udp4',  { address => '192.0.2.42',  port => 3478 } ],
	[ 'root',        'sshd',       812,   'tcp46', { address => '*',           port => 22 } ],
	[ 'www',         'nginx',      901,   'tcp4',  { address => '*',           port => 80 } ],
	[ 'www',         'nginx',      902,   'tcp4',  { address => '*',           port => 80 } ],
	[ 'root',        'nginx',      900,   'tcp4',  { address => '*',           port => 80 } ],
	[ 'root',        'ntpd',       700,   'udp6',  { address => 'FE80::1%em0', port => 123 } ],
	[ 'avahi',       'avahi-daem', 650,   'udp4',  { address => '*',           port => 51234 } ],
	[ undef,         undef,        undef, 'udp4',  { address => '*',           port => 2049 } ],
	[ 'www',         'nginx',      3000,  'tcp4',  { address => '192.0.2.80',  port => 443 } ],
	[
		'root', 'sctpd', 640, 'sctp4',
		{ address => '192.0.2.10', port => 9899 },
		{ address => '192.0.2.11', port => 9899 }
	],
	[ 'root', 'natd', 600, 'div4', { address => '*', port => 8668 } ],
);
my $sockets = $F->can('parse_sockstat')->( JSON->new->decode( $sockstat_json->(@sockstat_rows) ) );
is( scalar( @{$sockets} ), 14, 'a socket per entry, plus the extra SCTP address, minus divert' );
is_deeply(
	$sockets->[4],
	{ protocol => 'tcp', address => '*', port => 22, command => 'sshd', user => 'root', pid => 812 },
	'tcp46 wildcard is both'
);
is( $sockets->[5]{address}, '0.0.0.0',     'tcp4 wildcard' );
is( $sockets->[8]{address}, 'fe80::1%em0', 'lower cased' );
is_deeply(
	$sockets->[10],
	{ protocol => 'udp', address => '0.0.0.0', port => 2049, command => undef, user => undef, pid => undef },
	'kernel socket'
);
is( $sockets->[13]{address}, '192.0.2.11', 'extra SCTP address' );
is_deeply(
	$F->can('parse_sockstat')
		->( JSON->new->decode( $sockstat_json->( [ '??', '??', '??', 'udp6', { address => '*', port => 2049 } ] ) ) ),
	[ { protocol => 'udp', address => '::', port => 2049, command => undef, user => undef, pid => undef } ],
	'kernel socket shown as ??'
);
is_deeply( $F->can('parse_sockstat')->( { sockstat => {} } ), [], 'no socket list' );

{
	no warnings 'redefine';
	my %commands = (
		'sockstat --libxo json -4 -6 -l'      => $sockstat_json->(@sockstat_rows),
		'ps --libxo json -axww -o pid -o jid' => JSON->new->encode(
			{
				'process-information' => {
					process => [ map { { pid => $_->[0], 'jail-id' => $_->[1] } } [ 812, 0 ], [ 901, 0 ], [ 3000, 3 ] ]
				}
			}
		),
		'sockstat --libxo json -4 -6 -l -j www' =>
			$sockstat_json->( [ 'root', 'sshd', 1234, 'tcp4', { address => '192.0.2.80', port => 22 } ] ),
		'sysctl -n net.inet.ip.portrange.first' => "10000\n",
		'sysctl -n net.inet.ip.portrange.last'  => "65535\n",
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );

	my $listening = $F->collect;
	is_deeply(
		[ map { join( ' ', $_->{protocol}, $_->{address}, $_->{port} ) } @{$listening} ],
		[
			'sctp 192.0.2.10 9899',
			'sctp 192.0.2.11 9899',
			'tcp * 22',
			'tcp 0.0.0.0 80',
			'tcp 192.0.2.42 3478',
			'udp fe80::1%em0 123',
			'udp 0.0.0.0 2049',
			'udp 192.0.2.42 3478',
		],
		'deduped, sorted, ephemeral UDP and the jailed process dropped'
	);
	is_deeply(
		$listening->[3],
		{
			protocol => 'tcp',
			address  => '0.0.0.0',
			port     => 80,
			commands => 'nginx',
			users    => 'root,www',
			pids     => [ 900, 901, 902 ]
		},
		'forked workers merged'
	);
	is( $listening->[6]{commands}, undef, 'no command known' );

	is_deeply(
		$F->collect( jail => 'www' ),
		[
			{
				protocol => 'tcp',
				address  => '192.0.2.80',
				port     => 22,
				commands => 'sshd',
				users    => 'root',
				pids     => [1234]
			}
		],
		'jail'
	);

	delete( $commands{'ps --libxo json -axww -o pid -o jid'} );
	ok( !eval { $F->collect; 1 }, 'dies without ps' );
}

# Linux
my $ss = <<'END';
udp   UNCONN 0      0              0.0.0.0:46762      0.0.0.0:*    users:(("avahi-daemon",pid=650,fd=14)) uid:104 ino:11381 sk:1 <->
udp   UNCONN 0      0       192.0.2.255:137      0.0.0.0:*    users:(("nmbd",pid=660,fd=17)) ino:3325141 sk:2 <->
udp   UNCONN 0      0      127.0.0.53%lo:53      0.0.0.0:*    users:(("systemd-resolve",pid=500,fd=13)) uid:991 ino:1 sk:3 <->
udp   UNCONN 0      0      [fe80::1]%eth0:546      [::]:*    ino:5 sk:4 <->
tcp   LISTEN 0      128            0.0.0.0:22         0.0.0.0:*    users:(("sshd",pid=812,fd=3)) ino:2 sk:5 <->
tcp   LISTEN 0      128               [::]:22            [::]:*    users:(("sshd",pid=812,fd=4)) ino:3 sk:6 <->
tcp   LISTEN 0      511                  *:80               *:*    users:(("apache2",pid=903,fd=4),("apache2",pid=902,fd=4),("apache2",pid=901,fd=4)) ino:4 sk:7 <->
sctp  LISTEN 0      128          192.0.2.10:9899           *:*    users:(("sctpd",pid=640,fd=3)) ino:6 sk:8 <->
      `- 192.0.2.11:9899
END
$sockets = $X->can('parse_ss')->($ss);
is( scalar( @{$sockets} ), 10, 'a socket per process, SCTP extra lines skipped' );
is_deeply(
	$sockets->[2],
	{
		protocol => 'udp',
		address  => '127.0.0.53%lo',
		port     => 53,
		command  => 'systemd-resolve',
		user     => getpwuid(991) // 991,
		pid      => 500,
	},
	'bound to an interface, with a uid'
);
is_deeply(
	$sockets->[3],
	{ protocol => 'udp', address => 'fe80::1%eth0', port => 546, command => undef, user => 'root', pid => undef },
	'no process, root'
);
is( $sockets->[6]{address}, '*', 'dual stack wildcard' );

my $root = tempdir( CLEANUP => 1 );
make_path( "$root/proc/sys/net/ipv4", "$root/proc/self/ns", "$root/proc/4242/ns", "$root/proc/4343/ns" );
open( my $fh, '>', "$root/proc/sys/net/ipv4/ip_local_port_range" ) or die($OS_ERROR);
print $fh "32768\t60999\n";
close($fh);
symlink( 'net:[4026531840]', "$root/proc/self/ns/net" );
symlink( 'net:[4026531840]', "$root/proc/4242/ns/net" );
symlink( 'net:[4026532999]', "$root/proc/4343/ns/net" );
{
	no warnings qw(redefine once);
	local $System::InvAndConf::Util::ROOT = $root;
	my @ran;
	local *System::InvAndConf::Util::run_command = sub { push( @ran, join( ' ', @_ ) ); return $ss };

	my $listening = $X->collect;
	is( $ran[0], 'ss -H -l -n -p -e -t -u', 'no SCTP without its module' );
	is_deeply(
		[ map { join( ' ', $_->{protocol}, $_->{address}, $_->{port} ) } @{$listening} ],
		[
			'sctp 192.0.2.10 9899',
			'tcp 0.0.0.0 22',
			'tcp :: 22',
			'tcp * 80',
			'udp 127.0.0.53%lo 53',
			'udp 192.0.2.255 137',
			'udp fe80::1%eth0 546',
		],
		'deduped, sorted, ephemeral UDP dropped'
	);
	is( $listening->[3]{commands}, 'apache2', 'one command for many processes' );
	is_deeply( $listening->[3]{pids}, [ 901, 902, 903 ], 'their pids, sorted' );

	is_deeply( $X->collect( pid => 4242 ), [], 'sharing the host network' );
	is( scalar(@ran), 1, 'without running ss' );
	$X->collect( pid => 4343 );
	is( $ran[1], 'nsenter -t 4343 -n -- ss -H -l -n -p -e -t -u', 'its own network' );
	ok( !eval { $X->collect( pid => 4444 );  1 }, 'dies for a process that is gone' );
	ok( !eval { $X->collect( pid => '1;x' ); 1 }, 'dies for a bad pid' );

	make_path("$root/proc/net");
	open( $fh, '>', "$root/proc/net/sctp" ) or die($OS_ERROR);
	close($fh);
	$X->collect;
	is( $ran[-1], 'ss -H -l -n -p -e -t -u -S', 'SCTP with its module' );

	local *System::InvAndConf::Util::run_command = sub { return undef };
	ok( !eval { $X->collect; 1 }, 'dies if ss fails' );
}

done_testing;
