=head1 NAME

Vertigan::String - A general-purpose string library

=head1 VERSION

Version 0.0.7

=head1 SYNOPSIS

  use Vertigan::String qw(:all);

  # Encoding and decoding
  my $pct  = encode('http',   'hello world');       # 'hello%20world'
  my $html = encode('html',   '<b>');               # '&lt;b&gt;'
  my $json = encode('json',   { name => 'Alice' }); # '{"name":"Alice"}'
  my $b64  = encode('base64', $binary_data);
  my $str  = decode('http',   $pct);                # 'hello world'

  # Digests
  my $hex  = digest('sha256_hex', 'some data');

  # String utilities
  my $ord  = ordinal(22);                           # "22nd"
  my $pad  = zeropad(7, 3);                         # "007"
  my $sing = get_single('leaves');                  # "leaf"
  my @cols = split_csv(q{a,"b,c",d});               # ('a', 'b,c', 'd')
  my $tok  = randchars(32);                         # 32-char random token
  my $title = tc('convert to title-case');          # Convert to Title-Case

  # Unicode / taint helpers
  flagutf8(\$str);
  untaint(\$val);

=head1 DESCRIPTION

This used to be the soviet union of generic string handling tool boxes but has
now been split into L<Vertigan::Encode>, L<Vertigan::Date>, L<Vertigan::SVG>
and L<Vertigan::HTML>. It does have a few aces left up its sleeve like
L</interpolate> - an interpolation function for infinitely nested hashes or
L</tally>, a measuring function capable of talking in C<scores> and C<braces>.

Grammar nerds will appreciate constructing professional title case using L</tc>
or converting any plural noun into its singular form with L</get_single>.

The module requires Perl 5.16 or later. L<Digest::MD5>, L<Digest::SHA> and the
other Vertigan modules are each loaded the first time they are needed.

=head1 EXPORTS

=head2 Default exports

The following are imported automatically on C<use Vertigan::String>:

  encode  decode  digest  safe

=head2 Optional exports

Request individually or via a tag:

  use Vertigan::String qw(get_single split_csv zeropad ordinal flagutf8
                          untaint lckeys keycut randchars erase
                          interpolate dive tc ct_eq unicode_mode octets
                          num2word tally tally_of get_date qr_svg encoded
                          decoded);

=head2 Export tags

  use Vertigan::String qw(:io);        # encode decode digest safe
  use Vertigan::String qw(:utils);     # every optional function
  use Vertigan::String qw(:util);      # alias for :utils
  use Vertigan::String qw(:utf);       # flagutf8 encode decode unicode_mode octets
  use Vertigan::String qw(:all);       # everything
  use Vertigan::String qw(:default);   # same as the plain use default
  use Vertigan::String qw(:std);       # same as :default
  use Vertigan::String qw(:fatal);     # :default, with failures made fatal

=head2 The :fatal tag

C<:fatal> may be added to any import list. In the importing package,
C<encode>, C<decode>, C<encoded>, C<decoded>, C<digest>, C<randchars>,
C<num2word>, C<tally>, C<tally_of>, C<get_date> and C<qr_svg> are replaced by
versions that croak at the caller's line, with the reason, whenever the call reports an error;
the error is not also logged. Only the names imported
are covered, so C<qw(encode decode :fatal)> covers just those two, and
C<:fatal> alone covers the defaults. Warnings stay warnings, the other
functions are unchanged, and calls by full name, such as
C<Vertigan::String::decode(...)>, are not covered.

  use Vertigan::String qw(:default randchars :fatal);
  my $key = decode('base32', $text);   # croaks if $text is not base32

=head1 ERRORS

A problem is reported in one of three ways, all through
L<Vertigan::Logging>, and the library never changes how that logging is set
up.

=over 4

=item B<Misuse croaks>

A call the programmer got wrong, such as an unknown C<digest> method, a
wrong reference type, or a pattern that does not compile, croaks at the
caller's line with a message beginning with the function name. These are
mistakes in the code; fix the code rather than testing for them.

=item B<Bad data is reported and returns false>

Data that comes from outside and cannot be handled, such as input to
C<decode> that is malformed, is
reported once at the error level and the call returns false with a bare
C<return>: C<undef> in scalar context and an empty list in list context.
Both are false, including in C<if (my @r = decode(...))>. Read the reason
with C<last_error>, which L<Vertigan::Logging> exports on request. Messages
begin with the function name, hold no secrets, and show outside text only
cleaned (control characters become C<?>) and cut to 40 characters; the
decoders for json, yaml and the like give a position, never the input.

=item B<A caveat warns>

A call that still works, but not as asked, reports a warning and carries on.

=back

A failed call yields no value, so inside a list or hash constructor it shifts
what follows. Assign it to a scalar first: C<< my $v = decode(...) >>.

Each function's failures, in full:

=over 4

=item C<encode>, C<decode>, C<encoded>, C<decoded>, C<safe>, C<erase>, C<split_csv>, C<lckeys>

As L<Vertigan::Encode/ERRORS> says.

=item C<digest>

Croaks on an unknown method, on a plain hash or code reference as input, and on
a plain reference as the key of an HMAC.
Reports and returns false for an HMAC without a key.

=item C<num2word>, C<tally>, C<tally_of>

Report and return undef for infinity and NaN. C<tally> and C<tally_of> croak on
an unknown mode.

=item C<get_date>, C<qr_svg>

As L<Vertigan::Date> and L<Vertigan::SVG> say. C<get_date> also croaks if
Vertigan::Date hasn't been loaded.

=item C<randchars>

Croaks on a range that matches nothing or does not compile. Warns, and
carries on, when no secure random source exists (it uses C<rand>) or the
length is defined but not a positive whole number (it uses 8). Reports and
returns false if the random source cannot be read, and if there is no secure
source and C<fallback> is 0. Croaks on a range with bytes, an unknown
option, or an C<encode> without bytes or with a scheme it doesn't take.

=item C<interpolate>, C<keycut>, C<flagutf8>

Croak on a pattern that does not compile, a bad first argument, pattern or
C<dive> option, an unknown option, or an unsupported reference type, as each
entry says.

=item C<tc>

Croaks on an unknown option.

=item C<untaint>

Croaks on an argument that is not a reference, unless it is undef.

=item C<zeropad>, C<ordinal>, C<get_single>, C<dive>, C<ct_eq>

Have no failure cases.

=back

=head1 CHARACTER MODE

  use Vertigan qw(:Way);              # turns it on, for the whole program
  Vertigan::String::unicode_mode(1);  # the same, by hand

A switch for the whole program, off unless something turns it on, that makes
text inside the program characters, with each library decoding it where it comes
in and encoding it where it goes out. See L<Vertigan::Encode/CHARACTER MODE> for
what it changes. In this module it affects L</digest> (the message and key),
and the functions that come from L<Vertigan::Encode>.

=head1 FUNCTIONS

=cut

package Vertigan::String;
use v5.16;
use warnings;
no warnings 'uninitialized';    # undef input is treated as an empty string throughout
use Carp;
use Scalar::Util ();
use File::Spec ();
use Encode qw(_utf8_on);
use Vertigan::Logging qw(error warning);

# This module and Vertigan::Encode are one unit for Carp, so a croak in either
# reports the line of the program that called them
our @CARP_NOT = qw(Vertigan::Encode);

# The library directory, if this file was found by a relative path ("use lib
# 'lib'"): that path stops working if the program changes directory before a
# module below is loaded
my $LIB;
unless (File::Spec->file_name_is_absolute(__FILE__)) {
	($LIB) = File::Spec->rel2abs(__FILE__) =~ m{\A(.+)[/\\]Vertigan[/\\]String\.pm\z}s;
}

=head2 encode, decode, safe, octets, unicode_mode

  my $pct  = encode('http', $text);             # see Vertigan::Encode
  my $data = decode('json', $body, { error => \my $why });
  my $log  = safe('log', $input);
  my $raw  = octets($string);
  my $was  = unicode_mode(1);

These, L</erase>, L</split_csv> and L</lckeys> pass the call on to the function of the same
name in L<Vertigan::Encode>, which is loaded on the first call to any of them:
L<Vertigan::Encode/encode>, L<Vertigan::Encode/decode>,
L<Vertigan::Encode/safe>, L<Vertigan::Encode/octets> and
L<Vertigan::Encode/unicode_mode> have the details.

B<NB:> A program that calls C<chroot> or gives up its privileges after it starts,
or forks many workers, should load the module first, with
C<use Vertigan::Encode ();>: it may not be readable later, and workers then share
one copy.

=cut

sub encode { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::encode; }
sub decode { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::decode; }
sub safe { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::safe; }
sub octets { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::octets; }
sub unicode_mode { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::unicode_mode; }

=head2 encoded, decoded

  my $html = encoded('html', $string);
  my $b64  = encoded('base64', \@parts, '');   # the parts joined, then encoded
  my $json = encoded('json', \%hash);
  my $line = encoded('csv', \@fields);
  my $data = decoded('json', \@chunks, { error => \my $why });

