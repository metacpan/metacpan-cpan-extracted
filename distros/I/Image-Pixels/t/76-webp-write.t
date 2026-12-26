#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Image::Pixels qw(decode decode_file info encode encode_file);

# A WebP as it is written: the lossless kind, which keeps every pixel. That
# decode draws the pixels back says they were kept, and says nothing of how
# the file is laid out. So this file has a reader of its own, written here
# from the words of the format and sharing nothing with the module: it
# takes a written file apart, and what it finds is held to the rules the
# writer is to keep.
#
#   the wrapper, both its lengths, and the byte that fills an odd one
#   the header: the sides, whether a pixel is not solid, three bits of nought
#   the change made to the pixels, in one of three ways: a table of colours
#   for 256 or fewer, in the order they are first met. Or green taken from
#   red and blue. Or that, and then each pixel guessed from its neighbours
#   by the way that leaves the least of its block
#   which of the three: its table for a picture of 16 colours or fewer, and
#   for any other whichever makes the shortest file
#   no store of colours, and one set of five codes
#   a code of one symbol or two written the short way, and any other as
#   lengths in runs by one rule
#   every pointing back: at least three pixels, never past what was written,
#   and how far back said in the lowest number the format has for it
#
# And the pixels its own reader gets are the pixels that went in.

# An alarm stands by for each part of this file and for each picture of the
# two lists, and not for the whole of it. A machine some hundreds of times
# slower than another is given the time it needs, and a call that never
# ends is still stopped.
sub stand_by { eval { alarm 900 }; return }
stand_by();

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

# Numbers drawn by sums that give the same on every perl.
my $state = 20261201;
sub draw { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % $_[0] }

# A picture of so many pixels a side, each made by a function of where it
# is.
sub made {
    my ($wide, $high, $pixel) = @_;
    return { width => $wide, height => $high, rgba => join '', map { my $y = $_; map { pack 'C4', $pixel->($_, $y) } 0 .. $wide - 1 } 0 .. $high - 1 };
}

# ---- a reader of the format, written here ------------------------------------

# Bits out of bytes, the first bit the lowest of its byte.
sub take {
    my ($from, $count) = @_;
    my $value = 0;
    for my $i (0 .. $count - 1) {
        die "the bits run out\n" if $from->{at} >= 8 * length $from->{bytes};
        $value |= vec($from->{bytes}, $from->{at}++, 1) << $i;
    }
    return $value;
}

# The order in which the lengths of the code of lengths are written.
my @LENGTH_ORDER = (17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);

# The 120 short numbers for how far back: each is so many pixels across and
# so many rows up.
my @NEAR = map { [ split /,/ ] } qw(
    0,1 1,0 1,1 -1,1 0,2 2,0 1,2 -1,2 2,1 -2,1 2,2 -2,2 0,3 3,0 1,3 -1,3 3,1 -3,1 2,3 -2,3 3,2 -3,2 0,4 4,0
    1,4 -1,4 4,1 -4,1 3,3 -3,3 2,4 -2,4 4,2 -4,2 0,5 3,4 -3,4 4,3 -4,3 5,0 1,5 -1,5 5,1 -5,1 2,5 -2,5 5,2 -5,2
    4,4 -4,4 3,5 -3,5 5,3 -5,3 0,6 6,0 1,6 -1,6 6,1 -6,1 2,6 -2,6 6,2 -6,2 4,5 -4,5 5,4 -5,4 3,6 -3,6 6,3 -6,3
    0,7 7,0 1,7 -1,7 5,5 -5,5 7,1 -7,1 4,6 -4,6 6,4 -6,4 2,7 -2,7 7,2 -7,2 3,7 -3,7 7,3 -7,3 5,6 -5,6 6,5 -6,5
    8,0 4,7 -4,7 7,4 -7,4 8,1 8,2 6,6 -6,6 8,3 5,7 -5,7 7,5 -7,5 8,4 6,7 -6,7 7,6 -7,6 8,5 7,7 -7,7 8,6 8,7
);

# How far back a number points in an image so many pixels wide.
sub back_of {
    my ($number, $wide) = @_;
    return $number - 120 if $number > 120;
    my $back = $NEAR[ $number - 1 ][0] + $NEAR[ $number - 1 ][1] * $wide;
    return $back < 1 ? 1 : $back;
}

# A code as it is written before the pixels that use it: for each of its n
# symbols how long its code is, and how the lengths were written. A code
# whose symbols do not use up every code there is, is none.
sub code_read {
    my ($from, $n) = @_;
    my @length = (0) x $n;
    my %read;
    if (take($from, 1)) {
        my $two    = take($from, 1);
        my @named  = (take($from, take($from, 1) ? 8 : 1));
        push @named, take($from, 8) if $two;
        die "a short code names a symbol its code has not got\n" if grep { $_ >= $n } @named;
        $length[$_] = 1 for @named;
        %read = (short => \@named);
    } else {
        my $count = 4 + take($from, 4);
        my @of    = (0) x 19;
        $of[ $LENGTH_ORDER[$_] ] = take($from, 3) for 0 .. $count - 1;
        die "a code says fewer lengths follow than it has symbols, which this writer never says\n" if take($from, 1);
        my $lengths = code_of(@of);
        my ($at, $last, @runs) = (0, 8);
        while ($at < $n) {
            my $value = symbol($from, $lengths);
            if ($value < 16) {
                $length[$at++] = $value;
                $last = $value if $value;
                push @runs, [$value];
                next;
            }
            my $again = $value == 16 ? 3 + take($from, 2) : $value == 17 ? 3 + take($from, 3) : 11 + take($from, 7);
            die "a run of lengths goes past the last symbol\n" if $at + $again > $n;
            $length[$at++] = $value == 16 ? $last : 0 for 1 .. $again;
            push @runs, [ $value, $again ];
        }
        %read = (count => $count, of => \@of, runs => \@runs);
    }
    return { %{ code_of(@length) }, %read, length => \@length };
}

# The codes that go with lengths: the shortest first, and among codes as
# long the lower symbol first, each one more than the last. A code with one
# symbol is written in no bits.
sub code_of {
    my (@length) = @_;
    my @used = grep { $length[$_] } 0 .. $#length;
    die "a code has no symbol\n" unless @used;
    return { alone => $used[0], used => \@used } if @used == 1;
    my ($code, $room, %symbol) = (0, 0);
    for my $bits (1 .. 15) {
        for my $which (grep { $length[$_] == $bits } @used) {
            $symbol{ sprintf '%0*b', $bits, $code++ } = $which;
            $room += 2**(15 - $bits);
        }
        $code <<= 1;
    }
    die "a code does not use up every code there is\n" if $room != 2**15;
    return { symbol => \%symbol, used => \@used };
}

