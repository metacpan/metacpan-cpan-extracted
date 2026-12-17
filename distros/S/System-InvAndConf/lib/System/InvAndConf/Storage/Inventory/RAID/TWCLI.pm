package System::InvAndConf::Storage::Inventory::RAID::TWCLI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::TWCLI - 3ware controllers, later sold by LSI and Avago, via tw_cli

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where tw_cli may be, in order.
our @COMMANDS = qw(tw_cli tw_cli.x86_64 tw-cli);

# The drivers of 3ware cards, for matching the OS's controllers to
# tw_cli's.
our @DRIVERS = qw(3w-9xxx 3w-sas 3w-xxxx twa tws);

# Unit statuses to volume states, where the words do not say.
our %UNIT_STATES = (
	OK               => 'optimal',
	VERIFYING        => 'optimal',
	'VERIFY-PAUSED'  => 'optimal',
	DEGRADED         => 'degraded',
	REBUILDING       => 'rebuilding',
	'REBUILD-PAUSED' => 'rebuilding',
	RECOVERY         => 'rebuilding',
	INOPERABLE       => 'failed',
);

# Port statuses to disk states.
our %PORT_STATES = (
	OK              => 'ok',
	VERIFYING       => 'ok',
	INITIALIZING    => 'ok',
	REBUILDING      => 'rebuilding',
	DEGRADED        => 'failed',
	'ECC-ERROR'     => 'failed',
	'DEVICE-ERROR'  => 'failed',
	OFFLINE         => 'failed',
	'SMART-FAILURE' => 'predictive_failure',
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::TWCLI;

    my $found = System::InvAndConf::Storage::Inventory::RAID::TWCLI->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads a 3ware card, on C<3w-9xxx>, C<3w-sas>, or C<3w-xxxx> on Linux,
or C<twa> or C<tws> on FreeBSD, via C<tw_cli>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. C<tw_cli show> lists the controllers,
such as C<c0> and C<c2>, with their BBU, C<tw_cli /cN show all> gives
one's serial, firmware, memory, units, and ports, and
C</cN/pN show all> each port's disk's serial, firmware, and WWN.

tw_cli gives no PCI address, so its controllers, in order, are taken as
the OS's, in PCI address order, see
L<System::InvAndConf::Storage::Inventory::RAID/family_position>, only if there are as many
of each.

Units, C<uN>, are the volumes, numbered as tw_cli does, from 0. A
C<SPARE> unit is a hot spare and a C<JBOD> unit a disk passed through,
so neither is a volume, their disks being C<spare> and C<jbod>. The
rebuild and verify percentage columns are left out. A C<W> in the
cache column, or C<ON> on older cards, is C<write_back>. Ports with
nothing in them are left out. Unit N is SCSI target N on channel 0 on
Linux, or on the first CAM bus on FreeBSD.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if tw_cli is not
installed, or its controllers can not be matched to the OS's.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my $list = $opts{cache}{TWCLI} //=
		parse_list( System::InvAndConf::Storage::Inventory::RAID::command_output( $command, 'show' ) );
	my ( $position, $count )
		= System::InvAndConf::Storage::Inventory::RAID::family_position( $opts{controller}, $opts{collected},
			@DRIVERS );
	return undef if @{$list} != $count;
	my $listed = $list->[$position];

	my $name = $listed->{name};
	my $found
		= parse_show_all(
			System::InvAndConf::Storage::Inventory::RAID::command_output( $command, '/' . $name, 'show', 'all' ),
			$name );
	$found->{controller}{tool} = basename($command);
	$found->{controller}{model} //= $listed->{model};
	$found->{controller}{battery_status} = $listed->{bbu};

	foreach my $disk ( @{ $found->{disks} } ) {
		my $detail = parse_port(
			System::InvAndConf::Storage::Inventory::RAID::command_output(
				$command, '/' . $name . '/' . $disk->{slot},
				'show',   'all'
			)
		);
		$disk->{serial}   //= $detail->{Serial};
		$disk->{firmware} //= $detail->{'Firmware Version'};
		$disk->{wwn} = System::InvAndConf::Storage::Inventory::RAID::wwn( $detail->{WWN} );
		$disk->{interface} //= ( ( $detail->{'Drive Type'} // '' ) =~ /\A(SAS|SATA)\b/i ? lc($1) : undef );
	} ## end foreach my $disk ( @{ $found->{disks} } )
	foreach my $volume ( @{ $found->{volumes} } ) {
		$volume->{device}
			= ( $opts{os} // '' ) eq 'linux'
			? System::InvAndConf::Storage::Inventory::RAID::linux_scsi_disk( $opts{controller}, 0, $volume->{volume} )
			: System::InvAndConf::Storage::Inventory::RAID::freebsd_cam_disk( $opts{controller}, $opts{cache}, 0,
				$volume->{volume} );
	}

	return $found;
} ## end sub query

=head2 parse_list

Parses C<tw_cli show>, lines such as
C<c2    9690SA-8I    6         6        2       0       1       1      Charging>,
the controller, model, ports, drives, units, units not optimal, rebuild
and verify rates, and BBU. Returns an array ref of hash refs of C<name>,
C<model>, and C<bbu>, the BBU's status, C<-> if it has none, sorted by
controller number.

    parse_list($text);    # [ { name => 'c2', model => '9690SA-8I', bbu => 'Charging' } ]

=cut

sub parse_list {
	my ($text) = @_;

	my @controllers;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*(c[0-9]+)\s+(\S+)(?:\s+\S+){6}\s+(\S+)\s*\z/;
		push( @controllers, { name => $1, model => $2, bbu => $3 } );
	}

	return [ sort { substr( $a->{name}, 1 ) <=> substr( $b->{name}, 1 ) } @controllers ];
} ## end sub parse_list

