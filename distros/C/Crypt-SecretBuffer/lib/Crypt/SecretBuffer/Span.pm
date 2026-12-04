package Crypt::SecretBuffer::Span;
# VERSION
# ABSTRACT: Reference a span of bytes within a SecretBuffer
$Crypt::SecretBuffer::Span::VERSION = '0.025';
use strict;
use warnings;
use Crypt::SecretBuffer; # loads XS methods into this package
use overload 'cmp'  => \&cmp,
             '""'   => sub { 'Span('.($_[0]->buf->stringify_mask||"[REDACTED]").', pos='.$_[0]->pos.', len='.$_[0]->len.')' },
             'bool' => sub{1}; # span objects are always true


# span holds a ref to buffer, and it's less effort to let perl see it for things like iThread cloning.
sub buf { $_[0]{buf} }
*buffer= *buf;


# used by XS, can be localized
$Crypt::SecretBuffer::Span::default_trim_regex= qr/[\s]+/;


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Crypt::SecretBuffer::Span - Reference a span of bytes within a SecretBuffer

=head1 SYNOPSIS

  use Crypt::SecretBuffer;
  my $buf= Crypt::SecretBuffer->new(load_file => "secrets.conf");
  
  # Create a span, linked to $buf
  my $s= $buf->span(encoding => "UTF-8");
  
  # Trim leading whitespace
  $s->ltrim(qr/[\s]+/);
  
  # Try parsing a '[' from the current position
  if ($s->parse('[')) {
    # start of a INI-style "[header]"
    my $header_span= $s->parse(qr/[^]\n]+/);  # capture until ']' or end of line
    
    $s->parse(']')
      or die "Didn't find ']' at end of header";

    $header_span->copy_to(my $header); # no longer a secret
  }

=head1 DESCRIPTION

This module represents a span of bytes in a L<Crypt::SecretBuffer>, optionally with a character
encoding.  The methods on this object inspect the bytes of the SecretBuffer, and update the
boundaries of the span or return new Span objects for sub-spans.  When you've narrowed-in on
the data you want, you can extract it to another SecretBuffer object or a non-secret scalar
using L</copy_to>.

This module provides some basic parsing ability for SecretBuffer text.  While the "right tool for
the job" would normally be Perl's regex engine, I have found no practical way to apply regexes to
the buffer without it getting copied into global scalars, which would defeat the purpose of
SecretBuffer.  L<https://www.perlmonks.org/?node_id=11166676>.

=head1 CONSTRUCTORS

=head2 new

  $span= Crypt::SecretBuffer::Span->new(%attributes);

The only required attribute is C<buf>.  C<pos> defaults to 0, C<lim> defaults to the length of
the buffer, and C<encoding> defaults to C<ISO8859_1> which treats each byte as an 8-bit unicode
codepoint.

If called as a method on an object, this behaves the same as L</clone>.

=head2 clone

  $span= $span->clone(%attributes);

Create a new span that inherits C<pos>, C<lim>, C<buf>, and C<encoding> from the first span
if they weren't overridden in the attributes.

=head2 subspan

  $span= $span->subspan($pos, $len);
  $span= $span->subspan(pos => $pos, lim => $lim);

Like C<clone>, but C<$pos> and C<$lim> (and negative L<$len> values) are relative to the current
span instead of absolute offsets into the buffer.

=head1 ATTRIBUTES

=head2 buf

The C<SecretBuffer> this span refers to.  Spans hold a strong reference to the buffer.

=over

=item buffer

Alias for C<buf>.

=back

=head2 pos

The parse position.  This is a byte offset within the SecretBuffer, even when using a multibyte
encoding.  This is never less than zero.

=head2 len

The count of bytes in this span.  This is never less than zero, and will never refer past the
end of the buffer unless you alter the buffer length.

=over

=item length

Alias for C<len>.

=back

=head2 lim

The "limit" (one-beyond-the-end) position, equal to C<< pos + len >>.  Note that changes to the
buffer may result in C<pos> or C<lim> referring to non-existent bytes, which will die if you try
to acces them.  (a perl "die", not C "undefined behavior")

=head2 encoding

Read-only; this determines how characters will be iterated within the SecretBuffer.
This carries over to Span objects created from this span.
See L<Crypt::SecretBuffer/Character Encodings>.

=head2 last_error

Some parse functions return C<undef> on failure and set this attribute to something more
informative.  Only check this attribute after one of those parse functions has failed.

=head2 bytes_needed

Read-only.  When L</parse_packed>, L</parse_lenprefixed>, or one of the integer parse methods
fails because the span ended too soon, this is the minimum number of additional bytes that
must be added to the end of the span before it could succeed.  It is a lower bound: the
parser only knows what the item it stopped on requires, not what follows it.  It is C<0> if
the failure was not caused by the end of the span (so more data will not help), and is reset
to C<0> whenever L</last_error> is cleared.

  # read a C<N/a*> message from a stream, reading no more than required
  my $span= $buf->span;
  my $msg;
  until (($msg)= $span->parse_packed('N/a*')) {
    my $n= $span->bytes_needed or die $span->last_error;
    $buf->append_sysread($fh, $n) or die "EOF";
    $span->lim($buf->length);
  }

