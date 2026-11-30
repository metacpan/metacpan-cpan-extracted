#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use Image::Pixels qw(decode);

# The second set of pictures, t/data/pixels. Its list gives a digest of the
# pixels of every file in it. No digest there is this dist's word alone: each
# was held to a decoder from somewhere else when the set was built, and
# tools/pixel-corpus.pl says which. t/20-decode.t reads the first set. Here
# every picture of the second is drawn to its digest, cut short, damaged and
# held to the most pixels allowed, and then a picture of each kind is changed
# by hand in each way that kind has of being no picture.

# A decoder that never came back would stop the whole run.
eval { alarm 600 };

my $dir = 't/data/pixels';
my ($not_one, $too_large) = ('no picture', 'too many pixels');

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# The pixels themselves: width, height and four bytes a pixel, or nothing.
sub pixels {
    my $got = eval { decode(@_) } or return;
    return @{$got}{qw(width height rgba)};
}

# What a file is drawn as: its width, height and a digest of its pixels. Or
# that it is no picture, or too many pixels for the most that were allowed.
sub drawn {
    my ($bytes, @most) = @_;
    my $got;
    unless (eval { $got = decode($bytes, @most ? (most => $most[0]) : ()); 1 }) {
        return $@ =~ /\Amore pixels than were allowed, or no memory for them at / ? $too_large : "croaked: $@";
    }
    return $not_one unless defined $got;
    return 'a picture with pixels of the wrong length' if length($got->{rgba}) != $got->{width} * $got->{height} * 4;
    return join ' ', $got->{width}, $got->{height}, Digest::SHA::sha256_hex($got->{rgba});
}

# The same numbers on every perl. The product is made in two halves, so that
# no part of it is longer than a perl with integers of 32 bits holds exactly,
# and it is kept to 31 bits by a remainder and never by a mask.
my $state = 20261129;
sub rnd {
    my ($high, $low) = ($state >> 16, $state & 0xFFFF);
    $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
    return ($state >> 8) % $_[0];
}

# ---- the corpus --------------------------------------------------------- #

my (@files, %kinds);
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        chomp $line;
        next if $line =~ /^#/ || $line eq '';
        my ($name, $format, $verdict, $width, $height, $digest, $how) = split / /, $line;
        push @files, { name => $name, format => $format, drawn => $verdict eq 'drawn', want => join(' ', $width // 0, $height // 0, $digest // '-'),
                       bytes => slurp("$dir/$name"), how => $how // 'nothing' };
        $kinds{$format}{$verdict}++;
    }
}
cmp_ok(scalar @files, '>=', 180, 'the second set is here: ' . scalar(@files) . ' files');
is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'and holds pictures of the five kinds');
is(scalar(grep { !-e "$dir/$_->{name}" } @files), 0, 'every file its list names is there');
{
    opendir my $d, $dir or die "cannot read $dir: $!";
    my %named = map { $_->{name} => 1 } @files;
    is(join(' ', grep { !/\A\.\.?\z/ && $_ ne 'manifest.txt' && !$named{$_} } readdir $d), '', 'and nothing is there that it does not name');
}

for my $f (@files) {
    if ($f->{drawn}) {
        is(drawn($f->{bytes}), $f->{want}, "$f->{name}: its size and its pixels");
    } else {
        is(drawn($f->{bytes}), $not_one, "$f->{name} is not drawn, and nothing of it comes back");
    }
}

# ---- a file that is not all there --------------------------------------- #