=head2 parse_show_all

Parses C<tw_cli /cN show all>, which has three parts...

- labels :: C</cN Label = value> lines, of which C<Model>,
C<Serial Number>, C<Firmware Version>, and C<Available Memory> are
used.

- units :: The unit table, lines such as
C<u1    RAID-5    OK             -       -       64K     2793.94   Ri     ON>,
older cards having one column fewer.

- ports :: The port table. Either C<VPort> lines, such as
C<p0    OK             u0   298.09 GB SATA  0   -            ST3320613AS>,
of status, unit, size, interface, phy, enclosure slot, and model, or on
older cards C<Port> lines, such as
C<p0     OK               u0     465.76 GB   976773168     WD-WCAS81234567>,
of status, unit, size, blocks, and serial.

- text :: The output.

- name :: The controller, such as C<c2>.

Returns a hash ref of C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>, disks being by port, such as C<p0>.

    my $found = parse_show_all( $text, 'c2' );

=cut

sub parse_show_all {
	my ( $text, $name ) = @_;

	my %fields;
	my ( @units, @ports );
	my $ports_kind;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ m{\A/\Q$name\E\s+(.*?)\s+=\s*(.*?)\s*\z} ) {
			$fields{$1} //= $2;
		} elsif ( $line =~ /\A\s*(V?Port)\s+Status/ ) {
			$ports_kind = $1;
		} elsif ( $line =~ /\A\s*u([0-9]+)\s+(\S+)\s+(\S+)(?:\s+\S+){2,3}?\s+([0-9.]+)\s+(\S+)/ ) {
			push( @units, { number => $1 + 0, type => $2, status => $3, size => $4, cache => $5 } );
		} elsif ( $line =~ /\A\s*p([0-9]+)\s+(\S+)\s+(\S+)\s+([0-9.]+\s*[KMGT]B)\s+(.*?)\s*\z/ ) {
			my %port = ( number => $1 + 0, status => $2, unit => $3, size => $4 );
			my @rest = split( ' ', $5 );
			if ( ( $ports_kind // 'VPort' ) eq 'VPort' ) {
				@port{qw(interface phy slot)} = splice( @rest, 0, 3 );
				$port{model} = join( ' ', @rest );
			} else {
				@port{qw(blocks serial)} = @rest;
			}
			push( @ports, \%port );
		} ## end elsif ( $line =~ /\A\s*p([0-9]+)\s+(\S+)\s+(\S+)\s+([0-9.]+\s*[KMGT]B)\s+(.*?)\s*\z/)
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	my %unit_types = map { 'u' . $_->{number} => uc( $_->{type} ) } @units;
	my @volumes;
	foreach my $unit (@units) {
		next if $unit->{type} =~ /\A(?:SPARE|JBOD)\z/i;
		my $status = $unit->{status};
		push(
			@volumes,
			{
				volume => $unit->{number},
				level  => (
					$unit->{type} =~ /\ASINGLE\z/i
					? 'single'
					: System::InvAndConf::Storage::Inventory::RAID::raid_level( $unit->{type} )
				),
				size  => System::InvAndConf::Util::size_bytes( $unit->{size} . ' GB' ),
				state => $UNIT_STATES{ uc($status) }
					// System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
				status       => $status,
				cache_policy => ( $unit->{cache} =~ /W|\AON\z/i ? 'write_back' : 'write_through' ),
				raw          => { type => $unit->{type} },
			}
		);
	} ## end foreach my $unit (@units)

	my @disks;
	foreach my $port (@ports) {
		next if $port->{status} =~ /\ANOT-PRESENT\z/i && $port->{unit} eq '-';
		my $type  = $unit_types{ $port->{unit} } // '';
		my $state = $PORT_STATES{ uc( $port->{status} ) }
			// System::InvAndConf::Storage::Inventory::RAID::disk_state( $port->{status} );
		$state = 'failed' if $port->{status} =~ /\ANOT-PRESENT\z/i;
		my $in_volume = $port->{unit} =~ /\Au[0-9]+\z/ && $type !~ /\A(?:SPARE|JBOD)\z/;
		if ( $state eq 'ok' ) {
			$state = 'spare'        if $type eq 'SPARE';
			$state = 'jbod'         if $type eq 'JBOD';
			$state = 'unconfigured' if $port->{unit} eq '-';
		}
		push(
			@disks,
			{
				slot      => 'p' . $port->{number},
				model     => ( defined( $port->{model} ) && $port->{model} ne '' ? $port->{model} : undef ),
				serial    => $port->{serial},
				size      => System::InvAndConf::Util::size_bytes( $port->{size} ),
				interface => ( ( $port->{interface} // '' ) =~ /\A(SAS|SATA)\z/i ? lc($1) : undef ),
				state     => $state,
				status    => $port->{status},
				volumes   => ( $in_volume ? substr( $port->{unit}, 1 ) + 0 : '' ),
				raw       => {
					port           => $port->{number},
					enclosure_slot => ( defined( $port->{slot} ) && $port->{slot} ne '-' ? $port->{slot} : undef ),
				},
			}
		);
	} ## end foreach my $port (@ports)

	my %raw;
	$raw{bios_version} = $fields{'Bios Version'} if defined( $fields{'Bios Version'} );

	return {
		controller => {
			model      => $fields{Model},
			serial     => $fields{'Serial Number'},
			firmware   => $fields{'Firmware Version'},
			cache_size => System::InvAndConf::Util::size_bytes( $fields{'Available Memory'} ),
			raw        => \%raw,
		},
		volumes => \@volumes,
		disks   => \@disks,
	};
} ## end sub parse_show_all

=head2 parse_port

Parses C<tw_cli /cN/pN show all>, its C</cN/pN Label = value> lines,
such as C</c2/p0 Serial = 9SZ12345>. Returns a hash ref of labels to
values.

    parse_port($text);    # { Status => 'OK', Model => 'ST3320613AS', Serial => '9SZ12345', ... }

=cut

sub parse_port {
	my ($text) = @_;

	my %fields;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ m{\A/c[0-9]+/p[0-9]+\s+(.*?)\s+=\s*(.*?)\s*\z};
		$fields{$1} //= $2;
	}

	return \%fields;
} ## end sub parse_port

1;