=head1 METHODS

=head2 parse

  $span= $span->parse($pattern);
  $span= $span->parse($pattern, $flags=0);

If the current span begins with C<$pattern>, return the span describing that pattern and advance
L</pos> to the end of that match.  If not, return C<undef> and C<pos> is unchanged.
See L<Crypt::SecretBuffer/Match Flags> for the list of flags.

=over

=item rparse

Alias for C<< parse($pattern, MATCH_REVERSE) >>.  It parses and removes backward from the end of
the span.

=back

=head2 trim

  $span->trim->...
  $span->trim($pattern)->...
  $span->trim($pattern, $flags)->...

Remove C<$pattern> from the start and end of the Span.  Returns the same C<Span> object, for
chaining.  If you need to know how much was removed, use C<parse>/C<rparse> instead.  Note that
this only removes the pattern once, unless you provide the C<MATCH_MULTI> flag or specify '+' on
the end of your regex.

The default pattern is C<< qr/[\s]+/ >>.

See L<Crypt::SecretBuffer/Match Flags> for the list of flags.

=over

=item ltrim

Only remove from the start of the Span

=item rtrim

Only remove from the end of the Span

=back

=head2 parse_base128be

  $len= $span->parse_base128be;

Parse a big-endian base128 encoding where the high-bit indicates continuation, same as
C<< unpack 'w' >>.  On failure, returns C<undef> and sets L</last_error>.

=head2 parse_base128le

  $len= $span->parse_base128le;

Parse a little-endian base128 encoding where the high-bit indicates continuation, such as used
by Google Protocol Buffers.  On failure, returns C<undef> and sets L</last_error>.

=head2 parse_asn1_der_length

  $len= $span->parse_asn1_der_length;

Parse the variable-length integer used by ASN.1 DER encoding for the length of an element.
On failure, returns C<undef> and sets L</last_error>.

=head2 unpack

  my @values= $span->unpack('C/a* N');         # does not change pos
  my $arrayref= $span->unpack_to_array($format);
  my @values= $span->parse_packed($format)       # advances pos
    or die $span->last_error;
  my $arrayref= $span->parse_packed_to_array($format);

This is like perl's own C<unpack>, for decoding the framing around the secret parts of a
message.  Integers are returned as plain (non-secret) perl numbers.  Bytes (C<a>) are returned
as Span objects referring to this span's buffer, so the secret is never copied into a perl
scalar.

=over

=item Variants

=over

=item unpack

Returns a list.  Does not modify C<pos>.

=item unpack_to_array

Returns an arrayref.  Does not modify C<pos>.

=item parse_packed

Returns a list.  Advances C</pos> on success.

=item parse_packed_to_array

Returns n arrayref.  Advances C</pos> on success.

=back

If the span does not hold the data the format describes, these return an empty list (or
C<undef> for the C<_to_array> variants), set L</last_error> and L</bytes_needed>, and leave
L</pos> unchanged.
They die if the C<$format> is invalid or unsupported.