# A file cut short is refused, or it is one whose missing end held nothing
# of the picture and it is drawn as the whole file is. It is never drawn as
# something else. Every length is tried for a short file, and for a long one
# the lengths near its two ends and some between, unless RELEASE_TESTING asks
# for all of them.
{
    my %tried;
    for my $f (grep { $_->{drawn} } @files) {
        my $len = length $f->{bytes};
        my @lengths = ($ENV{RELEASE_TESTING} || $len <= 400) ? (0 .. $len - 1)
                    : (0 .. 63, (map { 64 + int(($len - 128) * $_ / 64) } 0 .. 63), $len - 64 .. $len - 1);
        my (@wrong, $refused, $same);
        for my $n (@lengths) {
            my $got = drawn(substr $f->{bytes}, 0, $n);
            if ($got eq $not_one)      { $refused++ }
            elsif ($got eq $f->{want}) { $same++ }
            else                       { push @wrong, "$n bytes: $got" }
        }
        is("@wrong[0 .. ($#wrong > 2 ? 2 : $#wrong)]", '', "$f->{name} cut short is refused or is the same picture")
            or diag(scalar(@wrong) . ' lengths were drawn as something else');
        $tried{ $f->{format} }{refused} += $refused // 0;
        $tried{ $f->{format} }{same}    += $same // 0;
    }
    note(join ', ', map { "$_: $tried{$_}{refused} refused and $tried{$_}{same} the same picture" } sort keys %tried);
    cmp_ok($tried{$_}{refused}, '>', 100, "a $_ cut short is refused, time and again") for sort keys %tried;
    is($tried{$_}{same}, 0, "and a $_ cut short is never drawn: its length and its end are both in the file") for qw(png webp);
}

# ---- a file that is damaged ---------------------------------------------- #