As C<encode> and C<decode>, for one value that may also be given by reference:
L<Vertigan::Encode/encoded, decoded>, to which the call is passed on. To apply
several encodings one after another, see L<Vertigan::Encode/new>.

=cut

sub encoded { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::encoded; }
sub decoded { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::decoded; }

=head2 untaint

  untaint(\$scalar);
  untaint(\@array);
  untaint(\%hash);

Removes the Perl taint flag from the referenced data by performing a
C</(.*)/s> match and reassigning the captured result, the standard idiom for
satisfying the taint checker. Values are changed in place, and only those that
are tainted.

Arrays and hashes are untainted throughout, however deeply they are nested, and
so is one held by a referenced scalar. Objects, code and other references are
left as they are.

B<This function performs no validation.> Ensure the value is safe before
calling it. This function is a no-op when Perl is not in taint mode (C<-T>).

=head3 Examples

  die "bad input" unless $val =~ /^\d+$/;
  untaint(\$val);

  untaint(\@values);                  # untaint all array elements
  untaint(\%params);                  # untaint all hash values

=cut

sub untaint {
my ($top) = @_;
return unless defined $top;
croak 'untaint: needs a reference' unless ref $top;
return unless ${^TAINT};
state $rx = qr/(.*)/s;
my @todo = ($top);
my %seen;    # a structure may hold itself
while (@todo) {
	my $ref = pop @todo;
	next if $seen{ Scalar::Util::refaddr($ref) }++;
	my $type = ref $ref;
	for ($type eq 'ARRAY' ? @{$ref} : $type eq 'HASH' ? values %{$ref} : $type =~ /\A(?:SCALAR|REF|LVALUE|VSTRING)\z/ ? ${$ref} : ()) {
		if (ref $_) { push @todo, $_; }
		elsif (Scalar::Util::tainted($_) && $_ =~ $rx) { $_ = $1; }    # $_ aliases the value
	}
}
return;
}

=head2 flagutf8

  flagutf8(\$scalar);
  flagutf8(\@array);
  flagutf8(\%hash);
  flagutf8(\$s, \@arr, \%hash);

Sets the UTF-8 flag on strings in the referenced data structure(s) without
re-encoding the underlying bytes. Useful when Perl has incorrectly treated
valid UTF-8 bytes as Latin-1, which is common after reading from databases or
network streams that do not declare their encoding.

Accepts scalar, array, and hash references. Nested structures are traversed
recursively. Under taint mode, affected scalars are untainted before the flag
is set. Croaks if passed any other reference type.

B<Only call this function when you are certain the bytes are already valid
UTF-8.> Calling it on non-UTF-8 data will corrupt strings silently. Prefer
C<Encode::decode('UTF-8', $str)> where possible, as it validates the bytes.

=head3 Examples

  my $str = "caf\xC3\xA9";
  flagutf8(\$str);              # $str is now "caf\x{e9}"

  my @words = ("caf\xC3\xA9", "na\xC3\xAFve");
  flagutf8(\@words);            # ("caf\x{e9}", "na\x{ef}ve")

  my %rec = (name => "Jos\xC3\xA9");
  flagutf8(\%rec);              # (name => "Jos\x{e9}")

  flagutf8(\$str, \@words, \%rec);   # multiple refs in one call
  flagutf8(\%deep_hash);              # nested structures handled recursively

=cut



sub flagutf8 {
for (@_) {
	if (ref $_ eq 'SCALAR') {
		if (${^TAINT} ) { untaint($_); }
		_set_utf8($_);
	}
	elsif (ref $_ eq 'ARRAY') {
		for (@{$_}) {
			if (ref $_ eq '') {
				if (${^TAINT} ) { untaint(\$_); }  # $_ aliases the element
				_set_utf8(\$_);
			}
			else { flagutf8($_); }
		}
	}
	elsif (ref $_ eq 'HASH') {
		my $h = $_;
		for (keys %{$h}) {
			if (ref $h->{$_} eq '') {
				if (${^TAINT} ) { untaint(\$h->{$_}); }  # untaint the value, not the key
				_set_utf8(\$h->{$_});
			}
			else { flagutf8($h->{$_}); }
		}
	}
	else { croak "flagutf8: argument must be a scalar, array or hash reference"; }
}
}

=head2 digest

  my $hex = digest($algorithm, $input);
  my $hex = digest($input);                       # defaults to sha256_hex
  my $mac = digest($hmac_algorithm, $message, $key);  # keyed MAC

Computes a cryptographic digest of C<$input>, or a keyed message
authentication code (HMAC) when an C<*_hmac> algorithm is given. If
C<$algorithm> is omitted, C<sha256_hex> is used. A sole argument is always the
input, even if it is the name of an algorithm; an unknown algorithm name
followed by further arguments croaks rather than hashing anything. A
plain (unblessed) hash or code reference as input croaks too.

=head3 Algorithms

Combine an algorithm name with an optional output suffix:

  md5     md5_hex     md5_base64
  sha1    sha1_hex    sha1_base64
  sha256  sha256_hex  sha256_base64
  sha384  sha384_hex  sha384_base64
  sha512  sha512_hex  sha512_base64

Output suffixes:

=over 4

=item (no suffix)

Raw binary bytes. Contains non-printable characters.

=item C<_hex>

Lowercase hexadecimal string. Most common for storage and display.

=item C<_base64>

Base64-encoded string. Compact; suitable for HTTP headers or cache keys.

=back

=head3 Keyed MACs (HMAC)

For message authentication (proving a message was produced by a holder
of a shared secret, and detecting tampering) use an HMAC algorithm.
These take the message followed by the key as the B<last> argument:

  my $mac = digest($hmac_algorithm, $message, $key);

Available HMAC algorithms (each with the same C<_hex> / C<_base64>
output suffixes as above):

  sha1_hmac    sha1_hmac_hex    sha1_hmac_base64
  sha256_hmac  sha256_hmac_hex  sha256_hmac_base64
  sha384_hmac  sha384_hmac_hex  sha384_hmac_base64
  sha512_hmac  sha512_hmac_hex  sha512_hmac_base64

The key is always the final argument; a missing or undefined key reports an
error and returns false rather than computing an HMAC with an empty key, and a
plain reference as the key croaks.
Everything between the algorithm name and the key is treated as the message,
using the same input forms (plain scalars, scalar ref, array ref) as plain
digests. An HMAC is not the same as C<digest('sha256', $key . $message)>: the
HMAC construction is resistant to length-extension attacks and is the correct
primitive for signing cookies, verifying webhooks, JWT C<HS256>, TOTP, and
similar.

=head3 Input forms

=over 4

=item Plain scalar or list of scalars

Concatenated before hashing. For HMAC, the final argument is the key and
the rest form the message.

=item Scalar reference C<\$str>

Hashed without copying; useful for large strings.

=item Array reference C<\@parts>

Elements concatenated before hashing.

=back

Several are concatenated, whichever forms they are in.

=head3 Examples

  digest('sha256_hex', 'Hello, World!')   # explicit algorithm
  digest('Hello, World!')                 # default sha256_hex
  digest('md5_hex', $data)
  digest('sha256_hex', \$big_string)      # no copy
  digest('sha256_hex', \@parts)           # array ref
  digest('md5_hex', $uid, $session)       # multiple args concatenated

  digest('sha256_hmac', $payload, $key)         # raw HMAC-SHA256 bytes
  digest('sha256_hmac_hex', $payload, $key)     # hex HMAC, e.g. cookie sig
  digest('sha1_hmac', $counter, $secret)        # raw HMAC-SHA1, e.g. TOTP
  digest('sha512_hmac_base64', \@parts, $key)   # message from array ref

  digest('sha384_hex', $der_cert)               # SHA-384, e.g. to pin a certificate

=head3 Notes

L<Digest::MD5> and L<Digest::SHA> are loaded on demand. MD5 and SHA-1 are
for checksums and cache keys; use C<sha256>, C<sha384> or C<sha512> for security-
sensitive purposes. For HMAC, C<sha256_hmac> or stronger is recommended;
C<sha1_hmac> is provided chiefly for protocols that mandate it (e.g.
RFC 6238 TOTP).

A digest is of bytes. A message or key holding a character above C<0xFF>,
such as decoded text or a literal under C<use utf8>, is hashed as its UTF-8
encoding, and so, in L</CHARACTER MODE>, is any string with Perl's UTF-8
flag on; a scalar reference passed in is not changed. Any other string is
hashed as it stands, so without the mode C<"\x{e9}"> is the single byte
C<0xE9>, not its UTF-8 encoding. Encode text first (C<encode('utf8', $text)>)
when the same text must always give the same digest, whatever characters it
holds.

=cut

