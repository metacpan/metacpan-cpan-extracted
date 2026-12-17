package System::InvAndConf::Storage::Inventory::Encryption;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                          qw(-no_match_vars);
use Cwd                                              qw(realpath);
use File::Basename                                   qw(basename);
use System::InvAndConf::Util                         qw();
use System::InvAndConf::Sysfs                        qw();
use System::InvAndConf::Sysctl                       qw();
use System::InvAndConf::Storage::Inventory::ZFSPools qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Encryption - which devices and filesystems are encrypted, and by what

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The map, built by build the first time something asks and kept for the
# rest of the process. See device_map for its shape.
our $MAP;

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Encryption;

    my $fields = System::InvAndConf::Storage::Inventory::Encryption::device_fields('sda3');
    # { encrypted => 1, encryption => 'luks2' }

    $fields = System::InvAndConf::Storage::Inventory::Encryption::filesystem_fields( '/dev/mapper/vg-root', 'ext4' );
    # { encrypted => 1, encryption => 'luks2' }, as vg-root is LVM on LUKS

    my $swap = System::InvAndConf::Storage::Inventory::Encryption->swap_encryption;    # { present => 1, encrypted => 1 }

=head1 DESCRIPTION

Works out once per process what sits on encryption, for
L<System::InvAndConf::Storage::Inventory::BlockDevices>, L<System::InvAndConf::Storage::Inventory::Partitions>,
L<System::InvAndConf::Storage::Inventory::Filesystems>, and the swap check in
L<System::InvAndConf::Host::Inventory::Host>. It is a helper, not a type.

A disk or partition is a container when it is itself a LUKS or GELI
container. A filesystem is encrypted when anything in the stack under
its source is, a dm-crypt mapper directly or through LVM or mdraid, a
GELI provider, a ZFS dataset with encryption on, or a ZFS pool whose
members are encrypted.

Sources:

- Linux :: C</sys/block/dm-*>, whose C<dm/uuid> says what each mapper
is, such as C<CRYPT-LUKS2-...> or C<LVM-...>, and C<slaves> what it sits
on, plus C<lsblk -J -o NAME,TYPE,FSTYPE,FSVER,PKNAME>, which also sees
LUKS containers that are not open. Without lsblk those are missed.

- FreeBSD :: C<geli status>, only if C<kern.geom.eli.version> says the
module is loaded, as there are no GELI providers without it.

- ZFS :: C<zfs get -H -o name,value encryption> and C<zpool status>,
only if ZFS is loaded, by C</sys/module/zfs> or C<vfs.zfs.version.spa>.

The encryption strings are C<luks1>, C<luks2>, C<luks> when the version
is not known, C<dm-crypt> for a mapper without a LUKS header, C<geli>,
and C<zfs>.

Tests build the map from fixtures with the parsers and L</linux_map> or
L</freebsd_map>, and put it in C<$MAP>, or call L</reset> and mock
L<System::InvAndConf::Util/run_command>.

=head1 METHODS

=head2 swap_encryption

Returns, as C<storage.swap> of the report, a hash ref of...

- present :: 1 if there is active swap, else 0.

- encrypted :: 1 if every active swap device is encrypted, 0 if any is
not, or undef if there is no swap or it can not be told, such as a swap
file on a filesystem that can not be placed.

Returns undef if the active swap can not be listed, leaving it skipped
in the report. Linux reads C</proc/swaps> and FreeBSD runs
C<swapctl -l>. Takes C<os> as L</build> does.

    System::InvAndConf::Storage::Inventory::Encryption->swap_encryption;
    # { present => 1, encrypted => 1 }

=cut

