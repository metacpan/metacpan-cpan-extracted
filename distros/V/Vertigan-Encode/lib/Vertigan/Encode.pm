=head1 NAME

Vertigan::Encode - Encoding, decoding and escaping

=head1 VERSION

Version 0.0.8

=head1 SYNOPSIS

  use Vertigan::Encode;                             # encode and decode

  my $pct  = encode('http',   'hello world');       # 'hello%20world'
  my $html = encode('html',   '<b>');               # '&lt;b&gt;'
  my $json = encode('json',   { name => 'Alice' }); # '{"name":"Alice"}'
  my $b64  = encode('base64', $binary_data);
  my $str  = decode('http',   $pct);                # 'hello world'

  use Vertigan::Encode qw(safe split_csv);
  my $log  = safe('log', $input);                   # clean, for a message
  my @cols = split_csv(q{a,"b,c",d});               # ('a', 'b,c', 'd')

  my $e    = Vertigan::Encode->new($text);          # an object, for chaining
  my $tok  = $e->encoded('utf8')->encoded('url64')->value;
  print $e->encoded('html');

=head1 DESCRIPTION

Turns data into text formats and back (URL, HTML, XML, JSON, YAML, CSV, Base64
and the like, and every character encoding Perl knows), escapes values for
messages, shells and SQL, and holds the program's L</CHARACTER MODE>.
L<Vertigan::String> has functions of the same names that pass the call on to
these, so code that uses it doesn't need this module as well.

It needs Perl 5.16 or later and only core modules. Faster or fuller optional
ones are used where they are installed (see L</Optional upgrades>), and each is
loaded the first time it is needed.

=head1 EXPORTS

  use Vertigan::Encode;                 # encode decode
  use Vertigan::Encode qw(safe octets unicode_mode split_csv lckeys
                          encoded decoded erase);
  use Vertigan::Encode qw(:all);        # all ten
  use Vertigan::Encode qw(:fatal);      # encode decode, made fatal

C<:default> and C<:std> are the defaults. C<:fatal>, added to any import list,
makes the C<encode>, C<decode>, C<encoded> and C<decoded> imported in it croak at
the caller's line with the reason instead of reporting an error and returning false (see
L<Vertigan::Logging/fatal_import>). It doesn't cover the methods of an object
made with L</new>.

B<NB:> Perl's own L<Encode> also exports C<encode> and C<decode>, which take only
character encodings. In a file that uses both modules, import from one of them
with an empty list: C<use Encode ();>.

L<Vertigan::String>'s functions give the same results as these but are not the
same subroutines, so importing a name from both modules into one package makes
C<perl -w> warn that it is redefined.

=head1 ERRORS

Misuse croaks at the caller's line. Bad outside data is reported once, at the
error level, through L<Vertigan::Logging>, and the call returns false: C<undef>,
or an empty list in list context. A caveat warns. Messages begin with the
function name and never hold the input, beyond a cleaned name or number of at
most 40 characters. L<Vertigan::String/ERRORS> says more.

=over 4

=item C<encode>

Croaks on an unknown scheme, a plain reference where the scheme needs text, an
unusable C<html> character class, an unknown C<csv> option, more than one value for
C<json>, and data that C<json> or C<yaml> cannot represent. Reports and
returns false for C<hex> of a non-number. Warns when C<utf8> input holds a
character UTF-8 cannot represent.

=item C<decode>

Reports and returns false for an unknown scheme and for malformed C<json>,
C<yaml>, C<hex>, C<base16>, C<base32>, C<url64>, C<phc64> or C<crypt64> input, and
for input that one of Perl's encodings can't decode, unless the
C<error> option asks to handle it (see L</Options>). Croaks only on a plain
reference as the data, an unknown option or an C<error> that is not a scalar
reference.

=item C<safe>

Croaks on an unknown handler, on a plain reference, in C<sql> on a backslash or a
NUL, and in C<shell> on a NUL.

=item C<erase>

Croaks on a pattern that does not compile, and on a plain reference as the string.

=item C<split_csv>

Croaks on a plain reference. Warns of an unterminated quote and returns the fields
it read.

=item C<lckeys>

Croaks on a list with an odd number of elements.

=item C<new>

Croaks on a reference to anything but a string, an array or a hash, unless it is
an object.

=item C<encoded>, C<decoded>

As C<encode> and C<decode>, and croak where the type needs text and the value
held is a hash or holds a plain reference. So do C<safe>, C<erase>,
C<octets> and C<split_csv> as methods.

=item C<octets>

Croaks on a plain reference.

=item C<unicode_mode>

Has no failure cases.

=back

=head1 CHARACTER MODE

  use Vertigan qw(:Way);              # turns it on, for the whole program
  Vertigan::Encode::unicode_mode(1);  # the same, by hand

Character mode is a switch for the whole program, off unless something turns
it on. L<Vertigan>'s C<:UTF8>, C<:Unicode>, C<:Way> and C<:all> turn it on;
C<:std> and the modules used on their own leave it off. With it off, the
libraries behave as they always have and work in bytes where they always
did.

With it on, text inside the program is characters, and each library turns
it into bytes, or back, where it meets the outside world: form values and
cookies come back decoded (L<Vertigan::Web::CGI>), so do file names
(L<Vertigan::File>), and L<Vertigan::Template> encodes its output only when
the handle it prints to does not. In this module:

=over 4

=item *

A string is taken as text, and used as its UTF-8, wherever bytes are needed
when it has Perl's UTF-8 flag on, as text that has been decoded, read with
L<Vertigan::File>, or written under C<use utf8> has. A string without the
flag is taken as bytes. This applies to the C<http>, C<base16>, C<base32>,
C<base64>, C<url64>, C<phc64>, C<qp> and C<crypt64> encodings, to the
message and key of L<Vertigan::String/digest>, and to what C<decode('json')> and
C<decode('yaml')> are given.
L</octets> applies the same rule, for code of your own.

=item *

C<decode('http')> returns text: the bytes are decoded as UTF-8, as by
C<decode('utf8')>.

=item *

C<encode('json')> returns ASCII: every character outside ASCII is written
as a C<\uXXXX> escape, which every JSON reader turns back into the same
character. ASCII is the same as characters and as bytes, so the result can be
printed through a UTF-8 layer, written with L<Vertigan::File>, sent, signed
or encoded in Base64 without being encoded twice.

=item *

C<encode('yaml')> returns text, to be printed through a UTF-8 layer or written with
L<Vertigan::File>. For a handle without a layer, such as FastCGI's STDOUT or a
socket, make it bytes with C<encode('utf8')> first.

=item *

C<decode('utf8')> returns a string with the UTF-8 flag on as it is, so text
decoded once is not decoded again.

=back

Whatever the mode, a string holding a character above 0xFF can only be text,
so the schemes that work on bytes use its UTF-8 rather than fail, and
C<decode('utf8')> returns it as it is.

B<NB:> The mode belongs to the program, not to a package: one module that turns it
on turns it on for all of them. Text joined to binary data takes on the UTF-8
flag, and is then taken as text: keep the two apart, or join bytes to bytes
(with L</octets>). Data that a program running without the mode stored with
non-ASCII text in it was usually encoded twice, so it reads back wrong once
the mode is on, and needs C<decode('utf8')> applied once, or converting.

=head1 FUNCTIONS

=cut

package Vertigan::Encode;
use v5.16;
use warnings;
no warnings 'uninitialized';    # undef input is treated as an empty string throughout
use Carp ();
use Encode ();
use Exporter ();
use Scalar::Util ();
use Vertigan::Logging ();

our $VERSION     = '0.0.8';
our @EXPORT      = qw(encode decode);
our @EXPORT_OK   = qw(encode decode safe octets unicode_mode split_csv lckeys encoded decoded erase);
our %EXPORT_TAGS = (all => [ @EXPORT_OK ], map { $_ => [ @EXPORT ] } qw(default std));
{ no warnings 'once'; *import = Vertigan::Logging::fatal_import(qw(encode decode encoded decoded)); }

# Vertigan::String passes calls on to these functions, so the two are one
# unit for Carp: a croak reports the line of the program that called them
our @CARP_NOT = qw(Vertigan::String);

my %CAP;    # per-call state, in a hash so it can be localised: err is the decode error option
my $CYCLE = 'it refers to itself';    # why decode('yaml') refuses some input
my $UNICODE = 0;    # character mode, set by unicode_mode() (Vertigan's :UTF8, :Unicode, :Way and :all)

=head2 encode

  my $result = encode($type, $data);

Encodes C<$data> using the named scheme. C<$type> is case-insensitive. Any
scheme not listed below is forwarded to C<Encode::encode($type, $data)>,
giving access to all Perl character encodings. A scheme name that is neither
built in nor a known encoding croaks, as does data that json or yaml cannot
represent (a code reference, say); see L</ERRORS>.

=head3 Built-in schemes

=over 4

=item B<http>

Percent-encodes every byte that is not an ASCII letter or digit.
Suitable for encoding individual URI query-string values. Text is encoded
as its UTF-8 (see L</CHARACTER MODE>), so in character mode C<"caf\x{e9}">
gives C<caf%C3%A9>.

  encode('http', 'hello world & more!')
  # => 'hello%20world%20%26%20more%21'

=item B<html>