sub digest {
unshift @_, 'sha256_hex' if (@_ < 2);    # a sole argument is the input, whatever it is
my $d = shift;
state $str_dsp = {    # made once
  md5  => sub { require Digest::MD5; return Digest::MD5::md5(@_); },
  md5_hex  => sub { require Digest::MD5; return Digest::MD5::md5_hex(@_); },
  md5_base64  => sub { require Digest::MD5; return Digest::MD5::md5_base64(@_); },
	sha1 => sub { require Digest::SHA; return Digest::SHA::sha1(@_); },
	sha1_hex => sub { require Digest::SHA; return Digest::SHA::sha1_hex(@_); },
	sha1_base64 => sub { require Digest::SHA; return Digest::SHA::sha1_base64(@_); },
	sha256 => sub { require Digest::SHA; return Digest::SHA::sha256(@_); },
	sha256_hex => sub { require Digest::SHA; return Digest::SHA::sha256_hex(@_); },
	sha256_base64 => sub { require Digest::SHA; return Digest::SHA::sha256_base64(@_); },
	sha512 => sub { require Digest::SHA; return Digest::SHA::sha512(@_); },
	sha512_hex => sub { require Digest::SHA; return Digest::SHA::sha512_hex(@_); },
	sha512_base64 => sub { require Digest::SHA; return Digest::SHA::sha512_base64(@_); },
	sha384 => sub { require Digest::SHA; return Digest::SHA::sha384(@_); },
	sha384_hex => sub { require Digest::SHA; return Digest::SHA::sha384_hex(@_); },
	sha384_base64 => sub { require Digest::SHA; return Digest::SHA::sha384_base64(@_); },
	sha1_hmac          => sub { require Digest::SHA; return Digest::SHA::hmac_sha1(@_); },
	sha1_hmac_hex      => sub { require Digest::SHA; return Digest::SHA::hmac_sha1_hex(@_); },
	sha1_hmac_base64   => sub { require Digest::SHA; return Digest::SHA::hmac_sha1_base64(@_); },
	sha256_hmac        => sub { require Digest::SHA; return Digest::SHA::hmac_sha256(@_); },
	sha256_hmac_hex    => sub { require Digest::SHA; return Digest::SHA::hmac_sha256_hex(@_); },
	sha256_hmac_base64 => sub { require Digest::SHA; return Digest::SHA::hmac_sha256_base64(@_); },
	sha512_hmac        => sub { require Digest::SHA; return Digest::SHA::hmac_sha512(@_); },
	sha512_hmac_hex    => sub { require Digest::SHA; return Digest::SHA::hmac_sha512_hex(@_); },
	sha512_hmac_base64 => sub { require Digest::SHA; return Digest::SHA::hmac_sha512_base64(@_); },
	sha384_hmac        => sub { require Digest::SHA; return Digest::SHA::hmac_sha384(@_); },
	sha384_hmac_hex    => sub { require Digest::SHA; return Digest::SHA::hmac_sha384_hex(@_); },
	sha384_hmac_base64 => sub { require Digest::SHA; return Digest::SHA::hmac_sha384_base64(@_); }
};
croak "digest: unknown method '" . safe('log', $d) . "'" unless ($str_dsp->{$d});
my $key = '';
if ($d =~ /hmac/) {
	unless (@_ > 1 && defined $_[-1]) { error "digest: $d needs a key as its last argument"; return; }
	$key = pop;
	croak 'digest: the key cannot be a ' . ref($key) . ' reference' if (ref $key && !Scalar::Util::blessed($key));
}
my $sref = \my $string;
if (@_ == 1 && ref $_[0] eq 'SCALAR') { $sref = $_[0]; }    # not copied
else {
	my @parts = map { ref $_ eq 'SCALAR' ? ${$_} : ref $_ eq 'ARRAY' ? @{$_} : $_ } @_;
	# Any other plain reference would be hashed as its address ("HASH(0x...)").
	# Objects are let through, as they may stringify.
	for (@parts) { croak 'digest: cannot hash a ' . ref($_) . ' reference' if (ref $_ && !Scalar::Util::blessed($_)); }
	$string = join('', @parts);
}
# Digest::MD5 and Digest::SHA hash bytes and croak on a character above
# 0xFF, so a message or key holding one is hashed as its UTF-8 encoding, from
# a copy. Any other string is hashed as its bytes; one with the UTF-8 flag on
# has to be downgraded first, as the Digest::SHA of older Perls would hash its
# UTF-8 instead.
if ($$sref =~ /[^\x00-\xFF]/ || (utf8::is_utf8($$sref) && unicode_mode())) { my $c = $$sref; utf8::encode($c); $sref = \$c; }
elsif (utf8::is_utf8($$sref)) { my $c = $$sref; utf8::downgrade($c); $sref = \$c; }
if (length $key) { $key = octets($key); utf8::downgrade($key); }
local $@;    # loading a module clears it
return $str_dsp->{$d}->($$sref,$key);
}


=head2 ct_eq

  if (ct_eq($given, $expected)) { ... }   # 1 if the same, 0 if not

Compares two strings in constant time: returns 1 if they are identical and
0 if not. The time taken depends only on their lengths, never on where they
first differ, so comparing a submitted MAC, token or code with the right
one tells an attacker nothing about how much of it was right. Strings of
different lengths return 0 at once, and so does undef, which equals
nothing, not even undef. Characters are compared, so decode both strings
the same way first.

=cut

sub ct_eq {
my ($x, $y) = @_;
return 0 unless defined $x && defined $y && length $x == length $y;
my $d = 0;
$d |= ord(substr($x, $_, 1)) ^ ord(substr($y, $_, 1)) for 0 .. length($x) - 1;
return $d == 0 ? 1 : 0;
}

=head2 qr_svg

  my $svg = qr_svg($uri, { level => 'H', module => 8, margin => 2 });

A QR code as an SVG image: L<Vertigan::SVG/qr_svg>, which has the details.
Vertigan::SVG is loaded on the first call.

=cut

sub qr_svg {
_load('Vertigan/SVG.pm') unless ($INC{'Vertigan/SVG.pm'});
goto &Vertigan::SVG::qr_svg;
}



=head2 get_date

  use Vertigan::Date;                       # at startup
  my $ymd = get_date('ymd');

Dates are in L<Vertigan::Date>, which exports C<get_date> by default; see
L<Vertigan::Date/get_date>. The one here only passes the call on, for code that
imports it from this module by name, and croaks unless Vertigan::Date has been
loaded. It isn't loaded for you, because it has to be loaded at startup, before
any thread is made, for C<strptime> to be safe in a threaded Perl.

=cut

sub get_date {
croak "get_date: needs 'use Vertigan::Date' at startup" unless ($INC{'Vertigan/Date.pm'});
goto &Vertigan::Date::get_date;
}

=head2 zeropad

  my $str = zeropad($value, $length);
  my $str = zeropad($value, $length, $pad_char);

Left-pads C<$value> with C<$pad_char> (default C<'0'>) until its length
reaches C<$length> (default C<2>). Returns C<$value> unchanged if it is
already at or beyond C<$length>, so a C<$length> of 0 never pads. A
multi-character C<$pad_char> is repeated and cut to fit exactly. Works on any
string, not just numbers.

=head3 Examples

  zeropad(7)           # "07"
  zeropad(7,  3)       # "007"
  zeropad(7,  3, ' ')  # "  7"
  zeropad(42, 3)       # "042"
  zeropad(100, 3)      # "100"  (already length 3)
  zeropad('ab', 5)     # "000ab"
  zeropad(7,  4, 'ab') # "aba7"

=cut

sub zeropad {
my ($op,$ln,$z) = @_;
$ln = 2 unless (defined $ln);
$z = '0' unless (defined $z && length $z);
my $need = $ln - length $op;
return $op if ($need <= 0);
# repeat the pad enough times, then cut it to exactly the length needed
my $pad = $z x int(($need + length($z) - 1) / length($z));
return substr($pad, 0, $need) . $op;
}

=head2 ordinal

  my $str = ordinal($n);

Returns C<$n> as an ordinal string. Handles the irregular 11th/12th/13th
correctly. Returns C<"0th"> for zero or undef.

=head3 Examples

  ordinal(1)    # "1st"
  ordinal(2)    # "2nd"
  ordinal(3)    # "3rd"
  ordinal(4)    # "4th"
  ordinal(11)   # "11th"
  ordinal(12)   # "12th"
  ordinal(21)   # "21st"
  ordinal(22)   # "22nd"
  ordinal(101)  # "101st"

=cut

sub ordinal {
  my $i = $_[0] || 0;
  return $i . _ordsuf($i);
}

=head2 num2word

  my $words = num2word(42);                # "forty-two"
  my $words = num2word(1234567);           # "one million two hundred thirty-four thousand five hundred sixty-seven"
  my $words = num2word(-19);               # "negative nineteen"
  my $words = num2word(0);                 # "zero"

Converts an integer into its English cardinal word representation, using
American-style short scales up to quintillions without inserting C<and> before
tens or ones. Compound numbers between 21 and 99 are hyphenated, undefined or
zero inputs return C<zero>, and negative values are prefixed with C<negative>.
Infinity and NaN report an error and return undef.

