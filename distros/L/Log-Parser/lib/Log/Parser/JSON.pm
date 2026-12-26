package Log::Parser::JSON;

use 5.010;
use strict;
use warnings;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so that feature,
# which a use of 5.12 or later turns on, has to stay off
use Ref::Util qw( is_plain_arrayref is_plain_hashref );
# only used at runtime, so the circular use with the dispatcher is harmless
use Log::Parser ();

=pod

=head1 NAME

Log::Parser::JSON - Generic JSON application log line parser.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Log::Parser::JSON ();

    my $parsed = Log::Parser::JSON::parse($line);

=head1 DESCRIPTION

Parses application logs written as one JSON object per line, whatever the
schema... mongod structured logs, Caddy and Traefik access logs, Suricata
eve.json, journalctl -o json output, and the like.

Unlike L<Log::Parser::JSONSyslog>, which maps syslog-ng's known
macro names onto the syslog shape, this parser claims nothing about what
any field means. It decodes the object and flattens nesting into a single
level hash of dotted paths...

    {"c":"ACCESS","msg":"Authentication failed","attr":{"remote":"192.0.2.5:54321"}}

...becomes...

    c => "ACCESS", msg => "Authentication failed", attr.remote => "192.0.2.5:54321"

The returned hash is C<< { format => 'json', fields => \%flat } >>...
fields live under their own key so a log carrying a literal "format" key
can not collide.

Flattening details...

    - Nested hashes become dotted paths.

    - Arrays flatten with numeric indices... tags.0, tags.1.

    - Strings are UTF-8 bytes, a \u escape in one included.

    - JSON booleans become 1 and 0.

    - JSON nulls are skipped, so a null field counts as absent.

    - Nesting is capped at ten levels deep... anything deeper is dropped.

    - A literal dotted key colliding with a nested path, "a.b" alongside
      a hash a holding b, wins over it, wherever in the object it is.

Only the one object per line form is handled... pretty printed JSON
spanning lines, and anything that is not a JSON object, just counts as
unparsed.

=cut

=head1 FUNCTIONS

=head2 parse

Parses a single line. Returns the parsed hash or undef if the line could
not be parsed.

    my $parsed = Log::Parser::JSON::parse($line);

=cut

sub parse {
	my ($line) = @_;

	my $decoded = Log::Parser::decode_json_line($line);
	if ( !defined($decoded) ) {
		return undef;
	}

	my %flat;
	_flatten( $decoded, '', \%flat, 0 );

	return {
		'format' => 'json',
		'fields' => \%flat,
	};
} ## end sub parse

# walks the decoded structure, writing scalars into the flat hash under
# dotted paths... a hash key or array index each add a path segment, a JSON
# boolean lands as 1 or 0, a null is skipped, and anything nested past ten
# levels is dropped so a hostile line can not recurse without bound. a key with a
# dot of its own is the only one that can land on the path of another, and perl
# hands keys back in a random order, so those are put off till last and sorted, for
# the same one to win every time
#
# args:
#   $node   :: the decoded value at this point, a hash ref, array ref,
#              boolean object, scalar, or undef
#   $prefix :: the dotted path down to $node, '' at the top
#   $flat   :: the hash ref being filled, path to scalar
#   $depth  :: how deep $node is, 0 at the top
#
# returns:
#   nothing... the results land in $flat
#
# example:
#   my %flat;
#   _flatten( { 'src' => { 'ip' => '192.0.2.7' }, 'tags' => ['a'] }, '', \%flat, 0 );
#   # %flat is ( 'src.ip' => '192.0.2.7', 'tags.0' => 'a' )
sub _flatten {
	my ( $node, $prefix, $flat, $depth ) = @_;

	if ( $depth > 10 ) {
		return;
	}

	if ( is_plain_hashref($node) ) {
		my @dotted_keys;
		foreach my $key ( keys( %{$node} ) ) {
			if ( index( $key, '.' ) >= 0 ) {
				push( @dotted_keys, $key );
				next;
			}
			_flatten( $node->{$key}, $prefix eq '' ? $key : $prefix . '.' . $key, $flat, $depth + 1 );
		}
		foreach my $key ( sort(@dotted_keys) ) {
			_flatten( $node->{$key}, $prefix eq '' ? $key : $prefix . '.' . $key, $flat, $depth + 1 );
		}
	} elsif ( is_plain_arrayref($node) ) {
		my $index = 0;
		foreach my $item ( @{$node} ) {
			_flatten( $item, $prefix eq '' ? $index : $prefix . '.' . $index, $flat, $depth + 1 );
			$index++;
		}
	} elsif ( ref($node) ne '' ) {
		# a blessed scalar-ish thing, which for decoded JSON means a boolean
		$flat->{$prefix} = $node ? 1 : 0;
	} elsif ( defined($node) ) {
		$flat->{$prefix} = $node;
	}
	# JSON null lands here undefined and is skipped

	return;
} ## end sub _flatten

1;
