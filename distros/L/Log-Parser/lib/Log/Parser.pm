package Log::Parser;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
use Ref::Util                qw( is_plain_arrayref is_plain_hashref );
use Log::Parser::ApacheError ();
use Log::Parser::BSDSyslog   ();
use Log::Parser::HTTPAccess  ();
use Log::Parser::IETFSyslog  ();
use Log::Parser::Journal     ();
use Log::Parser::JSON        ();
use Log::Parser::JSONSyslog  ();
use Log::Parser::NginxError  ();
use Log::Parser::Raw         ();
use Log::Parser::Syslog      ();
use JSON::MaybeXS            qw( decode_json );

=pod

=head1 NAME

Log::Parser - Parses lines from syslog, the systemd journal, web servers, and JSON logs into hashes.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser ();

    my $parsed = Log::Parser::parse( 'bsd_syslog', $line );
    if ( defined($parsed) ) {
        print $parsed->{daemon} . ' said... ' . $parsed->{message} . "\n";
    }

=head1 DESCRIPTION

Takes a line of a log and the name of the parser for it, and returns the line
as a hash. Everything is a plain function and nothing is exported.

Lines are taken as raw bytes, as read from a log with no decoding layer, and
the strings of the returned hash are bytes as well. A line of several
physical lines, such as one with a stack trace joined onto it, is fine for
the syslog, error log, and raw parsers, the message being kept whole.

The known parsers are as below.

    - syslog :: RFC 3164, RFC 5424, or syslog-ng JSON output, sniffed per
          line. The right pick when a log's format is unknown or mixed.
          See L<Log::Parser::Syslog>.

    - bsd_syslog :: RFC 3164 syslog. See L<Log::Parser::BSDSyslog>.

    - ietf_syslog :: RFC 5424 syslog. See L<Log::Parser::IETFSyslog>.

    - json_syslog :: The JSON output of syslog-ng, one object per line.
          See L<Log::Parser::JSONSyslog>.

    - journal :: The JSON export of the systemd journal, mapped onto the
          syslog shape. See L<Log::Parser::Journal>.

    - http_access :: HTTP access logs, both the common and combined
          formats. See L<Log::Parser::HTTPAccess>.

    - apache_error :: Apache error logs, both the 2.2 and 2.4 shapes.
          See L<Log::Parser::ApacheError>.

    - nginx_error :: nginx error logs. See L<Log::Parser::NginxError>.

    - json :: Generic JSON application logs, whatever the schema, one
          object per line flattened into dotted field paths. See
          L<Log::Parser::JSON>.

    - raw :: The no-op escape hatch... the whole line becomes the message.
          See L<Log::Parser::Raw>.

Each of the syslog parsers, journal included, takes a line and hands back
either undef, for a line it can not make sense of, or a hash with the keys
below, any of which other than format and message may be undef when the line
does not carry it.

    - format :: Which grammar parsed the line: bsd_syslog, ietf_syslog,
          json_syslog, or journal.

    - time :: The timestamp, as the raw string from the line.

    - hostname :: The hostname.

    - daemon :: The daemon/program name.

    - pid :: The PID.

    - facility :: The syslog facility. Numeric when derived from a <PRI>,
          the name when from the FreeBSD verbose <facility.level> form.

    - severity :: The numeric syslog severity, 0-7.

    - level :: The severity as a name... emerg, alert, crit, err, warning,
          notice, info, or debug.

    - message :: The message portion of the line.

The other parsers have keys of their own, which the POD of each lists.

=head1 FUNCTIONS

=head2 parse

Parses a line via the specified parser. Returns the parsed hash or undef if
the line could not be parsed. Will die if the parser is not a known one.

    my $parsed = Log::Parser::parse( $parser, $line );

=cut

my %parsers = (
	'syslog'       => \&Log::Parser::Syslog::parse,
	'bsd_syslog'   => \&Log::Parser::BSDSyslog::parse,
	'ietf_syslog'  => \&Log::Parser::IETFSyslog::parse,
	'json_syslog'  => \&Log::Parser::JSONSyslog::parse,
	'journal'      => \&Log::Parser::Journal::parse,
	'http_access'  => \&Log::Parser::HTTPAccess::parse,
	'apache_error' => \&Log::Parser::ApacheError::parse,
	'nginx_error'  => \&Log::Parser::NginxError::parse,
	'json'         => \&Log::Parser::JSON::parse,
	'raw'          => \&Log::Parser::Raw::parse,
);