sub symbol {
    my ($from, $code) = @_;
    return $code->{alone} if defined $code->{alone};
    my $seen = '';
    for (1 .. 15) {
        $seen .= take($from, 1);
        return $code->{symbol}{$seen} if exists $code->{symbol}{$seen};
    }
    die "bits that are no code\n";
}

# A length or a distance: the first four have a symbol each, and after that
# a symbol is where a run of numbers begins and bits say which of them.
sub counted {
    my ($from, $symbol) = @_;
    return $symbol + 1 if $symbol < 4;
    my $more = ($symbol - 2) >> 1;
    return ((2 + ($symbol & 1)) << $more) + take($from, $more) + 1;
}

# The format's fourteen ways of guessing a pixel from its neighbours are in
# a file of their own, with a picture made for each, since another test
# hands those pictures to another program: guess_of, guess_at, parts, whole,
# sum_of and less_of come from it.
my $by_way = do './t/webp-ways.pl' or die 'cannot load t/webp-ways.pl: ' . ($@ || $!);

# An image as it lies in the stream: its five codes, its pixels as numbers
# of four bytes, and every pointing back there was.
sub image_read {
    my ($from, $wide, $high, $top) = @_;
    die "an image keeps a store of colours, which this writer never does\n" if take($from, 1);
    die "the picture has more than one set of codes, which this writer never gives it\n" if $top && take($from, 1);
    my @codes = map { code_read($from, $_) } 280, 256, 256, 256, 40;
    my ($total, @pixels, @backs) = ($wide * $high);
    while (@pixels < $total) {
        my $green = symbol($from, $codes[0]);
        if ($green < 256) {
            my ($red, $blue, $solid) = map { symbol($from, $codes[$_]) } 1 .. 3;
            push @pixels, $solid * 16777216 + $red * 65536 + $green * 256 + $blue;
            next;
        }
        my $count  = counted($from, $green - 256);
        my $number = counted($from, symbol($from, $codes[4]));
        my $back   = back_of($number, $wide);
        die "a pointing back points before the first pixel\n" if $back > @pixels;
        die "a pointing back runs past the last pixel\n" if $count > $total - @pixels;
        push @backs, { at => scalar @pixels, count => $count, number => $number, back => $back };
        push @pixels, $pixels[ @pixels - $back ] for 1 .. $count;
    }
    return { codes => \@codes, pixels => \@pixels, backs => \@backs, wide => $wide };
}

