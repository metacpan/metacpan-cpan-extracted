package System::InvAndConf::Storage::Inventory::RAID::Arcconf;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::Arcconf - Adaptec and Microchip SmartRAID controllers, via arcconf

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where arcconf may be, in order.
our @COMMANDS = qw(arcconf /usr/Arcconf/arcconf /usr/StorMan/arcconf);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::Arcconf;

    my $found = System::InvAndConf::Storage::Inventory::RAID::Arcconf->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads an Adaptec or Microchip SmartRAID controller via
C<arcconf GETCONFIG N AL>, see L<System::InvAndConf::Storage::Inventory::RAID/Tools>. arcconf
numbers controllers from 1, and C<GETCONFIG 1 AL> says how many there
are, so every one is read once and the one wanted picked by its PCI
address, or if none have one and there is only one, it is taken as the
one.

A disk is in a volume if its serial, or failing that its location, is
in one of the volume's segment lines. HPE cards on C<smartpqi> are not
seen by arcconf, so are left to other tools.

A volume's OS disk is found from the first of these that works...

- Its WWN, its C<Unique Identifier> if that is 16 or more hex digits,
as on SmartRAID cards, see
L<System::InvAndConf::Storage::Inventory::RAID/fill_wwn_disks>.

- Its C<Disk Name>.

- On C<aacraid> and C<aac>, its number, as they show logical devices on
their first bus at their number, SCSI channel 0 on Linux or the first
CAM bus on FreeBSD, see
L<System::InvAndConf::Storage::Inventory::RAID/freebsd_cam_disk>.

- On C<smartpqi> on Linux, its number, as it shows them as LUNs of
target 0 on channel 1.

The C<Write-cache setting> is kept as C<raw.configured_cache_policy>.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if arcconf is not
installed or does not see the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my $controllers = $opts{cache}{Arcconf} //= read_all($command);
	my $number
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $controllers, $opts{controller}{pci_address} );
	return undef if !defined($number);

	my $found = $controllers->{$number};
	$found->{controller}{tool} = basename($command);
	my $driver = $opts{controller}{driver} // '';
	my $os     = $opts{os}                 // '';
	foreach my $volume ( @{ $found->{volumes} } ) {
		next if defined( $volume->{device} );
		if ( $driver =~ /\Aaac(?:raid)?\z/ ) {
			$volume->{device}
				= $os eq 'linux'
				? System::InvAndConf::Storage::Inventory::RAID::linux_scsi_disk( $opts{controller}, 0,
					$volume->{volume} )
				: System::InvAndConf::Storage::Inventory::RAID::freebsd_cam_disk( $opts{controller}, $opts{cache}, 0,
					$volume->{volume} );
		} elsif ( $driver eq 'smartpqi' && $os eq 'linux' ) {
			$volume->{device} = System::InvAndConf::Storage::Inventory::RAID::linux_scsi_disk( $opts{controller}, 1, 0,
				$volume->{volume} );
		}
	} ## end foreach my $volume ( @{ $found->{volumes} } )

	return $found;
} ## end sub query

=head2 read_all

Runs C<arcconf GETCONFIG N AL> for every controller and returns a hash
ref of controller numbers to L</parse_controller> of each. Dies if any
gives nothing.

    my $controllers = read_all('/usr/sbin/arcconf');

=cut

sub read_all {
	my ($command) = @_;

	my $first = System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(GETCONFIG 1 AL) );
	my ($count) = $first =~ /Controllers found\s*:\s*([0-9]+)/i;
	my %controllers;
	return \%controllers if !$count;
	$controllers{1} = parse_controller($first);
	foreach my $number ( 2 .. $count ) {
		$controllers{$number}
			= parse_controller(
				System::InvAndConf::Storage::Inventory::RAID::command_output( $command, 'GETCONFIG', $number, 'AL' ) );
	}

	return \%controllers;
} ## end sub read_all

=head2 parse_controller

