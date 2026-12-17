package System::InvAndConf::Storage::Inventory::RAID::SmartArray;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                      qw(-no_match_vars);
use File::Basename                               qw(basename dirname);
use System::InvAndConf::Util                     qw();
use System::InvAndConf::Storage::Inventory::RAID qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::RAID::SmartArray - HP and HPE Smart Array controllers, via cciss_vol_status

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The tool, from https://cciss.sourceforge.net/ .
our $TOOL = 'cciss_vol_status';

# Disk statuses of more than one word, which the end of a disk line is
# checked for before taking its last word.
our @MULTI_WORD_STATUSES = ( 'predictive failure', 'not present', 'pre-failure warning' );

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::RAID::SmartArray;

    my $found = System::InvAndConf::Storage::Inventory::RAID::SmartArray->query( controller => $controller, os => 'freebsd', cache => {} );

=head1 DESCRIPTION

Reads a Smart Array via C<cciss_vol_status -V -u DEVICE>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>. C<-u> lets it read boards newer than
its list of known ones. That is safe here, as only controllers the
C<hpsa> or C<ciss> driver has are read, never every SCSI device, as
blind probing does.

It is also the last tool tried for C<smartpqi>, the driver of HPE Gen10
and later SR cards, as on FreeBSD neither ssacli nor arcconf reads
them. On C<smartpqi>, finding no device or getting nothing back is taken
as not seeing the card, rather than failing.

The device is, on FreeBSD, C</dev/cissN> or C</dev/smartpqiN>, after
the controller, and on
Linux, the SCSI generic node of the controller's own device, the one
of type 12, RAID, under its SCSI host. The old C<cciss> block driver,
gone since Linux 4.14, is not handled.

cciss_vol_status exits non-zero when a volume is not OK, so its output
is used whatever it exits with, as long as there is some.

On FreeBSD it names volumes after the controller, so their disks are
found as volume N at target N on the C<ciss> controller's first CAM
bus, see L<System::InvAndConf::Storage::Inventory::RAID/freebsd_cam_disk>.

=head1 METHODS

=head2 query

See L<System::InvAndConf::Storage::Inventory::RAID/Tools>. Returns undef
if cciss_vol_status is not installed. Dies if no device can be found for
the controller, or cciss_vol_status gives nothing, except on
C<smartpqi>, where those return undef, as above.

=cut

