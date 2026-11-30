use strict;
use warnings;

# picture-reference.pl
#
# The Picture-Lock phase 07 contract (the image and the clicks), version 3, written out a
# second time, in plain Perl, from the contract alone and never from the C. A test loads
# it with
#
#     my $ref = do './t/picture-reference.pl' or die $@ || $!;
#
# and holds the C to what it answers. It is meant to be read beside the contract: each
# block quotes the rule it follows, and it is slow and plain on purpose.
#
# What comes back is a hash of code references.
#
#     $ref->{image}->($bytes)
#         The whole file as one byte string. Returns a hash reference with
#             format       png, jpeg, gif, bmp, webp or unknown
#             read         1 when the size was read, 0 when it was not
#             width        the stored width, 0 when not read
#             height       the stored height, 0 when not read
#             orientation  1 to 8 from a JPEG's Exif block, otherwise 0
#             why          '' when read, otherwise the rule that stopped it
#         The hash of the bytes is not computed here.
#
#     $ref->{enrol}->($clicks, $width, $height, $r)
#         $clicks is [[x, y], ...]. Returns ($offsets, $encoding), $offsets being
#         [[dx, dy], ...] and $encoding a byte string. A refusal returns (undef, $rule)
#         and $rule begins "E0:", "E1:", "E2:" or "E3:".
#
#     $ref->{locate}->($clicks, $width, $height, $r, $offsets)
#         Returns ($encoding). A refusal returns (undef, $rule) and $rule begins "L0:",
#         "L1:" or "L2:".
#
#     $ref->{default_radius}->($width, $height)
#         The default radius for an image of that size. It is always one of the eleven
#         rungs 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524.
#
#     $ref->{places}->($clicks, $r)
#         How many of the clicks can be found that are different places pair by pair,
#         looking no further than three: 0, 1, 2 or 3. E3 refuses exactly when it is
#         under 3. It is not the count it was before E3 was amended: see where it is
#         written, below.
#
#     and the other pieces those are built from: fdiv, mod, enrol_axis, locate_axis and
#     encoding. Each is described where it is written, below. fdiv and mod check what
#     they are given. enrol_axis, locate_axis and encoding are for numbers that
#     enrolment and locating have checked already, and check nothing more than fdiv and
#     the 32 bits of the encoding do.
#
# Four things about the way it is written.
#
# Nothing here is a named sub. A do FILE is compiled into the namespace of whoever called
# it, so a named sub would land beside the test's own subs and could replace one of the
# same name without a word. Every function is a code reference held in a lexical.
#
# It is written for perl 5.10.0 and for a perl whose integers are 32 bits. A perl holds
# every whole number up to 2**53 exactly, as an integer or as floating point. Enrolment,
# locating and the default radius add, take away, multiply and divide nothing until it
# has been found to be far inside that: a width or a height up to 2**24, an r up to
# 65535, a click on the image, a stored offset under s. The largest number they make is
# the longer side times itself, for the default radius, and that is at most 2**48. So a
# number is built from single bytes by multiplying and adding, a signed one is turned
# into bytes by adding 2**32 by hand when it is negative, there is no "use integer", and
# no bit operator ever sees a negative number or one past 2**32 - 1.
#
# A number of any size can be handed over all the same, and is then only compared. A
# width, a height or an r that is out of range is refused as E0 and as L0, however far
# out it is: "One that is below 0 or above 4294967295 is out of range like any other that
# is out of range". A stored offset that is not less than s is refused as L2, "however
# large it is". A click coordinate may be anything from -2**53 to 2**53 and is then only
# outside the image.
#
# What is taken for a whole number. A value handed over has two faces, its text and the
# number a perl takes it for. It is a whole number here in two cases and in no other.
#
#     Its text is digits, with a minus before them or not, and the number behind the
#     text is the number the digits spell. That is every whole number a perl holds as an
#     integer, every one it holds as floating point and prints in full, and digits typed
#     as text, however many of them. Zeros before the first digit are taken, and -0 is 0.
#
#     Or its text is, to the character, what this perl prints for a floating point
#     number, and that number has no fraction. A perl prints a floating point number from
#     1e15 up with an exponent: 1e15 as 1e+15 and 2**53 as 9.00719925474099e+15. Such a
#     number is taken at its exact value, 9007199254740992, and not at its printed one.
#
# So a whole number up to 2**53 either way is recognised however a perl holds it, and the
# answer does not change with the way it is held. Nothing else is a whole number: not
# 1.5, not a floating point number with a fraction that a perl happens to print without
# one (it prints 4.000000000000001 as 4), not an infinity, not text in any other spelling
# ("1e3", "+5", " 7", "1.0"), and not a reference of any kind. The text "1e+15" cannot be
# told from the floating point number it is printed from, and is taken for it.
#
# One thing cannot be mended here. A whole number past 2**53 that is held as floating
# point has become another number before it gets here: 2**53 + 1 arrives as 2**53, which
# is a click coordinate like any other. Hand such a number over as digits, as a line of
# the vectors file does, and it is seen for what it is.
#
# Where the contract does not say what happens, this file does not make an answer up. It
# dies with a message that begins "picture-reference:". That covers
#
#     a width, a height or an r that is not a whole number, even beside another that is
#     out of range: E0 and L0 are rules about three whole numbers
#     a click or a stored offset that is not a whole number, and clicks or stored offsets
#     that are not a list of pairs
#     a click coordinate outside -9007199254740992 to 9007199254740992
#     a negative stored offset, which "is not a stored offset at all and there is no rule
#     for it: a reference may die on it"
#     a count of stored pairs that is not the count of clicks: "There is no rule for
#     another number of pairs because there is no such call to make"
#     a default radius asked for an image whose width or height is outside 1 to 16777216
#     fdiv or mod asked of a number past 2**52 either way, which is further than this
#     file can work exactly and far further than the contract needs
#
# The contract does not say where those deaths come among its rules either. The order was
# chosen here, and check-tolerance.pl holds every step of it so that it cannot drift
# unseen:
#
#     1. The width, the height and r must be whole numbers, all three.
#     2. E0 or L0 answers. It reads those three numbers and nothing else, so it answers
#        whatever the clicks and the stored offsets are.
#     3. The clicks must be clicks. When locating, the stored offsets must be a list of
#        pairs of whole numbers.
#     4. E1 or L1 answers, from the count of the clicks.
#     5. When locating, there must be a stored pair for each click and no stored offset
#        may be negative. This is asked only now, since L2 is the first rule to read them.
#     6. E2 and then E3, or L2.

