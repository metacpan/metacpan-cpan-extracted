package Monitoring::Sneck::Checks::freebsd_sesutil;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::freebsd_sesutil - checks SES enclosures, their slots, fans, power supplies, and sensors

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# sesutil. Set by tests.
our $SESUTIL = '/usr/sbin/sesutil';

# SES element status codes, the low four bits of the first status byte, and what each is. Unsupported
# is what the overall element of each type has. Unknown and Not Available are common on healthy
# backplanes, for fans and power supplies they do not manage, so are OK.
our %STATUS_CODES = (
	0 => 'OK',          # Unsupported
	1 => 'OK',          # OK
	2 => 'CRITICAL',    # Critical
	3 => 'WARNING',     # Noncritical
	4 => 'CRITICAL',    # Unrecoverable
	5 => 'OK',          # Not Installed
	6 => 'OK',          # Unknown
	7 => 'OK',          # Not Available
	8 => 'OK',          # No Access Allowed
);

# The predicted failure bit of the first status byte, set on drive slots by drives that say so.
our $PREDICTED_FAILURE = 0x40;

=head1 SYNOPSIS

    ses|perl:freebsd_sesutil
    ses_jbod|perl:freebsd_sesutil -r -i 10
    ses_no_buzzer|perl:freebsd_sesutil -x 'Buzzer'

=head1 DESCRIPTION

Checks every element of every SES enclosure, as drive slots, fans,
power supplies, temperature and voltage sensors, and SAS expanders,
going by sesutil map --libxo json. sesutil needs to be run as root, or
able to open /dev/ses*.

Each element is judged by its SES status code, not the text sesutil
gives for it.

- Critical, Unrecoverable :: CRITICAL.

- Noncritical, or a drive slot whose drive predicts it will fail ::
WARNING.

- OK, Unsupported, Not Installed, Unknown, Not Available, No Access
Allowed :: OK. Many backplanes say Unknown or Not Available for fans
and power supplies they do not manage.

The enclosure sets the limits for temperatures and voltages, so a
sensor out of them shows as Noncritical or Critical.

Elements are named by their enclosure and description, with the
disk in a drive slot after it, such as "ses0 Slot 03 (da3)" or
"ses0 Power Supply 1".

- CRITICAL :: A Critical or Unrecoverable element.

- WARNING :: A Noncritical element, a predicted drive failure, fewer
drives than --installed, or no enclosures with --required.

- UNKNOWN :: Not being FreeBSD, or sesutil failing or complaining, as
when not root.

- OK :: Everything else, including no enclosures, so the same check
can go everywhere.

The status line names each element that is not OK. A line for each
enclosure follows it, with its name, its element count, and the
drives in it. Temperatures are perfdata, as the enclosure and
description with anything not a word character made _, such as
ses0_Temperature.

=head1 OPTIONS

- -x, --exclude :: A regex for elements to leave out. May be given more
than once.

- -i, --installed :: WARNING if fewer drive slots than this have a drive
in them, as a drive that died or was pulled often shows as Not
Installed.

- -r, --required :: WARNING if there are no enclosures.

=cut

sub option_spec { return ( 'exclude|x=s@', 'installed|i=s', 'required|r' ) }