sub swap_encryption {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	my $swaps;
	if ( $os eq 'linux' ) {
		my $text = System::InvAndConf::Util::read_root('/proc/swaps');
		return undef if !defined($text);
		$swaps = parse_proc_swaps($text);
	} else {
		my $text = System::InvAndConf::Util::run_command( 'swapctl', '-l' );
		return undef if !defined($text);
		$swaps = parse_swapctl($text);
	}
	return { present => 0, encrypted => undef } if !@{$swaps};

	my $unknown = 0;
	foreach my $swap ( @{$swaps} ) {
		my $encrypted;
		if ( $swap->{type} eq 'file' ) {
			my $mount = _mount_holding( $swap->{device} );
			if ( defined($mount) ) {
				$encrypted = filesystem_fields( $mount->{source}, $mount->{fstype} )->{encrypted};
			}
		} else {
			$encrypted = filesystem_fields( $swap->{device}, 'swap' )->{encrypted};
		}
		return { present => 1, encrypted => 0 } if defined($encrypted) && !$encrypted;
		$unknown = 1                            if !defined($encrypted);
	} ## end foreach my $swap ( @{$swaps} )
	return { present => 1, encrypted => $unknown ? undef : 1 };
} ## end sub swap_encryption

=head1 FUNCTIONS

=head2 device_map

Returns the map, building it via L</build> if it has not been. A hash
ref of:

- known :: 1 if the sources could be read, 0 if not, in which case
nothing is known and the fields are undef.

- containers :: Hash ref of device names, such as C<sda3> or C<ada0p3>,
that are LUKS or GELI containers, to their encryption string.

- stacks :: Hash ref of device names whose stack holds encryption, such
as C<dm-0>, C<luks-1234>, C<vg-root>, or C<ada0p3.eli>, to the
encryption string.

- datasets :: Hash ref of ZFS datasets with encryption on to C<zfs>.

- datasets_known :: 0 if C<zfs get> failed, so a dataset not in
C<datasets> may still be encrypted, else 1. Missing if ZFS is not
loaded.

- pools :: Hash ref of ZFS pools with an encrypted member to that
member's encryption string.

    my $map = device_map();

=cut

sub device_map {
	return $MAP if defined($MAP);

	return build();
}

=head2 build

Builds the map from the system and keeps it in C<$MAP>. Returns it.
Takes C<os>, as C<$OSNAME>, defaulting to this system's, for tests.

    my $map = build( os => 'freebsd' );

=cut

sub build {
	my (%opts) = @_;

	my $os = $opts{os} // $OSNAME;
	my $map;
	my $zfs_loaded = 0;
	if ( $os eq 'linux' ) {
		my $lsblk = System::InvAndConf::Sysfs::lsblk( [ '-o', 'NAME,TYPE,FSTYPE,FSVER,PKNAME' ],
			[ '-o', 'NAME,TYPE,FSTYPE,PKNAME' ] );
		my @top_level = map { $lsblk->{$_} } sort( keys( %{$lsblk} ) );
		$map          = linux_map( lsblk_nodes( \@top_level ), dm_devices() );
		$map->{known} = 0 if !-d System::InvAndConf::Util::root_path('/sys/block');
		$zfs_loaded   = 1 if -d System::InvAndConf::Util::root_path('/sys/module/zfs');
	} else {
		my $geli_text;
		my $geli_loaded = defined( System::InvAndConf::Sysctl::sysctl('kern.geom.eli.version') );
		if ($geli_loaded) {
			$geli_text = System::InvAndConf::Util::run_command( 'geli', 'status' );
		}
		$map          = freebsd_map( parse_geli_status($geli_text) );
		$map->{known} = 0 if $geli_loaded && !defined($geli_text);
		$zfs_loaded   = 1 if defined( System::InvAndConf::Sysctl::sysctl('vfs.zfs.version.spa') );
	} ## end else [ if ( $os eq 'linux' ) ]

	if ($zfs_loaded) {
		add_zfs(
			$map,
			System::InvAndConf::Util::run_command( 'zfs',   'get', '-H', '-o', 'name,value', 'encryption' ),
			System::InvAndConf::Util::run_command( 'zpool', 'status' )
		);
	}

	$MAP = $map;

	return $MAP;
} ## end sub build

=head2 reset

Drops the map, so the next lookup builds it again.

=cut

sub reset {
	$MAP = undef;

	return;
}

=head2 device_encryption

Returns the encryption string of a disk or partition that is a LUKS or
GELI container, or undef if it is not one or nothing is known. Takes
the name as the block device and partition types have it, with or
without C</dev/>.

    device_encryption('sda3');      # 'luks2'
    device_encryption('ada0p3');    # 'geli'
    device_encryption('sda1');      # undef

