package System::InvAndConf::Storage::Inventory::RAID::SASIRCU;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();
use System::InvAndConf::Storage::Inventory::CAM  qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::SASIRCU - IR mode volumes on LSI and Broadcom SAS HBAs, via sas3ircu or sas2ircu

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The tools, SAS3 cards being seen only by sas3ircu, SAS2 only by
# sas2ircu.
our @COMMANDS = qw(sas3ircu sas2ircu);

# The codes sas2ircu and sas3ircu put after volume states to the states.
our %VOLUME_STATES = (
	OKY => 'optimal',
	DGD => 'degraded',
	FLD => 'failed',
	MIS => 'failed',
	INA => 'failed',
);

# The codes they put after disk states to the states.
our %DISK_STATES = (
	OPT  => 'ok',
	ONL  => 'ok',
	HSP  => 'spare',
	RBLD => 'rebuilding',
	OSY  => 'rebuilding',
	DGD  => 'rebuilding',
	FLD  => 'failed',
	MIS  => 'failed',
	RDY  => 'unconfigured',
	AVL  => 'unconfigured',
	SBY  => 'unconfigured',
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::SASIRCU;

    my $found = System::InvAndConf::Storage::Inventory::RAID::SASIRCU->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads the volumes that IR firmware on an LSI or Broadcom SAS HBA builds,
C<mpt3sas> and C<mpt2sas> on Linux, C<mps> and C<mpr> on FreeBSD, via
C<sas3ircu> or C<sas2ircu>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. FreeBSD's own
mpsutil and mprutil do not show volumes.

Nearly every such HBA runs IT firmware, with no volumes, and the tools
are seldom installed, so before either is needed the OS is checked for
a volume on the controller. On Linux IR volumes are on SCSI channel 1
under the controller's host. On FreeBSD they are CAM disks on the
controller's buses whose inquiry says C<Logical Volume>. With none, the
controller has no RAID and is left out, whether or not the tools are
installed.

With some, C<LIST> of each tool installed gives its adapters and their
PCI addresses, and C<N DISPLAY> each adapter's volumes and disks. Only
disks in a volume, and hot spares, are listed, as the rest are passed
to the OS as they are, so are block devices already. Volumes are
numbered from 0, from the tool's C<IR volume N>, and their OS disk
matched by C<Volume wwid>, see
L<System::InvAndConf::Storage::Inventory::RAID/fill_wwn_disks>, or else to the OS's volume
disks in order, only if there are as many of each. There is no cache or battery.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns C<none> if the OS shows
no volume on the controller, undef if it can not tell, neither tool is
installed, or neither sees the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $os           = $opts{os} // '';
	my $volume_disks = volume_disks( $opts{controller}, $os, $opts{cache} );
	return undef         if !defined($volume_disks);
	return { none => 1 } if !@{$volume_disks};

	my $adapters = $opts{cache}{SASIRCU} //= read_all();
	return undef if !defined($adapters);
	my $number
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $adapters, $opts{controller}{pci_address} );
	return undef if !defined($number);

	my $found   = $adapters->{$number};
	my @volumes = sort { $a->{raw}{volume_id} <=> $b->{raw}{volume_id} } @{ $found->{volumes} };
	if ( @volumes == @{$volume_disks} ) {
		$volumes[$_]{device} = $volume_disks->[$_] foreach 0 .. $#volumes;
	}

	return $found;
} ## end sub query

=head2 volume_disks

Returns an array ref of the OS's disks for IR volumes on a controller, in
target order, empty if there are none, or undef if it can not tell,
such as C<camcontrol> failing on FreeBSD.

- controller :: The storage controller item, with C<raw.hosts> on
Linux, or C<raw.buses> on FreeBSD.

- os :: C<linux> or C<freebsd>.

- cache :: The collect's cache, C<camcontrol devlist> being kept in it,
as C<CAM_devlist>.

    volume_disks( $controller, 'linux', {} );    # [ 'sdb' ]

=cut

