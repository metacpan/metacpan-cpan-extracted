#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp               qw(tempdir);
use File::Path               qw(make_path);
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Kernel::Inventory::CrashDumps;
use System::InvAndConf::Sysctl;

my $C = 'System::InvAndConf::Kernel::Inventory::CrashDumps';

# kdump.conf, local, remote, and on a filesystem by UUID
is_deeply( [ $C->can('parse_kdump_conf')->("# nothing set\n") ], [ '/var/crash', undef ], 'kdump.conf defaults' );
is_deeply(
	[
		$C->can('parse_kdump_conf')->(
				  "path /var/crash\ncore_collector makedumpfile -l --message-level 7 -d 31\n#nfs old:/x\n"
				. "nfs nas.example.com:/export/crash\n"
		)
	],
	[ 'nfs:nas.example.com:/export/crash:/var/crash', 'makedumpfile -l --message-level 7 -d 31' ],
	'kdump.conf NFS target and collector, comments skipped'
);
is_deeply(
	[ $C->can('parse_kdump_conf')->("xfs UUID=1234\npath /crash\n") ],
	[ 'xfs:UUID=1234:/crash', undef ],
	'kdump.conf filesystem target'
);

# kdump-tools
is_deeply(
	[ $C->can('parse_kdump_tools')->(qq{KDUMP_COREDIR="/var/crash"\nMAKEDUMP_ARGS="-c -d 31"\n}) ],
	[ '/var/crash', 'makedumpfile -c -d 31' ],
	'kdump-tools local'
);
is_deeply(
	[ $C->can('parse_kdump_tools')->(qq{#SSH="x\@y"\nSSH="kdump\@crash.example.com"\nKDUMP_COREDIR=/srv/crash\n}) ],
	[ 'ssh:kdump@crash.example.com:/srv/crash', undef ],
	'kdump-tools SSH, unquoted path'
);
is_deeply( [ $C->can('parse_kdump_tools')->('') ], [ '/var/crash', undef ], 'kdump-tools defaults' );

# what is mocked
my %commands;
my %sysctls;
no warnings 'redefine';
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
local *System::InvAndConf::Sysctl::sysctl           = sub { return $sysctls{ $_[0] } };
use warnings 'redefine';

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;
my $put = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

is_deeply(
	$C->collect( os => 'linux' ),
	{ map { $_ => undef } qw(enabled requested reserved device target collector coredump_storage) },
	'Linux with nothing, all undef'
);

# asked for, but nothing reserved or loaded
$put->( '/proc/cmdline',                  "BOOT_IMAGE=/vmlinuz ro crashkernel=1G-4G:192M quiet\n" );
$put->( '/sys/kernel/kexec_crash_loaded', "0\n" );
$put->( '/sys/kernel/kexec_crash_size',   "0\n" );
$put->( '/etc/default/kdump-tools',       qq{KDUMP_COREDIR="/var/crash"\n} );
$put->( '/proc/sys/kernel/core_pattern',  "|/lib/systemd/systemd-coredump %P %u %g %s %t %c %h\n" );
is_deeply(
	[ @{ $C->collect( os => 'linux' ) }{qw(enabled requested reserved target collector coredump_storage)} ],
	[ 0, '1G-4G:192M', 0, '/var/crash', undef, 'external' ],
	'Linux, crashkernel asked for, none reserved, kdump-tools, coredump default'
);

# loaded, kdump.conf over kdump-tools, coredump drop ins
$put->( '/sys/kernel/kexec_crash_loaded',                    "1\n" );
$put->( '/sys/kernel/kexec_crash_size',                      "268435456\n" );
$put->( '/etc/kdump.conf',                                   "path /crash\n" );
$put->( '/etc/systemd/coredump.conf',                        "[Coredump]\nStorage=journal\n" );
$put->( '/usr/lib/systemd/coredump.conf.d/50-none.conf',     "[Coredump]\nStorage=none\n" );
$put->( '/usr/lib/systemd/coredump.conf.d/10-external.conf', "[Coredump]\nStorage=external\n" );
my $linux = $C->collect( os => 'linux' );
is_deeply(
	[ @{$linux}{qw(enabled reserved target coredump_storage)} ],
	[ 1, 268435456, '/crash', 'none' ],
	'Linux, loaded, kdump.conf, last drop in by name wins'
);
$put->( '/etc/systemd/coredump.conf.d/50-none.conf', "[Coredump]\nStorage=external\n" );
is( $C->collect( os => 'linux' )->{coredump_storage}, 'external', 'a /etc drop in replaces one of the same name' );
$put->( '/proc/sys/kernel/core_pattern', "core\n" );
is( $C->collect( os => 'linux' )->{coredump_storage}, undef, 'not systemd-coredump, undef' );

# FreeBSD
is_deeply(
	[ @{ $C->collect( os => 'freebsd' ) }{qw(enabled device target collector)} ],
	[ undef, undef, undef, undef ],
	'FreeBSD with nothing'
);
$commands{'sysctl -n kern.shutdown.dumpdevname'} = "\n";
$sysctls{'debug.minidump'}                       = '1';
$commands{'sysrc -n dumpdir'}                    = "/var/crash\n";
is_deeply(
	[ @{ $C->collect( os => 'freebsd' ) }{qw(enabled device target collector)} ],
	[ 0, undef, '/var/crash', 'minidump' ],
	'FreeBSD without a dump device'
);
$commands{'sysctl -n kern.shutdown.dumpdevname'} = "ada0p3\n";
$sysctls{'debug.minidump'}                       = '0';
is_deeply(
	[ @{ $C->collect( os => 'freebsd' ) }{qw(enabled device collector)} ],
	[ 1, 'ada0p3', 'full' ],
	'FreeBSD dump device, full dumps'
);

ok( !eval { $C->collect( os => 'MSWin32' ); 1 }, 'other OSes die' );

done_testing;
