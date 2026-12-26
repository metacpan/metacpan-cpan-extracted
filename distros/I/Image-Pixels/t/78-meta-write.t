#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Image::Pixels qw(decode encode encode_file);

# What a picture says beside its pixels, written into each kind of file.
#
# Each file that is written is taken apart here by a reader of this test's
# own, written from the paper that says where each thing goes: the PNG
# specification and its Exif extension, Annex B of ITU T.81 and the ICC
# paper on profiles in a JPEG, GIF89a, part 3 of the XMP specification, and
# RFC 9649 for a WebP. Nothing is asked of decode but the pixels.
#
# Then the whole of what each kind can hold: what is asked for by name and
# does not fit is refused in words, and what rode along in a picture and
# does not fit is left out and nothing is said. And a picture that says
# nothing is written as the very bytes it was written as before any of this
# was here.
#
# t/79-meta-round.t reads back what is written here. xt/meta-oracle.t puts
# it before the programs from outside.

eval { alarm 600 };

sub said {
    my ($code, @given) = @_;
    my $got;
    return $got if eval { $got = $code->(@given); 1 };
    (my $why = "died: $@") =~ s/ at \S+ line \d+\.\n\z//;
    return $why;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# ---- what is said ----------------------------------------------------------------

# The least there is of each thing. A profile is its header of 128 bytes
# and a table of no tags: how long it is, which colours it is of at its
# sixteenth byte, and that it is a profile at its thirty-sixth.
sub profile {
    my ($space, $more) = @_;
    my $length = 132 + ($more // 0);
    return pack('N', $length) . ("\0" x 12) . ($space // 'RGB ') . 'XYZ ' . ("\0" x 12) . 'acsp' . ("\0" x 88) . pack('N', 0) . ('p' x ($more // 0));
}
my $block   = "II\x2A\x00" . pack('V v', 8, 1) . pack('v v V v v', 0x0112, 3, 1, 6, 0) . pack('V', 0);
my $packet  = qq{<x:xmpmeta xmlns:x="adobe:ns:meta/">caf\xC3\xA9</x:xmpmeta>};
my $profile = profile();
my $words   = 'said beside the pixels';
my %all     = (exif => $block, icc => $profile, xmp => $packet, text => [ { keyword => 'Comment', text => $words } ]);

# Pictures: one of colours, one that is grey in every pixel, of more greys
# than share a byte, and each of those with a pixel that is not solid.
my $colours = { width => 3, height => 2, rgba => pack('C*', 200, 40, 40, 255, 40, 160, 40, 255, 40, 60, 200, 255, 230, 200, 40, 255, 0, 0, 0, 255, 255, 255, 255, 255) };
my $greys   = { width => 6, height => 3, rgba => pack('C*', map { ($_ * 14) x 3, 255 } 0 .. 17) };
my $clear   = { %$colours, rgba => substr($colours->{rgba}, 0, 3) . "\x00" . substr($colours->{rgba}, 4) };
my $ghost   = { %$greys, rgba => substr($greys->{rgba}, 0, 3) . "\x80" . substr($greys->{rgba}, 4) };

my @KINDS = qw(png jpeg gif webp bmp);
my %plain = map { my $kind = $_; $kind => encode($colours, format => $kind) } @KINDS;

# ---- a PNG, taken apart ------------------------------------------------------------

# The check that ends a chunk, worked a bit at a time from its polynomial.
sub crc {
    my ($bytes) = @_;
    my $crc = 0xFFFFFFFF;
    for my $byte (unpack 'C*', $bytes) {
        $crc ^= $byte;
        $crc = $crc & 1 ? ($crc >> 1) ^ 0xEDB88320 : $crc >> 1 for 1 .. 8;
    }
    return $crc ^ 0xFFFFFFFF;
}

# The chunks of a PNG: each its name and its data. It dies where the file is
# not chunks from its eighth byte to its last, or a check is wrong.
sub chunks {
    my ($png) = @_;
    die 'it does not begin as a PNG' unless substr($png, 0, 8) eq "\x89PNG\r\n\x1a\n";
    my ($at, @chunks) = (8);
    while ($at < length $png) {
        die 'a chunk is cut off' if $at + 12 > length $png;
        my ($n, $name) = unpack 'N a4', substr $png, $at, 8;
        die "$name is cut off" if $at + 12 + $n > length $png;
        my $data = substr $png, $at + 8, $n;
        die "the check of $name is wrong" unless unpack('N', substr $png, $at + 8 + $n, 4) == crc($name . $data);
        push @chunks, [ $name, $data ];
        $at += 12 + $n;
    }
    return @chunks;
}
sub names { return join ' ', map { $_->[0] } @_ }
sub data_of { my ($name, @chunks) = @_; return map { $_->[1] } grep { $_->[0] eq $name } @chunks }

{
    my $png    = encode($colours, format => 'png', meta => \%all);
    my @chunks = eval { chunks($png) };
    is($@, '', 'a PNG that says all four is chunks from end to end, each with the check it should have');
    is(names(@chunks), 'IHDR iCCP PLTE eXIf iTXt tEXt IDAT IEND', 'the profile before the palette, as it must be, and the other three before the pixels');
    my ($profile_chunk) = data_of('iCCP', @chunks);
    is(substr($profile_chunk, 0, 13), "ICC Profile\0\0", 'the profile has a name, a zero byte and the one way of packing there is');
    is_deeply([ Image::Pixels::_inflate(substr($profile_chunk, 13), length $profile) ], [ 'ok', $profile ], 'and then a stream that is the profile');
    is_deeply([ data_of('eXIf', @chunks) ], [$block], 'the Exif block is as it was handed over, from its byte order mark');
    is_deeply([ data_of('iTXt', @chunks) ], ["XML:com.adobe.xmp\0\0\0\0\0$packet"], 'the packet is text of the newer kind, not packed, under the keyword XMP has, with no language');
    is_deeply([ data_of('tEXt', @chunks) ], ["Comment\0$words"], 'and the comment is text of the older kind: its keyword, a zero byte and its words');
    is(decode($png)->{rgba}, $colours->{rgba}, 'the pixels are the pixels');
    is(names(grep { $_->[0] !~ /\A(?:iCCP|eXIf|iTXt|tEXt)\z/ } @chunks), names(chunks($plain{png})), 'and without those four chunks it is the chunks of the picture alone');

    # Which kind of chunk a piece of text goes into.
    my $kind_of = sub { my (%piece) = @_; return names(grep { $_->[0] =~ /\A(?:tEXt|iTXt|zTXt)\z/ } chunks(encode($colours, format => 'png', meta => { text => [ \%piece ] }))) };
    my $data_for = sub { my (%piece) = @_; return (map { $_->[1] } grep { $_->[0] =~ /\A(?:tEXt|iTXt|zTXt)\z/ } chunks(encode($colours, format => 'png', meta => { text => [ \%piece ] })))[0] };
    is($kind_of->(keyword => 'Title', text => 'plain letters'), 'tEXt', 'text that is ASCII goes into a chunk of the older kind');
    is($kind_of->(keyword => 'Title', text => ''), 'tEXt', 'and so does text of no letters');
    is($data_for->(keyword => 'Title', text => ''), "Title\0", 'which is its keyword and a zero byte');
    is($kind_of->(keyword => 'Title', text => "caf\xC3\xA9"), 'iTXt', 'text that is UTF-8 with a letter above 127 goes into one of the newer');
    is($data_for->(keyword => 'Title', text => "caf\xC3\xA9"), "Title\0\0\0\0\0caf\xC3\xA9", 'as it is, not packed, with no language');
    is($kind_of->(keyword => 'Title', text => "caf\xE9"), 'tEXt', 'text with a byte above 127 that is not UTF-8 is taken for Latin-1, which the older kind holds');
    is($data_for->(keyword => 'Title', text => "caf\xE9"), "Title\0caf\xE9", 'and is written as it is');
    # What is UTF-8 and what is not, as RFC 3629 has it. Each of these is a
    # letter above 127 written in two bytes, in three or in four, and then
    # bytes that only look as if they were.
    my %is = (
        'a letter of two bytes'                       => "\xC3\xA9",
        'a letter of three bytes'                     => "\xE2\x82\xAC",
        'a letter of four bytes'                      => "\xF0\x9F\x98\x80",
        'the last letter there is'                    => "\xF4\x8F\xBF\xBF",
    );
    my %is_not = (
        'a byte that begins nothing'                  => "\x80",
        'a byte that would begin a letter of five'    => "\xF8\x88\x80\x80\x80",
        'a byte past the last that begins one of four' => "\xF5\x80\x80\x80",
        'a letter of two bytes cut to one'            => "\xC3",
        'a letter of two bytes with a wrong second'   => "\xC3\x28",
        'a letter of three with a wrong third'        => "\xE2\x82\x28",
        'a letter of four with a wrong fourth'        => "\xF0\x9F\x98\x28",
        'a letter of one byte spelt in two'           => "\xC0\xAF",
        'a letter of two bytes spelt in three'        => "\xE0\x80\xAF",
        'a letter of three bytes spelt in four'       => "\xF0\x80\x80\xAF",
        'half of a pair'                              => "\xED\xA0\x80",
        'a letter past the last there is'             => "\xF4\x90\x80\x80",
    );
    is_deeply([ grep { $kind_of->(keyword => 'Title', text => "a $is{$_} b") ne 'iTXt' } sort keys %is ], [], 'text with any letter of UTF-8 in it goes into the newer kind: one of two bytes, of three, of four, and the last there is');
    is_deeply([ grep { $kind_of->(keyword => 'Title', text => "a $is_not{$_} b") ne 'tEXt' } sort keys %is_not ], [],
        'and text with bytes in it that are not UTF-8 goes into the older: ' . scalar(keys %is_not) . ' ways of not being it, a letter spelt longer than it need be and half of a pair among them');
    is_deeply([ grep { $data_for->(keyword => 'Title', text => "a $is_not{$_} b") ne "Title\0a $is_not{$_} b" } sort keys %is_not ], [], 'each written as the bytes it is');
    is($kind_of->(keyword => 'Title', text => 'plain letters', language => 'en'), 'iTXt', 'text with a language goes into the newer kind whatever its letters');
    is($data_for->(keyword => 'Title', text => 'words', language => 'en-GB', translated => 'Titre'), "Title\0\0\0en-GB\0Titre\0words", 'with its language and its keyword translated, a zero byte after each');
    is($data_for->(keyword => 'Title', text => 'words', translated => 'Titre'), "Title\0\0\0\0Titre\0words", 'or with one of the two');
    is($data_for->(text => 'no keyword given'), "Comment\0no keyword given", 'and text with no keyword is filed under Comment');
    is(names(chunks(encode($colours, format => 'png', meta => { text => [ map { { keyword => "Part $_", text => "piece $_" } } 1 .. 5 ] }))),
        'IHDR PLTE tEXt tEXt tEXt tEXt tEXt IDAT IEND', 'five pieces of text are five chunks');
    is_deeply([ data_of('tEXt', chunks(encode($colours, format => 'png', meta => { text => [ map { { keyword => "Part $_", text => "piece $_" } } 1 .. 5 ] }))) ],
        [ map { "Part $_\0piece $_" } 1 .. 5 ], 'in the order they were handed over');

    # A profile of red, green and blue is no profile for a picture of greys.
    my $form = sub { my ($picture, @meta) = @_; return ord substr((chunks(encode($picture, format => 'png', @meta)))[0][1], 9, 1) };
    is($form->($greys), 0, 'a picture of greys is written with no colour');
    is($form->($greys, meta => { icc => $profile }), 3, 'and with a profile beside it, as a palette of colours, which is the next that takes the fewest bits');
    is($form->($ghost), 3, 'greys of which one is not solid are a palette as well, there being few of them');
    my $many = { width => 64, height => 8, rgba => join '', map { pack 'C4', $_ / 2, $_ / 2, $_ / 2, 255 - ($_ & 1) } 0 .. 511 };
    is($form->($many), 4, 'and where there are more greys than a palette holds, grey and how solid');
    is($form->($many, meta => { icc => $profile }), 6, 'which with a profile beside it is colour and how solid');
    is($form->($greys, meta => { exif => $block, xmp => $packet, text => [ { text => 'x' } ] }), 0, 'nothing but a profile changes the form a picture is written in');
    is(decode(encode($many, format => 'png', meta => { icc => $profile }))->{rgba}, $many->{rgba}, 'and whichever form it is, the pixels are the pixels');
}

# ---- a JPEG, taken apart -------------------------------------------------------------

# The segments of a JPEG up to its picture: each its number and what it
# holds.
sub segments {
    my ($jpeg) = @_;
    die 'it does not begin as a JPEG' unless substr($jpeg, 0, 2) eq "\xFF\xD8";
    my ($at, @segments) = (2);
    while (1) {
        my ($ff, $mark, $n) = unpack 'C C n', substr $jpeg, $at, 4;
        die "no segment at $at" unless $ff == 0xFF && $n >= 2 && $at + 2 + $n <= length $jpeg;
        push @segments, [ $mark, substr $jpeg, $at + 4, $n - 2 ];
        $at += 2 + $n;
        last if $mark == 0xDA;
    }
    return @segments;
}
sub marks { return join ' ', map { sprintf '%02X', $_->[0] } @_ }
sub held_by { my ($mark, @segments) = @_; return map { $_->[1] } grep { $_->[0] == $mark } @segments }

{
    my $jpeg     = encode($colours, format => 'jpeg', meta => \%all);
    my @segments = eval { segments($jpeg) };
    is($@, '', 'a JPEG that says all four is segments from its beginning to its picture');
    like(marks(@segments), qr/\AE0 E1 E1 E2 FE DB DB C0 C4 C4 C4 C4 DA\z/, 'the four after the segment that says what kind of JPEG it is, and before the tables');
    is_deeply([ held_by(0xE1, @segments) ], [ "Exif\0\0$block", "http://ns.adobe.com/xap/1.0/\0$packet" ],
        'the Exif block with the six bytes that say it is one before it, and the packet with the words that say it is one');
    is_deeply([ held_by(0xE2, @segments) ], [ "ICC_PROFILE\0\x01\x01$profile" ], 'the profile after the words that say it is one, as piece one of one');
    is_deeply([ held_by(0xFE, @segments) ], [$words], 'and the comment as its words');
    my @bare = segments($plain{jpeg});
    is(marks(grep { $_->[0] != 0xE1 && $_->[0] != 0xE2 && $_->[0] != 0xFE } @segments), marks(@bare), 'without those it is the segments of the picture alone');
    is(substr($jpeg, -2), "\xFF\xD9", 'and it ends as a JPEG ends');

    # A profile longer than a segment.
    my $long = profile('RGB ', 140_000 - 132);
    my @cut  = held_by(0xE2, segments(encode($colours, format => 'jpeg', meta => { icc => $long })));
    is(scalar @cut, 3, 'a profile of 140,000 bytes is three pieces');
    is_deeply([ map { substr $_, 0, 14 } @cut ], [ map { "ICC_PROFILE\0" . chr($_) . "\x03" } 1 .. 3 ], 'each of which says which it is, and that there are three');
    is_deeply([ map { length($_) - 14 } @cut ], [ 65519, 65519, 140_000 - 2 * 65519 ], 'the first two as long as a segment has room for, and the third what is left');
    is(join('', map { substr $_, 14 } @cut), $long, 'and put end to end they are the profile');
    my @exact = held_by(0xE2, segments(encode($colours, format => 'jpeg', meta => { icc => profile('RGB ', 2 * 65519 - 132) })));
    is_deeply([ map { length($_) - 14 } @exact ], [ 65519, 65519 ], 'a profile that is exactly two pieces long is two pieces, with no piece of nothing after them');

    # The longest of each thing.
    my $longest = sub { my ($name, $n) = @_; return { $name => $name eq 'text' ? [ { text => 'c' x $n } ] : 'x' x $n } };
    for my $most ([ exif => 65527, 0xE1, 6 ], [ xmp => 65504, 0xE1, 29 ], [ text => 65533, 0xFE, 0 ]) {
        my ($name, $n, $mark, $before) = @$most;
        my $made = said(\&encode, $colours, format => 'jpeg', meta => $longest->($name, $n));
        my ($held) = $made =~ /\Adied/ ? () : held_by($mark, segments($made));
        is(length($held // ''), $before + $n, "$name of $n bytes fills a segment to its last byte");
        is(said(\&encode, $colours, format => 'jpeg', meta => $longest->($name, $n + 1)), "died: encode: $name of " . ($n + 1) . ' bytes is too long for a jpeg', 'and one byte more is too long');
    }
    my $most = 255 * 65519;
    my @full = held_by(0xE2, segments(encode($colours, format => 'jpeg', meta => { icc => profile('RGB ', $most - 132) })));
    is(scalar(@full) . ' ' . length($full[-1]), '255 65533', 'a profile of 16,707,345 bytes is 255 pieces, each full, which is as many as there can be');
    is(said(\&encode, $colours, format => 'jpeg', meta => { icc => profile('RGB ', $most + 1 - 132) }), 'died: encode: icc of ' . ($most + 1) . ' bytes is too long for a jpeg', 'and one byte more is too long');

    # A picture of greys.
    my $parts = sub { my ($picture, @meta) = @_; my ($frame) = held_by(0xC0, segments(encode($picture, format => 'jpeg', @meta))); return ord substr $frame, 5, 1 };
    is($parts->($greys), 1, 'a picture of greys is written with brightness alone');
    is($parts->($greys, meta => { icc => $profile }), 3, 'and with a profile of red, green and blue beside it, with colour');
    is($parts->($greys, meta => { exif => $block, xmp => $packet, text => [ { text => 'x' } ] }), 1, 'nothing but a profile changes that');

    is_deeply([ held_by(0xFE, segments(encode($colours, format => 'jpeg', meta => { text => [ { text => 'one' }, { text => '' }, { keyword => 'Comment', text => "thr\0ee" } ] }))) ],
        [ 'one', '', "thr\0ee" ], 'three comments are three segments in their order: one of words, one of nothing, and one with a zero byte in it');
    (my $less_said = encode($colours, format => 'jpeg', quality => 40, colour => 'full', meta => \%all)) =~ s/\xFF\xE1.*?(?=\xFF\xDB)//s;
    is($less_said, encode($colours, format => 'jpeg', quality => 40, colour => 'full'),
        'the settings of a JPEG are what they are with something said beside the pixels');
}

# ---- a GIF, taken apart ---------------------------------------------------------------

# What a GIF has between its table of colours and its end: for each
# extension its number and its blocks as they lie, the last nought among
# them, and "picture" for a picture.
sub parts {
    my ($gif) = @_;
    die 'it does not begin as a GIF' unless substr($gif, 0, 6) eq 'GIF89a';
    my $flags = ord substr $gif, 10, 1;
    my $at    = 13 + ($flags & 0x80 ? 3 * (2 << ($flags & 7)) : 0);
    my @parts;
    while (1) {
        my $byte = ord substr $gif, $at, 1;
        last if $byte == 0x3B && $at == length($gif) - 1;
        die "nothing a GIF has at $at" unless $byte == 0x21 || $byte == 0x2C;
        my $from = $at + ($byte == 0x21 ? 2 : 11);
        my $to   = $from;
        $to += 1 + ord substr $gif, $to, 1 while ord substr $gif, $to, 1;
        die 'a run of blocks has no end' if $to >= length $gif;
        push @parts, $byte == 0x2C ? ['picture'] : [ ord(substr $gif, $at + 1, 1), substr($gif, $from, $to + 1 - $from) ];
        $at = $to + 1;
    }
    return @parts;
}
sub unblocked { my ($blocks) = @_; my $out = ''; while (my $n = ord $blocks) { $out .= substr $blocks, 1, $n; substr($blocks, 0, 1 + $n) = '' } return $out }
my $trail = "\x01" . join('', map { chr(255 - $_) } 0 .. 254) . "\0\0";

{
    my %three = %all;
    delete $three{exif};
    my $gif   = encode($clear, format => 'gif', meta => \%three);
    my @parts = eval { parts($gif) };
    is($@, '', 'a GIF that says the three it can is extensions and a picture from its table of colours to its end');
    is(join(' ', map { $_->[0] eq 'picture' ? 'picture' : sprintf '%02X', $_->[0] } @parts), 'FF FF FE F9 picture',
        'a profile, a packet and a comment, and then the block that names the clear colour, which stays straight before the picture');
    is(substr($parts[0][1], 0, 12), "\x0BICCRGBG1012", 'the profile is in an extension that a program has made its own, named in eleven bytes');
    is(unblocked(substr $parts[0][1], 12), $profile, 'and is its blocks put end to end');
    is($parts[1][1], "\x0BXMP DataXMP$packet$trail", 'the packet is in another, whole and not in blocks, with the 258 bytes after it: 1, every number from 255 down to 1, and two noughts');
    is($parts[2][1], chr(length $words) . "$words\0", 'and the comment is one block and a nought');
    is(names_of_parts(parts($plain{gif})), 'picture', 'the picture alone is a picture and nothing else');

    my $long = join ' ', map { "word $_" } 1 .. 120;
    my ($comment) = grep { $_->[0] ne 'picture' } parts(encode($colours, format => 'gif', meta => { text => [ { text => $long } ] }));
    is_deeply([ map { length } unpack '(C/a)*', $comment->[1] ], [ 255, 255, 255, length($long) - 765, 0 ], 'a comment of ' . length($long) . ' bytes is blocks of 255 and one of what is left');
    is(unblocked($comment->[1]), $long, 'which put end to end are the comment');
    my ($exact) = grep { $_->[0] ne 'picture' } parts(encode($colours, format => 'gif', meta => { text => [ { text => 'c' x 510 } ] }));
    is_deeply([ map { length } unpack '(C/a)*', $exact->[1] ], [ 255, 255, 0 ], 'one of exactly two blocks is two blocks, with no block of nothing but the one that ends them');
    my ($empty) = grep { $_->[0] ne 'picture' } parts(encode($colours, format => 'gif', meta => { text => [ { text => '' } ] }));
    is($empty->[1], "\0", 'and a comment of nothing is the nought that ends it');
    is(decode($gif)->{rgba}, decode(encode($clear, format => 'gif'))->{rgba}, 'the pixels are the pixels');
}
sub names_of_parts { return join ' ', map { $_->[0] eq 'picture' ? 'picture' : sprintf '%02X', $_->[0] } @_ }

# ---- a WebP, taken apart ----------------------------------------------------------------

# The chunks of a WebP: each its four letters and what it holds. It dies
# where the lengths the file gives are not the lengths it has.
sub riff {
    my ($webp) = @_;
    die 'it does not begin as a WebP' unless substr($webp, 0, 4) eq 'RIFF' && substr($webp, 8, 4) eq 'WEBP';
    die 'it does not say how long it is' unless unpack('V', substr $webp, 4, 4) == length($webp) - 8;
    my ($at, @chunks) = (12);
    while ($at < length $webp) {
        my ($name, $n) = unpack 'a4 V', substr $webp, $at, 8;
        die "$name is cut off" if $at + 8 + $n + ($n & 1) > length $webp;
        die "the byte after $name is not nought" if ($n & 1) && ord(substr $webp, $at + 8 + $n, 1);
        push @chunks, [ $name, substr $webp, $at + 8, $n ];
        $at += 8 + $n + ($n & 1);
    }
    return @chunks;
}

{
    my %three = %all;
    delete $three{text};
    my $webp   = encode($colours, format => 'webp', meta => \%three);
    my @chunks = eval { riff($webp) };
    is($@, '', 'a WebP that says the three it can is chunks from end to end, and says how long it is');
    is(names(@chunks), 'VP8X ICCP VP8L EXIF XMP ', 'of the long form: the profile before the picture and the other two after it');
    my ($canvas) = data_of('VP8X', @chunks);
    is(length $canvas, 10, 'the chunk it begins with is ten bytes');
    is(sprintf('%02X', ord $canvas), '2C', 'which say that a profile, an Exif block and a packet are there, and that every pixel is solid');
    is(substr($canvas, 1, 3), "\0\0\0", 'three bytes of nought');
    is(join(' ', map { 1 + unpack 'V', substr($canvas, $_, 3) . "\0" } 4, 7), '3 2', 'and each side of the picture less one, in three bytes');
    is_deeply([ data_of('ICCP', @chunks) ], [$profile], 'the profile is as it was handed over');
    is_deeply([ data_of('EXIF', @chunks) ], [$block], 'the Exif block is, from its byte order mark');
    is_deeply([ data_of('XMP ', @chunks) ], [$packet], 'and the packet is');
    is_deeply([ data_of('VP8L', @chunks) ], [ data_of('VP8L', riff($plain{webp})) ], 'and the picture is the picture as it is written alone');
    is(names(riff($plain{webp})), 'VP8L', 'which is a file of the short form: the picture and nothing else');

    my $flags = sub { my ($picture, %meta) = @_; my @c = riff(encode($picture, format => 'webp', meta => \%meta)); return names(@c) . sprintf ' %02X', ord((data_of('VP8X', @c))[0] // "\0") };
    is($flags->($colours, icc => $profile), 'VP8X ICCP VP8L 20', 'a profile alone');
    is($flags->($colours, exif => $block), 'VP8X VP8L EXIF 08', 'an Exif block alone');
    is($flags->($colours, xmp => $packet), 'VP8X VP8L XMP  04', 'a packet alone');
    is($flags->($clear, xmp => $packet), 'VP8X VP8L XMP  14', 'and a picture with a pixel that is not solid says so in the same byte');
    is($flags->($colours, exif => 'odd'), 'VP8X VP8L EXIF 08', 'something of an odd length has a byte of nought after it, which the reading above asks for');
    is(length(encode($colours, format => 'webp', meta => { exif => 'odd' })) % 2, 0, 'so the file is an even length');
    is(decode($webp)->{rgba}, $colours->{rgba}, 'the pixels are the pixels');
    is(decode(encode($clear, format => 'webp', meta => \%three))->{rgba}, $clear->{rgba}, 'the clear one among them');
}

# ---- what each kind can hold ---------------------------------------------------------------

{
    my %one = (exif => { exif => $block }, icc => { icc => $profile }, xmp => { xmp => $packet }, text => { text => [ { text => $words } ] });
    my %no  = (png => [], jpeg => [], gif => ['exif'], webp => ['text'], bmp => [qw(exif icc xmp text)]);
    for my $kind (@KINDS) {
        my %refused = map { $_ => 1 } @{ $no{$kind} };
        for my $thing (qw(exif icc xmp text)) {
            my $named   = said(\&encode, $colours, format => $kind, meta => $one{$thing});
            my $carried = said(\&encode, { %$colours, meta => $one{$thing} }, format => $kind);
            if ($refused{$thing}) {
                is($named, "died: encode: a $kind has no use for $thing", "a $kind has nowhere for $thing, and says so when it is asked for by name");
                is($carried, $plain{$kind}, 'and leaves it out when it rode along in the picture: the file is the picture alone');
            } else {
                ok($named !~ /\Adied/ && $named ne $plain{$kind}, "a $kind holds $thing");
                is($carried, $named, 'the same whether it is asked for by name or rode along in the picture');
            }
        }
        is(said(\&encode, { %$colours, meta => \%all }, format => $kind),
            said(\&encode, $colours, format => $kind, meta => { map { $_ => $all{$_} } grep { !$refused{$_} } keys %all }),
            "all four riding along are written into a $kind as those it holds, asked for by name");
    }
    is(said(\&encode, $colours, format => 'bmp', meta => \%all), 'died: encode: a bmp has no use for exif', 'of several things that do not fit, the first is the one that is named: exif, then icc, then xmp, then text');
    is(said(\&encode, $colours, format => 'bmp', meta => { %all, exif => undef }), 'died: encode: a bmp has no use for icc', 'and so on down');
    is(said(\&encode, $colours, format => 'bmp', meta => { text => $all{text}, xmp => $packet }), 'died: encode: a bmp has no use for xmp', 'and down');
    is(said(\&encode, $colours, format => 'bmp', meta => {}), $plain{bmp}, 'to ask for nothing by name is no mistake with any kind, a BMP among them');
    is(said(\&encode, $colours, format => 'bmp', meta => { exif => '', icc => undef, text => [] }), $plain{bmp}, 'nor is to ask for things that are each nothing');

    # Text, and the keyword it is filed under.
    my $piece = sub { my (%piece) = @_; return { text => [ \%piece ] } };
    for my $kind (qw(jpeg gif)) {
        is(said(\&encode, $colours, format => $kind, meta => $piece->(keyword => 'Title', text => 'x')), "died: encode: a $kind has no use for text with the keyword 'Title'",
            "a $kind holds comments, and text filed under another keyword is refused by its keyword");
        is(said(\&encode, $colours, format => $kind, meta => $piece->(keyword => 'comment', text => 'x')), "died: encode: a $kind has no use for text with the keyword 'comment'",
            'a keyword is its letters as they are written');
        is(said(\&encode, $colours, format => $kind, meta => $piece->(keyword => '', text => 'x')), "died: encode: a $kind has no use for text with the keyword ''", 'and no letters are not Comment');
        is(said(\&encode, { %$colours, meta => { text => [ { keyword => 'Title', text => 'x' }, { text => 'kept' }, { keyword => 'Author', text => 'y' } ] } }, format => $kind),
            said(\&encode, $colours, format => $kind, meta => $piece->(text => 'kept')), 'riding along, such text is left out and the comments among it are written');
    }
    for my $bad ('', ' Title', 'Title ', 'Two  spaces', "Ti\x7Ftle", "Ti\ntle", "Ti\xA0tle", 'k' x 80) {
        is(said(\&encode, $colours, format => 'png', meta => $piece->(keyword => $bad, text => 'x')), "died: encode: '$bad' is not a keyword a png can hold",
            'not a keyword for a PNG: ' . (length $bad > 20 ? 'eighty letters' : unpack('H*', $bad) || 'no letters'));
        is(said(\&encode, { %$colours, meta => $piece->(keyword => $bad, text => 'x') }, format => 'png'), $plain{png}, 'and riding along, it is left out');
    }
    for my $good ('k', 'k' x 79, 'One space', "caf\xE9", '~!@#$%^&*()') {
        ok(said(\&encode, $colours, format => 'png', meta => $piece->(keyword => $good, text => 'x')) !~ /\Adied/, 'a keyword for a PNG: ' . (length $good > 20 ? 'seventy-nine letters' : $good));
    }
    is(said(\&encode, $colours, format => 'png', meta => $piece->(keyword => 'Title', text => "two\0parts")), 'died: encode: a png has no use for text with a zero byte in it', 'text in a PNG ends at a zero byte, so text with one in it is refused');
    is(said(\&encode, $colours, format => 'png', meta => $piece->(keyword => 'Title', text => 'x', language => "e\0n")), 'died: encode: a png has no use for text with a zero byte in it', 'and so is a language with one');
    is(said(\&encode, $colours, format => 'png', meta => $piece->(keyword => 'Title', text => 'x', translated => "T\0")), 'died: encode: a png has no use for text with a zero byte in it', 'and a keyword translated');
    is(said(\&encode, $colours, format => 'png', meta => { xmp => "<x/>\0" }), 'died: encode: a png has no use for xmp with a zero byte in it', 'and a packet');
    is(said(\&encode, $colours, format => 'gif', meta => { xmp => "<x/>\0" }), 'died: encode: a gif has no use for xmp with a zero byte in it', 'in a GIF as well, where a zero byte would end the blocks');
    ok(said(\&encode, $colours, format => 'webp', meta => { xmp => "<x/>\0" }) !~ /\Adied/, 'a WebP and a JPEG say how long a packet is, and hold one with a zero byte in it');
    ok(said(\&encode, $colours, format => 'jpeg', meta => { xmp => "<x/>\0" }) !~ /\Adied/, 'as this one does');
    is(said(\&encode, { %$colours, meta => { xmp => "<x/>\0", text => [ { keyword => 'Title', text => "a\0b" }, { keyword => 'Kept', text => 'kept' } ] } }, format => 'png'),
        said(\&encode, $colours, format => 'png', meta => $piece->(keyword => 'Kept', text => 'kept')), 'riding along, each of those is left out');

    # A profile.
    for my $kind (qw(png jpeg gif webp)) {
        is(said(\&encode, $colours, format => $kind, meta => { icc => 'not a profile' }), 'died: encode: icc is not a colour profile', "what does not begin as a profile does is none, to a $kind");
        is(said(\&encode, { %$colours, meta => { icc => 'not a profile' } }, format => $kind), $plain{$kind}, 'and riding along, it is left out');
    }
    my $wrong_length = $profile . 'x';
    (my $no_mark = $profile) =~ s/acsp/acsq/;
    is(said(\&encode, $colours, format => 'png', meta => { icc => $_->[0] }), 'died: encode: icc is not a colour profile', "nor is $_->[1]")
        for [ substr($profile, 0, 127), '127 bytes' ], [ $wrong_length, 'one that says it is a byte shorter than it is' ], [ $no_mark, 'one without the four letters that say it is one' ];
    for my $space ('GRAY', 'CMYK', 'Lab ', 'rgb ') {
        is(said(\&encode, $colours, format => 'png', meta => { icc => profile($space) }), 'died: encode: icc is a colour profile that is not of red, green and blue',
            "a profile of $space is not one for pixels of red, green and blue");
        is(said(\&encode, { %$greys, meta => { icc => profile($space) } }, format => 'png'), encode($greys, format => 'png'), 'and riding along, it is left out, and a picture of greys is written with no colour');
    }

    # The shape of what is handed over. A wrong shape is a mistake whoever
    # made it: what rode along in a picture is held to it as well.
    my $shape = 'died: encode: meta is a hash of exif, icc, xmp and text';
    for my $bad ('words', 1, [ 1 ], \'x') {
        is(said(\&encode, $colours, format => 'png', meta => $bad), $shape, 'not a meta: ' . (ref $bad || "'$bad'"));
        is(said(\&encode, { %$colours, meta => $bad }, format => 'png'), $shape, 'in a picture either');
    }
    my $pieces = 'died: encode: text is a list of hashes, each with its text';
    for my $bad ('words', {}, [ 'words' ], [ [] ], [ {} ], [ { keyword => 'Title' } ], [ { text => undef } ], [ { text => 'x' }, undef ]) {
        is(said(\&encode, $colours, format => 'png', meta => { text => $bad }), $pieces, 'not a text');
        is(said(\&encode, { %$colours, meta => { text => $bad } }, format => 'bmp'), $pieces, 'in a picture either, and whatever the kind');
    }
    is(said(\&encode, $colours, format => 'png', meta => { text => [ map { { text => $_ } } 1 .. 1025 ] }), 'died: encode: text is no more than 1024 pieces', 'text is no more than 1024 pieces');
    ok(said(\&encode, $colours, format => 'png', meta => { text => [ map { { text => $_ } } 1 .. 1024 ] }) !~ /\Adied/, 'and 1024 are written');
    is(said(\&encode, $colours, format => 'png', meta => { exif => [ 1 ] }), 'died: a reference is not bytes', 'a thing that is a reference is not bytes');
    like(said(\&encode, $colours, format => 'png', meta => { exif => "\x{263A}" }), qr/\Adied: Wide character /, 'nor is one with a character above 255');
    like(said(\&encode, $colours, format => 'png', meta => { text => [ { text => "\x{263A}" } ] }), qr/\Adied: Wide character /, 'in text either: what has characters is encoded by the caller first');
    is(said(\&encode, $colours, format => 'png', meta => { note => 'anything', exif => $block, turned => 6 }), said(\&encode, $colours, format => 'png', meta => { exif => $block }),
        'a name in it that is none of the four is not looked at');
    is(said(\&encode, $colours, format => 'png', meta => { text => [ { text => 'x', note => [ 1 ] } ] }), said(\&encode, $colours, format => 'png', meta => { text => [ { text => 'x' } ] }),
        'nor is one in a piece of text');
}

# ---- a picture that says nothing ---------------------------------------------------------------

{
    my @differ;
    for my $picture ([ colours => $colours ], [ greys => $greys ], [ clear => $clear ], [ ghost => $ghost ]) {
        my ($name, $is) = @$picture;
        for my $kind (@KINDS) {
            my $alone = encode($is, format => $kind);
            my %ways  = (
                'a meta of nothing in the picture' => [ { %$is, meta => {} } ],
                'a meta of undef in the picture'   => [ { %$is, meta => undef } ],
                'a meta of nothing by name'        => [ $is, meta => {} ],
                'things that are each nothing'     => [ $is, meta => { exif => '', icc => '', xmp => '', text => [] } ],
                'nothing by name over something'   => [ { %$is, meta => \%all }, meta => {} ],
            );
            push @differ, map { "$name as a $kind with $_" } grep { my ($first, @rest) = @{ $ways{$_} }; encode($first, format => $kind, @rest) ne $alone } sort keys %ways;
        }
    }
    is_deeply(\@differ, [], 'a picture that says nothing, said in each of five ways, is written in each kind as the very bytes its pixels alone are written as');
    my $twice = encode($colours, format => 'png', meta => \%all);
    is(encode($colours, format => 'png', meta => \%all), $twice, 'and one that says something is the same bytes every time');
}

# ---- encode_file ------------------------------------------------------------------------------------

{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    for my $kind (qw(png jpeg gif webp)) {
        my $path = "$dir/said.$kind";
        encode_file($path, $colours, meta => \%all, ($kind eq 'gif' ? (meta => { %all, exif => undef }) : $kind eq 'webp' ? (meta => { %all, text => undef }) : ()));
        is(slurp($path), encode($colours, format => $kind, meta => { %all, ($kind eq 'gif' ? (exif => undef) : $kind eq 'webp' ? (text => undef) : ()) }),
            "encode_file writes a $kind that says what encode's says");
        encode_file($path, { %$colours, meta => \%all });
        is(slurp($path), encode({ %$colours, meta => \%all }, format => $kind), 'and what rides along in a picture as encode does');
    }
    is(said(\&encode_file, "$dir/said.bmp", $colours, meta => { exif => $block }), 'died: encode_file: a bmp has no use for exif', 'its refusals are said in its own name');
    ok(!-e "$dir/said.bmp", 'and nothing is made where one was refused');
    is(said(\&encode_file, "$dir/said.png", $colours, meta => 'words'), 'died: encode_file: meta is a hash of exif, icc, xmp and text', 'of the shape of it as well');
}

# ---- memory that runs out ---------------------------------------------------------------------------

{
    my $no_memory = qr/\Adied: more pixels than were allowed, or no memory for them/;
    my (@wrong, @held, $ran_out);
    for my $kind (qw(png jpeg gif webp)) {
        my @with = (format => $kind, meta => { %all, ($kind eq 'gif' ? (exif => undef) : $kind eq 'webp' ? (text => undef) : ()) });
        Image::Pixels::_allocator_hook(-1);
        my $whole = encode($clear, @with);
        my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
        Image::Pixels::_allocator_restore();
        push @held, "$kind written whole: $live" if $live != 0;
        for my $room (0 .. $calls - 1) {
            Image::Pixels::_allocator_hook($room);
            my $got  = said(\&encode, $clear, @with);
            my $left = Image::Pixels::_allocator_live();
            Image::Pixels::_allocator_restore();
            $ran_out++;
            push @wrong, "$kind after $room: " . substr($got, 0, 60) unless $got =~ $no_memory;
            push @held, "$kind after $room: $left" if $left != 0;
        }
        Image::Pixels::_allocator_hook($calls);
        my $again = said(\&encode, $clear, @with);
        Image::Pixels::_allocator_restore();
        push @wrong, "$kind with memory for all $calls" if $again ne $whole;
    }
    is_deeply(\@wrong, [], "a picture that says all a kind can hold, written in each of four kinds with memory that ran out $ran_out times, is answered each time that there was none");
    is_deeply(\@held, [], 'and each time nothing is left held');
    cmp_ok($ran_out, '>=', 20, 'which is often enough to have been tried');
}

is(Image::Pixels::_allocator_live(), 0, 'and when all of it is done, nothing of this module\'s is still held');

done_testing;