sub query {
	my ( $class, %opts ) = @_;

	return undef if !defined( System::InvAndConf::Util::find_in_path($TOOL) );
	# smartpqi is tried last, after tools that are known to read it, so
	# cciss_vol_status failing there is not seeing it, not a failure.
	my $last_try = ( $opts{controller}{driver} // '' ) eq 'smartpqi';
	my $device   = device( $opts{controller}, $opts{os} );
	if ( !defined($device) ) {
		return undef if $last_try;
		die( 'no ' . $TOOL . ' device found for ' . ( $opts{controller}{name} // '?' ) . "\n" );
	}
	my ($output) = System::InvAndConf::Util::run_command_status( $TOOL, '-V', '-u', $device );
	if ( !defined($output) || $output !~ /\S/ ) {
		return undef if $last_try;
		die( $TOOL . ' gave nothing for ' . $device . "\n" );
	}

	my $found = parse_cciss_vol_status( $output, $device );
	return undef if $last_try && !@{ $found->{volumes} } && !defined( $found->{controller}{model} );
	if ( ( $opts{os} // '' ) eq 'freebsd' && ( $opts{controller}{driver} // '' ) eq 'ciss' ) {
		foreach my $volume ( @{ $found->{volumes} } ) {
			$volume->{device} //=
				System::InvAndConf::Storage::Inventory::RAID::freebsd_cam_disk( $opts{controller}, $opts{cache}, 0,
					$volume->{volume} );
		}
	}

	return $found;
} ## end sub query

=head2 device

Returns the device to point cciss_vol_status at for a storage
controller item, or undef if none is found.

- controller :: The storage controller item, with C<name> and on
Linux C<raw.hosts>.

- os :: C<linux> or C<freebsd>.

    device( { name => 'ciss0', driver => 'ciss' }, 'freebsd' );    # '/dev/ciss0'
    device( { name => 'host2', raw => { hosts => ['host2'] } }, 'linux' );    # '/dev/sg2'

=cut

sub device {
	my ( $controller, $os ) = @_;

	if ( $os eq 'freebsd' ) {
		my $device = '/dev/' . ( $controller->{name} // '' );
		return -e System::InvAndConf::Util::root_path($device) ? $device : undef;
	}

	my @hosts = @{ ( $controller->{raw} // {} )->{hosts} // [] };
	@hosts = ( $controller->{name} ) if !@hosts && defined( $controller->{name} );
	foreach my $host (@hosts) {
		my $host_dir = System::InvAndConf::Util::root_path( '/sys/class/scsi_host/' . $host . '/device' );
		foreach my $type_file ( sort( glob( $host_dir . '/target*/*/type' ) ) ) {
			next if ( System::InvAndConf::Util::read_text($type_file) // '' ) ne '12';
			my ($generic) = glob( dirname($type_file) . '/scsi_generic/sg*' );
			return '/dev/' . basename($generic) if defined($generic);
		}
	}

	return undef;
} ## end sub device

=head2 parse_cciss_vol_status

Parses C<cciss_vol_status -V> output.

- text :: The output.

- device :: The device it was run on, as a volume shown as that device
has no OS disk of its own.

The C<Label: value> lines before the first volume are the controller's,
C<Controller> giving the model, C<Running firmware> the firmware, a
label of controller and status the status, of cache and status the
cache status, of cache and size the cache size, and of battery or
capacitor and status the battery status. The rest go in C<raw>, with
their labels lower cased and spaces as underscores.

A volume line looks like
C</dev/sda: (Smart Array P420i) RAID 1 Volume 0 status: OK.>, the
status running to the first full stop, and C<spare drive> sentences
after it giving the spare. A disk line looks like
C<connector 1I box 1 bay 2  HP  EG0300FBDBR  KFX12345  HPD9  OK>,
vendor, model, serial, firmware, and status, the model being what is
left once the rest are taken from either end. A disk listed under a
volume is in that volume. A slot listed twice, as a failed disk and its
replacement, is kept once, as first seen.

Returns a hash ref of C<controller>, C<volumes>, and C<disks>, see
L<System::InvAndConf::Storage::Inventory::RAID/Tools>.

    my $found = parse_cciss_vol_status( $text, '/dev/sg2' );

=cut

sub parse_cciss_vol_status {
	my ( $text, $device ) = @_;

	my %controller = ( tool => $TOOL, raw => {} );
	my @volumes;
	my %disks;
	my @disk_order;
	my $volume;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A\s*(\S+):\s+\((.*?)\)\s+RAID\s+(\S+)\s+Volume\s+([0-9]+)\s+status:\s*(.*?)\s*\z/ ) {
			my ( $volume_device, $board, $level, $number, $said ) = ( $1, $2, $3, $4, $5 );
			$controller{model} //= $board;
			my $status = $said;
			$status =~ s/\..*\z//s;
			$status =~ s/\s+\z//;
			my $spare = 'none';
			$spare  = 'designated' if $said =~ /spare drive[^.]*designated/i;
			$spare  = 'active'     if $said =~ /spare drive[^.]*(?:activated|rebuilding|in use)/i;
			$volume = {
				volume => $number + 0,
				device =>
					( $volume_device eq $device || $volume_device !~ m{\A/dev/} ? undef : basename($volume_device) ),
				level  => $level,
				state  => System::InvAndConf::Storage::Inventory::RAID::volume_state($status),
				status => $status,
				spare  => $spare,
			};
			push( @volumes, $volume );
			next;
		} ## end if ( $line =~ /\A\s*(\S+):\s+\((.*?)\)\s+RAID\s+(\S+)\s+Volume\s+([0-9]+)\s+status:\s*(.*?)\s*\z/)

		if ( $line =~ /\A\s*connector\s+(\S+)\s+box\s+([0-9]+)\s+bay\s+([0-9]+)\s*(.*?)\s*\z/i ) {
			my ( $connector, $box, $bay, $rest ) = ( $1, $2, $3, $4 );
			my $slot = $connector . ':' . $box . ':' . $bay;
			if ( !defined( $disks{$slot} ) ) {
				$disks{$slot} = {
					slot    => $slot,
					volumes => {},
					raw     => { connector => $connector, box => $box + 0, bay => $bay + 0 },
					%{ _disk_fields($rest) }
				};
				push( @disk_order, $slot );
			}
			$disks{$slot}{volumes}{ $volume->{volume} } = 1 if defined($volume);
			next;
		} ## end if ( $line =~ /\A\s*connector\s+(\S+)\s+box\s+([0-9]+)\s+bay\s+([0-9]+)\s*(.*?)\s*\z/i)

		next if defined($volume);
		next if $line !~ /\A\s*([A-Za-z][A-Za-z \/-]*?)\s*:\s*(.*?)\s*\z/;
		my ( $label, $value ) = ( $1, $2 );
		my $lower = lc($label);
		if ( $lower eq 'controller' ) {
			$controller{model} = $value;
		} elsif ( $lower eq 'running firmware' ) {
			$controller{firmware} = $value;
		} elsif ( $lower =~ /batter|capacitor/ && $lower =~ /status/ ) {
			$controller{battery_status} = $value;
		} elsif ( $lower =~ /cache/ && $lower =~ /size/ ) {
			$controller{cache_size} = System::InvAndConf::Util::size_bytes($value);
		} elsif ( $lower =~ /cache/ && $lower =~ /status/ ) {
			$controller{cache_status} = $value;
		} elsif ( $lower =~ /controller/ && $lower =~ /status/ ) {
			$controller{status} = $value;
		} else {
			( my $key = $lower ) =~ s/[\s\/-]+/_/g;
			$controller{raw}{$key} = $value;
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	my @disks;
	foreach my $slot (@disk_order) {
		my $disk = $disks{$slot};
		$disk->{volumes} = join( ',', sort { $a <=> $b } keys( %{ $disk->{volumes} } ) );
		push( @disks, $disk );
	}

	return { controller => \%controller, volumes => \@volumes, disks => \@disks };
} ## end sub parse_cciss_vol_status

# _disk_fields
#
# Splits what follows the bay on a disk line into its fields, taking the
# vendor from the front, and the status, firmware, and serial from the
# back, the model being what is left, as it may hold spaces.
#
# Args...
#   - rest :: Such as 'HP      EG0300FBDBR       KFX12345     HPD9 OK'.
#
# Returns a hash ref of vendor, model, serial, firmware, status, and
# state, those not there undef, the state 'other' then.
#
# Example...
#   _disk_fields('HP EG0300FBDBR KFX12345 HPD9 Predictive Failure');
#   # { vendor => 'HP', model => 'EG0300FBDBR', serial => 'KFX12345', firmware => 'HPD9',
#   #   status => 'Predictive Failure', state => 'predictive_failure' }
sub _disk_fields {
	my ($rest) = @_;

	my %fields = map { $_ => undef } qw(vendor model serial firmware status);
	my @words  = split( /\s+/, $rest // '' );
	if ( @words >= 5 ) {
		my $status;
		foreach my $phrase (@MULTI_WORD_STATUSES) {
			my $count = scalar( split( /\s+/, $phrase ) );
			next if @words < 4 + $count;
			my $end = join( ' ', @words[ -$count .. -1 ] );
			next if lc($end) ne $phrase;
			$status = $end;
			splice( @words, -$count );
			last;
		}
		$status //= pop(@words);
		$fields{status}   = $status;
		$fields{vendor}   = shift(@words);
		$fields{firmware} = pop(@words);
		$fields{serial}   = pop(@words);
		$fields{model}    = join( ' ', @words );
		$fields{model}    = undef if $fields{model} eq '';
	} ## end if ( @words >= 5 )
	$fields{state} = System::InvAndConf::Storage::Inventory::RAID::disk_state( $fields{status} );

	return \%fields;
} ## end sub _disk_fields

1;