=item Supported codes

  c  C          signed / unsigned 8-bit
  s  S          signed / unsigned 16-bit, host byte order
  l  L          signed / unsigned 32-bit, host byte order
  q  Q          signed / unsigned 64-bit, host byte order
  n  N          unsigned 16 / 32-bit big-endian
  v  V          unsigned 16 / 32-bit little-endian
  w             variable-length base128, big-endian (perl's BER integer)
  W             ASN.1 DER length         ** not perl's meaning of 'W' **
  a             bytes, returned as a Span
  x             skip a byte
  ( ... )       group

=item 'W' is the ASN.1 DER length

B<In perl, C<W> means a character value which can be above 255.>  That has no use for a byte
buffer, so here C<W> is instead the length encoding of ASN.1 DER, the same as
L</parse_asn1_der_length> and L<Crypt::SecretBuffer/append_asn1_der_length>.  C<W/a*> reads
the length and contents of a DER element.  It takes no C<< < >> or C<< > >> modifier.

=item Modifiers

C<< < >> and C<< > >> select little-endian or big-endian on C<s S l L q Q> and on groups, as in
perl.  As an extension, they are also allowed on C<w>: C<< w< >> is the little-endian base128
used by Google Protocol Buffers, and C<< w> >> is the same as C<w>.

=item Repeat counts

A count of C<N> or C<[N]> repeats the item, or for C<a> and C<x> it is the number of bytes.
C<*> repeats until the end of the span, and the data must end on a whole item: C<N*> on
5 bytes fails rather than ignoring the last byte.  On C<a>, C<*> takes the rest of the span.

=item Length or count prefixes with '/'

An integer followed by C</> supplies the count of the next item.  C<N/a*> reads a 32-bit
length followed by that many bytes, and C<C/(n v)> reads an 8-bit count followed by that many
groups.  Unlike perl, a length longer than the remaining data is an error instead of
returning truncated bytes.

=item Not supported

Floating point, strings other than C<a>, C<U>, C<j J i I p P>, C<@ . X>, and C<!> are not
supported.

=back

On perls with 32-bit integers, 64-bit values which don't fit are returned as L<Math::BigInt>
objects.

=head2 parse_lenprefixed

  ($str)= $span->parse_lenprefixed         # count=1
    or croak $span->last_error;
  @spans= $span->parse_lenprefixed(5);     # count=5
  @spans= $span->parse_lenprefixed(-1);    # count=as many as available

Parse one or more length-prefixed spans from the start of this span, returning a list of Span
objects and updating C<pos> if fully successful.  Each length is a variable-length
Base128-BigEndian integer (C<w> in perl's C<pack>), as written by
L<Crypt::SecretBuffer/append_lenprefixed>.

This is shorthand for C<< parse_packed("(w/a*)$count") >>, with C<*> for a C<$count> of C<-1>.

If I<all> repetitions succeed, it advances L</pos> of the span it was called on and returns the
list of Spans.  If I<any> fail (due to early end of span or integer overflow) this returns an
empty list and sets the L</last_error> attribute.  For C<$count == -1>, the final
length-prefixed string must end at exactly the end of the span, or it is considered a failure.
A C<$count> of C<-1> on an empty span succeeds with an empty list, so check L</last_error> to
tell this apart from failure.

=head2 consume_bom

  # On a buffer which may begin with a BOM:
  $span->consume_bom->cmp("\x{100}");

Look for an optional L<Byte-Order-Mark|https://en.wikipedia.org/wiki/Byte_order_mark> at the
start of the span, and if found, change the encoding and advance the span start to the next
character.

  First bytes       Encoding
  -----------       --------
  FE FF             UTF16BE
  FF FE             UTF16LE
  EF BB BF          UTF8

This returns the original Span object, with C<pos> and C<encoding> modified if a BOM was found.
This allows you to chain methods on a span object while conveniently processing the BOM.

This does not work if another encoding is being used to see those bytes, such as decoding BASE64.
A Span can have only one encoding, so if you need to decode BASE64 and then process a BOM, you
need to use L</copy> to create a new SecretBuffer of raw bytes, then decode the BOM.

=over

=item set_up_us_the_bom

Provided as an alias, for fun.

=back

=head2 starts_with

  $bool= $span->starts_with($pattern);

Return a boolean of whether $pattern matches from the start of the Span.

=head2 ends_with

  $bool= $span->ends_with($pattern);

Return a boolean of whether $pattern matches ending at the end of the Span.

=head2 scan

  $span= $span->scan($pattern, $flags=0);

Look for the first occurrence of a pattern in this Span.  Return a new Span describing where it
was found, or undef if not found.  The current Span is unchanged.
See L<Crypt::SecretBuffer/Match Flags> for the list of flags.

=head2 copy

=head2 copy_to

=head2 append_to

  $secret= $span->copy(%options);
  $span->copy_to($scalar_or_secret, %options);
  $span->append_to($scalar_or_secret, %options);

Copy the current span of bytes.  C<copy> returns a new SecretBuffer object.  C<copy_to> replaces
the content of a SecretBuffer or scalar.  C<append_to> appends to a SecretBuffer or scalar.
(There is intentionally I<not> a method to I<return> a scalar, to avoid easily leaking secrets)

Options:

=over

=item encoding => $encoding

Specify the encoding for the destination.  The bytes/characters are read from the current buffer
using the Span's C<encoding> attribute.  The default is to assume the same destination encoding
as the source and simply duplicate the byte string, *unless* the destination is a Perl scalar
and the source encoding was a type of unicode, in which case the default is to copy as Perl
"wide characters" (which is internally UTF-8).  If you specify UTF-8 here, you will receive
bytes of UTF-8 rather than perl wide characters.

=item wrap => $integer

When encoding output as C<BASE64> or C<HEX>, insert separators after every
C<wrap> encoded characters.  Set this to 0 (default) to disable wrapping.

=item wrap_delim => $string

When C<wrap> is enabled, this is the byte string inserted between wrapped
chunks.  If omitted, wrapping does not insert anything.

=back

=head2 memcmp

  $cmp= $span->memcmp($other_thing);

Compare contents of the span byte-by-byte to another Span (or SecretBuffer, or plain scalar).
See L<Crypt::SecretBuffer/memcmp>.

=head2 cmp

  $cmp= $span->cmp($other_thing);

Iterate codepoints of this Span and compare each numerically to the codepoints of another Span
(or SecretBuffer, or plain scalar).  Like C<memcmp>, since version 0.019 this iterates the full
length of the shortest string to help mitigate side-channel timing attacks, but there are better
constant-time algorithms available and you are responsible for deciding whether this
implementation is sufficient to prevent side-channel attacks in your application.
This method is also used as the overloaded 'cmp' operator.
This is B<not> a locale-aware comparison.

=head1 VERSION

version 0.025

=head1 AUTHOR

Michael Conrad <mike@nrdvana.net>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Michael Conrad.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
