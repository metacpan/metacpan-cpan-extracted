#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(decode);

# Files nobody makes. A reader of pictures has a rule for each thing a file
# may not say, and most of those rules are never met by a file that a
# program wrote, since programs write what the formats allow. So the files
# are made here, by hand: each says one thing it may not, or one thing that
# is allowed and rare, and beside each is the same file saying what it may,
# which is drawn. A refusal with no such file beside it shows only that
# something was wrong with the bytes.
#
# None of these is a picture from anywhere. Each is built from a picture of
# t/data/pictures, or from nothing, by the rule that its name gives.

eval { alarm 300 };

my %words   = Image::Pixels::_errors();
my $refuses = $words{IMGPIX_E_IMAGE};
my $kept    = 't/data/pictures';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What decode makes of bytes: 'refused', the words it died with, or the
# sides and the pixels.
sub made {
    my ($bytes) = @_;
    my $picture = eval { decode($bytes) };
    return "died: $@" if $@;
    return 'refused' unless $picture;
    return "$picture->{format} $picture->{width} by $picture->{height} " . unpack 'H*', $picture->{rgba};
}

# ---- PNG ---------------------------------------------------------------------------

sub png_chunk {
    my ($name, $data) = @_;
    return pack('N', length $data) . $name . $data . pack 'N', Image::Pixels::_crc32($name . $data, 0);
}

sub packed {
    my ($said, $stream) = Image::Pixels::_deflate($_[0]);
    die "the rows could not be packed: $said" unless defined $stream;
    return $stream;
}

# A PNG of one chunk of rows, as they are given: each row a byte that names
# its filter and then its bytes.
sub png {
    my ($wide, $high, $depth, $kind, $rows, @between) = @_;
    return "\x89PNG\r\n\x1a\n" . png_chunk('IHDR', pack 'N N C C C C C', $wide, $high, $depth, $kind, 0, 0, 0)
        . join('', @between) . png_chunk('IDAT', packed($rows)) . png_chunk('IEND', '');
}

{
    # Two rows of three grey pixels. The first row has no filter. The second
    # has each of the five there are in turn, and then the sixth, which no
    # PNG has.
    my @drawn;
    for my $filter (0 .. 4) {
        my $got = made(png(3, 2, 8, 0, "\0\x10\x20\x30" . chr($filter) . "\x01\x02\x03"));
        push @drawn, $filter unless $got =~ /\Apng 3 by 2 101010ff202020ff303030ff/;
    }
    is_deeply(\@drawn, [], 'a PNG whose second row has each of the five filters there are is drawn');
    is(made(png(3, 2, 8, 0, "\0\x10\x20\x30\x05\x01\x02\x03")), 'refused', 'and one whose second row names a sixth filter is refused');
    is(made(png(3, 2, 8, 0, "\xFF\x10\x20\x30\0\x01\x02\x03")), 'refused', 'as is one whose first row names filter 255');

    # A palette holds 256 colours and no more: 768 bytes, and then 771.
    my $colours = join '', map { pack 'C3', $_, 255 - $_, 7 } 0 .. 255;
    is(made(png(2, 1, 8, 3, "\0\x05\xFA", png_chunk('PLTE', $colours))), 'png 2 by 1 05fa07fffa0507ff', 'a PNG with a palette of 256 colours is drawn in them');
    is(made(png(2, 1, 8, 3, "\0\x05\xFA", png_chunk('PLTE', $colours . "\1\2\3"))), 'refused', 'and one whose palette has 257 is refused');
    is(made(png(2, 1, 8, 3, "\0\x05\xFA", png_chunk('PLTE', substr $colours, 0, 767))), 'refused', 'as is one whose palette is not a whole number of colours');
}

# ---- JPEG --------------------------------------------------------------------------

# Where each part of a JPEG begins, up to its first scan: the byte that names
# the part, where its two bytes of length are, and how long it says it is.
sub parts_of {
    my ($jpeg) = @_;
    my (@parts, $at);
    for ($at = 2; $at + 4 <= length $jpeg;) {
        my ($mark, $name, $len) = unpack 'C C n', substr $jpeg, $at, 4;
        die 'not a part of a JPEG where one was looked for' unless $mark == 0xFF;
        push @parts, { name => $name, at => $at, len => $len };
        last if $name == 0xDA;
        $at += 2 + $len;
    }
    return @parts;
}

