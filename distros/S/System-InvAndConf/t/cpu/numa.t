#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::CPU::Inventory::NUMA;
use System::InvAndConf::Sysctl;

my $N = 'System::InvAndConf::CPU::Inventory::NUMA';

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

is_deeply( [ $N->can('cpu_list')->('0-3,8, 10') ], [ 0, 1, 2, 3, 8, 10 ], 'cpu list' );
is_deeply( [ $N->can('cpu_list')->('') ],          [],                    'empty cpu list' );
is( $N->can('cpu_ranges')->( 0, 1, 2, 3, 8, 9, 12 ), '0-3,8-9,12', 'ranges' );
is( $N->can('cpu_ranges')->(),                       '',           'no CPUs' );

# Linux, two nodes, the second with memory only
{
	my $root = tempdir( CLEANUP => 1 );
	$put_in->( $root, '/sys/devices/system/node/node0/cpulist', "0-3,8-11\n" );
	$put_in->(
		$root,
		'/sys/devices/system/node/node0/meminfo',
		"Node 0 MemTotal:       16384 kB\nNode 0 MemFree: 1 kB\n"
	);
	$put_in->( $root, '/sys/devices/system/node/node1/cpulist', "\n" );
	$put_in->( $root, '/sys/devices/system/node/node1/meminfo', "Node 1 MemTotal:       8192 kB\n" );
	make_path( $root . '/sys/devices/system/node/power' );
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		$N->collect( os => 'linux' ),
		[
			{ node => 0, cpus => '0-3,8-11', cpu_count => 8, memory => 16777216 },
			{ node => 1, cpus => '',         cpu_count => 0, memory => 8388608 },
		],
		'linux nodes'
	);
}
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is_deeply( $N->collect( os => 'linux' ), [], 'linux without nodes' );
}

# FreeBSD
{
	no warnings 'redefine';
	my %sysctls = (
		'vm.ndomains'                  => 2,
		'hw.pagesize'                  => 4096,
		'hw.ncpu'                      => 4,
		'vm.domain.0.stats.page_count' => 1000,
		'vm.domain.1.stats.page_count' => 500,
	);
	my $tree = {
		'dev.cpu.0.%domain' => 0,
		'dev.cpu.1.%domain' => 1,
		'dev.cpu.2.%domain' => 0,
		'dev.cpu.3.%domain' => 1,
		'dev.cpu.0.%desc'   => 'ACPI CPU',
	};
	local *System::InvAndConf::Sysctl::sysctl      = sub { return $sysctls{ $_[0] } };
	local *System::InvAndConf::Sysctl::sysctl_tree = sub { return $tree };
	is_deeply(
		$N->collect( os => 'freebsd' ),
		[
			{ node => 0, cpus => '0,2', cpu_count => 2, memory => 4096000 },
			{ node => 1, cpus => '1,3', cpu_count => 2, memory => 2048000 },
		],
		'freebsd domains'
	);

	$sysctls{'vm.ndomains'} = 1;
	$tree = {};
	is_deeply(
		$N->collect( os => 'freebsd' ),
		[ { node => 0, cpus => '0-3', cpu_count => 4, memory => 4096000 } ],
		'freebsd without NUMA, every CPU in domain 0'
	);

	delete( $sysctls{'vm.ndomains'} );
	is_deeply( $N->collect( os => 'freebsd' ), [], 'freebsd without vm.ndomains' );
}

ok( !eval { $N->collect( os => 'MSWin32' ); 1 }, 'other OSes die' );

done_testing;
