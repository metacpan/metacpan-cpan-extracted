package System::InvAndConf::Storage::Inventory::RAID::MFI;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::MFI - MegaRAID controllers on FreeBSD, via mfiutil or mrsasutil

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The tool for each driver, both from FreeBSD's base system.
our %COMMANDS = (
	mfi   => 'mfiutil',
	mrsas => 'mrsasutil',
);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::MFI;

    my $found = System::InvAndConf::Storage::Inventory::RAID::MFI->query( controller => $controller, os => 'freebsd', cache => {} );

=head1 DESCRIPTION

Reads a MegaRAID controller on FreeBSD via C<mfiutil> for the C<mfi>
driver or C<mrsasutil> for C<mrsas>, which are the same tool built for
each, see L<System::InvAndConf::Storage::Inventory::RAID/Tools>. The unit is the one in the
controller's name, so C<mfi1> is C<mfiutil -u 1>. It runs
C<show adapter>, C<show battery>, C<show volumes>, C<show drives>, and
C<show config>, the last for which disks are in which volumes.

With C<mfi> the volumes are C<mfidN> disks, which C<show volumes>
names. With C<mrsas> they are CAM disks, C<daN>, which it does not, so
they are found from the ID if it is the target ID, see
L<System::InvAndConf::Storage::Inventory::RAID/megaraid_volume_disk>, else C<device> is
undef. mfiutil does not show a volume's target ID once it
has its disk name, so volumes are numbered in the order listed, which
is that of their target IDs.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef if not on FreeBSD
or the tool is not installed.

=cut

