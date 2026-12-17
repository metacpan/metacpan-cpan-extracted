package Monitoring::Sneck::Checks::mprutil;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::mprutil - checks LSI/Broadcom SAS HBAs through mprutil and mpsutil

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# mprutil and mpsutil, the same program, which goes by the name it is run as for mpr or mps. Set by
# tests.
our %UTILS = ( mpr => '/usr/sbin/mprutil', mps => '/usr/sbin/mpsutil' );

# Where the controller devices are. Set by tests.
our $DEV = '/dev';

=head1 SYNOPSIS

    hba|perl:mprutil
    hba_jbod|perl:mprutil -r -l 4 -d 11 -w 85 -c 95
    hba_expander|perl:mprutil -s

=head1 DESCRIPTION

Checks each LSI/Broadcom SAS HBA of the mpr(4) and mps(4) drivers, as
/dev/mprN and /dev/mpsN, through mprutil or mpsutil show adapter and
show devices. They have no libxo output, so their text is read. They
need to be run as root, or able to open the device.

- CRITICAL :: The temperature over --critical.

- WARNING :: The IOC running slower than Full, as when throttled for
heat. The temperature over --warning. Fewer PHYs with a link than
--links, as when a lane of a wide port is lost. Fewer drives than
--drives. With --full-speed, a PHY linked slower than its max. No
controllers, with --required.

- UNKNOWN :: Not being FreeBSD, or mprutil or mpsutil failing, as when
not root.

- OK :: Everything else, including no controllers, so the same check
can go everywhere.

Drives are the SAS, SATA, and STP targets show devices lists, behind
expanders or not. Expanders and SES processors are not counted.

The PHYs are those of the HBA, not of any expanders. Their max is the
fastest they are set to link at, not what the other end can do, so a
SATA drive of a slower generation plugged straight in links slower
than the max. That is why --full-speed is not on by default. It fits
HBAs cabled to expanders.

The status line has how many controllers, linked PHYs, and drives
there are, then anything wrong. A line for each controller follows it,
with its board, firmware, PCIe link, IOC speed, and temperature. The
temperature is perfdata, in C, as the controller name, such as mps0.

=head1 OPTIONS

- -l, --links :: WARNING if fewer HBA PHYs than this have a link,
summed over every controller.

- -d, --drives :: WARNING if fewer drives than this are attached,
summed over every controller.

- -s, --full-speed :: WARNING if a PHY is linked slower than its max.

- -w, --warning :: Range of degrees C for the controller temperature,
for controllers that report it.

- -c, --critical :: Range of degrees C for the controller temperature,
for controllers that report it.

- -r, --required :: WARNING if there are no controllers.

=cut

sub option_spec {
	return ( 'links|l=s', 'drives|d=s', 'full-speed|s', 'warning|w=s', 'critical|c=s', 'required|r' );
}

sub ranges { return ( 'warning', 'critical' ) }