my $MAX_SIDE       = 16777216;              # PICLOCK_IMAGE_MAX_SIDE
my $MAX_RADIUS     = 65535;
my $MIN_CLICKS     = 4;
my $MAX_CLICKS     = 16;
my $MIN_PLACES     = 3;
my $OUTSIDE        = -2147483648;           # both corners of a click outside the image, when locating
my $MAX_COORDINATE = '9007199254740992';    # 2**53, kept as its digits: see $check_clicks
my $MAX_DIVIDED    = 4503599627370496;      # 2**52: see $divide

# "the default is now always one of eleven RUNGS,
#        0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524
#  which are the numbers (3^k - 1) / 2 for k from 0 to 10, so that the cell side 2r + 1 is
#  a power of 3."
my @RUNGS = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);

# ------------------------------------------------------------------------------------
# PART 1. THE IMAGE
# ------------------------------------------------------------------------------------

# One byte as a number from 0 to 255. Every read below comes through here. A read outside
# the bytes would be a mistake in this file and never an answer, so it dies.
my $byte_at = sub {
    my ($bytes, $at) = @_;
    die "picture-reference: read at $at, outside the " . length($bytes) . " bytes given\n"
        if $at < 0 || $at >= length($bytes);
    return ord(substr($bytes, $at, 1));
};

my $u16_le = sub {
    my ($bytes, $at) = @_;
    return $byte_at->($bytes, $at) + 256 * $byte_at->($bytes, $at + 1);
};

my $u16_be = sub {
    my ($bytes, $at) = @_;
    return 256 * $byte_at->($bytes, $at) + $byte_at->($bytes, $at + 1);
};

my $u24_le = sub {
    my ($bytes, $at) = @_;
    return $byte_at->($bytes, $at)
        + 256   * $byte_at->($bytes, $at + 1)
        + 65536 * $byte_at->($bytes, $at + 2);
};

my $u32_le = sub {
    my ($bytes, $at) = @_;
    return $byte_at->($bytes, $at)
        + 256      * $byte_at->($bytes, $at + 1)
        + 65536    * $byte_at->($bytes, $at + 2)
        + 16777216 * $byte_at->($bytes, $at + 3);
};

my $u32_be = sub {
    my ($bytes, $at) = @_;
    return 16777216 * $byte_at->($bytes, $at)
        + 65536     * $byte_at->($bytes, $at + 1)
        + 256       * $byte_at->($bytes, $at + 2)
        +             $byte_at->($bytes, $at + 3);
};

# A signed 32 bit number in two's complement. The unsigned numbers from 2**31 up stand for
# the negative ones, each of them 2**32 too high.
my $s32_le = sub {
    my ($bytes, $at) = @_;
    my $unsigned = $u32_le->($bytes, $at);
    return $unsigned >= 2147483648 ? $unsigned - 4294967296 : $unsigned;
};

# True when the bytes hold exactly this text at this place.
my $holds = sub {
    my ($bytes, $at, $text) = @_;
    return 0 if length($bytes) < $at + length($text);
    return substr($bytes, $at, length($text)) eq $text ? 1 : 0;
};

# The two answers. "size not read ... with width 0, height 0, orientation 0, and the
# format it looked like, or unknown".
my $size_not_read = sub {
    my ($format, $why) = @_;
    return {
        format => $format, read => 0, width => 0, height => 0, orientation => 0, why => $why,
    };
};

# "In every format width and height must each be from 1 to 16777216
# (PICLOCK_IMAGE_MAX_SIDE), or the size is not read."
my $size_read = sub {
    my ($format, $width, $height, $orientation) = @_;
    return $size_not_read->($format, "width $width is not from 1 to $MAX_SIDE")
        if $width < 1 || $width > $MAX_SIDE;
    return $size_not_read->($format, "height $height is not from 1 to $MAX_SIDE")
        if $height < 1 || $height > $MAX_SIDE;
    return {
        format => $format, read => 1, width => $width, height => $height,
        orientation => $orientation, why => '',
    };
};

