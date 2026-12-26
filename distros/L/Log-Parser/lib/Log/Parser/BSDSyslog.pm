package Log::Parser::BSDSyslog;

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

Log::Parser::BSDSyslog - RFC 3164 syslog line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::BSDSyslog ();

    my $parsed = Log::Parser::BSDSyslog::parse($line);

=head1 DESCRIPTION

Parses RFC 3164 style syslog lines, such as what is commonly found in
C</var/log/auth.log> and friends.

    Jul 12 08:15:50 mail01 sshd-session[66891]: Invalid user moth3r from 216.137.179.214 port 34640

Handled variations...

    - A leading <PRI>, as seen when reading raw forwarded syslog, which is
      where facility and severity come from when present.

    - The FreeBSD syslogd verbose <facility.level> form following the
      timestamp, which is where facility and level come from when present.
      Either may be a number, C<< <4.6> >>, which is what it writes for a
      single -v.

    - A missing hostname, as some syslogds write local files with out one.

    - A RFC 3339 timestamp in place of the month-name form, as rsyslog's
      default file format chisels.

    - A relayed hostname that is a bare IPv6 address.

    - A missing [pid].

    - A thread id after the pid, C<unbound[1234:0]:>, as the daemons that run
      a thread pool write it. The pid is kept and the thread id dropped.

facility and severity will not always be available as most log files carry
neither a <PRI> nor the verbose form.

=cut

my $month_re = qr/(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)/;
# the classic month-name form, or the RFC 3339 form rsyslog's default file
# format chisels
my $timestamp_re
	= qr/(?:$month_re\s+\d{1,2}\s+\d{2}:\d{2}:\d{2}|\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})?)/;
# a relayed hostname may be a bare IPv6 address, all hex and colons, which
# the plain colon-free token would otherwise mangle into the daemon slot
my $hostname_re = qr/(?:[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]+|[0-9A-Fa-f:.]+:|[^\s:\[\]]+)/;

# the whole line grammar, assembled once. a pattern holding a variable can
# not be compiled when perl reads the file, so it is rebuilt from the
# variable's current value and checked against the compile cache on every
# match... a cache hit rather than a recompile, but the rebuild and the
# check are paid per line all the same. assembled here it is a constant,
# compiled once at load. the capture numbers are noted as the list naming
# them sits in parse, no longer beside the pattern
my $line_re = qr/^
	\s*
	(?:<(\d{1,3})>)?                     # 1   optional PRI
	\s*
	($timestamp_re)                      # 2   timestamp
	(?:\s+<([a-z0-9]+)\.([a-z]+|[0-7])>)? # 3,4 optional FreeBSD verbose facility.level
	(?:\s+($hostname_re))?               # 5   optional hostname
	\s+
	([^\s:\[\]]+)                        # 6   daemon
	(?:\[(\d+)(?::\d+)?\])?              # 7   optional pid, and a thread id after it
	:\s?
	(.*)                                 # 8   message, newlines and all when joined
	$/xs;

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash, as described in
L<Log::Parser>, or undef if the line could not be parsed.

    my $parsed = Log::Parser::BSDSyslog::parse($line);

=cut

sub parse {
	my ($line) = @_;

	if ( !defined($line) ) {
		return undef;
	}
	chomp($line);

	if ( $line =~ $line_re ) {
		my ( $pri, $time, $verbose_facility, $verbose_level, $hostname, $daemon, $pid, $message )
			= ( $1, $2, $3, $4, $5, $6, $7, $8 );

		my $facility;
		my $severity;
		my $level;
		if ( defined($pri) ) {
			( $facility, $severity, $level ) = Log::Parser::pri_decompose($pri);
			# a PRI past 191 is not syslog, so the line is not either
			if ( !defined($facility) ) {
				return undef;
			}
		}
		if ( defined($verbose_facility) ) {
			$facility = $verbose_facility;
			$level    = Log::Parser::severity_name($verbose_level) // $verbose_level;
			my $verbose_severity = Log::Parser::severity_number($level);
			if ( defined($verbose_severity) ) {
				$severity = $verbose_severity;
			}
		}

		return {
			'format'   => 'bsd_syslog',
			'time'     => $time,
			'hostname' => $hostname,
			'daemon'   => $daemon,
			'pid'      => $pid,
			'facility' => $facility,
			'severity' => $severity,
			'level'    => $level,
			'message'  => $message,
		};
	} ## end if ( $line =~ $line_re )

	return undef;
} ## end sub parse

1;
