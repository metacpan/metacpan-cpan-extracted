package System::InvAndConf::Storage::Inventory::RAID::SSACLI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::SSACLI - HP and HPE Smart Array controllers, via ssacli

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where ssacli, or its older names, may be, in order.
our @COMMANDS = qw(ssacli hpssacli hpacucli /opt/smartstorageadmin/ssacli/bin/ssacli);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::SSACLI;

    my $found = System::InvAndConf::Storage::Inventory::RAID::SSACLI->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads a Smart Array via C<ssacli ctrl all show config detail>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>, or its older names, C<hpssacli> and
C<hpacucli>, which take the same command. That covers the Gen10 and
later SR controllers on C<smartpqi> as well as those on C<hpsa>. HPE
ships it for Linux, not FreeBSD, so it is only tried on Linux. Every
controller is read at once, and the one wanted picked by its
C<PCI Address>.

Logical drives are numbered from 1 by ssacli, but from 0 here, as
cciss_vol_status does, so a host moving between the two keeps its
volume rows. Slots are C<port:box:bay>, such as C<1I:1:3>, as for
cciss_vol_status. A disk is in every logical drive of its array, except
spares. A controller in HBA mode with no logical drives has no RAID.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns C<none>
for a controller in HBA mode with no logical drives, and undef if not on
Linux, ssacli is not installed, or it does not see the controller.

=cut

