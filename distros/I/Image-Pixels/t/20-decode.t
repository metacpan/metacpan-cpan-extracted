#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Digest::SHA ();
use Image::Pixels qw(decode decode_file);

# Every picture of t/data/pictures, held to manifest.txt: a picture the list
# says is drawn must come out of its kind, at its size and with the digest of
# its pixels, from its bytes and from its file alike, and one it says is
# refused must be refused as no picture. No digest in the list came from this
# dist. tools/picture-oracle.pl made the pictures and says in its own head
# where the pixels behind each digest were read from.

# A decoder that never came back would stop the whole run. The clock is the
# wall's, and generous: all of this is over in a second where it works.
eval { alarm 600 };

my $dir = 't/data/pictures';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;

# What a call gives, in a line: its kind, its sides, how many bytes of pixels
# and their digest. Or undef, said so, or the words it croaked with.
sub said {
    my ($code, @given) = @_;
    my $got;
    return $@ unless eval { $got = $code->(@given); 1 };
    return 'undef' unless defined $got;
    return 'not a hash' unless ref $got eq 'HASH' && join(' ', sort keys %$got) eq 'format height meta rgba width';
    return join ' ', @{$got}{qw(format width height)}, length $got->{rgba}, Digest::SHA::sha256_hex($got->{rgba});
}

my (@pictures, %of, %kinds, %readers);
open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
while (my $line = <$list>) {
    next if $line =~ /^#/;
    chomp $line;
    my ($name, $kind, $verdict, $wide, $high, $digest, $how) = split / /, $line;
    my $picture = { name => $name, kind => $kind, verdict => $verdict, wide => $wide, high => $high,
                    digest => $digest, how => $how, bytes => slurp("$dir/$name") };
    push @pictures, $picture;
    $of{$name} = $picture;
    $kinds{$kind}{$verdict}++;
    $readers{ $how =~ /\A(\w+)/ ? $1 : 'none' }++ if defined $how;
}
close $list;

