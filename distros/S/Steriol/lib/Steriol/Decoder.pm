package Steriol::Decoder;

use v5.36;
use strict;
use warnings;

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

# The backend: an XS one when it loads, unless STERIOL_PP is set; else PP.
our $BACKEND;
BEGIN {
    if (!$ENV{STERIOL_PP} && eval { require Steriol::Decoder::XS; 1 }) {
        $BACKEND = 'Steriol::Decoder::XS';
    }
    else {
        require Steriol::Decoder::PP;
        $BACKEND = 'Steriol::Decoder::PP';
    }
}
our @ISA = ($BACKEND);

sub backend ($) { $BACKEND }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Decoder - the Steriol decoder, object interface

=head1 SYNOPSIS

    use Steriol::Decoder;

    my $dec  = Steriol::Decoder->new({ max_recursion_depth => 100 });
    my $data = $dec->decode($doc);
    my ($data, $header) = $dec->decode_with_header($doc);
    my $header = $dec->decode_only_header($doc);

=head1 DESCRIPTION

The object interface to the Steriol decoder. The option names are
Sereal's where Sereal has the same option. The work is done by a backend:
C<Steriol::Decoder::XS> when it was built (a C compiler at install time), else the
pure-Perl reference implementation L<Steriol::Decoder::PP>. Setting
C<STERIOL_PP=1> in the environment before the module loads forces the
pure-Perl backend. Both backends give the same results.

=head2 Sereal documents

The decoder also reads Sereal documents, as an independent conforming
implementation of the Sereal format (which the Sereal Specification and
Format License allows): raw documents of Sereal protocols 1 to 7, recognised
by either of Sereal's magics, give what Sereal::Decoder 7.012 returns with
the same options. THAW gets C<"Sereal">, and a weak reference whose
referent nothing in the document holds is undef (Steriol's own documents
refuse it). A compressed or checksummed Sereal document is an error naming
its method (Snappy, zlib, Zstandard, a keyed checksum): document
compression is not built yet. Two differences remain: a regexp without its
object (written under Sereal's C<no_bless_objects>) comes back as a qr//,
which Perl blesses into Regexp, where Sereal::Decoder gives a bare regexp
reference; and the stricter checks of L<Steriol::Spec> (duplicate hash
keys, trailing bytes, offsets to the wrong kind of item) apply to Sereal
documents too. The XS backend reads protocols 2 to 7 itself and hands
protocol 1, whose offsets count differently, to the reference code.

=head1 METHODS

=head2 new

    my $obj = Steriol::Decoder->new(\%options);

An unknown option is an error.

=head2 decode

    my $data = $dec->decode($doc);

Decodes a whole document, on any page this perl knows. Every error
croaks with a message starting with C<Steriol: > and ending with the byte
offset where the problem was found.

=head2 decode_with_header

    my ($data, $header) = $dec->decode_with_header($doc);

=head2 decode_only_header

    my $header = $dec->decode_only_header($doc);

Reads only the header; the body is not looked at.

=head2 decode_with_offset

    my $data = $dec->decode_with_offset($blob, $offset);

Decodes the document that starts at byte C<$offset> (from 0) of C<$blob>;
the document ends where its root item ends, and the bytes after it are
left alone. With the C<incremental> option, the bytes before the offset
and the document are removed from C<$blob>.

=head2 decode_with_header_and_offset

    my ($data, $header) = $dec->decode_with_header_and_offset($blob, $offset);

=head2 decode_only_header_with_offset

    my $header = $dec->decode_only_header_with_offset($blob, $offset);

As L</decode_with_header> and L</decode_only_header>, for the document
at C<$offset>.

=head2 bytes_consumed

    my $n = $dec->bytes_consumed;

The length of the document the last decode read (0 after
a header-only decode).

=head2 decode_from_file

    my $data = $dec->decode_from_file($file);
    my @docs = $dec->decode_from_file($file);    # incremental
    my $data = Steriol::Decoder->decode_from_file($file);

Decodes the document in C<$file>; called on the class, with default
options. With the C<incremental> option and in list context, every
document in the file, one after the other.

=head2 looks_like_steriol

    Steriol::Decoder->looks_like_steriol($blob)

The protocol version (1) when C<$blob> starts like a raw Steriol 1
document, else the empty string. A cheap check, not a validation.

=head2 looks_like_sereal

    Steriol::Decoder->looks_like_sereal($blob)

The Sereal protocol version (1 to 7) when C<$blob> starts like a raw
Sereal document, else the empty string. A cheap check, not a validation.

=head2 backend

The class doing the work: C<Steriol::Decoder::PP> or C<Steriol::Decoder::XS>.

=head1 OPTIONS

=over 4

=item C<refuse_objects>

Refuse documents holding objects (OBJECT, OBJECTV and their FREEZE forms).

=item C<no_bless_objects>

Decode objects without blessing them; frozen objects decode as the array
of their FREEZE results, without calling THAW.

=item C<max_recursion_depth>

The deepest nesting accepted; default 10000. Each REFN, ARRAY, HASH,
ARRAYREF_n, HASHREF_n, WEAKEN, OBJECT(V) and OBJECT(V)_FREEZE goes one
level deeper, as in Sereal: C<[[1]]> is 2 deep when each array is held
once (ARRAYREF_n), and a shared array, written as REFN ARRAY, takes 2
levels. On the rud1 page each array, hash, EXACT, TYPED (a float is a
TYPED C<f64>) and STATE goes one level deeper. The encoders count the
same way with their own C<max_recursion_depth>. Sereal's decoder counts
the same levels, but refuses at its limit itself: its limit N allows
N - 1 levels.

=item C<max_num_hash_entries>, C<max_num_array_entries>, C<max_string_length>

Limits on hash and array sizes and string lengths in bytes; 0, the
default, means no limit beyond the document's own length: a count larger
than the bytes left is always refused before anything is allocated.

=item C<validate_utf8>

On the Perl page, refuse invalid UTF-8 in text strings (STR_UTF8) and hash
keys; off by default, with Sereal's name and meaning. Without it such a
string is kept as it stands, its bytes with Perl's UTF-8 flag on, as
Sereal keeps it: Perl may warn about it, or die in a pattern match. Class
names and a regexp's pattern and modifiers are always checked, as Perl
looks them up or compiles them, and the rud1 page always checks.

=item C<ordered_hashes>

Decode hashes as hashes tied to L<Steriol::Hash::Ordered>, keeping the
written order. On by default for the rud1 page, whose records are
ordered; off by default for the Perl page.

=item C<no_thaw_objects>

With Sereal's name and meaning: a frozen object (OBJECT_FREEZE,
OBJECTV_FREEZE) is not given to its class's THAW. It decodes as the array
of its FREEZE results with the class name appended, blessed into
C<Steriol::Decoder::THAW_args>. C<no_bless_objects> goes first: with
both, the array comes back unblessed and without the class name.

=item C<set_readonly>, C<set_readonly_scalars>

With Sereal's names and meanings. C<set_readonly> makes the decoded data
read-only all the way down: every scalar, and every array and hash itself.
C<set_readonly_scalars> makes only the scalars that are not references
read-only. With both, C<set_readonly> wins. A Math::BigInt or
Math::BigRat is a value: its inside is left alone.

=item C<incremental>

With Sereal's name and meaning: every decode removes the document it read
(and, with an offset, the bytes before it) from the front of its input,
which must be modifiable, so that a buffer of documents can be decoded
one after the other. Off by default.

=item C<max_uncompressed_size>

Sereal's name: the largest size a compressed document may decompress to
(0, the default, means no limit). It must be a whole number. Document
compression is not built in this release, so it changes nothing: a
compressed Sereal document is an error anyway.

=item C<threads>

C<auto> (the default, as many threads as the machine has CPUs) or a whole
number; C<STERIOL_THREADS> in the environment overrides it. Sereal has no
such option. The XS backend uses it only to check that a string of 1 MiB
or more is valid UTF-8, with at most 16 threads. 0 or 1 means one thread.
The pure-Perl backend accepts the option and runs single-threaded.

=back

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
