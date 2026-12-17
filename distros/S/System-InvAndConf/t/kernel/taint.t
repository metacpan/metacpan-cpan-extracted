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
use System::InvAndConf::Kernel::Inventory::Taint;

is_deeply(
	[ System::InvAndConf::Kernel::Inventory::Taint::decode_number(4097) ],
	[ 'proprietary', 'out_of_tree' ],
	'a number'
);
is_deeply( [ System::InvAndConf::Kernel::Inventory::Taint::decode_number(0) ],         [], 'clean' );
is_deeply( [ System::InvAndConf::Kernel::Inventory::Taint::decode_number( 1 << 30 ) ], [], 'unknown bits ignored' );
is_deeply( [ System::InvAndConf::Kernel::Inventory::Taint::decode_number('x') ],       [], 'not a number' );
is_deeply( [ System::InvAndConf::Kernel::Inventory::Taint::decode_letters("POE\n") ],
	[ 'proprietary', 'out_of_tree', 'unsigned' ], 'letters' );
is_deeply( [ System::InvAndConf::Kernel::Inventory::Taint::decode_letters(undef) ], [], 'no letters' );

my $root = tempdir( CLEANUP => 1 );
make_path( "$root/proc/sys/kernel", "$root/sys/kernel/security", "$root/sys/module/zfs", "$root/sys/module/xfs" );
write_file( "$root/proc/sys/kernel/tainted",      "12289\n" );
write_file( "$root/sys/kernel/security/lockdown", "none [integrity] confidentiality\n" );
write_file( "$root/sys/module/zfs/taint",         "PO\n" );
write_file( "$root/sys/module/xfs/taint",         "\n" );
{
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply(
		System::InvAndConf::Kernel::Inventory::Taint->collect( os => 'linux' ),
		{
			number   => 12289,
			flags    => [ 'proprietary', 'out_of_tree', 'unsigned' ],
			lockdown => 'integrity',
			modules  => { zfs => [ 'proprietary', 'out_of_tree' ], xfs => [] },
		},
		'Linux'
	);
	is( System::InvAndConf::Kernel::Inventory::Taint->collect( os => 'freebsd' ),
		undef, 'only of Linux, so undef on FreeBSD' );
}
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	my $taint = System::InvAndConf::Kernel::Inventory::Taint->collect( os => 'linux' );
	is( $taint->{number},   undef, 'unknown without the file' );
	is( $taint->{lockdown}, undef, 'no lockdown without securityfs' );
}

done_testing;
