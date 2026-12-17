#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::Util;
use System::InvAndConf::Storage::Inventory::Multipath;
use System::InvAndConf::Storage::Inventory::Multipath::backends::Linux;
use System::InvAndConf::Storage::Inventory::Multipath::backends::FreeBSD;

my $M = 'System::InvAndConf::Storage::Inventory::Multipath';
my $L = 'System::InvAndConf::Storage::Inventory::Multipath::backends::Linux';
my $F = 'System::InvAndConf::Storage::Inventory::Multipath::backends::FreeBSD';

my $read_data = sub {
	my ($name) = @_;
	open( my $fh, '<', 't/data/' . $name ) or die( $name . ': ' . $OS_ERROR );
	local $INPUT_RECORD_SEPARATOR;
	return <$fh>;
};

# the fields that say how healthy a device is
my $health = sub {
	my ($items) = @_;
	return [
		map {
			join( ' ', map { $_ // '-' } @{$_}{qw(name state paths active_paths total_paths failed_paths)} )
		} @{$items}
	];
};

is_deeply(
	$health->(
		[
			$M->can('item')
				->( { name => 'a' }, [ { name => 'sdc', usable => 1 }, { name => 'sdb', usable => 1 } ] ),
			$M->can('item')
				->( { name => 'b' }, [ { name => 'sdc', usable => 0 }, { name => 'sdb', usable => 1 } ] ),
			$M->can('item')
				->( { name => 'c' }, [ { name => 'sdc', usable => 0 }, { name => 'sdb', usable => 0 } ] ),
		]
	),
	[ 'a ok sdb,sdc 2 2 -', 'b degraded sdb,sdc 1 2 sdc', 'c failed sdb,sdc 0 2 sdb,sdc' ],
	'ok, degraded, and failed'
);

# Linux, a fake sysfs with two maps and a dm device that is not one
my $root = tempdir( CLEANUP => 1 );
my $put  = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
my %commands;
my @ran;
{
	no warnings 'redefine';
	*System::InvAndConf::Util::run_command = sub {
		my $line = join( ' ', @_ );
		push( @ran, $line );
		return $commands{$line};
	};
}
{
	local $System::InvAndConf::Util::ROOT = $root;
	$put->( '/sys/block/dm-2/dm/uuid', "LVM-abc\n" );
	is_deeply( $L->collect, [], 'no multipath maps, nothing run' );
	is_deeply( \@ran,       [], 'neither multipathd nor dmsetup' );

	$put->( '/sys/block/dm-0/dm/uuid',        "mpath-3600a098038303053453f463045727a2d\n" );
	$put->( '/sys/block/dm-0/dm/name',        "mpatha\n" );
	$put->( '/sys/block/dm-0/size',           "209715200\n" );
	$put->( '/sys/block/dm-0/slaves/sdb/dev', "8:16\n" );
	$put->( '/sys/block/dm-0/slaves/sdc/dev', "8:32\n" );
	$put->( '/sys/block/dm-1/dm/uuid',        "mpath-36005076802810d5a3000000000000012\n" );
	$put->( '/sys/block/dm-1/dm/name',        "backup\n" );
	$put->( '/sys/block/dm-1/size',           "1048576\n" );
	$put->( '/sys/block/dm-1/slaves/sdd/dev', "8:48\n" );
	$put->( '/sys/block/dm-1/slaves/sde/dev', "8:64\n" );

	my $maps = $L->can('sysfs_maps')->();
	is_deeply(
		$maps->{mpatha},
		{
			device => 'dm-0',
			wwid   => '3600a098038303053453f463045727a2d',
			size   => 107374182400,
			paths  => { '8:16' => 'sdb', '8:32' => 'sdc' }
		},
		'a map from sysfs'
	);
	is( scalar( keys( %{$maps} ) ), 2, 'only the mpath- dm devices' );

	$commands{'multipathd show maps json'} = $read_data->('multipathd-show-maps.json');
	my $items = $L->collect;
	is_deeply(
		$health->($items),
		[ 'backup ok sdd,sde 2 2 -', 'mpatha degraded sdb,sdc 1 2 sdc' ],
		'from multipathd, a ghost path usable, a failed one not'
	);
	is_deeply(
		[ @{ $items->[1] }{qw(wwid device size policy)} ],
		[ '3600a098038303053453f463045727a2d', 'dm-0', 107374182400, 'service-time 0' ],
		'wwid, device, size from sysfs, and the first group selector'
	);

	# multipathd not running
	delete( $commands{'multipathd show maps json'} );
	$commands{'dmsetup status --target multipath'}
		= "backup: 0 1048576 multipath 2 0 0 0 1 1 A 0 2 1 8:48 A 0 1 8:64 A 0 1\n"
		. "mpatha: 0 209715200 multipath 2 0 0 0 2 1 A 0 1 0 8:16 A 0 E 0 1 0 8:32 F 3\n";
	$commands{'dmsetup table --target multipath'}
		= "backup: 0 1048576 multipath 0 0 1 1 round-robin 0 2 1 8:48 1 8:64 1\n"
		. "mpatha: 0 209715200 multipath 1 queue_if_no_path 1 alua 2 1 service-time 0 1 2 8:16 1 1 service-time 0 1 2 8:32 1 1\n";
	$items = $L->collect;
	is_deeply(
		$health->($items),
		[ 'backup ok sdd,sde 2 2 -', 'mpatha degraded sdb,sdc 1 2 sdc' ],
		'from dmsetup, paths named from sysfs'
	);
	is_deeply( [ map { $_->{policy} } @{$items} ], [ 'round-robin 0', 'service-time 0' ], 'policy from the table' );

	delete( $commands{'dmsetup status --target multipath'} );
	ok( !eval { $L->collect; 1 }, 'dies with maps but nothing to read them with' );
}

# FreeBSD
{
	no warnings 'redefine';
	my $loaded = 0;
	local *System::InvAndConf::Sysctl::sysctl = sub { return $loaded ? '0' : undef };
	@ran = ();
	is_deeply( $F->collect, [], 'class not loaded, nothing' );
	is_deeply( \@ran,       [], 'gmultipath not run' );

	$loaded = 1;
	$commands{'gmultipath list'} = $read_data->('gmultipath-list.txt');
	my $items = $F->collect;
	is_deeply(
		$health->($items),
		[ 'disk0 ok da2,da3 2 2 -', 'disk1 degraded da0,da1 1 2 da1' ],
		'passive usable, fail not'
	);
	is_deeply(
		[ @{ $items->[1] }{qw(wwid device size policy)} ],
		[ '1b6c9b4c-5ce1-11ee-8c99-0242ac120002', 'multipath/disk1', 1000204885504, 'Active/Passive' ],
		'uuid, provider, size, and mode'
	);
	delete( $commands{'gmultipath list'} );
	ok( !eval { $F->collect; 1 }, 'dies if gmultipath fails with the class loaded' );
}

done_testing;