B<NB:> Input values are truncated with C<int()>, so fractional parts are silently
discarded. Values exceeding native 64-bit integer limits (above ~9.22
quintillion) may lose precision or format in scientific notation rather than
converting cleanly.

=cut

sub num2word {
    my ($n) = @_;
    return 'zero' if !defined $n;
    # Infinity and NaN have no words, and would never reach 0 below
    if ($n != $n || abs($n) == 9**9**9) { error "num2word: '" . safe('log', $n) . "' is not a finite number"; return undef; }
    $n = int($n);

    return 'zero' if $n == 0;
    return 'negative ' . num2word(abs($n)) if $n < 0;

    my @ones = qw(
        zero one two three four five six seven eight nine
        ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen
    );
    my @tens = ('', '', qw(twenty thirty forty fifty sixty seventy eighty ninety));
    my @scales = (
        [ 1_000_000_000_000_000_000, 'quintillion' ],
        [ 1_000_000_000_000_000,     'quadrillion' ],
        [ 1_000_000_000_000,         'trillion' ],
        [ 1_000_000_000,             'billion' ],
        [ 1_000_000,                 'million' ],
        [ 1_000,                     'thousand' ],
    );

    my @chunks;

    for my $scale (@scales) {
        my ($val, $name) = @$scale;
        next if $n < $val;

        my $count = int($n / $val);
        $n %= $val;
        push @chunks, num2word($count) . " $name";
    }

    if ($n >= 100) {
        my $hundreds = int($n / 100);
        $n %= 100;
        push @chunks, "$ones[$hundreds] hundred";
    }

    if ($n > 0) {
        if ($n < 20) {
            push @chunks, $ones[$n];
        }
        else {
            my $t = int($n / 10);
            my $r = $n % 10;
            push @chunks, $tens[$t] . ($r ? "-$ones[$r]" : '');
        }
    }

    return join(' ', @chunks);
}

=head2 tally

  my $str = tally(25);                     # "a score, two brace, and one"
  my $str = tally(11084, 'eclectic');      # "a myriad, seven gross, three score, a dozen, and two brace"
  my $str = tally(1729, 'duodecimal');     # "a great gross and one"
  my $str = tally(87, 'vigesimal');        # "four score and seven"
  my $str = tally(135, 'bakers');          # "a long hundred, a baker's dozen, and two"
  say tally($n), ' eggs';                  # "no eggs" when $n is below 1