cmp_ok(scalar @pictures, '>=', 200, 'there are two hundred pictures and more');
is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'of the five kinds');
cmp_ok($kinds{$_}{drawn} // 0, '>=', 20, "at least twenty of them are $_ that is drawn") for sort keys %kinds;
cmp_ok(scalar(grep { $_->{verdict} eq 'refused' } @pictures), '>=', 6, 'and six or more are refused');
is(join(' ', sort keys %readers), 'djpeg dwebp magick twin written', 'the pixels were read by three programs from outside, from a twin, or from what was written');

# ---- drawn, and refused ---------------------------------------------------- #

for my $picture (@pictures) {
    my ($name, $bytes) = @$picture{qw(name bytes)};
    if ($picture->{verdict} eq 'refused') {
        is(said(\&decode, $bytes), 'undef', "$name is not a picture that is drawn");
        is(said(\&decode_file, "$dir/$name"), 'undef', 'nor is its file');
        next;
    }
    my $count = $picture->{wide} * $picture->{high};
    my $want  = join ' ', $picture->{kind}, $picture->{wide}, $picture->{high}, $count * 4, $picture->{digest};
    is(said(\&decode, $bytes), $want, "$name is a $picture->{kind} with the pixels that $picture->{how} gives");
    is(said(\&decode_file, "$dir/$name"), $want, 'and so is its file');
    is(said(\&decode, $bytes, most => $count), $want, "$name is drawn when exactly its $count pixels are allowed");
    like(said(\&decode, $bytes, most => $count - 1), $too_many, 'and is too many when one fewer is');
    like(said(\&decode_file, "$dir/$name", most => $count - 1), $too_many, 'from its file as well');
}

# ---- a header that claims more than may be had ------------------------------ #

# Each of these is a small picture whose header has been made to say that it
# is 65535 by 65535, or as near as its kind can say. None may be drawn, and
# none may be so much as begun: the claim is refused before memory for it is
# asked for.
{
    my %claims;

    $claims{'a PNG'} = $of{'png-rgb-8.png'}{bytes};
    substr($claims{'a PNG'}, 16, 8) = pack 'N N', 65535, 65535;

    $claims{'a GIF, of its screen'} = $of{'gif-plain.gif'}{bytes};
    substr($claims{'a GIF, of its screen'}, 6, 4) = pack 'v v', 65535, 65535;

    $claims{'a BMP'} = $of{'bmp-header-40.bmp'}{bytes};
    substr($claims{'a BMP'}, 18, 8) = pack 'V V', 65535, 65535;

    $claims{'a JPEG'} = $of{'jpeg-plain.jpg'}{bytes};
    my $frame = index $claims{'a JPEG'}, "\xFF\xC0";
    substr($claims{'a JPEG'}, $frame + 5, 4) = pack 'n n', 65535, 65535;

    # 14 bits for each side is all that either kind of WebP has.
    $claims{'a lossless WebP'} = $of{'webp-lossless-one.webp'}{bytes};
    my $sides = unpack 'V', substr $claims{'a lossless WebP'}, 21, 4;
    substr($claims{'a lossless WebP'}, 21, 4) = pack 'V', ($sides & 0xF0000000) | (16383 << 14) | 16383;

    $claims{'a lossy WebP'} = $of{'webp-lossy-1x1.webp'}{bytes};
    substr($claims{'a lossy WebP'}, 26, 4) = pack 'v v', 16383, 16383;

    is(substr($of{'webp-lossless-one.webp'}{bytes}, 12, 4) . substr($of{'webp-lossy-1x1.webp'}{bytes}, 12, 4) . substr($of{'jpeg-plain.jpg'}{bytes}, $frame, 2),
       "VP8LVP8 \xFF\xC0", 'the headers are where they were looked for');
    for my $what (sort keys %claims) {
        Image::Pixels::_allocator_hook(-1);
        my $got = said(\&decode, $claims{$what});
        my $live = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        like($got, $too_many, "$what that claims more pixels than may be had is refused for that, in words");
        is($live, 0, 'and leaves nothing held');

        # The same claim with leave for it all is another matter, and is
        # not tried: it would be asked for. What is tried is that the claim
        # is what info reads, so that a caller can know it before asking.
        my $about = Image::Pixels::info($claims{$what});
        cmp_ok($about ? $about->{width} * $about->{height} : 0, '>', 67_108_864, 'and info says beforehand that it is more than is allowed');
    }

    # The long form of a WebP gives its canvas 24 bits a side. A picture
    # that does not move and is not the size of its canvas is no picture.
    my $canvas = $of{'webp-long-lossless.webp'}{bytes};
    is(substr($canvas, 12, 4), 'VP8X', 'the long form begins with its canvas');
    substr($canvas, 24, 6) = "\xFF" x 6;
    my $got = said(\&decode, $canvas);
    ok($got eq 'undef' || $got =~ $too_many, 'a WebP whose canvas is as large as one can be said to be is not drawn')
        or diag "it answered: $got";
}

# ---- the screen of a GIF and the canvas of a WebP --------------------------- #

# A picture smaller than the screen or the canvas it lies on comes out the
# size of the screen or the canvas, clear where it does not lie.
{
    my %lies = (
        'gif-small.gif'         => [ 19, 11, 6, 3, 7, 5 ],
        'gif-corner.gif'        => [ 19, 11, 15, 8, 4, 3 ],
        'gif-overhang.gif'      => [ 8, 6, 4, 3, 4, 3 ],
        'webp-moving.webp'      => [ 23, 17, 4, 2, 9, 5 ],
        'webp-moving-lossy.webp' => [ 23, 17, 12, 10, 10, 6 ],
    );
    for my $name (sort keys %lies) {
        my ($wide, $high, $left, $top, $w, $h) = @{ $lies{$name} };
        my $got = decode($of{$name}{bytes});
        is("$got->{width} by $got->{height}", "$wide by $high", "$name comes out the size of what it lies on");
        my ($outside, $inside) = (0, 0);
        for my $y (0 .. $high - 1) {
            for my $x (0 .. $wide - 1) {
                my $pixel = substr $got->{rgba}, 4 * ($y * $wide + $x), 4;
                my $within = $x >= $left && $x < $left + $w && $y >= $top && $y < $top + $h;
                $outside++ if !$within && $pixel ne "\0\0\0\0";
                $inside++  if $within && $pixel ne "\0\0\0\0";
            }
        }
        is($outside, 0, 'and is clear all round the picture');
        cmp_ok($inside, '>', $w * $h / 2, 'which is where it was put');
    }
}

# ---- what a caller is given is the caller's ---------------------------------- #

{
    my $bytes  = $of{'png-rgb-8.png'}{bytes};
    my $first  = decode($bytes);
    my $second = decode($bytes);
    isnt($first, $second, 'two readings of one picture are two hashes');
    my $kept = $second->{rgba};
    substr($first->{rgba}, 0, 4) = "\x01\x02\x03\x04";
    $first->{rgba} .= 'more';
    $first->{width} = 0;
    is($second->{rgba}, $kept, 'and what is done to the one is not done to the other');
    is_deeply(decode($bytes), $second, 'nor to the next');
    ok(!utf8::is_utf8($second->{rgba}) && !ref $second->{rgba}, 'the pixels are a plain string of bytes');
    ok($second->{width} == 0 + $second->{width} && $second->{width} !~ /\D/, 'and the sides are whole numbers');
}

done_testing;