sub part_named {
    my ($jpeg, $name) = @_;
    my ($part) = grep { $_->{name} == $name } parts_of($jpeg);
    die sprintf 'no part %02X in the JPEG', $name unless $part;
    return $part;
}

{
    my $plain = slurp("$kept/jpeg-baseline-444.jpg");
    my $drawn = made($plain);
    like($drawn, qr/\Ajpeg 23 by 17 /, 'the JPEG these are made from is drawn');
    my $frame = part_named($plain, 0xC0);
    my $scan  = part_named($plain, 0xDA);

    # Every part of the picture kept at twice the size both ways is twelve
    # blocks in a unit, and a scan of more than one part holds ten.
    my $twelve = $plain;
    substr($twelve, $frame->{at} + 4 + 6 + 3 * $_ + 1, 1) = "\x22" for 0 .. 2;
    is(made($twelve), 'refused', 'a JPEG whose three parts are each four blocks of a unit, twelve where a scan holds ten, is refused');

    # How often the coding starts again is said in a part of four bytes.
    my $restart = sub { my ($part) = @_; my $with = $plain; substr($with, $scan->{at}, 0) = $part; return made($with) };
    is($restart->("\xFF\xDD\x00\x04\x00\x00"), $drawn, 'a part that says the coding never starts again, in the four bytes such a part has, changes nothing');
    is($restart->("\xFF\xDD\x00\x05\x00\x00\x00"), 'refused', 'and the same part five bytes long is refused');
    is($restart->("\xFF\xDD\x00\x03\x00"), 'refused', 'as it is three bytes long');

    # A table of divisors has a number from 0 to 3.
    my $table  = part_named($plain, 0xDB);
    my $fourth = $plain;
    substr($fourth, $table->{at} + 4, 1) = "\x04";
    is(made($fourth), 'refused', 'a JPEG with a table of divisors numbered 4 is refused');
    my $wider = $plain;
    substr($wider, $table->{at} + 4, 1) = "\x20";
    is(made($wider), 'refused', 'and so is one whose divisors are said to be wider than two bytes');

    # A part with the number Adobe uses, too short to be Adobe's, says
    # nothing of the colours.
    my $short = $plain;
    substr($short, $scan->{at}, 0) = "\xFF\xEE\x00\x04\x00\x00";
    is(made($short), $drawn, 'a part with the number of Adobe\'s, four bytes long, is not Adobe\'s, and the picture is drawn as before');

    # Parts named R, G and B are red, green and blue as they are. Named R,
    # G and anything else they are light and two of colour, as parts
    # numbered 1, 2 and 3 are.
    my $named = sub {
        my (@names) = @_;
        my $with = $plain;
        for my $n (0 .. 2) {
            substr($with, $frame->{at} + 4 + 6 + 3 * $n, 1) = $names[$n];
            substr($with, $scan->{at} + 4 + 1 + 2 * $n, 1)  = $names[$n];
        }
        return made($with);
    };
    is($named->('R', 'G', 'X'), $drawn, 'a JPEG whose parts are named R, G and X is drawn as one of light and colour');
    is($named->('R', 'X', 'B'), $drawn, 'and so is one whose parts are named R, X and B');
    my $as_they_are = $named->('R', 'G', 'B');
    like($as_they_are, qr/\Ajpeg 23 by 17 /, 'one whose parts are named R, G and B is drawn');
    isnt($as_they_are, $drawn, 'and in other colours, since its parts are taken for red, green and blue as they are');
}

