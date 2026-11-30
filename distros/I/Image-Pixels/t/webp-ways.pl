use strict;
use warnings;

# webp-ways.pl
#
# The fourteen ways a lossless WebP has of guessing a pixel from the pixels
# beside it and above it, written out from the words of the format, and a
# picture for each way that the way guesses well. t/76-webp-write.t reads
# written files with these and makes the writer's choice of way a second
# time. xt/webp-outside.t hands the pictures to another program. Both load
# it with
#
#     my $by_way = do './t/webp-ways.pl' or die $@ || $!;
#
# which gives a list of pairs, a name and a picture as decode gives one,
# and leaves these functions for whoever loaded it: parts, whole, mean,
# within, guess_of, guess_at, sum_of and less_of.
#
# A pixel here is one number: how solid it is, its red, its green and its
# blue, a byte each from the top.

# A pixel as its four bytes, how solid first, and back again.
sub parts { return unpack 'C4', pack 'N', $_[0] }
sub whole { return unpack 'N', pack 'C4', @_ }

sub mean {
    my @a = parts($_[0]);
    my @b = parts($_[1]);
    return whole(map { ($a[$_] + $b[$_]) >> 1 } 0 .. 3);
}
sub within { return $_[0] < 0 ? 0 : $_[0] > 255 ? 255 : $_[0] }

# The guess one of the format's fourteen ways makes of a pixel: from the
# pixel to its left, the one above, the one in the corner between them and
# the one after the one above.
sub guess_of {
    my ($way, $left, $above, $corner, $next) = @_;
    return $left   if $way == 1;
    return $above  if $way == 2;
    return $next   if $way == 3;
    return $corner if $way == 4;
    return mean(mean($left, $next), $above) if $way == 5;
    return mean($left, $corner)  if $way == 6;
    return mean($left, $above)   if $way == 7;
    return mean($corner, $above) if $way == 8;
    return mean($above, $next)   if $way == 9;
    return mean(mean($left, $corner), mean($above, $next)) if $way == 10;
    my @l = parts($left);
    my @t = parts($above);
    my @c = parts($corner);
    if ($way == 11) {
        # Whichever of left and above is nearer to the two together less
        # the corner, the four bytes summed, and above where they are as near.
        my ($by_left, $by_above) = (0, 0);
        for my $i (0 .. 3) {
            my $both = $l[$i] + $t[$i] - $c[$i];
            $by_left  += abs($both - $l[$i]);
            $by_above += abs($both - $t[$i]);
        }
        return $by_left < $by_above ? $left : $above;
    }
    return whole(map { within($l[$_] + $t[$_] - $c[$_]) } 0 .. 3) if $way == 12;
    if ($way == 13) {
        my @m = parts(mean($left, $above));
        return whole(map { within($m[$_] + int(($m[$_] - $c[$_]) / 2)) } 0 .. 3);
    }
    return 0xFF000000;
}

# The guess made of the pixel at a place, from the pixels around it as they
# are once nothing is taken from them: solid black for the first of all, the
# pixel to the left along the first row, the pixel above down the first
# column, and anywhere else what the way of its block gives.
sub guess_at {
    my ($pixels, $wide, $at, $way) = @_;
    my ($x, $y) = ($at % $wide, int($at / $wide));
    return $x ? $pixels->[ $at - 1 ] : 0xFF000000 unless $y;
    return $pixels->[ $at - $wide ] unless $x;
    return guess_of($way, $pixels->[ $at - 1 ], $pixels->[ $at - $wide ], $pixels->[ $at - $wide - 1 ], $pixels->[ $at - $wide + 1 ]);
}

sub sum_of  { my @a = parts($_[0]); my @b = parts($_[1]); return whole(map { ($a[$_] + $b[$_]) & 255 } 0 .. 3) }
sub less_of { my @a = parts($_[0]); my @b = parts($_[1]); return whole(map { ($a[$_] - $b[$_]) & 255 } 0 .. 3) }

# A picture of 32 by 32 that one way guesses well. In every fourth row and
# every fourth column each pixel is drawn, and is whatever it falls out as.
# Every other pixel is what the way guesses for it, once green has been
# taken from red and blue, which is how the writer sees a pixel when it
# guesses, with 0, 1 or 2 added to its green. So the way leaves next to
# nothing of nine pixels in sixteen, no other way leaves as little, and no
# run of pixels comes twice, which keeps the picture from being written as
# shortly with no guessing at all.
my $state = 20261203;
my $draw  = sub { $state = ($state * 1664525 + 1013904223) % 4294967296; return int($state / 65536) % 256 };

sub _made_for {
    my ($way) = @_;
    my ($wide, $high) = (32, 32);
    my @pixels;
    for my $at (0 .. $wide * $high - 1) {
        my ($x, $y) = ($at % $wide, int($at / $wide));
        if ($x % 4 == 0 || $y % 4 == 0) {
            $pixels[$at] = whole($draw->(), $draw->(), $draw->(), $draw->());
            next;
        }
        my ($solid, $red, $green, $blue) = parts(guess_of($way, $pixels[ $at - 1 ], $pixels[ $at - $wide ], $pixels[ $at - $wide - 1 ], $pixels[ $at - $wide + 1 ]));
        $pixels[$at] = whole($solid, $red, ($green + $draw->() % 3) & 255, $blue);
    }
    my $rgba = join '', map { my ($solid, $red, $green, $blue) = parts($_); pack 'C4', ($red + $green) & 255, $green, ($blue + $green) & 255, $solid } @pixels;
    return { width => $wide, height => $high, rgba => $rgba };
}

[ map { [ "the way numbered $_" => _made_for($_) ] } 0 .. 13 ];
