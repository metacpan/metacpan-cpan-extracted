package System::InvAndConf::Storage::Inventory::RAID::Areca;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::Areca - Areca ARC controllers, via cli64

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where Areca's CLI may be, in order, cli64 from Areca, areca-cli from
# FreeBSD's sysutils/areca-cli.
our @COMMANDS = qw(cli64 cli32 areca-cli);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::Areca;

    my $found = System::InvAndConf::Storage::Inventory::RAID::Areca->query( controller => $controller, os => 'linux', cache => {} );

=head1 DESCRIPTION

Reads an Areca ARC controller, on the C<arcmsr> driver, via Areca's
C<cli64>, see L<System::InvAndConf::Storage::Inventory::RAID/Tools>. It runs C<sys info>,
C<hw info>, C<rsf info>, C<vsf info>, C<vsf info vol=N> per volume,
C<disk info>, and C<disk info drv=N> per disk. With more than one
controller each is prefixed with C<curctrl=N>, the OS's Nth, by PCI
address, taken as the CLI's Nth, as it gives no PCI address, see
L<System::InvAndConf::Storage::Inventory::RAID/family_position>.

Disks are in raid sets, and volumes on raid sets, so a disk is in the
volumes of its raid set. Volumes are numbered from 0, where the CLI
numbers them from 1. A volume's OS disk is from its C<Ch/Id/Lun>, the SCSI address
on Linux, or the CAM bus, target, and LUN on FreeBSD.
Percentages, such as a rebuild's or the battery's charge, are left off
so they do not change each read. Sizes are as sold, in powers of 1000.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if the CLI is not
installed, or does not see the controller, C<sys info> giving no
C<Controller Name>.

=cut

