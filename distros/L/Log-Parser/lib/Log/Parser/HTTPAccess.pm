package Log::Parser::HTTPAccess;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off

=pod

=head1 NAME

Log::Parser::HTTPAccess - HTTP access log line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::HTTPAccess ();

    my $parsed = Log::Parser::HTTPAccess::parse($line);

=head1 DESCRIPTION

Parses HTTP access log lines in the common log format and the combined
log format, as written by Apache, nginx, and most everything else...

    %h %l %u %t "%r" %>s %b                                    common
    %h %l %u %t "%r" %>s %b "%{Referer}i" "%{User-agent}i"     combined

    203.0.113.9 - - [12/Jul/2026:08:15:50 -0500] "GET /.env HTTP/1.1" 404 196 "-" "zgrab/0.x"

Backslash escaped quotes inside the quoted fields are handled... Apache
and nginx write C<\"> there, and attackers put quotes in the request and
user agent on purpose.

This is a different shape from the syslog parsers... access logs have no
daemon or severity. The keys are as below, undef where the line has C<->
or nothing.

    - host :: %h, the client. Can be a hostname rather than a IP if the
          server does hostname lookups.

    - ident :: %l.

    - user :: %u. The Basic auth account is the client's to write and may
          hold a space, or be empty, which counts as absent. That is read
          when the host is an address and the ident is C<->... with out both
          a line of some other format, such as vhost_combined, which has the
          name of the site ahead of the client, would parse with that name
          as the host.

    - time :: %t, as the raw string from the line.

    - request :: %r, the raw request line.

    - method / path / protocol :: The request split out, when it is well
          formed. protocol is undef for HTTP/0.9 style two token requests,
          and all three are undef when the "request" is junk... the raw
          request stays matchable either way.

    - status :: %>s.

    - bytes :: %b.

    - referer / user_agent :: The two extra quoted fields of the combined
          format. undef in the common format.

    - format :: clf or combined.

=cut

my $quoted_re = qr/[^"\\]*(?:\\.[^"\\]*)*/;

# the whole line grammar, assembled once. a pattern holding a variable can
# not be compiled when perl reads the file, so it is rebuilt from the
# variable's current value and checked against the compile cache on every
# match... a cache hit rather than a recompile, but the rebuild and the
# check are paid per line all the same, and $quoted_re appears three times
# here. assembled here it is a constant, compiled once at load. the capture
# numbers are noted as the list naming them sits in parse, no longer beside
# the pattern
my $line_re = qr/^
	\s*
	(?|
		(\d+(?:\.\d+){3}|[0-9A-Fa-f.]*:[0-9A-Fa-f:.]*) # 1 host, a address
		\s+
		(-)                                # 2 ident
		\s+
		((?<=\s\s)(?=\[)|\S.*?(?<=\S))    # 3 user, empty or anything
		\s*+(?<=\s)
	|
		(\S+)                              # 1 host, of any sort
		\s+
		(\S+)                              # 2 ident
		\s+
		(\S+)                              # 3 user
		\s+
	)
	\[([^\[\]]+)\]                         # 4 time
	\s+
	"($quoted_re)"                         # 5 request
	\s+
	(\d{3})                                # 6 status
	\s+
	(\d+|-)                                # 7 bytes
	(?:
		\s+
		"($quoted_re)"                     # 8 referer
		\s+
		"($quoted_re)"                     # 9 user agent
	)?
	\s*$/x;

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash or undef if the line could
not be parsed.

    my $parsed = Log::Parser::HTTPAccess::parse($line);

=cut

sub parse {
	my ($line) = @_;

	if ( !defined($line) ) {
		return undef;
	}
	chomp($line);

	if ( $line =~ $line_re ) {
		my ( $host, $ident, $user, $time, $request, $status, $bytes, $referer, $user_agent )
			= ( $1, $2, $3, $4, $5, $6, $7, $8, $9 );

		my $format = defined($user_agent) ? 'combined' : 'clf';

		my $method;
		my $path;
		my $protocol;
		if ( $request =~ /^(\S+)\s+(\S+)\s+(\S+)$/ ) {
			( $method, $path, $protocol ) = ( $1, $2, $3 );
		} elsif ( $request =~ /^(\S+)\s+(\S+)$/ ) {
			# HTTP/0.9 style, no protocol
			( $method, $path ) = ( $1, $2 );
		}

		return {
			'format'     => $format,
			'host'       => $host,
			'ident'      => $ident eq '-'                   ? undef : $ident,
			'user'       => ( $user eq '-' || $user eq '' ) ? undef : $user,
			'time'       => $time,
			'request'    => $request,
			'method'     => $method,
			'path'       => $path,
			'protocol'   => $protocol,
			'status'     => $status,
			'bytes'      => $bytes eq '-' ? undef : $bytes,
			'referer'    => ( defined($referer)    && $referer ne '-' )    ? $referer    : undef,
			'user_agent' => ( defined($user_agent) && $user_agent ne '-' ) ? $user_agent : undef,
		};
	} ## end if ( $line =~ $line_re )

	return undef;
} ## end sub parse

1;