Encodes the HTML special characters C<&>, C<< < >>, C<< > >>, C<">, C<'>
and C<`> as entities; every other character, including non-ASCII, passes
through unchanged. L<HTML::Escape> is used for speed when installed and
gives identical output. An optional second argument is a character class
(as written inside C<[...]>) naming the characters to encode instead; those
without an entity above become C<&#xHH;>. A class that does not compile
croaks.

  encode('html', '<script>alert(1)</script>')
  # => '&lt;script&gt;alert(1)&lt;/script&gt;'
  encode('html', 'a<b & c', '<')
  # => 'a&lt;b & c'

=item B<xml>

XML entity escaping. Like C<html> but strictly limited to the five XML
predefined entities (C<&amp;>, C<&lt;>, C<&gt;>, C<&quot;>, C<&apos;>),
with no HTML-only entities such as C<&nbsp;>.

  encode('xml', q{<tag attr="it's">})
  # => '&lt;tag attr=&quot;it&apos;s&quot;&gt;'

=item B<json>

Serialises a Perl data structure to a JSON string. Text in it comes out as
UTF-8 bytes, or, in L</CHARACTER MODE>, as ASCII with C<\uXXXX> escapes. The keys
of a hash come in any order. It takes one value; more croak.

  encode('json', { name => 'Alice', age => 30 })
  # => '{"age":30,"name":"Alice"}', or with name first
  encode('json', 'text')                          # => '"text"'
  encode('json', undef)                           # => 'null'

=item B<yaml>

Serialises a Perl data structure to a YAML string. Text in it comes out as UTF-8
bytes, or, in L</CHARACTER MODE>, as text. Each further argument is another document.

  encode('yaml', { name => 'Alice', age => 30 })
  # => "---\nage: 30\nname: Alice\n"

=item B<rot13>

Applies the ROT13 substitution cipher to alphabetic characters. Self-inverse.

  encode('rot13', 'Hello, World!')   # => 'Uryyb, Jbeyq!'

=item B<hex>

Converts a number to its hexadecimal representation. Integers below 2**64
come out as plain lower-case hex with a leading minus sign for negatives.
Non-integers and larger integers use C99 hex-float format
(C<sprintf '%a'>), which is exact and round-trip safe; infinity and NaN
come out as text. Scientific notation in the input is parsed normally;
input that is not a number reports an error and returns false.

  encode('hex', 255)    # => 'ff'
  encode('hex', -255)   # => '-ff'
  encode('hex', 3.14)   # => '0x1.91eb851eb851fp+1'
  encode('hex', 2**70)  # => '0x1p+70'
  encode('hex', '1e5')  # => '186a0'

=item B<csv>

Quotes each argument as a CSV field where needed: a field containing a
comma, C<">, CR or LF is wrapped in C<"> with inner C<"> doubled. Returns
the fields in list context, or one line joined with commas in scalar
context.

L</split_csv> reads the line back, with one exception: it also takes C<\"> as an
escaped quote. A quoted field that ends in a backslash, or has one before a C<">,
comes back wrong, and can take the next field with it. To read such data back, use
another CSV reader.

  my $line = encode('csv', 'a', 'b,c', 'say "hi"');
  # => 'a,"b,c","say ""hi"""'

A trailing hash reference holds options. C<safe> guards against spreadsheet
formula injection: a spreadsheet runs a cell that starts with C<=>, C<+>,
C<->, C<@>, a tab or a carriage return as a formula, so with C<< safe => 1 >>
such a field gets a C<'> put in front, which makes it text. Use it for any
export that carries text from users or clients. A field that is a plain
number, such as C<-5>, C<+61412345678> or C<1.5>, is not a formula and is left
alone. The C<'> is not removed again by C<decode('csv')> or L</split_csv>; it
is part of the guarded copy for the spreadsheet, not of the data. An unknown
option croaks.

  encode('csv', 'Acme', '=HYPERLINK("http://x")', { safe => 1 });
  # => q{Acme,"'=HYPERLINK(""http://x"")"}

=item B<base16>

Hex encoding of a byte string. Useful for displaying binary data, digest
output, or any bytes in a text-safe ASCII form.

  encode('base16', 'hello')   # => '68656c6c6f'

=item B<base32>

RFC 4648 Base32 encoding, alphabet C<A-Z2-7>. Used for TOTP secrets and
other applications where case-insensitive human transcription matters.

  encode('base32', 'hello')   # => 'NBSWY3DP'

=item B<base64>

Standard Base64 encoding. Output includes a trailing newline as returned
by C<MIME::Base64::encode_base64>. Accepts an optional second argument to
override the line terminator (C<''> for no line wrapping, C<"\r\n"> for
CRLF, etc.).

  encode('base64', "\x00\x01\x02\x03")        # => "AAECAw==\n"
  encode('base64', "\x00\x01\x02\x03", '')    # => 'AAECAw=='

=item B<url64>

URL-safe Base64 (C<-> and C<_> instead of C<+> and C</>). No line-breaks
or padding issues in URIs.

  encode('url64', "\xfb\xff\xfe")   # => '-__-'

=item B<phc64>

Standard Base64 alphabet without padding. Used in PHC-format password
hashes (Argon2 and similar) where C<=> conflicts with the C<$> field
separator.

  encode('phc64', "\x00\x01\x02\x03")   # => 'AAECAw'

=item B<crypt64> / B<b64>

Crypt-style Base64 with the alphabet C<./0-9A-Za-z>, as used for salts in
yescrypt and sha-crypt setting strings. (bcrypt has the same characters in another
order.) Output length is always a multiple of 4.

B<NB:> C<b64> is another name for C<crypt64>, not for C<base64>. The two look alike
and neither can be decoded as the other.

  encode('crypt64', 'password')   # => 'k3qQnRrPmF4.'

=item B<qp>

MIME quoted-printable encoding. Used for transferring 8-bit data through
7-bit-only channels, especially email bodies and headers carrying
non-ASCII text. Data that doesn't end in a newline gets a soft line break (C<=> and
a newline) at the end, which decoding removes.

  encode('qp', "caf\xc3\xa9\n")   # => "caf=C3=A9\n"

=item B<utf8> / B<utf-8>

Encodes a Perl character string to UTF-8 bytes. Both spellings are
recognised as built-ins; they share an implementation.

  encode('utf-8', "\x{263A}")   # => "\xe2\x98\xba"

A surrogate (C<U+D800> to C<U+DFFF>) or a code point above C<U+10FFFF> cannot
be represented. It is replaced with C<U+FFFD>, and the call warns once with
the count and the position of the first one (never the character itself):
C<encode: utf8: 1 character cannot be represented; replaced with U+FFFD
(first at position 1)>. The replacement is the same whether or not
L<Unicode::UTF8> is installed, but the warning is only given when it is.
Noncharacters such as C<U+FFFE> are legal for interchange: L<Unicode::UTF8>
encodes them as they are, while core L<Encode> replaces them with C<U+FFFD>.

=item B<nf>

Puts a character string in Unicode Normalization Form C: a letter followed
by a combining mark is replaced by the single precomposed character where
there is one, and Hangul letters are joined into syllables. Strings that
look the same then compare the same, which is what you want before storing
or comparing text such as names. The name can also be written
C<naturalform> or C<nform>; other names such as C<nfd> are not forms of this and
are treated as encoding names.

  encode('nf', "e\x{301}")   # => "\x{e9}"  (e + combining acute => e-acute)

It works on characters, not bytes, so decode UTF-8 input first. Several
arguments are joined, as for C<http>, and a string that is already
normalised comes back unchanged. Only the canonical forms are used: compatibility characters such
as the C<fi> ligature (C<U+FB01>) are left alone. L<Unicode::Normalize>
(a core module) does the work and is loaded on first use.

=item B<nfk>

Puts a character string in Unicode Normalization Form KC: as C<nf>, and
then compatibility characters are replaced by their plain equivalents, so
the C<fi> ligature (C<U+FB01>) becomes C<fi>, a full-width C<U+FF21> becomes
C<A>, and C<U+00B2> (superscript two) becomes C<2>. The name can also be
written C<naturalformk> or C<nformk>.

  encode('nfk', "\x{FB01}le")   # => "file"

This loses information, so use it to compare or search text, or to check a
name, and keep the original for display and storage. Everything else is as
for C<nf>.

=item B<I<anything else>>

Forwarded to C<Encode::encode($type, $data)>.

=back

=head3 Optional upgrades

The module functions correctly using only Perl core modules. Installing
any of the following from CPAN will improve performance and/or completeness
for the schemes that use them:

=over 4

=item L<Unicode::UTF8>

A compiled C library providing roughly 600%-1200% speed increases over
core L<Encode> for UTF-8 conversion.

=item L<HTML::Escape>

An XS-based HTML escaper that runs substantially faster than the
pure-Perl regex fallback used by C<encode('html', ...)>.

=item L<HTML::Entities>

Used by C<decode('html', ...)>, for speed and because it also decodes entities
that lack their semicolon, as browsers do. The names are the same as in the built-in
table: HTML 4's 252, such as C<&eacute;>, C<&mdash;> and C<&copy;>, plus
C<&apos;>. Encoding does not use it.

=item L<Cpanel::JSON::XS>

Modern XS-based JSON encoder/decoder; significantly faster than core
L<JSON::PP> and the recommended choice for high-throughput JSON work.

=item L<JSON::XS>

XS-based JSON encoder/decoder; substantially faster than core L<JSON::PP>.

=item L<YAML::XS>

XS-based YAML parser/serialiser built on libyaml. Faster and supports
considerably more of the YAML spec than core L<CPAN::Meta::YAML>, which
only handles a small YAML 1.0 subset.

=item L<YAML::PP>

Pure-Perl YAML 1.2 implementation with broader spec coverage than
L<CPAN::Meta::YAML> if you need better YAML support without an XS
dependency.

=back

=cut

sub encode {
return shift->_method('encoded', @_) if (ref $_[0] && _is_self($_[0]));    # $e->encode($type)
my $given = shift;    # as typed, for messages
if (ref $_[0] && _is_self($_[0])) {    # an object as the data
	return if ($_[0]->{'failed'});
	unshift @_, shift->value;
}
my $name = _scheme($given);
_no_refs('encode', ($name eq 'csv' && ref $_[-1] eq 'HASH') ? @_[0 .. $#_ - 1] : @_) unless ($name eq 'json' || $name eq 'yaml');
state %enc;    # filled once, on the first call
%enc = (
	'nfk' => sub { { local ($@, $!); require Unicode::Normalize; } my $s = join('', @_); return Unicode::Normalize::NFKC($s); },    # a plain scalar: NFKC has a ($) prototype
	'nf' => sub { { local ($@, $!); require Unicode::Normalize; } my $s = join('', @_); return Unicode::Normalize::NFC($s); },    # a plain scalar: NFC has a ($) prototype
	http => sub { my $f = _octets(join('', @_)); $f =~ s/([^A-Za-z0-9])/sprintf("%%%2.2X", ord($1))/ge;  return $f; },
	html => sub { return _esc_html(@_); },
	xml => sub { my $s = join('', @_); $s =~ s/&/&amp;/g; $s =~ s/</&lt;/g; $s =~ s/>/&gt;/g; $s =~ s/"/&quot;/g; $s =~ s/'/&apos;/g; return $s; },
	hex => sub { return _enchex(@_);	},
	csv => sub { my $safe = _csv_opts((@_ && ref $_[-1] eq 'HASH') ? pop : undef); my @f = _esc_csv($safe, @_); return wantarray ? @f : join(',', @f); },
	rot13 => sub { my $s = join('', @_); $s =~ tr/a-zA-Z/n-za-mN-ZA-M/; return $s; },
	base16 => sub { return unpack('H*', _octets(join('', @_))); },
	base32 => sub { return _encb32(_octets(join('', @_))); },
	base64 => sub { { local ($@, $!); require MIME::Base64; } return &MIME::Base64::encode_base64(_octets($_[0]), @_[1 .. $#_]); },    # & : its ($;$) prototype would turn the arguments into a count
	url64 => sub { { local ($@, $!); require MIME::Base64; } return MIME::Base64::encode_base64url(_octets(join('', @_))); },
	phc64   => sub { { local ($@, $!); require MIME::Base64; } (my $s = MIME::Base64::encode_base64(_octets(join('', @_)), '')) =~ s/=+$//; return $s; },
	qp => sub { { local ($@, $!); require MIME::QuotedPrint; } return MIME::QuotedPrint::encode_qp(_octets(join('', @_))); },
	crypt64 => sub { return _encb64(_octets(join('', @_))); },
	utf8 => sub {
		state $loaded = do { local ($@, $!, $SIG{__DIE__}); eval { require Unicode::UTF8; } };
		if ($loaded) {
			# Unicode::UTF8 warns (does not die) about a surrogate or a code point
			# above U+10FFFF, and substitutes U+FFFD. Its own message names the
			# wrong file and line, so trap it and report the caveat once through
			# warning(), with the position but not the character itself.
			my $one = sub {
				my ($bad, $first) = (0, undef);
				my $r;
				{
					local $SIG{__WARN__} = sub {
						if ($_[0] =~ /^Can't represent/) {
							$bad++;
							$first = $1 if !defined $first && $_[0] =~ /in position (\d+)/;
						} else { warn $_[0]; }    # not ours: pass it on untouched
					};
					$r = Unicode::UTF8::encode_utf8($_[0]);
				}
				Vertigan::Logging::warning 'encode: utf8: ' . $bad . ' character' . ($bad == 1 ? '' : 's')
					. ' cannot be represented; replaced with U+FFFD'
					. (defined $first ? " (first at position $first)" : '') if $bad;
				return $r;
			};
			return map { $one->($_) } @_ if wantarray;
			return $one->(join('', @_));
		} else {
			my @in = wantarray ? @_ : join('', @_);    # a copy, as it may hold $@ or $! itself
			local ($@, $!);
			my @r = map { Encode::encode('UTF-8', $_) } @in;
			return wantarray ? @r : $r[0];
		}
	},
	json => sub {
		# In character mode the result is made ASCII (see _json_ascii)
		Carp::croak 'encode: json takes one value; give a list as an array reference' if (@_ > 1);
		my $json = _json();
		return _json_ascii(_serialise('json', sub { $json->encode($_[0]) }, @_));
	},
	yaml => sub {
		my $with = _yaml();
		my $out = _serialise('yaml', $with eq 'YAML::XS' ? sub { YAML::XS::Dump(@_) }
		                           : $with eq 'YAML::PP' ? sub { YAML::PP->new->dump_string(@_) }
		                           :                       sub { CPAN::Meta::YAML->new(@_)->write_string }, @_);
		# YAML::XS gives UTF-8, and the others text
		utf8::encode($out) unless ($with eq 'YAML::XS');
		utf8::decode($out) if ($UNICODE);
		return $out;
	}
) unless %enc;
$enc{'utf-8'} = $enc{utf8};
$enc{'b64'} = $enc{'crypt64'};

if (exists $enc{$name}) { return $enc{$name}->(@_); }
else {
	_known($name) or Carp::croak "encode: unknown encoding '" . safe('log', $given) . "'";
	my @maisie = wantarray ? @_ : join('', @_);
	local ($@, $!);
	my @r = map { Encode::encode($name, $_) } @maisie;
	return wantarray ? @r : $r[0];
}
}

=head2 decode

  my $result = decode($type, $data);

Decodes C<$data> from the named scheme. The inverse of C<encode>. C<$type>
is case-insensitive. Unrecognised schemes are forwarded to
C<Encode::decode($type, $data)> with an ISO-8859-1 fallback for byte
sequences the target encoding cannot represent.

Input that cannot be decoded, and a scheme name that is not recognised,
report an error and return false (C<undef>, or an empty list in list
context) rather than die or guess; see L</ERRORS>. The json and yaml
messages give a position, never the input.

=head3 Options

  my $data = decode('json', $body, { error => \my $why });
  if (defined $why) { ... }            # $body was not valid JSON

A trailing hash reference holds options. C<error> takes a reference to a
scalar and means that the caller will handle bad input: nothing is reported,
a C<:fatal> import does not croak, and the message that would have been
reported is left in the scalar. The scalar is set to C<undef> first, so it
is C<undef> after a successful call, and it is the way to tell malformed
input from valid input that decodes to C<undef> (a JSON C<null>). The
return value for bad input is unchanged. Use it for text from a user or a
client, where bad input is routine and should not fill the log. An unknown
option, or an C<error> that is not a scalar reference, croaks.

=head3 Built-in schemes

=over 4

=item B<http>

Decodes percent-encoded sequences and converts C<+> to space (HTML form
encoding). The result is bytes, or, in L</CHARACTER MODE>, those bytes
decoded as UTF-8, as by C<decode('utf8')>.

  decode('http', 'hello%20world')   # => 'hello world'
  decode('http', 'hello+world')     # => 'hello world'

=item B<html>

Decodes HTML entities: named (C<&amp;>, C<&eacute;>, ...), decimal numeric
(C<&#65;>) and hexadecimal numeric (C<&#x41;>). The names are HTML 4's, and
C<&apos;>; any other is left as it is, and so is a number that stands for no
character. The numbers 128 to 159 give the Windows-1252 characters, as in browsers, so
C<&#146;> is an apostrophe, C<U+2019>. L<HTML::Entities>, when installed, also
decodes those without a semicolon.

  decode('html', '&lt;b&gt;')   # => '<b>'

=item B<xml>

Decodes the same entities as C<html>, including C<&apos;>.

  decode('xml', '&lt;a&gt; &amp; &apos;b&apos;')   # => "<a> & 'b'"

=item B<json>

Deserialises a JSON string into a Perl data structure. Malformed JSON
reports an error and returns false. It may be given UTF-8 bytes or, in
L</CHARACTER MODE>, text: a string with the UTF-8 flag on, or one that
is not valid UTF-8 and so can only be characters. If an object has the same
key more than once, the last value is used, without a warning.

  decode('json', '{"name":"Alice"}')   # => { name => 'Alice' }
  decode('json', '"text"')             # => 'text'

=item B<yaml>

Parses a YAML string into a Perl data structure. In scalar context returns
the first document; in list context returns every document from a multi-doc
stream. Malformed YAML reports an error and returns false, and so does a document
that refers to itself. It is given UTF-8 bytes or text, as C<json> is. Objects in
it are never made, nor code compiled.

  my $data = decode('yaml', $single_doc);
  my @docs = decode('yaml', $multi_doc_string);

B<NB:> The YAML modules read plain words differently. With only core
L<CPAN::Meta::YAML>, C<false>, C<no> and C<null> are strings, and so true. Compare
such a value with the word, or install L<YAML::XS> or L<YAML::PP>.

=item B<csv>

Splits one CSV line into its fields, exactly as L</split_csv> does.

  my @fields = decode('csv', q{a,"b,c",d});   # ('a', 'b,c', 'd')

=item B<rot13>

Self-inverse: applying twice returns the original.

  decode('rot13', 'Uryyb')   # => 'Hello'

=item B<hex>

The reverse of C<encode('hex')>: plain hex (with an optional C<0x> and
leading minus) gives an integer, and C99 hex-float format gives the exact
number back. Input that is not a hexadecimal number, or is an integer of more than
64 bits, reports an error and returns false.

  decode('hex', 'ff')                     # => 255
  decode('hex', '-ff')                    # => -255
  decode('hex', '0x1.91eb851eb851fp+1')   # => 3.14

=item B<base16>

Converts hex digits back to the bytes they encode. A character that is not a
hex digit, or an odd number of digits, reports an error and returns false.

  decode('base16', '68656c6c6f')   # => 'hello'

=item B<base32>

RFC 4648 Base32. Lower case and missing C<=> padding are accepted; input
containing any other character reports an error, giving its position, and
returns false: C<undef> in scalar context, an empty list in list context.

  decode('base32', 'MZXW6YTBOI======')   # => 'foobar'

=item B<base64>

Decodes standard Base64. As in mail, characters outside its alphabet are skipped,
so it never fails.

  decode('base64', 'AAECAw==')   # => "\x00\x01\x02\x03"

=item B<url64>

Decodes URL-safe Base64, with or without C<=> padding. Any other character
reports an error, giving its position, and so does a string that is cut short or has
stray bits at the end; it then returns false. So each value has only one spelling.

  decode('url64', '-__-')   # => "\xfb\xff\xfe"

=item B<phc64>

Decodes the unpadded standard Base64 used in PHC password-hash strings, and is as
strict as C<url64>.

  decode('phc64', 'aGVsbG8')   # => 'hello'

=item B<crypt64>

Decodes crypt-style Base64; a character outside C<./0-9A-Za-z> reports an
error, giving its position, and returns false. If the original input was
not a multiple of 3 bytes, trailing C<\0> bytes may be present and should be
stripped:

  my $plain = decode('crypt64', 'k3qQnRrPmF4.');
  $plain =~ s/\0+$//;   # => 'password'

=item B<qp>

Decodes quoted-printable text, as used in MIME email bodies.

  decode('qp', 'caf=C3=A9')   # => "caf\xc3\xa9"

=item B<utf8> / B<utf-8>

Decodes UTF-8 bytes into a Perl character string. Both spellings are
recognised as built-ins; they share an implementation.

A string that is text already is returned as it is: one holding a
character above 0xFF, and in L</CHARACTER MODE> one with Perl's UTF-8 flag
on, so decoding twice does no harm there.

Bytes that are not valid UTF-8 are salvaged as ISO-8859-1 rather than throwing
or being replaced with C<U+FFFD>, and the valid characters around them are decoded:
C<"\xc3\xa9\xe9"> gives C<"\xe9\xe9">.

  decode('utf-8', "\xe2\x98\xba")   # => "\x{263A}"

=item B<nf>

Puts a character string in Unicode Normalization Form D, the counterpart of
C<encode('nf', ...)>: a precomposed character is split into its base letter
and combining mark or marks, and Hangul syllables into their letters.

  decode('nf', "\x{e9}")   # => "e\x{301}"  (e-acute => e + combining acute)

Splitting first makes it easy to remove accents:

  (my $plain = decode('nf', $text)) =~ s/\p{Mn}//g;

As for C<encode>, it works on characters, not bytes, joins several
arguments, and leaves compatibility characters alone. It does not undo C<encode('nf')>
exactly, since a string that was composed in the original comes back
decomposed. The name can also be written C<naturalform> or C<nform>.
L<Unicode::Normalize> (a core module) does the work and is loaded on first
use.

=item B<nfk>

Puts a character string in Unicode Normalization Form KD, the counterpart of
C<encode('nfk', ...)>: compatibility characters are replaced by their plain
equivalents, as for C<encode>, and precomposed characters are split into
their base letter and combining marks, as for C<decode('nf', ...)>. The
name can also be written C<naturalformk> or C<nformk>.

  decode('nfk', "\x{FB01}\x{e9}")   # => "fie\x{301}"

It loses information in the same way, and everything else is as for C<nf>.

=item B<I<anything else>>

Forwarded to C<Encode::decode($type, $data)> with an ISO-8859-1 fallback
for any bytes the target encoding cannot represent. Input that still can't be
decoded, such as text given for bytes, reports an error and returns false.

=back

=head3 Dependencies

The first of these that is installed is used:

=over 4

=item *

B<json>: L<Cpanel::JSON::XS> -> L<JSON::XS> -> L<JSON::PP> (core).

=item *

B<yaml>: L<YAML::XS> -> L<YAML::PP> -> L<CPAN::Meta::YAML> (core).

=item *

B<html>, B<xml>: L<HTML::Entities> -> built-in table of HTML 4 entities.
L<HTML::Escape> is encode-only and is not used on the decode path.

=item *

B<utf8> / B<utf-8>: L<Unicode::UTF8> -> L<Encode> (core).

=item *

B<base64>, B<url64>, B<phc64>: L<MIME::Base64> (core).

=item *

B<I<anything else>>: L<Encode> (core).

=back

=cut

sub decode {
return shift->_method('decoded', @_) if (ref $_[0] && _is_self($_[0]));    # $e->decode($type)
my $given = shift;    # as typed, for messages
if (ref $_[0] && _is_self($_[0])) {    # an object as the data
	return if ($_[0]->{'failed'});
	unshift @_, shift->value;
}
my $name = _scheme($given);
# A trailing hash ref is the options: { error => \$why } makes bad input
# report nothing and leave its message in $why (see _derr).
my $opt = (@_ && ref $_[-1] eq 'HASH') ? pop : undef;
local $CAP{'err'};
if ($opt) {
	my %o = lckeys($opt);
	my $e = delete $o{'error'};
	Carp::croak "decode: unknown option '" . safe('log', (sort keys %o)[0]) . "'" if (%o);
	if (defined $e) {
		Carp::croak 'decode: the error option must be a reference to a scalar' unless (ref $e eq 'SCALAR' || ref $e eq 'REF');
		${$e} = undef;
		$CAP{'err'} = $e;
	}
}
_no_refs('decode', @_);
state %enc;    # filled once, on the first call
%enc = (
	'nfk' => sub { { local ($@, $!); require Unicode::Normalize; } my $s = join('', @_); return Unicode::Normalize::NFKD($s); },    # a plain scalar: NFKD has a ($) prototype
	'nf' => sub { { local ($@, $!); require Unicode::Normalize; } my $s = join('', @_); return Unicode::Normalize::NFD($s); },    # a plain scalar: NFD has a ($) prototype
	http => sub {
		my $s = _octets(join('', @_));
		$s =~ tr/+/ /;
		$s =~ s/%([a-fA-F0-9][a-fA-F0-9])/pack("C", hex($1))/eg;
		return $UNICODE ? decode('utf8', $s) : $s;    # character mode: text, as UTF-8
	},
	html => sub { return _unesc_html(join('', @_)); },
	xml => sub { return _unesc_html(join('', @_)); },
	hex => sub { return _dechex(@_);	},
	csv => sub { return split_csv(@_); },
	rot13 => sub { my $s = join('', @_); $s =~ tr/a-zA-Z/n-za-mN-ZA-M/; return $s; },
	base16 => sub { return _decb16(@_); },
	base32 => sub { return _decb32(@_); },
	base64 => sub { { local ($@, $!); require MIME::Base64; } return MIME::Base64::decode_base64(join('', @_)); },
	url64 => sub { return _dec64('url64', join('', @_)); },
	phc64 => sub { return _dec64('phc64', join('', @_)); },
	crypt64 => sub { return _decb64(join('', @_)); },
	qp => sub { { local ($@, $!); require MIME::QuotedPrint; } return MIME::QuotedPrint::decode_qp(_octets(join('', @_))); },
	json => sub {
		my $str = _utf8_in(@_);
		my $json = _json();
		my $r = _parse('json', sub { $json->decode($str) });
		return unless $r;    # malformed: _parse has reported it; undef, or () in list context
		return $r->[0];
	},
	utf8 => sub {
		state $loaded = do { local ($@, $!, $SIG{__DIE__}); eval { require Unicode::UTF8; } };
		my $one = sub {
			my $val = shift;
			return $val unless defined $val;
			# Text already: a character above 0xFF, or in character mode a string
			# with the UTF-8 flag on, is returned as it is, so decoding twice is safe
			return $val if ($val =~ /[^\x00-\xFF]/ || ($UNICODE && utf8::is_utf8($val)));
			# Both warn or die on malformed input, which is then salvaged
			my $failed = 0;
			my $r;
			{
				local ($@, $!, $SIG{__DIE__});
				local $SIG{__WARN__} = sub { $failed = 1 };
				$r = eval { my $in = $val; $loaded ? Unicode::UTF8::decode_utf8($in) : Encode::decode('UTF-8', $in, Encode::FB_CROAK()) };
			}
			return ($failed || !defined $r) ? _salvage($val) : $r;
		};
		return map { $one->($_) } @_ if wantarray;
		return $one->(join('', @_));
	},
	yaml => sub {
		my $with = _yaml();
		my $str  = _utf8_in(@_);
		my $aref = _parse('yaml', sub {
			local $SIG{__WARN__} = sub { };    # YAML::PP can quote the input in one
			if ($with eq 'YAML::XS') {
				# Never objects or code, whatever this version or the program allows
				no warnings 'once';
				local ($YAML::XS::LoadBlessed, $YAML::XS::LoadCode, $YAML::XS::UseCode) = (0, 0, 0);
				my @docs = YAML::XS::Load($str);
				die "$CYCLE\n" if (_cut_cycles(@docs));    # the others refuse one
				return @docs;
			}
			# YAML::XS takes UTF-8, and the others text
			utf8::decode($str) or die "not UTF-8\n" if (defined $str);
			return YAML::PP->new->load_string($str) if ($with eq 'YAML::PP');
			return @{ CPAN::Meta::YAML->read_string($str) };
		});
		return unless $aref;    # malformed: _parse has reported it; undef, or () in list context
		if (wantarray) { return @{$aref}; }
		else { return shift @{$aref}; }
	}
	) unless %enc;
$enc{'utf-8'} = $enc{utf8};
$enc{'b64'} = $enc{crypt64};
if (exists $enc{$name}) { return $enc{$name}->(@_); }
else {
	unless (_known($name)) {
		# The name can come from outside data (a mail or HTTP header), so
		# this is reported, not croaked.
		_derr("decode: unknown encoding '" . safe('log', $given) . "'");
		return;    # undef, or () in list context
	}
	my @r;
	for my $in (wantarray ? @_ : join('', @_)) {
		my $val = $in;
		if (defined $val) {
			my $ok;
			{
				# Some encodings die, on text or on a missing byte order mark
				local ($@, $!, $SIG{__DIE__});
				$ok = eval {
					$val = Encode::decode($name, $val, _keep_bytes());
					1;
				};
			}
			return _derr("decode: input can't be decoded as '" . safe('log', $given) . "'") unless $ok;
		}
		push @r, $val;
	}
	return wantarray ? @r : $r[0];
}
}

=head2 unicode_mode

  unicode_mode(1);              # character mode on (see CHARACTER MODE)
  my $on  = unicode_mode();     # 1 or 0
  my $was = unicode_mode(0);    # off again; the old setting is returned

Turns L</CHARACTER MODE> on or off, for the whole program, and returns what
it was before; with no argument it only returns it. L<Vertigan> calls it for
C<:UTF8>, C<:Unicode>, C<:Way> and C<:all>, which is the usual way to turn
it on. It cannot fail.

=cut

sub unicode_mode {
shift if (ref $_[0] && _is_self($_[0]));    # $e->unicode_mode(...)
my $was = $UNICODE;
$UNICODE = $_[0] ? 1 : 0 if (@_);
return $was;
}

=head2 octets

  my $bytes = octets($string);

Returns C<$string> as the bytes the encodings that work on bytes would use:
its UTF-8 if it is text, and the string itself otherwise. A string holding a
character above 0xFF is always text, and in L</CHARACTER MODE> so is any
string with Perl's UTF-8 flag on. Use it where your own code hands a string
to something that needs bytes, such as C<crypt> or a socket. C<undef> is
returned as it is. A plain reference croaks.

=cut

sub octets {
return shift->_method('octets') if (ref $_[0] && _is_self($_[0]));
_no_refs('octets', $_[0]);
return _octets($_[0]);
}

=head2 new

  my $e = Vertigan::Encode->new($string);      # or \$string, \@array, \%hash

  print $e->encoded('html');                   # its value, in a string
  my $b64  = $e->encoded('utf8')->encoded('base64', '')->value;
  my $data = $e->decoded('base64')->decoded('json')->value;
  my $json = $e->split_csv->encoded('json')->value;
  my $log  = $e->decoded('http')->safe('log')->value;
  my $text = $e->erase('scripts')->erase('html')->erase('squeeze')->value;

  my $r = $e->decoded('json', { error => \my $why });
  if ($r) { my $data = $r->value; ... }        # false if a step failed

An object that holds one value. C<encoded>, C<decoded>, C<safe>, C<erase>, C<octets>,
C<split_csv> and C<lckeys> are its methods, and each returns a new object that
holds the result, so they can be called one after another. The object a method
is called on doesn't change, and can be used any number of times.

A string is copied, also when it is given by reference, so changing the original
later doesn't change the object. An array or hash is held by reference, so a
change to it does show. Another object of this class is copied; an object of any
other class is held as it is. Any other reference croaks.

=head3 value

Returns what the object holds: a string, or a reference to an array, a hash or
other data. In a string, or where it is printed or compared as one, the object
is its value already. Elsewhere call C<value>: for an array or hash, for data to
be stored or serialised, and to test the result with C<defined> or C<ref>.
L</encode> and L</decode>, called as functions, take an object that holds a string,
or data for C<json> or C<yaml>, as their data, and return false for one whose chain
failed.

=head3 Methods

C<< $e->encoded($type, ...) >> and C<< $e->decoded($type, ...) >> are
L</encoded, decoded> of the value held, and can also be written C<encode> and
C<decode>. C<< $e->safe($handler) >>, C<< $e->erase($what) >>, C<< $e->octets >>
and C<< $e->split_csv >> are L</safe>, L</erase>, L</octets> and L</split_csv> of
it: an array is joined, and a hash croaks. C<lckeys> is L</lckeys> of its
arguments or, with none, of the hash, or array of key and value pairs, held.

Each works as in scalar context, so C<encoded('csv')> gives a line and
C<decoded('yaml')> the first document. C<split_csv> and C<decoded('csv')> give an
array.

A method whose result is undef, as when it is given bad data, once the error has
been reported, ends the chain: the calls after it are skipped, C<value> returns
undef and the object is false. It is true otherwise, even for an empty string or
0. Misuse croaks as usual.

C<< $e->unicode_mode(...) >> is L</unicode_mode> itself: it sets the mode of the
whole program, not of the object, and returns a plain value.

B<NB:> Put C<safe>, or an encoding that makes text safe for where it is going, last: a
call after it can undo it, as C<decoded('http')> does C<safe('shell')>.

=cut

sub new {
my ($class, $in) = @_;
$class = ref $class || $class;    # $e->new(...)
return bless { %{$in} }, $class if (ref $in && _is_self($in));
_can_hold('new', $in);
$in = ${$in} if (ref $in eq 'SCALAR');
return bless { scalar => $in }, $class;
}

# In a string an object is its value; it is false only if a call in its chain failed
use overload
	'""'     => sub { my $v = $_[0]->{'scalar'}; return defined $v ? "$v" : ''; },
	'bool'   => sub { return !$_[0]->{'failed'}; },
	fallback => 1;

sub value { return $_[0]->{'scalar'}; }

=head2 encoded, decoded

  my $html = encoded('html', $string);
  my $b64  = encoded('base64', \@parts, '');   # the parts joined, then encoded
  my $json = encoded('json', \%hash);
  my $line = encoded('csv', \@fields);
  my $text = decoded('utf8', \$bytes);
  my $data = decoded('json', \@chunks, { error => \my $why });

As L</encode> and L</decode>, for one value that may also be given by reference or
as an object made with L</new>. They take the same types and further arguments,
and return a plain result, not an object, in the same way. What an array or hash
becomes depends on the type:

=over 4

=item C<json>, C<yaml> (C<encoded> only)

The structure is serialised.

=item C<csv> (C<encoded> only)

Each element of an array is a field: one line in scalar context, a list of
fields in list context. A hash croaks, as does an array with a plain reference
in it.

=item Everything else, and all of C<decoded>

The elements of an array are joined into one string, with nothing between. A
hash croaks, as does an array with a plain reference in it.

=back

=cut

sub encoded {
return shift->_method('encoded', @_) if (ref $_[0] && _is_self($_[0]));    # $e->encoded($type)
my ($type, $data, @args) = @_;
_can_hold('encoded', $data);
return __PACKAGE__->new($data)->_result('encoded', $type, @args);
}

sub decoded {
return shift->_method('decoded', @_) if (ref $_[0] && _is_self($_[0]));    # $e->decoded($type)
my ($type, $data, @args) = @_;
_can_hold('decoded', $data);
return __PACKAGE__->new($data)->_result('decoded', $type, @args);
}

=head2 safe

  my $log    = safe('log', $input);
  my $html   = safe('html', $input);
  my $shell  = safe('shell', $input);    # already quoted
  my $quoted = safe('sql', $input);      # place inside SQL single quotes
  my $text   = safe('controls', $input);
  my $word   = safe('nonword', $input);

Makes a value from outside safe for one use, named by the handler; an unknown one
croaks. Names are not case-sensitive.

=over 4

=item C<log>

For messages: every character but printable ASCII becomes C<?>, and text over 40
characters is cut there, with an ellipsis. C<undef> becomes the text C<undef>.

=item C<html>

For the text of a page or a quoted attribute: the special characters become
entities, as by C<encode('html')>. No tags are removed.

=item C<shell>

One argument for a POSIX shell, in single quotes, so nothing in it is special:
C<it's> becomes C<'it'\''s'>, and an empty string or C<undef> becomes C<''>. A NUL
croaks. Don't add quotes of your own. A command can still take a value that starts
with C<-> as an option: put C<--> before it. Not for the Windows command prompt.
Prefer the list form of C<system> or C<exec>, which needs no quoting.

=item C<sql>

Doubles single quotes for SQL-standard string-literal content, and croaks on a
backslash or NUL, whose treatment varies by database and mode. The caller must add
the surrounding quotes. It is not suitable for identifiers, SQL syntax, or as a
replacement for parameterised queries; use Vertigan's bind values wherever
possible. C<undef> is returned as it is.

=item C<controls>

For display: removes the characters L</erase> does under that name, which can hide
text or change the order it is shown in. Line breaks and tabs stay, so use C<log>
for a message.

=item C<nonword>

For a plain identifier: keeps only C<[A-Za-z0-9_]>, as L</erase> does. The result
may be empty.

=back

The other presets of L</erase> are not handlers here, because what they leave is
not safe: text without its tags can still hold one.

=cut

# This is deliberately not a validator and does not make arbitrary SQL safe.
sub safe {
return shift->_method('safe', @_) if (ref $_[0] && _is_self($_[0]));    # $e->safe($handler)
my $given = shift;
_no_refs('safe', @_);
my $value = @_ > 1 ? join('', @_) : $_[0];
$value = $value->_text('safe') if (ref $value && _is_self($value));    # an object as the data
my $handler = _handler('safe', defined $given ? fc($given) : '')
	or Carp::croak "safe: unknown handler '" . safe('log', $given) . "'";
return $handler->($value);
}

=head2 erase

  my $clean = erase('html', $html);        # strip tags, keep text
  my $clean = erase('scripts', $html);     # drop <script>/<style> blocks
  my $clean = erase('htmlcomments', $s);   # remove <!-- ... --> comments
  my $clean = erase('squeeze', $s);        # collapse whitespace and trim
  my $clean = erase('controls', $s);       # strip controls, zero-width, bidi
  my $clean = erase('nonword', $s);        # keep only [A-Za-z0-9_]
  my $clean = erase('dirdots', $path);     # remove .. path segments
  my $clean = erase('\d+', $s);            # any non-preset arg is a regexp

Removes a preset class of content, or an arbitrary pattern, from a string;
returns the result (a missing second argument is treated as ''). The first
argument is either a preset name: C<html> (tags only), C<scripts>
(script/style blocks including contents), C<htmlcomments>, C<squeeze>
(whitespace runs to a single space, trimmed), C<controls> (control characters,
U+0080 to U+009F included, other than tab, LF and CR, plus zero-width, BOM and bidirectional-control
characters), C<nonword> (everything except ASCII C<[A-Za-z0-9_]>), or
C<dirdots> (C<..> path segments); or, if it matches no preset, a regexp whose
every match is erased. C<controls> operates on decoded text, so apply it
after the UTF-8 flag is set. A pattern that does not compile croaks. Preset names
are case-sensitive.

B<NB:> The preset first argument falls through to being B<used as a regexp>, so
never pass an untrusted value there: C<erase('.', $s)> erases everything and
a pathological pattern can hang on backtracking. Pass C<quotemeta($str)> to
match a literal. The C<html>/C<scripts> modes are cosmetic plaintext helpers,
not HTML sanitisers. C<dirdots> leaves absolute paths and drive letters as
they are, so join its result under a fixed base directory rather than using
it as a path on its own.

=cut

sub erase {
return shift->_method('erase', @_) if (ref $_[0] && _is_self($_[0]));    # $e->erase($preset)
my ($what, $s) = @_;
$s = $s->_text('erase') if (ref $s && _is_self($s));    # an object as the data
_no_refs('erase', $s);
$s = '' unless (defined $s);
my $handler = _handler('erase', $what);
return $handler->($s) if ($handler);
my $rx = _compile('erase', 'pattern', $what);
$s =~ s/$rx//g;
return $s;
}

=head2 split_csv

  my @fields = split_csv($line);

Parses a single CSV line and returns a list of field strings. Handles:

=over 4

=item *

Quoted fields containing embedded commas.

=item *

C<"> as the quoting character. C<'> is an ordinary character, so values
such as C<O'Brien> and C<'90s> need no quoting.

=item *

Leading whitespace before a quoted field (discarded).

=item *

Doubled-quote escaping: C<"she said ""hello""> becomes C<she said "hello">.

=item *

Backslash-escaped quotes: C<"she said \"hello\""> becomes C<she said "hello">. So a
quoted field can't end in a backslash (see C<csv> under L</encode>).

=item *

A trailing line ending (C<\n>, C<\r\n> or C<\r>), which is removed.

=back

Does not support multi-line fields (newlines inside quoted strings). A quote
still open at the end of the line warns, without repeating the line, and the
rest of the line is returned as the last field.

=head3 Examples

  split_csv('one,two,three')
  # => ('one', 'two', 'three')

  split_csv(q{one,"two,three",four})
  # => ('one', 'two,three', 'four')

  split_csv(q{name,'90s music,rock})
  # => ('name', q{'90s music}, 'rock')   single quotes are ordinary

  split_csv('one,  "two,three",four')
  # => ('one', 'two,three', 'four')   leading whitespace discarded

  split_csv(q{one,"she said ""hello""",three})
  # => ('one', 'she said "hello"', 'three')   doubled quotes

  split_csv(q{one,"she said \"hello\"",three})
  # => ('one', 'she said "hello"', 'three')   quotes with a backslash

=cut

sub split_csv {
return shift->_method('split_csv') if (ref $_[0] && _is_self($_[0]));    # $e->split_csv
my ($str) = @_;
_no_refs('split_csv', $str);
$str = '' unless defined $str;
$str =~ s/(?:\r\n|\n|\r)\z//;    # a line read from a file keeps its ending
my (@fields, $quoted);
my $field = '';
my $blank = 1;    # only white space in the field so far, so a quote can still open it
# In runs of ordinary characters, not one at a time
while ($str =~ /\G([^",\\]+|.)/gs) {
	my $part = $1;
	if ($quoted) {
		if ($part eq '"') {
			if ($str =~ /\G"/gc) { $field .= '"'; }    # doubled
			else { $quoted = 0; $blank = $field !~ /\S/; }
		}
		elsif ($part eq '\\' && $str =~ /\G"/gc) { $field .= '"'; }    # with a backslash
		else { $field .= $part; }
	}
	elsif ($part eq '"' && $blank) { $quoted = 1; $field = ''; }    # discards the white space
	elsif ($part eq ',') { push @fields, $field; $field = ''; $blank = 1; }
	else { $field .= $part; $blank = 0 if ($blank && $part =~ /\S/); }
}
push @fields, $field;
Vertigan::Logging::warning 'split_csv: unterminated quote; returning the fields read so far' if $quoted;
return @fields;
}

=head2 lckeys

  my %lc  = lckeys(%opts);            # flatten keys from a flat list
  my $ref = lckeys(\%opts);           # or pass a hash reference
  my %lc  = lckeys(Name=>'Alice', Age=>30);  # inline hash

  # context-sensitive return
  my %h   = lckeys(\%opts);           # list context  -> flat hash
  my $ref = lckeys(\%opts);           # scalar context -> hash reference

Returns a copy of a hash with every key case-folded to lowercase via Perl's
C<fc> operator. The original hash is not modified. It croaks on a list with
an odd number of elements. Where two keys differ only in case, the value kept is that
of the last in C<sort> order, so C<name> wins over C<Name>.

C<fc> is used rather than C<lc> so that Unicode case-folding rules are applied
correctly: for example, the German sharp-s (C<\x{df}>) folds to C<ss>.

B<Arguments>

Accepts the hash in either of two forms:

=over 4

=item A hash reference

  lckeys(\%opts)

=item A flat key/value list

  lckeys(%opts)
  lckeys(Name => 'Alice', Age => 30)

=back

B<Return value>

In list context returns a flat hash (C<%h = lckeys(...)>).
In scalar context returns a hash reference (C<$ref = lckeys(...)>).

B<Example>

  my %raw = (Name => 'Alice', AGE => 30, 'Content-Type' => 'text/html');
  my %lc  = lckeys(%raw);
  # %lc is (name => 'Alice', age => 30, 'content-type' => 'text/html')

=cut
sub lckeys {
return shift->_method('lckeys', @_) if (ref $_[0] && _is_self($_[0]));    # $e->lckeys(...)
my (%k,$p);
if (ref $_[0] eq 'HASH') { $p = shift; }
else {
	Carp::croak 'lckeys: needs a hash reference or a list of key/value pairs' if (@_ % 2);
	%{$p} = @_;
}
for (sort keys %{$p}) { $k{ fc $_ } = $p->{$_}; }    # sorted, so of Key and key it is always key that wins
if (wantarray) { return %k; }
else { return \%k; }
}

sub END {
}

# The scheme a name stands for: folded, with the longer names of nf and nfk
sub _scheme {
my $name = fc $_[0];
return $name =~ /\An(?:atural)?form(k?)\z/ ? "nf$1" : $name;
}

# True if Perl's Encode has an encoding of this name. Looking can load a module
sub _known {
my ($name) = @_;
local ($@, $!, $SIG{__DIE__});
return defined Encode::find_encoding($name);
}

# What Encode is to call for bytes that an encoding doesn't have: they become the
# characters of those numbers (ISO-8859-1). An old Encode, up to Perl 5.26, needs
# those as UTF-8 bytes. It must never be given a string with the UTF-8 flag on: it
# then writes past the end of its buffer. Which it is, is found by trying it.
sub _keep_bytes {
state $code = do {
	my $plain = sub { return join '', map { chr } @_; };
	my $utf8  = sub { my $s = join '', map { chr } @_; utf8::encode($s); return $s; };
	Encode::decode('cp1252', "\x80\x81", $utf8) eq "\x{20AC}\x{81}" ? $utf8 : $plain;
};
return $code;
}

# Croaks if an object can't hold the value. $who is the function that was called
sub _can_hold {
my ($who, $in) = @_;
my $type = ref $in;
return if (!$type || $type =~ /\A(?:SCALAR|ARRAY|HASH)\z/ || Scalar::Util::blessed($in));
Carp::croak "$who: needs a string, or a reference to a string, an array or a hash, not a $type reference";
}

# Croaks if a value that is to be text is a plain reference, which would come out
# as its address ("HASH(0x...)"). Objects are let through, as they may stringify.
sub _no_refs {
my $who = shift;
for (@_) { Carp::croak "$who: needs text, not a " . ref($_) . ' reference' if (ref $_ && !Scalar::Util::blessed($_)); }
return;
}

# Behind octets() and the encodings that work on bytes
sub _octets {
my $s = shift;
return $s unless defined $s;
utf8::encode($s) if ($s =~ /[^\x00-\xFF]/ || ($UNICODE && utf8::is_utf8($s)));
return $s;
}

# What the json and yaml decoders are given: one string of UTF-8, not a list. Text
# (see _octets) becomes its UTF-8, and so in character mode does a string that
# can't be UTF-8 bytes, as theirs must be.
sub _utf8_in {
my $str = _octets(@_ > 1 ? join('', @_) : $_[0]);
if ($UNICODE && defined $str && !utf8::is_utf8($str) && $str =~ /[\x80-\xFF]/) {
	my $try = $str;
	utf8::encode($str) unless (utf8::decode($try));
}
return $str;
}

# Behind decode('utf8') for bytes that are not all UTF-8: what is valid is decoded,
# and every other byte becomes the character of that number (ISO-8859-1). Done
# here because Encode's own handling of bad bytes differs between versions.
sub _salvage {
my ($bytes) = @_;
my $out = '';
while ($bytes =~ /\G(?:((?:[\x00-\x7F]|[\xC2-\xDF][\x80-\xBF]|\xE0[\xA0-\xBF][\x80-\xBF]
		|[\xE1-\xEC\xEE\xEF][\x80-\xBF]{2}|\xED[\x80-\x9F][\x80-\xBF]|\xF0[\x90-\xBF][\x80-\xBF]{2}
		|[\xF1-\xF3][\x80-\xBF]{3}|\xF4[\x80-\x8F][\x80-\xBF]{2}){1,1000})|(.))/gsx) {
	my ($good, $bad) = ($1, $2);
	utf8::decode($good) if (defined $good);
	$out .= defined $good ? $good : $bad;
}
utf8::upgrade($out);    # text, for character mode
return $out;
}

# Behind the methods: $who of the value held, as a new object that holds the
# result. Undef ends the chain. The functions above that are methods too come here
# when called on an object.
sub _method {
my ($self, $who, @args) = @_;
my $next = bless { %{$self} }, ref $self;
return $next if ($self->{'failed'});
if ($who eq 'split_csv' || $who eq 'decoded' && fc $args[0] eq 'csv') { $next->{'scalar'} = [ $self->_result($who, @args) ]; }
else { $next->{'scalar'} = $self->_result($who, @args); }
$next->{'failed'} = 1 unless (defined $next->{'scalar'});
return $next;
}

# The plain result, in the caller's context
sub _result {
my ($self, $who, @args) = @_;
return if ($self->{'failed'});    # given an object whose chain failed; reported then
my $v = $self->{'scalar'};
if ($who eq 'lckeys') {    # of the arguments, or else of what it holds
	return lckeys(@args ? @args : ref $v eq 'ARRAY' ? @{$v} : defined $v ? ($v) : ());
}
if ($who eq 'encoded') {
	my $type = shift @args;
	my $name = fc $type;
	return encode($type, $v, @args) if ($name eq 'json' || $name eq 'yaml');
	if ($name eq 'csv') {
		# encode takes a hash at the end as its options, so there is always one
		push @args, {} unless (ref $args[-1] eq 'HASH');
		return encode($type, $self->_parts($who), @args);
	}
	return encode($type, $self->_text($who), @args);
}
my $text = $self->_text($who);
return octets($text)    if ($who eq 'octets');
return split_csv($text) if ($who eq 'split_csv');
my $first = shift @args;    # decoded's type, safe's handler or erase's preset
return erase($first, $text) if ($who eq 'erase');
return $who eq 'safe' ? safe($first, $text, @args) : decode($first, $text, @args);
}

# The strings held: an array's elements, or the one value. $who is the method, for
# the message if one is a plain reference.
sub _parts {
my ($self, $who) = @_;
my $v = $self->{'scalar'};
my @parts = (ref $v eq 'ARRAY') ? @{$v} : ($v);
_no_refs($who, @parts);
return @parts;
}

# The same as one string; a value that isn't an array is returned as it is
sub _text {
my ($self, $who) = @_;
my @parts = $self->_parts($who);
return (ref $self->{'scalar'} eq 'ARRAY') ? join('', @parts) : $parts[0];
}

# True if a function above was called as a method of an object new made. Only
# called for a reference, so that plain calls stay fast.
sub _is_self { return Scalar::Util::blessed($_[0]) && $_[0]->isa(__PACKAGE__); }

# Looks up a handler of safe or a preset of erase by name: a code ref that takes
# the value, or undef if there is none, which safe croaks on and erase takes for a
# pattern. A safe handler that removes what an erase preset does is that preset.
sub _handler {
my ($for, $name) = @_;
state $table;    # filled once, on the first call
unless ($table) {
	my %erase = (
		# HTML comments: non-greedy so separate comments don't merge; /s for multi-line
		htmlcomments => sub { (my $s = shift) =~ s/<!--.*?-->//gs; $s },
		# tags only: cosmetic plaintext extraction, NOT an XSS boundary; /s catches multi-line tags
		html     => sub { (my $s = shift) =~ s/<.*?>//gs; $s },
		# <script>/<style> blocks *including their contents*: for clean text excerpts
		scripts  => sub {
			my $s = shift;
			my ($out, $from, %unclosed) = ('', 0);
			while ($s =~ /<(script|style)\b/gi) {
				my ($start, $tag) = ($-[0], lc $1);
				next if ($unclosed{$tag});    # looked for once, not again from every tag
				if ($s =~ m{</$tag>}gci) { $out .= substr($s, $from, $start - $from); $from = pos $s; }
				else { $unclosed{$tag} = 1; }
			}
			return $out . substr($s, $from);
		},
		# collapse whitespace runs to one space and trim: tidy a string for single-line display
		squeeze  => sub { (my $s = shift) =~ s/\s+/ /g; $s =~ s/^ | $//g; $s },
		# control & zero-width characters: display hygiene / de-spoofing
		# (bidi overrides and isolates can make text display in a different order
		# from how it is stored, so they are removed as well)
		# U+0080 to U+009F are controls too. In a string of bytes those are mostly
		# parts of UTF-8 characters, so there only the UTF-8 for one is removed.
		controls => sub { (my $s = shift) =~ s/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2060}\x{2066}-\x{2069}\x{061C}\x{FEFF}]//g; if (utf8::is_utf8($s)) { $s =~ s/[\x80-\x9F]//g; } else { $s =~ s/\xC2[\x80-\x9F]//g; } $s },
		# ASCII only: \W would keep accented letters, and half of a UTF-8 byte pair
		nonword => sub { (my $s = shift) =~ s/[^A-Za-z0-9_]//g; $s },
		# ".." path segments only, with any separators after them; ".." inside a
		# name (file..txt) is left alone
		dirdots => sub { my $s = shift; 1 while $s =~ s{(?:^|(?<=[/\\]))\.\.(?:[/\\]+|\z)}{}g; $s; }
	);
	my %safe = (
		log => sub {
			my $s = shift;
			return 'undef' unless defined $s;
			$s =~ s/[^\x20-\x7e]/?/g;
			$s = substr($s, 0, 40) . '...' if (length $s > 40);
			return $s;
		},
		html => sub { return _esc_html($_[0]); },
		shell => sub {
			# One word for a POSIX shell: nothing is special inside single quotes
			# but the quote itself. No argument can hold a NUL.
			my $s = _octets(defined $_[0] ? $_[0] : '');
			Carp::croak 'safe: shell input contains a NUL' if ($s =~ /\x00/);
			$s =~ s/'/'\\''/g;
			return "'$s'";
		},
		sql => sub {
			# SQL-standard string-literal content escaping. Reject backslash and
			# NUL because their treatment differs between SQL engines/modes.
			# The caller must still quote the result; this is not for identifiers.
			return undef unless defined $_[0];
			my $s = $_[0];
			Carp::croak 'safe: sql input contains backslash or NUL; use a bound value' if $s =~ /[\\\x00]/;
			$s =~ s/'/''/g;
			return $s;
		},
	);
	for my $shared (qw(controls nonword)) {
		my $code = $erase{$shared};
		$safe{$shared} = sub { return $code->(defined $_[0] ? $_[0] : ''); };
	}
	$table = { erase => \%erase, safe => \%safe };
}
return $table->{$for}{$name};
}

# An exception message without its trailing " at FILE line N." (the (?! at )
# keeps an earlier " at " in the message, such as "at character offset 5").
sub _bare {
my $msg = shift;
$msg = '' unless defined $msg;
$msg =~ s/\n\t.*//s;    # the backtrace that -MCarp=verbose adds
$msg =~ s/ at (?:(?! at ).)+? line \d+\.?\s*\z//s;
$msg =~ s/\s+\z//;    # messages carry no trailing newline
return $msg;
}

# Compiles a pattern the calling code supplied. An invalid one is a mistake in
# that code, so croak at its line, with Perl's reason. $shown is what to name
# in the message when it differs from $src (a character class without []).
sub _compile {
my ($who, $what, $src, $shown) = @_;
$shown = $src unless defined $shown;
my ($rx, $why);
{
	local ($@, $SIG{__DIE__});    # leave the caller's $@ alone, and its handler out of it
	$rx = eval { qr/$src/ };
	$why = _bare($@) unless (defined $rx);
}
Carp::croak "$who: invalid $what '$shown': $why" if (defined $why);
return $rx;
}

# Runs a serialiser ($code) over the data. Data it cannot represent, such as
# a code ref in JSON, is a mistake in the calling code: croak at its line.
sub _serialise {
my ($scheme, $code, @data) = @_;
my ($out, $why);
{
	local ($@, $!, $SIG{__DIE__});
	$why = _bare($@) unless (eval { $out = $code->(@data); 1 });
}
Carp::croak "encode: $scheme cannot represent that data: $why" if (defined $why);
return $out;
}

# The JSON encoder and decoder: the best module installed, made once. A text
# that is only a string, number, true, false or null is valid JSON (RFC 8259),
# but some of these modules, and old versions of the core one, refuse it unless
# allow_nonref is on, so it is set for all of them. Cpanel::JSON::XS alone
# refuses an object with a repeated key, unless allow_dupkeys is on; with it, the
# last value is used, as by the others.
sub _json {
state $json = do {
	my $class;
	local ($@, $!, $SIG{__DIE__});
	for (qw(Cpanel::JSON::XS JSON::XS)) { if (eval "require $_; 1") { $class = $_; last; } }
	unless ($class) { require JSON::PP; $class = 'JSON::PP'; }
	my $new = $class->new->utf8->allow_nonref;
	$new->allow_dupkeys if ($new->can('allow_dupkeys'));
	$new;
};
return $json;
}

# The YAML module to use, loaded once: the best one installed
sub _yaml {
state $with = do {
	local ($@, $!, $SIG{__DIE__});
	if (eval { require YAML::XS; 1 }) { 'YAML::XS'; }
	elsif (eval { require YAML::PP; 1 }) { 'YAML::PP'; }
	else { require CPAN::Meta::YAML; 'CPAN::Meta::YAML'; }
};
return $with;
}

# True if the data refers to itself, which only YAML::XS allows, and which Perl
# would never free: it is then emptied, so that it can be. Goes through each array
# and hash once, without recursion, as the data comes from outside.
sub _cut_cycles {
my @todo = grep { ref } @_;
my (%state, @all, $found);    # state: 1 while inside it, 2 when done
while (@todo) {
	my $node = $todo[-1];
	my $id   = Scalar::Util::refaddr($node);
	if ($state{$id}) { $state{$id} = 2; pop @todo; next; }
	$state{$id} = 1;
	push @all, $node;
	my $type = Scalar::Util::reftype($node);
	for my $in ($type eq 'ARRAY' ? @{$node} : $type eq 'HASH' ? values %{$node} : $type eq 'REF' ? ${$node} : ()) {
		next unless ref $in;
		my $was = $state{ Scalar::Util::refaddr($in) } // 0;
		if ($was == 1) { $found = 1; }
		elsif (!$was) { push @todo, $in; }
	}
}
return 0 unless $found;
for my $node (@all) {
	my $type = Scalar::Util::reftype($node);
	if ($type eq 'ARRAY') { @{$node} = (); }
	elsif ($type eq 'HASH') { %{$node} = (); }
	elsif ($type eq 'REF') { ${$node} = undef; }
}
return 1;
}

# encode('json') in character mode: the encoder's UTF-8 made ASCII, with each
# character outside ASCII as a \uXXXX escape (a surrogate pair above
# U+FFFF). JSON syntax is ASCII, so such characters can only be inside
# strings, where an escape means the same. Off, the UTF-8 is returned as it is.
sub _json_ascii {
my $s = shift;
return $s unless ($UNICODE && defined $s && $s =~ /[^\x00-\x7F]/);
utf8::decode($s);
$s =~ s{([^\x00-\x7F])}{
	my $c = ord $1;
	$c < 0x10000 ? sprintf('\\u%04x', $c)
	             : sprintf('\\u%04x\\u%04x', 0xD800 + (($c - 0x10000) >> 10), 0xDC00 + (($c - 0x10000) & 0x3FF))
}ge;
return $s;
}

# Reports a decode failure (bad outside data) and returns false: bare, so
# undef or () by context. With decode's error option the message goes into the
# caller's variable instead and error() is not called, so nothing is logged
# and a :fatal import does not croak: the caller has chosen to handle it.
sub _derr {
if (my $to = $CAP{'err'}) { ${$to} = $_[0]; return; }
Vertigan::Logging::error $_[0];
return;
}

# Runs a parser ($code) over outside data and returns the list it produced as
# an array ref. Input it cannot parse is an operational failure: report it and
# return nothing. The report says where, but never quotes the input, which
# parser messages tend to do (and which may be a secret), so that part is cut.
sub _parse {
my ($scheme, $code) = @_;
my (@r, $why);
{
	# The caller's $@ is left alone, and its handler isn't shown the input either
	local ($@, $!, $SIG{__DIE__});
	$why = _bare($@) unless (eval { @r = $code->(); 1 });
}
return \@r unless (defined $why);
if ($scheme eq 'json') { $why =~ s/\s*\(before .*//s; }    # the quoted input
elsif ($why ne $CYCLE) {
	# YAML parsers quote the offending text, some after saying which line.
	# Keep only a line number, found outside any quotes.
	$why =~ s/'[^']*'//g;
	$why =~ s/"[^"]*"//g;
	$why = ($why =~ /\bline:?\s+(\d+)/i) ? "error at line $1" : 'syntax error';
}
return _derr("decode: cannot parse $scheme input: $why");
}

# encode('csv')'s options: safe => 1 guards against spreadsheet formulas
sub _csv_opts {
my $opt = shift;
return 0 unless $opt;
my %o = lckeys($opt);
my $safe = delete $o{'safe'};
Carp::croak "encode: unknown option '" . safe('log', (sort keys %o)[0]) . "'" if (%o);
return $safe ? 1 : 0;
}

sub _esc_csv {
my $safe = shift;
my @jenna;
for (@_) {
	my $ortega = $_;
	# A cell that starts with = + - @ tab or CR runs as a formula when a
	# spreadsheet opens the file. A leading ' makes it text; plain numbers
	# (-5, +61412345678, 1.5) are not formulas and are left alone.
	$ortega = "'$ortega" if ($safe && defined $ortega && $ortega =~ /\A[=+\-@\t\r]/ && $ortega !~ /\A[+-]?\d+(?:\.\d+)?\z/);
	if ($ortega !~ /[,"\n\r]/) { push @jenna, $ortega; }  # no quoting needed
	else {
		$ortega =~ s/"/""/g;                                # doubled-quote escape
		push @jenna, qq{"$ortega"};
	}
}
return @jenna;
}

sub _esc_html {
my $str   = shift // '';
my $range = shift;
# HTML::Escape is only a speed-up. It escapes the six characters below and also { and
# }, which are turned back, so the output is the same whether or not it is
# installed. In the output &#123; can only be a brace, as an & is now &amp;.
state $has_escape = do { local ($@, $!, $SIG{__DIE__}); eval { require HTML::Escape; 1 } };
if ($has_escape && !defined $range) {
	$str = HTML::Escape::escape_html($str);
	$str =~ s/&#(12[35]);/chr $1/ge;
	return $str;
}
state %esc;    # filled once, on the first call
%esc = ('&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;',
        "'" => '&#39;', '`' => '&#96;') unless %esc;