# Returns a problem for a --links or --drives that is not a whole number, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $name ( 'links', 'drives' ) {
		if ( defined( $options->{$name} ) && $options->{$name} !~ /\A[0-9]+\z/ ) {
			push( @problems, '--' . $name . ' must be a whole number' );
		}
	}

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'freebsd';

	my @controllers;
	if ( opendir( my $dh, $DEV ) ) {
		@controllers = sort( grep { /\Amp[rs][0-9]+\z/ } readdir($dh) );
	}
	if ( !defined( $controllers[0] ) ) {
		return $self->finish( $self->opt('required') ? $self->WARNING : $self->OK, 'no mpr or mps controllers' );
	}

	my @codes;
	my @problems;
	my @controller_lines;
	my $links  = 0;
	my $drives = 0;
	foreach my $controller (@controllers) {
		my ( $driver, $unit ) = $controller =~ /\A(mp[rs])([0-9]+)\z/;
		my %output;
		foreach my $what ( 'adapter', 'devices' ) {
			my ( $exit, $output ) = $self->run_command( $UTILS{$driver}, '-u', $unit, 'show', $what );
			if ($exit) {
				my ($complaint) = $output =~ /^mp[rs]util: (.*)$/m;
				die( $controller . ' show ' . $what . ', ' . ( $complaint // 'exited ' . $exit ) . "\n" );
			}
			$output{$what} = $output;
		}

		# the "Name: value" lines at the top of show adapter
		my %adapter;
		foreach my $line ( split( /\n/, $output{adapter} ) ) {
			$adapter{$1} = $2 if $line =~ /\A\s*([A-Za-z\/ ]+?):\s+(.*?)\s*\z/;
		}

		my $ioc_speed = $adapter{'IOC Speed'} // 'unknown';
		if ( $ioc_speed ne 'Full' ) {
			push( @codes,    $self->WARNING );
			push( @problems, $controller . ' IOC speed ' . $ioc_speed );
		}

		my $temperature = $adapter{Temperature} // 'unknown';
		if ( $temperature =~ /\A(-?[0-9]+) ([CF])\z/ ) {
			my $celsius = $2 eq 'F' ? sprintf( '%.1f', ( $1 - 32 ) * 5 / 9 ) : $1;
			my $code    = $self->threshold_status( $celsius, $self->opt('warning'), $self->opt('critical') );
			push( @codes,    $code );
			push( @problems, $controller . ' temperature ' . $celsius . ' C' ) if $code != $self->OK;
			$self->perfdata(
				label    => $controller,
				value    => $celsius,
				warning  => $self->opt('warning'),
				critical => $self->opt('critical'),
			);
			$temperature = $celsius . ' C';
		} ## end if ( $temperature =~ /\A(-?[0-9]+) ([CF])\z/)

		# PHY rows, "0  0001  0009  N  6.0  1.5  6.0  SAS Initiator", the handles and speed blank when
		# nothing is linked
		my $controller_links = 0;
		foreach my $line ( split( /\n/, $output{adapter} ) ) {
			my ( $phy, $handles, $disabled, $rest )
				= $line =~ /\A([0-9]+)\s+([0-9a-f]{4}\s+[0-9a-f]{4}\s+)?([YN])\s+(.*)/
				or next;
			next if $disabled eq 'Y' || !defined($handles);
			my ( $speed, undef, $max ) = split( ' ', $rest );
			$controller_links++;
			if ( $self->opt('full-speed') && ( $speed !~ /\A[0-9.]+\z/ || $max !~ /\A[0-9.]+\z/ || $speed < $max ) ) {
				push( @codes,    $self->WARNING );
				push( @problems, $controller . ' PHY ' . $phy . ' at ' . $speed . ' of ' . $max );
			}
		} ## end foreach my $line ( split( /\n/, $output{adapter...}))
		$links = $links + $controller_links;

		my $controller_drives = grep { /\s(?:SAS|SATA|STP) Target\s/ } split( /\n/, $output{devices} );
		$drives = $drives + $controller_drives;

		push(
			@controller_lines,
			join( ', ',
				$controller . ' ' . ( $adapter{'Board Name'} // 'unknown' ),
				'firmware ' . ( $adapter{'Firmware Revision'} // 'unknown' ),
				'PCIe ' .     ( $adapter{'PCIe Width/Speed'}  // 'unknown' ),
				'IOC speed ' . $ioc_speed,
				'temperature ' . $temperature,
				$controller_links . ' PHYs linked',
				$controller_drives . ' drives' )
		);
	} ## end foreach my $controller (@controllers)

	if ( defined( $self->opt('links') ) && $links < $self->opt('links') ) {
		push( @codes,    $self->WARNING );
		push( @problems, $links . ' PHYs linked, wanted ' . $self->opt('links') );
	}
	if ( defined( $self->opt('drives') ) && $drives < $self->opt('drives') ) {
		push( @codes,    $self->WARNING );
		push( @problems, $drives . ' drives, wanted ' . $self->opt('drives') );
	}

	my $message = join( ', ',
		scalar(@controllers) . ' controller' . ( @controllers == 1 ? '' : 's' ),
		$links . ' PHYs linked',
		$drives . ' drives', @problems );

	return $self->finish( $self->worst( $self->OK, @codes ), $message, @controller_lines );
} ## end sub check

1;