sub query {
	my ( $class, %opts ) = @_;

	return undef if ( $opts{os} // '' ) ne 'linux';
	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my $controllers = $opts{cache}{SSACLI} //=
		parse_config(
			System::InvAndConf::Storage::Inventory::RAID::command_output( $command, qw(ctrl all show config detail) ) );
	my $number
		= System::InvAndConf::Storage::Inventory::RAID::pick_controller( $controllers, $opts{controller}{pci_address} );
	return undef if !defined($number);

	my $found = $controllers->{$number};
	return { none => 1 } if !@{ $found->{volumes} } && ( $found->{controller}{raw}{mode} // '' ) =~ /HBA/i;
	$found->{controller}{tool} = basename($command);

	return $found;
} ## end sub query

=head2 parse_config

Parses C<ctrl all show config detail>, a block per controller, each
starting with an unindented line such as
C<Smart Array P408i-a SR Gen10 in Slot 0 (Embedded)>.

The fields read are...

- the controller :: C<Serial Number>, C<Firmware Version>,
C<Controller Status>, C<Cache Status>, C<Total Cache Size>, in GB if it
has no unit, C<Battery/Capacitor Status>, C<Controller Mode>, and
C<PCI Address>.

- each C<Logical Drive: N> under an C<Array: X> :: C<Size>,
C<Fault Tolerance>, C<Status>, with any percentage done left off so a
rebuild does not change it each read, C<Unique Identifier>, its WWN,
C<Caching>, and C<Disk Name>.

- each C<physicaldrive PORT:BOX:BAY> :: C<Port>, C<Box>, C<Bay>,
C<Status>, C<Drive Type>, C<Interface Type>, C<Size>, as sold, in powers
of 1000, C<Firmware Revision>, C<Serial Number>, C<WWID>, and C<Model>,
whose first word is the vendor.

Drives under C<Unassigned> are in no array.

Returns a hash ref of controller numbers, from 0 as listed, to hash
refs of C<pci_address>, C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>.

    my $controllers = parse_config($text);

=cut

sub parse_config {
	my ($text) = @_;

	my @blocks;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\S/ ) {
			push( @blocks, [$line] );
		} elsif ( @blocks && $line =~ /\S/ ) {
			push( @{ $blocks[-1] }, $line );
		}
	}

	my %controllers;
	my $number = 0;
	foreach my $block (@blocks) {
		next if $block->[0] !~ /\A(.*?)\s+in\s+(?:Embedded\s+)?Slot\b/i;
		$controllers{ $number++ } = parse_controller( $1, @{$block}[ 1 .. $#{$block} ] );
	}

	return \%controllers;
} ## end sub parse_config

=head2 parse_controller

Parses one controller's lines, see L</parse_config>.

- model :: The model, from the controller's first line.

- lines :: Its other lines.

    my $found = parse_controller( 'Smart Array P408i-a SR Gen10', @lines );

=cut

sub parse_controller {
	my ( $model, @lines ) = @_;

	my %fields;
	my ( @volumes, @disks );
	my ( %array_volumes, $array, $current );
	foreach my $line (@lines) {
		if ( $line =~ /\A\s*Array:\s*(\S+)\s*\z/ ) {
			( $array, $current ) = ( $1, undef );
		} elsif ( $line =~ /\A\s*Unassigned\s*\z/i || $line =~ /\A\s*HBA Drives\s*\z/i ) {
			( $array, $current ) = ( undef, undef );
		} elsif ( $line =~ /\A\s*Logical Drive:\s*([0-9]+)\s*\z/ ) {
			$current = { kind => 'volume', number => $1, array => $array, fields => {} };
			push( @volumes,                            $current );
			push( @{ $array_volumes{ $array // '' } }, $1 - 1 );
		} elsif ( $line =~ /\A\s*physicaldrive\s+(\S+)\s*\z/ ) {
			$current = { kind => 'disk', slot => $1, array => $array, fields => {} };
			push( @disks, $current );
		} elsif ( $line =~ /\A\s*(?:Internal Drive Cage|Port Name|SEP\b|Expander\b|Enclosure\b)/ ) {
			$current = undef;
		} elsif ( $line =~ /\A\s*(.*?\S)\s*:\s+(.*?)\s*\z/ ) {
			if ( defined($current) ) {
				$current->{fields}{$1} //= $2;
			} elsif ( !@volumes && !@disks ) {
				$fields{$1} //= $2;
			}
		}
	} ## end foreach my $line (@lines)

	my $cache_status = $fields{'Cache Status'};
	my $cache_size   = $fields{'Total Cache Size'};
	$cache_size .= ' GB' if defined($cache_size) && $cache_size =~ /\A[0-9.]+\z/;
	my ($pci_label) = grep { /\APCI Address/i } sort( keys(%fields) );
	my %raw;
	$raw{mode}         = $fields{'Controller Mode'}     if defined( $fields{'Controller Mode'} );
	$raw{cache_serial} = $fields{'Cache Serial Number'} if defined( $fields{'Cache Serial Number'} );
	$raw{hardware}     = $fields{'Hardware Revision'}   if defined( $fields{'Hardware Revision'} );

	return {
		pci_address => (
			defined($pci_label)
			? System::InvAndConf::Util::parse_pci_address( $fields{$pci_label} )
			: undef
		),
		controller => {
			model          => $model,
			serial         => $fields{'Serial Number'},
			firmware       => $fields{'Firmware Version'},
			status         => $fields{'Controller Status'},
			cache_status   => $cache_status,
			cache_size     => System::InvAndConf::Util::size_bytes($cache_size),
			battery_status => $fields{'Battery/Capacitor Status'},
			raw            => \%raw,
		},
		volumes => [ map { volume_item( $_->{number}, $_->{array}, $_->{fields}, $cache_status ) } @volumes ],
		disks   => [ map { disk_item( $_->{slot}, $_->{array}, $_->{fields}, \%array_volumes ) } @disks ],
	};
} ## end sub parse_controller

=head2 volume_item

Makes a volume item from a logical drive's number, its array's letter,
and its fields, see L</parse_config>. C<Caching> of C<Enabled> is
C<write_back>, unless the controller's cache status is not OK, as then
the cache is off whatever the logical drive says, and C<Disabled> is
C<write_through>. C<Caching> is kept as C<raw.configured_cache_policy>.

    volume_item( 1, 'A', { Size => '279.37 GB', 'Fault Tolerance' => '1', Status => 'OK' }, 'OK' );

=cut

sub volume_item {
	my ( $number, $array, $fields, $cache_status ) = @_;

	my $status = $fields->{Status};
	$status =~ s/,\s*[0-9.]+%\s*complete\s*\z//i if defined($status);
	my ($device) = ( $fields->{'Disk Name'} // '' ) =~ m{\A/dev/(\S+)};
	my $caching  = $fields->{Caching} // '';
	my $cache_policy
		= $caching =~ /\Adisabled/i
		? 'write_through'
		: $caching =~ /\Aenabled/i
		? ( defined($cache_status) && $cache_status !~ /\AOK\z/i ? 'write_through' : 'write_back' )
		: undef;
	my $level = $fields->{'Fault Tolerance'};
	$level =~ s/\A\s*RAID\s+//i if defined($level);

	return {
		volume       => $number - 1,
		device       => $device,
		level        => System::InvAndConf::Storage::Inventory::RAID::raid_level($level),
		size         => System::InvAndConf::Util::size_bytes( $fields->{Size} ),
		state        => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
		status       => $status,
		cache_policy => $cache_policy,
		raw          => {
			logical_drive           => $number + 0,
			array                   => $array,
			wwn                     => $fields->{'Unique Identifier'},
			configured_cache_policy => (
				  $caching =~ /\Aenabled/i  ? 'write_back'
				: $caching =~ /\Adisabled/i ? 'write_through'
				:                             undef
			),
		},
	};
} ## end sub volume_item

=head2 disk_item

Makes a disk item from a physical drive's slot, its array's letter, or
undef, its fields, see L</parse_config>, and a hash ref of array
letters to array refs of their volume numbers. A drive whose status is
OK has the state C<spare> as a C<Spare Drive>, C<unconfigured> as an
C<Unassigned Drive>, and C<jbod> when exposed to the OS outside an
array, in HBA mode.

    disk_item( '1I:1:1', 'A', { Status => 'OK', 'Drive Type' => 'Data Drive', ... }, { A => [0] } );

=cut

sub disk_item {
	my ( $slot, $array, $fields, $array_volumes ) = @_;

	my $status = $fields->{Status};
	my $type   = $fields->{'Drive Type'} // '';
	my $state  = System::InvAndConf::Storage::Inventory::RAID::disk_state($status);
	if ( $state eq 'ok' ) {
		$state = 'spare'        if $type =~ /spare/i;
		$state = 'unconfigured' if $type =~ /unassigned/i;
		$state = 'jbod'
			if !defined($array) && ( $type =~ /HBA/i || ( $fields->{'Drive exposed to OS'} // '' ) =~ /\Atrue/i );
	}
	my @model     = split( ' ', $fields->{Model} // '' );
	my $vendor    = @model > 1 ? shift(@model) : undef;
	my $interface = $fields->{'Interface Type'} // '';
	my @volumes   = ( $type =~ /spare/i || !defined($array) ) ? () : @{ $array_volumes->{$array} // [] };
	my ( $port, $box, $bay ) = split( /:/, $slot );

	return {
		slot      => $slot,
		vendor    => $vendor,
		model     => ( @model ? join( ' ', @model ) : undef ),
		serial    => $fields->{'Serial Number'},
		firmware  => $fields->{'Firmware Revision'},
		size      => System::InvAndConf::Util::size_bytes( $fields->{Size}, base => 1000 ),
		media     => ( $interface =~ /solid state|ssd|nvme/i ? 'ssd' : $interface ne '' ? 'hdd' : undef ),
		interface => ( $interface =~ /(SAS|SATA|NVMe)/i ? lc($1) : undef ),
		wwn       => System::InvAndConf::Storage::Inventory::RAID::wwn( $fields->{WWID} ),
		state     => $state,
		status    => $status,
		volumes   => join( ',', sort { $a <=> $b } @volumes ),
		raw       => {
			connector => $fields->{Port} // $port,
			box       => ( ( $fields->{Box} // $box // '' ) =~ /\A([0-9]+)\z/ ? $1 + 0 : undef ),
			bay       => ( ( $fields->{Bay} // $bay // '' ) =~ /\A([0-9]+)\z/ ? $1 + 0 : undef ),
		},
	};
} ## end sub disk_item

1;
