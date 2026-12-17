#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use System::InvAndConf::Util;

my $root = tempdir( CLEANUP => 1 );
make_path( $root . '/etc', $root . '/jails/www/etc', $root . '/jails/bad' );
write_file( $root . '/etc/raw.conf',             "  x\r\n" );
write_file( $root . '/jails/www/etc/login.conf', "default:\n" );
write_file( $root . '/etc/target.conf',          "host\n" );
symlink( $root . '/etc', $root . '/jails/bad/etc' );

{
	local $System::InvAndConf::Util::ROOT = $root;
	my $read_raw = \&System::InvAndConf::Util::read_raw;
	is( $read_raw->('/etc/raw.conf'),                    "  x\r\n",    'read as is, under ROOT' );
	is( $read_raw->('/etc/missing.conf'),                undef,        'undef if not there' );
	is( $read_raw->(undef),                              undef,        'undef for no path' );
	is( $read_raw->( '/etc/login.conf', '/jails/www' ),  "default:\n", 'under a root' );
	is( $read_raw->( '/etc/target.conf', '/jails/bad' ), undef,        'not through a symlink in it' );
	is( $read_raw->( '/etc/raw.conf', '' ),              "  x\r\n",    'an empty root is the host' );
}

{

	package Fake::Boolean;
	sub new { my ( $class, $value ) = @_; return bless( \$value ); }

	package main;
}
is( System::InvAndConf::Util::is_bool( Fake::Boolean->new(1) ), 1, 'a boolean' );
is( System::InvAndConf::Util::is_bool(1),                       0, 'not 1' );
is( System::InvAndConf::Util::is_bool( {} ),                    0, 'not a hash' );
is_deeply(
	[
		System::InvAndConf::Util::flag_errors(
			{ force => 1, allow_remove => '', allow_x => Fake::Boolean->new(0), remove_home => 'yes', on => [] },
			qw(force allow_remove allow_x remove_home on missing)
		)
	],
	[ 'remove_home is not true or false', 'on is not true or false' ],
	'flags checked, left out is fine'
);