# FORMAT, decided by the first bytes.
my $format_of = sub {
    my ($bytes) = @_;

    # "PNG    the first 8 bytes are 89 50 4E 47 0D 0A 1A 0A"
    return 'png' if $holds->($bytes, 0, "\x89\x50\x4E\x47\x0D\x0A\x1A\x0A");

    # "JPEG   the first 3 bytes are FF D8 FF"
    return 'jpeg' if $holds->($bytes, 0, "\xFF\xD8\xFF");

    # "GIF    the first 6 bytes are the ASCII text GIF87a or GIF89a"
    return 'gif' if $holds->($bytes, 0, 'GIF87a') || $holds->($bytes, 0, 'GIF89a');

    # "BMP    the first 2 bytes are the ASCII text BM"
    return 'bmp' if $holds->($bytes, 0, 'BM');

    # "WebP   bytes 0 to 3 are the ASCII text RIFF and bytes 8 to 11 are the ASCII text WEBP"
    return 'webp' if $holds->($bytes, 0, 'RIFF') && $holds->($bytes, 8, 'WEBP');

    # "anything else is unknown, and its size is not read."
    return 'unknown';
};

# "PNG   bytes 8 to 11 must be 00 00 00 0D and bytes 12 to 15 the ASCII text IHDR. Width is
#        the 32 bit big-endian number at 16, height the one at 20. Needs 24 bytes. No CRC is
#        checked."
my $png_size = sub {
    my ($bytes) = @_;
    return $size_not_read->('png', 'PNG: fewer than 24 bytes') if length($bytes) < 24;
    return $size_not_read->('png', 'PNG: bytes 8 to 11 are not 00 00 00 0D')
        unless $holds->($bytes, 8, "\x00\x00\x00\x0D");
    return $size_not_read->('png', 'PNG: bytes 12 to 15 are not IHDR')
        unless $holds->($bytes, 12, 'IHDR');
    return $size_read->('png', $u32_be->($bytes, 16), $u32_be->($bytes, 20), 0);
};

# "GIF   width is the 16 bit little-endian number at 6, height the one at 8 (the logical
#        screen). Needs 10 bytes."
my $gif_size = sub {
    my ($bytes) = @_;
    return $size_not_read->('gif', 'GIF: fewer than 10 bytes') if length($bytes) < 10;
    return $size_read->('gif', $u16_le->($bytes, 6), $u16_le->($bytes, 8), 0);
};

my $bmp_size = sub {
    my ($bytes) = @_;
    my $length = length($bytes);

    # "the 32 bit little-endian number at 14 is the size of the header that follows."
    return $size_not_read->('bmp', 'BMP: fewer than 18 bytes, so no header size')
        if $length < 18;
    my $header_size = $u32_le->($bytes, 14);

    # "If it is 12: width is the 16 bit little-endian UNSIGNED number at 18, height the one
    #  at 20. Needs 22 bytes."
    if ($header_size == 12) {
        return $size_not_read->('bmp', 'BMP: a header of 12 needs 22 bytes') if $length < 22;
        return $size_read->('bmp', $u16_le->($bytes, 18), $u16_le->($bytes, 20), 0);
    }

    # "If it is 40, 52, 56, 64, 108 or 124: width is the 32 bit little-endian SIGNED number
    #  at 18 and must be positive. Height is the 32 bit little-endian SIGNED number at 22.
    #  A negative height means the rows are stored top down, and the height is its absolute
    #  value (the most negative 32 bit number is refused). Needs 26 bytes."
    if (grep { $header_size == $_ } 40, 52, 56, 64, 108, 124) {
        return $size_not_read->('bmp', "BMP: a header of $header_size needs 26 bytes")
            if $length < 26;
        my $width  = $s32_le->($bytes, 18);
        my $height = $s32_le->($bytes, 22);
        return $size_not_read->('bmp', "BMP: width $width is not positive") if $width <= 0;
        return $size_not_read->('bmp', 'BMP: height is the most negative 32 bit number')
            if $height == -2147483648;
        $height = -$height if $height < 0;
        return $size_read->('bmp', $width, $height, 0);
    }

    # "Any other header size: size not read."
    return $size_not_read->('bmp', "BMP: a header of $header_size is not one that is read");
};

my $webp_size = sub {
    my ($bytes) = @_;
    my $length = length($bytes);

    # "the chunk that starts at byte 12 decides. Its four letter name is at 12 to 15 and its
    #  32 bit little-endian length at 16 to 19 (the length is not used)."
    return $size_not_read->('webp', 'WebP: fewer than 16 bytes, so no chunk name')
        if $length < 16;
    my $name = substr($bytes, 12, 4);

    # "Name "VP8 " (with a space): byte 20 must have its lowest bit 0 (a key frame). Bytes 23
    #  to 25 must be 9D 01 2A. Width is the low 14 bits of the 16 bit little-endian number at
    #  26, height the low 14 bits of the one at 28. Needs 30 bytes."
    if ($name eq 'VP8 ') {
        return $size_not_read->('webp', 'WebP VP8: fewer than 30 bytes') if $length < 30;
        return $size_not_read->('webp', 'WebP VP8: byte 20 has its lowest bit set')
            if ($byte_at->($bytes, 20) & 1) != 0;
        return $size_not_read->('webp', 'WebP VP8: bytes 23 to 25 are not 9D 01 2A')
            unless $holds->($bytes, 23, "\x9D\x01\x2A");
        my $width  = $u16_le->($bytes, 26) & 0x3FFF;
        my $height = $u16_le->($bytes, 28) & 0x3FFF;
        return $size_read->('webp', $width, $height, 0);
    }

    # "Name "VP8L": byte 20 must be 2F. Take the 32 bit little-endian number at 21. Width is
    #  its low 14 bits plus 1. Height is the next 14 bits plus 1. Its top 3 bits (the
    #  version) must be 0. Needs 25 bytes."
    # 14 bits and 14 bits and 3 bits leave one bit between the height and the version. It
    # is bit 28 and nothing reads it.
    if ($name eq 'VP8L') {
        return $size_not_read->('webp', 'WebP VP8L: fewer than 25 bytes') if $length < 25;
        return $size_not_read->('webp', 'WebP VP8L: byte 20 is not 2F')
            if $byte_at->($bytes, 20) != 0x2F;
        my $number  = $u32_le->($bytes, 21);
        my $width   = ($number & 0x3FFF) + 1;
        my $height  = (($number >> 14) & 0x3FFF) + 1;
        my $version = $number >> 29;
        return $size_not_read->('webp', "WebP VP8L: version $version is not 0")
            if $version != 0;
        return $size_read->('webp', $width, $height, 0);
    }

    # "Name "VP8X": width is the 24 bit little-endian number at 24 plus 1, height the 24 bit
    #  little-endian number at 27 plus 1. Needs 30 bytes."
    if ($name eq 'VP8X') {
        return $size_not_read->('webp', 'WebP VP8X: fewer than 30 bytes') if $length < 30;
        return $size_read->('webp', $u24_le->($bytes, 24) + 1, $u24_le->($bytes, 27) + 1, 0);
    }

    # "Any other name: size not read."
    return $size_not_read->('webp', 'WebP: the first chunk is not VP8, VP8L or VP8X');
};