Parses one controller's C<GETCONFIG N AL>, its controller, logical
device, and physical device sections. Returns a hash ref of
C<pci_address>, C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>.

The controller's fields are C<Controller Model>,
C<Controller Serial Number>, C<Firmware>, C<Controller Status>,
C<Installed memory>, and C<PCI Address>, and the battery status is
C<Overall Backup Unit Status>, or the first C<Status> after a battery,
ZMM, or backup unit heading.

    my $found = parse_controller($text);

=cut

sub parse_controller {
	my ($text) = @_;

	$text //= '';
	my $logical_at  = $text =~ /^.*Logical device information/im  ? $LAST_MATCH_START[0] : length($text);
	my $physical_at = $text =~ /^.*Physical Device information/im ? $LAST_MATCH_START[0] : length($text);
	$logical_at = $physical_at if $logical_at > $physical_at;
	my $controller_text = substr( $text, 0,           $logical_at );
	my $logical_text    = substr( $text, $logical_at, $physical_at - $logical_at );
	my $physical_text   = substr( $text, $physical_at );

	my $fields         = _fields($controller_text);
	my $battery_status = $fields->{'Overall Backup Unit Status'};
	if ( !defined($battery_status) ) {
		my $in_battery = 0;
		foreach my $line ( split( /\n/, $controller_text ) ) {
			$in_battery = 1 if $line =~ /\A\s*Controller\s+(?:Battery|ZMM|Cache Backup Unit|Supercap)\b/i;
			next            if !$in_battery;
			my $field = _field($line) // next;
			next if $field->[0] ne 'Status';
			$battery_status = $field->[1];
			last;
		}
	} ## end if ( !defined($battery_status) )
	my ($pci_label) = grep { /\APCI Address/i } sort( keys( %{$fields} ) );
	my %raw;
	$raw{bios_version} = $fields->{BIOS}              if defined( $fields->{BIOS} );
	$raw{mode}         = $fields->{'Controller Mode'} if defined( $fields->{'Controller Mode'} );

	my $disks = parse_physical($physical_text);
	my ( $volumes, $members ) = parse_logical($logical_text);
	foreach my $disk ( @{$disks} ) {
		my %in;
		foreach my $key ( grep { defined($_) } ( $disk->{serial}, $disk->{raw}{location} ) ) {
			$in{$_} = 1 foreach @{ $members->{$key} // [] };
		}
		$disk->{volumes} = join( ',', sort { $a <=> $b } keys(%in) );
	}

	return {
		pci_address => (
			defined($pci_label)
			? System::InvAndConf::Util::parse_pci_address( $fields->{$pci_label} )
			: undef
		),
		controller => {
			model          => $fields->{'Controller Model'},
			serial         => $fields->{'Controller Serial Number'},
			firmware       => $fields->{Firmware},
			status         => $fields->{'Controller Status'},
			cache_size     => System::InvAndConf::Util::size_bytes( $fields->{'Installed memory'} ),
			battery_status => $battery_status,
			raw            => \%raw,
		},
		volumes => $volumes,
		disks   => $disks,
	};
} ## end sub parse_controller

=head2 parse_logical

Parses the logical device section, a block per C<Logical Device number N>
of C<Logical Device name>, C<RAID level>, C<Status of Logical Device>,
C<Size>, C<Write-cache status>, or C<Write-cache mode>, and
C<Disk Name>, and its C<Segment> lines, such as
C<Group 0, Segment 1 : Present (Controller:1,Enclosure:0,Slot:1) S0N1ABCE>.
Returns an array ref of volumes and a hash ref of the serials and
locations, such as C<0:1>, in the segment lines to array refs of the
volume numbers.

    my ( $volumes, $members ) = parse_logical($text);

=cut

sub parse_logical {
	my ($text) = @_;

	my @volumes;
	my %members;
	foreach my $part ( split( /^(?=\s*Logical Device number\s+[0-9]+)/mi, $text // '' ) ) {
		next if $part !~ /\A\s*Logical Device number\s+([0-9]+)/i;
		my $number   = $1 + 0;
		my $fields   = _fields($part);
		my $status   = $fields->{'Status of Logical Device'};
		my $cache    = $fields->{'Write-cache status'} // $fields->{'Write-cache mode'} // '';
		my ($device) = ( $fields->{'Disk Name'} // '' ) =~ m{\A/dev/(\S+)};
		push(
			@volumes,
			{
				volume       => $number,
				device       => $device,
				name         => $fields->{'Logical Device name'},
				level        => System::InvAndConf::Storage::Inventory::RAID::raid_level( $fields->{'RAID level'} ),
				size         => System::InvAndConf::Util::size_bytes( $fields->{Size} ),
				state        => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
				status       => $status,
				cache_policy => (
					  $cache =~ /\A\s*on\b|write-back/i     ? 'write_back'
					: $cache =~ /\A\s*off\b|write-through/i ? 'write_through'
					:                                         undef
				),
				raw => {
					wwn => (
						( $fields->{'Unique Identifier'} // '' ) =~ /\A\s*((?:0x)?[0-9A-Fa-f]{16,})\s*\z/ ? "$1"
						: undef
					),
					configured_cache_policy => (
						  ( $fields->{'Write-cache setting'} // '' ) =~ /write-back|\A\s*enabled/i ? 'write_back'
						: ( $fields->{'Write-cache setting'} // '' ) =~ /write-through|\A\s*disabled/i
						? 'write_through'
						: undef
					),
				},
			}
		);
		foreach my $line ( split( /\n/, $part ) ) {
			next if $line !~ /Segment\s+[0-9]+\s*:\s*\S+\s*\((.*?)\)\s*(\S*)\s*\z/i;
			my ( $detail, $serial ) = ( $1, $2 );
			push( @{ $members{$serial} }, $number ) if $serial ne '';
			my $location = _location($detail);
			push( @{ $members{$location} }, $number ) if defined($location);
		}
	} ## end foreach my $part ( split( /^(?=\s*Logical Device number\s+[0-9]+)/mi...))

	return ( \@volumes, \%members );
} ## end sub parse_logical

=head2 parse_physical

Parses the physical device section, a block per C<Device #N>, leaving
out those that are not drives, such as enclosures. Each has C<State>,
C<Vendor>, C<Model>, C<Firmware>, C<Serial number>,
C<World-wide name>, C<Total Size>, C<SSD>, C<Transfer Speed>, whose
first word is the interface, C<S.M.A.R.T.>, and C<Reported Location>,
such as C<Enclosure 0, Slot 3>, giving the slot C<0:3>, or a bare
C<Slot 3>, giving C<3>, or else C<Reported Channel,Device(T:L)>, such as
C<0,3(3:0)>, giving C<0,3>.
A disk the controller counts as fine with a SMART warning is
C<predictive_failure>. Returns an array ref of disks without C<volumes>,
with C<raw> of C<enclosure>, C<slot>, and C<location>.

    my $disks = parse_physical($text);

=cut

sub parse_physical {
	my ($text) = @_;

	my @disks;
	foreach my $part ( split( /^(?=\s*Device\s*#\s*[0-9]+)/m, $text // '' ) ) {
		next if $part !~ /\A\s*Device\s*#\s*[0-9]+/;
		next if $part !~ /Device is an?\s+(?:Hard|Solid|SSD|.*drive)/i;
		my $fields = _fields($part);
		my $status = $fields->{State} // next;

		my $location = _location( $fields->{'Reported Location'} // '' );
		my ( $enclosure, $bay ) = defined($location) && $location =~ /\A([0-9]+):([0-9]+)\z/ ? ( $1, $2 ) : ();
		if ( !defined($location) ) {
			$bay      = $1 if ( $fields->{'Reported Location'} // '' ) =~ /Slot\s+([0-9]+)/i;
			$location = $bay;
		}
		my $slot = $location;
		if ( !defined($slot) && ( $fields->{'Reported Channel,Device(T:L)'} // '' ) =~ /\A([0-9]+,[0-9]+)/ ) {
			$slot = $1;
		}
		my $state = System::InvAndConf::Storage::Inventory::RAID::disk_state($status);
		$state = 'predictive_failure' if $state eq 'ok' && ( $fields->{'S.M.A.R.T.'} // '' ) =~ /\Ayes/i;
		my $interface
			= ( $fields->{'Transfer Speed'} // $fields->{'Programmed Max Speed'} // '' ) =~ /\A\s*(SAS|SATA|NVMe)\b/i
			? lc($1)
			: undef;
		my $ssd = $fields->{SSD} // '';

		push(
			@disks,
			{
				slot      => $slot,
				vendor    => $fields->{Vendor},
				model     => $fields->{Model},
				serial    => $fields->{'Serial number'},
				firmware  => $fields->{Firmware},
				size      => System::InvAndConf::Util::size_bytes( $fields->{'Total Size'} ),
				media     => ( $ssd =~ /\Ayes/i ? 'ssd' : $ssd =~ /\Ano/i ? 'hdd' : undef ),
				interface => $interface,
				wwn       => System::InvAndConf::Storage::Inventory::RAID::wwn( $fields->{'World-wide name'} ),
				state     => $state,
				status    => $status,
				raw       => {
					enclosure => ( defined($enclosure) ? $enclosure + 0 : undef ),
					slot      => ( defined($bay)       ? $bay + 0       : undef ),
					location  => $location,
				},
			}
		);
	} ## end foreach my $part ( split( /^(?=\s*Device\s*#\s*[0-9]+)/m...))

	return \@disks;
} ## end sub parse_physical

# _location
#
# Pulls an enclosure and slot out of arcconf's wording of where a disk
# is.
#
# Args...
#   - text :: Such as 'Enclosure 0, Slot 3' or
#     'Controller:1,Enclosure:0,Slot:3'.
#
# Returns 'ENCLOSURE:SLOT', such as '0:3', or undef if both are not
# there.
#
# Example...
#   _location('Enclosure 0, Slot 3');    # '0:3'
sub _location {
	my ($text) = @_;

	return undef if !defined($text) || $text !~ /Enclosure\s*:?\s*([0-9]+)\s*,\s*Slot\s*:?\s*([0-9]+)/i;

	return ( $1 + 0 ) . ':' . ( $2 + 0 );
}

# _field
#
# Splits an arcconf 'Label : value' line. The label is followed by spaces
# then the colon, so labels such as 'Reported Channel,Device(T:L)' keep
# their own colons. A line with no space before its colon, such as
# 'Controllers found: 1', is split at its first colon.
#
# Args...
#   - line :: The line.
#
# Returns an array ref of the label and value, or undef if it is not one.
#
# Example...
#   _field('   Reported Channel,Device(T:L)       : 0,3(3:0)');    # [ 'Reported Channel,Device(T:L)', '0,3(3:0)' ]
sub _field {
	my ($line) = @_;

	return [ $1, $2 ] if $line =~ /\A\s*(\S.*?)\s+:\s*(.*?)\s*\z/;
	return [ $1, $2 ] if $line =~ /\A\s*([^:]*[^:\s])\s*:\s*(.*?)\s*\z/;

	return undef;
}

# _fields
#
# Reads the 'Label : value' lines of arcconf output, see _field.
#
# Args...
#   - text :: The text, may be undef.
#
# Returns a hash ref of labels to values, the first of a label kept.
#
# Example...
#   _fields("   Controller Status : Optimal\n");    # { 'Controller Status' => 'Optimal' }
sub _fields {
	my ($text) = @_;

	my %fields;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my $field = _field($line) // next;
		$fields{ $field->[0] } //= $field->[1];
	}

	return \%fields;
} ## end sub _fields

1;