# A whole file: what its wrapper and header say, the change made to its
# pixels, the images in it, and the pixels as four bytes each. It dies, in
# words, where the file is not what the format has.
sub webp_read {
    my ($webp) = @_;
    my %is;
    die "it does not begin as a WebP of this kind does\n" unless length $webp >= 26 && $webp =~ /\ARIFF.{4}WEBPVP8L/s;
    my ($whole, $inside) = (unpack('V', substr $webp, 4, 4), unpack('V', substr $webp, 16, 4));
    die "its first length is $whole and it is " . length($webp) . " bytes\n" if $whole != length($webp) - 8;
    die "its second length is $inside, which with its filling is not what follows\n" if $inside + ($inside & 1) != length($webp) - 20;
    die "an odd length is not followed by a byte of nought\n" if ($inside & 1) && substr($webp, -1) ne "\0";
    my $from = { bytes => substr($webp, 20, $inside), at => 0 };
    die "the picture does not begin with the byte 0x2F\n" if take($from, 8) != 0x2F;
    @is{qw(width height clear)} = (take($from, 14) + 1, take($from, 14) + 1, take($from, 1));
    die "the three bits after the sides are not nought\n" if take($from, 3);
    $is{inside} = $inside;
    my $wide = $is{width};
    while (take($from, 1)) {
        my $kind = take($from, 2);
        die "changes are made to the pixels that this writer never makes together\n" if $is{change} && !($is{change} eq 'green' && $kind == 0);
        if ($kind == 2) { $is{change} = 'green' }
        elsif ($kind == 0) {
            # Each pixel guessed from its neighbours: how large a block is,
            # and the way each block has, as an image of a pixel a block.
            $is{change} = 'green guess';
            my $block = 1 << (take($from, 3) + 2);
            die "the blocks that share a way of guessing are $block pixels a side and not 16\n" if $block != 16;
            $is{blocks} = int(($is{width} + 15) / 16);
            $is{ways_image} = image_read($from, $is{blocks}, int(($is{height} + 15) / 16), 0);
            $is{ways} = [ map { ($_ >> 8) & 255 } @{ $is{ways_image}{pixels} } ];
            die "a way of guessing is written as more than its number in a solid pixel\n"
                if grep { $is{ways_image}{pixels}[$_] != 0xFF000000 + 256 * $is{ways}[$_] || $is{ways}[$_] > 13 } 0 .. $#{ $is{ways} };
        }
        elsif ($kind == 3) {
            $is{change} = 'table';
            my $entries = take($from, 8) + 1;
            $is{table_image} = image_read($from, $entries, 1, 0);
            # Each colour is written as what it differs by from the one
            # before it, a byte at a time.
            my @table = @{ $is{table_image}{pixels} };
            for my $i (1 .. $#table) {
                $table[$i] = unpack 'N', pack 'C4', map { ($_->[0] + $_->[1]) & 255 } map { [ (unpack 'C4', pack 'N', $table[$i])[$_], (unpack 'C4', pack 'N', $table[ $i - 1 ])[$_] ] } 0 .. 3;
            }
            $is{table} = \@table;
            $is{share} = $entries <= 2 ? 8 : $entries <= 4 ? 4 : $entries <= 16 ? 2 : 1;
            $wide = int(($is{width} + $is{share} - 1) / $is{share});
        } else {
            die "a change is made to the pixels that this writer never makes: a part of one colour taken out of another\n";
        }
    }
    $is{image} = image_read($from, $wide, $is{height}, 1);
    die "bits are left over that are more than fill the last byte\n" if 8 * $inside - $from->{at} >= 8;
    die "the bits that fill the last byte are not nought\n" if grep { vec($from->{bytes}, $_, 1) } $from->{at} .. 8 * $inside - 1;

    my @pixels = @{ $is{image}{pixels} };
    if (($is{change} // '') eq 'green guess') {
        # Each pixel is what was written and the guess made of it, from the
        # pixels before it as they have come out.
        for my $at (0 .. $#pixels) {
            my $way = $is{ways}[ int(int($at / $wide) / 16) * $is{blocks} + int(($at % $wide) / 16) ];
            $pixels[$at] = sum_of($pixels[$at], guess_at(\@pixels, $wide, $at, $way));
        }
    }
    if (($is{change} // '') =~ /\Agreen/) {
        @pixels = map { my ($solid, $red, $green, $blue) = unpack 'C4', pack 'N', $_; pack 'C4', ($red + $green) & 255, $green, ($blue + $green) & 255, $solid } @pixels;
    } elsif (($is{change} // '') eq 'table') {
        my $each = 8 / $is{share};
        my @out;
        for my $y (0 .. $is{height} - 1) {
            for my $x (0 .. $is{width} - 1) {
                my $green = ($pixels[ $y * $wide + int($x / $is{share}) ] >> 8) & 255;
                my $which = ($green >> ($each * ($x % $is{share}))) & ((1 << $each) - 1);
                die "a pixel has a number past the end of the table\n" if $which > $#{ $is{table} };
                my ($solid, $red, $grn, $blue) = unpack 'C4', pack 'N', $is{table}[$which];
                push @out, pack 'C4', $red, $grn, $blue, $solid;
            }
        }
        @pixels = @out;
    } else {
        @pixels = map { my ($solid, $red, $green, $blue) = unpack 'C4', pack 'N', $_; pack 'C4', $red, $green, $blue, $solid } @pixels;
    }
    $is{rgba} = join '', @pixels;
    return \%is;
}

# ---- the rules the writer keeps, held to what the reader found ----------------

# The lengths of a code as the rule writes them: a run of noughts 138 at a
# time while 11 or more are left, then one run of 3 to 10, and what is left
# under 3 as noughts. A run of any other length once, then the same again 6
# at a time while 3 or more are left, and what is left under 3 as the
# length.
sub runs_for {
    my (@length) = @_;
    my ($at, @runs) = (0);
    while ($at < @length) {
        my $run = 1;
        $run++ while $at + $run < @length && $length[ $at + $run ] == $length[$at];
        my $left = $run;
        if ($length[$at] == 0) {
            while ($left >= 3) {
                my $now = $left >= 11 ? ($left > 138 ? 138 : $left) : $left;
                push @runs, [ $now >= 11 ? 18 : 17, $now ];
                $left -= $now;
            }
        } else {
            push @runs, [ $length[$at] ];
            $left--;
            while ($left >= 3) {
                my $now = $left > 6 ? 6 : $left;
                push @runs, [ 16, $now ];
                $left -= $now;
            }
        }
        push @runs, ([ $length[$at] ]) x $left;
        $at += $run;
    }
    return join ' ', map { join ':', @$_ } @runs;
}

# What is wrong with an image as the reader found it.
sub image_wrong {
    my ($image, $what) = @_;
    my @wrong;
    my @names = ('green and the lengths', 'red', 'blue', 'how solid', 'how far back');
    for my $i (0 .. 4) {
        my $code = $image->{codes}[$i];
        my @used = @{ $code->{used} };
        my $short = @used <= 2 && $used[-1] < 256;
        push @wrong, "$what: the code for $names[$i] has " . scalar(@used) . ' symbols and is written the ' . ($code->{short} ? 'short' : 'long') . ' way'
            if !!$code->{short} != !!$short;
        next if $code->{short};
        push @wrong, "$what: the lengths of the code for $names[$i] are not written in the runs the rule gives"
            if join(' ', map { join ':', @$_ } @{ $code->{runs} }) ne runs_for(@{ $code->{length} });
        my ($last) = grep { $code->{of}[ $LENGTH_ORDER[$_] ] } reverse 0 .. 18;
        push @wrong, "$what: the code for $names[$i] writes $code->{count} lengths of its code of lengths"
            if $code->{count} != ($last + 1 < 4 ? 4 : $last + 1);
    }
    # A code that nothing uses is the one symbol 0, written the short way.
    push @wrong, "$what: with no pointing back, the code for how far back is not the one symbol 0"
        if !@{ $image->{backs} } && !($image->{codes}[4]{short} && "@{ $image->{codes}[4]{short} }" eq '0');
    for my $back (@{ $image->{backs} }) {
        push @wrong, "$what: a pointing back of $back->{count} pixels at $back->{at}" if $back->{count} < 3 || $back->{count} > 4096;
        my ($lowest) = grep { back_of($_, $image->{wide}) == $back->{back} } 1 .. 120;
        push @wrong, "$what: $back->{back} back at $back->{at} is written as $back->{number}"
            if $back->{number} != ($lowest // $back->{back} + 120);
    }
    return @wrong;
}

# The way of guessing the rule gives each block of a picture: of the
# fourteen, the one that leaves the least, summed over the pixels of the
# block that have a pixel to their left and one above, each byte of what is
# left read as a number from -128 to 127 and taken as its size. Of two that
# leave as little, the one with the lower number. The pixels are those of
# the picture with green taken from red and blue.
sub ways_for {
    my ($picture) = @_;
    my ($wide, $high) = @$picture{qw(width height)};
    my @pixels = map { my ($red, $green, $blue, $solid) = unpack 'C4', $_; whole($solid, ($red - $green) & 255, $green, ($blue - $green) & 255) } unpack '(a4)*', $picture->{rgba};
    my @ways;
    for my $by (0 .. int(($high + 15) / 16) - 1) {
        for my $bx (0 .. int(($wide + 15) / 16) - 1) {
            my ($best, $least) = (0, undef);
            for my $way (0 .. 13) {
                my $sum = 0;
                for my $y (grep { $_ && $_ < $high } 16 * $by .. 16 * $by + 15) {
                    for my $x (grep { $_ && $_ < $wide } 16 * $bx .. 16 * $bx + 15) {
                        my $at = $y * $wide + $x;
                        $sum += $_ < 128 ? $_ : 256 - $_ for parts(less_of($pixels[$at], guess_at(\@pixels, $wide, $at, $way)));
                    }
                }
                ($best, $least) = ($way, $sum) if !defined $least || $sum < $least;
            }
            push @ways, $best;
        }
    }
    return "@ways";
}

# The change each of the three ways of writing leaves to be found, in the
# order of their numbers.
my @WAYS = ('table', 'green', 'green guess');

# What is wrong with a written file, held to the picture it was written
# from, and to the way it was asked for in where it was asked for in one.
sub complaints {
    my ($webp, $picture, $way) = @_;
    my $is = eval { webp_read($webp) };
    return "is not read by the reader here: $@" unless $is;
    my @wrong;
    my @pixels = unpack '(a4)*', $picture->{rgba};
    push @wrong, "says it is $is->{width} by $is->{height}" if $is->{width} != $picture->{width} || $is->{height} != $picture->{height};
    push @wrong, 'is read here as other pixels than went in' if $is->{rgba} ne $picture->{rgba};
    my $clear = (grep { substr($_, 3, 1) ne "\xFF" } @pixels) ? 1 : 0;
    push @wrong, "says $is->{clear} of whether a pixel is not solid" if $is->{clear} != $clear;
    my (%met, @order);
    for my $pixel (@pixels) {
        push @order, $pixel unless $met{$pixel}++;
    }
    my $change = $is->{change} // 'none';
    push @wrong, "is written with $change, which this writer never leaves a picture as" unless grep { $change eq $_ } @WAYS;
    push @wrong, "is written with $change where $WAYS[$way] was asked for" if defined $way && $change ne $WAYS[$way];
    push @wrong, 'has ' . scalar(@order) . ' colours, which is more than the table it is written with can hold' if $change eq 'table' && @order > 256;
    push @wrong, 'has ' . scalar(@order) . ' colours and is not written with their table, which is the one way for 16 or fewer'
        if !defined $way && @order <= 16 && $change ne 'table';
    push @wrong, 'has a table that is not its colours in the order they are first met'
        if $is->{table} && join('', map { my ($solid, @colour) = unpack 'C4', pack 'N', $_; pack 'C4', @colour, $solid } @{ $is->{table} }) ne join '', @order;
    push @wrong, image_wrong($is->{table_image}, 'the table') if $is->{table_image};
    push @wrong, image_wrong($is->{ways_image}, 'the ways of guessing') if $is->{ways_image};
    # The second making of the ways is slow, so it is made for the smaller
    # pictures.
    push @wrong, 'has other ways of guessing than the rule gives its blocks'
        if $is->{ways} && @pixels <= 1500 && "@{ $is->{ways} }" ne ways_for($picture);
    push @wrong, image_wrong($is->{image}, 'the picture');
    my $about = info($webp);
    push @wrong, 'has no size that info reads' unless $about && $about->{format} eq 'webp' && $about->{width} == $picture->{width} && $about->{height} == $picture->{height};
    my $back = decode($webp);
    push @wrong, 'is not drawn by decode as the pixels that went in'
        unless $back && $back->{format} eq 'webp' && $back->{width} == $picture->{width} && $back->{height} == $picture->{height} && $back->{rgba} eq $picture->{rgba};
    return @wrong;
}

# The three ways there are of writing a picture, each asked for by itself:
# with a table of its colours, which there is none of for a picture of more
# than 256, with green taken from red and blue and no pixel guessed, and
# with every pixel guessed as well.
sub ways_of {
    my ($picture) = @_;
    return map { Image::Pixels::_webp_one($picture, $_) } 0 .. 2;
}

sub colours_of {
    my ($picture) = @_;
    my %met;
    $met{$_} = 1 for unpack '(a4)*', $picture->{rgba};
    return scalar keys %met;
}

# The one of them the rule gives. A picture of 16 colours or fewer is
# written with its table. Any other is written in every way it has, and the
# one that makes the shortest file is kept: of two as long, the one with
# the lower number.
sub ruled {
    my ($picture, @ways) = @_;
    return $ways[0] if colours_of($picture) <= 16;
    my ($best) = sort { length $ways[$a] <=> length $ways[$b] || $a <=> $b } grep { defined $ways[$_] } 0 .. 2;
    return $ways[$best];
}

# ---- what it gives -------------------------------------------------------------

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
{
    stand_by();
    my $webp = encode($small, format => 'webp');
    is(substr($webp, 0, 4) . substr($webp, 8, 8), 'RIFFWEBPVP8L', 'a picture is written as bytes that begin as a lossless WebP does');
    ok(!utf8::is_utf8($webp), 'and they are plain bytes');
    is_deeply(decode($webp), { %$small, format => 'webp' }, 'which decode draws as the picture that was written, its sides and every pixel, and calls a WebP');
    is(encode($small, format => 'webp'), $webp, 'written again, it is the same bytes');
    my @all = encode($small, format => 'webp');
    is(scalar @all, 1, 'the bytes are all that is answered');
    is_deeply([ complaints($webp, $small) ], [], 'and the reader here finds them laid out as the rules say, and reads the same pixels');
}

# ---- every picture that is drawn ----------------------------------------------

{
    stand_by();
    my (%changes, %kinds, $backs, $bytes, $as_png, @unchosen, @untabled, @either, $ruled, $left);
    for my $set ([ pictures => 200 ], [ pixels => 170 ]) {
        my ($name, $least) = @$set;
        my $dir = "t/data/$name";
        open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
        my (@wrong, $drawn);
        while (my $line = <$list>) {
            next if $line =~ /^#/;
            my ($file, $kind, $verdict) = split ' ', $line;
            next unless defined $verdict && $verdict eq 'drawn';
            stand_by();
            my $picture = decode_file("$dir/$file") or die "$dir/$file is not drawn";
            # What a file says beside its pixels is written again with them,
            # and t/78-meta-write.t holds that. Here it is set aside: this is
            # what the pixels alone are written as.
            delete $picture->{meta};
            my $webp = encode($picture, format => 'webp');
            push @wrong, map { "$file $_" } complaints($webp, $picture);
            my $is = eval { webp_read($webp) };
            $changes{ $is->{change} // 'none' }++ if $is;
            $ruled++ if $is && $is->{ways} && length($picture->{rgba}) <= 6000;
            # The ways there are of writing it, each asked for by itself:
            # what encode gives is the one the rule gives. All come back.
            my @ways    = ways_of($picture);
            my $colours = colours_of($picture);
            push @untabled, "$file, of $colours colours" if defined($ways[0]) != ($colours <= 256) || !defined $ways[1] || !defined $ways[2];
            push @unchosen, $file if $webp ne ruled($picture, @ways);
            $left++ if defined $ways[0] && $webp ne $ways[0];
            for my $way (grep { defined $ways[$_] } 0 .. 2) {
                my $back = decode($ways[$way]);
                push @either, "$file, way $way" unless $back && $back->{rgba} eq $picture->{rgba};
                push @either, map { "$file, way $way: $_" } complaints($ways[$way], $picture, $way) if length($picture->{rgba}) <= 2400 && $ways[$way] ne $webp;
            }
            $backs += @{ $is->{image}{backs} } if $is;
            $bytes  += length $webp;
            $as_png += length encode($picture, format => 'png');
            $kinds{$kind}++;
            $drawn++;
        }
        close $list;
        is_deeply(\@wrong, [], "each of the $drawn pictures of t/data/$name that are drawn is written as a WebP that the reader here finds laid out as the rules say, and reads as the pixels that went in");
        cmp_ok($drawn, '>=', $least, 'which is all of them');
    }
    is(join(' ', sort keys %kinds), 'bmp gif jpeg png webp', 'they had been read from files of all five kinds');
    is_deeply(\@untabled, [], 'each has a table to be written with where it has 256 colours or fewer and none where it has more, and the other two ways whatever it has');
    is_deeply(\@unchosen, [], 'what encode gives for each is the way the rule gives: its table for 16 colours or fewer, and for any other the way that makes the shortest file, the earlier of two as long');
    is_deeply(\@either, [], 'and written in each of its ways by itself it comes back');
    is(join(', ', sort keys %changes), 'green, green guess, table', 'some are kept with a table of colours, some with each pixel guessed from its neighbours and some with neither');
    cmp_ok($changes{table}, '>=', 80, "$changes{table} of them with a table") and cmp_ok($changes{'green guess'}, '>=', 100, "$changes{'green guess'} with pixels that are guessed")
        and cmp_ok($changes{green}, '>=', 1, "and $changes{green} with neither");
    cmp_ok($left, '>=', 20, "$left of them have a table and are kept in another way, which made the shorter file: a picture is not written with its table only because it has one");
    cmp_ok($ruled, '>=', 30, "for $ruled of those that are guessed the way of every block is the one the rule gives, worked out here a second time");
    cmp_ok($backs, '>=', 1000, "$backs times a run of pixels is pointed back at, and each time in the lowest number there is for how far");
    note("as WebPs they are $bytes bytes in all, and as PNGs $as_png");
}

# ---- a table of colours, or green taken from red and blue ---------------------

{
    stand_by();
    # So many colours, each a pixel of its own kind, in a picture of 40 by
    # 30. The table stops at 256, and the numbers of a table share a pixel
    # up to 16.
    my @share = (8, 8, 4, 4, 2, 2, 2, 1, 1, 1);
    my @counts = (1, 2, 3, 4, 5, 15, 16, 17, 255, 256);
    my (@wrong, @not_kept);
    for my $i (0 .. $#counts) {
        my $n = $counts[$i];
        my $picture = made(40, 30, sub { my $c = ($_[0] * 7 + $_[1] * 13) % $n; (($c * 37) & 255, $c, 255 - $c, $c % 5 ? 255 : $c) });
        # The table is looked at where it is asked for by itself, since
        # what is kept of 17 colours or more is whichever way is shortest.
        my @ways = ways_of($picture);
        my $webp = $ways[0] // '';
        push @wrong, map { "$n colours: $_" } complaints($webp, $picture, 0);
        push @wrong, map { "$n colours, as encode writes them: $_" } complaints(encode($picture, format => 'webp'), $picture);
        push @not_kept, $n if encode($picture, format => 'webp') ne ruled($picture, @ways) || ($n <= 16 && encode($picture, format => 'webp') ne $webp);
        my $is = eval { webp_read($webp) } or next;
        push @wrong, "$n colours: a table of " . scalar(@{ $is->{table} || [] }) . " with $is->{share} to a pixel"
            unless ($is->{change} // '') eq 'table' && @{ $is->{table} } == $n && $is->{share} == $share[$i];
    }
    is_deeply(\@wrong, [], 'pictures of 1, 2, 3, 4, 5, 15, 16, 17, 255 and 256 colours each have a table of exactly those, and eight, four or two pixels share one where the table is of 2, 4 or 16 or fewer');
    is_deeply(\@not_kept, [], 'those of 16 colours or fewer are written with it, and those of more in whichever way the rule gives');
    for my $n (257, 300, 1200) {
        my $picture = made(40, 30, sub { my $c = ($_[0] + 40 * $_[1]) % $n; ($c & 255, $c >> 8, ($c * 7) & 255, 255) });
        my $webp = encode($picture, format => 'webp');
        my $is = eval { webp_read($webp) };
        is_deeply([ complaints($webp, $picture), ($is && ($is->{change} // '') =~ /\Agreen/ ? () : 'no green'), (defined Image::Pixels::_webp_one($picture, 0) ? 'a table' : ()) ], [],
            "a picture of $n colours has no table, asked for or not: green is taken from red and blue");
    }

    # Colours that differ in how solid they are and in nothing else are
    # colours apart, and the colour of a pixel that is wholly clear is kept.
    my $clear = made(16, 16, sub { (200, 100, 50, $_[0] + 16 * $_[1]) });
    is_deeply([ complaints(encode($clear, format => 'webp'), $clear) ], [], '256 pixels of one colour, each solid to its own degree, are 256 colours and come back');
    my $none = made(20, 20, sub { (draw(256), draw(256), draw(256), 0) });
    is_deeply([ complaints(encode($none, format => 'webp'), $none) ], [], 'and a picture that is wholly clear keeps the colour of every pixel');
}

# ---- guessing a pixel from its neighbours ---------------------------------------

{
    stand_by();
    # A picture made for each of the fourteen ways, in which that way leaves
    # next to nothing of most pixels. Each is written with its pixels
    # guessed, the way of every block is the one the rule gives, made here a
    # second time, and among them every one of the fourteen is some block's
    # way. The first of the fourteen guesses every pixel as solid black,
    # which leaves a pixel much as it was: its picture is no shorter
    # guessed, and is the one that encode writes with no pixel guessed.
    my (@wrong, %chosen, @other);
    for my $i (0 .. $#$by_way) {
        stand_by();
        my ($name, $picture) = @{ $by_way->[$i] };
        my @ways = ways_of($picture);
        push @wrong, "$name has a table" if defined $ways[0];
        push @wrong, map { "$name: $_" } complaints($ways[2], $picture, 2), complaints($ways[1], $picture, 1);
        my $is = eval { webp_read($ways[2]) } or next;
        $chosen{$_}++ for @{ $is->{ways} || [] };
        push @other, $name if encode($picture, format => 'webp') ne $ways[ $i ? 2 : 1 ];
    }
    is(scalar @$by_way, 14, 'a picture made for each of the fourteen ways of guessing');
    is_deeply(\@wrong, [], 'each is written with its pixels guessed and comes back, and the way of every block is the one that leaves the least, worked out here a second time');
    is(join(' ', sort { $a <=> $b } keys %chosen), join(' ', 0 .. 13), 'every one of the fourteen ways is the way of some block among them');
    is_deeply(\@other, [], 'and each is shorter guessed, and is what encode gives, but the one made for the way that guesses solid black, which leaves a pixel as it was');

    # A picture that changes smoothly is far shorter guessed, and noise is
    # no shorter.
    my $slope = made(40, 30, sub { ($_[0] * 6, $_[1] * 8, $_[0] + $_[1], 255) });
    my @ways  = ways_of($slope);
    cmp_ok(3 * length $ways[2], '<', length $ways[1], 'a slope of colour is ' . length($ways[2]) . ' bytes with its pixels guessed and ' . length($ways[1]) . ' without');
    is(encode($slope, format => 'webp'), $ways[2], 'and the shorter is what encode gives');
    is_deeply([ complaints($ways[2], $slope, 2) ], [], 'which comes back, its ways those the rule gives');
    my $noise = made(40, 30, sub { (draw(256), draw(256), draw(256), 255) });
    @ways = ways_of($noise);
    cmp_ok(length $ways[1], '<=', length $ways[2], 'noise is ' . length($ways[1]) . ' bytes with no pixel guessed and ' . length($ways[2]) . ' with every one');
    is(encode($noise, format => 'webp'), $ways[1], 'and the first is what encode gives');
    is_deeply([ complaints($ways[2], $noise, 2), complaints($ways[1], $noise, 1) ], [], 'written either way it comes back');

    # Two files of one length. The picture inside the one whose pixels are
    # guessed is a byte shorter than the picture inside the other, and an
    # odd length, so it is filled to the length the other has. It is the
    # files that are held beside each other, and of two as long the earlier
    # of the three ways is given. The picture is a slope under noise, drawn
    # from a number of its own that was looked for until it made this.
    my $from = 3800215801;
    my $roll = sub { $from = ($from * 1664525 + 1013904223) % 4294967296; return int($from / 65536) % 118 };
    my $near = made(18, 18, sub { (($_[0] * 8 + $roll->()) & 255, ($_[1] * 8 + $roll->()) & 255, (($_[0] + $_[1]) * 8 + $roll->()) & 255, 255) });
    @ways = ways_of($near);
    my @inside = map { unpack 'V', substr $_, 16, 4 } @ways[ 1, 2 ];
    ok(!defined $ways[0] && $inside[1] + 1 == $inside[0] && length $ways[1] == length $ways[2],
        "a picture that is $inside[0] bytes inside its wrapper with no pixel guessed and $inside[1] with every one makes two files of " . join(' and ', map { length } @ways[ 1, 2 ]) . ', as long as each other');
    is(encode($near, format => 'webp'), $ways[1], 'and of two files as long as each other the first is given, though its picture is the longer by the byte that fills the other');
    is_deeply([ complaints($ways[2], $near, 2), complaints($ways[1], $near, 1) ], [], 'written either way it comes back');

    # A picture is not written with its table only because it has one. A
    # slope of grey has few enough greys for a table, and a table of them in
    # the order they are met says nothing of which grey lies beside which.
    # Guessed from its neighbours it is far shorter, and that is what is
    # given.
    my $grey = made(40, 30, sub { my $g = $_[0] * 3 + $_[1] * 2; ($g, $g, $g, 255) });
    @ways = ways_of($grey);
    ok(defined $ways[0] && 2 * length $ways[2] < length $ways[0],
        'a slope of ' . colours_of($grey) . ' greys is ' . join(', ', map { length($ways[$_]) . ' bytes ' . ('with its table', 'with no pixel guessed', 'with every pixel guessed')[$_] } 0 .. 2));
    is(encode($grey, format => 'webp'), $ways[2], 'and the last, which is the shortest, is what encode gives');
    is_deeply([ map { complaints($ways[$_], $grey, $_) } 0 .. 2 ], [], 'written in each of the three ways it comes back');

    # And colours that come in no order are shortest in their table.
    my $loose = made(40, 30, sub { my $c = draw(40); ($c * 6, ($c * 37) & 255, ($c * 101) & 255, 255) });
    @ways = ways_of($loose);
    ok(length $ways[0] < length $ways[1] && length $ways[0] < length $ways[2],
        colours_of($loose) . ' colours in no order are ' . join(', ', map { length($ways[$_]) . ' bytes ' . ('with their table', 'with no pixel guessed', 'with every pixel guessed')[$_] } 0 .. 2));
    is(encode($loose, format => 'webp'), $ways[0], 'and the first is what encode gives');
    is_deeply([ map { complaints($ways[$_], $loose, $_) } 0 .. 2 ], [], 'written in each of the three ways it comes back');

    # With 16 colours or fewer the table is the way, and no other is tried,
    # though each of the other two is a file that comes back. Two pixels
    # are fewer bytes with no table at all: the rule gives up a few bytes
    # of a very small picture so that a large one of few colours is not
    # written three times over.
    my $few = made(40, 30, sub { (draw(5) * 50, 9, 200, 255) });
    @ways = ways_of($few);
    is(encode($few, format => 'webp'), $ways[0], 'a picture of five colours is written with its table');
    is_deeply([ map { complaints($ways[$_], $few, $_) } 0 .. 2 ], [], 'and comes back from each of the three ways when one is asked for by itself');
    my $dots = { width => 2, height => 1, rgba => pack 'C8', 0x10, 0x20, 0x30, 0xFF, 0x40, 0x50, 0x60, 0x80 };
    @ways = ways_of($dots);
    is(encode($dots, format => 'webp'), $ways[0], 'a picture of two pixels is ' . join(', ', map { length($ways[$_]) . ' bytes ' . ('with its table', 'with no pixel guessed', 'with every pixel guessed')[$_] } 0 .. 2)
        . ', and is written with its table');

    # The door these checks ask through takes 0, 1 or 2 and nothing else.
    my @taken = map { defined $_ ? "'$_'" : 'undef' }
        grep { said(\&Image::Pixels::_webp_one, $few, $_) ne 'died: _webp_one: way is a whole number from 0 to 2' } 3, -1, 'yes', undef, 0.5, '';
    is_deeply(\@taken, [], 'the door that asks for one way of the three takes 0 for a table, 1 for no pixel guessed and 2 for every one, and nothing else');

    # The door looks at no side: a side too long for a WebP is the engine's
    # to refuse, and its words are the door's.
    my @said = map { said(\&Image::Pixels::_webp_one, { width => 16385, height => 1, rgba => "\0" x (4 * 16385) }, $_) } 0 .. 2;
    is_deeply(\@said, [ ("died: $words{IMGPIX_E_ARGUMENT}") x 3 ], 'through that door a side of 16,385 is refused by the writer itself, whichever way is asked for, in the engine\'s own words');
}

# ---- whether a pixel is not solid ---------------------------------------------

{
    stand_by();
    my $solid = made(30, 20, sub { (draw(256), draw(256), draw(256), 255) });
    my @said;
    for my $place (0, 299, 599) {
        my $nearly = { %$solid };
        substr($nearly->{rgba}, 4 * $place + 3, 1) = chr 254;
        my $webp = encode($nearly, format => 'webp');
        push @said, complaints($webp, $nearly), (unpack('V', substr $webp, 21, 4) >> 28) & 1 ? () : "the bit is not set for the pixel at $place";
    }
    is_deeply(\@said, [], 'the header says a pixel is not solid when one is 254 solid, wherever it is');
    is((unpack('V', substr encode($solid, format => 'webp'), 21, 4) >> 28) & 1, 0, 'and says none is when every one is solid');
}

# ---- pointing back --------------------------------------------------------------

{
    stand_by();
    # Rows that are all the same row: after the first, nearly all of it is
    # pointing back, and the file is a small part of what the pixels are.
    my @row = map { [ draw(256), draw(256), draw(256), 255 ] } 1 .. 300;
    my $rows = made(300, 100, sub { @{ $row[ $_[0] ] } });
    my $webp = encode($rows, format => 'webp');
    is_deeply([ complaints($webp, $rows) ], [], 'a picture of 100 rows that are all the same row of 300 colours is written and comes back');
    cmp_ok(length $webp, '<=', 1500, 'in ' . length($webp) . ' bytes, where one such row is 1,200 as pixels');
    # How it points back is looked at in the way that has no pixel guessed,
    # where a run of pixels that comes again is the same numbers again.
    my $is = webp_read(Image::Pixels::_webp_one($rows, 1));
    my $pointed = 0;
    $pointed += $_->{count} for @{ $is->{image}{backs} };
    cmp_ok($pointed, '>=', 29000, "$pointed of its 30,000 pixels are pointed back at");
    is_deeply([ grep { $_->{back} == 300 && $_->{number} != 1 } @{ $is->{image}{backs} } ], [], 'and where that is a row back it is said in the first of the short numbers');

    # One colour: a table of one, and every pixel after the first pointed
    # back at.
    my $flat = made(200, 150, sub { (9, 99, 199, 255) });
    cmp_ok(length encode($flat, format => 'webp'), '<=', 64, 'a picture of 200 by 150 in one colour is ' . length(encode($flat, format => 'webp')) . ' bytes');
    is_deeply([ complaints(encode($flat, format => 'webp'), $flat) ], [], 'and comes back');

    # Every pixel a colour of its own, and no two alike: nothing to point
    # back at.
    my $apart = made(64, 64, sub { my $n = $_[0] + 64 * $_[1]; (($n * 37) & 255, $n >> 4, ($n * 101) & 255, 255) });
    my $all = webp_read(encode($apart, format => 'webp'));
    is_deeply([ complaints(encode($apart, format => 'webp'), $apart) ], [], 'a picture in which every pixel differs from every other is written and comes back');

    # A run that is longer than one pointing back can take, and one that
    # points back into itself.
    my $long = made(100, 100, sub { ($_[1] < 50 ? 10 : 200, 20, 30, 255) });
    my $read = webp_read(encode($long, format => 'webp'));
    is_deeply([ complaints(encode($long, format => 'webp'), $long) ], [], 'a picture of two flat halves is written and comes back');
    ok((grep { $_->{back} < $_->{count} } @{ $read->{image}{backs} }), 'with runs that point back into themselves');

    # Far back: the same 40 pixels once and again a long way on, with
    # nothing alike between them.
    my @first = map { [ draw(256), draw(256), draw(256), 255 ] } 1 .. 40;
    my $far = made(1000, 3, sub { my $n = $_[0] + 1000 * $_[1]; $n < 40 ? @{ $first[$n] } : $n >= 2900 && $n < 2940 ? @{ $first[ $n - 2900 ] } : (($n * 7) & 255, $n >> 4, ($n * 13) & 255, 255) });
    $read = webp_read(Image::Pixels::_webp_one($far, 1));
    is_deeply([ complaints(encode($far, format => 'webp'), $far), complaints(Image::Pixels::_webp_one($far, 1), $far, 1) ], [], 'a picture whose first 40 pixels come again 2,900 further on is written and comes back, guessed or not');
    ok((grep { $_->{back} == 2900 && $_->{number} == 3020 } @{ $read->{image}{backs} }), 'and with no pixel guessed they are pointed back at by how far they are and 120, since no short number stands for that');

    # Further back than can be pointed at. A picture of 1,000 by 1,100,
    # which is more pixels than a WebP can point back over, and more than
    # the writer keeps places for. Its first row comes again as its last,
    # with no run of pixels like it between. So when the last row is
    # looked up, the one place it was seen is too far back. The reader here
    # is too slow for so many pixels, and it is decode that says they came
    # back.
    my $again = join '', map { pack 'C4', draw(256), draw(256), draw(256), 255 } 1 .. 1000;
    my $long_way = { width => 1000, height => 1100,
                     rgba => join '', $again, (map { my $y = $_; map { pack 'C4', ($_ * 7 + $y) & 255, ($y * 3) & 255, ($_ ^ $y) & 255, 255 } 0 .. 999 } 1 .. 1098), $again };
    my @drawn = map { decode($_) } encode($long_way, format => 'webp'), Image::Pixels::_webp_one($long_way, 1);
    is_deeply([ map { $_ && $_->{rgba} eq $long_way->{rgba} ? 'the picture' : 'another' } @drawn ], [ ('the picture') x 2 ],
        'a picture of 1,100,000 pixels whose first row comes again as its last, further back than a WebP can point, is written and comes back, as encode writes it and with no pixel guessed');
}

# ---- sizes -----------------------------------------------------------------------

for my $size ([ 1, 1 ], [ 2, 1 ], [ 1, 2 ], [ 3, 3 ], [ 7, 5 ], [ 8, 8 ], [ 9, 9 ], [ 17, 31 ], [ 1, 300 ], [ 300, 1 ]) {
    stand_by();
    my ($wide, $high) = @$size;
    my @wrong;
    for my $kind ([ 'in two colours' => sub { ($_[0] + $_[1]) & 1 ? (255, 0, 255, 255) : (0, 255, 0, 255) } ],
                  [ 'in noise'       => sub { (draw(256), draw(256), draw(256), draw(256)) } ]) {
        my $picture = made($wide, $high, $kind->[1]);
        push @wrong, map { "$kind->[0] it $_" } complaints(encode($picture, format => 'webp'), $picture);
    }
    is_deeply(\@wrong, [], "a picture of $wide by $high is written and comes back");
}
{
    stand_by();
    my $long = { width => 16384, height => 1, rgba => join '', map { pack 'C4', $_ & 255, $_ >> 8, 7, 255 } 0 .. 16383 };
    my $webp = encode($long, format => 'webp');
    is_deeply([ decode($webp)->{rgba} eq $long->{rgba} ? () : 'other pixels', (unpack('V', substr $webp, 21, 4) & 0x3FFF) + 1 ], [16384],
        'a picture of 16,384 across, which is the longest side a WebP has, is written and comes back');
    my $tall = { width => 1, height => 16384, rgba => $long->{rgba} };
    is(decode(encode($tall, format => 'webp'))->{rgba}, $tall->{rgba}, 'and so does one of 16,384 down');
    for my $sides ([ 16385, 1 ], [ 1, 16385 ]) {
        my $over = { width => $sides->[0], height => $sides->[1], rgba => pack('C4', 9, 9, 9, 255) x 16385 };
        Image::Pixels::_allocator_hook(-1);
        my $got   = said(\&encode, $over, format => 'webp');
        my $asked = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        is("$got, $asked asked for", "died: encode: a picture of $sides->[0] by $sides->[1] is too large to be a webp, 0 asked for",
            "a side of 16,385 is too large for one, and is refused before any memory is asked for: $sides->[0] by $sides->[1]");
    }
}

# ---- an odd length and an even ------------------------------------------------

{
    stand_by();
    my (%seen, @wrong);
    for my $n (1 .. 40) {
        my $picture = made($n, 3, sub { (draw(256), draw(256), draw(256), 255) });
        my $webp = encode($picture, format => 'webp');
        my $inside = unpack 'V', substr $webp, 16, 4;
        $seen{ $inside & 1 ? 'odd' : 'even' }++;
        push @wrong, "$n by 3: " . length($webp) . " bytes for a picture of $inside" if length($webp) != 20 + $inside + ($inside & 1) || length($webp) & 1;
        push @wrong, "$n by 3: the byte that fills it is not nought" if ($inside & 1) && substr($webp, -1) ne "\0";
        push @wrong, "$n by 3: the first length" if unpack('V', substr $webp, 4, 4) != length($webp) - 8;
    }
    is_deeply(\@wrong, [], 'forty pictures: each file is an even length, both lengths in its wrapper are right, and a picture of an odd length is followed by a byte of nought');
    cmp_ok($seen{odd}, '>=', 8, "$seen{odd} of them had a picture of an odd length") and cmp_ok($seen{even}, '>=', 8, "and $seen{even} of an even one");
}

# ---- the same bytes, whatever the memory ---------------------------------------

{
    stand_by();
    my (@differ, @held);
    for my $picture (made(33, 17, sub { (draw(256), draw(256), draw(256), 255) }), made(33, 17, sub { (draw(4) * 80, 3, 9, draw(2) * 255) }),
                     made(33, 17, sub { my $c = draw(40); ($c * 6, ($c * 37) & 255, 9, 255) }), $small) {
        my $plain = encode($picture, format => 'webp');
        Image::Pixels::_allocator_hook(-1);
        my $patterned = encode($picture, format => 'webp');
        my $again     = encode($picture, format => 'webp');
        push @held, Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @differ, "$picture->{width} by $picture->{height}" if $patterned ne $plain || $again ne $plain;
    }
    is_deeply(\@differ, [], 'the same picture is the same bytes each time it is written, and in memory that comes full of a pattern');
    is("@held", '0 0 0 0', 'with nothing held once they are handed over');
}

# ---- memory that runs out ------------------------------------------------------

{
    stand_by();
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    my $to  = "$dir/starved.webp";
    for my $case ([ 'of 5 colours, which is written the one way' => made(40, 30, sub { (draw(5) * 50, 9, 200, 255) }) ],
                  [ 'of 40 colours, which is written three ways' => made(40, 30, sub { my $c = draw(40); ($c * 6, ($c * 37) & 255, 9, 255) }) ],
                  [ 'of more colours than a table holds, which is written two ways' => made(40, 30, sub { (draw(256), draw(256), draw(256), draw(256)) }) ]) {
        my ($what, $picture) = @$case;
        for my $way ([ 'encode' => sub { encode($picture, format => 'webp') } ], [ 'encode_file' => sub { encode_file($to, $picture); slurp($to) } ]) {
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
            push @wrong, "$live held when it was done" if $live != 0;
            is_deeply(\@wrong, [], "$name of a picture $what, with memory that ran out at each of its $calls askings in turn: each time the words are the words for no memory, nothing is held and no file is left");
            cmp_ok($calls, '>=', 3, 'which asked for memory for its work, for its codes and for the bytes') if $name eq 'encode';
        }
    }
}

# ---- a file ----------------------------------------------------------------------

{
    stand_by();
    my $dir  = File::Temp::tempdir(CLEANUP => 1);
    my $webp = encode($small, format => 'webp');

    is(said(\&encode_file, "$dir/a.webp", $small), 'gave', 'encode_file writes a picture to a path that ends as a WebP does, and answers nothing');
    is(slurp("$dir/a.webp"), $webp, 'in the bytes encode gives for a WebP');
    is_deeply(decode_file("$dir/a.webp"), { %$small, format => 'webp' }, 'which decode_file draws as the picture that was written');
    encode_file("$dir/B.WEBP", $small);
    is(slurp("$dir/B.WEBP"), $webp, 'an ending in large letters names a WebP as well');
    encode_file("$dir/c.png", $small, format => 'webp');
    is(slurp("$dir/c.png"), $webp, 'and where the kind is named, a WebP is written whatever the path ends as');
    is(names_in($dir), 'B.WEBP a.webp c.png', 'and nothing is left beside them');
}

# ---- what a WebP has no use for --------------------------------------------------

{
    stand_by();
    my $dir = File::Temp::tempdir(CLEANUP => 1);
    for my $setting ([ quality => 85 ], [ colour => 'full' ], [ over => [ 255, 255, 255 ] ]) {
        is(said(\&encode, $small, format => 'webp', @$setting), "died: encode: a webp has no use for $setting->[0]", "a WebP has no use for $setting->[0]: it keeps every pixel, and has nothing to choose");
        is(said(\&encode_file, "$dir/e.webp", $small, @$setting), "died: encode_file: a webp has no use for $setting->[0]", 'nor has one that is named by its ending');
    }
    is(names_in($dir), '', 'and none of those made a file');
}

# ---- every kind is written now ---------------------------------------------------

{
    stand_by();
    my @not = grep { said(\&encode, $small, format => $_) !~ /\Agave / } qw(png jpeg gif bmp webp);
    is_deeply(\@not, [], 'each of the five kinds that are read is a kind that is written');
    my %back = map { $_ => decode(encode($small, format => $_)) } qw(png jpeg gif bmp webp);
    is_deeply([ map { $back{$_} ? $back{$_}{format} : 'none' } qw(png jpeg gif bmp webp) ], [qw(png jpeg gif bmp webp)], 'and what each writes is read again as that kind');
}

done_testing;
