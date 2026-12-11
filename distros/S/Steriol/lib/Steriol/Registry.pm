package Steriol::Registry;

use v5.36;
use strict;
use warnings;
use Exporter 'import';
use Carp ();
use Math::BigInt ();

our $VERSION = '0.002';

use constant {
    MAGIC            => "=\xF3tl",
    PROTOCOL_VERSION => 1,

    SEREAL_MAGIC_V1     => "=srl",        # Sereal protocol 1 and 2
    SEREAL_MAGIC_V3     => "=\xF3rl",    # Sereal protocol 3 and later
    SEREAL_PROTOCOL_MAX => 7,             # the newest Sereal protocol read and written

    PAGE_PERL => 0x00,
    PAGE_RUD1 => 0x04,

    PAGE_BITS => 0x03,    # the two low bits of the page byte: the plugin's own

    RUD1_MODE_PLAIN => 0,    # the rud1 plugin's bits: its mode
    RUD1_MODE_SPANS => 1,    # compressed spans: not confirmed yet, rejected
};

# The built-in pages: page byte (plugin id << 2, bits 0) => name.
our %PAGE = (PAGE_PERL, 'perl', PAGE_RUD1, 'rud1');

# --- the shared tags: on both built-in pages, at their Sereal values -------
use constant {
    POS_0          => 0x00,
    NEG_16         => 0x10,
    VARINT         => 0x20,
    ZIGZAG         => 0x21,
    FLOAT          => 0x22,
    DOUBLE         => 0x23,
    UNDEF          => 0x25,
    BINARY         => 0x26,
    STR_UTF8       => 0x27,
    REFN           => 0x28,
    REFP           => 0x29,
    HASH           => 0x2a,
    ARRAY          => 0x2b,
    ALIAS          => 0x2e,
    COPY           => 0x2f,
    NO             => 0x34,
    YES            => 0x35,
    FLOAT_128      => 0x38,
    NEG_VARINT     => 0x3c,
    PACKET_START   => 0x3d,
    EXTEND         => 0x3e,
    PAD            => 0x3f,
    ARRAYREF_0     => 0x40,
    HASHREF_0      => 0x50,
    SHORT_BINARY_0 => 0x60,
    TRACK_FLAG     => 0x80,

    EXT_DECLARE        => 0x01,
    EXT_VSTRING_BINARY => 0x26,
    EXT_VSTRING_UTF8   => 0x27,
    EXT_UNDEF_DEADLY   => 0xff,
};

# --- plugin 0, Perl (page byte 0x00): the Perl-only tags. 0x36 and 0x37 stay
# reserved, as in Sereal.
use constant {
    LONG_DOUBLE     => 0x24,
    OBJECT          => 0x2c,
    OBJECTV         => 0x2d,
    WEAKEN          => 0x30,
    REGEXP          => 0x31,
    OBJECT_FREEZE   => 0x32,
    OBJECTV_FREEZE  => 0x33,
    CANONICAL_UNDEF => 0x39,
    FALSE           => 0x3a,
    TRUE            => 0x3b,
};

# --- plugin 1, rud1 (page bytes 0x04 to 0x07): rud1's own tags, in the
# Perl-only slots and in Sereal's two reserved ones.
use constant {
    R_EXACT    => 0x2c,
    R_TYPED    => 0x2d,
    R_STATE    => 0x30,
    R_PACKED   => 0x31,
    R_POS_INF  => 0x32,
    R_NEG_INF  => 0x33,
    R_RATIONAL => 0x36,
    R_SPAN     => 0x37,
    R_CHUNKED_BINARY   => 0x39,
    R_CHUNKED_STR_UTF8 => 0x3a,
};

my @SHARED_NAME;
for my $t (0 .. 127) {
    $SHARED_NAME[$t] =
          $t <= 0x0f ? "POS_$t"
        : $t <= 0x1f ? 'NEG_' . (32 - $t)
        : $t >= 0x60 ? 'SHORT_BINARY_' . ($t - 0x60)
        : $t >= 0x50 ? 'HASHREF_' . ($t - 0x50)
        : $t >= 0x40 ? 'ARRAYREF_' . ($t - 0x40)
        : sprintf('RESERVED_0x%02x', $t);
}
@SHARED_NAME[ 0x20, 0x21, 0x22, 0x23, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x2b, 0x2e, 0x2f,
    0x34, 0x35, 0x38, 0x3c, 0x3d, 0x3e, 0x3f ] = qw(
    VARINT ZIGZAG FLOAT DOUBLE UNDEF BINARY STR_UTF8 REFN REFP HASH ARRAY ALIAS COPY
    NO YES FLOAT_128 NEG_VARINT PACKET_START EXTEND PAD);

our @PERL_TAG_NAME = @SHARED_NAME;
@PERL_TAG_NAME[ 0x24, 0x2c, 0x2d, 0x30, 0x31, 0x32, 0x33, 0x39, 0x3a, 0x3b ] = qw(
    LONG_DOUBLE OBJECT OBJECTV WEAKEN REGEXP OBJECT_FREEZE OBJECTV_FREEZE
    CANONICAL_UNDEF FALSE TRUE);