sub query {
	my ( $class, %opts ) = @_;

	my $command = System::InvAndConf::Storage::Inventory::RAID::find_tool(@COMMANDS);
	return undef if !defined($command);
	my ( $position, $count )
		= System::InvAndConf::Storage::Inventory::RAID::family_position( $opts{controller}, $opts{collected},
			'arcmsr' );
	my @prefix = $count > 1 ? ( 'curctrl=' . ( $position + 1 ) ) : ();
	my $run    = sub { return System::InvAndConf::Storage::Inventory::RAID::command_output( $command, @prefix, @_ ) };

	my $system = _fields( $run->(qw(sys info)) );
	return undef if !defined( $system->{'Controller Name'} );
	my $hardware = _fields( $run->(qw(hw info)) );
	my $sets     = parse_raid_sets( $run->(qw(rsf info)) );
	my $volumes  = parse_volume_sets( $run->(qw(vsf info)) );
	foreach my $volume ( @{$volumes} ) {
		my $detail = _fields( $run->( 'vsf', 'info', 'vol=' . ( $volume->{volume} + 1 ) ) );
		my $cache  = $detail->{'Cache Mode'} // '';
		$volume->{cache_policy}
			= $cache =~ /write\s*back/i    ? 'write_back'
			: $cache =~ /write\s*through/i ? 'write_through'
			:                                undef;
		$volume->{raw}{stripe_size} = $detail->{'Stripe Size'} if defined( $detail->{'Stripe Size'} );
		next                                                   if !defined( $volume->{raw}{channel} );
		$volume->{device}
			= ( $opts{os} // '' ) eq 'linux'
			? System::InvAndConf::Storage::Inventory::RAID::linux_scsi_disk( $opts{controller},
				@{ $volume->{raw} }{qw(channel id lun)} )
			: System::InvAndConf::Storage::Inventory::RAID::freebsd_cam_disk( $opts{controller}, $opts{cache},
				@{ $volume->{raw} }{qw(channel id lun)} );
	} ## end foreach my $volume ( @{$volumes} )

	my %set_volumes;
	push( @{ $set_volumes{ $_->{raw}{raid_set} // '' } }, $_->{volume} ) foreach @{$volumes};
	my $disks = parse_disks( $run->(qw(disk info)), \%set_volumes );
	foreach my $disk ( @{$disks} ) {
		my $detail = _fields( $run->( 'disk', 'info', 'drv=' . $disk->{raw}{number} ) );
		$disk->{serial}   = _value( $detail->{'Serial Number'} );
		$disk->{firmware} = _value( $detail->{'Firmware Rev.'} );
		my $type = $detail->{'Device Type'} // '';
		$disk->{interface} = $type =~ /\A\s*(SAS|SATA|NVMe)/i ? lc($1) : undef;
		$disk->{wwn}       = System::InvAndConf::Storage::Inventory::RAID::wwn($1) if $type =~ /\(([0-9A-Fa-f]{16})\)/;
	}

	my $battery = $hardware->{'Battery Status'};
	if ( defined($battery) ) {
		$battery =~ s/\s*\(?[0-9.]+%\)?\s*//g;
		$battery = 'Present' if $battery eq '';
	}
	my %raw;
	$raw{boot_rom}  = $system->{'BOOT ROM Version'} if defined( $system->{'BOOT ROM Version'} );
	$raw{raid_sets} = { map { $_->{name} => $_->{state} } @{$sets} };

	return {
		controller => {
			tool           => basename($command),
			model          => $system->{'Controller Name'},
			serial         => $system->{'Serial Number'},
			firmware       => $system->{'Firmware Version'},
			cache_size     => System::InvAndConf::Util::size_bytes( $system->{'System Memory'} ),
			battery_status => $battery,
			raw            => \%raw,
		},
		volumes => $volumes,
		disks   => $disks,
	};
} ## end sub query

=head2 parse_raid_sets

Parses C<rsf info>, lines such as
C< 1  Raid Set # 000      4 8000.0GB    0.0GB   2000.0GB         Normal>,
the number, name, disk count, sizes, and state. Returns an array ref of
hash refs of C<number>, C<name>, and C<state>.

    parse_raid_sets($text);    # [ { number => 1, name => 'Raid Set # 000', state => 'Normal' } ]

=cut

sub parse_raid_sets {
	my ($text) = @_;

	my @sets;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next
			if $line
			!~ /\A\s*([0-9]+)\s+(.+?)\s+[0-9]+\s+[0-9.]+\s*[KMGT]B\s+[0-9.]+\s*[KMGT]B\s+[0-9.]+\s*[KMGT]B\s+(.+?)\s*\z/;
		push( @sets, { number => $1 + 0, name => $2, state => _no_percent($3) } );
	}

	return \@sets;
} ## end sub parse_raid_sets

=head2 parse_volume_sets

Parses C<vsf info>, lines such as
C<  1 ARC-1883-VOL#000 Raid Set # 000  Raid6   4000.0GB 00/00/00   Normal>,
the number, name, raid set, level, capacity, C<Ch/Id/Lun>, and state.
The name and raid set may hold spaces, so are split where the header's
C<Raid Name> starts. C<Normal> is C<optimal>, and percentages, as in
C<Rebuilding(25.3%)>, are left off the status. Returns an array ref of
volumes, numbered from 0, with C<raw> of C<raid_set>, C<channel>,
C<id>, and C<lun>.

    my $volumes = parse_volume_sets($text);

=cut

sub parse_volume_sets {
	my ($text) = @_;

	my @volumes;
	my $raid_name_at;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*#\s+Name\s+Raid Name/ ) {
			$raid_name_at = index( $line, 'Raid Name' );
			next;
		}
		next if !defined($raid_name_at) || $line !~ /\A\s*([0-9]+)\s/ || length($line) <= $raid_name_at;
		my $number = $1;
		my $left   = substr( $line, 0, $raid_name_at );
		my $right  = substr( $line, $raid_name_at );
		next if $right !~ /\A\s*(.+?)\s+(\S+)\s+([0-9.]+\s*[KMGT]B)\s+([0-9]+)\/([0-9]+)\/([0-9]+)\s+(.+?)\s*\z/;
		my ( $set, $level, $size, $channel, $id, $lun, $state ) = ( $1, $2, $3, $4, $5, $6, $7 );
		( my $name = $left ) =~ s/\A\s*[0-9]+\s+//;
		$name =~ s/\s+\z//;
		my $status = _no_percent($state);
		push(
			@volumes,
			{
				volume => $number - 1,
				name   => ( $name eq '' ? undef : $name ),
				level  => System::InvAndConf::Storage::Inventory::RAID::raid_level($level),
				size   => System::InvAndConf::Util::size_bytes( $size, base => 1000 ),
				state  => (
					$status =~ /\Anormal\z/i
					? 'optimal'
					: System::InvAndConf::Storage::Inventory::RAID::volume_state($status)
				),
				status => $status,
				raw    => { raid_set => $set, channel => $channel + 0, id => $id + 0, lun => $lun + 0 },
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@volumes;
} ## end sub parse_volume_sets

=head2 parse_disks

Parses C<disk info>, lines such as
C<  9  02  Slot#1  WDC WD2003FYYS-02W0B0            2000.4GB  Raid Set # 000>,
the number, enclosure, slot, model, capacity, and usage, or on older
cards without enclosures, the number, channel, model, capacity, and
usage. The slot is C<ENCLOSURE:SLOT>, such as C<2:1>, or the channel.
The usage gives the state, a raid set's name being C<ok> and in its
volumes, C<Free> C<unconfigured>, C<HotSpare[...]> C<spare>,
C<Pass Through> C<jbod>, and C<Failed> C<failed>. Empty slots, of usage
C<N.A.>, are left out.

- text :: The output.

- set_volumes :: Hash ref of raid set names to array refs of the
volume numbers on them.

Returns an array ref of disks, without serial, firmware, interface, or
WWN, which C<disk info drv=N> gives, with C<raw> of C<number>,
C<enclosure>, and C<slot>.

    my $disks = parse_disks( $text, { 'Raid Set # 000' => [0] } );

=cut

sub parse_disks {
	my ( $text, $set_volumes ) = @_;

	my @disks;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my ( $number, $enclosure, $bay, $model, $size, $usage );
		if ( $line =~ /\A\s*([0-9]+)\s+([0-9]+)\s+Slot\s*#\s*([0-9]+)\s+(.*?)\s+([0-9.]+\s*[KMGT]B)\s+(.+?)\s*\z/i ) {
			( $number, $enclosure, $bay, $model, $size, $usage ) = ( $1, $2 + 0, $3 + 0, $4, $5, $6 );
		} elsif ( $line =~ /\A\s*([0-9]+)\s+([0-9]+)\s+(.*?)\s+([0-9.]+\s*[KMGT]B)\s+(.+?)\s*\z/ ) {
			( $number, $bay, $model, $size, $usage ) = ( $1, $2 + 0, $3, $4, $5 );
		} else {
			next;
		}
		next if $usage =~ /\AN\.?A\.?\z/i;

		my ( $state, @volumes ) = ('other');
		if    ( $usage =~ /\Afree\z/i )       { $state = 'unconfigured' }
		elsif ( $usage =~ /spare/i )          { $state = 'spare' }
		elsif ( $usage =~ /pass\s*through/i ) { $state = 'jbod' }
		elsif ( $usage =~ /fail/i )           { $state = 'failed' }
		elsif ( $usage =~ /rebuild/i )        { $state = 'rebuilding' }
		elsif ( defined( $set_volumes->{$usage} ) ) {
			$state   = 'ok';
			@volumes = @{ $set_volumes->{$usage} };
		}
		push(
			@disks,
			{
				slot    => ( defined($enclosure) ? $enclosure . ':' . $bay : $bay ),
				model   => _value($model),
				size    => System::InvAndConf::Util::size_bytes( $size, base => 1000 ),
				state   => $state,
				status  => $usage,
				volumes => join( ',', sort { $a <=> $b } @volumes ),
				raw     => { number => $number + 0, enclosure => $enclosure, slot => $bay },
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@disks;
} ## end sub parse_disks

# _no_percent
#
# Leaves a bracketed or bare percentage off a state, as a rebuild's
# changes each read.
#
# Args...
#   - state :: Such as 'Rebuilding(25.3%)'.
#
# Returns the state without it.
#
# Example...
#   _no_percent('Rebuilding(25.3%)');    # 'Rebuilding'
sub _no_percent {
	my ($state) = @_;

	$state =~ s/\s*\(?\s*[0-9.]+\s*%\s*\)?//g;

	return $state;
}

# _value
#
# Returns a value, or undef for nothing or 'N.A.'.
#
# Args...
#   - value :: The value or undef.
#
# Returns the value or undef.
#
# Example...
#   _value('N.A.');    # undef
sub _value {
	my ($value) = @_;

	return undef if !defined($value) || $value eq '' || $value =~ /\AN\.?A\.?\z/i;

	return $value;
}

# _fields
#
# Reads the 'Label : value' lines of the CLI's output, the label being
# followed by spaces then the colon, as in 'Firmware Rev.      : 01.01D02'.
#
# Args...
#   - text :: The text, may be undef.
#
# Returns a hash ref of labels to values, the first of a label kept.
#
# Example...
#   _fields("Controller Name    : ARC-1883\n");    # { 'Controller Name' => 'ARC-1883' }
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
