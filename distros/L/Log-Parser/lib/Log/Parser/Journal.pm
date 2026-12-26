package Log::Parser::Journal;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
use Ref::Util qw( is_plain_arrayref );
# only used at runtime, so the circular use with the dispatcher is harmless
use Log::Parser ();

=pod

=head1 NAME

Log::Parser::Journal - systemd journal JSON line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::Journal ();

    my $parsed = Log::Parser::Journal::parse($line);

=head1 DESCRIPTION

Parses the JSON export of the systemd journal, one object per line, as
C<journalctl -o json> writes it.

The journal's field names map onto the shape the syslog parsers hand back,
so what reads one of those can read this unchanged.

    - daemon :: SYSLOG_IDENTIFIER, or _COMM as a fallback

    - message :: MESSAGE. Required.

    - pid :: _PID, or SYSLOG_PID

    - hostname :: _HOSTNAME

    - time :: __REALTIME_TIMESTAMP, the raw microseconds string

    - severity / level :: PRIORITY

    - facility :: SYSLOG_FACILITY

    - format :: journal

The journal renders MESSAGE as an array of byte values when it is not
valid UTF-8... such a message is turned back into a string. Fields outside
the set above are ignored.

=cut

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash, as described in
L<Log::Parser>, or undef if the line could not be parsed or
has no MESSAGE field.

    my $parsed = Log::Parser::Journal::parse($line);

=cut

sub parse {
	my ($line) = @_;

	my $decoded = Log::Parser::decode_json_line($line);
	if ( !defined($decoded) ) {
		return undef;
	}

	# a record with no MESSAGE at all is not a log line... but one carrying
	# a explicitly empty MESSAGE is, matching the text grammars, so that one
	# case is caught before _journal_scalar's empty-counts-absent fold
	my $message = _journal_scalar( $decoded->{MESSAGE} );
	if ( !defined($message) ) {
		if ( defined( $decoded->{MESSAGE} ) && ref( $decoded->{MESSAGE} ) eq '' && $decoded->{MESSAGE} eq '' ) {
			$message = '';
		} else {
			return undef;
		}
	}

	my $daemon = _journal_scalar( $decoded->{SYSLOG_IDENTIFIER} );
	$daemon //= _journal_scalar( $decoded->{_COMM} );

	my $pid = _journal_scalar( $decoded->{_PID} );
	$pid //= _journal_scalar( $decoded->{SYSLOG_PID} );

	my $priority = _journal_scalar( $decoded->{PRIORITY} );
	my $severity;
	my $level;
	if ( defined($priority) && $priority =~ /^[0-7]$/ ) {
		$severity = $priority + 0;
		$level    = Log::Parser::severity_name($severity);
	}

	return {
		'format'   => 'journal',
		'time'     => _journal_scalar( $decoded->{__REALTIME_TIMESTAMP} ),
		'hostname' => _journal_scalar( $decoded->{_HOSTNAME} ),
		'daemon'   => $daemon,
		'pid'      => $pid,
		'facility' => _journal_scalar( $decoded->{SYSLOG_FACILITY} ),
		'severity' => $severity,
		'level'    => $level,
		'message'  => $message,
	};
} ## end sub parse

# journal field values are usually strings, but a non-UTF-8 value comes as
# a array of byte numbers... turn that back into a string, and treat empty
# strings as absent. a array element that is not a plain number is dropped,
# and any other reference is not a value at all
#
# args:
#   $value :: a field value off the decoded journal record... a string, a
#             array ref of byte numbers, or undef when the field is absent
#
# returns:
#   the value as a string, or undef when it is absent, empty, or a
#   reference other than a byte array
#
# example:
#   my $daemon = _journal_scalar( $decoded->{SYSLOG_IDENTIFIER} );
#   _journal_scalar( [ 115, 115, 104, 100 ] );    # 'sshd'
sub _journal_scalar {
	my ($value) = @_;

	if ( !defined($value) ) {
		return undef;
	}
	if ( is_plain_arrayref($value) ) {
		my $string = join( '', map { ( defined($_) && $_ =~ /^[0-9]+$/ ) ? chr( $_ & 0xFF ) : '' } @{$value} );
		return $string eq '' ? undef : $string;
	}
	if ( ref($value) ne '' ) {
		return undef;
	}
	if ( $value eq '' ) {
		return undef;
	}

	return $value;
} ## end sub _journal_scalar

1;