{
    # In a JPEG that comes in passes, a pass over the finer numbers is of
    # one part of the picture alone.
    my $passes = slurp("$kept/jpeg-progressive-444.jpg");
    like(made($passes), qr/\Ajpeg 23 by 17 /, 'the JPEG in passes that the next is made from is drawn');
    my ($fine, $from);
    for (my $at = index $passes, "\xFF\xDA"; $at >= 0; $at = index $passes, "\xFF\xDA", $at + 2) {
        my ($len, $count) = unpack 'n C', substr $passes, $at + 2, 3;
        next unless $count == 1 && $len == 8 && ord(substr $passes, $at + 7, 1) > 0;
        ($fine, $from) = ($at, ord substr $passes, $at + 5, 1);
        last;
    }
    ok(defined $fine, 'it has a pass over the finer numbers of one part');
    my ($other) = grep { $_ != $from } map { ord substr $passes, part_named($passes, 0xC2)->{at} + 4 + 6 + 3 * $_, 1 } 0 .. 2;
    my $two = $passes;
    substr($two, $fine + 2, 3) = pack 'n C', 10, 2;
    substr($two, $fine + 7, 0) = chr($other) . "\x11";
    is(made($two), 'refused', 'and the same file with that pass said to be of two parts is refused');

    # The first pass is over the first number of every block and no other.
    my $first = index $passes, "\xFF\xDA";
    my $parts = ord substr $passes, $first + 4, 1;
    is(join(' ', unpack 'C2', substr $passes, $first + 5 + 2 * $parts, 2), '0 0', 'its first pass is over the first number of each block alone');
    my $further = $passes;
    substr($further, $first + 6 + 2 * $parts, 1) = "\x05";
    is(made($further), 'refused', 'and the same file with that pass said to go on to the sixth number is refused');
}

# ---- BMP ---------------------------------------------------------------------------

