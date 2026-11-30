#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Math::BigInt;
use Image::Pixels qw(decode decode_file encode encode_file);

# A BMP as it is written. Nothing in one is packed, and the writer has no
# choice to make but between its two forms. So the whole file can be made a
# second time from the rules, and it is: every file written here is held,
# byte for byte, to one made in this file from the pixels. Each is also read
# back, and every size its headers give is held to what is there.

eval { alarm 600 };

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};

# What a call gives, or the words it died with, less where it died.
sub said {
    my ($code, @given) = @_;
    my @got;
    unless (eval { @got = $code->(@given); 1 }) {
        (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
        return $why;
    }
    return join ' ', 'gave', map { defined $_ ? unpack 'H*', $_ : 'undef' } @got;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub names_in {
    my ($in) = @_;
    opendir my $all, $in or die "cannot read $in: $!";
    my @names = sort grep { !/\A\.\.?\z/ } readdir $all;
    closedir $all;
    return "@names";
}

# A picture of so many pixels a side. Each pixel has a colour of its own,
# made from its number, and is as solid as the function it is given says.
sub picture {
    my ($wide, $high, $solid) = @_;
    $solid ||= sub { 255 };
    return { width => $wide, height => $high,
             rgba  => join '', map { pack 'C4', ($_ * 37 + 11) & 255, ($_ * 59 + 3) & 255, ($_ * 101 + 7) & 255, $solid->($_) } 0 .. $wide * $high - 1 };
}

# ---- the rules, worked out a second time -------------------------------------

sub all_solid { return !grep { $_ != 255 } unpack '(x3 C)*', $_[0] }

# The file the rules give for a picture. Every pixel solid: a header of 14
# bytes, one of 40, and three bytes a pixel, blue first, each row filled out
# to a multiple of four with noughts. Otherwise: a header of 108 with four
# masks and nothing else after them, and four bytes a pixel, how solid it is
# the fourth. Rows from the bottom.
sub made_again {
    my ($picture) = @_;
    my ($wide, $high, $rgba) = @$picture{qw(width height rgba)};
    my $solid = all_solid($rgba);
    my $rows  = '';
    for my $y (reverse 0 .. $high - 1) {
        my $row = join '', map { scalar(reverse substr $_, 0, 3) . ($solid ? '' : substr $_, 3, 1) } unpack '(a4)*', substr $rgba, 4 * $wide * $y, 4 * $wide;
        $rows .= $row . "\0" x (-length($row) % 4);
    }
    my $head = $solid ? 40 : 108;
    my $info = pack 'V V V v v V V V V V V', $head, $wide, $high, 1, $solid ? 24 : 32, $solid ? 0 : 3, length $rows, 0, 0, 0, 0;
    $info .= pack('V4', 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000) . "\0" x 52 unless $solid;
    return 'BM' . pack('V V V', 14 + $head + length $rows, 0, 14 + $head) . $info . $rows;
}

# What is wrong with a written file, read here number by number and held to
# the picture it was written from and to its own length.
sub complaints {
    my ($bmp, $picture) = @_;
    return 'is shorter than its headers' if length $bmp < 54;
    my @wrong;
    my ($mark, $size, $kept, $begin) = unpack 'a2 V V V', $bmp;
    my ($head, $wide, $high, $planes, $bits, $how, $pixels, $across, $down, $used, $needed) = unpack 'V V V v v V V V V V V', substr $bmp, 14, 40;
    my $solid = all_solid($picture->{rgba});
    push @wrong, "begins with $mark" if $mark ne 'BM';
    push @wrong, "says it is $size bytes and is " . length $bmp if $size != length $bmp;
    push @wrong, "keeps $kept in the four bytes that hold nothing" if $kept != 0;
    push @wrong, "has a header of $head, $bits bits and packing $how" if "$head $bits $how" ne ($solid ? '40 24 0' : '108 32 3');
    push @wrong, "says its pixels begin at $begin" if $begin != 14 + $head;
    push @wrong, "says it is $wide by $high" if $wide != $picture->{width} || $high != $picture->{height};
    push @wrong, "says it has $planes planes" if $planes != 1;
    my $row = 4 * int(($wide * $bits + 31) / 32);
    push @wrong, "says its pixels are $pixels bytes" if $pixels != $row * $high || $pixels != length($bmp) - $begin;
    push @wrong, 'gives a resolution or a count of colours' if $across || $down || $used || $needed;
    if ($head == 108 && length $bmp >= 122) {
        push @wrong, sprintf 'has the masks %08x %08x %08x %08x', unpack 'V4', substr $bmp, 54, 16
            if substr($bmp, 54, 16) ne pack 'V4', 0x00FF0000, 0x0000FF00, 0x000000FF, 0xFF000000;
        push @wrong, 'says something of its colours after the masks' if substr($bmp, 70, 52) =~ /[^\0]/;
    }
    if ($bits == 24 && $row > 3 * $wide && !@wrong) {
        my @filled = grep { substr($bmp, $begin + $row * $_ + 3 * $wide, $row - 3 * $wide) =~ /[^\0]/ } 0 .. $high - 1;
        push @wrong, "fills out rows @filled with what is not nought" if @filled;
    }
    push @wrong, 'is not the file the rules give, made here a second time' if $bmp ne made_again($picture);
    my $back = decode($bmp);
    push @wrong, 'is not drawn as the picture it was written from'
        unless $back && $back->{format} eq 'bmp' && $back->{width} == $picture->{width} && $back->{height} == $picture->{height} && $back->{rgba} eq $picture->{rgba};
    return @wrong;
}

# Which of the two forms a file is in: the bits of a pixel.
sub bits_of { return unpack 'v', substr $_[0], 28, 2 }

# ---- what it gives -------------------------------------------------------------

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
{
    my $bmp = encode($small, format => 'bmp');
    is(substr($bmp, 0, 2), 'BM', 'a picture is written as bytes that begin as a BMP does');
    ok(!utf8::is_utf8($bmp), 'and they are plain bytes');
    is_deeply(decode($bmp), { %$small, format => 'bmp' }, 'which decode draws as the picture that was written, its sides and every pixel, and calls a BMP');
    is(encode($small, format => 'bmp'), $bmp, 'written again, it is the same bytes');
    my @all = encode($small, format => 'bmp');
    is(scalar @all, 1, 'the bytes are all that is answered');
    is_deeply([ complaints($bmp, $small) ], [], 'and they are the file the rules give, with every size in it the size that is there');
}

# ---- every picture that is drawn ----------------------------------------------

{
    my (%forms, %kinds);
    for my $set ([ pictures => 200 ], [ pixels => 170 ]) {
        my ($name, $least) = @$set;
        my $dir = "t/data/$name";
        open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
        my (@wrong, $drawn);
        while (my $line = <$list>) {
            next if $line =~ /^#/;
            my ($file, $kind, $verdict) = split ' ', $line;
            next unless defined $verdict && $verdict eq 'drawn';
            my $picture = decode_file("$dir/$file") or die "$dir/$file is not drawn";
            my $bmp = encode($picture, format => 'bmp');
            push @wrong, map { "$file $_" } complaints($bmp, $picture);
            $forms{ bits_of($bmp) }++;
            $kinds{$kind}++;
            $drawn++;
        }
        close $list;
        is_deeply(\@wrong, [], "each of the $drawn pictures of t/data/$name that are drawn is written as a BMP that is the file the rules give, and is drawn again as the same pixels");
        cmp_ok($drawn, '>=', $least, 'which is all of them');
    }
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'they had been read from files of all five kinds');
    is(join(' ', sort { $a <=> $b } keys %forms), '24 32', 'and both forms were written');
    cmp_ok($forms{24}, '>=', 100, "$forms{24} of them had every pixel solid, and have 24 bits a pixel");
    cmp_ok($forms{32}, '>=', 30, "$forms{32} had a pixel that was not, and have 32");
}

# ---- which form ----------------------------------------------------------------

{
    my $solid = picture(6, 4);
    my $plain = encode($solid, format => 'bmp');
    is(join(' ', unpack('V', substr $plain, 14, 4), bits_of($plain), length $plain), '40 24 134',
        'a picture of 6 by 4 with every pixel solid has the header of 40 bytes and 24 bits a pixel, in 134 bytes');
    is_deeply([ complaints($plain, $solid) ], [], 'and is the file the rules give');

    # One pixel that is a little less than solid, at each place in turn: the
    # first, the last and every one between.
    my (@not_masked, @wrong);
    for my $place (0 .. 23) {
        my $nearly = { %$solid };
        substr($nearly->{rgba}, 4 * $place + 3, 1) = chr 254;
        my $bmp = encode($nearly, format => 'bmp');
        push @not_masked, $place if join(' ', unpack('V', substr $bmp, 14, 4), bits_of($bmp), unpack('V', substr $bmp, 30, 4), length $bmp) ne '108 32 3 218';
        push @wrong, map { "the pixel at $place: $_" } complaints($bmp, $nearly);
    }
    is_deeply(\@not_masked, [], 'with one pixel 254 solid, wherever in the picture it is, it has the header of 108 bytes, masks and 32 bits a pixel, in 218 bytes');
    is_deeply(\@wrong, [], 'and each of those is the file the rules give, with that pixel 254 solid when it is drawn again');

    my @degrees = grep { my $one = { %$solid }; substr($one->{rgba}, 4 * 9 + 3, 1) = chr $_; my $bmp = encode($one, format => 'bmp'); bits_of($bmp) != 32 || complaints($bmp, $one) } 0 .. 254;
    is_deeply(\@degrees, [], 'a pixel of any degree under 255 takes the second form, and comes back at that degree');

    my $clear = picture(5, 3, sub { 0 });
    is_deeply([ complaints(encode($clear, format => 'bmp'), $clear) ], [], 'a picture in which no pixel is solid at all keeps the colour of every one');
    my $every = { width => 256, height => 3, rgba => join '', map { my $n = $_; map { pack 'C4', $_, 255 - $_, ($_ * 3 + $n) & 255, $n ? ($n == 1 ? $_ : 255 - $_) : 255 } 0 .. 255 } 0 .. 2 };
    is_deeply([ complaints(encode($every, format => 'bmp'), $every) ], [], 'and every number a byte can be comes back from each of the four places in a pixel');
}

# ---- how a row is filled out ---------------------------------------------------

{
    # Three bytes a pixel, and a row is a multiple of four: a width of 1 is
    # filled out with one byte, 2 with two, 3 with three, 4 with none, and 5
    # with one again. The memory the file is made in comes full of a pattern
    # here, so a byte the writer left alone is not a nought by luck.
    my (@wrong, @rows);
    Image::Pixels::_allocator_hook(-1);
    for my $wide (1 .. 9) {
        for my $high (1 .. 3) {
            my $picture = picture($wide, $high);
            my $bmp = encode($picture, format => 'bmp');
            push @rows, (length($bmp) - 54) / $high if $high == 1;
            push @wrong, map { "$wide by $high at 24 bits $_" } complaints($bmp, $picture);
            $picture = picture($wide, $high, sub { $_[0] % 2 ? 255 : 77 });
            $bmp = encode($picture, format => 'bmp');
            push @wrong, map { "$wide by $high at 32 bits $_" } complaints($bmp, $picture);
            push @wrong, "$wide by $high at 32 bits is " . length($bmp) . ' bytes' if length $bmp != 122 + 4 * $wide * $high;
        }
    }
    my $live = Image::Pixels::_allocator_live();
    Image::Pixels::_allocator_restore();
    is("@rows", '4 8 12 12 16 20 24 24 28', 'at 24 bits a row of 1 to 9 pixels is 4, 8, 12, 12, 16, 20, 24, 24 and 28 bytes');
    is_deeply(\@wrong, [], 'pictures of 1 to 9 across and 1 to 3 down are each the file the rules give in both forms, with every row filled out with noughts and nothing else');
    is($live, 0, 'and nothing of the making is still held');
}

for my $size ([ 1, 1 ], [ 1, 1000 ], [ 1000, 1 ], [ 7, 5 ], [ 255, 2 ], [ 257, 3 ]) {
    my ($wide, $high) = @$size;
    my @wrong;
    for my $form ([ 24 => undef ], [ 32 => sub { ($_[0] * 7) & 255 } ]) {
        my $picture = picture($wide, $high, $form->[1]);
        my $bmp = encode($picture, format => 'bmp');
        push @wrong, "at $form->[0] bits it has " . bits_of($bmp) if bits_of($bmp) != $form->[0];
        push @wrong, map { "at $form->[0] bits it $_" } complaints($bmp, $picture);
    }
    is_deeply(\@wrong, [], "a picture of $wide by $high is written in each form");
}
is(length encode(picture(1, 1), format => 'bmp'), 58, 'the smallest BMP there is, one solid pixel, is 58 bytes');
is(length encode(picture(1, 1, sub { 0 }), format => 'bmp'), 126, 'and one pixel that is not solid is 126');

# ---- how long a file would be, from the sides alone ---------------------------

# The length the rules give, worked out here in numbers of any length: a row
# of three bytes a pixel filled out to a multiple of four, or of four bytes
# a pixel, times the rows, and the headers. undef where a side is 0 or the
# file would be longer than 4,294,967,295 bytes, which is the most its own
# header can say.
sub size_again {
    my ($wide, $high, $solid) = @_;
    return undef unless $wide && $high;
    my $row  = $solid ? Math::BigInt->new($wide)->bmul(3)->badd(3)->bdiv(4)->bmul(4) : Math::BigInt->new($wide)->bmul(4);
    my $size = $row->bmul($high)->badd($solid ? 54 : 122);
    return $size->bcmp(Math::BigInt->new('4294967295')) > 0 ? undef : $size->numify;
}
sub sizes { return join ' ', map { $_ // 'none' } @_ }

{
    is(sizes(Image::Pixels::_bmp_size(1, 1)), '58 126', 'a BMP of one pixel is 58 bytes in the one form and 126 in the other');
    is(sizes(Image::Pixels::_bmp_size(6, 4)), '134 218', 'and one of 6 by 4 is 134 and 218, as they were written above');
    is(sizes(Image::Pixels::_bmp_size(0, 5)), 'none none', 'no width is no BMP');
    is(sizes(Image::Pixels::_bmp_size(5, 0)), 'none none', 'nor is no height');
    is(sizes(Image::Pixels::_bmp_size(0, 0)), 'none none', 'nor is neither');

    # The longest row there is of each form, and the one that is a pixel
    # longer.
    is(sizes(Image::Pixels::_bmp_size(1431655746, 1)), '4294967294 none', 'a row of 1,431,655,746 solid pixels is the longest BMP there is, 4,294,967,294 bytes');
    is(sizes(Image::Pixels::_bmp_size(1431655747, 1)), 'none none', 'and a pixel more is too long for either form');
    is(sizes(Image::Pixels::_bmp_size(1073741793, 1)), '3221225434 4294967294', 'a row of 1,073,741,793 is the longest that fits in the second form');
    is(sizes(Image::Pixels::_bmp_size(1073741794, 1)), '3221225438 none', 'and a pixel more fits the first alone');
    is(sizes(Image::Pixels::_bmp_size(1, 1073741810)), '4294967294 none', 'a column of 1,073,741,810 solid pixels is as long a file as there is');
    is(sizes(Image::Pixels::_bmp_size(1, 1073741811)), 'none none', 'and a row more is too long, since a row of one pixel is four bytes in both forms');
    is(sizes(Image::Pixels::_bmp_size(1, 1073741793)), '4294967226 4294967294', 'a column of 1,073,741,793 is the longest in the second form');

    # A side over 2,147,483,647 is longer than a header can say, and is too
    # long a file in any picture there could be.
    my @taken = grep { sizes(Image::Pixels::_bmp_size(@$_)) ne 'none none' }
        [ 2147483648, 1 ], [ 1, 2147483648 ], [ 2147483647, 1 ], [ 1, 2147483647 ], [ 4294967295, 1 ], [ 1, 4294967295 ], [ 4294967295, 4294967295 ], [ 65536, 65536 ], [ 46341, 46341 ];
    is_deeply(\@taken, [], 'no side over 2,147,483,647 makes a BMP, nor do the longest sides that 32 bits can say, nor 65,536 by 65,536');

    # Where the line is, for many heights: the widest picture of that height
    # that the door will have, found by halving, and the one a pixel wider.
    my @off;
    for my $high (1, 2, 3, 4, 5, 7, 100, 1000, 4096, 46340, 65535, 65536, 1000000, 16777216, 1073741793, 1073741810) {
        for my $solid (1, 0) {
            my ($fits, $not) = (0, 4294967295);
            while ($not - $fits > 1) {
                my $try = $fits + int(($not - $fits) / 2);
                if (defined((Image::Pixels::_bmp_size($try, $high))[ $solid ? 0 : 1 ])) { $fits = $try } else { $not = $try }
            }
            my $form = $solid ? 'solid' : 'not solid';
            push @off, "$high rows, $form: the widest is $fits" unless defined size_again($fits, $high, $solid) || $fits == 0;
            push @off, "$high rows, $form: $not would fit too" if defined size_again($not, $high, $solid);
            push @off, "$high rows, $form: nothing fits" if $fits == 0 && defined size_again(1, $high, $solid);
        }
    }
    is_deeply(\@off, [], 'for sixteen heights and both forms, the widest picture the rule allows is the widest that is allowed, to the pixel');

    # And sides drawn by sums that give the same numbers on every perl, of
    # every length from one bit to 32.
    my ($state, @differ, $tried, $none) = (20261129);
    # A number of exactly so many bits: its highest bit, and below it what
    # the sum gives. Made by multiplying and by remainders alone, which give
    # the same on a perl whose whole numbers are 32 bits.
    my $of_bits = sub {
        my ($bits) = @_;
        $state = ($state * 1664525 + 1013904223) % 4294967296;
        return 2**($bits - 1) + int($state / 8) % 2**($bits - 1);
    };
    for my $wide_bits (1 .. 32) {
        for my $high_bits (1 .. 32) {
            for (1 .. 3) {
                my $wide = $of_bits->($wide_bits);
                my $high = $of_bits->($high_bits);
                my $got  = sizes(Image::Pixels::_bmp_size($wide, $high));
                my $want = sizes(size_again($wide, $high, 1), size_again($wide, $high, 0));
                $tried++;
                $none++ if $want eq 'none none';
                push @differ, "$wide by $high: $got and not $want" if $got ne $want;
            }
        }
    }
    is_deeply(\@differ, [], "the length of each of $tried pairs of sides, of every length from 1 bit to 32, is the length the rules give, worked out here in numbers of any length");
    cmp_ok($none, '>=', 500, "$none of them were too long to be a BMP") and cmp_ok($tried - $none, '>=', 500, 'and ' . ($tried - $none) . ' were not');

    local $SIG{__WARN__} = sub { };
    for my $bad (-1, 4294967296, 1.5, 'two', '', undef, [ 1 ]) {
        my $shown = !defined $bad ? 'undef' : ref $bad ? 'a list' : "'$bad'";
        is(said(\&Image::Pixels::_bmp_size, $bad, 1), 'died: _bmp_size: width is a whole number from 0 to 4294967295', "not a width to ask of: $shown");
        is(said(\&Image::Pixels::_bmp_size, 1, $bad), 'died: _bmp_size: height is a whole number from 0 to 4294967295', 'nor a height');
    }
    like(said(\&Image::Pixels::_bmp_size, 1), qr/\Adied: Usage: Image::Pixels::_bmp_size\(width, height\)/, 'and it takes two sides');
}

# ---- the same bytes, whatever the memory ---------------------------------------

{
    my (@differ, @held);
    for my $picture (picture(13, 7), picture(13, 7, sub { $_[0] * 3 & 255 }), $small) {
        my $plain = encode($picture, format => 'bmp');
        Image::Pixels::_allocator_hook(-1);
        my $patterned = encode($picture, format => 'bmp');
        my $again     = encode($picture, format => 'bmp');
        push @held, Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @differ, "$picture->{width} by $picture->{height}" if $patterned ne $plain || $again ne $plain;
    }
    is_deeply(\@differ, [], 'the same picture is the same bytes each time it is written, and in memory that comes full of a pattern');
    is("@held", '0 0 0', 'with nothing held once they are handed over');
}

# ---- memory that runs out ------------------------------------------------------

{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $to  = "$dir/starved.bmp";
    for my $case ([ 'with every pixel solid' => picture(40, 30) ], [ 'with pixels that are not' => picture(40, 30, sub { $_[0] & 255 }) ]) {
        my ($what, $picture) = @$case;
        for my $way ([ 'encode' => sub { encode($picture, format => 'bmp') } ], [ 'encode_file' => sub { encode_file($to, $picture); slurp($to) } ]) {
            my ($name, $call) = @$way;
            unlink $to;
            Image::Pixels::_allocator_hook(-1);
            my $whole = $call->();
            my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
            Image::Pixels::_allocator_restore();
            unlink $to;
            my @wrong;
            for my $room (0 .. $calls - 1) {
                Image::Pixels::_allocator_hook($room);
                my $got  = said($call);
                my $left = Image::Pixels::_allocator_live();
                Image::Pixels::_allocator_restore();
                push @wrong, "after $room: $got" if $got ne "died: $no_memory";
                push @wrong, "after $room: $left held" if $left != 0;
                push @wrong, "after $room: the directory holds " . names_in($dir) if names_in($dir) ne '';
            }
            Image::Pixels::_allocator_hook($calls);
            my $again = said($call);
            Image::Pixels::_allocator_restore();
            push @wrong, "with memory for all $calls it is other bytes, or none" if $again ne 'gave ' . unpack 'H*', $whole;
            is_deeply(\@wrong, [], "$name of a picture $what, with memory that ran out at each of its $calls askings in turn: each time the words are the words for no memory, nothing is held and no file is left");
            cmp_ok($calls, '>=', 1, 'which asked for memory at least the once') if $name eq 'encode';
            is($live, 0, 'and held none when it was done') if $name eq 'encode';
        }
    }
}

# ---- a file ----------------------------------------------------------------------

{
    my $dir   = File::Temp::tempdir(CLEANUP => 1);
    my $clear = picture(9, 4, sub { 255 - $_[0] });
    my $bmp   = encode($small, format => 'bmp');

    is(said(\&encode_file, "$dir/a.bmp", $small), 'gave', 'encode_file writes a picture to a path that ends as a BMP does, and answers nothing');
    is(slurp("$dir/a.bmp"), $bmp, 'in the bytes encode gives for a BMP');
    is_deeply(decode_file("$dir/a.bmp"), { %$small, format => 'bmp' }, 'which decode_file draws as the picture that was written');
    encode_file("$dir/B.BMP", $clear);
    is(slurp("$dir/B.BMP"), encode($clear, format => 'bmp'), 'an ending in large letters names a BMP as well');
    encode_file("$dir/c.png", $small, format => 'bmp');
    is(slurp("$dir/c.png"), $bmp, 'and where the kind is named, a BMP is written whatever the path ends as');
    encode_file("$dir/d.bmp", $small, format => 'png');
    is(substr(slurp("$dir/d.bmp"), 0, 4), "\x89PNG", 'either way round');
    is(names_in($dir), 'B.BMP a.bmp c.png d.bmp', 'and nothing is left beside them');
}

# ---- what a BMP has no use for ---------------------------------------------------

{
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    for my $setting ([ quality => 85 ], [ colour => 'full' ], [ over => [ 255, 255, 255 ] ]) {
        is(said(\&encode, $small, format => 'bmp', @$setting), "died: encode: a bmp has no use for $setting->[0]", "a BMP has no use for $setting->[0], since nothing in it is chosen");
        is(said(\&encode_file, "$dir/e.bmp", $small, @$setting), "died: encode_file: a bmp has no use for $setting->[0]", 'nor has one that is named by its ending');
    }
    is(names_in($dir), '', 'and none of those made a file');
}

done_testing;
