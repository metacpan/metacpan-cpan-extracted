#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use JSON;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Boot::Inventory::Environments;

require( $Bin . '/lib_fixtures.pl' );

no warnings 'redefine';

my $E = 'System::InvAndConf::Boot::Inventory::Environments';

my $mounts_of = sub {
	return System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p(
		JSON->new->decode( fixture( $_[0] ) ) );
};
is( $E->can('root_fstype')->( $mounts_of->('mount-p-zfs.json') ), 'zfs', 'root on ZFS' );
is( $E->can('root_fstype')->( $mounts_of->('mount-p-ufs.json') ), 'ufs', 'root on UFS' );
is( $E->can('root_fstype')->( [] ),                                undef, 'root not listed' );
is_deeply(
	$E->can('parse_bectl')->( fixture('bectl-list.txt') ),
	[
		{ name => '14.3-p3',   active => 1, active_reboot => 1, temporary => 0, created => '2026-09-02 08:01' },
		{ name => 'default',   active => 0, active_reboot => 0, temporary => 0, created => '2026-01-15 10:22' },
		{ name => 'next-test', active => 0, active_reboot => 0, temporary => 1, created => '2026-10-20 19:45' },
	],
	'bectl list, sorted, space and mountpoint left out'
);

my %commands;
my @run;
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands, ran => \@run );

is( $E->collect( os => 'linux' ), undef, 'not on Linux' );
is( scalar(@run),                          0,     'nothing run on Linux' );

%commands = ( 'mount --libxo json -p' => [ fixture('mount-p-ufs.json'), 0 ] );
is_deeply( $E->collect( os => 'freebsd' ), [],                        'UFS root, none' );
is_deeply( \@run,                          ['mount --libxo json -p'], 'UFS root, bectl not run' );

%commands = (
	'mount --libxo json -p' => [ fixture('mount-p-zfs.json'), 0 ],
	'bectl list -H'         => [ fixture('bectl-list.txt'),   0 ],
);
is( scalar( @{ $E->collect( os => 'freebsd' ) } ), 3, 'ZFS root' );

$commands{'bectl list -H'} = [ "libbe_init(\"\") failed.\n", 1 ];
ok( !eval { $E->collect( os => 'freebsd' ); 1 }, 'bectl failing dies' );
like( $EVAL_ERROR, qr/\Abectl list failed/, 'bectl error' );

%commands = ();
is( $E->collect( os => 'freebsd' ), undef, 'mount -p failing, nothing to go by' );

done_testing;
