package Monitoring::Sneck::Checks::mfiutil;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::mfiutil - checks LSI/Broadcom MegaRAID volumes, drives, and batteries through mfiutil

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# mfiutil. Set by tests.
our $MFIUTIL = '/usr/sbin/mfiutil';

# Where the controller devices are. Set by tests.
our $DEV = '/dev';

# Volume states, as mfiutil names them, and how bad each is. LSTATE 0x.. ones it has no name for are
# CRITICAL.
our %VOLUME_STATES = (
	'OPTIMAL'            => 'OK',
	'PARTIALLY DEGRADED' => 'CRITICAL',
	'DEGRADED'           => 'CRITICAL',
	'OFFLINE'            => 'CRITICAL',
);

# Drive states, as mfiutil names them, and how bad each is. PSTATE 0x.. ones it has no name for are
# WARNING.
our %DRIVE_STATES = (
	'ONLINE'            => 'OK',
	'HOT SPARE'         => 'OK',
	'UNCONFIGURED GOOD' => 'OK',
	'JBOD'              => 'OK',
	'REBUILD'           => 'WARNING',
	'COPYBACK'          => 'WARNING',
	'UNCONFIGURED BAD'  => 'CRITICAL',
	'OFFLINE'           => 'CRITICAL',
	'FAILED'            => 'CRITICAL',
);

# Battery status flags that are trouble. The rest, CHARGING, DISCHARGING, LEARN_CYCLE_REQUESTED, and
# LEARN_CYCLE_ACTIVE, are the battery doing its job.
our %BATTERY_PROBLEMS
	= map { $_ => 1 }
	( 'PACK_MISSING', 'VOLTAGE_LOW', 'TEMPERATURE_HIGH', 'LEARN_CYCLE_FAIL', 'LEARN_CYCLE_TIMEOUT',
		'I2C_ERROR_DETECT' );

=head1 SYNOPSIS

    mfi|perl:mfiutil
    mfi_no_bbu|perl:mfiutil -r -B
    mfi_left_bad|perl:mfiutil -x '^mfi0 E1:S7\z'

=head1 DESCRIPTION

Checks the volumes, drives, and battery of each LSI/Broadcom MegaRAID
controller, those of the mfi(4) and mrsas(4) drivers, as /dev/mfiN and
/dev/mrsasN, through mfiutil show volumes, show drives, and show
battery. mfiutil has no libxo output, so its text is read. It needs to
be run as root.

- CRITICAL :: A volume DEGRADED, PARTIALLY DEGRADED, OFFLINE, or in a
state mfiutil has no name for. A drive FAILED, OFFLINE, or
UNCONFIGURED BAD.

- WARNING :: A drive in REBUILD or COPYBACK, foreign, or in a state
mfiutil has no name for. A battery with PACK_MISSING, VOLTAGE_LOW,
TEMPERATURE_HIGH, LEARN_CYCLE_FAIL, LEARN_CYCLE_TIMEOUT, or
I2C_ERROR_DETECT, or a bad state of health, unless --ignore-battery is
given. No controllers, with --required.

- UNKNOWN :: Not being FreeBSD, or mfiutil failing, as when not root.

- OK :: Everything else, including no controllers, and controllers with
no battery, so the same check can go everywhere.

Volumes are named by their controller and name, such as
"mfi0 mfid0", and drives by their controller and enclosure and slot,
such as "mfi0 E1:S3".

The status line names each volume, drive, or battery that is not OK.
A line for each controller follows it, with its volumes and drives by
state, and its battery.

=head1 OPTIONS

- -x, --exclude :: A regex for volumes and drives to leave out. May be
given more than once.

- -B, --ignore-battery :: Do not check batteries.

- -r, --required :: WARNING if there are no controllers.

=cut

sub option_spec { return ( 'exclude|x=s@', 'ignore-battery|B', 'required|r' ) }