# Returns a problem for each --exclude that is not a valid regex and for a --installed that is not a
# whole number, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $regex ( @{ $options->{exclude} // [] } ) {
		push( @problems, '--exclude "' . $regex . '" is not a valid regex' ) if !eval { qr/$regex/; 1 };
	}
	if ( defined( $options->{installed} ) && $options->{installed} !~ /\A[0-9]+\z/ ) {
		push( @problems, '--installed must be a whole number' );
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

	# its errors, as for a device it can not open, go to stderr, and it still exits 0
	my ( $exit, $output ) = $self->run_command( $SESUTIL, 'map', '--libxo', 'json' );
	my @complaints = map { s/\Asesutil: //r } grep { /\Asesutil: / } split( /\n/, $output );
	return $self->finish( $self->UNKNOWN, $complaints[0] )                    if defined( $complaints[0] );
	return $self->finish( $self->UNKNOWN, $SESUTIL . ' map exited ' . $exit ) if $exit;
	require JSON;
	my $enclosures = eval { JSON->new->decode($output)->{sesutil}{enclosures} };
	return $self->finish( $self->UNKNOWN, $SESUTIL . ' map gave no enclosures list' ) if ref($enclosures) ne 'ARRAY';

	if ( !defined( $enclosures->[0] ) ) {
		return $self->finish( $self->opt('required') ? $self->WARNING : $self->OK, 'no SES enclosures' );
	}

	my %severity = ( OK => $self->OK, WARNING => $self->WARNING, CRITICAL => $self->CRITICAL );
	my @excludes = @{ $self->opt('exclude') // [] };
	my @codes;
	my @problems;
	my @enclosure_lines;
	my $installed = 0;
	foreach my $enclosure ( @{$enclosures} ) {
		my $element_count = 0;
		my @drives;
		foreach my $element ( @{ $enclosure->{elements} // [] } ) {
			my $description = $element->{description} // '';
			$description =~ s/\A\s+|\s+\z//g;
			my @disks = grep { !/\Apass[0-9]+\z/ } split( /,/, $element->{device_names} // '' );
			my $name  = $enclosure->{enc} . ' ' . $description . ( @disks ? ' (' . join( ',', @disks ) . ')' : '' );
			next if grep { $name =~ /$_/ } @excludes;
			$element_count++;

			my ($first_byte) = ( $element->{status_code} // '' ) =~ /\A0x([0-9a-fA-F]{2})/;
			$first_byte = hex( $first_byte // 0 );
			my $status_code = $first_byte & 0x0f;
			my $is_slot     = ( $element->{type} // '' ) =~ /Device Slot\z/;
			if ( $is_slot && $status_code != 0 && $status_code != 5 ) {
				$installed++;
				push( @drives, @disks );
			}

			my $code = $severity{ $STATUS_CODES{$status_code} // 'WARNING' };
			my $why  = $element->{status} // 'status ' . $status_code;
			if ( $is_slot && $first_byte & $PREDICTED_FAILURE ) {
				$code = $self->worst( $code, $self->WARNING );
				$why  = $why . ', predicted failure';
			}
			if ( $code != $self->OK ) {
				push( @codes,    $code );
				push( @problems, $name . ' ' . $why );
			}

			my $temperature = ref( $element->{extra_status} ) eq 'HASH' ? $element->{extra_status}{temperature} : undef;
			if ( $status_code != 0 && defined($temperature) && $temperature =~ /\A-?[0-9]+\z/ ) {
				$self->perfdata(
					label => ( $enclosure->{enc} . '_' . $description ) =~ s{\W+}{_}gr,
					value => $temperature
				);
			}
		} ## end foreach my $element ( @{ $enclosure->{elements}...})
		push( @enclosure_lines,
				  $enclosure->{enc} . ' '
				. ( $enclosure->{name} // 'unknown' ) . ', '
				. $element_count
				. ' elements'
				. ( @drives ? ', drives ' . join( ' ', @drives ) : '' ) );
	} ## end foreach my $enclosure ( @{$enclosures} )

	if ( defined( $self->opt('installed') ) && $installed < $self->opt('installed') ) {
		push( @codes,    $self->WARNING );
		push( @problems, $installed . ' drives installed, wanted ' . $self->opt('installed') );
	}

	my $message
		= scalar( @{$enclosures} )
		. ' enclosure'
		. ( @{$enclosures} == 1 ? '' : 's' ) . ', '
		. $installed
		. ' drives installed';
	$message = $message . ', ' . join( ', ', @problems ) if defined( $problems[0] );

	return $self->finish( $self->worst( $self->OK, @codes ), $message, @enclosure_lines );
} ## end sub check

1;