our @RUD1_TAG_NAME = @SHARED_NAME;
@RUD1_TAG_NAME[ 0x2c, 0x2d, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x39, 0x3a ] =
    qw(EXACT TYPED STATE PACKED POS_INF NEG_INF RATIONAL SPAN CHUNKED_BINARY CHUNKED_STR_UTF8);

my @SHARED = qw(
    POS_0 NEG_16 VARINT ZIGZAG FLOAT DOUBLE UNDEF BINARY STR_UTF8 REFN REFP
    HASH ARRAY ALIAS COPY NO YES FLOAT_128 NEG_VARINT
    PACKET_START EXTEND PAD ARRAYREF_0 HASHREF_0 SHORT_BINARY_0 TRACK_FLAG
    EXT_DECLARE EXT_VSTRING_BINARY EXT_VSTRING_UTF8 EXT_UNDEF_DEADLY
);
my @PERL = qw(
    LONG_DOUBLE OBJECT OBJECTV WEAKEN REGEXP OBJECT_FREEZE OBJECTV_FREEZE
    CANONICAL_UNDEF FALSE TRUE @PERL_TAG_NAME
);
my @RUD1 = qw(R_EXACT R_TYPED R_STATE R_PACKED R_POS_INF R_NEG_INF R_RATIONAL R_SPAN R_CHUNKED_BINARY R_CHUNKED_STR_UTF8
    RUD1_MODE_PLAIN RUD1_MODE_SPANS @RUD1_TAG_NAME);
my @CORE = qw(MAGIC PROTOCOL_VERSION SEREAL_MAGIC_V1 SEREAL_MAGIC_V3 SEREAL_PROTOCOL_MAX PAGE_PERL PAGE_RUD1 PAGE_BITS %PAGE
    tag_name page_name page_id page_bits varint zigzag);

our @EXPORT_OK   = (@CORE, @SHARED, @PERL, @RUD1);
our %EXPORT_TAGS = (
    core => \@CORE,
    perl => [ @CORE, @SHARED, @PERL ],
    rud1 => [ @CORE, @SHARED, @RUD1 ],
    all  => \@EXPORT_OK,
);

sub tag_name ($page, $byte) {
    $page &= ~PAGE_BITS & 0xff;
    my $names = $page == PAGE_PERL ? \@PERL_TAG_NAME : $page == PAGE_RUD1 ? \@RUD1_TAG_NAME : undef;
    return sprintf('0x%02x', $byte) unless $names;
    my $name = $names->[ $byte & 0x7f ];
    return $byte & TRACK_FLAG ? "$name+T" : $name;
}

sub page_id   ($page) { $page >> 2 }
sub page_bits ($page) { $page & PAGE_BITS }

# The threads option of the encoders and decoders: "auto" (the default), or
# a whole number of threads, 0 meaning none. STERIOL_THREADS overrides it.
# The pure-Perl backends accept it and run single-threaded.
sub check_threads ($self) {
    my $t = $ENV{STERIOL_THREADS} // $self->{threads} // 'auto';
    Carp::croak('Steriol: threads is "auto" or a whole number') unless $t eq 'auto' || $t =~ /\A[0-9]+\z/;
    $self->{threads} = $t;
    return;
}

# The name of the plugin a page byte names, with its two bits when they
# are not 0.
sub page_name ($page) {
    my $base = $page & ~PAGE_BITS & 0xff;
    my $name = $PAGE{$base};
    if (!defined $name && (my $p = Steriol::Plugin->can('by_offset') && Steriol::Plugin->by_offset($base))) {
        $name = $p->name;
    }
    $name //= sprintf('unassigned 0x%02x', $base);
    $name .= ' (' . ($base == PAGE_RUD1 ? 'mode' : 'bits') . ' ' . ($page & PAGE_BITS) . ')' if $page & PAGE_BITS;
    return $name;
}

# The shortest varint of a non-negative integer, native or Math::BigInt.
sub varint ($n) {
    my $out = '';
    if (ref $n) {
        my $x = $n->copy;
        while ($x >= 128) {
            $out .= chr(0x80 | $x->copy->band(127)->numify);
            $x->brsft(7);
        }
        return $out . chr($x->numify);
    }
    while ($n >= 128) {
        $out .= chr(0x80 | ($n & 0x7f));
        $n >>= 7;
    }
    return $out . chr($n);
}