=cut

sub device_encryption {
	my ($name) = @_;

	my $map         = device_map();
	my $device_name = _device_name($name);
	return undef if !defined($device_name);

	return $map->{containers}{$device_name};
}

=head2 device_fields

Returns a hash ref of C<encrypted> and C<encryption> for a disk or
partition, C<encrypted> being 1 if it is a container, 0 if not, or
undef if the map could not be built.

    device_fields('sda3');    # { encrypted => 1, encryption => 'luks2' }

=cut

sub device_fields {
	my ($name) = @_;

	my $encryption = device_encryption($name);
	my %fields     = ( encrypted => undef, encryption => $encryption );
	if ( defined($encryption) ) {
		$fields{encrypted} = 1;
	} elsif ( device_map()->{known} ) {
		$fields{encrypted} = 0;
	}

	return \%fields;
} ## end sub device_fields

=head2 filesystem_encryption

Returns the encryption string for what is under a filesystem's source,
or undef if nothing there is encrypted or it can not be told.

- source :: What is mounted, such as C</dev/mapper/vg-root>,
C</dev/ada0p3.eli>, C</dev/zvol/zroot/vol>, or C<zroot/usr/home>.

- fstype :: Its type. For C<zfs> the source is a dataset.

A ZFS dataset with encryption on gives C<zfs> ahead of whatever its pool
sits on. On a real system a source that is a symlink, such as
C</dev/vg/root>, is followed.

    filesystem_encryption( '/dev/mapper/vg-root', 'ext4' );    # 'luks2'
    filesystem_encryption( 'zroot/usr/home',      'zfs' );     # 'zfs', or 'geli' for a pool on GELI

=cut

