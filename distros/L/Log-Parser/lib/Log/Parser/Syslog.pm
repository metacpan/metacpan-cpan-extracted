package Log::Parser::Syslog;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
use Log::Parser::BSDSyslog  ();
use Log::Parser::IETFSyslog ();
use Log::Parser::JSONSyslog ();

=pod

=head1 NAME

Log::Parser::Syslog - Syslog line parser handling RFC 3164, RFC 5424, and syslog-ng JSON.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::Syslog ();

    my $parsed = Log::Parser::Syslog::parse($line);

=head1 DESCRIPTION

Handles syslog lines of any of the formats by delegating to
L<Log::Parser::BSDSyslog>, L<Log::Parser::IETFSyslog>,
and L<Log::Parser::JSONSyslog>, so there is exactly one
definition of each grammar. Which parser gets tried first is picked by
sniffing the line... a leading C<{> is syslog-ng JSON output, a
C<< <PRI> >> followed by a digit is the RFC 5424 version field, and a RFC
3164 line has a month name there. The sniff is only an ordering hint, not
a gate... a failed attempt falls through to the remaining parsers.

This is the parser to reach for when a log's format is unknown or mixed.
When the format is known, the specific parsers are the stricter choice, as
they refuse lines that should not be in that log to begin with.

The C<format> key of the returned hash says which grammar won,
C<bsd_syslog>, C<ietf_syslog>, or C<json_syslog>.

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash, as described in
L<Log::Parser>, or undef if the line could not be parsed by
any of the three grammars.

    my $parsed = Log::Parser::Syslog::parse($line);

=cut

# the three sniff orders, built once... this runs per line, so no rebuilding
# the dispatch lists per call
my $order_json
	= [ \&Log::Parser::JSONSyslog::parse, \&Log::Parser::BSDSyslog::parse, \&Log::Parser::IETFSyslog::parse, ];
my $order_ietf
	= [ \&Log::Parser::IETFSyslog::parse, \&Log::Parser::BSDSyslog::parse, \&Log::Parser::JSONSyslog::parse, ];
my $order_bsd
	= [ \&Log::Parser::BSDSyslog::parse, \&Log::Parser::IETFSyslog::parse, \&Log::Parser::JSONSyslog::parse, ];

sub parse {
	my ($line) = @_;

	if ( !defined($line) ) {
		return undef;
	}

	my $order;
	if ( $line =~ /^\s*\{/ ) {
		$order = $order_json;
	} elsif ( $line =~ /^\s*<\d{1,3}>\d/ ) {
		$order = $order_ietf;
	} else {
		$order = $order_bsd;
	}

	foreach my $try ( @{$order} ) {
		my $parsed = $try->($line);
		if ( defined($parsed) ) {
			return $parsed;
		}
	}

	return undef;
} ## end sub parse

1;
