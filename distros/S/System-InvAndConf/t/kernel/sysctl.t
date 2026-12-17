#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use System::InvAndConf::Kernel::Inventory::Sysctl;
use System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD;
use System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux;

my $S = 'System::InvAndConf::Kernel::Inventory::Sysctl';

ok( $S->can('valid_name')->('net.ipv4.conf.eth0/100.rp_filter'), 'Linux / in a part' );
ok( $S->can('valid_name')->('dev.igb.0.%desc'),                  'FreeBSD %' );
ok( !$S->can('valid_name')->('net..ipv4'),                       'empty part' );
ok( !$S->can('valid_name')->('-w'),                              'no leading -' );
ok( !$S->can('valid_name')->('a b'),                             'no spaces' );
ok( $S->can('valid_value')->("4096\t87380"),                     'tabs' );
ok( !$S->can('valid_value')->("1\n2"),                           'no newlines' );
ok( !$S->can('valid_value')->('1 # x'),                          'no comments' );
is( $S->can('normalize_value')->(" 4096\t87380  6291456\n"), '4096 87380 6291456', 'normalized' );

is_deeply(
	[ $S->can('parse_conf')->("# c\n; c\nkern.ipc.somaxconn=4096\n -net.ipv4.ip_forward = 1 \n\nbogus\n") ],
	[ { name => 'kern.ipc.somaxconn', value => '4096' }, { name => 'net.ipv4.ip_forward', value => '1' } ],
	'parse conf'
);
is_deeply(
	[
		map { $_->{value} } $S->can('parse_conf')->( "net.inet.ip.forwarding=1 # router\n", freebsd => 1 ),
		$S->can('parse_conf')->("net.ipv4.ip_local_port_range = 32768 60999\n")
	],
	[ '1', '32768 60999' ],
	'FreeBSD ends a value at a space, the rest a comment, Linux keeps it'
);
{
	my $freebsd_root = tempdir( CLEANUP => 1 );
	make_path("$freebsd_root/etc");
	write_file( "$freebsd_root/etc/sysctl.conf", "net.inet.ip.forwarding=1\t# router\n" );
	local $System::InvAndConf::Util::ROOT = $freebsd_root;
	no warnings 'redefine';
	local *System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD::read_values = sub { return {} };
	local *System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD::writable    = sub { return {} };
	local *System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD::tunable     = sub { return {} };
	my $facts = $S->collect( os => 'freebsd', persisted => 1 );
	is_deeply( $facts->{persisted}, { 'net.inet.ip.forwarding' => '1' }, 'FreeBSD persisted, its comment left off' );
}
is(
	$S->can('edit_conf')->(
		"# tuning\nkern.ipc.somaxconn=128\nvm.swappiness=60\nkern.ipc.somaxconn=256\nnet.inet.tcp.msl=30000\n",
		set    => { 'kern.ipc.somaxconn' => 4096, 'kern.maxfiles' => 200000 },
		absent => ['vm.swappiness']
	),
	"# tuning\nkern.ipc.somaxconn=4096\nnet.inet.tcp.msl=30000\nkern.maxfiles=200000\n",
	'edit conf, first line replaced, repeats and absent removed, new at the end, rest kept'
);
is( $S->can('edit_conf')->( undef, set => {}, absent => [] ), '', 'nothing' );
is(
	$S->can('owned_conf')->( { 'vm.swappiness' => 10, 'net.core.somaxconn' => 4096 } ),
	"# Managed by DangerNoodle, changes here are overwritten.\nnet.core.somaxconn = 4096\nvm.swappiness = 10\n",
	'owned conf'
);
is( $S->can('owned_conf')->( {} ), '', 'owned conf empty' );

my $glob = $S->can('glob_regex');
ok( 'net.inet.tcp.sendspace' =~ $glob->('net.inet.*.sendspace'), '* in a part' );
ok( 'net.inet.tcp.sendspace' !~ $glob->('net.*'),                '* not across parts' );
ok( 'net.inet.tcp.sendspace' =~ $glob->('net.**'),               '** across parts' );
ok( 'vm.swappiness'          =~ $glob->('vm.swappines?'),        '?' );
ok( 'vmXswappiness'          !~ $glob->('vm.swappiness'),        '. is literal' );