sub volume_disks {
	my ( $controller, $os, $cache ) = @_;

	if ( $os eq 'freebsd' ) {
		my $devlist = $cache->{CAM_devlist} //= System::InvAndConf::Storage::Inventory::CAM::devlist();
		return undef if !defined($devlist);
		my %buses = map { $_ => 1 } @{ ( $controller->{raw} // {} )->{buses} // [] };
		my @disks;
		foreach my $bus ( @{$devlist} ) {
			next if !$buses{ $bus->{bus} };
			push( @disks,
				grep { ( $bus->{inquiries}{$_} // '' ) =~ /Logical\s+Volume/i && /\Ada[0-9]+\z/ }
					@{ $bus->{devices} } );
		}
		return \@disks;
	} ## end if ( $os eq 'freebsd' )

	my @hosts = @{ ( $controller->{raw} // {} )->{hosts} // [] };
	@hosts = ( $controller->{name} ) if !@hosts && defined( $controller->{name} );
	my @found;
	foreach my $host (@hosts) {
		next if !defined($host) || $host !~ /\Ahost([0-9]+)\z/;
		my $number = $1;
		my $dir    = System::InvAndConf::Util::root_path( '/sys/class/scsi_host/' . $host . '/device' );
		foreach my $block ( glob( $dir . '/target*/' . $number . ':1:*/block/*' ) ) {
			next if $block !~ m{/[0-9]+:1:([0-9]+):([0-9]+)/block/([^/]+)\z};
			push( @found, [ $1, $2, $3 ] );
		}
	}

	return [ map { $_->[2] } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @found ];
} ## end sub volume_disks

=head2 read_all

Runs C<LIST> and C<N DISPLAY> for every adapter of each tool installed.
Returns a hash ref of numbers, from 0, to L</parse_display> of each,
with C<pci_address> from C<LIST> and C<controller.tool>, or undef if
neither tool is installed. Dies if a C<DISPLAY> gives nothing.

    my $adapters = read_all();

=cut

sub read_all {
	my %adapters;
	my $installed = 0;
	foreach my $tool (@COMMANDS) {
		my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool($tool);
		next if !defined($command);
		$installed = 1;
		my ($list) = System::InvAndConf::Util::run_command_status( $command, 'LIST' );
		foreach my $adapter ( @{ parse_list($list) } ) {
			my $found = parse_display(
				System::InvAndConf::Storage::Inventory::RAID::command_output(
					$command, $adapter->{index}, 'DISPLAY'
				)
			);
			$found->{pci_address} = $adapter->{pci_address};
			$found->{controller}{tool} = basename($command);
			$found->{controller}{model} //= $adapter->{type};
			$adapters{ scalar( keys(%adapters) ) } = $found;
		} ## end foreach my $adapter ( @{ parse_list($list) } )
	} ## end foreach my $tool (@COMMANDS)
	return undef if !$installed;

	return \%adapters;
} ## end sub read_all

=head2 parse_list

Parses C<LIST>, lines such as
C<   0     SAS3008     1000h   97h     00h:03h:00h:00h      1000h   3020h>,
the index, adapter type, vendor and device IDs, and PCI address.
Returns an array ref of hash refs of C<index>, C<type>, and
C<pci_address>.

    parse_list($text);    # [ { index => 0, type => 'SAS3008', pci_address => '0000:03:00.0' } ]

=cut

sub parse_list {
	my ($text) = @_;

	my @adapters;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([0-9]+)\s+(\S+)\s+\S+h\s+\S+h\s+(\S+h:\S+h:\S+h(?::\S+h)?)\s/i;
		push(
			@adapters,
			{
				index       => $1 + 0,
				type        => $2,
				pci_address => System::InvAndConf::Util::parse_pci_address($3)
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@adapters;
} ## end sub parse_list

=head2 parse_display

Parses C<N DISPLAY>, its controller, IR volume, and physical device
sections. The controller has C<Controller type>, C<Firmware version>,
and C<BIOS version>. Each C<IR volume N> has C<Volume ID>,
C<Status of volume>, such as C<Okay (OKY)>, C<RAID level>,
C<Size (in MB)>, C<Volume Name> if set, and its members as
C<PHY[N] Enclosure#/Slot#> lines, such as C<1:0>. Each
C<Device is a Hard disk> has C<Enclosure #>, C<Slot #>, C<State>, such
as C<Optimal (OPT)>, C<Size (in MB)/(in sectors)>, C<Manufacturer>,
C<Model Number>, C<Firmware Revision>, C<Serial No>, C<GUID>,
C<Protocol>, and C<Drive Type>, such as C<SAS_HDD>. The states are
from the codes in brackets, the words before them being C<status>.

Returns a hash ref of C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>, disks being only those in a volume or
hot spares.

    my $found = parse_display($text);

=cut

sub parse_display {
	my ($text) = @_;

	my @parts             = split( /^(?=IR volume\s+[0-9]+|Device is an?\s)/m, $text // '' );
	my $controller_fields = _fields( shift(@parts) );
	my ( @volumes, @disks, %members );
	foreach my $part (@parts) {
		if ( $part =~ /\AIR volume\s+([0-9]+)/ ) {
			my $number = $1;
			my $fields = _fields($part);
			my ( $status, $code ) = _status( $fields->{'Status of volume'} );
			my $size = $fields->{'Size (in MB)'};
			push(
				@volumes,
				{
					volume => $number - 1,
					name   => (
						defined( $fields->{'Volume Name'} )
							&& $fields->{'Volume Name'} ne '' ? $fields->{'Volume Name'} : undef
					),
					level => System::InvAndConf::Storage::Inventory::RAID::raid_level( $fields->{'RAID level'} ),
					size  => ( defined($size) && $size =~ /\A([0-9]+)/ ? $1 * 1024**2 : undef ),
					state => ( defined($code) && $VOLUME_STATES{$code} )
						|| System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
					status => $status,
					raw    => {
						volume_id => ( ( $fields->{'Volume ID'} // '' ) =~ /\A([0-9]+)/ ? $1 + 0 : 0 ),
						wwn       => $fields->{'Volume wwid'},
					},
				}
			);
			while ( $part =~ /^\s*PHY\[[0-9]+\]\s+Enclosure#\/Slot#\s*:\s*([0-9]+):([0-9]+)/mg ) {
				$members{ ( $1 + 0 ) . ':' . ( $2 + 0 ) }{ $number - 1 } = 1;
			}
		} elsif ( $part =~ /\ADevice is an?\s+Hard disk/i ) {
			push( @disks, _fields($part) );
		}
	} ## end foreach my $part (@parts)

	my @kept;
	foreach my $fields (@disks) {
		my ( $enclosure, $bay )
			= map { ( $fields->{$_} // '' ) =~ /\A([0-9]+)/ ? $1 + 0 : undef } ( 'Enclosure #', 'Slot #' );
		next if !defined($enclosure) || !defined($bay);
		my $slot = $enclosure . ':' . $bay;
		my ( $status, $code ) = _status( $fields->{State} );
		my $state = ( defined($code) && $DISK_STATES{$code} )
			|| System::InvAndConf::Storage::Inventory::RAID::disk_state($status);
		next if !$members{$slot} && $state ne 'spare';
		my $type = $fields->{'Drive Type'} // '';
		my ($size) = ( $fields->{'Size (in MB)/(in sectors)'} // '' ) =~ /\A([0-9]+)/;
		push(
			@kept,
			{
				slot      => $slot,
				vendor    => _value( $fields->{Manufacturer} ),
				model     => _value( $fields->{'Model Number'} ),
				serial    => _value( $fields->{'Serial No'} ),
				firmware  => _value( $fields->{'Firmware Revision'} ),
				size      => ( defined($size) ? $size * 1024**2 : undef ),
				media     => ( $type =~ /SSD/i ? 'ssd' : $type =~ /HDD/i ? 'hdd' : undef ),
				interface => ( ( $fields->{Protocol} // $type ) =~ /(SAS|SATA)/i ? lc($1) : undef ),
				wwn       => System::InvAndConf::Storage::Inventory::RAID::wwn( $fields->{GUID} ),
				state     => $state,
				status    => $status,
				volumes   => join( ',', sort { $a <=> $b } keys( %{ $members{$slot} // {} } ) ),
				raw       => { enclosure => $enclosure, slot => $bay },
			}
		);
	} ## end foreach my $fields (@disks)

	my %raw;
	$raw{bios_version} = $controller_fields->{'BIOS version'} if defined( $controller_fields->{'BIOS version'} );

	return {
		controller => {
			model    => $controller_fields->{'Controller type'},
			firmware => $controller_fields->{'Firmware version'},
			raw      => \%raw,
		},
		volumes => \@volumes,
		disks   => \@kept,
	};
} ## end sub parse_display

# _status
#
# Splits a sas2ircu or sas3ircu state, the words then the code in
# brackets.
#
# Args...
#   - state :: Such as 'Okay (OKY)' or 'Hot Spare (HSP)'.
#
# Returns the words and the upper cased code, either undef if not there.
#
# Example...
#   _status('Rebuilding (RBLD)');    # ( 'Rebuilding', 'RBLD' )
sub _status {
	my ($state) = @_;

	return ( undef, undef )  if !defined($state) || $state eq '';
	return ( $1,    uc($2) ) if $state =~ /\A(.*?)\s*\(([A-Za-z]+)\)\s*\z/;

	return ( $state, undef );
}

# _value
#
# Returns a field's value, or undef for nothing or 'N/A'.
#
# Args...
#   - value :: The value or undef.
#
# Returns the value or undef.
#
# Example...
#   _value('N/A');    # undef
sub _value {
	my ($value) = @_;

	return undef if !defined($value) || $value eq '' || $value =~ /\AN\/A\z/i;

	return $value;
}

# _fields
#
# Reads the 'Label : value' lines of sas2ircu and sas3ircu output, the
# label being followed by spaces then the colon, so 'Slot #' and
# 'PHY[0] Enclosure#/Slot#' are labels.
#
# Args...
#   - text :: The text, may be undef.
#
# Returns a hash ref of labels to values, the first of a label kept.
#
# Example...
#   _fields("  Controller type                         : SAS3008\n");    # { 'Controller type' => 'SAS3008' }
sub _fields {
	my ($text) = @_;

	my %fields;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*(\S.*?)\s+:\s*(.*?)\s*\z/;
		$fields{$1} //= $2;
	}

	return \%fields;
} ## end sub _fields

1;