sub parse {
	my ( $parser, $line ) = @_;

	if ( !defined($parser) || !defined( $parsers{$parser} ) ) {
		die( 'Unknown parser, "' . ( $parser // 'undef' ) . '"' );
	}

	return $parsers{$parser}->($line);
}

=head2 is_known

Returns true if the passed parser name is a known one.

    if ( Log::Parser::is_known($parser) ) { ... }

=cut

sub is_known {
	my ($parser) = @_;

	return defined($parser) && defined( $parsers{$parser} ) ? 1 : 0;
}

=head2 severity_name

Returns the name for a numeric syslog severity, 0 through 7... emerg,
alert, crit, err, warning, notice, info, or debug. Returns undef for
anything else. Shared by the syslog family of parsers.

    my $name = Log::Parser::severity_name($severity);

=cut

my @severity_names = ( 'emerg', 'alert', 'crit', 'err', 'warning', 'notice', 'info', 'debug' );

my %severity_numbers;
{
	my $number = 0;
	foreach my $name (@severity_names) {
		$severity_numbers{$name} = $number;
		$number++;
	}
	# common alternate spellings
	$severity_numbers{'error'} = 3;
	$severity_numbers{'warn'}  = 4;
	$severity_numbers{'panic'} = 0;
}

sub severity_name {
	my ($severity) = @_;

	if ( !defined($severity) || $severity !~ /^[0-7]$/ ) {
		return undef;
	}

	return $severity_names[$severity];
}

=head2 severity_number

Returns the numeric syslog severity for a name, handling the common
alternate spellings error, warn, and panic. Returns undef for anything
unknown. Shared by the syslog family of parsers.

    my $severity = Log::Parser::severity_number($level);

=cut

sub severity_number {
	my ($level) = @_;

	if ( !defined($level) ) {
		return undef;
	}

	return $severity_numbers{ lc($level) };
}

=head2 pri_decompose

Decomposes a syslog PRI into its facility, severity, and level name.
Returns the empty list for anything out of range... the RFC caps the
facility at 23, so a PRI past 191 is not syslog at all and the caller
should regard the line as unparsed. Shared by the syslog family of
parsers.

    my ( $facility, $severity, $level ) = Log::Parser::pri_decompose($pri);

=cut

sub pri_decompose {
	my ($pri) = @_;

	if ( !defined($pri) || $pri !~ /^\d+$/ || $pri > 191 ) {
		return ();
	}

	my $severity = $pri % 8;
	return ( int( $pri / 8 ), $severity, severity_name($severity) );
} ## end sub pri_decompose

=head2 decode_json_line

Decodes a line expected to be a JSON object, returning the hash or undef
for anything else... undef, not brace-led, unparsable, or parsing to a
non-hash. The shared prologue of the JSON-shaped parsers.

What it returns is UTF-8 bytes, keys and values both, as the text parsers
return, so the one name is the same string whichever parser read it.

    my $decoded = Log::Parser::decode_json_line($line);

=cut

sub decode_json_line {
	my ($line) = @_;

	if ( !defined($line) || $line !~ /^\s*\{/ ) {
		return undef;
	}

	my $decoded;
	eval { $decoded = decode_json($line); };
	if ( $@ || !is_plain_hashref($decoded) ) {
		return undef;
	}

	# only a line with a non-ASCII byte or a \u escape can decode to a
	# non-ASCII character, so every other one is spared the walk
	if ( $line =~ /[^\x00-\x7f]/ || index( $line, '\u' ) >= 0 ) {
		return utf8_bytes($decoded);
	}

	return $decoded;
} ## end sub decode_json_line

=head2 utf8_bytes

Returns a copy of a decoded structure with every string in it, hash keys
included, encoded to UTF-8 bytes. JSON and YAML decode to characters while a
log line is bytes, and the two never compare equal past ASCII. Numbers,
booleans, and undef are left as they are.

    - node :: The decoded value... a hash ref, array ref, or scalar. Has to
          be characters, as bytes would be encoded a second time.

    my $bytes = Log::Parser::utf8_bytes( { 'user' => "jos\x{e9}" } );
    # { 'user' => "jos\xc3\xa9" }

=cut

sub utf8_bytes {
	my ($node) = @_;

	if ( is_plain_hashref($node) ) {
		my %bytes;
		foreach my $key ( keys( %{$node} ) ) {
			my $value = utf8_bytes( $node->{$key} );
			utf8::encode($key);
			$bytes{$key} = $value;
		}
		return \%bytes;
	}
	if ( is_plain_arrayref($node) ) {
		return [ map { utf8_bytes($_) } @{$node} ];
	}
	if ( defined($node) && ref($node) eq '' && $node =~ /[^\x00-\x7f]/ ) {
		utf8::encode($node);
	}

	return $node;
} ## end sub utf8_bytes

=head2 known_parsers

Returns a sorted list of the known parser names.

    my @parsers = Log::Parser::known_parsers;

=cut

sub known_parsers {
	my @known = sort( keys(%parsers) );

	return @known;
}

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 BUGS

Please report any bugs or feature requests at
L<https://github.com/LilithSec/Log-Parser/issues>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Log::Parser

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU General Public License, Version 2, June 1991, or (at your
  option) any later version.

=cut

1;    # End of Log::Parser