sub query {
	my ( $class, %opts ) = @_;

	return undef if ( $opts{os} // '' ) ne 'freebsd';
	my $driver = $opts{controller}{driver} // '';
	my $command
		= defined( $COMMANDS{$driver} )
		? System::InvAndConf::Storage::Inventory::RAID::find_tool( $COMMANDS{$driver} )
		: undef;
	return undef if !defined($command);
	my ($unit) = ( $opts{controller}{name} // '' ) =~ /([0-9]+)\z/;
	return undef if !defined($unit);

	my %output;
	foreach my $what (qw(adapter volumes drives)) {
		$output{$what}
			= System::InvAndConf::Storage::Inventory::RAID::command_output( $command, '-u', $unit, 'show', $what );
	}
	foreach my $what (qw(battery config)) {
		( $output{$what} ) = System::InvAndConf::Util::run_command_status( $command, '-u', $unit, 'show', $what );
	}
	my $found = parse_all(%output);
	$found->{controller}{tool} = $COMMANDS{$driver};
	if ( $driver ne 'mfi' ) {
		foreach my $volume ( @{ $found->{volumes} } ) {
			my $id = $volume->{raw}{id} // '';
			$volume->{device}
				= $id =~ /\A[0-9]+\z/
				? System::InvAndConf::Storage::Inventory::RAID::megaraid_volume_disk( $opts{controller}, 'freebsd',
					$opts{cache}, $id )
				: undef;
		}
	} ## end if ( $driver ne 'mfi' )

	return $found;
} ## end sub query

=head2 parse_all

Parses the output of one controller's C<show adapter>, C<show battery>,
C<show volumes>, C<show drives>, and C<show config>, passed as those
names, battery and config being allowed to be undef. Returns a hash ref
of C<controller>, C<volumes>, and C<disks>, as for
L<System::InvAndConf::Storage::Inventory::RAID/Tools>.

    my $found = parse_all( adapter => $adapter, battery => $battery, volumes => $volumes, drives => $drives, config => $config );

=cut

sub parse_all {
	my (%output) = @_;

	my $volumes        = parse_volumes( $output{volumes} );
	my $disks          = parse_drives( $output{drives} );
	my %volume_numbers = map { $_->{raw}{id} => $_->{volume} } @{$volumes};
	my $members        = parse_config( $output{config} );
	foreach my $disk ( @{$disks} ) {
		my @numbers = grep { defined($_) } map { $volume_numbers{$_} } @{ $members->{ $disk->{raw}{id} } // [] };
		$disk->{volumes} = join( ',', sort { $a <=> $b } @numbers );
	}

	return {
		controller =>
			{ %{ parse_adapter( $output{adapter} ) }, battery_status => parse_battery( $output{battery} ) },
		volumes => $volumes,
		disks   => $disks,
	};
} ## end sub parse_all

=head2 parse_adapter

Parses C<show adapter>, its C<Product Name>, C<Serial Number>,
C<Firmware>, and C<Onboard Memory>, and C<Battery Backup> into C<raw>.

    parse_adapter($text);
    # { model => 'PERC H710 Mini', serial => '3AL03PM', firmware => '21.3.4-0001', cache_size => 536870912,
    #   raw => { battery_backup => 'present' } }

=cut

sub parse_adapter {
	my ($text) = @_;

	my $fields = _fields($text);
	my %raw;
	$raw{battery_backup} = $fields->{'Battery Backup'} if defined( $fields->{'Battery Backup'} );

	return {
		model      => $fields->{'Product Name'},
		serial     => $fields->{'Serial Number'},
		firmware   => $fields->{Firmware},
		cache_size => System::InvAndConf::Util::size_bytes( $fields->{'Onboard Memory'} ),
		raw        => \%raw,
	};
} ## end sub parse_adapter

=head2 parse_battery

Parses C<show battery>, returning its C<Status>, such as C<normal>, or
undef if there is no battery.

    parse_battery("mfi0: Battery State:\n   Status: normal\n");    # 'normal'

=cut

sub parse_battery {
	my ($text) = @_;

	return undef if !defined($text) || $text =~ /no battery present/i;

	return _fields($text)->{Status};
}

=head2 parse_volumes

Parses C<show volumes>, lines such as
C< mfid0 (  278G) RAID-1      64K OPTIMAL Writes   data>, the disk or
target ID, size, level, stripe, state, cache, and name. The cache
C<Writes> or C<Enabled> is C<write_back>, C<Reads> or C<Disabled>
C<write_through>. Returns an array ref of volumes, with C<raw> of C<id>,
as listed, and C<stripe>.

    my $volumes = parse_volumes($text);

=cut

sub parse_volumes {
	my ($text) = @_;

	my @volumes;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next
			if $line
			!~ /\A\s*(\S+)\s+\(\s*([0-9.]+\s*[KMGTP]?)\)\s+(\S+)\s+(\S+)\s+(PARTIALLY DEGRADED|\S+)\s+(\S+)\s*(.*?)\s*\z/i;
		my ( $id, $size, $level, $stripe, $status, $cache, $name ) = ( $1, $2, $3, $4, $5, $6, $7 );
		push(
			@volumes,
			{
				volume       => scalar(@volumes),
				device       => ( $id =~ /\Amfid[0-9]+\z/ ? $id   : undef ),
				name         => ( $name eq ''             ? undef : $name ),
				level        => System::InvAndConf::Storage::Inventory::RAID::raid_level($level),
				size         => System::InvAndConf::Util::size_bytes($size),
				state        => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
				status       => $status,
				cache_policy => (
					  $cache =~ /\A(?:writes|enabled)\z/i ? 'write_back'
					: $cache =~ /\A(?:reads|disabled)\z/i ? 'write_through'
					:                                       undef
				),
				raw => { id => $id, stripe => $stripe },
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@volumes;
} ## end sub parse_volumes

=head2 parse_drives

Parses C<show drives>, lines such as
C< 0 (  279G) ONLINE <SEAGATE ST9300653SS 0004 serial=6XN59NNF> SAS E1:S0>,
the drive ID, size, state, inquiry, interface, and location, which is
C<E1:S0> or C<enclosure 1, slot 0>. The slot is given as C<E1:S0>. The
inquiry is vendor, model, and firmware for SAS, model and firmware for
SATA, then the serial. Returns an array ref of disks without C<volumes>,
with C<raw> of C<id>, C<enclosure>, and C<slot>.

    my $disks = parse_drives($text);

=cut

sub parse_drives {
	my ($text) = @_;

	my @disks;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([0-9]+)\s+\(\s*([0-9.]+\s*[KMGTP]?)\)\s+(.*?)\s+<(.*?)>\s+(\S+)\s*(.*?)\s*\z/i;
		my ( $id, $size, $status, $inquiry, $interface, $location ) = ( $1, $2, $3, $4, $5, $6 );
		my ( $enclosure, $bay );
		if (   $location =~ /E\s*([0-9]+)\s*:\s*S\s*([0-9]+)/i
			|| $location =~ /enclosure\s+([0-9]+),\s*slot\s+([0-9]+)/i )
		{
			( $enclosure, $bay ) = ( $1, $2 );
		} elsif ( $location =~ /S\s*([0-9]+)/i ) {
			$bay = $1;
		}
		my $serial   = $inquiry =~ s/\s*serial=(\S*)//i ? $1 : undef;
		my @words    = split( ' ', $inquiry );
		my $firmware = @words > 1                            ? pop(@words)   : undef;
		my $vendor   = lc($interface) eq 'sas' && @words > 1 ? shift(@words) : undef;
		push(
			@disks,
			{
				slot => (
					defined($bay)
					? ( defined($enclosure) ? 'E' . $enclosure . ':' : '' ) . 'S' . $bay
					: 'drive ' . $id
				),
				vendor    => $vendor,
				model     => ( @words                            ? join( ' ', @words ) : undef ),
				serial    => ( defined($serial) && $serial ne '' ? $serial             : undef ),
				firmware  => $firmware,
				size      => System::InvAndConf::Util::size_bytes($size),
				interface => ( $interface =~ /\A(sas|sata|nvme)\z/i ? lc($1) : undef ),
				state     => System::InvAndConf::Storage::Inventory::RAID::disk_state($status),
				status    => $status,
				raw       => {
					id        => $id + 0,
					enclosure => ( defined($enclosure) ? $enclosure + 0 : undef ),
					slot      => ( defined($bay)       ? $bay + 0       : undef ),
				},
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@disks;
} ## end sub parse_drives

=head2 parse_config

Parses C<show config> for which drives are in which volumes. Drives are
listed under C<array N of M drives:>, and each C<volume ID (...)> line
is followed by the C<array N> lines it spans. Returns a hash ref of
drive IDs to array refs of volume IDs, as C<show volumes> lists them.

    parse_config($text);    # { 0 => [ 'mfid0' ], 1 => [ 'mfid0' ] }

=cut

sub parse_config {
	my ($text) = @_;

	my %array_drives;
	my %volume_arrays;
	my ( $array, $volume );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*array\s+([0-9]+)\s+of\s+[0-9]+\s+drives/i ) {
			( $array, $volume ) = ( $1, undef );
		} elsif ( $line =~ /\A\s*drive\s+([0-9]+)\s+\(/i && defined($array) ) {
			push( @{ $array_drives{$array} }, $1 + 0 );
		} elsif ( $line =~ /\A\s*volume\s+(\S+)\s+\(/i ) {
			( $array, $volume ) = ( undef, $1 );
		} elsif ( $line =~ /\A\s*array\s+([0-9]+)\s*\z/i && defined($volume) ) {
			push( @{ $volume_arrays{$volume} }, $1 );
		} elsif ( $line =~ /spare/i ) {
			( $array, $volume ) = ( undef, undef );
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	my %members;
	foreach my $volume_id ( sort( keys(%volume_arrays) ) ) {
		foreach my $array_number ( @{ $volume_arrays{$volume_id} } ) {
			push( @{ $members{$_} }, $volume_id ) foreach @{ $array_drives{$array_number} // [] };
		}
	}

	return \%members;
} ## end sub parse_config

# _fields
#
# Reads the 'Label: value' lines of mfiutil output, the label up to the
# first colon, surrounding spaces dropped. Lines with nothing after
# their first colon, such as 'mfi0 Adapter:', are skipped.
#
# Args...
#   - text :: The text, may be undef.
#
# Returns a hash ref of labels to values, the first of a label kept.
#
# Example...
#   _fields("    Product Name: PERC H710 Mini\n");    # { 'Product Name' => 'PERC H710 Mini' }
sub _fields {
	my ($text) = @_;

	my %fields;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*([^:]*?[^:\s])\s*:\s*(\S.*?)\s*\z/;
		$fields{$1} //= $2;
	}

	return \%fields;
} ## end sub _fields

1;
