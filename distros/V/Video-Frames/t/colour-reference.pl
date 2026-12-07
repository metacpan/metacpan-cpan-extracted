use 5.010;
use strict;
use warnings;

# Colour a second time, from the words of the contract and its eighteen
# numbers, typed here.
#
# A frame is RGBA, rows from the top, and the fourth byte is not read. Y is
# 16 and upward, Cb and Cr sit about 128. A sample is its three numbers
# times red, green and blue, summed, plus 32,768, divided by 65,536
# rounding down, plus its offset. Cb and Cr are worked out for every pixel,
# and then the four of a 2 by 2 block are summed, 2 is added, and the sum
# is divided by 4 rounding down.

package ColourReference;

use POSIX ();

our @TO = (
    [ 11966, 40254, 4064 ],
    [ -6596, -22189, 28785 ],
    [ 28784, -26145, -2639 ],
);

our @BACK = (
    [ 76309, 0, 117489 ],
    [ 76309, -13975, -34925 ],
    [ 76309, 138438, 0 ],
);

sub sample {
    my ($row, $offset, @rgb) = @_;
    my $sum = 32768;
    $sum += $TO[$row][$_] * $rgb[$_] for 0 .. 2;
    return POSIX::floor($sum / 65536) + $offset;
}

sub planes {
    my ($rgba, $width, $height) = @_;
    my @pixel = unpack 'C*', $rgba;
    my ($y, $cb, $cr) = ('', '', '');
    for my $row (0 .. $height - 1) {
        for my $col (0 .. $width - 1) {
            my $at = ($row * $width + $col) * 4;
            $y .= chr sample(0, 16, @pixel[ $at .. $at + 2 ]);
        }
    }
    for my $row (0 .. $height / 2 - 1) {
        for my $col (0 .. $width / 2 - 1) {
            my @sum = (2, 2);
            for my $dy (0, 1) {
                for my $dx (0, 1) {
                    my $at = ((2 * $row + $dy) * $width + 2 * $col + $dx) * 4;
                    $sum[0] += sample(1, 128, @pixel[ $at .. $at + 2 ]);
                    $sum[1] += sample(2, 128, @pixel[ $at .. $at + 2 ]);
                }
            }
            $cb .= chr POSIX::floor($sum[0] / 4);
            $cr .= chr POSIX::floor($sum[1] / 4);
        }
    }
    return ($y, $cb, $cr);
}

# Back: each colour sample serves its four pixels. A byte is its three
# numbers times Y less 16, Cb less 128 and Cr less 128, summed, plus
# 32,768, divided by 65,536 rounding down, held between 0 and 255. The
# fourth byte is 255.
sub rgba {
    my ($y, $cb, $cr, $width, $height) = @_;
    my @y  = unpack 'C*', $y;
    my @cb = unpack 'C*', $cb;
    my @cr = unpack 'C*', $cr;
    my $out = '';
    for my $row (0 .. $height - 1) {
        for my $col (0 .. $width - 1) {
            my $c = int($row / 2) * ($width / 2) + int($col / 2);
            my @from = ($y[ $row * $width + $col ] - 16, $cb[$c] - 128, $cr[$c] - 128);
            for my $out_row (0 .. 2) {
                my $sum = 32768;
                $sum += $BACK[$out_row][$_] * $from[$_] for 0 .. 2;
                my $byte = POSIX::floor($sum / 65536);
                $byte = 0   if $byte < 0;
                $byte = 255 if $byte > 255;
                $out .= chr $byte;
            }
            $out .= chr 255;
        }
    }
    return $out;
}

# A side that is not a multiple of 16 is filled out to one by repeating
# the last column and then the last row of each plane. A colour plane has
# half the side, so its unit is 8.
sub filled {
    my ($plane, $width, $height, $unit) = @_;
    my $to_width  = $unit * POSIX::ceil($width / $unit);
    my $to_height = $unit * POSIX::ceil($height / $unit);
    my @rows = map { substr $plane, $_ * $width, $width } 0 .. $height - 1;
    $_ .= substr($_, -1) x ($to_width - $width) for @rows;
    push @rows, $rows[-1] while @rows < $to_height;
    return join '', @rows;
}

1;