# A BMP: the fourteen bytes every one begins with, its second header, and
# what follows. The pixels are said to begin where begin says, or straight
# after the header where it says nothing.
sub bmp {
    my ($header, $rest, $begin) = @_;
    return 'BM' . pack('V v v V', 14 + length($header) + length($rest), 0, 0, $begin // 14 + length $header) . $header . $rest;
}

{
    # The oldest header, of twelve bytes, has no pixel of 16 or of 32 bits.
    my $old = sub { my ($bits, $pixels) = @_; return made(bmp(pack('V v v v v', 12, 2, 2, 1, $bits), $pixels)) };
    is($old->(24, pack 'C*', 1, 2, 3, 4, 5, 6, 0, 0, 7, 8, 9, 10, 11, 12, 0, 0), 'bmp 2 by 2 090807ff0c0b0aff030201ff060504ff',
        'a BMP with the oldest header and 24 bits a pixel is drawn, its rows from the bottom and blue first');
    is($old->(16, "\0" x 8), 'refused', 'one with the oldest header and 16 bits a pixel is refused');
    is($old->(32, "\0" x 16), 'refused', 'and so is one with 32');

    # A header of 52 bytes holds three masks and none for how solid a pixel
    # is. Sixteen bits as five of red, six of green and five of blue.
    my $head = pack('V V V v v V V V V V V', 52, 2, 2, 1, 16, 3, 8, 0, 0, 0, 0) . pack 'V3', 0xF800, 0x07E0, 0x001F;
    is(made(bmp($head, pack 'v4', 0xF800, 0x07E0, 0x001F, 0x8410)), 'bmp 2 by 2 0000ffff848284ffff0000ff00ff00ff',
        'a BMP whose header of 52 bytes has masks for red, green and blue and none for how solid a pixel is, is drawn wholly solid');

    # Runs of sixteen colours come from the bottom and no other way.
    my $runs = sub {
        my ($bits, $packing, $high, $data) = @_;
        my $info = pack 'V V V v v V V V V V V', 40, 2, $high, 1, $bits, $packing, length $data, 0, 0, 0, 0;
        my $palette = join '', map { pack 'C4', $_, 2 * $_ & 255, 3 * $_ & 255, 0 } 0 .. 2**$bits - 1;
        return made(bmp($info . $palette, $data));
    };
    is($runs->(4, 2, 2, "\x02\x12\0\0\x02\x34\0\1"), 'bmp 2 by 2 090603ff0c0804ff030201ff060402ff', 'a BMP of runs of sixteen colours is drawn from the bottom');
    is($runs->(4, 2, 0xFFFFFFFE, "\x02\x12\0\0\x02\x34\0\1"), 'refused', 'and one that says its runs come from the top is refused');
    is($runs->(8, 2, 2, "\x02\x12\0\0\x02\x34\0\1"), 'refused', 'as is one that says its runs of sixteen are of 256');
    is($runs->(8, 1, 0xFFFFFFFE, "\x02\x12\0\0\x02\x34\0\1"), 'refused', 'and runs of 256 that are said to come from the top');

    # A table of colours that the file is too short to hold.
    my $info = pack 'V V V v v V V V V V V', 40, 2, 2, 1, 8, 0, 8, 0, 0, 0, 0;
    my $palette = join '', map { pack 'C4', $_, $_, $_, 0 } 0 .. 255;
    like(made(bmp($info . $palette, pack 'C8', 1, 2, 0, 0, 3, 4, 0, 0)), qr/\Abmp 2 by 2 030303ff040404ff010101ff020202ff\z/, 'a BMP of 256 colours with its table whole is drawn');
    is(made(bmp($info, '', 54)), 'refused', 'one that ends where its table of colours should begin is refused');
    is(made(bmp($info . substr($palette, 0, 1023), '', 54)), 'refused', 'and so is one whose table is a byte short');
}

# ---- WebP --------------------------------------------------------------------------

sub webp_chunk {
    my ($name, $data) = @_;
    return $name . pack('V', length $data) . $data . (length($data) & 1 ? "\0" : '');
}

sub webp {
    my $body = join '', @_;
    return 'RIFF' . pack('V', 4 + length $body) . 'WEBP' . $body;
}

# The chunks of a WebP, each a name and what it holds.
sub chunks_of {
    my ($webp) = @_;
    my %held;
    for (my $at = 12; $at + 8 <= length $webp;) {
        my ($name, $len) = unpack 'a4 V', substr $webp, $at, 8;
        $held{$name} = substr $webp, $at + 8, $len;
        $at += 8 + $len + ($len & 1);
    }
    return %held;
}

{
    my $whole    = slurp("$kept/webp-lossless.webp");
    my $drawn    = made($whole);
    my %lossless = chunks_of($whole);
    like($drawn, qr/\Awebp 23 by 17 /, 'the lossless WebP these are made from is drawn');
    is(length($lossless{VP8L}) & 1, 1, 'and its picture is an odd number of bytes, so that a byte of filling follows it');
    is(made(webp(webp_chunk('VP8L', $lossless{VP8L}))), $drawn, 'put together again from its chunk, it is drawn the same');

    # The byte of filling after an odd chunk is not there when the file
    # ends with the chunk. Such a file is short of what the format asks
    # for, and readers take it.
    my $unfilled = 'RIFF' . pack('V', 4 + 8 + length $lossless{VP8L}) . 'WEBPVP8L' . pack('V', length $lossless{VP8L}) . $lossless{VP8L};
    is(length $unfilled, length($whole) - 1, 'the same file with no byte of filling after its last chunk is a byte shorter');
    is(made($unfilled), $drawn, 'and is drawn the same');

    is(made(webp(webp_chunk('VP8L', substr $lossless{VP8L}, 0, 4))), 'refused', 'a lossless picture of four bytes, which is less than its own header, is refused');
    is(made(webp(webp_chunk('VP8 ', "\0" x 5))), 'refused', 'and so is a lossy one of five, which is less than its own');
}

{
    my $whole = slurp("$kept/webp-lossy-clear.webp");
    my $drawn = made($whole);
    my %held  = chunks_of($whole);
    like($drawn, qr/\Awebp 23 by 17 /, 'the WebP with a chunk that says how solid its pixels are is drawn');
    is(made(webp(map { webp_chunk($_, $held{$_}) } 'VP8X', 'ALPH', 'VP8 ')), $drawn, 'and put together again from its three chunks it is drawn the same');

    is(made(webp(webp_chunk('VP8X', $held{VP8X}), webp_chunk('ALPH', ''), webp_chunk('VP8 ', $held{'VP8 '}))), 'refused',
        'with a chunk of no bytes at all to say how solid its pixels are, it is refused');
    is(made(webp(webp_chunk('VP8X', substr $held{VP8X}, 0, 9), webp_chunk('ALPH', $held{ALPH}), webp_chunk('VP8 ', $held{'VP8 '}))), 'refused',
        'and with a first chunk of nine bytes, which has not the whole of its canvas in it');

    # A picture that moves: the first chunk says so, and each frame is a
    # chunk that holds sixteen bytes of where and how long, and then the
    # frame's own chunks. The first frame is what is drawn.
    my $moving = $held{VP8X};
    substr($moving, 0, 1) = chr(ord($moving) | 0x02);
    my $where = sub { my ($x, $y, $wide, $high) = @_; return substr(pack('V', $x), 0, 3) . substr(pack('V', $y), 0, 3) . substr(pack('V', $wide - 1), 0, 3) . substr(pack('V', $high - 1), 0, 3) . "\0\0\0\0" };
    my $frame = sub { return webp_chunk('ANMF', $where->(0, 0, 23, 17) . join '', map { webp_chunk($_, $held{$_}) } @_) };
    is(made(webp(webp_chunk('VP8X', $moving), $frame->('ALPH', 'VP8 '))), $drawn, 'as the first frame of a picture that moves, on a canvas of its own size, it is drawn the same');
    is(made(webp(webp_chunk('VP8X', $moving), $frame->('ALPH', 'ALPH', 'VP8 '))), 'refused', 'a frame that says twice how solid its pixels are is refused');
    is(made(webp(webp_chunk('VP8X', $moving), webp_chunk('ANMF', substr $where->(0, 0, 23, 17), 0, 15))), 'refused', 'and so is a frame of fifteen bytes, which has not the whole of where it lies');

    # A canvas as wide as the frame and three rows taller, with the frame
    # two rows down: the frame is laid on it, and the rest is clear.
    my $taller = $moving;
    substr($taller, 7, 3) = substr pack('V', 20 - 1), 0, 3;
    my $laid = made(webp(webp_chunk('VP8X', $taller), webp_chunk('ANMF', $where->(0, 1, 23, 17) . join '', map { webp_chunk($_, $held{$_}) } 'ALPH', 'VP8 ')));
    my ($pixels) = $drawn =~ /([0-9a-f]+)\z/;
    is($laid, 'webp 23 by 20 ' . ('00000000' x (23 * 2)) . $pixels . ('00000000' x 23), 'a frame laid two rows down on a canvas three rows taller is drawn there, with the canvas clear above and below it');
}

{
    # A lossless picture made here bit by bit: sixteen pixels in a row, each
    # a green of its own. Its greens have a code of every length there is,
    # from 1 bit to 15, and two of the longest. A writer gives codes that
    # long only to a picture of many thousand pixels with some colours on
    # one of them each, so no small picture from a writer has one.
    my @stream = (
        [ 0, 1 ],    # nothing was done to the picture before it was written
        [ 0, 1 ],    # it keeps no store of colours
        [ 0, 1 ],    # and has one set of codes for all of it
        # The code for green, its lengths written out. First the lengths of
        # the code they are written in, in the order the format has them:
        # four bits for each number from 0 to 15, and none for the three
        # that mean a run of lengths.
        [ 0, 1 ], [ 15, 4 ], (map { [ $_, 3 ] } 0, 0, (4) x 6, 0, (4) x 10),
        [ 0, 1 ],    # a length follows for every symbol
        (map { [ $_, 4, 1 ] } 1 .. 14, 15, 15, (0) x 264),
        # Red and blue: one symbol, nought. How solid: one symbol, 255, which
        # the header overrules. How far back: one symbol, never used.
        ([ 1, 1 ], [ 0, 1 ], [ 0, 1 ], [ 0, 1 ]) x 2,
        [ 1, 1 ], [ 0, 1 ], [ 1, 1 ], [ 255, 8 ],
        [ 1, 1 ], [ 0, 1 ], [ 0, 1 ], [ 0, 1 ],
        # The pixels. Green k is k ones and a nought, and the last two are
        # fourteen ones and then a nought or a one.
        (map { [ (2**$_ - 1) * 2, $_ + 1, 1 ] } 0 .. 13), [ 2**15 - 2, 15, 1 ], [ 2**15 - 1, 15, 1 ],
    );
    my $picture = "\x2F" . pack('V', 15) . bits(@stream);
    is(made(webp(webp_chunk('VP8L', $picture))), 'webp 16 by 1 ' . join('', map { sprintf '00%02x00ff', $_ } 0 .. 15),
        'a lossless WebP whose greens have a code of every length from 1 bit to 15 is drawn, the two of the longest length among them');
    is(made(webp(webp_chunk('VP8L', substr $picture, 0, -2))), 'refused', 'and the same picture cut short in its last code is refused');
}

# ---- a packed stream ---------------------------------------------------------------

# Bits into bytes, the first bit lowest in its byte. A pair is a number and
# how many bits of it, lowest first. A pair with a third thing true is a
# code, which is written from its highest bit.
sub bits {
    my ($held, $count, $out) = (0, 0, '');
    for my $pair (@_) {
        my ($value, $n, $code) = @$pair;
        $value = oct '0b' . reverse sprintf '%0*b', $n, $value if $code;
        $held |= $value << $count;
        $count += $n;
        while ($count >= 8) {
            $out .= chr($held & 255);
            $held >>= 8;
            $count -= 8;
        }
    }
    $out .= chr($held & 255) if $count;
    return $out;
}

sub unpacked {
    my ($stream, $length) = @_;
    my ($said, $bytes) = Image::Pixels::_inflate($stream, $length);
    return defined $bytes ? 'gave ' . unpack('H*', $bytes) : $said eq $refuses ? 'refused' : "said: $said";
}

{
    # One letter, then three more of it from one place back: the fixed codes
    # have thirty-two for how far back, of which the last two mean nothing.
    my $a    = [ 0x30 + ord('a'), 8, 1 ];
    my $back = sub { return "\x78\x9C" . bits([ 1, 1 ], [ 1, 2 ], $a, [ 1, 7, 1 ], [ $_[0], 5, 1 ], [ 0, 7, 1 ]) . pack 'N', Image::Pixels::_adler32('aaaa', 1) };
    is(unpacked($back->(0), 4), 'gave 61616161', 'a stream of one letter and three more of it from one place back is unpacked');
    is(unpacked($back->(30), 4), 'refused', 'and the same stream with the thirty-first code for how far back, which stands for no distance, is refused');
    is(unpacked($back->(31), 4), 'refused', 'as it is with the thirty-second');

    # A block of nothing that is not the last, and then a stream that stops:
    # before the next block says anything, after it has said only whether it
    # is the last, and part of the way into the sizes of its tables.
    my $nothing = "\x78\x9C" . "\0\0\0\xFF\xFF";
    is(unpacked($nothing . bits([ 1, 1 ], [ 1, 2 ], [ 0, 7, 1 ]) . pack('N', 1), 0), 'gave ', 'a stream of an empty block and a last block that holds only its end is unpacked to nothing');
    is(unpacked($nothing, 0), 'refused', 'the empty block alone, with no last block after it, is refused');
    is(unpacked($nothing . bits([ 1, 1 ], [ 2, 2 ], [ 0, 5 ]), 0), 'refused', 'and so is one that stops after the first five bits of the sizes of a block\'s tables');

    # Five letters of nine bits and the end are 55 bits with the three that
    # begin the block. The bit after them says the next block is the last,
    # and there the stream stops, before it says what kind that block is.
    # The same two ways of stopping, further into the sizes: before the
    # first of the three, which takes a block that ends five bits into a
    # byte, so that the three bits that begin the next are the last there
    # are, and after the second.
    my $high = [ 0x190, 9, 1 ];
    my $edge = "\x78\x9C" . bits([ 0, 1 ], [ 1, 2 ], ($high) x 3, [ 0, 7, 1 ], [ 1, 1 ], [ 2, 2 ]);
    is(length $edge, 7, 'a block of three letters that ends five bits into a byte, and the three bits that begin a block of its own tables, end on a byte');
    is(unpacked($edge, 3), 'refused', 'a stream that stops there, with none of the sizes of those tables, is refused');
    is(unpacked($nothing . bits([ 1, 1 ], [ 2, 2 ], [ 0, 5 ], [ 0, 5 ], [ 0, 3 ]), 0), 'refused', 'and so is one that stops after two of the three sizes');

    my $cut  = "\x78\x9C" . bits([ 0, 1 ], [ 1, 2 ], ($high) x 5, [ 0, 7, 1 ], [ 1, 1 ]);
    is(length $cut, 9, 'a block of five letters that ends one bit short of a byte, and the one bit, are seven bytes after the two that begin a stream');
    is(unpacked($cut, 5), 'refused', 'a stream that stops when the next block has said it is the last and not what kind it is, is refused');
    is(unpacked($cut . bits([ 1, 2 ], [ 0, 7, 1 ]) . pack('N', Image::Pixels::_adler32("\x90" x 5, 1)), 5), 'gave 9090909090', 'and with that block there, holding only its end, it is unpacked');
}

done_testing;
