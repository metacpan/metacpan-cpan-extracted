use strict;
use warnings;

# size-reference.pl
#
# What a picture's file says its size is, written out a second time, in plain
# Perl, from the words of the contract alone and never from the C. A test
# loads it with
#
#     my $judge = do './t/size-reference.pl' or die $@ || $!;
#
# and holds info to what it answers. It is meant to be read beside the
# contract: each block quotes the rule it follows, and it is slow and plain on
# purpose.
#
# What comes back is one code reference.
#
#     $judge->($bytes)
#         The whole file as one byte string. Returns a hash reference with
#             format       png, jpeg, gif, bmp, webp or unknown
#             read         1 when the size was read, 0 when it was not
#             width        the stored width, 0 when not read
#             height       the stored height, 0 when not read
#             orientation  1 to 8 from a JPEG's Exif block, otherwise 0
#             why          '' when read, otherwise the rule that stopped it
#
# Nothing here is a named sub. A do FILE is compiled into the namespace of
# whoever called it, so a named sub would land beside the test's own subs and
# could replace one of the same name without a word. Every function is a code
# reference held in a lexical.

my $MAX_SIDE = 16777216;              # IMGPIX_IMAGE_MAX_SIDE

# One byte as a number from 0 to 255. Every read below comes through here. A read outside
# the bytes would be a mistake in this file and never an answer, so it dies.
my $byte_at = sub {
    my ($bytes, $at) = @_;
    die "size-reference: read at $at, outside the " . length($bytes) . " bytes given\n"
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
# (IMGPIX_IMAGE_MAX_SIDE), or the size is not read."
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
    die "size-reference: image wants the file's bytes\n" if !defined($bytes) || ref($bytes);
    die "size-reference: image was given characters past 255, which are not bytes\n"
        if $bytes =~ /[^\x00-\xFF]/;

    my $format = $format_of->($bytes);
    return $size_not_read->('unknown', 'the first bytes are none of PNG, JPEG, GIF, BMP, WebP')
        if $format eq 'unknown';
    return $size_by_format{$format}->($bytes);
};

return $image;