{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { return "/sbin/init\nchronyd  \n\n/usr/sbin/sshd\n" };
	is_deeply( System::InvAndConf::Util::process_names(), [qw(init chronyd sshd)], 'process names, without dirs' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is_deeply( System::InvAndConf::Util::process_names(), [], 'empty if ps fails' );
}

# libxo_json, --libxo json right after the command
{
	no warnings 'redefine';
	my $ran;
	local *System::InvAndConf::Util::run_command = sub { $ran = join( ' ', @_ ); return '{"jail-information": {}}' };
	is_deeply( System::InvAndConf::Util::libxo_json( 'jls', 'jid' ), { 'jail-information' => {} }, 'libxo JSON' );
	is( $ran, 'jls --libxo json jid', 'libxo after the command' );
	local *System::InvAndConf::Util::run_command = sub { return '[1]' };
	is( System::InvAndConf::Util::libxo_json('jls'), undef, 'undef if not an object' );
}

# freebsd_processes, libxo names mapped back to the keywords
{
	no warnings 'redefine';
	my $ran;
	local *System::InvAndConf::Util::run_command = sub {
		$ran = join( ' ', @_ );
		return '{"process-information": {"process": [{"pid":"0","jail-id":"0","command":"kernel"}, '
			. '{"pid":"812","jail-id":"3","command":"nginx"}]}}';
	};
	is_deeply(
		System::InvAndConf::Util::freebsd_processes(qw(pid jid comm)),
		[ { pid => '0', jid => '0', comm => 'kernel' }, { pid => '812', jid => '3', comm => 'nginx' } ],
		'FreeBSD processes'
	);
	is( $ran, 'ps --libxo json -axww -o pid -o jid -o comm', 'a -o per keyword' );
	local *System::InvAndConf::Util::run_command = sub { return 'not json' };
	is( System::InvAndConf::Util::freebsd_processes('pid'), undef, 'undef for bad output' );
	local *System::InvAndConf::Util::run_command = sub { return undef };
	is( System::InvAndConf::Util::freebsd_processes('pid'), undef, 'undef if ps fails' );
}

# unknown_keys
is_deeply( [ System::InvAndConf::Util::unknown_keys( { a => 1 }, undef, 'a' ) ], [], 'no unknown keys' );
is_deeply(
	[ System::InvAndConf::Util::unknown_keys( { z => 1, a => 1, y => 1 }, undef, 'a' ) ],
	[ 'unknown key "y", only a', 'unknown key "z", only a' ],
	'top level, sorted'
);
is_deeply(
	[ System::InvAndConf::Util::unknown_keys( { flag => 1 }, 'loader', qw(set absent) ) ],
	['loader has an unknown key "flag", only set and absent'],
	'nested, two known'
);
is_deeply(
	[ System::InvAndConf::Util::unknown_keys( { x => 1 }, 'route 1', qw(destination gateway metric) ) ],
	['route 1 has an unknown key "x", only destination, gateway, and metric'],
	'three known'
);

# commands for inventory, in the C locale, and a signal never a success
{
	local $ENV{LC_ALL} = 'de_DE.UTF-8';
	is( System::InvAndConf::Util::run_command( 'sh', '-c', 'echo $LC_ALL' ), "C\n", 'run with LC_ALL of C' );
}
is_deeply(
	[ System::InvAndConf::Util::run_command_status( 'sh', '-c', 'echo part; kill -TERM $$' ) ],
	[ undef, -1 ],
	'killed by a signal, its output not used'
);
{
	local $System::InvAndConf::Util::TIMEOUT = 1;
	my $started = time();
	is_deeply(
		[ System::InvAndConf::Util::run_command_status( 'sh', '-c', 'exec >/dev/null; sleep 30' ) ],
		[ undef, -1 ],
		'timed out after closing its output'
	);
	ok( time() - $started < 10, 'and killed, not waited for' );

	# a child it started, which would outlive it if only it were killed
	my $pid_file = $root . '/child.pid';
	System::InvAndConf::Util::run_command_status( 'sh', '-c', 'sleep 30 & echo $! > "$0"; wait', $pid_file );
	my $child_pid = read_file($pid_file);
	chomp($child_pid);
	# the killed child is reaped by init, which may take a moment
	my $tries = 0;
	while ( kill( 0, $child_pid ) && $tries < 50 ) {
		select( undef, undef, undef, 0.1 );
		$tries++;
	}
	ok( !kill( 0, $child_pid ), 'its process group killed too' );
}

is(
	System::InvAndConf::Util::strip_url_credentials('https://user:p@ss@repo.example.com/debian http://h2/x@y'),
	'https://repo.example.com/debian http://h2/x@y',
	'credentials taken out to the last @ of each authority'
);
is( System::InvAndConf::Util::strip_url_credentials(undef), undef, 'undef as is' );

my $parse_pci = \&System::InvAndConf::Util::parse_pci_address;
is( $parse_pci->('00:82:00:00'),     '0000:82:00.0', 'four colon parts' );
is( $parse_pci->('5:0:0'),           '0000:05:00.0', 'three parts, no domain' );
is( $parse_pci->('00h:81h:00h:00h'), '0000:81:00.0', 'parts ending in h' );
is( $parse_pci->('41:00.1'),         '0000:41:00.1', 'Linux form without the domain' );
is( $parse_pci->('0000:3B:02.3'),    '0000:3b:02.3', 'lower cased' );
is( $parse_pci->('2/0/0'),           '0000:02:00.0', 'vm-bhyve, decimal' );
is( $parse_pci->('10/31/7'),         '0000:0a:1f.7', 'vm-bhyve, decimal to hex' );
is( $parse_pci->('N/A'),             undef,          'not a PCI address' );
is( $parse_pci->('nope'),            undef,          'nor this' );

my $size_bytes = \&System::InvAndConf::Util::size_bytes;
is_deeply(
	[ map { $size_bytes->($_) } ( '16 GiB', '512 kB', '64 bytes', '2 TB', 'No Module Installed' ) ],
	[ 16 * 1024**3, 512 * 1024, 64, 2 * 1024**4, undef ],
	'sizes as dmidecode gives them, all powers of 1024'
);
is( $size_bytes->('1024 MB'),                          1024**3,                'a cache size' );
is( $size_bytes->('278G'),                             278 * 1024**3,          'a size without the B' );
is( $size_bytes->('278.5 GB [0x22cee000 Sectors]'),    int( 278.5 * 1024**3 ), 'text after the size' );
is( $size_bytes->('16 GBx'),                           undef,                  'not a unit known' );
is( $size_bytes->('lots'),                             undef,                  'not a size' );
is( $size_bytes->('512'),                              undef,                  'no unit' );
is( $size_bytes->( '300 GB', base => 1000 ),           300 * 1000**3,          'in steps of 1000' );
is( $size_bytes->( '512', unit => 'M' ),               512 * 1024**2,          'a number in the unit given' );
is( $size_bytes->( '2GB', decimal_b => 1 ),            2 * 1000**3,            'GB as libvirt has it' );
is( $size_bytes->( '1.5GiB', decimal_b => 1 ),         1.5 * 1024**3,          'GiB as libvirt has it' );
is( $size_bytes->( '2G', decimal_b => 1 ),             2 * 1024**3,            'G as libvirt has it' );
is( $size_bytes->( '50%', unit => 'B', whole => 1 ),   undef,                  'a percentage' );
is( $size_bytes->( '10G x', unit => 'B', whole => 1 ), undef,                  'more than the size' );

# loading a module by name
{
	my $lib = tempdir( CLEANUP => 1 );
	make_path( $lib . '/Fake/Load' );
	write_file( $lib . '/Fake/Load/Good.pm',   "package Fake::Load::Good;\nour \$LOADED = 1;\n1;\n" );
	write_file( $lib . '/Fake/Load/Broken.pm', "package Fake::Load::Broken;\nuse Fake::Load::Nowhere;\n1;\n" );
	local @INC = ( $lib, @INC );
	my $load = \&System::InvAndConf::Util::load_module;

	is( $load->('Fake::Load::Good'), 'Fake/Load/Good.pm', 'a module loaded, its file returned' );
	is( do { no warnings 'once'; $Fake::Load::Good::LOADED }, 1,                   'and it ran' );
	is( $load->('Fake::Load::Good'),                          'Fake/Load/Good.pm', 'loading it again the same' );
	ok( !eval { $load->('Fake::Load::Missing'); 1 }, 'one not there dies' );
	like( $@, qr/\ACan't locate Fake\/Load\/Missing\.pm in \@INC/, 'as require does' );
	is( $load->( 'Fake::Load::Missing', missing_ok => 1 ), undef, 'unless missing_ok' );
	ok(
		!eval { $load->( 'Fake::Load::Broken', missing_ok => 1 ); 1 },
		'one there that does not compile dies all the same'
	);
	like( $@, qr/\ACan't locate Fake\/Load\/Nowhere\.pm in \@INC/, 'saying what it lacks' );
}

done_testing;
