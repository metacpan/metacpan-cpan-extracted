package Steriol;

use v5.36;
use strict;
use warnings;
use Exporter 'import';
use Steriol::Encoder;
use Steriol::Decoder;

our $VERSION   = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;
our @EXPORT_OK = qw(encode_steriol decode_steriol looks_like_steriol encode_sereal looks_like_sereal);
our %EXPORT_TAGS = (all => \@EXPORT_OK);

# No signature: a copy of $data would hold it twice (see "Short forms").
sub encode_steriol {
    return Steriol::Encoder->new($_[1])->encode($_[0]);
}

sub decode_steriol ($doc, $opt = undef) {
    return Steriol::Decoder->new($opt)->decode($doc);
}

sub looks_like_steriol ($blob) {
    return Steriol::Decoder->looks_like_steriol($blob);
}

# A Sereal document (Sereal::Encoder 7.012's bytes); no signature, as above.
sub encode_sereal {
    return Steriol::Encoder->new({ %{ $_[1] // {} }, format => 'sereal' })->encode($_[0]);
}

sub looks_like_sereal ($blob) {
    return Steriol::Decoder->looks_like_sereal($blob);
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol - compact, exact, strict binary serialization for Perl and rud1

=head1 SYNOPSIS

    use Steriol qw(encode_steriol decode_steriol looks_like_steriol);

    my $config = { name => "demo", sizes => [ 1, 2, 3 ], ratio => 0.5 };
    my $doc    = encode_steriol($config, { canonical => 1 });
    my $back   = decode_steriol($doc);

    # The object interface, with options:
    use Steriol::Encoder;
    use Steriol::Decoder;

    my $enc = Steriol::Encoder->new({ freeze_callbacks => 1 });
    my $dec = Steriol::Decoder->new({ max_num_array_entries => 10_000 });
    my $data = $dec->decode($enc->encode($config));

    # Exact numbers, written for rud1:
    use Math::BigRat;
    use Steriol::Exact;

    my $values = [ Math::BigRat->new('1/3'), Steriol::Exact->sqrt(2) ];
    my $rud1   = Steriol::Encoder->new({ plugin => 'rud1' })->encode($values);

=head1 DESCRIPTION

Steriol is a binary serialization format with two built-in pages. Every
document names its page in the header:

=over 4

=item * the Perl page (plugin 0, page byte 0x00), for Perl data as it is: numbers, strings,
booleans, references, shared and cyclic structure, weak references,
aliases, blessed objects with FREEZE/THAW hooks, regexps and v-strings;

=item * the rud1 page (plugin 1, page byte 0x04), for the values of the rud1 programming
language: integers of any size, rationals, exact numbers as expression
trees, infinities, typed values, states, strings, bytes, lists, ordered
records and packed arrays.

=back

Numbers travel exactly. An integer of any size is a varint, so a
Math::BigInt beyond 64 bits keeps every digit; on the rud1 page a
Math::BigRat is a RATIONAL in lowest terms; a Perl float is an IEEE double. Text is strict
UTF-8 both ways: strings with the UTF-8 flag are written as text and must
be valid Unicode scalar values (no surrogates, nothing above U+10FFFF);
other strings are binary. The decoder checks every length against the
bytes left before it allocates anything, rejects overlong varints,
duplicate hash keys, trailing bytes and dangling offsets, and croaks with
C<Steriol: > and the byte offset of the problem. Nothing is dropped
silently: a value Steriol cannot write is an error, not a gap.

The format is specified in L<Steriol::Spec>. L<Steriol::Encoder> and
L<Steriol::Decoder> use the XS backend when it was built, else the
pure-Perl reference implementation; both give the same results.

=head1 COMPATIBILITY

Every later Steriol decoder reads every earlier protocol version; a
later encoder may write a newer one. So upgrade the readers first, then
the writers.

What changed, and what is not there yet but comes soon (its "Not yet,
coming soon" list): see F<Changes>.

=head1 SEREAL DOCUMENTS

Steriol also writes and reads Sereal documents, as an independent
conforming implementation of the Sereal format, which the Sereal
Specification and Format License allows (its sections 1 and 4). With
C<< format => 'sereal' >> (or L</encode_sereal>) the encoder writes Sereal
protocol 7, byte for byte what Sereal::Encoder 7.012 writes with the same
options: Sereal's magic, no page byte, a Math::BigInt as an object, a
regexp as an object of class Regexp, FREEZE called with C<"Sereal">, and
Sereal's choice between the string and the number of a scalar that has
both. The decoders read raw Sereal documents of protocols 1 to 7 and
return what Sereal::Decoder returns. Compressed and checksummed Sereal
documents are not supported yet: under C<< format => 'sereal' >> the
compression options are refused, and such a document is an error naming
its method. A Sereal document carries Perl data only: the rud1 page and
third-party pages are Steriol's.

=head1 FUNCTIONS

Nothing is exported by default.

=head2 encode_steriol

    my $doc = encode_steriol($data);
    my $doc = encode_steriol($data, \%encoder_options);

=head2 decode_steriol

    my $data = decode_steriol($doc);
    my $data = decode_steriol($doc, \%decoder_options);

=head2 looks_like_steriol

    if (looks_like_steriol($blob)) { ... }

The protocol version (1) when C<$blob> starts like a raw Steriol document,
else the empty string.

=head2 encode_sereal

    my $doc = encode_sereal($data);
    my $doc = encode_sereal($data, \%encoder_options);

A Sereal document: C<encode_steriol> with C<< format => 'sereal' >> (see
L</"SEREAL DOCUMENTS">).

=head2 looks_like_sereal

    if (looks_like_sereal($blob)) { ... }

The Sereal protocol version (1 to 7) when C<$blob> starts like a raw
Sereal document, else the empty string.

=head1 THE PERL MAPPING

=over 4

=item Integers

A number Perl holds as an integer (IV or UV) is written as an integer; a
Math::BigInt as an integer of any size. Integers decode as native
integers when they fit, else as Math::BigInt.
A scalar that is both a string and a number (a string used as a number,
a number used as a string, a dualvar) is written as its integer when the
string is exactly that signed integer's decimal text (C<"42"> with 42),
else as its string, as Sereal writes them.

=item Rationals

On the Perl page a Math::BigRat is an object like any other class (the
Perl page keeps to Sereal's tags). On the rud1 page it is written as a
RATIONAL, or as an integer when its denominator is 1, and decodes as a
Math::BigRat.

=item Floats

A number Perl holds only as a float (NV) is written as a DOUBLE and
decodes as one, infinities and NaN included on the Perl page,
and C<-0.0> with its sign.

=item Booleans

The builtin booleans (C<!!1>, C<!!0>, C<builtin::true>) are written as YES
and NO and decode as builtin booleans.

=item Strings

A string with the UTF-8 flag is STR_UTF8, validated strictly; any other
string is BINARY.

=item References

Array, hash and scalar references, references to references, shared
references (REFP), aliases (ALIAS), weak references, cycles and blessed
objects are kept. Regexps keep their pattern and flags; v-strings keep
their spelling. Code references and globs are refused.

=back

=head1 THE RUD1 PAGE

With C<< plugin => 'rud1' >> the encoder writes rud1 values. rud1 is
value-semantic, so the page has no references: shared data is written
once per use, and a cycle, a scalar reference or a weak reference is an
error. Plain hashes become records with their keys sorted; hashes tied to
L<Steriol::Hash::Ordered> keep their order. Perl strings are rud1 strings
(C<str>); L<Steriol::Bytes> objects are C<bytes>. A Perl float becomes
rud1's C<f64> typed value holding its exact rational, and decodes back to
the same float; a Perl C<-0.0> has no rational and is written as a
DOUBLE, with its sign (a rud1 reader reads it as 0).
L<Steriol::Exact>, L<Steriol::Typed>, L<Steriol::State>
and L<Steriol::Packed> carry rud1's exact numbers, typed values, states
and packed arrays. Anything else is refused with an error naming where it
is in the data.

=head1 INSPIRED BY SEREAL

Steriol stands on the shoulders of L<Sereal>, the binary serialization
format created at Booking.com by Yves Orton and Steffen Mueller, with
contributions from many Sereal contributors. Its tag layout, the varint
and zigzag encodings, the track flag with REFP, ALIAS and COPY, the
header with its user-metadata suffix, and the encoder and decoder option
names all come from Sereal's specification (protocol 7.00), used under
its licence. Thanks to Yves, Steffen and everyone who built Sereal.

Steriol keeps Sereal's design for Perl data and adds: pages, so a
document is written for one plugin (Perl, rud1 or a registered third
party); integers of any size; strict UTF-8 in both
directions; and the rud1 page's rationals, exact numbers, typed values, states and
packed arrays. It drops compression for now. A Steriol document is not a
Sereal document: Steriol has its own name and its own magic, C<=\xF3tl>
(for Sereal's own documents see L</"SEREAL DOCUMENTS">).

Steriol is an independent project. It is not Sereal, and it is not
maintained or endorsed by the Sereal project or its authors. Bugs in
Steriol are Steriol's. L<Steriol::Spec> lists every difference from
Sereal 7.00.

=head1 RUD1

rud1 is a mostly functional programming language with exact numbers; see
L<https://rud1-lang.org>. Steriol is the way rud1 values travel between
rud1 programs, and between rud1 and Perl.

=head1 SEE ALSO

L<Steriol::Spec>, L<Steriol::Encoder>, L<Steriol::Decoder>,
L<Steriol::Plugin>, L<Steriol::Exact>, L<Sereal>.

=head1 SUPPORT

The source: L<https://github.com/isolution-nl/Steriol> (git:
L<https://github.com/isolution-nl/Steriol.git>). Report bugs at
L<https://github.com/isolution-nl/Steriol/issues>; a security problem
privately by email, as F<SECURITY.md> says.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol.

The code is released under the MIT License; see the F<LICENSE> file in
this distribution. The specification in L<Steriol::Spec> is a modified
version of the Sereal specification and is distributed under the Sereal
Specification and Format License 1.0; see F<LICENSE.Sereal-specification>.

=cut
