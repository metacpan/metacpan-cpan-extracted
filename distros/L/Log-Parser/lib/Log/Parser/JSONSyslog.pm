package Log::Parser::JSONSyslog;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
# only used at runtime, so the circular use with the dispatcher is harmless
use Log::Parser ();

=pod

=head1 NAME

Log::Parser::JSONSyslog - syslog-ng JSON output line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::JSONSyslog ();

    my $parsed = Log::Parser::JSONSyslog::parse($line);

=head1 DESCRIPTION

Parses the JSON output of syslog-ng, as written by a destination template
along the lines of...

    template("$(format-json --scope rfc3164 --scope rfc5424)\n")

...which is one JSON object per line...

    {"PROGRAM":"sshd-session","PRIORITY":"info","PID":"66891","MESSAGE":"Invalid user moth3r from 216.137.179.214 port 34640","HOST":"mail01","FACILITY":"auth","DATE":"Jul 12 08:15:50"}

The fields map onto the same shape the other syslog parsers hand back, so
what reads one of those can read this unchanged.

    - daemon :: PROGRAM

    - message :: MESSAGE. Required... a JSON object with out one, such as
          some random application's JSON in the wrong log, is not
          regarded as parsed.

    - pid :: PID

    - hostname :: HOST

    - time :: ISODATE if present, else DATE, as the raw string.

    - level :: PRIORITY, which syslog-ng emits as a name such as info, or
          mapped from LEVEL_NUM.

    - severity :: LEVEL_NUM if present, else mapped from the PRIORITY
          name.

    - facility :: FACILITY, a name, or FACILITY_NUM.

    - format :: json_syslog.

Key lookup is case folded, so rekeyed lowercase templates work too. Should
an object have the one key in more than one case, syslog-ng's own uppercase
is the one taken, unless it is empty. Keys
outside the set above, such as the SDATA ones or custom pairs, are
silently ignored... surfacing arbitrary JSON fields is the business of
L<Log::Parser::JSON>, not this one. Empty string values count as
absent, matching how syslog-ng renders unset macros.

Only the one object per line form is handled... pretty printed JSON
spanning lines just counts as unparsed.

=cut

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash, as described in
L<Log::Parser>, or undef if the line could not be parsed.

    my $parsed = Log::Parser::JSONSyslog::parse($line);

=cut

sub parse {
	my ($line) = @_;

	my $decoded = Log::Parser::decode_json_line($line);
	if ( !defined($decoded) ) {
		return undef;
	}

	# case folded lookup of just the envelope keys wanted below, empty
	# strings counting as absent... a typical syslog-ng object carries many
	# SDATA and custom pairs this has no use for, so only the wanted few are
	# kept rather than copying the whole object per line. they are taken sorted,
	# which has uppercase first, and the first of a name to have a value is kept,
	# as perl hands keys back in a random order
	my %fields;
	my $message_key_present = 0;
	my @wanted_keys = grep { /^(?:MESSAGE|LEVEL_NUM|PRIORITY|FACILITY|FACILITY_NUM|ISODATE|DATE|HOST|PROGRAM|PID)\z/i }
		keys( %{$decoded} );
	foreach my $key ( sort(@wanted_keys) ) {
		my $folded = uc($key);
		if ( defined( $decoded->{$key} ) && ref( $decoded->{$key} ) eq '' ) {
			if ( $folded eq 'MESSAGE' ) {
				$message_key_present = 1;
			}
			if ( $decoded->{$key} ne '' ) {
				$fields{$folded} //= $decoded->{$key};
			}
		}
	} ## end foreach my $key ( sort(@wanted_keys) )

	# the MESSAGE key is the evidence this JSON is syslog shaped at all, so
	# its absence is unparsed... but present-and-empty is a parsed line with
	# a empty message, matching the text grammars
	if ( !defined( $fields{MESSAGE} ) ) {
		if ( !$message_key_present ) {
			return undef;
		}
		$fields{MESSAGE} = '';
	}

	my $severity;
	my $level;
	if ( defined( $fields{LEVEL_NUM} ) && $fields{LEVEL_NUM} =~ /^[0-7]$/ ) {
		$severity = $fields{LEVEL_NUM} + 0;
	}
	if ( defined( $fields{PRIORITY} ) ) {
		$level = $fields{PRIORITY};
		$severity //= Log::Parser::severity_number($level);
	} elsif ( defined($severity) ) {
		$level = Log::Parser::severity_name($severity);
	}

	my $facility = $fields{FACILITY} // $fields{FACILITY_NUM};

	return {
		'format'   => 'json_syslog',
		'time'     => $fields{ISODATE} // $fields{DATE},
		'hostname' => $fields{HOST},
		'daemon'   => $fields{PROGRAM},
		'pid'      => $fields{PID},
		'facility' => $facility,
		'severity' => $severity,
		'level'    => $level,
		'message'  => $fields{MESSAGE},
	};
} ## end sub parse

1;
