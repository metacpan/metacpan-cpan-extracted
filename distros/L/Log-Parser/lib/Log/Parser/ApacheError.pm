package Log::Parser::ApacheError;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
use Regexp::IPv4 qw( $IPv4_re );
use Regexp::IPv6 qw( $IPv6_re );

=pod

=head1 NAME

Log::Parser::ApacheError - Apache error log line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::ApacheError ();

    my $parsed = Log::Parser::ApacheError::parse($line);

=head1 DESCRIPTION

Parses Apache error log lines, both the 2.2 and 2.4 shapes...

    [Wed Oct 11 14:32:52 2000] [error] [client 1.2.3.4] client denied by server configuration: /export/htdocs/test
    [Thu Jun 27 11:55:44.569531 2013] [auth_basic:error] [pid 4101:tid 2992] [client 1.2.3.4:23456] AH01617: user foo: authentication failure for "/": Password Mismatch
    [Thu Jun 27 11:55:45.569531 2013] [core:error] [pid 4101:tid 2992] (13)Permission denied: [client 1.2.3.4:23457] AH00035: access to /private/ denied

The keys are as below, undef where the line does not carry the field.

    - time :: The bracketed timestamp, as the raw string.

    - module :: The module of the 2.4 [module:level] form... auth_basic,
          core, and the like. undef on 2.2 lines and for the 2.4 prefork
          empty module form, [:error].

    - level :: error, warn, notice, and the like.

    - pid / tid :: From the 2.4 [pid N:tid N].

    - client :: The client address of [client ...]. Can be a hostname if the
          server does hostname lookups. 2.4 writes [remote ...] in place of
          it for a connection with no request yet, which is taken the same.

    - client_port :: The port 2.4 appends to the client. For a IPv6
          client with a port the split is ambiguous
          (2001:db8::1:23456 is itself valid IPv6), and the split is
          preferred when the left of the last colon is still a valid
          address, matching what 2.4 actually logs.

    - os_error :: The error of the OS that 2.4 writes ahead of the client,
          such as C<(13)Permission denied>. 2.2 writes it behind the client,
          where it is a part of the message.

    - code :: The AHnnnnn error code of 2.4 lines.

    - message :: The rest of the line.

    - format :: apache_error.

=cut

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash or undef if the line could
not be parsed.

    my $parsed = Log::Parser::ApacheError::parse($line);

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
		\[([^\]]+)\]                            # time
		\s+
		\[(?:([\w\-]*):)?([a-z]+\d*)\]          # optional module (may be empty, as [:error]), level
		(?:\s+\[pid\ (\d+)(?::tid\ (\d+))?\])?  # 2.4 pid and tid
		(?:                                     # what 2.4 may have ahead of the client
			(?:\s+[^\s\[\]]+\.c\(\d+\):)?       # source file and line
			(?:\s+(\(-?\d+\)[^\[\]:]+):)?       # OS error
			(?=\s+\[(?:client|remote)\ )
		)?
		(?:\s+\[(?:client|remote)\ ([^\]]+)\])? # client, split below
		\s*
		(?:(AH\d+):\s*)?                        # 2.4 error code
		(.*)                                    # message, newlines and all when joined
		$/xs
		)
	{
		my ( $time, $module, $level, $pid, $tid, $os_error, $client_raw, $code, $message )
			= ( $1, $2, $3, $4, $5, $6, $7, $8, $9 );

		# the 2.4 prefork empty module form, [:error]
		if ( defined($module) && $module eq '' ) {
			$module = undef;
		}

		my ( $client, $client_port ) = _split_client($client_raw);

		return {
			'format'      => 'apache_error',
			'time'        => $time,
			'module'      => $module,
			'level'       => $level,
			'pid'         => $pid,
			'tid'         => $tid,
			'client'      => $client,
			'client_port' => $client_port,
			'os_error'    => $os_error,
			'code'        => $code,
			'message'     => $message,
		};
	} ## end if ( $line =~ /^ )

	return undef;
} ## end sub parse

# splits the contents of a [client ...] into the address and the port 2.4
# appends... for IPv6 the split is ambiguous, so the split is preferred
# when what is left of the last colon is still a valid address. a hostname,
# from HostnameLookups, is split the same way, and anything else comes back
# whole as the address
#
# args:
#   $raw :: the text inside [client ...], such as 192.0.2.7:51234,
#           2001:db8::7:51234, or 2001:db8::7, or undef
#
# returns:
#   a two item list of the address and the port, the port undef when none
#   was appended, both undef for a undef $raw
#
# example:
#   my ( $client, $port ) = _split_client('192.0.2.7:51234');
#   # ( '192.0.2.7', '51234' )
sub _split_client {
	my ($raw) = @_;

	if ( !defined($raw) ) {
		return ( undef, undef );
	}

	if ( $raw =~ /^($IPv4_re)(?::(\d{1,5}))?$/ ) {
		return ( $1, $2 );
	}

	if ( $raw =~ /^(.+):(\d{1,5})$/ ) {
		my ( $left, $port ) = ( $1, $2 );
		if ( $left =~ /^$IPv6_re$/ ) {
			return ( $left, $port );
		}
	}

	if ( $raw =~ /^$IPv6_re$/ ) {
		return ( $raw, undef );
	}

	# a hostname, from HostnameLookups
	if ( $raw =~ /^([^\s:]+)(?::(\d{1,5}))?$/ ) {
		return ( $1, $2 );
	}

	return ( $raw, undef );
} ## end sub _split_client

1;