# ORIENTATION. This is given the TIFF block, which is what the Exif segment holds after its
# 6 identifying bytes, and "every offset below counts from the start of that block". The
# end of the block is the end of the segment. "Anything in the block that does not fit
# this ... gives orientation 0."
my $orientation_of = sub {
    my ($block) = @_;
    my $length = length($block);

    # "bytes 0 and 1 are 49 49 (numbers in the block are little-endian) or 4D 4D
    #  (big-endian)"
    return 0 if $length < 2;
    my $little_endian;
    if    ($holds->($block, 0, "\x49\x49")) { $little_endian = 1 }
    elsif ($holds->($block, 0, "\x4D\x4D")) { $little_endian = 0 }
    else                                    { return 0 }

    my $u16 = $little_endian ? $u16_le : $u16_be;
    my $u32 = $little_endian ? $u32_le : $u32_be;

    # "the 16 bit number at 2 must be 42"
    return 0 if $length < 4;
    return 0 if $u16->($block, 2) != 42;

    # "the 32 bit number at 4 is the offset of the first directory and must be at least 8"
    return 0 if $length < 8;
    my $directory_at = $u32->($block, 4);
    return 0 if $directory_at < 8;

    # "at that offset is a 16 bit count"
    return 0 if $directory_at + 2 > $length;
    my $entries = $u16->($block, $directory_at);

    # "then that many entries of 12 bytes each: a 16 bit tag, a 16 bit type, a 32 bit count,
    #  and 4 bytes of value"
    # The entries are taken in order and the first one with the tag ends the search. So an
    # entry that runs past the end of the segment gives 0 only when the search reaches it.
    # The contract can be read the other way for a directory whose 0x0112 entry fits and
    # whose later entries do not: this file answers with the orientation.
    for my $index (0 .. $entries - 1) {
        my $entry_at = $directory_at + 2 + 12 * $index;
        return 0 if $entry_at + 12 > $length;

        next if $u16->($block, $entry_at) != 0x0112;

        # "the FIRST entry whose tag is 0x0112 decides: if its type is 3, its count is 1,
        #  and the 16 bit number in the first two of its value bytes is from 1 to 8, that
        #  number is the orientation. Otherwise the orientation is 0."
        my $type  = $u16->($block, $entry_at + 2);
        my $count = $u32->($block, $entry_at + 4);
        my $value = $u16->($block, $entry_at + 8);
        return $value if $type == 3 && $count == 1 && $value >= 1 && $value <= 8;
        return 0;
    }

    return 0;
};

# "Codes C0, C1, C2, C3, C5, C6, C7, C9, CA, CB, CD, CE and CF are frame headers."
my %is_frame_header = map { $_ => 1 }
    0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF;

