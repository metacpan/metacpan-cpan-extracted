package System::InvAndConf::Storage::Inventory::RAID::StorCLI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English        qw(-no_match_vars);
use File::Basename qw(basename);
use JSON;
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::StorCLI - Broadcom, LSI, and Dell PERC MegaRAID controllers, via storcli or perccli

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where storcli, or Dell's perccli, which is the same, may be, in order.
our @COMMANDS = qw(
	storcli64 storcli perccli64 perccli
	/opt/MegaRAID/storcli/storcli64 /opt/MegaRAID/perccli/perccli64 /opt/lsi/storcli/storcli
);

# storcli's short volume states to the words for them.
our %VOLUME_STATUSES = (
	Optl => 'Optimal',
	Dgrd => 'Degraded',
	Pdgd => 'Partially Degraded',
	OfLn => 'Offline',
	Rec  => 'Recovery',
	Cac  => 'CacheCade',
);

# storcli's short disk states to the words for them.
our %DISK_STATUSES = (
	Onln   => 'Online',
	Offln  => 'Offline',
	UGood  => 'Unconfigured Good',
	UBad   => 'Unconfigured Bad',
	UGUnsp => 'Unconfigured Good Unsupported',
	UBUnsp => 'Unconfigured Bad Unsupported',
	GHS    => 'Global Hot Spare',
	DHS    => 'Dedicated Hot Spare',
	Rbld   => 'Rebuild',
	Cpybck => 'Copyback',
	Msng   => 'Missing',
	JBOD   => 'JBOD',
	Sntze  => 'Sanitize',
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::StorCLI;

    my $found = System::InvAndConf::Storage::Inventory::RAID::StorCLI->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads a MegaRAID controller via storcli, or Dell's perccli, its JSON
output, see L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Every controller is read
at once, with C</call show all J> for the controller, its volumes, and
its disks, C</call/vall show all J> for the OS disk of each volume, and
C</call/eall/sall show all J> for each disk's serial, vendor, firmware,
WWN, and SMART alert. The controller wanted is picked by its
C<PCI Address>, or if none have one and there is only one, it is taken
as the one. storcli is not safe to run more than once at a time, so the
calls are one after another.

A disk is in the volumes of its disk group. A volume's OS disk is from
C<OS Drive Name>, or from its target ID, see
L<System::InvAndConf::Storage::Inventory::RAID/megaraid_volume_disk>. The states storcli shortens, such as C<Optl>
and C<Onln>, are given as words in C<status>.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if storcli is not
installed or does not see the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my $controllers = $opts{cache}{StorCLI} //= read_all($command);
	my $number
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $controllers, $opts{controller}{pci_address} );
	return undef if !defined($number);

	my $found = $controllers->{$number};
	$found->{controller}{tool} = basename($command);
	foreach my $volume ( @{ $found->{volumes} } ) {
		$volume->{device} //=
			System::InvAndConf::Storage::Inventory::RAID::megaraid_volume_disk( $opts{controller}, $opts{os},
				$opts{cache}, $volume->{raw}{target_id} );
	}

	return $found;
} ## end sub query

=head2 read_all

Runs storcli for every controller and returns L</parse_all> of it.
Dies if C</call show all J> gives nothing or is not JSON.

- command :: The storcli to run.

- aliases :: Optional hash ref of keys to the storcli keys they stand
for, renamed throughout the JSON before it is parsed, for tools that
word it differently, such as storcli2.

    my $controllers = read_all('/usr/sbin/storcli64');

=cut