# The zigzag varint of any integer, native or Math::BigInt:
# 0, -1, 1, -2, 2 ... become 0, 1, 2, 3, 4 ...
sub zigzag ($n) {
    if (ref $n) {
        my $z = $n->is_neg ? $n->copy->babs->bmul(2)->bsub(1) : $n->copy->bmul(2);
        return varint($z);
    }
    if ($n < 0) {
        my $m = ~$n;    # |n| - 1, as an unsigned integer
        return $m <= (~0 >> 1)
            ? varint(2 * $m + 1)
            : varint(Math::BigInt->new("$m")->bmul(2)->badd(1));
    }
    return $n <= (~0 >> 1) ? varint(2 * $n) : varint(Math::BigInt->new("$n")->bmul(2));
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Registry - the pages, the tags and the varints of Steriol 1

=head1 SYNOPSIS

    use Steriol::Registry qw(:perl);

    say tag_name(PAGE_PERL, 0xa8);      # REFN+T
    say tag_name(PAGE_RUD1, 0x29);      # STR
    say page_name(0x04);                # rud1
    my $bytes = varint(300);            # "\xAC\x02"
    my $zz    = zigzag(-3);             # "\x05"

=head1 DESCRIPTION

A Steriol document names one plugin in its header by one byte, the page:
the plugin id (0 to 63) shifted left by 2, plus two low bits that belong
to the plugin. Every type byte in the document belongs to that plugin's
page. Plugin 0 is Perl (page bytes 0x00 to 0x03; its flags are not
defined yet, so only 0x00 is valid), plugin 1 is rud1 (0x04 to 0x07, the
bits its mode); the plugins 2 to 63 (0x08 to 0xFF) are for third parties.
Every type byte is a 7-bit type plus the track flag 0x80; the shared tags
have their Sereal values and meanings on both built-in pages. See
L<Steriol::Spec/"PAGES AND THE REGISTRY">.

This module is the one table of pages and tags. The backends, the dumper
and L<Steriol::Plugin> look them up here.

=head1 CONSTANTS

=over 4

=item C<:core>

C<MAGIC> (C<"=\xF3tl">), C<PROTOCOL_VERSION> (1), C<SEREAL_MAGIC_V1> (C<"=srl">),
C<SEREAL_MAGIC_V3> (C<"=\xF3rl">), C<SEREAL_PROTOCOL_MAX> (7), C<PAGE_PERL> (0x00),
C<PAGE_RUD1> (0x04), C<PAGE_BITS> (0x03), C<%PAGE>, and the functions
below.

=item C<:perl>

C<:core>, the shared tags and the Perl-only tags. Shared, on both pages:
C<POS_0>, C<NEG_16>, C<VARINT>, C<ZIGZAG>, C<FLOAT>, C<DOUBLE>, C<UNDEF>,
C<BINARY>, C<STR_UTF8>, C<REFN>, C<REFP>, C<HASH>, C<ARRAY>, C<ALIAS>,
C<COPY>, C<NO>, C<YES>, C<FLOAT_128>,
C<NEG_VARINT>, C<PACKET_START>, C<EXTEND>, C<PAD>, C<ARRAYREF_0>,
C<HASHREF_0>, C<SHORT_BINARY_0>, C<TRACK_FLAG>, and the extended ids
C<EXT_DECLARE>, C<EXT_VSTRING_BINARY>, C<EXT_VSTRING_UTF8>,
C<EXT_UNDEF_DEADLY>. Perl-only: C<LONG_DOUBLE>, C<OBJECT>, C<OBJECTV>,
C<WEAKEN>, C<REGEXP>, C<OBJECT_FREEZE>, C<OBJECTV_FREEZE>,
C<CANONICAL_UNDEF>, C<FALSE>, C<TRUE>; and C<@PERL_TAG_NAME>.

=item C<:rud1>

C<:core>, the shared tags and rud1's own: C<R_EXACT> (0x2C),
C<R_TYPED> (0x2D), C<R_STATE> (0x30), C<R_PACKED> (0x31), C<R_POS_INF>
(0x32), C<R_NEG_INF> (0x33), C<R_RATIONAL> (0x36), C<R_SPAN> (0x37); the
modes C<RUD1_MODE_PLAIN> (0) and C<RUD1_MODE_SPANS> (1); and
C<@RUD1_TAG_NAME>.

=item C<:all>

All of the above.

=back

=head1 FUNCTIONS

=head2 tag_name

    my $name = tag_name($page, $byte);

The name of a type byte on a page, with C<+T> appended when its track flag
is set.

=head2 page_name

The name of the plugin of a page byte: C<perl>, C<rud1>, the name of a
registered L<Steriol::Plugin>, or C<unassigned 0xNN>; followed by
C<(mode N)> (rud1) or C<(bits N)> when the two low bits are not 0.

=head2 page_id

The plugin id of a page byte: the byte shifted right by 2.

=head2 page_bits

The two low bits of a page byte, which belong to the plugin.

=head2 varint

The shortest varint of a non-negative integer, native or L<Math::BigInt>.

=head2 zigzag

The zigzag varint of any integer, native or L<Math::BigInt>.

=for Pod::Coverage check_threads

(C<check_threads> is internal: the encoders and decoders check their
C<threads> option with it.)

=head1 SEE ALSO

L<Steriol::Spec>, L<Steriol::Plugin>, L<Steriol>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