sub filesystem_encryption {
	my ( $source, $fstype ) = @_;

	my $map = device_map();
	return undef if !defined($source);
	if ( ( $fstype // '' ) eq 'zfs' ) {
		return _dataset_encryption( $map, $source );
	}

	my $device_name = _source_device_name($source);
	return undef if !defined($device_name);
	if ( $device_name =~ m{\Azvol/(.+)\z} ) {
		return _dataset_encryption( $map, $1 );
	}

	return $map->{stacks}{$device_name} // $map->{containers}{$device_name};
} ## end sub filesystem_encryption

=head2 filesystem_fields

Returns a hash ref of C<encrypted> and C<encryption> for a filesystem,
as L</device_fields> does for a device. C<encrypted> is undef for a
source that is not a device or dataset, such as an NFS export or a
pseudo filesystem, for a ZFS zvol on Linux, as C</dev/zd0> does not say
which dataset it is, for a dataset or zvol when C<zfs get> failed,
and when the map could not be built.

    filesystem_fields( 'nas:/export', 'nfs' );    # { encrypted => undef, encryption => undef }

=cut

sub filesystem_fields {
	my ( $source, $fstype ) = @_;

	my $encryption = filesystem_encryption( $source, $fstype );
	my %fields     = ( encrypted => undef, encryption => $encryption );
	if ( defined($encryption) ) {
		$fields{encrypted} = 1;
		return \%fields;
	}
	return \%fields if !device_map()->{known};

	my $device_name = _source_device_name($source);
	my $is_zfs      = ( $fstype // '' ) eq 'zfs' || ( $device_name // '' ) =~ m{\Azvol/};
	# a dataset not listed may be encrypted if the listing failed
	return \%fields if $is_zfs && !( device_map()->{datasets_known} // 1 );
	if ( ( $fstype // '' ) eq 'zfs' ) {
		$fields{encrypted} = 0;
		return \%fields;
	}
	return \%fields if !defined($device_name);
	return \%fields if $device_name =~ /\Azd[0-9]/;
	$fields{encrypted} = 0;

	return \%fields;
} ## end sub filesystem_fields

=head2 lsblk_nodes

Flattens lsblk's tree, the C<blockdevices> array of C<lsblk -J> or the
values L<System::InvAndConf::Sysfs/lsblk> returns, into an array ref of
hash refs of C<name>, C<type>, C<fstype>, C<fsver>, and C<pkname>, each
parent before its children. A device under two parents is in it twice.

    my $nodes = lsblk_nodes( JSON->new->decode($json)->{blockdevices} );
    # [ { name => 'sda', type => 'disk', fstype => undef, fsver => undef, pkname => undef },
    #   { name => 'sda3', type => 'part', fstype => 'crypto_LUKS', fsver => '2', pkname => 'sda' }, ... ]

=cut

sub lsblk_nodes {
	my ($devices) = @_;

	my @nodes;
	my @todo = @{ $devices // [] };
	while ( defined( my $device = shift(@todo) ) ) {
		next if ref($device) ne 'HASH';
		next if !defined( $device->{name} );
		push(
			@nodes,
			{
				name   => $device->{name},
				type   => $device->{type},
				fstype => $device->{fstype},
				fsver  => $device->{fsver},
				pkname => $device->{pkname},
			}
		);
		# Children go to the front, so a parent's whole subtree comes
		# before the next sibling.
		if ( ref( $device->{children} ) eq 'ARRAY' ) {
			unshift( @todo, @{ $device->{children} } );
		}
	} ## end while ( defined( my $device = shift(@todo) ) )

	return \@nodes;
} ## end sub lsblk_nodes

=head2 dm_devices

Reads C</sys/block/dm-*> and returns an array ref of hash refs of
C<name>, such as C<dm-0>, C<alias>, its C<dm/name> such as
C<luks-1234>, C<uuid>, its C<dm/uuid>, and C<slaves>, an array ref of
what it sits on. Empty if there are none.

    my $devices = dm_devices();
    # [ { name => 'dm-0', alias => 'luks-1234', uuid => 'CRYPT-LUKS2-abcd-luks-1234', slaves => ['sda3'] } ]

=cut

sub dm_devices {
	my @devices;
	foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/block/dm-*') ) ) ) {
		my @slaves = sort( map { basename($_) } glob( $dir . '/slaves/*' ) );
		push(
			@devices,
			{
				name   => basename($dir),
				alias  => System::InvAndConf::Util::read_text( $dir . '/dm/name' ),
				uuid   => System::InvAndConf::Util::read_text( $dir . '/dm/uuid' ),
				slaves => \@slaves,
			}
		);
	} ## end foreach my $dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@devices;
} ## end sub dm_devices

=head2 linux_map

Builds the map, without ZFS, from L</lsblk_nodes> and L</dm_devices>.
Either may be empty. C<known> is 1.

A mapper whose uuid starts with C<CRYPT-> is a crypt layer, LUKS1,
LUKS2, or plain, over its slave, and anything stacked on it, directly or
through other mappers, partitions, or md, is in C<stacks>. A node whose
fstype is C<crypto_LUKS> is a container even if not open.

    my $map = linux_map( $nodes, $dm_devices );

=cut

sub linux_map {
	my ( $nodes, $dm_devices ) = @_;

	my %containers;
	my %stacks;
	my %crypt_of_slave;
	foreach my $device ( @{ $dm_devices // [] } ) {
		my $encryption = _dm_crypt_encryption( $device->{uuid} );
		next if !defined($encryption);
		$stacks{ $device->{name} } = $encryption;
		if ( defined( $device->{alias} ) ) {
			$stacks{ $device->{alias} } = $encryption;
		}
		foreach my $slave ( @{ $device->{slaves} } ) {
			$containers{$slave} = $encryption;
		}
	} ## end foreach my $device ( @{ $dm_devices // [] } )

	# The other mappers take on what their slaves have, going around until
	# nothing new is found, as a mapper may sit on another.
	my %alias_of;
	foreach my $device ( @{ $dm_devices // [] } ) {
		$alias_of{ $device->{name} } = $device->{alias};
	}
	my $found_more = 1;
	while ($found_more) {
		$found_more = 0;
		foreach my $device ( @{ $dm_devices // [] } ) {
			next if defined( $stacks{ $device->{name} } );
			foreach my $slave ( @{ $device->{slaves} } ) {
				my $slave_encryption = $stacks{$slave};
				next if !defined($slave_encryption);
				$stacks{ $device->{name} } = $slave_encryption;
				if ( defined( $device->{alias} ) ) {
					$stacks{ $device->{alias} } = $slave_encryption;
				}
				$found_more = 1;
				last;
			} ## end foreach my $slave ( @{ $device->{slaves} } )
		} ## end foreach my $device ( @{ $dm_devices // [] } )
	} ## end while ($found_more)

	foreach my $node ( @{ $nodes // [] } ) {
		my $name   = $node->{name};
		my $pkname = $node->{pkname};
		if ( ( $node->{fstype} // '' ) eq 'crypto_LUKS' ) {
			my $from_header = _luks_from_fsver( $node->{fsver} );
			# A version from the mapper's uuid is kept over a plain luks.
			if ( !defined( $containers{$name} ) || $containers{$name} eq 'luks' ) {
				$containers{$name} = $from_header;
			}
		}
		if ( ( $node->{type} // '' ) eq 'crypt' ) {
			my $encryption = $stacks{$name};
			if ( !defined($encryption) && defined($pkname) ) {
				$encryption = $containers{$pkname};
			}
			$encryption //= 'dm-crypt';
			$stacks{$name} //= $encryption;
			if ( defined($pkname) ) {
				$containers{$pkname} //= $encryption;
			}
			next;
		} ## end if ( ( $node->{type} // '' ) eq 'crypt' )
		if ( defined($pkname) && defined( $stacks{$pkname} ) ) {
			$stacks{$name} //= $stacks{$pkname};
		}
	} ## end foreach my $node ( @{ $nodes // [] } )

	return {
		known      => 1,
		containers => \%containers,
		stacks     => \%stacks,
		datasets   => {},
		pools      => {},
	};
} ## end sub linux_map

=head2 parse_geli_status

Parses C<geli status> output into an array ref of hash refs of
C<provider>, such as C<ada0p3.eli>, and C<component>, what it is
attached to. Returns an empty array ref for undef.

    parse_geli_status("      Name  Status  Components\nada0p3.eli  ACTIVE  ada0p3\n");
    # [ { provider => 'ada0p3.eli', component => 'ada0p3' } ]

=cut

sub parse_geli_status {
	my ($text) = @_;

	my @providers;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*(\S+\.eli)\s+\S+\s+(\S+)/;
		push( @providers, { provider => $1, component => $2 } );
	}

	return \@providers;
} ## end sub parse_geli_status

=head2 freebsd_map

Builds the map, without ZFS, from L</parse_geli_status>. Each component
is a container and each provider an encrypted stack, both C<geli>.
C<known> is 1.

    my $map = freebsd_map($providers);

=cut

sub freebsd_map {
	my ($providers) = @_;

	my %containers;
	my %stacks;
	foreach my $provider ( @{ $providers // [] } ) {
		$containers{ $provider->{component} } = 'geli';
		$stacks{ $provider->{provider} }      = 'geli';
	}

	return {
		known      => 1,
		containers => \%containers,
		stacks     => \%stacks,
		datasets   => {},
		pools      => {},
	};
} ## end sub freebsd_map

=head2 parse_zfs_encryption

Parses C<zfs get -H -o name,value encryption> output into a hash ref of
the datasets whose encryption is on to C<zfs>. Returns an empty hash ref
for undef, as from a ZFS too old to have the property.

    parse_zfs_encryption("zroot\toff\nzroot/home\taes-256-gcm\n");    # { 'zroot/home' => 'zfs' }

=cut

sub parse_zfs_encryption {
	my ($text) = @_;

	my %datasets;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields  = split( /\t/, $line );
		my $dataset = $fields[0];
		my $value   = $fields[1];
		next if !defined($value);
		next if $value eq 'off';
		next if $value eq '-';
		$datasets{$dataset} = 'zfs';
	}

	return \%datasets;
} ## end sub parse_zfs_encryption

=head2 add_zfs

Adds C<datasets> and C<pools> to a map from the output of C<zfs get -H
-o name,value encryption> and C<zpool status>, either undef if it
failed. A pool with a member in C<stacks>, such as C<ada0p3.eli> or
C<luks-1234>, gets that member's encryption string. C<datasets_known> is set
to 0 if the zfs get output is undef, else 1.

    add_zfs( $map, $zfs_get_output, $zpool_status_output );

=cut

sub add_zfs {
	my ( $map, $encryption_text, $status_text ) = @_;

	$map->{datasets}       = parse_zfs_encryption($encryption_text);
	$map->{datasets_known} = defined($encryption_text) ? 1 : 0;
	foreach my $pool ( @{ System::InvAndConf::Storage::Inventory::ZFSPools::parse_status($status_text) } ) {
		foreach my $member ( @{ $pool->{members} } ) {
			my $member_name = _device_name($member);
			next if !defined($member_name);
			my $encryption = $map->{stacks}{$member_name};
			next if !defined($encryption);
			$map->{pools}{ $pool->{name} } = $encryption;
			last;
		}
	} ## end foreach my $pool ( @{ System::InvAndConf::Storage::Inventory::ZFSPools::parse_status...})

	return;
} ## end sub add_zfs

=head2 parse_proc_swaps

Parses C</proc/swaps> into an array ref of hash refs of C<device>, the
path, and C<type>, C<partition> or C<file>.

    parse_proc_swaps("Filename\tType\tSize\tUsed\tPriority\n/dev/sda3 partition 1000444 0 -2\n");
    # [ { device => '/dev/sda3', type => 'partition' } ]

=cut

sub parse_proc_swaps {
	my ($text) = @_;

	my @swaps;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A(\/\S*)\s+(partition|file)\s/;
		push( @swaps, { device => $1, type => $2 } );
	}

	return \@swaps;
} ## end sub parse_proc_swaps

=head2 parse_swapctl

Parses C<swapctl -l> output into an array ref of hash refs of C<device>
and C<type>, the latter always C<partition>, as FreeBSD swaps on a
device, a file being behind a md device.

    parse_swapctl("Device:       1024-blocks     Used:\n/dev/ada0p2.eli    4194304         0\n");
    # [ { device => '/dev/ada0p2.eli', type => 'partition' } ]

=cut

sub parse_swapctl {
	my ($text) = @_;

	my @swaps;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A(\/\S+)\s+[0-9]+\s+[0-9]+/;
		push( @swaps, { device => $1, type => 'partition' } );
	}

	return \@swaps;
} ## end sub parse_swapctl

# _device_name
#
# Turns a device as a collector names it, or a /dev path, into the name
# the map is keyed by.
#
# Args...
#   - source :: Such as 'sda3', 'mirror/gm0', '/dev/sda3',
#     '/dev/mapper/vg-root', '/dev/vg/root', or '/dev/ada0p3.eli'.
#
# Returns the name without /dev/ and without mapper/, such as 'sda3',
# 'vg-root', or 'ada0p3.eli'. On a real system, $ROOT empty, a path under
# /dev that is a symlink is followed first, so '/dev/vg/root' gives
# 'dm-1'. Returns undef for undef, '', or a path outside /dev.
#
# Example...
#   _device_name('/dev/mapper/vg-root');    # 'vg-root'
#   _device_name('/swapfile');              # undef
sub _device_name {
	my ($source) = @_;

	return undef if !defined($source);
	my $name = $source;
	if ( $name =~ m{\A/} ) {
		return undef if $name !~ m{\A/dev/};
		if ( $System::InvAndConf::Util::ROOT eq '' && -l $name ) {
			my $real = realpath($name);
			if ( defined($real) && $real =~ m{\A/dev/} ) {
				$name = $real;
			}
		}
		$name =~ s{\A/dev/}{};
	} ## end if ( $name =~ m{\A/} )
	$name =~ s{\Amapper/}{};
	return undef if $name eq '';

	return $name;
} ## end sub _device_name

# _source_device_name
#
# Turns a mount source into the name the map is keyed by, for sources
# that are devices, which are always /dev paths in a mount table.
#
# Args...
#   - source :: What is mounted, such as '/dev/sda3', '/dev/mapper/vg-root',
#     'nas:/export', '//server/share', or 'tmpfs'.
#
# Returns what _device_name gives for a /dev path, or undef for anything
# else, such as a remote or pseudo filesystem's source.
#
# Example...
#   _source_device_name('/dev/mapper/vg-root');    # 'vg-root'
#   _source_device_name('nas:/export');            # undef
#   _source_device_name('tmpfs');                  # undef
sub _source_device_name {
	my ($source) = @_;

	return undef if !defined($source);
	return undef if $source !~ m{\A/dev/};

	return _device_name($source);
}

# _dm_crypt_encryption
#
# Reads the encryption string off a device mapper uuid.
#
# Args...
#   - uuid :: The dm/uuid, such as 'CRYPT-LUKS2-0123abcd-luks-0123' or
#     'LVM-abcd...', or undef.
#
# Returns 'luks1', 'luks2', 'luks' for CRYPT-LUKS, 'dm-crypt' for
# CRYPT-PLAIN and the other crypt kinds such as TCRYPT and BITLK, or
# undef if it is not a crypt mapper.
#
# Example...
#   _dm_crypt_encryption('CRYPT-LUKS2-0123abcd-luks-0123');    # 'luks2'
#   _dm_crypt_encryption('LVM-abcd');                          # undef
sub _dm_crypt_encryption {
	my ($uuid) = @_;

	return undef if !defined($uuid);
	return undef if $uuid !~ /\ACRYPT-([A-Z0-9]+)-/;
	my $kind = $1;
	return 'luks1' if $kind eq 'LUKS1';
	return 'luks2' if $kind eq 'LUKS2';
	return 'luks'  if $kind eq 'LUKS';

	return 'dm-crypt';
} ## end sub _dm_crypt_encryption

# _luks_from_fsver
#
# Turns lsblk's FSVER of a crypto_LUKS node into the encryption string.
#
# Args...
#   - fsver :: Such as '1' or '2', or undef on a lsblk without FSVER.
#
# Returns 'luks1', 'luks2', or 'luks' when the version is not known.
#
# Example...
#   _luks_from_fsver('2');      # 'luks2'
#   _luks_from_fsver(undef);    # 'luks'
sub _luks_from_fsver {
	my ($fsver) = @_;

	return 'luks'      if !defined($fsver);
	return 'luks' . $1 if $fsver =~ /\A([12])\b/;

	return 'luks';
}

# _dataset_encryption
#
# Looks up a ZFS dataset, its own encryption first and then its pool's.
#
# Args...
#   - map :: The map, as from device_map.
#   - dataset :: Such as 'zroot/usr/home'.
#
# Returns 'zfs', the pool's encryption string such as 'geli', or undef.
#
# Example...
#   _dataset_encryption( $map, 'zroot/usr/home' );    # 'zfs'
sub _dataset_encryption {
	my ( $map, $dataset ) = @_;

	return $map->{datasets}{$dataset} if defined( $map->{datasets}{$dataset} );
	my $pool = ( split( /\//, $dataset ) )[0];
	return undef if !defined($pool);

	return $map->{pools}{$pool};
}

# _mount_holding
#
# Finds the mount a path is under, for a swap file, from
# /proc/self/mounts, by the longest mountpoint that is a prefix of it.
#
# Args...
#   - path :: The file, such as '/swapfile'.
#
# Returns a hash ref of source, mountpoint, and fstype, or undef if the
# mounts can not be read or none holds it.
#
# Example...
#   _mount_holding('/swapfile');    # { source => '/dev/mapper/vg-root', mountpoint => '/', fstype => 'ext4' }
sub _mount_holding {
	my ($path) = @_;

	my $text = System::InvAndConf::Util::read_root('/proc/self/mounts');
	return undef if !defined($text);

	my $best;
	foreach my $line ( split( /\n/, $text ) ) {
		my @fields = split( /\s+/, $line );
		next if !defined( $fields[2] );
		foreach my $field (@fields) {
			$field =~ s/\\([0-7]{3})/chr(oct($1))/ge;
		}
		my $mountpoint = $fields[1];
		my $prefix     = $mountpoint;
		$prefix .= '/' if $prefix !~ m{/\z};
		next           if index( $path, $prefix ) != 0 && $path ne $mountpoint;
		if ( !defined($best) || length($mountpoint) > length( $best->{mountpoint} ) ) {
			$best = { source => $fields[0], mountpoint => $mountpoint, fstype => $fields[2] };
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return $best;
} ## end sub _mount_holding

1;