# "JPEG  a walk over marker segments, starting at byte 2."
my $jpeg_size = sub {
    my ($bytes) = @_;
    my $length      = length($bytes);
    my $at          = 2;
    my $orientation = 0;
    my $exif_seen   = 0;
    my $ran_out     = 'JPEG: the bytes ran out before a frame header';

    while (1) {
        # "1. The next byte must be FF, or the size is not read. Any further FF bytes after
        #     it are fill and are skipped. The first byte that is not FF is the marker code."
        return $size_not_read->('jpeg', $ran_out) if $at >= $length;
        return $size_not_read->('jpeg', 'JPEG step 1: the next byte is not FF')
            if $byte_at->($bytes, $at) != 0xFF;
        $at++;
        while ($at < $length && $byte_at->($bytes, $at) == 0xFF) {
            $at++;
        }
        return $size_not_read->('jpeg', $ran_out) if $at >= $length;
        my $code = $byte_at->($bytes, $at);
        $at++;

        # "2. Code 00, D8, D9 or DA: size not read"
        return $size_not_read->('jpeg', 'JPEG step 2: code 00, D8, D9 or DA before a frame header')
            if $code == 0x00 || $code == 0xD8 || $code == 0xD9 || $code == 0xDA;

        # "3. Codes 01 and D0 to D7 have no length and nothing after them: go to 1."
        next if $code == 0x01 || ($code >= 0xD0 && $code <= 0xD7);

        # "4. Every other code is followed by a 16 bit big-endian length that counts itself.
        #     A length under 2 means size not read. The payload is the length minus 2 bytes."
        return $size_not_read->('jpeg', $ran_out) if $at + 2 > $length;
        my $segment_length = $u16_be->($bytes, $at);
        return $size_not_read->('jpeg', "JPEG step 4: a length of $segment_length is under 2")
            if $segment_length < 2;
        my $payload_at     = $at + 2;
        my $payload_length = $segment_length - 2;

        # "5. ... frame headers. The payload must be at least 5 bytes: one byte of precision,
        #     then height as a 16 bit big-endian number, then width as a 16 bit big-endian
        #     number. A height or width of 0 is size not read. Otherwise the size is found
        #     and the walk stops: nothing after this is looked at."
        # Only those 5 bytes have to be there. The rest of the payload is "after this".
        if ($is_frame_header{$code}) {
            return $size_not_read->('jpeg', 'JPEG step 5: a frame header payload under 5 bytes')
                if $payload_length < 5;
            return $size_not_read->('jpeg', $ran_out) if $payload_at + 5 > $length;
            my $height = $u16_be->($bytes, $payload_at + 1);
            my $width  = $u16_be->($bytes, $payload_at + 3);
            return $size_not_read->('jpeg', 'JPEG step 5: a height or width of 0')
                if $height == 0 || $width == 0;
            return $size_read->('jpeg', $width, $height, $orientation);
        }

        # "6. Code E1 whose payload begins with the 6 bytes 45 78 69 66 00 00 ... may give an
        #     orientation ... Only the first such segment is looked at."
        # A payload cut short by the end of the file is not looked into: step 1 will find
        # no next byte, the size will not be read, and then the orientation is 0 anyway.
        if ($code == 0xE1 && !$exif_seen && $payload_length >= 6
            && $holds->($bytes, $payload_at, "\x45\x78\x69\x66\x00\x00"))
        {
            $exif_seen = 1;
            if ($payload_at + $payload_length <= $length) {
                $orientation = $orientation_of->(
                    substr($bytes, $payload_at + 6, $payload_length - 6));
            }
        }

        # "7. Any other segment is skipped by its length. Go to 1."
        $at = $payload_at + $payload_length;
    }
};

my %size_by_format = (
    png  => $png_size,
    jpeg => $jpeg_size,
    gif  => $gif_size,
    bmp  => $bmp_size,
    webp => $webp_size,
);

my $image = sub {
    my ($bytes) = @_;
    die "picture-reference: image wants the file's bytes\n" if !defined($bytes) || ref($bytes);
    die "picture-reference: image was given characters past 255, which are not bytes\n"
        if $bytes =~ /[^\x00-\xFF]/;

    my $format = $format_of->($bytes);
    return $size_not_read->('unknown', 'the first bytes are none of PNG, JPEG, GIF, BMP, WebP')
        if $format eq 'unknown';
    return $size_by_format{$format}->($bytes);
};

# ------------------------------------------------------------------------------------
# PART 2. THE CLICKS
# ------------------------------------------------------------------------------------

# The contract has no rule for a thing that is not a whole number.
my $not_whole = sub {
    my ($what) = @_;
    die "picture-reference: $what is not a whole number\n";
};

# What is taken for a whole number: see the head of this file. Returns the number as its
# digits, with a minus before them when it is below 0, no zero before the first digit and
# no -0. Dies for anything that is not a whole number.
#
# What this returns is digits, and a perl counts with digits as with any number. So what
# is worked out from a whole number does not depend on the way a perl held it.
my $whole_number = sub {
    my ($what, $value) = @_;
    $not_whole->($what) if !defined($value) || ref($value);

    my $text = "$value";
    if ($text =~ /\A-?[0-9]+\z/) {
        # Digits, however many, with a minus before them or not. The number behind the
        # text must be the number the digits spell: a perl prints the floating point
        # number 4.000000000000001 as 4.
        $not_whole->($what) if $value != $text;

        # Most often the digits are as they should be already.
        return $text if $text =~ /\A-?[1-9]/ || $text eq '0';

        # If not, there are zeros before the first digit, or it is -0.
        my ($minus, $rest) = $text =~ /\A(-?)0*([0-9]+)\z/;
        return $rest eq '0' ? '0' : "$minus$rest";
    }

    # Not digits. The value is taken as a floating point number and nothing else, and its
    # text must be what this perl prints for that number, to the character. Text that is
    # no number at all comes out as 0, which a perl prints as 0.
    my $float = do { no warnings 'numeric'; unpack('F', pack('F', $value)) };
    $not_whole->($what) if $text ne "$float";

    # No infinity and nothing that is not a number: only for those is x - x not 0.
    $not_whole->($what) if $float - $float != 0;

    # No fraction.
    $not_whole->($what) if $float != int($float);

    # Its digits, every one of them, and not the fifteen that a perl prints.
    my $digits = sprintf('%.0f', $float);
    die "picture-reference: $what cannot be written out as digits\n"
        if $digits !~ /\A-?[1-9][0-9]*\z/ && $digits ne '0';
    return $digits;
};

# True when a whole number, given as its digits, is further from 0 than a limit that is
# given as digits too. The test is made on the digits and not on the numbers, so that it
# is exact for a number of any size on any perl.
my $further_from_zero_than = sub {
    my ($digits, $limit) = @_;
    $digits =~ s/\A-//;
    return 1 if length($digits) > length($limit);
    return 0 if length($digits) < length($limit);
    return $digits gt $limit ? 1 : 0;
};

