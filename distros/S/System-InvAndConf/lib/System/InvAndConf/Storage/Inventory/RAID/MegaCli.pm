package System::InvAndConf::Storage::Inventory::RAID::MegaCli;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::MegaCli - older LSI and Dell PERC MegaRAID controllers, via MegaCli

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where MegaCli may be, in order.
our @COMMANDS = qw(MegaCli64 MegaCli megacli /opt/MegaRAID/MegaCli/MegaCli64 /opt/MegaRAID/MegaCli/MegaCli);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::MegaCli;

    my $found = System::InvAndConf::Storage::Inventory::RAID::MegaCli->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads a MegaRAID controller via MegaCli, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>, for hosts that have it and not
storcli, which replaced it. Every adapter is read at once, with
C<-AdpAllInfo>, C<-AdpGetPciInfo>, C<-AdpBbuCmd -GetBbuStatus>,
C<-LDPDInfo>, and C<-PDList>, each with C<-aALL -NoLog>, so it does not
leave a log behind, and the adapter wanted picked by its PCI address. If
the PCI addresses can not be had and there is only one adapter, it is
taken as the one.

A volume's OS disk is found from its target ID, see
L<System::InvAndConf::Storage::Inventory::RAID/megaraid_volume_disk>.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if MegaCli is not
installed or does not see the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my $adapters = $opts{cache}{MegaCli} //= read_all($command);
	my $adapter
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $adapters, $opts{controller}{pci_address} );
	return undef if !defined($adapter);

	my $found = $adapters->{$adapter};
	$found->{controller}{tool} = basename($command);
	foreach my $volume ( @{ $found->{volumes} } ) {
		$volume->{device}
			= System::InvAndConf::Storage::Inventory::RAID::megaraid_volume_disk( $opts{controller}, $opts{os},
				$opts{cache}, $volume->{raw}{target_id} );
	}

	return $found;
} ## end sub query

=head2 read_all

Runs MegaCli for every adapter and returns L</parse_all> of it. Dies if
C<-AdpAllInfo>, C<-LDPDInfo>, or C<-PDList> give nothing.

    my $adapters = read_all('/usr/sbin/MegaCli64');

=cut

sub read_all {
	my ($command) = @_;

	my %output;
	$output{adapters}
		= System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(-AdpAllInfo -aALL -NoLog) );
	$output{volumes}
		= System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(-LDPDInfo -aALL -NoLog) );
	$output{disks} = System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(-PDList -aALL -NoLog) );
	( $output{pci} ) = System::InvAndConf::Util::run_command_status( $command, qw(-AdpGetPciInfo -aALL -NoLog) );
	( $output{battery} )
		= System::InvAndConf::Util::run_command_status( $command, qw(-AdpBbuCmd -GetBbuStatus -aALL -NoLog) );

	return parse_all(%output);
} ## end sub read_all

=head2 parse_all

Parses MegaCli's output for every adapter.

- adapters :: C<-AdpAllInfo -aALL>.

- volumes :: C<-LDPDInfo -aALL>.

- disks :: C<-PDList -aALL>, every disk, as C<-LDPDInfo> only has those
in a volume.

- pci :: C<-AdpGetPciInfo -aALL>, may be undef.

- battery :: C<-AdpBbuCmd -GetBbuStatus -aALL>, may be undef.

Returns a hash ref of adapter numbers to hash refs of C<pci_address>,
C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. A disk's C<volumes> come from the
volume it is listed under in C<-LDPDInfo>.

    my $adapters = parse_all( adapters => $adpallinfo, volumes => $ldpdinfo, disks => $pdlist );

=cut