# Returns a problem for each --exclude that is not a valid regex, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $regex ( @{ $options->{exclude} // [] } ) {
		push( @problems, '--exclude "' . $regex . '" is not a valid regex' ) if !eval { qr/$regex/; 1 };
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

	# mfiN and mrsasN, not the mfidN and mfisyspdN disks
	my @controllers;
	if ( opendir( my $dh, $DEV ) ) {
		@controllers = sort( grep { /\A(?:mfi|mrsas)[0-9]+\z/ } readdir($dh) );
	}
	if ( !defined( $controllers[0] ) ) {
		return $self->finish( $self->opt('required') ? $self->WARNING : $self->OK, 'no MegaRAID controllers' );
	}

	my %severity = ( OK => $self->OK, WARNING => $self->WARNING, CRITICAL => $self->CRITICAL );
	my @excludes = @{ $self->opt('exclude') // [] };
	my @codes;
	my @problems;
	my @controller_lines;
	foreach my $controller (@controllers) {
		my %output;
		foreach my $what ( 'volumes', 'drives', ( $self->opt('ignore-battery') ? () : 'battery' ) ) {
			my ( $exit, $output ) = $self->run_command( $MFIUTIL, '-D', $DEV . '/' . $controller, 'show', $what );
			if ($exit) {
				my ($complaint) = $output =~ /^mfiutil: (.*)$/m;
				die( $controller . ' show ' . $what . ', ' . ( $complaint // 'exited ' . $exit ) . "\n" );
			}
			$output{$what} = $output;
		}

		my %volume_counts;
		my $volume_count = 0;
		foreach my $line ( split( /\n/, $output{volumes} ) ) {
			# such as "mfid0 (  931G) RAID-1      64K OPTIMAL Enabled  <system>"
			my ( $volume, $state )
				= $line
				=~ /\A\s*(\S+)\s+\(\s*[^)]*\)\s.*?\b(OPTIMAL|PARTIALLY DEGRADED|DEGRADED|OFFLINE|LSTATE 0x[0-9a-fA-F]+)\b/
				or next;
			my $name = $controller . ' ' . $volume;
			next if grep { $name =~ /$_/ } @excludes;
			$volume_count++;
			$volume_counts{$state}++;
			my $code = $severity{ $VOLUME_STATES{$state} // 'CRITICAL' };
			if ( $code != $self->OK ) {
				push( @codes,    $code );
				push( @problems, $name . ' ' . $state );
			}
		} ## end foreach my $line ( split( /\n/, $output{volumes...}))

		my %drive_counts;
		my $drive_count = 0;
		foreach my $line ( split( /\n/, $output{drives} ) ) {
			# such as " 4 (  932G) ONLINE <WDC WD1003FBYZ-0 1V01 serial=WD-XYZ> SATA E1:S3"
			my ( $state, $foreign )
				= $line
				=~ /\A\s*\S+\s+\(\s*[^)]*\)\s+(UNCONFIGURED GOOD|UNCONFIGURED BAD|HOT SPARE|OFFLINE|FAILED|REBUILD|ONLINE|COPYBACK|JBOD|PSTATE 0x[0-9a-fA-F]+)( \(FOREIGN\))?/
				or next;
			my ($location) = $line =~ /(\S+)\s*\z/;
			my $name = $controller . ' ' . $location;
			next if grep { $name =~ /$_/ } @excludes;
			$drive_count++;
			$drive_counts{$state}++;
			my $code = $severity{ $DRIVE_STATES{$state} // 'WARNING' };
			$code = $self->worst( $code, $self->WARNING ) if $foreign;

			if ( $code != $self->OK ) {
				push( @codes,    $code );
				push( @problems, $name . ' ' . $state . ( $foreign // '' ) );
			}
		} ## end foreach my $line ( split( /\n/, $output{drives}...))

		my $battery = 'battery not checked';
		if ( defined( $output{battery} ) ) {
			my @battery_problems;
			if ( $output{battery} =~ /No battery present/ ) {
				$battery = 'no battery';
			} else {
				my ($status) = $output{battery} =~ /^\s*Status:\s*(.*?)\s*$/m;
				$status //= 'unknown';
				push( @battery_problems, grep { $BATTERY_PROBLEMS{$_} } split( /,\s*/, $status ) );
				push( @battery_problems, 'state of health bad' ) if $output{battery} =~ /^\s*State of Health:\s*bad/m;
				$battery = 'battery ' . $status;
			}
			if ( defined( $battery_problems[0] ) ) {
				push( @codes,    $self->WARNING );
				push( @problems, $controller . ' battery ' . join( ', ', @battery_problems ) );
			}
		} ## end if ( defined( $output{battery} ) )

		my $by_state = sub {
			my ($counts) = @_;
			return join( ', ', map { $counts->{$_} . ' ' . $_ } sort( keys( %{$counts} ) ) );
		};
		push( @controller_lines,
				  $controller . ', '
				. $volume_count
				. ' volumes'
				. ( $volume_count ? ' ' . $by_state->( \%volume_counts ) : '' ) . ', '
				. $drive_count
				. ' drives'
				. ( $drive_count ? ' ' . $by_state->( \%drive_counts ) : '' ) . ', '
				. $battery );
	} ## end foreach my $controller (@controllers)

	my $message = scalar(@controllers) . ' controller' . ( @controllers == 1 ? '' : 's' );
	$message = $message . ', ' . join( ', ', @problems ) if defined( $problems[0] );

	return $self->finish( $self->worst( $self->OK, @codes ), $message, @controller_lines );
} ## end sub check

1;