# "E0  width or height is not from 1 to 16777216, or r is not from 0 to 65535"
# and L0, which is the same words. "A WIDTH, A HEIGHT AND AN r are whole numbers. One that
# is below 0 or above 4294967295 is out of range like any other that is out of range, and
# is answered E0 or L0."
#
# Returns what is wrong, or '' when nothing is. The three are whole numbers by the time
# they get here, of any size, and are only compared. When more than one is out of range
# the width is named before the height and the height before r: only the E0 or the L0
# that the caller puts before these words is from the contract.
my $argument_fault = sub {
    my ($width, $height, $r) = @_;
    return "width $width is not from 1 to $MAX_SIDE"   if $width < 1  || $width > $MAX_SIDE;
    return "height $height is not from 1 to $MAX_SIDE" if $height < 1 || $height > $MAX_SIDE;
    return "radius $r is not from 0 to $MAX_RADIUS"    if $r < 0      || $r > $MAX_RADIUS;
    return '';
};

# A list of pairs of whole numbers: the clicks, or the stored offsets. Returns the same
# list with each number as its digits.
my $check_pairs = sub {
    my ($what, $pairs) = @_;
    die "picture-reference: $what must be an array of pairs\n" if ref($pairs) ne 'ARRAY';
    my @checked;
    for my $pair (@$pairs) {
        die "picture-reference: each of $what must be a pair\n"
            if ref($pair) ne 'ARRAY' || @$pair != 2;
        push @checked, [
            $whole_number->("one of $what", $pair->[0]),
            $whole_number->("one of $what", $pair->[1]),
        ];
    }
    return \@checked;
};

# "A CLICK COORDINATE is any whole number from -9007199254740992 to 9007199254740992."
# The contract has no rule for a whole number outside that, so this dies for one. The
# test is made on the digits. 9007199254740992 is 2**53, and past it a perl whose numbers
# are floating point can no longer tell one whole number from the next.
my $check_clicks = sub {
    my ($clicks) = @_;
    my $checked = $check_pairs->('the clicks', $clicks);
    for my $click (@$checked) {
        for my $coordinate (@$click) {
            # Fewer than sixteen characters cannot spell a number that far from 0.
            next if length($coordinate) < length($MAX_COORDINATE);
            die "picture-reference: the click coordinate $coordinate is not from "
                . "-$MAX_COORDINATE to $MAX_COORDINATE\n"
                if $further_from_zero_than->($coordinate, $MAX_COORDINATE);
        }
    }
    return $checked;
};

# "for b > 0, fdiv(a, b) is the floor of a/b"
# The floor of a/b is the one whole number q with  q * b <= a < (q + 1) * b.  The first
# line that works it out is only a guess at it. The two loops are what make it right,
# whichever way the guess was rounded: the first ends with q * b <= a, the second with
# a < (q + 1) * b, and neither undoes the other.
#
# The contract has fdiv "for b > 0" only, so this dies for a divisor of 0 or less. It
# dies as well for a number past 2**52 either way. The loops multiply and add one, and
# with both numbers inside 2**52 nothing they make is past 2**53, which is as far as a
# perl whose numbers are floating point counts exactly. The contract asks fdiv only of
# x - d and x - r for a click on the image, and those are inside 2**25.
#
# Returns the floor, and after it the two numbers as their digits, for mod.
my $divide = sub {
    my ($number, $divisor) = @_;
    $number  = $whole_number->('the number to divide', $number);
    $divisor = $whole_number->('the divisor',          $divisor);
    die "picture-reference: fdiv wants a divisor above 0\n" if $divisor <= 0;
    die "picture-reference: fdiv is not worked out here for a number past 2**52 either way\n"
        if $number > $MAX_DIVIDED || $number < -$MAX_DIVIDED || $divisor > $MAX_DIVIDED;

    my $quotient = int($number / $divisor);
    $quotient-- while $quotient * $divisor > $number;
    $quotient++ while ($quotient + 1) * $divisor <= $number;
    return ($quotient, $number, $divisor);
};

my $fdiv = sub {
    my ($quotient) = $divide->(@_);
    return $quotient;
};

# "mod(a, b) = a - b * fdiv(a, b), so 0 <= mod(a, b) < b even when a is negative."
my $mod = sub {
    my ($quotient, $number, $divisor) = $divide->(@_);
    return $number - $divisor * $quotient;
};

# Enrolment on one axis, "shown for x":
#     "offset  d = mod(x - r, s)                 always from 0 to s - 1"
#     "corner  c = x - r                         which is also fdiv(x - d, s) * s + d"
# Returns ($offset, $corner). The second form of the corner is worked out too, and the two
# must agree.
my $enrol_axis = sub {
    my ($x, $r) = @_;
    my $side   = 2 * $r + 1;
    my $offset = $mod->($x - $r, $side);
    my $corner = $x - $r;

    die "picture-reference: offset $offset is not from 0 to $side - 1\n"
        if $offset < 0 || $offset > $side - 1;
    die "picture-reference: the two forms of the corner differ for x $x and r $r\n"
        if $fdiv->($x - $offset, $side) * $side + $offset != $corner;

    return ($offset, $corner);
};

# Locating on one axis:
#     "corner  c = fdiv(x - d, s) * s + d        with the stored d for that click and axis"
my $locate_axis = sub {
    my ($x, $offset, $r) = @_;
    my $side = 2 * $r + 1;
    return $fdiv->($x - $offset, $side) * $side + $offset;
};

# "Two clicks are THE SAME PLACE when they are within r of each other on BOTH axes (the
#  difference in x is at most r in either direction, and likewise in y). Otherwise they are
#  different places."
my $same_place = sub {
    my ($one, $other, $r) = @_;
    my $apart_in_x = abs($one->[0] - $other->[0]);
    my $apart_in_y = abs($one->[1] - $other->[1]);
    return ($apart_in_x <= $r && $apart_in_y <= $r) ? 1 : 0;
};