sub parse_all {
	my (%output) = @_;

	my $adapter_text = _split_adapters( $output{adapters}, qr/^Adapter\s*#\s*([0-9]+)/m );
	my $volume_text  = _split_adapters( $output{volumes},  qr/^Adapter\s*#?\s*([0-9]+)\b/m );
	my $disk_text    = _split_adapters( $output{disks},    qr/^Adapter\s*#\s*([0-9]+)/m );
	my $pci_text     = _split_adapters( $output{pci},      qr/^PCI information for Controller\s*([0-9]+)/mi );
	my $battery_text = _split_adapters( $output{battery},  qr/^BBU status for Adapter\s*:\s*([0-9]+)/mi );

	my %adapters;
	foreach my $number ( keys( %{$adapter_text} ) ) {
		my ( $volumes, $members ) = parse_volumes( $volume_text->{$number} );
		my @disks = map { parse_disk($_) } _disk_blocks( $disk_text->{$number} );
		if ( !@disks ) {
			@disks = map { parse_disk($_) } _disk_blocks( $volume_text->{$number} );
		}
		foreach my $disk (@disks) {
			$disk->{volumes} = join( ',', sort { $a <=> $b } keys( %{ $members->{ $disk->{slot} } // {} } ) );
		}
		$adapters{$number} = {
			pci_address => parse_pci( $pci_text->{$number} ),
			controller  => {
				%{ parse_adapter( $adapter_text->{$number} ) },
				battery_status => parse_battery( $battery_text->{$number} ),
			},
			volumes => $volumes,
			disks   => \@disks,
		};
	} ## end foreach my $number ( keys( %{$adapter_text} ) )

	return \%adapters;
} ## end sub parse_all

=head2 parse_adapter

Parses one adapter's C<-AdpAllInfo>. Returns a hash ref of C<model>,
the product name, C<serial>, C<firmware>, the firmware package build,
C<cache_size>, the memory size, and C<raw>, of C<fw_version>,
C<bios_version>, and C<bbu>, present or absent. The first of a label is
taken, as some are listed twice. MegaCli has no status for the
controller as a whole, so C<status> is left out.

    parse_adapter($text);
    # { model => 'PERC H710 Mini', serial => '3AL03PM', firmware => '21.3.4-0001', cache_size => 536870912, raw => { ... } }

=cut

sub parse_adapter {
	my ($text) = @_;

	my $fields = _fields($text);
	my %raw;
	$raw{fw_version}   = $fields->{'FW Version'}   if defined( $fields->{'FW Version'} );
	$raw{bios_version} = $fields->{'BIOS Version'} if defined( $fields->{'BIOS Version'} );
	$raw{bbu}          = lc( $fields->{BBU} )      if defined( $fields->{BBU} );

	return {
		model      => $fields->{'Product Name'},
		serial     => $fields->{'Serial No'},
		firmware   => $fields->{'FW Package Build'} // $fields->{'FW Version'},
		cache_size => System::InvAndConf::Util::size_bytes( $fields->{'Memory Size'} ),
		raw        => \%raw,
	};
} ## end sub parse_adapter

=head2 parse_pci

Parses one adapter's C<-AdpGetPciInfo>, C<Bus Number>,
C<Device Number>, and C<Function Number>, in hex. Returns the PCI
address, or undef.

    parse_pci("Bus Number      : 3\nDevice Number   : 0\nFunction Number : 0\n");    # '0000:03:00.0'

=cut

sub parse_pci {
	my ($text) = @_;

	my $fields = _fields($text);
	my @parts  = map { $fields->{ $_ . ' Number' } } qw(Bus Device Function);
	return undef if grep { !defined($_) } @parts;

	return System::InvAndConf::Util::parse_pci_address( join( ':', @parts ) );
}

=head2 parse_battery

Parses one adapter's C<-AdpBbuCmd -GetBbuStatus>. Returns its
C<Battery State>, such as C<Optimal>, or undef if there is none.

    parse_battery("BatteryType: BBU\nBattery State: Optimal\n");    # 'Optimal'

=cut

sub parse_battery {
	my ($text) = @_;

	return _fields($text)->{'Battery State'};
}

=head2 parse_volumes

Parses one adapter's C<-LDPDInfo>. Returns an array ref of volumes, as
for L<System::InvAndConf::Storage::Inventory::RAID/Tools>, with C<raw> of C<target_id>,
C<strip_size>, C<default_cache_policy>, and C<configured_cache_policy>,
the default as C<write_back> or C<write_through>, and a hash ref of the slots
of the disks listed under each to hash refs of the volume numbers.

The RAID level is from C<RAID Level>, such as
C<Primary-1, Secondary-0, RAID Level Qualifier-0>, and C<Span Depth>, a
primary of 1 spanned being C<1+0>, of 5 or 6 being C<50> or C<60>. The
cache policy is from C<Current Cache Policy>.

    my ( $volumes, $members ) = parse_volumes($text);

=cut

sub parse_volumes {
	my ($text) = @_;

	my @volumes;
	my %members;
	my @parts = split( /^(?=Virtual Drive\s*:)/m, $text // '' );
	foreach my $part (@parts) {
		next if $part !~ /\AVirtual Drive\s*:\s*([0-9]+)(?:\s*\(Target Id\s*:\s*([0-9]+)\))?/;
		my ( $number, $target )          = ( $1 + 0, $2 );
		my ( $volume_text, @disk_texts ) = split( /^(?=PD\s*:\s*[0-9]+\s+Information)/m, $part );
		my $fields = _fields($volume_text);
		my $status = $fields->{State};
		push(
			@volumes,
			{
				volume       => $number,
				name         => ( defined( $fields->{Name} ) && $fields->{Name} =~ /\S/ ? $fields->{Name} : undef ),
				level        => megacli_level( $fields->{'RAID Level'}, $fields->{'Span Depth'} ),
				size         => System::InvAndConf::Util::size_bytes( $fields->{Size} ),
				state        => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
				status       => $status,
				cache_policy => cache_policy( $fields->{'Current Cache Policy'} ),
				raw          => {
					target_id               => ( defined($target) ? $target + 0 : undef ),
					strip_size              => $fields->{'Strip Size'},
					default_cache_policy    => $fields->{'Default Cache Policy'},
					configured_cache_policy => cache_policy( $fields->{'Default Cache Policy'} ),
				},
			}
		);
		foreach my $disk_text (@disk_texts) {
			my $disk = parse_disk($disk_text);
			$members{ $disk->{slot} }{$number} = 1 if defined( $disk->{slot} );
		}
	} ## end foreach my $part (@parts)

	return ( \@volumes, \%members );
} ## end sub parse_volumes

=head2 parse_disk

Parses one disk's block, as in C<-PDList> or C<-LDPDInfo>. Returns a
hash ref of disk fields, as for L<System::InvAndConf::Storage::Inventory::RAID/Tools>,
without C<volumes>.

The slot is C<Enclosure Device ID:Slot Number>, or the slot number with
no enclosure. The status is C<Firmware state> up to the first comma, as
C<Spun Up> and C<Spun down> come and go. The vendor, model, and serial
are from C<Inquiry Data>, see L</inquiry_fields>. A disk the controller
counts as fine that has flagged a SMART alert is C<predictive_failure>.

    parse_disk($text);
    # { slot => '32:0', vendor => 'SEAGATE', model => 'ST9300653SS', serial => '6XN59NNF', ... }

=cut

sub parse_disk {
	my ($text) = @_;

	my $fields    = _fields($text);
	my ($inquiry) = ( $text // '' ) =~ /^Inquiry Data: ?(.*?)\s*$/m;
	my $enclosure = $fields->{'Enclosure Device ID'};
	$enclosure = undef if defined($enclosure) && $enclosure !~ /\A[0-9]+\z/;
	my $slot = $fields->{'Slot Number'};
	my $interface
		= defined( $fields->{'PD Type'} ) && $fields->{'PD Type'} =~ /\A(SAS|SATA|NVMe)\b/i ? lc($1) : undef;
	my $firmware = $fields->{'Device Firmware Level'};
	my $status   = $fields->{'Firmware state'};
	$status =~ s/\s*,.*\z// if defined($status);
	my $state = System::InvAndConf::Storage::Inventory::RAID::disk_state($status);
	$state = 'predictive_failure'
		if $state eq 'ok' && ( $fields->{'Drive has flagged a S.M.A.R.T alert'} // '' ) =~ /\Ayes/i;
	my $media = $fields->{'Media Type'} // '';

	return {
		slot => ( defined($slot) ? ( defined($enclosure) ? $enclosure . ':' . $slot : $slot ) : undef ),
		%{ inquiry_fields( $inquiry, $interface, $firmware ) },
		firmware  => $firmware,
		size      => System::InvAndConf::Util::size_bytes( $fields->{'Raw Size'} ),
		media     => ( $media =~ /solid/i ? 'ssd' : $media =~ /hard/i ? 'hdd' : undef ),
		interface => $interface,
		wwn       => System::InvAndConf::Storage::Inventory::RAID::wwn( $fields->{WWN} ),
		state     => $state,
		status    => $status,
		raw       => {
			enclosure => ( defined($enclosure)               ? $enclosure + 0             : undef ),
			slot      => ( defined($slot)                    ? $slot + 0                  : undef ),
			device_id => ( defined( $fields->{'Device Id'} ) ? $fields->{'Device Id'} + 0 : undef ),
		},
	};
} ## end sub parse_disk

=head2 inquiry_fields

Splits MegaCli's C<Inquiry Data> into C<vendor>, C<model>, and
C<serial>.

- inquiry :: The inquiry data, its spacing as MegaCli gave it.

- interface :: C<sas> or C<sata>.

- firmware :: The C<Device Firmware Level>.

For SAS it is the SCSI inquiry, 8 characters of vendor and 16 of model,
then the firmware revision run into the serial, so the firmware is
taken off its front. For SATA it is the ATA identify, 20 characters of
serial, 40 of model, and the firmware, with no vendor. If it is too
short for that, it is split on spaces instead.

    inquiry_fields( 'SEAGATE ST9300653SS     00046XN59NNF', 'sas', '0004' );
    # { vendor => 'SEAGATE', model => 'ST9300653SS', serial => '6XN59NNF' }

=cut

sub inquiry_fields {
	my ( $inquiry, $interface, $firmware ) = @_;

	my %fields = ( vendor => undef, model => undef, serial => undef );
	return \%fields if !defined($inquiry) || $inquiry !~ /\S/;
	my $trim = sub { my ($value) = @_; $value =~ s/\A\s+|\s+\z//g; return $value eq '' ? undef : $value };

	if ( ( $interface // '' ) eq 'sata' ) {
		if ( length($inquiry) >= 60 ) {
			$fields{serial} = $trim->( substr( $inquiry, 0,  20 ) );
			$fields{model}  = $trim->( substr( $inquiry, 20, 40 ) );
		} else {
			my @words = split( ' ', $inquiry );
			pop(@words) if defined($firmware) && @words > 2 && $words[-1] eq $firmware;
			$fields{serial} = shift(@words);
			$fields{model}  = $trim->( join( ' ', @words ) );
		}
		return \%fields;
	} ## end if ( ( $interface // '' ) eq 'sata' )

	my $rest;
	if ( length($inquiry) > 24 ) {
		$fields{vendor} = $trim->( substr( $inquiry, 0, 8 ) );
		$fields{model}  = $trim->( substr( $inquiry, 8, 16 ) );
		$rest           = $trim->( substr( $inquiry, 24 ) );
	} else {
		my @words = split( ' ', $inquiry );
		$fields{vendor} = shift(@words);
		$rest           = pop(@words);
		$fields{model}  = $trim->( join( ' ', @words ) );
	}
	if ( defined($rest) && defined($firmware) && $firmware ne '' && index( $rest, $firmware ) == 0 ) {
		$rest = $trim->( substr( $rest, length($firmware) ) );
	}
	$fields{serial} = $rest;

	return \%fields;
} ## end sub inquiry_fields

=head2 megacli_level

Turns MegaCli's C<RAID Level> and C<Span Depth> into a level, see
L</parse_volumes>. Returns undef if there is no primary level.

    megacli_level( 'Primary-1, Secondary-0, RAID Level Qualifier-0', 2 );    # '1+0'

=cut

sub megacli_level {
	my ( $level, $span_depth ) = @_;

	return undef if !defined($level) || $level !~ /Primary-([0-9]+)/i;
	my $primary   = $1;
	my $secondary = $level =~ /Secondary-([0-9]+)/i ? $1 : 0;
	my $spanned   = ( ( $span_depth // 1 ) > 1 ) || $secondary == 3;
	return '1+0'          if $primary == 1                      && $spanned;
	return $primary . '0' if ( $primary == 5 || $primary == 6 ) && $spanned;

	return "$primary";
} ## end sub megacli_level

=head2 cache_policy

Turns a MegaRAID cache policy, such as
C<WriteBack, ReadAhead, Direct, No Write Cache if Bad BBU>, into
C<write_back> or C<write_through>, or undef.

    cache_policy('WriteThrough, ReadAheadNone, Direct');    # 'write_through'

=cut

sub cache_policy {
	my ($policy) = @_;

	return undef           if !defined($policy);
	return 'write_through' if $policy =~ /WriteThrough/i;
	return 'write_back'    if $policy =~ /WriteBack/i;

	return undef;
}

# _split_adapters
#
# Splits MegaCli output into the part for each adapter.
#
# Args...
#   - text :: The output, may be undef.
#   - header :: A regexp matching the line starting an adapter's part,
#     capturing the adapter number.
#
# Returns a hash ref of adapter numbers to their text, the header line
# included, empty if text is undef or has no headers.
#
# Example...
#   _split_adapters( $text, qr/^Adapter\s*#\s*([0-9]+)/m );
#   # { 0 => "Adapter #0\n...", 1 => "Adapter #1\n..." }
sub _split_adapters {
	my ( $text, $header ) = @_;

	my %parts;
	return \%parts if !defined($text);
	my @starts;
	while ( $text =~ /$header/g ) {
		push( @starts, [ $LAST_MATCH_START[0], $1 + 0 ] );
	}
	foreach my $index ( 0 .. $#starts ) {
		my $start = $starts[$index][0];
		my $end   = $index < $#starts ? $starts[ $index + 1 ][0] : length($text);
		$parts{ $starts[$index][1] } .= substr( $text, $start, $end - $start );
	}

	return \%parts;
} ## end sub _split_adapters

# _disk_blocks
#
# Splits an adapter's -PDList or -LDPDInfo text into one block per disk,
# each starting at its 'Enclosure Device ID' line.
#
# Args...
#   - text :: The adapter's text, may be undef.
#
# Returns a list of the blocks, empty if none.
#
# Example...
#   my @blocks = _disk_blocks($text);
sub _disk_blocks {
	my ($text) = @_;

	return () if !defined($text);

	return grep { /\AEnclosure Device ID\s*:/ } split( /^(?=Enclosure Device ID\s*:)/m, $text );
}

# _fields
#
# Reads the 'Label : value' lines of MegaCli output, the label up to the
# first colon, surrounding spaces dropped.
#
# Args...
#   - text :: The text, may be undef.
#
# Returns a hash ref of labels to values, the first of a label kept.
#
# Example...
#   _fields("Product Name    : PERC H710 Mini\n");    # { 'Product Name' => 'PERC H710 Mini' }
sub _fields {
	my ($text) = @_;

	my %fields;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([^:]*?[^:\s])\s*:\s*(.*?)\s*\z/;
		$fields{$1} //= $2;
	}

	return \%fields;
} ## end sub _fields

1;