# FreeBSD output
is_deeply(
	System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD::parse_output(
		"kern.ostype=FreeBSD\nkern.conftxt=options X\nmachine amd64\nkern.ipc.somaxconn=4096\n",
		[ 'kern.ostype', 'kern.conftxt', 'kern.ipc.somaxconn' ]
	),
	{ 'kern.ostype' => 'FreeBSD', 'kern.conftxt' => 'options X machine amd64', 'kern.ipc.somaxconn' => '4096' },
	'FreeBSD output, multi line values'
);

# a fake Linux root
my $root = tempdir( CLEANUP => 1 );
make_path( "$root/proc/sys/vm", "$root/proc/sys/net/ipv4/conf/eth0.100", "$root/proc/sys/kernel",
	"$root/etc/sysctl.d" );
write_file( "$root/proc/sys/vm/swappiness",                    "60\n" );
write_file( "$root/proc/sys/net/ipv4/conf/eth0.100/rp_filter", "1\n" );
write_file( "$root/proc/sys/kernel/osrelease",                 "6.1.0\n" );
write_file( "$root/proc/sys/net/ipv4/tcp_rmem",                "4096\t131072\t6291456\n" );
chmod( 0444, "$root/proc/sys/kernel/osrelease" );
write_file( "$root/etc/sysctl.d/zz-dangernoodle.conf", "vm.swappiness = 10\n" );
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $S->collect(
		os        => 'linux',
		names     => [ 'vm.swappiness', 'kernel.osrelease', 'net.ipv4.conf.eth0/100.rp_filter', 'nope.nope' ],
		globs     => ['net.ipv4.tcp_*'],
		persisted => 1
	);
	is_deeply(
		$facts->{values},
		{
			'vm.swappiness'                    => '60',
			'kernel.osrelease'                 => '6.1.0',
			'net.ipv4.conf.eth0/100.rp_filter' => '1',
			'net.ipv4.tcp_rmem'                => '4096 131072 6291456',
		},
		'values, a . in a dir as /, globs, missing left out'
	);
	is_deeply( $facts->{writable},  { 'vm.swappiness' => 1, 'net.ipv4.conf.eth0/100.rp_filter' => 1 }, 'writable' );
	is_deeply( $facts->{persisted}, { 'vm.swappiness' => '10' },                                       'persisted' );
	is( $facts->{conf_path}, '/etc/sysctl.d/zz-dangernoodle.conf', 'conf path' );
}
ok(
	( grep { $_ eq 'kernel.kptr_restrict' } System::InvAndConf::Kernel::Inventory::Sysctl::default_names('linux') ),
	'Linux defaults'
);
ok(
	(
		grep { $_ eq 'security.bsd.see_other_uids' }
			System::InvAndConf::Kernel::Inventory::Sysctl::default_names('freebsd')
	),
	'FreeBSD defaults'
);
is_deeply( [ System::InvAndConf::Kernel::Inventory::Sysctl::default_names('plan9') ], [], 'none elsewhere' );
write_file( "$root/proc/sys/kernel/kptr_restrict", "1\n" );
{
	local $System::InvAndConf::Util::ROOT = $root;
	my $facts = $S->collect( os => 'linux', defaults => 1 );
	is_deeply( $facts->{values}, { 'kernel.kptr_restrict' => '1' }, 'the defaults read, those not there left out' );
}

# the inventory listing, sorted, with what is kept for the next boot
{
	no warnings 'redefine';
	my %given;
	local *System::InvAndConf::Kernel::Inventory::Sysctl::collect = sub {
		my ( $class, %opts ) = @_;
		%given = %opts;
		return {
			values    => { 'vm.swappiness' => '10', 'kernel.kptr_restrict' => '1' },
			persisted => { 'vm.swappiness' => '10' }
		};
	};
	is_deeply(
		System::InvAndConf::Kernel::Inventory::Sysctl->inventory( globs => ['vm.*'] ),
		[
			{ name => 'kernel.kptr_restrict', value => '1',  persisted => undef },
			{ name => 'vm.swappiness',        value => '10', persisted => '10' },
		],
		'inventory'
	);
	is_deeply(
		[ @given{qw(globs persisted defaults)} ],
		[ ['vm.*'], 1, 1 ],
		'globs, persisted, and defaults asked for'
	);
}

done_testing;