# "The clicks pass E3 when some three of them are, pair by pair, different places: there
#  are clicks a, b and c with a and b different places, a and c different places, and b
#  and c different places. The order of the clicks has no part in it: any rearrangement of
#  the same clicks passes or fails E3 alike."
#
# places answers with how many of the clicks can be found that are different places pair
# by pair. It looks no further than three, because the contract does not:
#
#     3   some three clicks are different places pair by pair, so the clicks pass E3
#     2   some two clicks are different places, and no three are pair by pair
#     1   every click is the same place as every other
#     0   there are no clicks
#
# Every three of the clicks are tried, and each three once: b is always a click that comes
# after a, and c one that comes after b, so a, b and c are three clicks and never one
# click twice. Put the clicks in another order and the same threes are tried, with the
# same three pairs tested in each. Only the letters land on other clicks.
#
# This used to return the length of a list built by going through the clicks in order.
# That count changed with the order and the contract no longer has it. What is kept is
# that E3 refuses exactly when places is under 3.
#
# The clicks are taken to be on the image, as they are by the time enrolment gets to E3,
# so every difference here is under 2**24.
my $places = sub {
    my ($clicks, $r) = @_;
    my $last  = scalar(@$clicks) - 1;
    my $found = $last >= 0 ? 1 : 0;

    for my $first (0 .. $last) {
        for my $second ($first + 1 .. $last) {
            next if $same_place->($clicks->[$first], $clicks->[$second], $r);
            $found = 2;
            for my $third ($second + 1 .. $last) {
                next if $same_place->($clicks->[$first],  $clicks->[$third], $r);
                next if $same_place->($clicks->[$second], $clicks->[$third], $r);
                return 3;
            }
        }
    }
    return $found;
};

# Four bytes, little-endian, for a number from 0 to 2**32 - 1.
my $u32_bytes = sub {
    my ($number) = @_;
    die "picture-reference: $number does not fit 32 bits unsigned\n"
        if $number < 0 || $number > 4294967295;
    return pack('V', $number);
};

# "a signed 32 bit number in two's complement": a negative number is written as the
# unsigned number 2**32 above it.
my $s32_bytes = sub {
    my ($number) = @_;
    die "picture-reference: $number does not fit 32 bits signed\n"
        if $number < -2147483648 || $number > 2147483647;
    return $u32_bytes->($number < 0 ? $number + 4294967296 : $number);
};

# "THE ENCODING is 20 + 8n bytes, every number little-endian:
#        4 bytes   the number 1 (the version of this encoding)
#        4 bytes   r
#        4 bytes   width
#        4 bytes   height
#        4 bytes   n
#        then for each click in order: 4 bytes corner of x, 4 bytes corner of y, each a
#        signed 32 bit number in two's complement."
# $corners is [[corner of x, corner of y], ...], one pair for each click.
my $encoding = sub {
    my ($r, $width, $height, $corners) = @_;
    my $n = scalar(@$corners);

    my $bytes = $u32_bytes->(1)
        . $u32_bytes->($r)
        . $u32_bytes->($width)
        . $u32_bytes->($height)
        . $u32_bytes->($n);
    for my $corner (@$corners) {
        $bytes .= $s32_bytes->($corner->[0]) . $s32_bytes->($corner->[1]);
    }

    die "picture-reference: the encoding is not 20 + 8 * $n bytes\n"
        if length($bytes) != 20 + 8 * $n;
    return $bytes;
};

# "ENROLMENT turns n clicks into n offsets, which are stored in the clear, and an encoding,
#  which is secret."
my $enrol = sub {
    my ($clicks, $width, $height, $r) = @_;

    # "A WIDTH, A HEIGHT AND AN r are whole numbers." All three are asked before any rule,
    # so that one that is no whole number dies whatever the other two are.
    $width  = $whole_number->('the width',  $width);
    $height = $whole_number->('the height', $height);
    $r      = $whole_number->('the radius', $r);

    # "It refuses, in this order:"
    # "E0  width or height is not from 1 to 16777216, or r is not from 0 to 65535"
    # This comes first, before the clicks are counted or looked at.
    my $fault = $argument_fault->($width, $height, $r);
    return (undef, "E0: $fault") if $fault ne '';

    $clicks = $check_clicks->($clicks);
    my $n = scalar(@$clicks);

    # "E1  n is not from 4 to 16"
    return (undef, "E1: $n clicks is not from $MIN_CLICKS to $MAX_CLICKS")
        if $n < $MIN_CLICKS || $n > $MAX_CLICKS;

    # "E2  some click has x < 0, x >= width, y < 0 or y >= height"
    # "Nothing is worked out from a click that is outside the image: it is refused (E2,
    #  when E0 and E1 have not refused first) ... whatever its size." A click is only
    # compared here, never added to or taken from.
    for my $click (@$clicks) {
        my ($x, $y) = @$click;
        return (undef, "E2: the click at $x,$y is outside the $width by $height image")
            if $x < 0 || $x >= $width || $y < 0 || $y >= $height;
    }

    # "E3  no three of the clicks are three different places"
    my $count = $places->($clicks, $r);
    return (undef, "E3: no three of the $n clicks are three different places (places is $count)")
        if $count < $MIN_PLACES;

    # "Then for each click, on each axis separately"
    my (@offsets, @corners);
    for my $click (@$clicks) {
        my ($offset_x, $corner_x) = $enrol_axis->($click->[0], $r);
        my ($offset_y, $corner_y) = $enrol_axis->($click->[1], $r);
        push @offsets, [$offset_x, $offset_y];
        push @corners, [$corner_x, $corner_y];
    }

    return (\@offsets, $encoding->($r, $width, $height, \@corners));
};