my $rx;
if (defined $range) { $rx = _compile('encode', 'html character class', "[$range]", $range); }
else { state $default = qr/[&<>"'`]/; $rx = $default; }
$str =~ s/($rx)/exists $esc{$1} ? $esc{$1} : sprintf('&#x%X;', ord $1)/ge;
return $str;
}

sub _unesc_html {
my $str = shift // '';

state $has_entities = do { local ($@, $!, $SIG{__DIE__}); eval { require HTML::Entities; } };
if ($has_entities) {
	# It would make control characters of these (see _numeric)
	$str =~ s/&#(?:0*(12[89]|1[345][0-9])(?![0-9])|[xX]0*([89][0-9a-fA-F])(?![0-9a-fA-F]));?/_numeric('', $1 \/\/ hex $2)/ge;
	return HTML::Entities::decode_entities($str);
}

# Pure-Perl fallback: numeric entities and HTML 4's named entities (plus
# &apos;), as name and code point. Single pass so &amp;lt; correctly
# decodes to &lt; (not <).
state %named;    # filled once, on the first call
%named = qw(
	quot 34 amp 38 apos 39 lt 60 gt 62 nbsp 160 iexcl 161 cent 162 pound 163
	curren 164 yen 165 brvbar 166 sect 167 uml 168 copy 169 ordf 170 laquo 171
	not 172 shy 173 reg 174 macr 175 deg 176 plusmn 177 sup2 178 sup3 179
	acute 180 micro 181 para 182 middot 183 cedil 184 sup1 185 ordm 186
	raquo 187 frac14 188 frac12 189 frac34 190 iquest 191 Agrave 192 Aacute 193
	Acirc 194 Atilde 195 Auml 196 Aring 197 AElig 198 Ccedil 199 Egrave 200
	Eacute 201 Ecirc 202 Euml 203 Igrave 204 Iacute 205 Icirc 206 Iuml 207
	ETH 208 Ntilde 209 Ograve 210 Oacute 211 Ocirc 212 Otilde 213 Ouml 214
	times 215 Oslash 216 Ugrave 217 Uacute 218 Ucirc 219 Uuml 220 Yacute 221
	THORN 222 szlig 223 agrave 224 aacute 225 acirc 226 atilde 227 auml 228
	aring 229 aelig 230 ccedil 231 egrave 232 eacute 233 ecirc 234 euml 235
	igrave 236 iacute 237 icirc 238 iuml 239 eth 240 ntilde 241 ograve 242
	oacute 243 ocirc 244 otilde 245 ouml 246 divide 247 oslash 248 ugrave 249
	uacute 250 ucirc 251 uuml 252 yacute 253 thorn 254 yuml 255 OElig 338
	oelig 339 Scaron 352 scaron 353 Yuml 376 fnof 402 circ 710 tilde 732
	Alpha 913 Beta 914 Gamma 915 Delta 916 Epsilon 917 Zeta 918 Eta 919
	Theta 920 Iota 921 Kappa 922 Lambda 923 Mu 924 Nu 925 Xi 926 Omicron 927
	Pi 928 Rho 929 Sigma 931 Tau 932 Upsilon 933 Phi 934 Chi 935 Psi 936
	Omega 937 alpha 945 beta 946 gamma 947 delta 948 epsilon 949 zeta 950
	eta 951 theta 952 iota 953 kappa 954 lambda 955 mu 956 nu 957 xi 958
	omicron 959 pi 960 rho 961 sigmaf 962 sigma 963 tau 964 upsilon 965 phi 966
	chi 967 psi 968 omega 969 thetasym 977 upsih 978 piv 982 ensp 8194
	emsp 8195 thinsp 8201 zwnj 8204 zwj 8205 lrm 8206 rlm 8207 ndash 8211
	mdash 8212 lsquo 8216 rsquo 8217 sbquo 8218 ldquo 8220 rdquo 8221
	bdquo 8222 dagger 8224 Dagger 8225 bull 8226 hellip 8230 permil 8240
	prime 8242 Prime 8243 lsaquo 8249 rsaquo 8250 oline 8254 frasl 8260
	euro 8364 image 8465 weierp 8472 real 8476 trade 8482 alefsym 8501
	larr 8592 uarr 8593 rarr 8594 darr 8595 harr 8596 crarr 8629 lArr 8656
	uArr 8657 rArr 8658 dArr 8659 hArr 8660 forall 8704 part 8706 exist 8707
	empty 8709 nabla 8711 isin 8712 notin 8713 ni 8715 prod 8719 sum 8721
	minus 8722 lowast 8727 radic 8730 prop 8733 infin 8734 ang 8736 and 8743
	or 8744 cap 8745 cup 8746 int 8747 there4 8756 sim 8764 cong 8773
	asymp 8776 ne 8800 equiv 8801 le 8804 ge 8805 sub 8834 sup 8835 nsub 8836
	sube 8838 supe 8839 oplus 8853 otimes 8855 perp 8869 sdot 8901 lceil 8968
	rceil 8969 lfloor 8970 rfloor 8971 lang 9001 rang 9002 loz 9674 spades 9824
	clubs 9827 hearts 9829 diams 9830
) unless %named;
$str =~ s{
	( & (?:
			\#[xX]([0-9a-fA-F]+) ;    # hex numeric
		| \#([0-9]+) ;              # decimal numeric
		| ([a-zA-Z][a-zA-Z0-9]*) ;  # named
	) )
}{
	my ($entity, $hex, $dec, $name) = ($1, $2, $3, $4);
		defined $hex          ? _numeric($entity, $hex =~ /\A0*([0-9a-fA-F]{1,6})\z/ ? hex($1) : 0)
	: defined $dec          ? _numeric($entity, $dec =~ /\A0*([0-9]{1,7})\z/ ? $1 : 0)
	: exists $named{$name}  ? chr($named{$name})
	: $entity               # unknown named entity: leave as-is
}gex;
return $str;
}

# The character for a numeric entity. As HTML::Entities does, one that stands for no
# character (0, or above U+10FFFF) is left as it is, and a surrogate is U+FFFD. From
# 128 to 159 it is the Windows-1252 character, as in browsers and the HTML standard:
# old mail has &#146; for an apostrophe. That has none for five of them.
sub _numeric {
my ($entity, $n) = @_;
state $windows = [
	0x20AC, 0x81,   0x201A, 0x192,  0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F,
	0x90,   0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178,
];
$n = $windows->[$n - 128] if ($n >= 128 && $n <= 159);
return $entity if ($n < 1 || $n > 0x10FFFF);
return ($n >= 0xD800 && $n <= 0xDFFF) ? "\x{FFFD}" : chr $n;
}

sub _encb32 {
state $alpha = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
my $bytes = join('', @_);
my $bits  = unpack('B*', $bytes);
my $rem   = length($bits) % 5;
$bits .= '0' x (5 - $rem) if $rem;
my $out = '';
while (length($bits) >= 5) { $out .= substr($alpha, oct('0b' . substr($bits, 0, 5, '')), 1); }
$out .= '=' x ((8 - length($out) % 8) % 8);
return $out;
}

# Behind decode('base16'). Only hex digit pairs are valid. Errors give the
# position, never the input, which may be a key or other secret. Every decode
# failure is a bare return: undef, or () in list context, so that
# "if (my @r = decode(...))" is false. An explicit undef would be true there.
sub _decb16 {
my $str = join('', @_);
if ($str =~ /[^0-9a-fA-F]/) {
	return _derr('decode: base16 input has an invalid character at position ' . ($-[0] + 1));
}
if (length($str) % 2) {
	return _derr('decode: base16 input has an odd number of digits');
}
return pack('H*', $str);
}

# Behind decode('url64') and decode('phc64'); see _decb16 on the messages. Each result
# has one spelling, apart from the padding, so two tokens can't pass for one.
sub _dec64 {
my ($scheme, $str) = @_;
{ local ($@, $!); require MIME::Base64; }
$str =~ s/={1,2}\z//;
my $bad = $scheme eq 'url64' ? qr/[^A-Za-z0-9_\-]/ : qr/[^A-Za-z0-9+\/]/;
if ($str =~ $bad) { return _derr("decode: $scheme input has an invalid character at position " . ($-[0] + 1)); }
(my $std = $str) =~ tr{-_}{+/};
my $out = MIME::Base64::decode_base64($std . '=' x (-length($std) % 4));
(my $again = MIME::Base64::encode_base64($out, '')) =~ s/=+\z//;
if ($again ne $std) { return _derr("decode: $scheme input is cut short, or has stray bits at the end"); }
return $out;
}

# Behind decode('base32'); see _decb16 on the messages.
sub _decb32 {
state $alpha  = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
state %lookup;    # filled once, on the first call
%lookup = map { substr($alpha, $_, 1) => $_ } 0..31 unless %lookup;
my $str = join('', @_);
$str =~ s/=+$//;
my $bits = '';
my $at = 0;
for my $c (split //, $str) {
	$at++;
	unless ($c =~ /[A-Za-z2-7]/) {    # not by uc, which makes an S of U+017F
		return _derr("decode: base32 input has an invalid character at position $at");
	}
	$bits .= sprintf('%05b', $lookup{uc $c});
}
my $rem = length($bits) % 8;
$bits = substr($bits, 0, length($bits) - $rem) if $rem;
return pack('B*', $bits);
}

sub _encb64 {
my $bytes = shift;
my @alpha = ('.', '/', 0..9, 'A'..'Z', 'a'..'z');  # 64 chars
my $out = '';
my @b = map { ord($_) } split //, $bytes;
while (@b) {
	my ($b0, $b1, $b2) = (shift(@b) // 0, shift(@b) // 0, shift(@b) // 0);
	$out .= $alpha[ $b0 & 0x3f];
	$out .= $alpha[($b0 >> 6) | (($b1 & 0x0f) << 2)];
	$out .= $alpha[($b1 >> 4) | (($b2 & 0x03) << 4)];
	$out .= $alpha[ $b2 >> 2];
}
return $out;
}

# Behind decode('crypt64') and its alias b64; see _decb16 on the messages.
# Any length is accepted, as real crypt strings are not padded to 4.
sub _decb64 {
my $str = shift;
if ($str =~ m{[^./0-9A-Za-z]}) {
	return _derr('decode: crypt64 input has an invalid character at position ' . ($-[0] + 1));
}
my %alpha = map { ('.', '/', 0..9, 'A'..'Z', 'a'..'z')[$_] => $_ } 0..63;
my $out = '';
my @c = map { $alpha{$_} } split //, $str;
while (@c) {
	my ($c0, $c1, $c2, $c3) = (shift(@c) // 0, shift(@c) // 0, shift(@c) // 0, shift(@c) // 0);
	my $b0 =  $c0        | (($c1 & 0x03) << 6);
	my $b1 = ($c1 >> 2)  | (($c2 & 0x0f) << 4);
	my $b2 = ($c2 >> 4)  | ( $c3         << 2);
	$out .= chr($b0) . chr($b1) . chr($b2);
}
return $out;
}

sub _enchex {
my $n = shift;
return '0' unless defined $n;
require Scalar::Util;
unless (Scalar::Util::looks_like_number($n)) { Vertigan::Logging::error "encode: hex needs a number, not '" . safe('log', $n) . "'"; return; }
$n = $n + 0;
# From 2**64, %x saturates. The integer just below it compares as equal to it
return ($n == int($n) && (abs($n) < 2**64 || "$n" eq '18446744073709551615'))
	? ($n < 0 ? '-' . sprintf('%x', -$n) : sprintf('%x', $n))
	: $] >= 5.022 ? sprintf('%a', $n) : _hexfloat($n);
}

# C99 hex-float for Perls before 5.22, whose sprintf lacks %a. Reads the
# IEEE 754 bits directly, so the result is exact for doubles.
sub _hexfloat {
my $n = shift;
my $h = unpack 'H16', pack 'd>', $n;    # sign/exponent/mantissa as 16 hex digits
my $e = hex(substr $h, 0, 3) & 0x7ff;
return "$n" if $e == 0x7ff;             # Inf or NaN
(my $m = substr $h, 3) =~ s/0+$//;
return (hex(substr $h, 0, 1) & 8 ? '-' : '') . ($e ? '0x1' : '0x0') . (length $m ? ".$m" : '')
	. sprintf('p%+d', $e ? $e - 1023 : ($m ? -1022 : 0));
}

sub _dechex {
my $s = shift;
no warnings qw(portable overflow);    # hex() above 0xffffffff is fine on 64-bit Perls
return 0 unless defined $s && length $s;
my ($minus, $num) = $s =~ /\A\s*(-?)(\S+)\s*\z/ or return _derr('decode: hex input is not a hexadecimal number');
my $sign = $minus ? -1 : 1;
# Hex floats (C99 %a format) are parsed by hand: Perl's string-to-number
# conversion does not understand them.
if ($num =~ /\A(?:0x)?([0-9a-f]*)(?:\.([0-9a-f]*))?p([+-]?[0-9]+)\z/i && length($1 . ($2 // ''))) {
	my ($int, $frac, $exp) = ($1, $2 // '', $3);
	my ($n, $f) = (0, 0);
	$n = $n * 16 + hex $_ for (split //, $int);
	$f = ($f + hex $_) / 16 for (reverse split //, $frac);
	return $n + $f ? $sign * ($n + $f) * 2 ** $exp : 0;
}
return $sign * $num if $num =~ /\A(?:inf(?:inity)?|nan)\z/i;
unless ($num =~ /\A(?:0x)?0*([0-9a-f]+)\z/i) {
	return _derr('decode: hex input is not a hexadecimal number');
}
return _derr('decode: hex input is larger than 64 bits') if (length $1 > 16);
return $sign * hex($1);
}

1;

__END__

=head1 AUTHOR

Steven Vertigan. C<steve@vertigan.au>

=head1 ACKNOWLEDGEMENTS

=over 4

=item *

Although originally coded by hand most parts of this module have been reviewed
for security and improved by Claude Opus & Sonnet 4.8 to 5.6.

=back

=head1 LICENSE

This library is free software. You may distribute it under the same terms
as Perl itself.

=cut