sub read_all {
	my ( $command, $aliases ) = @_;

	my $json = JSON->new;
	my $show = eval {
		$json->decode(
			System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(/call show all J) ) );
	};
	die( $command . ' /call show all J gave no JSON' . ( $EVAL_ERROR ? ', ' . $EVAL_ERROR : "\n" ) )
		if ref($show) ne 'HASH';
	my %more;
	foreach my $part ( [ volumes => '/call/vall' ], [ disks => '/call/eall/sall' ] ) {
		my ($output) = System::InvAndConf::Util::run_command_status( $command, $part->[1], qw(show all J) );
		$more{ $part->[0] } = eval { $json->decode( $output // '' ) };
	}

	return parse_all( map { rename_keys( $_, $aliases ) } $show, $more{volumes}, $more{disks} );
} ## end sub read_all

=head2 parse_all

Parses storcli's JSON for every controller.

- show :: The decoded C</call show all J>.

- volumes :: The decoded C</call/vall show all J>, may be undef.

- disks :: The decoded C</call/eall/sall show all J>, may be undef.

Returns a hash ref of controller numbers to hash refs of C<pci_address>,
C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Controllers whose command did not
succeed are left out.

    my $controllers = parse_all( $show, $volumes, $disks );

=cut

sub parse_all {
	my ( $show, $volume_details, $disk_details ) = @_;

	my $volume_responses = _responses($volume_details);
	my $disk_responses   = _responses($disk_details);
	my $show_responses   = _responses($show);
	my %controllers;
	foreach my $number ( keys( %{$show_responses} ) ) {
		my $response = $show_responses->{$number};
		my $basics   = _hash( $response->{Basics} );
		my $version  = _hash( $response->{Version} );
		my $hardware = _hash( $response->{HwCfg} );
		my $status   = _hash( $response->{Status} );

		my %disk_groups;
		my @volumes;
		foreach my $row ( @{ _array( $response->{'VD LIST'} ) } ) {
			my ( $group, $volume_number ) = split( m{/}, $row->{'DG/VD'} // '' );
			next if !defined($volume_number) || $volume_number !~ /\A[0-9]+\z/;
			push( @{ $disk_groups{$group} }, $volume_number + 0 );
			my $properties = _hash( ( $volume_responses->{$number} // {} )->{ 'VD' . $volume_number . ' Properties' } );
			push( @volumes, volume_item( $row, $properties ) );
		}

		my @disks;
		foreach my $row ( @{ _array( $response->{'PD LIST'} ) } ) {
			my $disk  = disk_item( $row, $disk_responses->{$number} );
			my $group = $row->{DG} // '';
			$disk->{volumes} = join( ',', sort { $a <=> $b } @{ $disk_groups{$group} // [] } );
			push( @disks, $disk );
		}

		my $battery = _array( $response->{Cachevault_Info} // $response->{BBU_Info} )->[0];
		my %raw;
		$raw{fw_version}   = $version->{'Firmware Version'} if defined( $version->{'Firmware Version'} );
		$raw{bios_version} = $version->{'Bios Version'}     if defined( $version->{'Bios Version'} );
		$raw{battery_type}
			= defined( $response->{Cachevault_Info} ) ? 'cachevault' : defined( $response->{BBU_Info} ) ? 'bbu' : undef;
		$raw{battery_model} = $battery->{Model} if ref($battery) eq 'HASH' && defined( $battery->{Model} );

		$controllers{$number} = {
			pci_address => System::InvAndConf::Util::parse_pci_address( $basics->{'PCI Address'} ),
			controller  => {
				model          => _text( $basics->{Model} // $response->{'Product Name'} ),
				serial         => _text( $basics->{'Serial Number'} ),
				firmware       => _text( $version->{'Firmware Package Build'} // $version->{'Firmware Version'} ),
				status         => _text( $status->{'Controller Status'} ),
				cache_size     => System::InvAndConf::Util::size_bytes( $hardware->{'On Board Memory Size'} ),
				battery_status => ( ref($battery) eq 'HASH' ? _text( $battery->{State} ) : undef ),
				raw            => \%raw,
			},
			volumes => \@volumes,
			disks   => \@disks,
		};
	} ## end foreach my $number ( keys( %{$show_responses} ))

	return \%controllers;
} ## end sub parse_all

=head2 volume_item

Makes a volume item from a row of C<VD LIST>, of C<DG/VD>, C<TYPE>,
C<State>, C<Cache>, C<Size>, and C<Name>, and its C<VDN Properties>
from C</call/vall show all J>, of C<OS Drive Name> and C<Strip Size>,
which may be empty, its C<SCSI NAA Id> going in C<raw.wwn> and its
C<Write Cache(initial setting)> in C<raw.configured_cache_policy>. The target
ID, in C<raw>, is taken as the volume
number, which it is unless volumes were deleted and made again out of
order.

    volume_item( { 'DG/VD' => '0/0', TYPE => 'RAID1', State => 'Optl', Cache => 'RWBD', Size => '278.875 GB', Name => '' }, {} );

=cut

sub volume_item {
	my ( $row, $properties ) = @_;

	my ( undef, $number ) = split( m{/}, $row->{'DG/VD'} // '' );
	my $short  = _text( $row->{State} );
	my $status = defined($short) ? $VOLUME_STATUSES{$short} // $short : undef;
	my $device = _text( $properties->{'OS Drive Name'} );
	$device = defined($device) && $device =~ m{\A/dev/(\S+)} ? $1 : undef;

	return {
		volume       => $number + 0,
		device       => $device,
		name         => _text( $row->{Name} ),
		level        => System::InvAndConf::Storage::Inventory::RAID::raid_level( _text( $row->{TYPE} ) ),
		size         => System::InvAndConf::Util::size_bytes( $row->{Size} ),
		state        => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
		status       => $status,
		cache_policy => cache_policy( $row->{Cache} ),
		raw          => {
			target_id               => $number + 0,
			strip_size              => _text( $properties->{'Strip Size'} ),
			cache                   => _text( $row->{Cache} ),
			wwn                     => _text( $properties->{'SCSI NAA Id'} ),
			configured_cache_policy => (
				  ( $properties->{'Write Cache(initial setting)'} // '' ) =~ /WriteBack|\AWB\z/i ? 'write_back'
				: ( $properties->{'Write Cache(initial setting)'} // '' ) =~ /WriteThrough|\AWT\z/i
				? 'write_through'
				: undef
			),
		},
	};
} ## end sub volume_item

=head2 disk_item

Makes a disk item, without C<volumes>, from a row of C<PD LIST>, of
C<EID:Slt>, C<DID>, C<State>, C<Size>, C<Intf>, C<Med>, and C<Model>,
and the controller's response to C</call/eall/sall show all J>, whose
C<Drive /cN/eE/sS - Detailed Information> gives the C<SN>,
C<Manufacturer Id>, C<Firmware Revision>, C<WWN>, C<Raw size>, and
C<S.M.A.R.T alert flagged by drive>. A disk the controller counts as
fine that has flagged a SMART alert is C<predictive_failure>.

    disk_item( { 'EID:Slt' => '32:0', DID => 0, State => 'Onln', Intf => 'SAS', Med => 'HDD', ... }, $response );

=cut

sub disk_item {
	my ( $row, $response ) = @_;

	my $slot = _text( $row->{'EID:Slt'} );
	$slot =~ s/\s+//g if defined($slot);
	$slot =~ s/\A://  if defined($slot);
	my ( $enclosure, $bay ) = defined($slot) && $slot =~ /\A(?:([0-9]+):)?([0-9]+)\z/ ? ( $1, $2 ) : ();

	my ( $attributes, $drive_state ) = ( {}, {} );
	if ( ref($response) eq 'HASH' && defined($bay) ) {
		my $controller = '';
		foreach my $key ( keys( %{$response} ) ) {
			next if $key !~ m{\ADrive (/c[0-9]+)/};
			$controller = $1;
			last;
		}
		my $base   = 'Drive ' . $controller . ( defined($enclosure) ? '/e' . $enclosure : '' ) . '/s' . $bay;
		my $detail = _hash( $response->{ $base . ' - Detailed Information' }
				// $response->{ $base . ' Detailed Information' } );
		$attributes  = _hash( $detail->{ $base . ' Device attributes' } );
		$drive_state = _hash( $detail->{ $base . ' State' } );
	} ## end if ( ref($response) eq 'HASH' && defined($bay...))

	my $short  = _text( $row->{State} );
	my $status = defined($short) ? $DISK_STATUSES{$short} // $short : undef;
	my $state  = System::InvAndConf::Storage::Inventory::RAID::disk_state($status);
	$state = 'predictive_failure'
		if $state eq 'ok' && ( $drive_state->{'S.M.A.R.T alert flagged by drive'} // '' ) =~ /\Ayes/i;
	my $interface = _text( $row->{Intf} ) // '';
	my $media     = _text( $row->{Med} )  // '';

	return {
		slot      => $slot,
		vendor    => _text( $attributes->{'Manufacturer Id'} ),
		model     => _text( $attributes->{'Model Number'} // $row->{Model} ),
		serial    => _text( $attributes->{SN}             // $attributes->{'Serial Number'} ),
		firmware  => _text( $attributes->{'Firmware Revision'} ),
		size      => System::InvAndConf::Util::size_bytes( $attributes->{'Raw size'} // $row->{Size} ),
		media     => ( $media     =~ /\A(hdd|ssd)\z/i       ? lc($1) : undef ),
		interface => ( $interface =~ /\A(sas|sata|nvme)\z/i ? lc($1) : undef ),
		wwn       => System::InvAndConf::Storage::Inventory::RAID::wwn( $attributes->{WWN} ),
		state     => $state,
		status    => $status,
		raw       => {
			enclosure => ( defined($enclosure)                                   ? $enclosure + 0  : undef ),
			slot      => ( defined($bay)                                         ? $bay + 0        : undef ),
			device_id => ( defined( $row->{DID} ) && $row->{DID} =~ /\A[0-9]+\z/ ? $row->{DID} + 0 : undef ),
		},
	};
} ## end sub disk_item

=head2 rename_keys

Returns decoded JSON with hash keys renamed throughout as a hash ref of
keys to new keys says. A key whose new name is already there, or
taken by another key renamed, is left as is. Returns the JSON as it was with no or empty renames.

    rename_keys( { 'Ctrl Status' => 'Optimal' }, { 'Ctrl Status' => 'Controller Status' } );
    # { 'Controller Status' => 'Optimal' }

=cut

sub rename_keys {
	my ( $data, $renames ) = @_;

	return $data if ref($renames) ne 'HASH' || !%{$renames};
	if ( ref($data) eq 'ARRAY' ) {
		return [ map { rename_keys( $_, $renames ) } @{$data} ];
	}
	return $data if ref($data) ne 'HASH';
	my %renamed;
	foreach my $key ( keys( %{$data} ) ) {
		my $new_key = $renames->{$key} // $key;
		$new_key = $key if $new_key ne $key && ( exists( $data->{$new_key} ) || exists( $renamed{$new_key} ) );
		$renamed{$new_key} = rename_keys( $data->{$key}, $renames );
	}

	return \%renamed;
} ## end sub rename_keys

=head2 cache_policy

Turns storcli's short volume cache policy, such as C<RWBD> or
C<NRWTD>, into C<write_back>, from C<WB> or C<AWB>, or
C<write_through>, from C<WT>, or undef.

    cache_policy('NRWTD');    # 'write_through'

=cut

sub cache_policy {
	my ($policy) = @_;

	return undef           if !defined($policy);
	return 'write_through' if $policy =~ /WT/;
	return 'write_back'    if $policy =~ /WB/;

	return undef;
}

# _responses
#
# Pulls the response of each controller out of decoded storcli JSON,
# leaving out those whose command status is not a success.
#
# Args...
#   - decoded :: The decoded JSON, a hash ref of 'Controllers', an array
#     ref of hash refs of 'Command Status' and 'Response Data'. May be
#     undef.
#
# Returns a hash ref of controller numbers to their 'Response Data' hash
# refs, empty if there are none.
#
# Example...
#   _responses( { Controllers => [ { 'Command Status' => { Controller => 0, Status => 'Success' },
#       'Response Data' => { ... } } ] } );
#   # { 0 => { ... } }
sub _responses {
	my ($decoded) = @_;

	my %responses;
	return \%responses if ref($decoded) ne 'HASH';
	foreach my $entry ( @{ _array( $decoded->{Controllers} ) } ) {
		next if ref($entry) ne 'HASH';
		my $command = _hash( $entry->{'Command Status'} );
		next if ( $command->{Status} // '' )                                 !~ /\Asuccess\z/i;
		next if !defined( $command->{Controller} ) || $command->{Controller} !~ /\A[0-9]+\z/;
		$responses{ $command->{Controller} + 0 } = _hash( $entry->{'Response Data'} );
	}

	return \%responses;
} ## end sub _responses

# _hash
#
# Returns the value if it is a hash ref, else an empty one, so decoded
# JSON can be walked without checking each step.
#
# Args...
#   - value :: Anything.
#
# Returns a hash ref.
#
# Example...
#   _hash(undef);    # {}
sub _hash {
	my ($value) = @_;

	return ref($value) eq 'HASH' ? $value : {};
}

# _array
#
# Returns the value if it is an array ref, else an empty one.
#
# Args...
#   - value :: Anything.
#
# Returns an array ref.
#
# Example...
#   _array('N/A');    # []
sub _array {
	my ($value) = @_;

	return ref($value) eq 'ARRAY' ? $value : [];
}

# _text
#
# Trims a string storcli gave, as models are padded, returning undef for
# nothing, '-', or 'N/A'.
#
# Args...
#   - value :: A string or undef.
#
# Returns the trimmed string or undef.
#
# Example...
#   _text('ST9300653SS     ');    # 'ST9300653SS'
#   _text('N/A');                 # undef
sub _text {
	my ($value) = @_;

	return undef if !defined($value) || ref($value);
	$value =~ s/\A\s+|\s+\z//g;
	return undef if $value eq '' || $value eq '-' || $value eq 'N/A';

	return $value;
}

1;
