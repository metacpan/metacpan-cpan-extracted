package Log::Parser::IETFSyslog;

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

Log::Parser::IETFSyslog - RFC 5424 syslog line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::IETFSyslog ();

    my $parsed = Log::Parser::IETFSyslog::parse($line);

=head1 DESCRIPTION

Parses RFC 5424 style syslog lines.

    <38>1 2026-07-12T08:15:50.313437-05:00 mail01 sshd-session 66891 - - Invalid user moth3r from 216.137.179.214 port 34640

The PRI is required by the RFC, so facility and severity are always
available for lines this parses. Fields given as the nil value, C<->, come
back as undef. STRUCTURED-DATA is skipped over rather than parsed out.

=cut

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash, as described in
L<Log::Parser>, or undef if the line could not be parsed.

    my $parsed = Log::Parser::IETFSyslog::parse($line);

=cut

sub parse {
	my ($line) = @_;

	if ( !defined($line) ) {
		return undef;
	}
	chomp($line);

	if (
		$line =~ /^
		\s*
		<(\d{1,3})>                              # PRI
		\d+                                      # VERSION
		\s+
		(\S+)                                    # TIMESTAMP
		\s+
		(\S+)                                    # HOSTNAME
		\s+
		(\S+)                                    # APP-NAME
		\s+
		(\S+)                                    # PROCID
		\s+
		(?:\S+)                                  # MSGID
		\s+
		(?:-|(?:\[(?:[^\]\\"]|\\.|"(?:[^"\\]|\\.)*")*\])+) # STRUCTURED-DATA
		(?:\s+(.*))?                             # MSG, newlines and all when joined
		$/xs
		)
	{
		my ( $pri, $time, $hostname, $daemon, $pid, $message ) = ( $1, $2, $3, $4, $5, $6 );

		my ( $facility, $severity, $level ) = Log::Parser::pri_decompose($pri);
		# a PRI past 191 is not syslog, so the line is not either
		if ( !defined($facility) ) {
			return undef;
		}

		return {
			'format'   => 'ietf_syslog',
			'time'     => $time eq '-'     ? undef : $time,
			'hostname' => $hostname eq '-' ? undef : $hostname,
			'daemon'   => $daemon eq '-'   ? undef : $daemon,
			'pid'      => $pid eq '-'      ? undef : $pid,
			'facility' => $facility,
			'severity' => $severity,
			'level'    => $level,
			'message'  => $message // '',
		};
	} ## end if ( $line =~ /^ )

	return undef;
} ## end sub parse

1;