# A byte changed anywhere. What comes back is a refusal or a picture, and a
# picture has the pixels its size says. The run that looks for a read or a
# write out of bounds is the harness, built with a sanitizer, which reads
# this set as it reads the first.
{
    my %seen;
    for my $f (grep { $_->{drawn} } @files) {
        for (1 .. 24) {
            my $damaged = $f->{bytes};
            my $at = rnd(2) ? rnd(length $damaged) : rnd(length($damaged) < 96 ? length $damaged : 96);
            substr($damaged, $at, 1) = chr(ord(substr $damaged, $at, 1) ^ (1 << rnd(8)));
            my $got = drawn($damaged);
            my $kind = $got eq $not_one || $got eq $too_large ? 'refused' : $got =~ /\A\d+ \d+ [0-9a-f]{64}\z/ ? 'drawn' : "odd: $got";
            $seen{ $f->{format} }{$kind}++;
        }
    }
    for my $format (sort keys %seen) {
        is(join(' ', sort grep { !/\A(?:refused|drawn)\z/ } keys %{ $seen{$format} }), '', "a damaged $format is refused or is drawn whole")
            and note("$format: $seen{$format}{refused} refused, $seen{$format}{drawn} drawn");
        cmp_ok($seen{$format}{refused} // 0, '>', 0, "and some damage to a $format is refused");
    }
}

# ---- no more pixels than were allowed ------------------------------------ #

for my $format (sort keys %kinds) {
    my ($f) = grep { $_->{drawn} && $_->{format} eq $format && $_->{want} !~ /\A1 1 / } @files;
    my ($w, $h) = split ' ', $f->{want};
    is(drawn($f->{bytes}, $w * $h), $f->{want}, "$f->{name} is drawn when its $w by $h pixels are the most allowed");
    is(drawn($f->{bytes}, $w * $h - 1), $too_large, 'and is too large when one fewer is');
    is(drawn($f->{bytes}, 0), $too_large, 'and when none are');
}

# ---- what is not a picture ----------------------------------------------- #

{
    my %not = (
        'nothing'                            => '',
        'one byte'                           => 'B',
        'text'                               => "a picture this is not\n",
        'the two letters a BMP begins with'  => 'BM',
        'the eight bytes a PNG begins with'  => "\x89PNG\r\n\x1a\n",
        'the six a GIF begins with'          => 'GIF89a',
        'the three a JPEG begins with'       => "\xFF\xD8\xFF",
        'the twelve a WebP begins with'      => "RIFF\x04\0\0\0WEBP",
        'a WebP that says it holds nothing'  => "RIFF\0\0\0\0WEBP",
        'a thousand zero bytes'              => "\0" x 1000,
    );
    is(drawn($not{$_}), $not_one, "$_ is not a picture") for sort keys %not;
}

# ---- what each kind of file is refused for ------------------------------- #

my %by_name = map { $_->{name} => $_ } @files;
sub file { $by_name{ $_[0] } // die "no $_[0] in the corpus" }

# The same file with some of it changed: where, how many bytes, and to what.
sub changed {
    my ($name, $at, $len, $to) = @_;
    my $bytes = file($name)->{bytes};
    substr($bytes, $at, $len) = $to;
    return $bytes;
}

sub where {
    my ($name, $what, $from) = @_;
    my $at = index file($name)->{bytes}, $what, $from // 0;
    die "$name holds no " . unpack('H*', $what) if $at < 0;
    return $at;
}

# BMP: the header is fourteen bytes and then its own length, and the picture's
# measures are at fixed places in it.
{
    my $n = 'bmp-24.bmp';
    is(drawn(changed($n, 28, 2, pack 'v', 2)), $not_one, 'a BMP of two bits a pixel is not one');
    is(drawn(changed($n, 28, 2, pack 'v', 0)), $not_one, 'nor of none');
    is(drawn(changed($n, 30, 4, pack 'V', 4)), $not_one, 'nor one that holds a JPEG');
    is(drawn(changed($n, 30, 4, pack 'V', 1)), $not_one, 'nor one that says it is in runs at 24 bits');
    is(drawn(changed($n, 14, 4, pack 'V', 16)), $not_one, 'nor one with a header of a length there never was');
    is(drawn(changed($n, 18, 4, pack 'V', 0)), $not_one, 'nor one of no width');
    is(drawn(changed($n, 18, 4, pack 'V', 0x80000000)), $not_one, 'nor one whose width is under zero');
    is(drawn(changed($n, 22, 4, pack 'V', 0)), $not_one, 'nor one of no height');
    is(drawn(changed($n, 10, 4, pack 'V', 100000)), $not_one, 'nor one whose pixels begin past its end');
    is(drawn(changed($n, 22, 4, pack 'V', 8)), $not_one, 'nor one that says it has a row more than it has');
    is(drawn(changed('bmp-16-565.bmp', 54, 4, pack 'V', 0xF00F)), $not_one, 'a mask whose bits do not lie together is not a mask');
    is(drawn(changed('bmp-8.bmp', 46, 4, pack 'V', 257)), $not_one, 'a palette of 257 colours is not a palette');
    is(drawn(changed('bmp-8-runs.bmp', 22, 4, pack 'V', 4294967296 - 7)), $not_one, 'runs are never written from the top');
    my $runs = file('bmp-8-runs.bmp')->{bytes};
    is(drawn(substr($runs, 0, -2)), file('bmp-8-runs.bmp')->{want}, 'runs that have ended their last row need not say that they have ended');
    is(drawn(substr($runs, 0, -4)), $not_one, 'but runs that stop before the end of the last row are not all there');
    is(drawn($runs . 'more'), file('bmp-8-runs.bmp')->{want}, 'and what follows their end is not read');
}

# GIF: six bytes, seven of the screen, the colours, and then blocks. Where the
# first picture begins: past the colours of the screen and past every block
# that is not a picture.
sub gif_picture_at {
    my ($bytes) = @_;
    my $flags = ord substr $bytes, 10, 1;
    my $at = 13 + ($flags & 0x80 ? 3 * (2 << ($flags & 7)) : 0);
    while (substr($bytes, $at, 1) eq '!') {
        $at += 2;
        while (my $len = ord substr $bytes, $at, 1) { $at += 1 + $len }
        $at++;
    }
    die 'no picture in the GIF' if substr($bytes, $at, 1) ne ',';
    return $at;
}

{
    my $n = 'gif-plain.gif';
    my $bytes = file($n)->{bytes};
    my $at = gif_picture_at($bytes);
    is(drawn(changed($n, 6, 2, pack 'v', 0)), $not_one, 'a GIF whose screen has no width is not one');
    is(drawn(substr($bytes, 0, $at) . ';'), $not_one, 'nor one that ends before any picture');
    is(drawn(changed($n, $at, 1, '?')), $not_one, 'nor one with a block of a kind there is none of');
    my $flat = 'gif-flat.gif';
    my $image = gif_picture_at(file($flat)->{bytes});
    is(drawn(changed($flat, $image + 10, 1, chr 9)), $not_one, 'codes that start at nine bits are not codes');
    is(drawn(changed($flat, $image + 10, 1, chr 1)), $not_one, 'nor are codes that start at one');
    my ($w, $h, $rgba) = pixels(file('gif-inset.gif')->{bytes});
    is("$w $h", '40 30', 'a frame smaller than its screen is drawn on the whole screen');
    is(substr($rgba, 0, 4), "\0\0\0\0", 'and what it does not cover is clear');
    isnt(substr($rgba, (8 * 40 + 10) * 4 + 3, 1), "\0", 'and where it begins is not');
}

# PNG: eight bytes and then chunks, each a length, a name, that many bytes
# and a check of four.
{
    my $n = 'png-filter-0.png';
    my $bytes = file($n)->{bytes};
    is(drawn(changed($n, 24, 1, chr 3)), $not_one, 'a PNG of colour at three bits is not one');
    is(drawn(changed($n, 25, 1, chr 5)), $not_one, 'nor one of a kind of colour there is none of');
    is(drawn(changed($n, 26, 1, chr 1)), $not_one, 'nor one packed some other way');
    is(drawn(changed($n, 27, 1, chr 1)), $not_one, 'nor one filtered some other way');
    is(drawn(changed($n, 28, 1, chr 2)), $not_one, 'nor one interlaced some other way');
    is(drawn(changed($n, 16, 4, pack 'N', 0)), $not_one, 'nor one of no width');
    is(drawn(changed($n, 16, 4, pack 'N', 24)), $not_one, 'nor one whose pixels are not as many as its size says');
    is(drawn(changed($n, 12, 4, 'IHDX')), $not_one, 'nor one that does not begin with its header');
    is(drawn(changed($n, where($n, 'IDAT'), 4, 'iDAT')), $not_one, 'nor one with no pixels');
    is(drawn(changed($n, where($n, 'IEND'), 4, 'iEND')), $not_one, 'nor one that does not say it has ended');
    is(drawn(changed($n, where($n, 'IDAT') - 4, 4, pack 'N', 100000)), $not_one, 'nor one with a chunk longer than the file');
    is(drawn(changed($n, where($n, 'IDAT') + 4, 1, chr 0x79)), $not_one, 'nor one whose packed pixels do not begin as packed data does');
    is(drawn(changed($n, where($n, 'IEND') - 9, 1, 'x')), $not_one, 'nor one whose packed pixels fail their check');
    is(drawn(changed($n, where($n, 'IEND') - 8, 4, 'zzzz')), file($n)->{want}, 'the check at the end of a chunk is not looked at');
    my $palette = 'png-palette-d4.png';
    is(drawn(changed($palette, where($palette, 'PLTE') - 4, 4, pack 'N', 47)), $not_one, 'a palette that is not threes is not a palette');
    is(drawn(changed($palette, where($palette, 'PLTE'), 4, 'pLTE')), $not_one, 'a picture of a palette with no palette is not a picture');
    my $twelve = 'png-palette-twelve.png';
    my $short = file($twelve)->{bytes};
    my $at = where($twelve, 'PLTE');
    my $colours = unpack('N', substr $short, $at - 4, 4) / 3;
    cmp_ok($colours, '>', 3, "$twelve has a palette of $colours colours");
    substr($short, $at - 4, 4 + 4 + 3 * $colours + 4) = pack('N', 9) . 'PLTE' . substr($short, $at + 4, 9) . 'xxxx';
    is(drawn($short), $not_one, 'and cut to three, a pixel names a colour past its end, which is no picture');
    for my $filter (0 .. 4) {
        is((split ' ', file("png-filter-$filter.png")->{want})[2], (split ' ', file('png-filter-0.png')->{want})[2],
           "rows filtered the way numbered $filter are the same picture as rows not filtered");
    }
    is((split ' ', file($_)->{want})[2], (split ' ', file('png-filter-0.png')->{want})[2], "and so is $_") for qw(png-chunks.png png-stored.png png-fixed.png);
}

# JPEG: segments, each a marker and a length.
{
    my $n = 'jpeg-420.jpg';
    my $bytes = file($n)->{bytes};
    my $frame = where($n, "\xFF\xC0");
    is(drawn(changed($n, $frame + 4, 1, chr 12)), $not_one, 'a JPEG of twelve bits is not drawn');
    is(drawn(changed($n, $frame + 5, 2, pack 'n', 0)), $not_one, 'nor one of no height');
    is(drawn(changed($n, $frame + 9, 1, chr 5)), $not_one, 'nor one of five parts');
    is(drawn(changed($n, $frame + 11, 1, chr 0x51)), $not_one, 'nor one with a part sampled five times');
    is(drawn(changed($n, $frame + 1, 1, "\xC9")), $not_one, 'nor one coded arithmetically');
    is(drawn(changed($n, $frame + 1, 1, "\xC3")), $not_one, 'nor a lossless one');
    is(drawn(changed($n, where($n, "\xFF\xDB") + 1, 1, "\xFE")), $not_one, 'nor one with no table to scale its numbers by');
    is(drawn(changed($n, where($n, "\xFF\xC4") + 1, 1, "\xFE")), $not_one, 'nor one with no codes to read its numbers by');
    is(drawn(changed($n, where($n, "\xFF\xDA") + 1, 1, "\xFE")), $not_one, 'nor one with no scan');
    is(drawn(substr($bytes, 0, $frame) . substr($bytes, $frame, 2 + unpack 'n', substr $bytes, $frame + 2, 2) . substr($bytes, $frame)), $not_one,
       'nor one that says twice what size it is');
    is(substr($bytes, -2), "\xFF\xD9", 'a JPEG ends with a marker that says so');
    is(drawn(substr $bytes, 0, -2), file($n)->{want}, 'one written in one pass that does not say it has ended is still the picture');
    my $passes = file('jpeg-progressive.jpg')->{bytes};
    is(drawn(substr $passes, 0, -2), $not_one, 'and one written in passes must say it has ended: nothing else says the last pass has come');
    my $second = index $passes, "\xFF\xDA", index($passes, "\xFF\xDA") + 2;
    cmp_ok($second, '>', 0, 'such a file has more than one scan');
    my $first_pass = drawn(substr($passes, 0, $second) . "\xFF\xD9");
    like($first_pass, qr/\A61 43 [0-9a-f]{64}\z/, 'a file that ends after its first pass, and says so, is a picture');
    isnt($first_pass, file('jpeg-progressive.jpg')->{want}, 'and a coarser one');
    is(drawn(file('jpeg-inks-ycck.jpg')->{bytes}) eq drawn(file('jpeg-inks-cmyk.jpg')->{bytes}) ? 'the same' : 'different', 'different',
       'four inks written as light and colour, read as four inks, are another picture');
    is(drawn(file('jpeg-inks-cmyk.jpg')->{bytes}), drawn(file('jpeg-inks-unmarked.jpg')->{bytes}), 'and four inks with no mark are read as four inks with one');
}

# WebP: a file of chunks, with one of two kinds of picture in it.
{
    my $lossy = 'webp-lossy-scene.webp';
    my $bytes = file($lossy)->{bytes};
    is(drawn(changed($lossy, 4, 4, pack 'V', length($bytes) - 7)), $not_one, 'a WebP that says it is longer than it is is not all there');
    is(drawn(changed($lossy, 4, 4, pack 'V', length($bytes) - 12)), $not_one, 'nor is one that says it ends before its picture does');
    is(drawn($bytes . 'and more'), file($lossy)->{want}, 'what follows the length a WebP gives is not part of it');
    is(drawn(changed($lossy, 12, 4, 'VP9 ')), $not_one, 'a WebP that begins with some other chunk is not one');
    is(drawn(changed($lossy, 20, 1, chr(ord(substr $bytes, 20, 1) | 1))), $not_one, 'a frame that is not a key frame is not a picture');
    is(drawn(changed($lossy, 20, 1, chr(ord(substr $bytes, 20, 1) & ~0x10))), $not_one, 'nor is a frame that is not shown');
    is(drawn(changed($lossy, 20, 1, chr(ord(substr $bytes, 20, 1) | 0x08))), $not_one, 'nor one of a profile there is none of');
    is(drawn(changed($lossy, 23, 1, "\x9c")), $not_one, 'nor one without the three bytes a key frame begins with');
    is(drawn(changed($lossy, 26, 2, pack 'v', 0)), $not_one, 'nor one of no width');
    is(drawn(changed($lossy, 20, 3, pack 'C3', 0xF0, 0xFF, 0xFF)), $not_one, 'nor one whose first part is longer than the file');
    is(drawn(changed($lossy, 30, 1, "\xFF")), $not_one, 'nor one whose first part begins as nothing an encoder writes does');

    my $lossless = 'webp-lossless-scene.webp';
    my $ll = file($lossless)->{bytes};
    is(drawn(changed($lossless, 20, 1, "\x2e")), $not_one, 'a lossless picture that does not begin with its one byte is not one');
    is(drawn(changed($lossless, 24, 1, chr(ord(substr $ll, 24, 1) | 0x20))), $not_one, 'nor is one of a version there is none of');

    my $solid = 'webp-alpha-bare.webp';
    my $alpha = where($solid, 'ALPH');
    is(drawn(changed($solid, $alpha + 8, 1, chr 2)), $not_one, 'how solid a picture is, packed in a way there is none of, is not read');
    is(drawn(changed($solid, $alpha + 8, 1, chr 0xC0)), file($solid)->{want}, 'the bits that say nothing of how it is packed are not looked at');
    isnt(drawn(changed($solid, $alpha + 8, 1, chr 4)), file($solid)->{want}, 'and the way it is filtered is');
    my $canvas = where($solid, 'VP8X');
    is(drawn(changed($solid, $canvas + 12, 3, pack 'v C', 40, 0)), $not_one, 'a picture that is not the size of its canvas is not on it');
    my ($sw, $sh, $with) = pixels(file($solid)->{bytes});
    my (undef, undef, $without) = pixels(changed($solid, $alpha, 4, 'ALPh'));
    (my $all_solid = $with) =~ s/(...)./$1\xFF/gs;
    isnt($with, $all_solid, "$solid has pixels that are not wholly solid");
    is($without, $all_solid, 'with that chunk given a name that is not known, it is passed over and every pixel is solid');

    my $moving = 'webp-moving-inset.webp';
    my $frame = where($moving, 'ANMF');
    is((split ' ', file($moving)->{want})[0], 61, 'a WebP that moves is its first frame, on the whole canvas');
    is(drawn(changed($moving, $frame + 8, 3, pack 'v C', 30, 0)), $not_one, 'a frame that runs off its canvas is not on it');
    is(drawn(changed($moving, $frame + 14, 3, pack 'v C', 3, 0)), $not_one, 'nor is a frame that is not the size its own chunk says');
    is(drawn(changed($moving, $frame + 24, 4, 'JUNK')), $not_one, 'and a frame with something else where its picture should be has none');
    is(drawn(changed($moving, $frame, 4, 'ANMf')), file('webp-lossy-scene.webp')->{want},
       'with its first frame given a name that is not known, the first frame is the next one, which covers the canvas');

    for my $pair ([ 'webp-crafted-level-held.webp', 'a level over the most there is' ], [ 'webp-crafted-segments-unsaid.webp', 'segments whose strengths are not given' ]) {
        is(file($pair->[0])->{how}, 'twin', "$pair->[1]: read as the RFC reads it, which the list says is not how libwebp does, so the pixels are a twin's");
    }
}

done_testing;