# "LOCATING is what happens later, with the stored offsets and n clicks given again."
my $locate = sub {
    my ($clicks, $width, $height, $r, $offsets) = @_;

    # "A WIDTH, A HEIGHT AND AN r are whole numbers." All three are asked before any rule,
    # so that one that is no whole number dies whatever the other two are.
    $width  = $whole_number->('the width',  $width);
    $height = $whole_number->('the height', $height);
    $r      = $whole_number->('the radius', $r);

    # "It refuses, in this order:"
    # "L0  width or height is not from 1 to 16777216, or r is not from 0 to 65535"
    # This comes first, before the clicks are counted or the stored offsets looked at.
    my $fault = $argument_fault->($width, $height, $r);
    return (undef, "L0: $fault") if $fault ne '';

    $clicks  = $check_clicks->($clicks);
    $offsets = $check_pairs->('the stored offsets', $offsets);
    my $n    = scalar(@$clicks);
    my $side = 2 * $r + 1;

    # "L1  n is not from 4 to 16"
    return (undef, "L1: $n clicks is not from $MIN_CLICKS to $MAX_CLICKS")
        if $n < $MIN_CLICKS || $n > $MAX_CLICKS;

    # "Locating is handed exactly n offset pairs. There is no rule for another number of
    #  pairs because there is no such call to make."
    die "picture-reference: $n clicks but " . scalar(@$offsets) . " stored offsets\n"
        if scalar(@$offsets) != $n;

    # "A STORED OFFSET is a whole number from 0 up ... A negative one is not a stored
    #  offset at all and there is no rule for it: a reference may die on it".
    for my $offset (@$offsets) {
        die "picture-reference: a stored offset is negative\n"
            if $offset->[0] < 0 || $offset->[1] < 0;
    }

    # "L2  some stored offset is not less than s (on either axis)"
    # "L2 is tested for every one of the n pairs, whether its click is on the image or not,
    #  before any corner is worked out."
    # "One that is not less than s is refused by L2, however large it is." It is only
    # compared with s, so its size does not matter.
    # So this loop is over the pairs alone and is done with before the next one starts.
    for my $offset (@$offsets) {
        for my $axis (0, 1) {
            return (undef, "L2: the stored offset $offset->[$axis] is not less than s = $side")
                if $offset->[$axis] >= $side;
        }
    }

    my @corners;
    for my $index (0 .. $n - 1) {
        my ($x, $y) = @{ $clicks->[$index] };

        # "A click outside the image is NOT refused. Both its corners are written as
        #  -2147483648, a value no enrolment gives, so it can never match."
        # "Nothing is worked out from a click that is outside the image ... whatever its
        #  size." It is only compared.
        if ($x < 0 || $x >= $width || $y < 0 || $y >= $height) {
            push @corners, [$OUTSIDE, $OUTSIDE];
            next;
        }

        # "For every other click, on each axis"
        push @corners, [
            $locate_axis->($x, $offsets->[$index][0], $r),
            $locate_axis->($y, $offsets->[$index][1], $r),
        ];
    }

    return ($encoding->($r, $width, $height, \@corners));
};

# "DEFAULT RADIUS (provisional in its aim, a hundredth of the longer side, until hands have
#  been measured) ... the default is now always one of eleven RUNGS". The rungs are at the
# head of this file.
#
# "With L the longer of width and height, both from 1 to 16777216". The contract gives no
# default radius for an image whose width or height is outside that, so this dies for
# one. Enrolment and locating refuse such an image, as E0 and L0, and this is neither of
# them.
#
# L is at most 2**24, so L * L is at most 2**48. 10000 times the two highest rungs is
# under 2**42. Both are whole numbers that any perl holds exactly.
my $default_radius = sub {
    my ($width, $height) = @_;
    $width  = $whole_number->('the width',  $width);
    $height = $whole_number->('the height', $height);
    die "picture-reference: width $width is not from 1 to $MAX_SIDE\n"
        if $width < 1 || $width > $MAX_SIDE;
    die "picture-reference: height $height is not from 1 to $MAX_SIDE\n"
        if $height < 1 || $height > $MAX_SIDE;

    my $longer = $width > $height ? $width : $height;

    # "1. Start on the rung 4."
    my ($on) = grep { $RUNGS[$_] == 4 } 0 .. $#RUNGS;

    # "2. While there is a higher rung, and L * L >= 10000 * (the rung you are on) * (the
    #     next rung up), go up one rung."
    $on++ while $on < $#RUNGS && $longer * $longer >= 10000 * $RUNGS[$on] * $RUNGS[$on + 1];

    # "3. Then, while there is a lower rung, and (2r + 1) * 16 > L for the rung r you are
    #     on, go down one rung."
    $on-- while $on > 0 && (2 * $RUNGS[$on] + 1) * 16 > $longer;

    # "The default radius is the rung you end on."
    return $RUNGS[$on];
};

return {
    image          => $image,
    enrol          => $enrol,
    locate         => $locate,
    default_radius => $default_radius,
    fdiv           => $fdiv,
    mod            => $mod,
    enrol_axis     => $enrol_axis,
    locate_axis    => $locate_axis,
    places         => $places,
    encoding       => $encoding,
};