Decomposes an integer into a natural-language counting phrase using traditional
or mixed-radix grouping units, joined with commas and a final C<and>. Any
number below 1 (zero, a fraction, a negative number) and undef return C<no>.
Infinity and NaN report an error and return undef. The optional second argument selects the unit table
(case-insensitive, defaulting to C<eclectic>): C<eclectic> (myriad, great gross,
gross, score, dozen, brace), C<duodecimal> (great gross, gross, dozen),
C<vigesimal> (twenty-score, score), or C<bakers> (great gross, long hundred,
baker's dozen).

Unit counts of C<1> are rendered as C<a>, counts from C<2> to C<99> are
spelled out as English words via C<num2word>, and counts of C<100> or more
remain as digits. An unknown mode argument croaks.

B<NB:> Input values are truncated with C<int()>, so fractional parts are silently
discarded. Because C<tally> relies on Perl's standard integer representation,
values exceeding native 64-bit integer limits may lose precision or format
in scientific notation rather than decomposing cleanly.

=cut
sub tally {
my ($num, $mode) = @_;
my ($words) = _tally('tally', $num, $mode) or return undef;
return $words;
}

=head2 tally_of

  my $str = tally_of(20);                       # "a score of"
  my $str = tally_of(25);                       # "a score, two brace, and one"
  my $str = tally_of(24, 'duodecimal');         # "two dozen"
  my $str = tally_of(20, undef, 'times');       # "a score of times"
  my $str = tally_of(12, undef, 'times');       # "a dozen times"
  my $str = tally_of(25, undef, 'times');       # "a score, two brace, and one times"
  my $str = tally_of(1, undef, 'times');        # "one time"
  my $str = tally_of(0, undef, 'times');        # "no times"
  say 'Downloaded ', tally_of($n), ' times.';   # correct unless $n is 1

L</tally> for use in front of a noun: takes the same number and mode, and
returns the same words with C<of> added where English needs it. Give the plural
noun as a third argument and it is added too, made singular by L</get_single>
when the number is 1; for a noun of several words, that is its last word.

The last part of the tally decides. A number takes no C<of> (a score and five
times), nor does C<dozen> (three dozen times). A single unit of any other kind
does (a score of times, a myriad of times, a baker's dozen of eggs), and so do
several C<gross>, C<great gross>, C<long hundred> or C<brace> (two gross of
eggs), but not several of the rest (four score times). Anything that L</tally>
croaks on or reports, it does too.

=cut
sub tally_of {
my ($num, $mode, $noun) = @_;
my ($words, $of) = _tally('tally_of', $num, $mode) or return undef;
$words .= ' of' if ($of);
return $words unless (defined $noun && length $noun);
$noun =~ s/(\S+)\z/get_single($1)/e if ($words eq 'one');
return "$words $noun";
}

# from https://metacpan.org/dist/Lingua-EN-PluralToSingular/

=head2 get_single

  my $singular = get_single($word);

Converts an English plural noun to its singular form using a comprehensive
rule-based approach. Handles irregular forms (C<feet>, C<geese>, C<mice>),
classical Latin and Greek plurals (C<alumni>, C<cacti>, C<phenomena>),
C<-ves> plurals (C<leaves> to C<leaf>), C<-men> words, and the common
suffix rules for C<-ies>, C<-oes>, C<-ses>, C<-xes>, and C<-es>.

A curated exceptions list prevents words that look like plurals (C<news>,
C<mathematics>, proper nouns) from being incorrectly singularised. Words
with no distinct plural form (C<deer>, C<fish>, C<sheep>, C<series>) are
returned unchanged, and so are common singular words that end in C<s>
(C<status>, C<virus>, C<gas>). The function is case-sensitive and handles
single words only.

=head3 Examples

  get_single('cats')        # "cat"
  get_single('fries')       # "fry"
  get_single('leaves')      # "leaf"
  get_single('knives')      # "knife"
  get_single('boxes')       # "box"
  get_single('sandwiches')  # "sandwich"
  get_single('potatoes')    # "potato"
  get_single('people')      # "person"
  get_single('children')    # "child"
  get_single('cacti')       # "cactus"
  get_single('alumni')      # "alumnus"
  get_single('phenomena')   # "phenomenon"
  get_single('criteria')    # "criterion"
  get_single('sheep')       # "sheep"    (unchanged)
  get_single('news')        # "news"     (exception, not a plural)

=cut



sub get_single {
# All lookup tables are built on the first call and reused after that.
# (Perl before 5.28 cannot initialise a state hash where it is declared.)
state (%plural, %not_plural, %oes, %ies, %ches, %us, %ses_s, %i_to_us, %i_to_o, %i_to_other);
state $es_re    = qr/([^aeiou]s|ch|sh)es$/;
unless (%plural) {
	%plural = do {
	  my %ves = (qw/ calves calf dwarves dwarf elves elf halves half knives knife leaves leaf lives life loaves loaf scarves scarf sheaves sheaf
	             shelves shelf wharves wharf wives wife wolves wolf /);
	  my %irregular = (qw/ analyses analysis brethren brother children child corpora corpus crises crisis criteria criterion
	      curricula curriculum feet foot fungi fungus geese goose genera genus indices index lice louse matrices matrix
	      memoranda memorandum mice mouse monies money neuroses neurosis nuclei nucleus oases oasis oxen ox pence penny people person
	      phenomena phenomenon quanta quantum strata stratum teeth tooth testes testis these this theses thesis thieves thief those that
	      fezzes fez quizzes quiz topazes topaz whizzes whiz hooves hoof dormice dormouse woodlice woodlouse
	      vertices vertex vortices vortex appendices appendix codices codex apices apex helices helix cortices cortex
	      diagnoses diagnosis prognoses prognosis hypotheses hypothesis parentheses parenthesis syntheses synthesis
	      synopses synopsis emphases emphasis antitheses antithesis prostheses prosthesis nemeses nemesis psychoses psychosis /);
	  my %h = ('buses' => 'bus', %ves, %irregular);
	  my @no_change = qw/ deer ides fish means offspring series sheep species /;
	  my @nounmen = qw/ abdomen acumen albumen agnomen amen alumen bitumen cognomen cyclamen cerumen catechumen culmen dolmen duramen dictamen
	      examen energumen flamen foramen farcimen hymen lumen limen numen omen ovalbumen oleamen putamen praenomen prenomen regimen rumen semen
	      stamen specimen seralbumen tegmen vimen /;
	  @h{@no_change} = @no_change;
	  @h{@nounmen}   = @nounmen;
	  %h;
	};
	%not_plural = do {
	  my @list = (qw/ Aries Charles Gonzales Hades Hercules Hermes Holmes Hughes Ives Jacques James Keyes Mercedes Naples Oates Raines Texas
	      athletics bogus bus cactus cannabis caries chaos citrus clothes corps corpus devious dias facies famous hippopotamus homunculus iris lens
	      mathematics metaphysics metropolis mews minus miscellaneous molasses mrs narcissus news octopus ourselves papyrus perhaps physics platypus
	      plus previous pus rabies scabies sometimes stylus themselves this thus various yes nucleus synchronous
	      alias atlas bias canvas gas pancreas Christmas axis pelvis tennis trellis mantis epidermis debris ibis Paris diabetes
	      measles gallows economics politics ethics electronics genetics gymnastics logistics statistics aerobics
	      was his hers ours yours theirs always whereas yourselves /);
	  map { $_ => 1 } @list;
	};
	%oes = map { $_ => 1 } qw(canoes does floes foes gumshoes hoes horseshoes oboes shoes snowshoes throes toes);
	%ies = map { $_ => 1 } qw/ Aussies Valkyries aunties bogies brownies calories charlies coolies coteries curies cuties dies genies goalies kilocalories
	    lies magpies menageries movies neckties pies porkpies prairies quickies reveries rookies sorties stogies talkies ties zombies
	    beanies birdies bookies boogies budgies collies cookies eyries foodies freebies groupies hippies hoagies hoodies indies junkies
	    laddies lassies newbies oldies pixies roadies selfies smoothies softies sweeties techies townies veggies wedgies yuppies /;
	# -ches plurals that only drop the -s (most drop the -es: watches, beaches)
	%ches = map { $_ => 1 } qw/ aches apaches avalanches brioches caches cartouches creches douches headaches microfiches moustaches
	    mustaches niches pastiches psyches quiches backaches bellyaches earaches heartaches stomachaches toothaches /;
	# -us words that are plurals (most are singular: status, virus, campus)
	%us = map { $_ => 1 } qw/ beaus bayous bureaus caribous chateaus emus flus gnus gurus haikus impromptus luaus menus plateaus snafus
	    tableaus thous tiramisus tofus tutus yous zebus /;
	# -ses plurals that only drop the -es (most drop just the -s: houses, courses)
	%ses_s = map { $_ => 1 } qw/ abacuses aliases apparatuses atlases biases bonuses cactuses campuses canvases censuses choruses circuses
	    consensuses crocuses fetuses focuses foetuses gases geniuses hiatuses impetuses irises lenses minuses nexuses octopuses onuses
	    platypuses pluses prospectuses rebuses sinuses statuses surpluses syllabuses thesauruses uteruses viruses walruses /;
	%i_to_us  = map { $_ => 1 } qw/ abaci abaculi acanthi acini alumni anthocauli bacilli baetuli cacti calculi calli catheti emboli emeriti esophagi foci
	    foeti fumuli fungi gonococci hippopotami homunculi incubi loci macrofungi macronuclei naevi nuclei obeli octopi oeconomi oesophagi panni
	    perioeci phocomeli phoeti platypi polypi precunei radii rhombi sarcophagi solidi stimuli succubi syllabi thesauri thrombi tori trophi
	    uteri viri virii xiphopagi zygomatici /;
	%i_to_o   = map { $_ => 1 } qw/ alveoli ghetti manifesti ostinati pianissimi scenarii stiletti torsi /;
	%i_to_other = ( improvisatori => 'improvisatore', rhinoceri => 'rhinoceros', scaloppini => 'scaloppine' );
}

my ($word) = @_;
my $singular = $word;
if (! $not_plural{$word}) {
	if ($plural{$word}) { $singular = $plural{$word}; }
	elsif ($word =~ /s$/) {
		if (($word =~ /'s$/) or (length($word) <= 2) or ($word =~ /(?:si?|iti)s$/) or ($word =~ /us$/ && !$us{$word})) { }
		# housewives, bookshelves, werewolves, penknives, meatloaves
		elsif ($word =~ /(?:wives|shelves|wolves|knives|loaves|selves)$/) { $singular =~ s/(?<=[wn]i)ves$/fe/ or $singular =~ s/ves$/f/; }
		elsif ($word =~ /ies$/) {
			if ($ies{$word}) { $singular =~ s/ies$/ie/; }
			else             { $singular =~ s/ies$/y/; }
		}
		elsif ($word =~ /oes$/) {
			if ($oes{$word}) { $singular =~ s/oes$/oe/; }
			else             { $singular =~ s/oes$/o/; }
		}
		elsif ($word =~ /xes$/) { $singular =~ s/xes$/x/; }
		elsif ($word =~ /(?:sses|zzes|tzes)$/) { $singular =~ s/es$//; }    # classes, buzzes, waltzes
		elsif ($word =~ /ses$/) {
			if ($ses_s{$word}) { $singular =~ s/es$//; }   # gases
			else               { $singular =~ s/s$//; }    # houses, courses
		}
		elsif ($ches{$word}) { $singular =~ s/s$//; }
		elsif ($word =~ $es_re) { $singular =~ s/$es_re/$1/; }
		else                    { $singular =~ s/s$//; }
	}
	elsif ($word =~ /children$/) { $singular =~ s/ren$//; }        # grandchildren
	elsif ($word =~ /people$/)   { $singular =~ s/people$/person/; }  # salespeople
	elsif ($word =~ /men$/) { $singular =~ s/men$/man/; }
	elsif ($word =~ /i$/) {
		if    ($i_to_us{$word})    { $singular =~ s/i$/us/; }
		elsif ($i_to_o{$word})     { $singular =~ s/i$/o/; }
		if    ($i_to_other{$word}) { $singular = $i_to_other{$word}; }
	}
}
return $singular;
}



=head2 randchars

  my $str = randchars();
  my $str = randchars($length);
  my $str = randchars($length, $range);
  my $raw = randchars($length, { bytes => 1 });   # bytes, not characters
  my $tok = randchars(32, { bytes => 1, encode => 'url64' });   # as text
  my $key = randchars(32, { bytes => 1, fallback => 0 });       # never from rand

Generates a random string of C<$length> characters (default C<8>) drawn from
the pool defined by C<$range> (default C<a-zA-Z0-9\-\_>). A C<$length>
that is missing, zero, or not a positive whole number also gives 8
characters, so a bad length can never produce an empty string; a defined
length that is not a positive whole number also warns (an undefined one
does not). A C<$range> that matches no ASCII character, or does not compile,
croaks.

C<$range> is interpreted as a POSIX character-class expression (as written
inside C<[...]> in a regex): ranges, negations, and literal characters can be
combined freely. Only ASCII (C<chr(0)>-C<chr(127)>) is considered.

Randomness comes from C</dev/urandom>, or from L<Crypt::URandom> where that
is missing (for example on Windows), and every character in the pool is
equally likely. With neither source available it warns and falls back to
Perl's C<rand>, which is not suitable for secrets; with C<< fallback => 0 >>
it reports an error and returns false instead (see L</Fallback>). If the
source cannot be read, it reports an error and returns false.

=head3 Examples

  randchars()                       # "aB3_kZ9q" (8 chars, default range)
  randchars(32)                     # 32 chars from the default range
  randchars(16, 'a-z0-9')           # lowercase alphanumeric
  randchars(6,  '0-9')              # 6-digit PIN
  randchars(8,  '0-9A-F')           # uppercase hex
  randchars(20, 'a-zA-Z0-9!@#$%')   # mixed with symbols
  randchars(12, { bytes => 1 })     # 12 random bytes: a GCM nonce, say
  randchars(32, { bytes => 1, encode => 'url64' })   # a 43-character token

=head3 Bytes

With C<< { bytes => 1 } >> as the last argument, C<$length> random bytes
are returned (every value 0 to 255), from the same source: for nonces,
salts and keys that are bytes rather than text. A range doesn't go with
it and croaks, as does an unknown option. With no secure random source it
falls back to C<rand>, with a warning, as character mode does; give
C<< fallback => 0 >> for nonces, salts and keys, where a predictable value is
worse than none. A source that can't be read reports an error and returns
false.

C<encode> gives the bytes as text instead, encoded as L<Vertigan::Encode/encode> would:
C<url64>, C<base64> (with no line break at the end), C<phc64>, C<base32>,
C<base16> or C<crypt64>. For a token to put in a URL, cookie or header,
C<url64> is the usual choice: 32 bytes (256 bits) become 43 characters of
C<[A-Za-z0-9_-]>. C<encode> without C<bytes>, or with any other scheme,
croaks.

=head3 Fallback

  my $nonce = randchars(12, { bytes => 1, fallback => 0 });
  defined $nonce or die "no secure random source\n";

C<fallback> says what happens when neither C</dev/urandom> nor
L<Crypt::URandom> is there. It is on by default: the result comes from
Perl's C<rand>, with a warning. C<< fallback => 0 >> reports an error
instead (C<randchars: no secure random source (/dev/urandom or
Crypt::URandom), and fallback is off>) and returns false, C<undef> or an
empty list, in either mode; with C<:fatal> that croaks. It makes no
difference when there is a secure source. L<Vertigan::Auth>'s C<randtoken>
uses it.

=cut

# The encodings randchars' bytes mode takes: those that turn bytes into text
my @RAND_ENC = qw(url64 base64 phc64 base32 base16 crypt64);

sub randchars {
my $opt = (@_ and ref $_[-1] eq 'HASH') ? pop : undef;
my ($len, $range) = @_;
my $strict;   # fallback => 0: never rand()
if ($opt) {
	my %o = lckeys($opt);
	my $bytes = delete $o{'bytes'};
	my $enc   = delete $o{'encode'};
	$strict   = (exists $o{'fallback'} and !delete $o{'fallback'}) ? 1 : 0;
	croak "randchars: unknown option '" . safe('log', (sort keys %o)[0]) . "'" if %o;
	if (defined $enc) {
		croak 'randchars: encode goes with bytes' unless $bytes;
		croak "randchars: encode must be one of " . join(', ', @RAND_ENC) . ", not '" . safe('log', $enc) . "'"
			unless !ref $enc and grep { $_ eq fc $enc } @RAND_ENC, 'b64';
	}
	if ($bytes) {
		croak 'randchars: a range doesn\'t go with bytes' if defined $range;
		return _random_bytes($len, $strict) unless defined $enc;
		my $raw = _random_bytes($len, $strict);
		return unless defined $raw;    # reported; undef, or () in list context
		return fc $enc eq 'base64' ? encode('base64', $raw, '') : encode($enc, $raw);
	}
}
# Any length that is not a positive whole number gets the default, so a bad
# value (0, -1, "abc") can never yield an empty password. An undef length
# means "use the default" and is silent; a defined bad one is a caveat.
if (!defined $len) { $len = 8; }
elsif ($len !~ /^\s*\d+\s*$/ || $len <= 0) {
	warning "randchars: length '" . safe('log', $len) . "' is not a positive whole number; using 8";
	$len = 8;
}
$range ||= 'a-zA-Z0-9\-\_';
my $rx = _compile('randchars', 'range', "[$range]", $range);
my @chars = grep /$rx/, map chr, 0..127;
my $n = @chars;
unless ($n) { croak "randchars: no ASCII characters match the range '$range'"; }
# Bytes at or above $limit are discarded, so every character is equally
# likely; a plain byte % $n would favour the first 256 % $n characters.
my $limit = 256 - 256 % $n;
my $get;
if (open my $fh, '<:raw', '/dev/urandom') {
	$get = sub { my $buf = ''; read $fh, $buf, $_[0]; return $buf; };
}
elsif (do { local $@; eval { require Crypt::URandom; 1 } }) {
	$get = sub { local $@; return eval { Crypt::URandom::urandom($_[0]) }; };    # one that dies can't be read
}
unless ($get) {
	return _insecure() if $strict;   # reported
	warning 'randchars: no secure random source (/dev/urandom or Crypt::URandom); using rand()';
	return join '', map { $chars[rand @chars] } 1..$len;
}
my $out = '';
while (length $out < $len) {
	my $buf = $get->(2 * ($len - length $out) + 16);
	unless (length $buf) { error "randchars: could not read random bytes"; return; }
	for (unpack 'C*', $buf) {
		next if $_ >= $limit;
		$out .= $chars[$_ % $n];
		last if length $out == $len;
	}
}
return $out;
}

=head2 split_csv

  my @fields = split_csv($line);

One CSV line as a list of its fields: L<Vertigan::Encode/split_csv>.

=cut

sub split_csv { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::split_csv; }

=head2 erase

  my $clean = erase('squeeze', $s);        # collapse whitespace and trim
  my $clean = erase('\d+', $s);            # any non-preset arg is a regexp

Removes a preset class of content, or every match of a pattern, from a string:
L<Vertigan::Encode/erase>, which has the presets.

=cut

sub erase { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::erase; }

=head2 tc

  my $title = tc('text to title-case');         # Title-case one string
  my $t = tc('the end of the road');            # The End of the Road
  my $t = tc($s, { keep => 'AT&T' });           # Keep word as written
  my $t = tc($s, { keep => [qw(NASA eBay)] });  # Keep several words
  my $t = tc($s, { nolower => 1 });             # Skip all-caps lowercasing

Expects a character string (decode bytes first). Undef is treated as ''.
The whole string is treated as one title; leading and trailing whitespace
is trimmed, and a string with no lowercase letters is lowercased first.

Takes a string and an optional options hash reference, in that order; returns
the title-cased string. Option names can be in any case, and an unknown one
croaks.

=head3 keep

Takes a word or an array reference of words, each restored exactly as written
after every other rule has run. Words match case-insensitively as whole
words, may contain spaces, and longer entries are tried first, so C<AT&T>,
C<eBay>, C<C++> and C<New York> all work. Keeping a short common word such as
C<in> rewrites every occurrence of it.

=head3 nolower

Takes a true value to skip the initial lowercasing of a title with no
lowercase letters. Words are then left as typed, apart from small words:
C<NASA LAUNCHES ROCKET TO THE MOON> becomes C<NASA LAUNCHES ROCKET to the MOON>.
To protect specific acronyms in all-caps input, use C<keep> instead.

=cut

sub tc {
	my $opts  = ref $_[-1] eq 'HASH' ? _options('tc', pop, qw(keep nolower)) : {};
	my ($title) = @_;
	$title = '' unless defined $title;

	my @keep = ref $opts->{keep} eq 'ARRAY' ? @{ $opts->{keep} }
	         : defined $opts->{keep}        ? ( $opts->{keep} )
	         :                                ();
	@keep = sort { length $b <=> length $a } grep { defined && length } @keep;

	state $small_re = join '|', qw( (?<!q&)a an and as at(?!&t) but by en for if in of on or the to v[.]? via vs[.]? );
	state $apos     = qr/ (?: ['\x{2019}] [[:lower:]]* )? /x;

	$title =~ s{\A\s+}{};
	$title =~ s{\s+\z}{};
	$title = lc $title if !$opts->{nolower} && $title !~ /[[:lower:]]/;

	$title =~ s{
		\b (_*) (?:
			( (?<=[ ][/\\]) [[:alpha:]]+ [-_[:alpha:]/\\]+ |   # file path or
			  # URL, domain, or email. The limit keeps a long run of a-a-a- from
			  # being read to its end again from every word in it
			  [-_[:alpha:]]{1,250}+ [@.:] [-_[:alpha:]@.:/]+ $apos )
			|
			( (?i: $small_re ) $apos )                         # or small word (case-insensitive)
			|
			( [[:alpha:]] [[:lower:]'\x{2019}()\[\]{}]* $apos )       # or word w/o internal caps
			|
			( [[:alpha:]] [[:alpha:]'\x{2019}()\[\]{}]* $apos )       # or some other word
		) (_*) \b
	}{
		$1 . (
		  defined $2 ? $2         # preserve URL, domain, or email
		: defined $3 ? "\L$3"     # lowercase small word
		: defined $4 ? "\u\L$4"   # capitalize word w/o internal caps
		: $5                      # preserve other kinds of word
		) . $6
	}xeg;

	# Exceptions for small words: capitalize at start and end of title
	$title =~ s{
		(  \A [[:punct:]]*         # start of title...
		|  [:.;?!][ ]+             # or of subsentence...
		|  [\x{2014}\x{2013}][ ]*                # or after an em or en dash...
		|  [ ]['"\x{201C}\x{2018}(\[][ ]*     )  # or of inserted subphrase...
		( $small_re ) \b           # ... followed by small word
	}{$1\u\L$2}xig;

	$title =~ s{
		\b ( $small_re )      # small word...
		(?= [[:punct:]]* \Z   # ... at the end of the title...
		|   ['"\x{2019}\x{201D})\]] [ ] )   # ... or of an inserted subphrase?
	}{\u\L$1}xig;

	# Special cases for small words in two-word compounds, like "stand-in" and
	# "in-flight" (but not "man-in-the-middle")
	## e.g. "in-flight" -> In-Flight
	$title =~ s{
		\b
		(?<! -)                 # not preceded by a hyphen: man-in-the-middle stays, in-flight is capped
		( $small_re )
		(?= -[[:alpha:]]+)      # lookahead for "-someword"
	}{\u\L$1}xig;

	## e.g. "Stand-in" -> "Stand-In" (Stand is already capped at this point)
	$title =~ s{
		\b
		(?<! -)                 # not preceded by a hyphen (this was an ellipsis in the pasted copy)
		( [[:alpha:]]+- )       # $1 = first word and hyphen, should already be properly capped
		( $small_re )           # ... followed by small word
		(?! - )                 # not followed by another '-'
	}{$1\u$2}xig;

	# Small words around a slash: "and/or" -> And/Or, "either/or" -> Either/Or
	# (path and URL segments like "/usr/in/bin" or "example.com/in" are left alone)
	$title =~ s{
		(?<! [/\\:\@_-] )  (?<! [[:alnum:]][.] )   # not inside a longer path, URL or address
		\b ( [[:alpha:]]+ ) / ( [[:alpha:]]+ ) \b
		(?! [/\\:\@_-] | [.][[:alpha:]] )
	}{
		my @pair = ( $1, $2 );
		join '/', map { /\A(?:$small_re)\z/i ? ucfirst lc : $_ } @pair
	}xeg;

	# rock 'n' roll: the lone "n" between apostrophes stays lowercase
	$title =~ s{ (?<=\s['\x{2019}]) N (?=['\x{2019}]\s) }{n}xg;

	# Mc and O' prefixes: "Mcdonald" -> McDonald, "O'brien" -> O'Brien
	$title =~ s{ \b Mc ([[:lower:]]) }{"Mc\u$1"}xge;
	$title =~ s{ \b O (['\x{2019}]) ([[:lower:]]) }{"O$1\u$2"}xge;

	# Caller-supplied words go back exactly as given, overriding every rule above
	for my $word (@keep) {
		$title =~ s{ (?<![[:alnum:]_]) \Q$word\E (?![[:alnum:]_]) }{$word}xig;
	}

	return $title;
}

=head2 interpolate

  my $out = interpolate(\%vars, $string);       # returns interpolated copy
  my @out = interpolate(\%vars, @strings);      # list in, list out
  my $out = interpolate(\%vars, @strings);      # list in, joined scalar out
  interpolate(\%vars, \@strings);               # array ref: edits in place
  interpolate(\%vars, $s, { keep    => 1 });    # leave unknown %name as text
  interpolate(\%vars, $s, { sigil   => '$' });  # $name instead of %name
  interpolate(\%vars, $s, { nested  => '.' });  # %a.b reads $vars{a}{b}
  interpolate(\%vars, $s, { pattern => qr/\{(\w+)\}/ });  # $1 is the name
  interpolate(\%vars, $s, { dive    => \&lookup });        # your lookup sub

Replaces each C<%name> in the strings with C<$vars{name}> and returns the
result; the hashref is always first, and a trailing hashref is options, whose
names can be in any case. A
list in returns a list, or the strings joined in scalar context; an array ref
is edited in place and returned. An unresolved name becomes the empty string,
or is left as written under C<keep>. C<nested> lets a name span a separator
and looks it up with L</dive>, walking hashes and arrays one segment at a
time; a literal top-level key containing the separator (C<< $vars{'a.b'} >>)
is preferred over descending. Under C<keep>, a path that runs past a plain
value keeps the rest as text, so with C<< user => 'bob' >>, C<%user.com>
gives C<bob.com>.

C<pattern> (a string or C<qr//>) replaces the default match and must capture
the name as C<$1>; use C<\K> to leave text before the name unreplaced.
C<dive> replaces the lookup: it is called as C<< $dive->(\%vars, $name) >>
and returns the value, or undef for a miss, which C<keep> then handles.
C<sigil> and C<nested> shape only the defaults they would otherwise build.
It croaks if the first argument is not a hash reference, C<pattern> is
neither a string nor a C<qr//> regexp (or a string that does not compile),
C<dive> is not a code reference, or an option is unknown.

B<NB:> C<pattern> is a live regexp: never build it from untrusted input. An array
ref argument B<modifies the caller's array>. A value that is itself a
reference interpolates as Perl's stringification (C<HASH(0x...)>).

=cut

sub interpolate {
my $vars = shift;
my $opts = (ref $_[-1] eq 'HASH') ? _options('interpolate', pop, qw(keep sigil nested pattern dive)) : {};
croak 'interpolate: first argument must be a hash reference' unless ref $vars eq 'HASH';

my $aref = (@_ == 1 && ref $_[0] eq 'ARRAY') ? $_[0] : undef;
my @work = $aref ? @{$aref} : @_;
return $aref ? $aref : (wantarray ? () : '') unless @work;

my $keep   = $opts->{'keep'};
my $sigil  = defined $opts->{'sigil'} ? $opts->{'sigil'} : '%';
my $nested = $opts->{'nested'};
my $re = $opts->{'pattern'};
if (!defined $re) {
	my $name = defined $nested ? '\w+(?:' . quotemeta($nested) . '\w+)*' : '\w+';
	$re = qr/\Q$sigil\E($name)/;
}
elsif (ref $re && ref $re ne 'Regexp') { croak 'interpolate: pattern must be a string or a qr// regexp'; }
elsif (!ref $re) { $re = _compile('interpolate', 'pattern', $re); }
croak 'interpolate: the dive option must be a code reference'
	if ($opts->{'dive'} && ref $opts->{'dive'} ne 'CODE');
my $dive = $opts->{'dive'}
	|| (defined $nested ? sub { dive($_[0], $_[1], $nested, $keep) }
	                    : sub { $_[0]{$_[1]} });

for my $s (@work) {
	next unless defined $s;
	# keep puts back exactly the text that was matched, so a custom pattern
	# such as {name} survives as written. A dive cannot disturb $1 or
	# ${^MATCH}: Perl restores match variables when the dive returns.
	$s =~ s{$re}{
		my ($name, $matched) = ($1, ${^MATCH});
		my $v = $dive->($vars, $name);
		defined $v ? $v : ($keep ? $matched : '');
	}egp;
}

if ($aref) { @{$aref} = @work; return $aref; }
return wantarray ? @work : join('', @work);
}

=head2 dive

  my $v = dive(\%vars, 'db.host');           # $vars{db}{host}
  my $v = dive(\%vars, 'items.0.name');      # array element 0, then name
  my $v = dive(\%vars, 'loop.first');        # flat key, if it exists
  my $v = dive(\%vars, 'db/host', '/');      # another separator
  my $v = dive(\%vars, 'user.com', '.', 1);  # 'bob.com' when user is 'bob'
  my $v = dive(\@rows, '2.id');              # an array at the root

Walks a nested structure one separator-delimited segment at a time, reading
hashes by key and arrays by a segment of the digits 0 to 9, and returns the value it
reaches; undef means the path does not exist or leads to an undefined value.
The separator defaults to C<.>. A top-level key equal to the whole name is
preferred over descending, so flat compound keys can sit beside nested data.
With a true fourth argument, a path that runs past a plain value keeps the
rest as text, which is how C<interpolate>'s C<keep> turns C<%user.com> into
C<bob.com>; a path into an undefined value, or into a reference that is not
a hash or an array, is a miss either way. A miss returns an explicit undef,
so a lookup is always exactly one value and is safe in a list or hash.

=cut

sub dive {
# Misses return an explicit undef, not a bare return: a bare return is an
# empty list in list context, and a lookup used inside a list or hash
# constructor would shift every element after it.
my ($r, $name, $sep, $keep) = @_;
return undef unless defined $name;
$sep = '.' unless defined $sep && length $sep;
return $r->{$name} if ref $r eq 'HASH' && exists $r->{$name};
for my $p (split /\Q$sep\E/, $name) {
	if    (ref $r eq 'HASH')                     { return undef unless exists $r->{$p}; $r = $r->{$p}; }
	# One too big for an integer would count from the end, so it is compared first
	elsif (ref $r eq 'ARRAY' && $p =~ /\A[0-9]+\z/) { $r = $p < @{$r} ? $r->[$p] : undef; }
	elsif ($keep && defined $r && !ref $r)      { $r = "$r$sep$p"; }
	else                                         { return undef; }
}
return $r;
}

=head2 keycut

  my $val = keycut(\%opts, 'paths');           # extract key, no default
  my $val = keycut(\%opts, 'paths', 'relative'); # extract key with default

Extracts a single key from a hash reference, removes it from the hash, and
returns its value. If the key does not exist the supplied default is returned
instead (C<undef> when no default is given). It croaks if the first argument
is not a hash reference.

The destructive behaviour is intentional: it lets a function claim the options
it understands and then pass the now-smaller hash on to another function
without forwarding keys that the callee does not expect.

  sub my_func {
      my %opt     = %{ pop() };
      my $mode    = keycut(\%opt, 'mode',   'fast');
      my $verbose = keycut(\%opt, 'verbose', 0);
      # %opt now contains only keys that my_func did not recognise
      other_func(\%opt);
  }

B<Arguments>

=over 4

=item C<\%hash>

A reference to the hash to operate on. The hash is modified in place.

=item C<$key>

The key to extract.

=item C<$default> (optional)

Value to return when C<$key> is absent. Defaults to C<undef>.

=back

B<Return value>

The value that was stored under C<$key>, or C<$default> if the key was not
present. Returns C<undef> when the key is absent and no default was supplied.

=cut
sub keycut {
my ($hash,$key,$default) = @_;
croak 'keycut: first argument must be a hash reference' unless ref $hash eq 'HASH';
my $val;
if (exists $hash->{$key}) {
	$val = $hash->{$key};
	delete $hash->{$key};
} else { $val = $default; }
return $val;
}

=head2 lckeys

  my $ref = lckeys(\%opts);           # or a flat hash, in list context

A copy of a hash with its keys case-folded: L<Vertigan::Encode/lckeys>.

=cut

sub lckeys { _load('Vertigan/Encode.pm') unless ($INC{'Vertigan/Encode.pm'}); goto &Vertigan::Encode::lckeys; }

sub BEGIN {
use Exporter;
use vars qw($VERSION @ISA @EXPORT @EXPORT_OK %EXPORT_TAGS);

$VERSION = '0.0.7';

@ISA = qw(Exporter);

# ---- component export arrays -------------------------------------------
our @io      = qw( encode decode digest safe );
our @utils   = qw( get_date get_single split_csv zeropad ordinal flagutf8 untaint lckeys keycut randchars erase interpolate dive tc ct_eq unicode_mode octets qr_svg num2word tally tally_of encoded decoded);
our @utf8    = qw( flagutf8 encode decode unicode_mode octets );

# ---- public export lists -----------------------------------------------
@EXPORT    = (@io);
@EXPORT_OK = (@io, @utils);

# ---- named tag groups --------------------------------------------------
%EXPORT_TAGS = (
  'all'      => [ @EXPORT_OK                          ],
  'default'  => [ @EXPORT                             ],
  'std'  => [ @EXPORT                             ],
  'io'       => [ @io                                 ],
  'util'     => [ @utils                              ],
  'utils'    => [ @utils                              ],
  'utf'      => [ @utf8                               ],
);

# ---- :fatal -------------------------------------------------------------
# "use Vertigan::String qw(:default :fatal)" makes these croak at the caller's
# line, with the reason, whenever they report an error. Warnings stay warnings.
*import = Vertigan::Logging::fatal_import(qw( encode decode encoded decoded digest get_date randchars qr_svg num2word tally tally_of ));
}

sub END {
}

# Loads a module (as a path) that some functions here pass their calls on to, on
# the first call to one of them. $@ and $! are kept, as loading can change both
# and either may be what the caller is passing: safe('log', $!)
sub _load {
my ($path) = @_;
local ($@, $!);
local @INC = (defined $LIB) ? ($LIB, @INC) : @INC;
require $path;
return;
}

# The options given to $who, with their names in lower case; croaks if one isn't
# in @known
sub _options {
my ($who, $opt, @known) = @_;
my $o = lckeys($opt);
my ($odd) = grep { my $name = $_; !grep { $_ eq $name } @known } sort keys %{$o};
croak "$who: unknown option '" . safe('log', $odd) . "'" if (defined $odd);
return $o;
}

# The st, nd, rd or th of ordinal
sub _ordsuf {
  return 'th' if not(defined($_[0])) or $_[0] !~ /\A-?[0-9]+\z/;
   # 'th' for undef, 0, or anything non-number.
  my $n = abs($_[0]);  # Throw away the sign.

  $n %= 100;
  return 'th' if $n == 11 or $n == 12 or $n == 13;
  $n %= 10;
  return 'st' if $n == 1;
  return 'nd' if $n == 2;
  return 'rd' if $n == 3;
  return 'th';
}

# The work of tally and tally_of, called $who in messages: the words, and
# whether "of" belongs between them and a noun. An empty list after reporting
# infinity or NaN. Each unit is its size, its name, and whether one of it, and
# several of it, take "of": a score of eggs, four score eggs, two gross of eggs.
sub _tally {
my ($who, $num, $mode) = @_;
$mode //= 'eclectic';
state $tables = {
	eclectic => [
		[ 10_000, 'myriad',      1, 0 ],
		[ 1_728,  'great gross', 1, 1 ],
		[ 144,    'gross',       1, 1 ],
		[ 20,     'score',       1, 0 ],
		[ 12,     'dozen',       0, 0 ],
		[ 2,      'brace',       1, 1 ],
	],
	duodecimal => [
		[ 1_728, 'great gross', 1, 1 ],
		[ 144,   'gross',       1, 1 ],
		[ 12,    'dozen',       0, 0 ],
	],
	vigesimal => [
		[ 400, 'twenty-score', 1, 0 ],
		[ 20,  'score',        1, 0 ],
	],
	bakers => [
		[ 1_728, 'great gross',   1, 1 ],
		[ 120,   'long hundred',  1, 1 ],
		[ 13,    "baker's dozen", 1, 0 ],
	],
};
my $units = $tables->{ lc $mode }
	or croak "$who: unknown mode '" . safe('log', $mode) . "'; use bakers, duodecimal, eclectic or vigesimal";
return ('no', 0) if (!defined $num || $num < 1);
# Infinity and NaN can't be counted out
if ($num != $num || $num == 9**9**9) { error "$who: '" . safe('log', $num) . "' is not a finite number"; return; }

my (@parts, $of);
my $rem = int($num);
for my $u (@$units) {
	my ($val, $name, $one, $many) = @$u;
	next if ($rem < $val);
	my $count = int($rem / $val);
	$rem %= $val;
	push @parts, (($count == 1) ? 'a' : ($count < 100) ? num2word($count) : $count) . " $name";
	$of = ($count == 1) ? $one : $many;
}
if ($rem > 0) { push @parts, ($rem < 100) ? num2word($rem) : $rem; $of = 0; }
return ($parts[0], $of) if (@parts == 1);
return ("$parts[0] and $parts[1]", $of) if (@parts == 2);
my $last = pop @parts;
return (join(', ', @parts) . ", and $last", $of);
}

# Flags a copy and assigns it back. On Perl 5.16 a value that has been
# through taint checking keeps magic that makes _utf8_on() on it a no-op.
sub _set_utf8 {
my $ref = shift;
return unless defined ${$ref};
my $v = ${$ref};
_utf8_on($v);
${$ref} = $v;
}

# randchars' bytes mode: $len bytes from /dev/urandom or Crypt::URandom, or
# where there is neither, from rand(), with a warning; with $strict
# (fallback => 0), never from rand(): false, reported, instead
sub _random_bytes {
my ($len, $strict) = @_;
if (!defined $len) { $len = 8; }
elsif ($len !~ /^\s*\d+\s*$/ || $len <= 0) {
	warning "randchars: length '" . safe('log', $len) . "' is not a positive whole number; using 8";
	$len = 8;
}
$len += 0;
my $out = '';
if (open my $fh, '<:raw', '/dev/urandom') {
	while (length $out < $len) {
		my $n = read $fh, my $buf, $len - length $out;
		unless ($n) { error 'randchars: could not read random bytes'; return; }
		$out .= $buf;
	}
	return $out;
}
if (do { local $@; eval { require Crypt::URandom; 1 } }) {
	$out = do { local $@; eval { Crypt::URandom::urandom($len) } };
	return $out if defined $out and length $out == $len;
	error 'randchars: could not read random bytes';
	return;
}
return _insecure() if $strict;   # reported
warning 'randchars: no secure random source (/dev/urandom or Crypt::URandom); using rand()';
return join '', map { chr int rand 256 } 1 .. $len;
}

# randchars with fallback => 0, where there is no secure source: reported,
# and false
sub _insecure {
error 'randchars: no secure random source (/dev/urandom or Crypt::URandom), and fallback is off';
return;
}

# Compiles a pattern the calling code supplied. An invalid one is a mistake in
# that code, so croak at its line, with Perl's reason. $shown is what to name
# in the message when it differs from $src (a character class without []).
sub _compile {
my ($who, $what, $src, $shown) = @_;
local $@;    # leave the caller's $@ alone
$shown = $src unless defined $shown;
my $rx = eval { qr/$src/ };
return $rx if defined $rx;
my $why = $@;
$why =~ s/ at (?:(?! at ).)+? line \d+\.?\s*\z//s;    # croak adds the caller's line
$why =~ s/\s+\z//;
croak "$who: invalid $what '$shown': $why";
}

=head1 AUTHOR

Steven Vertigan. C<steve@vertigan.au>

=head1 ACKNOWLEDGEMENTS

=over 4

=item *

L<Ikegami|https://stackoverflow.com/users/589924/ikegami>

=item *

Larry Wall, The PerlPort Team, and a host of others too numerous to mention.

=item *

L</tc> is based on the title case script by John Gruber and Aristotle Pagaltzis,
L<https://gist.github.com/gruber/9f9e8650d68b13ce4d78>.

=item *

L</get_single> is based on L<Lingua::EN::PluralToSingular> by Ben Bullock.

=item *

L</ordinal> is based on L<Lingua::EN::Numbers::Ordinate> by Sean M. Burke.

=back

=head1 LICENSE

This library is free software. You may distribute it under the same terms
as Perl itself.

The parts of L</tc> taken from the title case script are under the MIT licence:

Copyright (c) 2008, John Gruber, Aristotle Pagaltzis

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to use,
copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the
Software, and to permit persons to whom the Software is furnished to do so,
subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN
AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION
WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

=cut

1;		# Return valid for require and use statements
# vim: ts=2 sts=2 sw=2 noet:

