package Steriol::Encoder;

use v5.36;
use strict;
use warnings;

our $VERSION = '0.002';
$Carp::Internal{ +__PACKAGE__ }++;

# The backend: an XS one when it loads, unless STERIOL_PP is set; else PP.
our $BACKEND;
BEGIN {
    if (!$ENV{STERIOL_PP} && eval { require Steriol::Encoder::XS; 1 }) {
        $BACKEND = 'Steriol::Encoder::XS';
    }
    else {
        require Steriol::Encoder::PP;
        $BACKEND = 'Steriol::Encoder::PP';
    }
}
our @ISA = ($BACKEND);

sub backend ($) { $BACKEND }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Encoder - the Steriol encoder, object interface

=head1 SYNOPSIS

    use Steriol::Encoder;

    my $enc = Steriol::Encoder->new({ canonical => 1 });
    my $doc = $enc->encode($data);
    my $doc = $enc->encode($data, $header_data);

    my $rud1 = Steriol::Encoder->new({ plugin => "rud1" })->encode($value);

    my $sereal = Steriol::Encoder->new({ format => "sereal" })->encode($data);

=head1 DESCRIPTION

The object interface to the Steriol encoder. The option names are
Sereal's where Sereal has the same option. The work is done by a backend:
C<Steriol::Encoder::XS> when it was built (a C compiler at install time), else the
pure-Perl reference implementation L<Steriol::Encoder::PP>. Setting
C<STERIOL_PP=1> in the environment before the module loads forces the
pure-Perl backend. Both backends give the same results.

=head1 METHODS

=head2 new

    my $obj = Steriol::Encoder->new(\%options);

An unknown option is an error.

=head2 encode

    my $doc = $enc->encode($data);
    my $doc = $enc->encode($data, $header_data);

Returns the document as a byte string. With C<$header_data>, that value
is written as the user-metadata header, on the same page.

=head2 encode_to_file

    $enc->encode_to_file($file, $data);
    $enc->encode_to_file($file, $data, 1);    # append
    Steriol::Encoder->encode_to_file($file, $data);

Writes the document of C<$data> to C<$file>, replacing it, or appended
to it when the third argument is true; called on the class, with default
options. Croaks when the file cannot be opened, written or closed.

=head2 page

The page offset the encoder writes.

=head2 backend

The class doing the work: C<Steriol::Encoder::PP> or C<Steriol::Encoder::XS>.

=head1 OPTIONS

=over 4

=item C<format>

C<steriol> (the default) or C<sereal>. Under C<sereal> the encoder writes
a Sereal document, as an independent conforming implementation of the
Sereal format (which the Sereal Specification and Format License allows):
Sereal protocol 7, byte for byte what Sereal::Encoder 7.012 writes with
the same options. There a Math::BigInt (of any size) is an object like any
other, a regexp an object of class Regexp around a REFN REGEXP, FREEZE gets
C<"Sereal"> and its results are always a REFN ARRAY, and the last weak
reference to data that nothing in the data holds strongly is written
strong (its WEAKEN a PAD), so that the data survives; Steriol's own format
refuses that weak reference instead. Only the Perl page exists there:
another C<plugin> is an error. Document compression is not built yet:
Sereal's C<compress>, C<snappy> and C<snappy_incr> are refused when true,
and C<compress_threshold>, C<compress_level> and C<snappy_threshold>, which
change nothing without compression, are accepted. Outside C<sereal> these
six are unknown options.

=item C<plugin>

The plugin the document is written for: C<perl> (page byte 0x00, the
default), C<rud1> (0x04), or the name, or the page byte, of a plugin
registered with L<Steriol::Plugin>.
On the rud1 page the encoder writes the Perl values that have a rud1 form
and refuses the rest with an error naming the place in the data: see
L<Steriol/"THE RUD1 PAGE">.

=item C<croak_on_bless>

Refuse blessed references (Math::BigInt and regexps, which
are values, excepted).

=item C<refuse_objects>

The same as C<croak_on_bless>, under the name the decoder uses too.

=item C<no_bless_objects>

Write objects as the plain data inside them, without their class (and
without calling C<FREEZE>). Under C<< format => 'sereal' >> it excludes
C<freeze_callbacks>, as in Sereal: the two together are an error.

=item C<freeze_callbacks>

Call C<< $obj->FREEZE("Steriol") >> on objects whose class has a
C<FREEZE> method, and write the class and the results as
OBJECT_FREEZE. The decoder calls C<< Class->THAW("Steriol", @results) >>.
A FREEZE method may change the data being written: each array and hash
is written with the elements it had when the encoder entered it (the XS
backend keeps the elements themselves, so a scalar changed in place is
written changed; the PP backend keeps their values).

=item C<max_recursion_depth>

The deepest nesting written, by the decoder's measure (see
L<Steriol::Decoder/max_recursion_depth>), so that a decoder with the same
limit reads every document written; default 10000.

=item C<canonical>

Sets the defaults of C<sort_keys> (1) and C<canonical_refs> (1), as in
Sereal, so equal data gives equal documents. The rud1 page always sorts
plain hashes.

=item C<sort_keys>

The order of a plain hash's keys: 0 as Perl keeps them in its buckets,
as Sereal writes them (the default; the order does not change with
C<PERL_PERTURB_KEYS>), 1 by the length of the key's bytes, then the bytes, 2 in C<cmp> order, 3
in reverse C<cmp> order. Hashes tied to L<Steriol::Hash::Ordered> keep
their order.
A magical hash such as C<%ENV>, or a restricted hash with deleted keys,
goes in the order of C<keys>, as in Sereal.

A running C<each> on a hash goes on undisturbed when the hash is
written, whatever the options, on both backends: a magical, restricted
or tied hash too, whose keys come through its iterator (the place of
C<each> is found and put back; a tied hash is assumed to give its keys
in the same order each time it is not changed).

=item C<canonical_refs>

Write every array and hash reference in its long form (REFN ARRAY,
REFN HASH), never as ARRAYREF or HASHREF: see L</"SHORT FORMS">.

=item C<no_shared_hashkeys>

Write every hash key in full. Without it, a key equal to an earlier one
is a COPY of it, whatever their lengths (as in Sereal).

=item C<dedupe_strings>

Write a string value longer than 3 characters that equals an earlier one as
a COPY of it.

=item C<aliased_dedupe_strings>

Write an array element or hash value that equals an earlier string
longer than 3 characters as an ALIAS of it: the decoder gives one scalar.

=item C<undef_unknown>, C<stringify_unknown>, C<warn_unknown>

What has no form on the Perl page (code, globs, I/O handles) is an
error by default; with C<undef_unknown> it is written as undef, with
C<stringify_unknown> as its string. C<warn_unknown> 1 warns for each; -1
warns except for objects that overload C<"">.

=item C<chunk_size>

On the rud1 page, a string or byte string longer than this many bytes
(UTF-8 bytes for a string) is written in chunks of at most this many
bytes, as CHUNKED_STR_UTF8 or CHUNKED_BINARY; a string's chunks end on
whole code points. Default 1048576 (1 MiB); 0 writes every string in
one piece; else at least 4.

=item C<threads>

C<auto> (the default) or a whole number; C<STERIOL_THREADS> in the
environment overrides it.

=back

=head1 NUMBERS AND STRINGS

A scalar that is both a string and a number (a string used as a number,
a number used as a string, a dualvar) is written as its integer when the
string is exactly that signed integer's decimal text (C<"42"> with 42),
else as its string, so neither face is lost; a float with a string is
its string, as in Sereal. A C<-0.0> is written with its sign on both
pages.

Under C<< format => 'sereal' >> the choice is Sereal's (found by testing
Sereal::Encoder 7.012 as a black box), which looks at the ends of the
string only: a string with an integer is that integer when the string
starts like it (C<1> to C<9>, or a minus and C<1> to C<9>, or is C<"0">)
and ends in a digit, so C<dualvar(5, "16")> is written as 5; with a float
too, only an integer's plain decimal text gives the integer. A string with
a float alone is that float when the float is above 0 and the string has
at least 9 characters, starts with C<1> to C<9> or C<0.>, and ends in C<1>
to C<9>.

=head1 SHORT FORMS

An array or hash that only one reference holds is written in the short
form (ARRAYREF_n, HASHREF_n) when it has fewer than 16 elements, as
Sereal does: whatever more than one reference holds (or a weak
reference refers to) may be met again, so it gets the long form, whose
tag a later REFP can point at. The count is Perl's own reference count,
taken when C<encode> is called: data that is also held by a variable of
the caller's, a temporary copy or a list being built is held twice, and
gets the long form. Both forms decode to the same value. The encoder
writes in one pass: a value is written when it is first met, and a
second meeting sets the track flag of its tag in place.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
