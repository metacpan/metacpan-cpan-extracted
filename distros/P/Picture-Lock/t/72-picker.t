#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use MIME::Base64 ();
use POSIX ();
use Picture::Lock;
use Picture::Lock::Picker qw(pick);

# Every picture here is drawn by Image::Pixels, through the table it hands
# over when Picture::Lock loads. Without it nothing can be shown, and what
# is said then is t/07-pixels-table.t's to test.
plan skip_all => 'Image::Pixels handed over no decoders, and nothing here can be drawn without them'
    unless Picture::Lock::_pixels_here();

# The picker: a picture shown over the cells of a terminal, and clicks made
# on it. Everything here is run against a terminal that is not there: the
# rules of where a press falls as plain numbers, what is drawn as the bytes
# that would be written, and the asking as a script of what a terminal would
# send. A second reading of the rules of a press, in Perl and written from
# the contract, says what each press must give.

my $dir = 't/data/pixels';
my ($DONE, $REFUSED, $USAGE) = (0, 3, 4);
my ($CHARACTERS, $ITERM, $KITTY) = (0, 1, 2);
my %message = Picture::Lock::_errors();

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my $scene = slurp("$dir/jpeg-444.jpg");
my ($scene_w, $scene_h) = (61, 43);

# ---- the rules, read a second time ---------------------------------------- #

# Where a pixel of the picture as shown is in the picture as stored, for
# each of the eight ways a picture can be turned, and the other way.
sub stored_of {
    my ($turn, $w, $h, $u, $v) = @_;
    return ($u, $v, $w - 1 - $u, $v, $w - 1 - $u, $h - 1 - $v, $u, $h - 1 - $v,
            $v, $u, $v, $h - 1 - $u, $w - 1 - $v, $h - 1 - $u, $w - 1 - $v, $u)[2 * $turn - 2, 2 * $turn - 1];
}

sub shown_of {
    my ($turn, $w, $h, $x, $y) = @_;
    return ($x, $y, $w - 1 - $x, $y, $w - 1 - $x, $h - 1 - $y, $x, $h - 1 - $y,
            $y, $x, $h - 1 - $y, $x, $h - 1 - $y, $w - 1 - $x, $y, $w - 1 - $x)[2 * $turn - 2, 2 * $turn - 1];
}

sub shown_size { my ($turn, $w, $h) = @_; return $turn >= 5 ? ($h, $w) : ($w, $h) }

# In the nearer view a dot is a whole number of pixels, or a pixel a whole
# even number of dots: whichever draws a click's reach, twice the radius and
# one, across the columns asked for.
sub step_of {
    my ($radius, $reach) = @_;
    my $per = 2 * $radius + 1;
    return $per >= $reach ? (int($per / $reach), 0) : (0, 2 * int(($reach + 2 * $per - 1) / (2 * $per)));
}

# The pixel a press gives in the nearer view when it is on the cell that
# shows this pixel: the middle of that cell, on a grid laid from the corner
# of the picture as it is shown.
sub pressed_near {
    my ($turn, $w, $h, $x, $y, $radius, $reach) = @_;
    my ($u, $v) = shown_of($turn, $w, $h, $x, $y);
    my ($wide, $high) = shown_size($turn, $w, $h);
    my ($s) = step_of($radius, $reach);
    if ($s) {
        $u = int($u / $s) * $s + int($s / 2);
        $v = int($v / (2 * $s)) * 2 * $s + $s;
        $u = $wide - 1 if $u >= $wide;
        $v = $high - 1 if $v >= $high;
    }
    return join ',', stored_of($turn, $w, $h, $u, $v);
}

my @names = qw(wide high left top across down x0 y0 num_x den_x num_y den_y);
sub view {
    my @v = Picture::Lock::Picker::_view(@_);
    return @v ? join(' ', map { "$names[$_]=$v[$_]" } 0 .. $#v) : 'none';
}

# ---- the module ------------------------------------------------------------ #

is_deeply(\@Picture::Lock::Picker::EXPORT_OK, ['pick'], 'pick can be imported, and nothing else');
ok(defined &main::pick, 'and was');
ok(!@{ $Picture::Lock::Picker::{EXPORT} ? \@Picture::Lock::Picker::EXPORT : [] }, 'nothing is imported unless it is asked for');
like(Picture::Lock::Picker::_here(), qr/\A[01]\z/, 'the system has a terminal picker or it does not: ' . Picture::Lock::Picker::_here());

# ---- how a picture lies over the cells ------------------------------------- #

is(view(4000, 3000, 1, 100, 39), 'wide=4000 high=3000 left=0 top=0 across=100 down=75 x0=0 y0=0 num_x=4000 den_x=100 num_y=3000 den_y=75',
   'a picture larger than the cells is as wide as they are, and of its shape');
is(view(4000, 3000, 6, 100, 39), 'wide=3000 high=4000 left=20 top=0 across=59 down=78 x0=0 y0=0 num_x=3000 den_x=59 num_y=4000 den_y=78',
   'one that is shown on its side is as high as they are, and set in the middle');
is(view(100, 4000, 1, 100, 39), 'wide=100 high=4000 left=49 top=0 across=2 down=78 x0=0 y0=0 num_x=100 den_x=2 num_y=4000 den_y=78',
   'a tall thin one keeps its shape too');
is(view(20, 10, 1, 100, 39), 'wide=20 high=10 left=0 top=7 across=100 down=50 x0=0 y0=0 num_x=1 den_x=5 num_y=1 den_y=5',
   'a picture smaller than the cells is drawn larger, each pixel a whole number of dots');
is(view(61, 43, 1, 80, 23), 'wide=61 high=43 left=9 top=0 across=61 down=43 x0=0 y0=0 num_x=1 den_x=1 num_y=1 den_y=1',
   'and one that fits once is drawn a dot a pixel');
is(view(1408, 768, 1, 120, 39, 16, 35), 'wide=1408 high=768 left=0 top=4 across=120 down=60 x0=0 y0=0 num_x=1408 den_x=120 num_y=768 den_y=60',
   'where a cell is known to be 16 by 35 the shape is kept on cells of that size');
is(view(1408, 768, 1, 120, 39), view(1408, 768, 1, 120, 39, 10, 20), 'and a cell of no known size is one twice as high as it is wide');
is(view(1408, 768, 1, 120, 39, 0, 35), view(1408, 768, 1, 120, 39), 'as is a cell that has only one of its two measures');
is(view(1408, 768, 1, 120, 39, 5000, 35), view(1408, 768, 1, 120, 39), 'and a cell said to be larger than any cell is');

is(view(@$_), 'none', "no view of @$_") for [100, 100, 1, 0, 10], [100, 100, 1, 10, 0], [0, 100, 1, 10, 10], [100, 0, 1, 10, 10],
                                             [100, 100, 0, 10, 10], [100, 100, 9, 10, 10];
like(view(16777216, 16777216, 1, 5000000, 5000000), qr/ across=4096 down=4096 /, 'a terminal of more cells than any has is one of 4096 a side');

# The nearer view: how closely it looks, by the radius and the columns a
# click's reach is drawn across.
for my $case ([0, 16, 'num_x=1 den_x=16'], [1, 16, 'num_x=1 den_x=6'], [4, 16, 'num_x=1 den_x=2'], [13, 16, 'num_x=1 den_x=1'],
              [40, 16, 'num_x=5 den_x=1'], [121, 16, 'num_x=15 den_x=1'], [13, 8, 'num_x=3 den_x=1'], [40, 8, 'num_x=10 den_x=1'],
              [40, 64, 'num_x=1 den_x=1'], [29524, 16, 'num_x=3690 den_x=1'], [13, 0, 'num_x=1 den_x=1'],
              [1, 8, 'num_x=1 den_x=4'], [0, 8, 'num_x=1 den_x=8'], [4, 32, 'num_x=1 den_x=4']) {
    my ($radius, $reach, $want) = @$case;
    like(view(100000, 80000, 1, 100, 39, 50000, 40000, $radius, $reach), qr/\b\Q$want\E /,
         "a radius of $radius drawn across " . ($reach || 'no stated number of') . " columns: $want");
}
is(view(4000, 3000, 1, 100, 39, 2000, 1500, 40, 16), 'wide=4000 high=3000 left=0 top=0 across=100 down=78 x0=1750 y0=1310 num_x=5 den_x=1 num_y=5 den_y=1',
   'the nearer view is about the place asked for, and begins on the grid');
is(view(4000, 3000, 1, 100, 39, 0, 0, 40, 16), 'wide=4000 high=3000 left=0 top=0 across=100 down=78 x0=0 y0=0 num_x=5 den_x=1 num_y=5 den_y=1',
   'near the first corner it begins at the corner');
is(view(4000, 3000, 1, 100, 39, 3999, 2999, 40, 16), 'wide=4000 high=3000 left=0 top=0 across=100 down=78 x0=3500 y0=2610 num_x=5 den_x=1 num_y=5 den_y=1',
   'and near the last it ends at the picture\'s end');
is(view(4000, 3000, 1, 100, 39, 99999, 99999, 40, 16), view(4000, 3000, 1, 100, 39, 3999, 2999, 40, 16), 'a place past the picture is its last pixel');
is(view(300, 200, 1, 100, 39, 150, 100, 40, 16), 'wide=300 high=200 left=20 top=9 across=60 down=40 x0=0 y0=0 num_x=5 den_x=1 num_y=5 den_y=1',
   'a picture that is all in view at that scale is shown whole, in the middle');
is(view(61, 43, 1, 100, 39, 30, 20, 0, 16), 'wide=61 high=43 left=2 top=3 across=96 down=64 x0=27 y0=18 num_x=1 den_x=16 num_y=1 den_y=16',
   'with no radius at all a pixel is sixteen columns and eight rows');
is(view(61, 43, 1, 10, 3, 30, 20, 0, 16), 'wide=61 high=43 left=2 top=0 across=6 down=6 x0=30 y0=20 num_x=1 den_x=6 num_y=1 den_y=6',
   'or as many as there are cells for');
like(view(61, 43, 1, 1, 5, 30, 20, 0, 16), qr/ left=0 top=0 across=1 down=10 x0=30 y0=18 num_x=1 den_x=2 num_y=1 den_y=2\z/,
   'on a terminal of one column a pixel is two dots, and the view is no wider than the column');

# A press. In the nearer view the same place is the same pixel whatever the
# size of the terminal, wherever the first press fell and however the
# picture is turned to be shown.
{
    my ($w, $h) = (4000, 3000);
    my (@wrong, $tried, %seen);
    for my $turn (1 .. 8) {
        for my $reach (16, 8, 32) {
            for my $radius (4, 13, 40, 121) {
                for my $place ([2013, 1507], [0, 0], [3999, 2999], [17, 2990], [3990, 5], [1234, 567]) {
                    my $want = pressed_near($turn, $w, $h, @$place, $radius, $reach);
                    for my $cells ([40, 11], [80, 23], [100, 39], [160, 47], [211, 60], [200, 10], [20, 60]) {
                        my ($u, $v) = shown_of($turn, $w, $h, @$place);
                        for my $first ([$u, $v], [$u + 3 * $radius, $v], [$u, $v > 2 * $radius ? $v - 2 * $radius : 0]) {
                            my @near = ($w, $h, $turn, @$cells, @$first, $radius, $reach);
                            my @cell = Picture::Lock::Picker::_cell(@$place, @near) or next;
                            my $got = join ',', Picture::Lock::Picker::_press(@cell, @near);
                            $tried++;
                            $seen{"$turn @$place $radius $reach"}{$got}++;
                            push @wrong, "turn $turn, @$place, radius $radius across $reach, cells @$cells, first @$first: $got and not $want" if $got ne $want;
                        }
                    }
                }
            }
        }
    }
    is("@wrong[0 .. ($#wrong > 2 ? 2 : $#wrong)]", '', "in $tried nearer views a press on the cell that shows a place is the pixel the rule gives");
    is(scalar(grep { keys %$_ != 1 } values %seen), 0, 'and it is one pixel for each place, whatever the terminal');
    cmp_ok($tried, '>', 5000, 'which is many views');
}

# The pixel a press gives is never more than a cell from the place pressed,
# and a cell is small beside the radius.
{
    my (@far, $tried);
    for my $radius (4, 13, 40, 121, 364) {
        for my $reach (8, 16) {
            my ($s) = step_of($radius, $reach);
            for my $place ([2013, 1507], [999, 2001], [3777, 13]) {
                my ($x, $y) = split /,/, pressed_near(1, 4000, 3000, @$place, $radius, $reach);
                $tried++;
                push @far, "radius $radius across $reach: @$place gives $x,$y"
                    if abs($x - $place->[0]) > $s / 2 || abs($y - $place->[1]) > $s || 2 * $s > $radius;
            }
        }
    }
    is("@far", '', "in $tried cases the pixel is within half a cell across and a whole one down of the place, and a cell is no more than half the radius high");
}

# The whole picture: a press is the pixel under the middle of its cell. The
# cell a pixel is marked in is the first that shows any of it, so the pixel
# pressed is marked in the cell pressed or, where a pixel is not much smaller
# than a cell and lies over two, in the one before it. A picture of 100 by 60
# on these cells is that case, and its third pixel is one that does.
{
    my (@wrong, $tried, $before);
    for my $turn (1 .. 8) {
        for my $size ([8, 6], [61, 43], [640, 480], [4000, 3000], [3, 900], [100, 60]) {
            my ($w, $h) = @$size;
            my ($wide, $high) = shown_size($turn, $w, $h);
            for my $cells ([80, 23], [100, 39], [200, 10], [20, 60]) {
                my @v = Picture::Lock::Picker::_view($w, $h, $turn, @$cells);
                my %v; @v{@names} = @v;
                for my $place ([0, 0], [$w - 1, 0], [0, $h - 1], [$w - 1, $h - 1], [int($w / 2), int($h / 3)], [2, 0]) {
                    my @cell = Picture::Lock::Picker::_cell(@$place, $w, $h, $turn, @$cells);
                    my ($x, $y) = Picture::Lock::Picker::_press(@cell, $w, $h, $turn, @$cells);
                    my ($u, $v) = shown_of($turn, $w, $h, @$place);
                    my ($c, $r) = ($cell[0] - $v{left}, $cell[1] - $v{top});
                    # The middle of the cell, as the rule words it: one division, rounded down.
                    my $mu = int((2 * $c + 1) * $v{num_x} / (2 * $v{den_x}));
                    my $mv = int((2 * $r + 1) * $v{num_y} / $v{den_y});
                    $mu = $wide - 1 if $mu >= $wide;
                    $mv = $high - 1 if $mv >= $high;
                    $tried++;
                    push @wrong, "turn $turn, ${w}x$h in @$cells, @$place: $x,$y" if "$x,$y" ne join ',', stored_of($turn, $w, $h, $mu, $mv);
                    my @marked = Picture::Lock::Picker::_cell($x, $y, $w, $h, $turn, @$cells);
                    my ($back, $up) = ($cell[0] - $marked[0], $cell[1] - $marked[1]);
                    $before++ if $back || $up;
                    push @wrong, "turn $turn, ${w}x$h in @$cells, @$place: the pixel pressed is marked $back cells back and $up up"
                        if $back < 0 || $back > 1 || $up < 0 || $up > 1;
                    push @wrong, "turn $turn, ${w}x$h in @$cells, @$place: a pixel that is a cell or more is marked in another cell than was pressed"
                        if ($back && $v{num_x} <= $v{den_x}) || ($up && $v{num_y} <= $v{den_y});
                }
            }
        }
    }
    is("@wrong[0 .. ($#wrong > 2 ? 2 : $#wrong)]", '', "in $tried whole views a press is the pixel under the middle of its cell, and that pixel is marked in that cell or the one before it");
    cmp_ok($before // 0, '>', 0, "it was the one before it $before times, each where a pixel lies over two cells");
}

is(join(',', Picture::Lock::Picker::_press(0, 0, 61, 43, 1, 80, 23)), '', 'a press beside the picture is no pixel');
is(join(',', Picture::Lock::Picker::_press(9, 0, 61, 43, 1, 80, 23)), '0,1', 'a press on its first cell is the pixel under the middle of that cell');
is(join(',', Picture::Lock::Picker::_press(69, 21, 61, 43, 1, 80, 23)), '60,42', 'and on its last, where the middle is past the picture, its last pixel');
is(join(',', Picture::Lock::Picker::_press(70, 21, 61, 43, 1, 80, 23)), '', 'a press past its last cell is no pixel');
is(join(',', Picture::Lock::Picker::_press(9, 22, 61, 43, 1, 80, 23)), '', 'nor is one under it');
is(join(',', Picture::Lock::Picker::_press(0, 31, 20, 10, 1, 100, 39)), '0,9', 'a picture whose dots end with a row: a press on its last row is its last row of pixels');
is(join(',', Picture::Lock::Picker::_press(0, 32, 20, 10, 1, 100, 39)), '', 'and a press on the row under that is no pixel');
is(join(',', Picture::Lock::Picker::_cell(61, 0, 61, 43, 1, 80, 23)), '', 'a pixel that is not in the picture is drawn in no cell');
is(join(',', Picture::Lock::Picker::_cell(0, 0, 4000, 3000, 1, 100, 39, 2000, 1500, 40, 16)), '', 'nor is one the nearer view does not reach');
like(eval { Picture::Lock::Picker::_view(1, 2, 3); 1 } ? 'lived' : $@, qr/\A_view takes a width, a height, a turn, the columns and the rows/, 'a view is five numbers, seven or nine');

# ---- what a view is drawn from --------------------------------------------- #

# A picture of two rows of three pixels, each of a colour of its own, as a
# BMP written here.
my @six = ([255, 0, 0], [0, 255, 0], [0, 0, 255], [255, 255, 0], [0, 255, 255], [90, 60, 30]);
my $six = do {
    my $rows = join '', map { my $row = join '', map { pack 'C3', @{ $six[$_] }[2, 1, 0] } @$_; $row . "\0" x (-length($row) % 4) } [3, 4, 5], [0, 1, 2];
    'BM' . pack('VvvV', 54 + length $rows, 0, 0, 54) . pack('VVVvvVVVVVV', 40, 3, 2, 1, 24, 0, 0, 2835, 2835, 0, 0) . $rows;
};
is_deeply([ Picture::Lock::_pixels($six) ], [ 'ok', 3, 2, join '', map { pack 'C4', @$_, 255 } @six ], 'the picture of six colours is what it was written to be');

for my $turn (1 .. 8) {
    my ($wide, $high) = shown_size($turn, 3, 2);
    my ($w, $h, $rgb) = Picture::Lock::Picker::_image($six, 1, 1, 3, 2, $turn, $wide, int(($high + 1) / 2));
    my $want = '';
    for my $v (0 .. $high - 1) {
        for my $u (0 .. $wide - 1) {
            my ($x, $y) = stored_of($turn, 3, 2, $u, $v);
            $want .= pack 'C3', @{ $six[$y * 3 + $x] };
        }
    }
    # A cell is two dots high, so at one pixel to a cell each is the average of two rows, or the last row alone.
    my $got = '';
    my ($iw, $ih, $fine) = Picture::Lock::Picker::_image($six, 1, 2, 3, 2, $turn, $wide, int(($high + 1) / 2));
    is("$iw $ih", "$wide " . 2 * int(($high + 1) / 2), "turned the way numbered $turn it is $wide by $high");
    is(unpack('H*', substr $fine, 0, length $want), unpack('H*', $want), 'and each of its pixels is where that turn puts it');
    is(unpack('H*', substr $fine, length $want), unpack('H*', $high % 2 ? substr($want, -3 * $wide) : ''), 'with its last row again where its cells reach past it');
}

{
    # Smaller: a pixel of what is drawn is the average of what it covers, to the nearest whole number.
    my ($w, $h, $rgb) = Picture::Lock::Picker::_image($six, 1, 1, 3, 2, 1, 1, 1);
    my @mean = map { my $k = $_; my $sum = 0; $sum += $_->[$k] for @six; int(($sum * 255 + 6 * 255 / 2) / (6 * 255)) } 0 .. 2;
    is_deeply([ $w, $h, unpack 'C*', $rgb ], [ 1, 1, @mean ], 'six pixels under one are their average');
    # Larger: each pixel is the one it lies in.
    ($w, $h, $rgb) = Picture::Lock::Picker::_image($six, 4, 4, 3, 2, 1, 3, 1);
    is("$w $h", '12 4', 'three cells of four pixels each way are twelve by four');
    is(unpack('H*', substr $rgb, 0, 36), unpack('H*', join '', map { pack('C3', @{ $six[$_] }) x 4 } 0 .. 2), 'and each pixel of the picture is four of them across');
    is(substr($rgb, 0, 36), substr($rgb, 36, 36), 'and two down');
    is(unpack('H*', substr $rgb, 72, 36), unpack('H*', join '', map { pack('C3', @{ $six[$_] }) x 4 } 3 .. 5), 'and the second row follows');
    ($w, $h, $rgb) = Picture::Lock::Picker::_image($six, 1, 1, 9, 9, 1, 3, 1);
    is(unpack('H*', $rgb), '00' x ($w * $h * 3), 'a view made for another picture is drawn as nothing');
    is(scalar(() = Picture::Lock::Picker::_image($six, 1, 1, 3, 2, 1, 0, 1)), 0, 'and no view is no picture');
    like(eval { Picture::Lock::Picker::_image('not a picture', 1, 1, 3, 2, 1, 3, 1); 1 } ? 'lived' : $@, qr/\A_image: \Q$message{PICLOCK_E_IMAGE}\E/, 'what is not a picture is refused');
}

{
    # Where the picture is see-through a pattern of two greys shows, a square of it to each half of a cell.
    my $clear = slurp("$dir/png-t6-d8.png");
    my ($said, $cw, $ch, $rgba) = Picture::Lock::_pixels($clear);
    is(substr($rgba, 3, 1), "\0", 'the corner of the see-through picture is wholly clear');
    my ($w, $h, $rgb) = Picture::Lock::Picker::_image($clear, 2, 2, $cw, $ch, 1, $cw, int(($ch + 1) / 2));
    is(unpack('H*', substr $rgb, 0, 12), '383838383838585858585858', 'and is drawn as the first grey and then the second, a cell at a time');
    is(unpack('H*', substr $rgb, 6 * $cw, 6), '585858585858', 'and the other way round half a cell down');
}

# ---- what a cell is drawn as ------------------------------------------------ #

# A picture of 160 by 46 on 80 columns is two pixels to a column and four to a
# row, so each quarter of a cell is one pixel across and two down. The first
# sixteen cells of its first row are every way four quarters can be white or
# black: the first quarter is white where 1 is in the cell's number, the
# second where 2 is, the third where 4 is and the last where 8 is.
{
    my ($w, $h) = (160, 46);
    my @rows = map { "\0" x ($w * 3) } 1 .. $h;
    for my $k (0 .. 15) {
        for my $q (grep { $k & (1 << $_) } 0 .. 3) {
            my ($x, $y) = (2 * $k + ($q & 1), $q & 2 ? 2 : 0);
            substr($rows[$_], 3 * $x, 3) = "\xFF\xFF\xFF" for $y, $y + 1;
        }
    }
    my $data = join '', reverse @rows;
    my $quarters = 'BM' . pack('VvvV', 54 + length $data, 0, 0, 54) . pack('VVVvvVVVVVV', 40, $w, $h, 1, 24, 0, 0, 2835, 2835, 0, 0) . $data;
    is(join(' ', (Picture::Lock::_pixels($quarters))[0 .. 2]), 'ok 160 46', 'the picture of quarters is what it was written to be');
    my %lies; @lies{@names} = Picture::Lock::Picker::_view($w, $h, 1, 80, 23);
    is("$lies{left} $lies{across} $lies{num_x}/$lies{den_x} $lies{num_y}/$lies{den_y}", '0 80 160/80 46/23', 'and lies two pixels to a column and two to a dot');
    my $at = "\e[" . ($lies{top} + 1) . ';1H';
    my $drawn = sub {
        my (undef, undef, undef, $said) = Picture::Lock::Picker::_session(image_bytes => $quarters, script => ['q'], cols => 80, rows => 24,
            radius => 4, count => 4, @_);
        my ($row) = $said =~ /\Q$at\E(.*?)\e\[0m/s;
        (my $letters = $row // '') =~ s/\e\[[0-9;]*m//g;
        return ($row // '', $letters);
    };
    my @shape = (' ', "\xE2\x96\x98", "\xE2\x96\x9D", "\xE2\x96\x80", "\xE2\x96\x96", "\xE2\x96\x8C", "\xE2\x96\x9E", "\xE2\x96\x9B");
    my $want = join '', map { $_ & 8 ? $shape[~$_ & 7] : $shape[$_] } 0 .. 15;

    my ($row, $letters) = $drawn->();
    is(substr($letters, 0, length $want), $want, 'each of the sixteen is the shape of its white quarters, or of its black ones where the last quarter is white');
    is(index($row, "\e[48;2;0;0;0m \e[38;2;255;255;255m\xE2\x96\x98"), 0, 'in the colours they are: black behind, set once, and white for the quarter');
    like($row, qr/\e\[38;2;0;0;0m\e\[48;2;255;255;255m\xE2\x96\x9B/, 'and the other way about where only the last quarter is white');
    ($row, $letters) = $drawn->(colours => 1);
    is(substr($letters, 0, length $want), $want, 'in 256 colours the shapes are the same');
    is(index($row, "\e[48;5;16m \e[38;5;231m\xE2\x96\x98"), 0, 'black is the colour numbered 16 and white the one numbered 231');
    ($row, $letters) = $drawn->(blocks => 0);
    is(substr($letters, 0, 16), ' ' x 16, 'with no blocks a cell is a space of one colour');
    is(index($row, "\e[48;2;0;0;0m \e[48;2;64;64;64m  \e[48;2;128;128;128m "), 0, 'which is the average of the cell: a quarter of it white, a quarter, and a half');
    ($row, $letters) = $drawn->(colours => 0);
    my @heavy = (' ', ':', '+', '#', '@');
    is(substr($row, 0, 16), join('', map { my $k = $_; $heavy[ scalar grep { $k & (1 << $_) } 0 .. 3 ] } 0 .. 15),
        'with no colour a cell is a letter, a heavier one the more of it is white');
}

# ---- the asking ------------------------------------------------------------ #

my $enter = "\e[?1049h\e[?25l\e[?1000h\e[?1006h\e[2J";
my $leave = "\e[?1006l\e[?1000l\e[0m\e[?25h\e[?1049l";

sub press { my ($c, $r, $button) = @_; $button //= 0; return ("\e[<$button;" . ($c + 1) . ';' . ($r + 1) . 'M', "\e[<$button;" . ($c + 1) . ';' . ($r + 1) . 'm') }

# Whether what was written holds something. What was written is megabytes, and is not printed when it does not.
sub wrote { my ($said, $what) = @_; return ref $what ? scalar($said =~ $what) : index($said, $what) >= 0 }

# A session at a terminal of 80 by 24 that shows characters in every colour,
# unless it is said otherwise. What comes back: how it ended, why, the clicks
# as text, and what was written.
sub asked {
    my ($script, %with) = @_;
    my ($status, $why, $clicks, $said) = Picture::Lock::Picker::_session(
        image_bytes => $scene, cols => 80, rows => 24, radius => 4, script => $script, %with);
    return ($status, $why, join(' ', map { "$_->[0],$_->[1]" } @$clicks), $said);
}

# The click two presses make: one on the whole picture and one on the nearer view it opens.
sub click_of {
    my ($c1, $r1, $c2, $r2, %with) = @_;
    my @cells = ($with{cols} // 80, ($with{rows} // 24) - 1);
    my ($w, $h) = ($with{w} // $scene_w, $with{h} // $scene_h);
    my ($u, $v) = Picture::Lock::Picker::_press($c1, $r1, $w, $h, 1, @cells) or die "the press at $c1,$r1 is beside the picture";
    my ($x, $y) = Picture::Lock::Picker::_press($c2, $r2, $w, $h, 1, @cells, $u, $v, $with{radius} // 4, $with{reach} // 16)
        or die "the press at $c2,$r2 is beside the nearer view";
    return "$x,$y";
}

my @four = ([40, 10, 40, 10], [20, 5, 30, 12], [60, 18, 10, 5], [30, 3, 70, 20]);
my $four = join ' ', map { click_of(@$_) } @four;
my @four_presses = map { press(@$_[0, 1]), press(@$_[2, 3]) } @four;

{
    my ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4);
    is($status, $DONE, 'four clicks were asked for and made');
    is($why, '', 'with nothing to say of it');
    is($clicks, $four, "and they are the pixels pressed: $four");
    is(substr($said, 0, length $enter), $enter, 'the terminal is given a screen of its own, told to hide its cursor and to tell of the mouse');
    is(substr($said, -length $leave), $leave, 'and all of that is undone at the end');
    is(scalar(() = $said =~ /\Q$enter\E/g), 1, 'once');
    is(scalar(() = $said =~ /\e\[0m\e\[2J/g), 8, 'it was drawn eight times: the whole picture and a nearer view for each click but the last');
    ok(wrote($said, "\e[24;1Hclick 1 of 4: press to look closer.  q: leave"), 'the words on the last row say which click and what a press does');
    ok(wrote($said, "\e[24;1Hclick 1 of 4: press the place.  esc: back.  q: leave"), 'and in the nearer view that a press is the click');
    ok(wrote($said, "\e[24;1Hclick 2 of 4: press to look closer.  u: take one back.  q: leave"), 'and after a click that it can be taken back');
    my (undef, undef, undef, $narrow) = asked([ 'q' ], count => 4, cols => 30);
    my ($words) = $narrow =~ /\e\[24;1H([^\e]*)/;
    is($words, substr('click 1 of 4: press to look closer.  q: leave', 0, 29), 'on a terminal of 30 columns the words are cut to 29: the last cell of the row is not written in');
    ok(!wrote($said, "\e[38;2;255;255;255;48;2;200;0;0mx"), 'no mark of a click is drawn');
    ok(wrote($said, qr/\e\[38;2;\d+;\d+;\d+m/), 'it is drawn in colours given outright');
    ok(wrote($said, qr/\xE2\x96[\x80\x8C\x96\x98\x9B\x9D\x9E]/), 'in the quarters of a cell');
}

{
    # The same presses, each kind of terminal: the clicks do not change.
    my %kinds = ('256 colours' => [ colours => 1 ], 'no colour' => [ colours => 0 ], 'no blocks' => [ blocks => 0 ],
                 'no colour and no blocks' => [ colours => 0, blocks => 0 ]);
    for my $kind (sort keys %kinds) {
        my ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4, @{ $kinds{$kind} });
        is("$status $clicks", "$DONE $four", "a terminal of $kind gives the same clicks");
        my %with = @{ $kinds{$kind} };
        if (exists $with{colours} && $with{colours} == 1) {
            ok(wrote($said, qr/\e\[[34]8;5;\d+m/), 'in colours by their number');
            ok(!wrote($said, qr/\e\[[34]8;2;/), 'and none given outright');
        }
        if (exists $with{colours} && $with{colours} == 0) {
            ok(!wrote($said, qr/\e\[[34]8;/), 'with no colour at all');
            ok(wrote($said, qr/[.:=+*#%@]{5}/), 'in characters by how light each cell is');
        }
        ok(!wrote($said, "\xE2\x96"), 'and no block is written') if exists $with{blocks} || (exists $with{colours} && !$with{colours});
    }
}

{
    # The marks of clicks, where they were asked for.
    my ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4, marks => 1);
    is("$status $clicks", "$DONE $four", 'with marks asked for the clicks are the same');
    my @frames = split /\e\[0m\e\[2J/, $said;
    my $mark = "\e[38;2;255;255;255;48;2;200;0;0mx";
    is(scalar(() = $frames[1] =~ /\Q$mark\E/g), 0, 'before any click no mark is drawn');
    is(scalar(() = $frames[3] =~ /\Q$mark\E/g), 1, 'after one click one mark is');
    is(scalar(() = $frames[7] =~ /\Q$mark\E/g), 3, 'and after three, three');
    ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4, marks => 1, colours => 0);
    ok(wrote((split /\e\[0m\e\[2J/, $said)[7], 'X') && !wrote((split /\e\[0m\e\[2J/, $said)[1], 'X'), 'where there is no colour a mark is a letter');
}

{
    # What is not a press on the picture, and what is not a press at all.
    my @around = (
        [ 'a press beside the picture',            press(0, 0) ],
        [ 'a press on the row of words',           press(40, 23) ],
        [ 'a press past the terminal',             "\e[<0;500;500M" ],
        [ 'the button let go',                     "\e[<0;41;11m" ],
        [ 'the wheel',                             "\e[<64;41;11M", "\e[<65;41;11M" ],
        [ 'a move with the button held',           "\e[<32;41;11M" ],
        [ 'the middle button',                     press(40, 10, 1) ],
        [ 'a key that does nothing',               'x', 'Z', '7', "\t" ],
        [ 'what a terminal says of itself',        "\e[?62;4c", "\e[>0;95;0c" ],
        [ 'an answer in a string',                 "\e]11;rgb:0000/0000/0000\e\\" ],
        [ 'a key with a letter after an escape',   "\ea" ],
        [ 'a function key',                        "\e[15~", "\eOP" ],
        [ 'an escape and a bracket and no more',   "\e[" ],
        [ 'a press with a number missing',         "\e[<0;41M" ],
        [ 'an arrow with nothing to point with yet, and the space bar', ' ' ],
    );
    for my $case (@around) {
        my ($what, @bytes) = @$case;
        my ($status, $why, $clicks) = asked([ @bytes, @four_presses ], count => 4);
        is("$status $clicks", "$DONE $four", "$what changes nothing");
    }
    my ($status, $why, $clicks) = asked([ "\e[M" . chr(32) . chr(33 + 40) . chr(33 + 10), "\e[M" . chr(35) . chr(33 + 40) . chr(33 + 10),
                                           press(40, 10), @four_presses[4 .. $#four_presses] ], count => 4);
    is("$status $clicks", "$DONE $four", 'a press told the older way, in three bytes, is a press, and its letting go is not');
}

{
    # Back from the nearer view, with nothing recorded.
    for my $back ([ 'escape', "\e" ], [ 'b', 'b' ], [ 'B', 'B' ], [ 'the right button', "\e[<2;5;5M" ]) {
        my ($status, $why, $clicks, $said) = asked([ press(10, 3), $back->[1], @four_presses ], count => 4);
        is("$status $clicks", "$DONE $four", "$back->[0] goes back from the nearer view and no click is made");
    }
    my ($status, $why, $clicks) = asked([ "\e", 'b', @four_presses ], count => 4);
    is("$status $clicks", "$DONE $four", 'and on the whole picture there is nowhere to go back to');
}

{
    # One taken back.
    my @wrong = (press(65, 20), press(15, 5));
    for my $undo ([ 'u', 'u' ], [ 'U', 'U' ], [ 'backspace', "\x7f" ], [ 'control and h', "\x08" ]) {
        my ($status, $why, $clicks) = asked([ @four_presses[0 .. 3], @wrong, $undo->[1], @four_presses[4 .. 15] ], count => 4);
        is("$status $clicks", "$DONE $four", "$undo->[0] takes the last click back");
    }
    my ($status, $why, $clicks) = asked([ 'u', 'u', @four_presses ], count => 4);
    is("$status $clicks", "$DONE $four", 'with none made there is none to take back');
    ($status, $why, $clicks) = asked([ @four_presses[0 .. 1], 'u', @four_presses[2 .. 15] ], count => 4);
    is("$status $clicks", "$DONE $four", 'in the nearer view it does nothing: the press that follows is the click');
}

{
    # Leaving.
    for my $quit ([ 'q', 'q' ], [ 'Q', 'Q' ], [ 'control and c', "\x03" ], [ 'control and d', "\x04" ]) {
        my ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 5], $quit->[1], @four_presses ], count => 4);
        is("$status [$clicks] [$why]", "$REFUSED [] []", "$quit->[0] leaves, and no click is given");
        is(substr($said, -length $leave), $leave, 'and the terminal is put back');
    }
    my ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 5] ], count => 4);
    is("$status [$clicks]", "$REFUSED []", 'a terminal that ends is one that was left');
    is(substr($said, -length $leave), $leave, 'and it is put back');
    ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 5], undef, @four_presses ], count => 4);
    is("$status [$clicks]", "$REFUSED []", 'so is a signal to end');
    is(substr($said, -length $leave), $leave, 'and the terminal is put back before the signal does what it was sent to do');
    ($status, $why, $clicks, $said) = asked([], count => 4);
    is("$status [$clicks]", "$REFUSED []", 'and one with nothing to say at all');
    is($said, "$enter\e[0m\e[2J" . (split /\e\[0m\e\[2J/, $said, 2)[1], 'which was drawn once');
}

{
    # The keys alone: a pointer that starts in the middle, and the space bar.
    my ($mc, $mr) = (40, 11);
    my $want = join ' ', click_of($mc, $mr, $mc, $mr), click_of($mc + 20, $mr, $mc + 20, $mr), click_of($mc + 20, $mr + 8, $mc + 19, $mr + 8),
                         click_of($mc, $mr + 8, $mc, $mr + 7);
    my @keys = ("\e[C", ' ', ' ',   ('l') x 20, ' ', ' ',   ("\e[B") x 8, ' ', 'h', ' ',   ("\eOD") x 19, ' ', 'k', ' ');
    my ($status, $why, $clicks, $said) = asked(\@keys, count => 4);
    is("$status $clicks", "$DONE $want", "arrows and letters move a pointer and the space bar presses where it is: $want");
    my $pointer = "\e[38;2;0;0;0;48;2;255;255;255m+";
    my @frames = split /\e\[0m\e\[2J/, $said;
    ok(!wrote($frames[1], $pointer), 'there is no pointer until a key asks for one');
    is(scalar(() = $frames[2] =~ /\Q$pointer\E/g), 1, 'the first arrow shows it');
    ok(wrote($frames[4], "\e[12;41H") && wrote($frames[4], "\e[12;42H$pointer"), 'and a move draws the cell it left, in the middle of the terminal, and then the pointer one cell on');
    cmp_ok(length($frames[4]) - length($frames[1]), '<', 6000, 'and twenty moves write little more than the picture once: it is not drawn again for each');
    ($status, $why, $clicks) = asked([ "\e[A", ("\e[A") x 40, ("\e[D") x 100, ' ', "\e", ("\e[B") x 40, ("\e[C") x 100, ' ', 'q' ], count => 4);
    is("$status [$clicks]", "$REFUSED []", 'the pointer stops at the edges of the terminal, and a press where there is no picture is no press');
    ($status, $why, $clicks, $said) = asked([ "\e[C", 'q' ], count => 4, colours => 0);
    @frames = split /\e\[0m\e\[2J/, $said;
    ok(!wrote($frames[1], 'O') && wrote($frames[2], 'O'), 'where there is no colour the pointer is a letter');
}

{
    # As many as the person likes: enter says that is all of them.
    my ($status, $why, $clicks, $said) = asked([ @four_presses, "\r" ]);
    is("$status $clicks", "$DONE $four", 'with no number asked for, enter ends it');
    ok(wrote($said, "\e[24;1Hclick 1: press to look closer.  enter: done.  q: leave"), 'and the words say so');
    ok(wrote($said, "\e[24;1Hclick 4: press to look closer.  enter: done.  u: take one back.  q: leave"), 'with every key there is, they are whole in 80 columns');
    ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 11], "\r", "\n", @four_presses[12 .. 15], "\n" ]);
    is("$status $clicks", "$DONE $four", 'three are not enough, and it goes on');
    ok(wrote($said, "\e[24;1H$message{PICLOCK_E_CLICK_COUNT}.  click 4: press to look closer."), 'and says why, before the words');
    is(scalar(() = $said =~ /\Q$message{PICLOCK_E_CLICK_COUNT}\E/g), 2, 'for each time it was asked to end');
    ($status, $why, $clicks) = asked([ @four_presses[0 .. 1], "\r", @four_presses[2 .. 15], "\r" ]);
    is("$status $clicks", "$DONE $four", 'in the nearer view enter does nothing');
    my @sixteen = map { [ 12 + 3 * $_, 2 + $_, 40, 11 ] } 0 .. 15;
    ($status, $why, $clicks) = asked([ map { press(@$_[0, 1]), press(@$_[2, 3]) } @sixteen ]);
    is("$status $clicks", "$DONE " . join(' ', map { click_of(@$_) } @sixteen), 'sixteen are all there can be, and end it themselves');
}

{
    # Clicks that are new: asked for twice.
    my ($status, $why, $clicks, $said) = asked([ @four_presses, "\r", @four_presses ], enrol => 1);
    is("$status $clicks", "$DONE $four", 'new clicks are made twice');
    ok(wrote($said, "\e[24;1Hagain, click 1 of 4: press to look closer.  q: leave"), 'and the second time the words say again, and how many');
    ($status, $why, $clicks, $said) = asked([ @four_presses, "\r", @four_presses ], enrol => 1, count => 9);
    is("$status $clicks", "$DONE $four", 'a number given with them is not looked at: how many is the person\'s to choose');

    # The second time one click is two cells to the right, which is one pixel and inside the radius of four.
    my @near = map { [@$_] } @four;
    $near[2][2] += 2;
    ($status, $why, $clicks) = asked([ @four_presses, "\r", map { press(@$_[0, 1]), press(@$_[2, 3]) } @near ], enrol => 1);
    is("$status $clicks", "$DONE $four", 'a second set within the radius of the first is the same clicks, and it is the first that is given');
    isnt(join(' ', map { click_of(@$_) } @near), $four, 'though it was not the same pixels');

    # Exactly the radius away, across or down, is still the same click. One pixel more is not.
    for my $edge ([ 'four pixels across', 2, 8, 4, 0, 1 ], [ 'four pixels down', 3, 4, 0, 4, 1 ],
                  [ 'five pixels across', 2, 10, 5, 0, 0 ], [ 'five pixels down', 3, 5, 0, 5, 0 ]) {
        my ($what, $index, $by, $dx, $dy, $same) = @$edge;
        my @moved = map { [@$_] } @four;
        $moved[2][$index] += $by;
        my ($x0, $y0) = split /,/, click_of(@{ $four[2] });
        my ($x1, $y1) = split /,/, click_of(@{ $moved[2] });
        is(join(',', $x1 - $x0, $y1 - $y0), "$dx,$dy", "a press moved $by cells is $what away");
        my ($status, $why, $clicks, $said) = asked([ @four_presses, "\r", map { press(@$_[0, 1]), press(@$_[2, 3]) } @moved ], enrol => 1);
        if ($same) {
            is("$status $clicks", "$DONE $four", "a second set with one click $what from the first is at the radius, and is the same clicks");
        }
        else {
            ok($status == $REFUSED && $clicks eq '' && wrote($said, 'those were not the same clicks, so begin again'),
                "one with a click $what away is past it: the asking begins again");
        }
    }

    # And one that is not: the asking begins again.
    my @far = map { [@$_] } @four;
    $far[2][2] += 12;
    my @other = ([10, 10, 40, 11], [30, 4, 20, 9], [50, 16, 60, 3], [65, 20, 30, 18], [15, 15, 15, 15]);
    my @other_presses = map { press(@$_[0, 1]), press(@$_[2, 3]) } @other;
    ($status, $why, $clicks, $said) = asked([ @four_presses, "\r", (map { press(@$_[0, 1]), press(@$_[2, 3]) } @far), @other_presses, "\r", @other_presses ], enrol => 1);
    is("$status $clicks", "$DONE " . join(' ', map { click_of(@$_) } @other), 'a second set outside the radius begins the asking again, and what is given is what was then made twice');
    ok(wrote($said, "\e[24;1Hthose were not the same clicks, so begin again.  click 1: press to look closer."), 'and the words say why');

    # Clicks an enrolment refuses are refused here, before they are asked for again.
    my @one_place = map { [ 40, 10, 40 + $_, 10 ] } 0, 1, 0, 1;
    ($status, $why, $clicks, $said) = asked([ (map { press(@$_[0, 1]), press(@$_[2, 3]) } @one_place), "\r", @four_presses, "\r", @four_presses ], enrol => 1);
    is("$status $clicks", "$DONE $four", 'four clicks in one place are not asked for again: the asking begins again');
    ok(wrote($said, "\e[24;1H$message{PICLOCK_E_CLICK_PLACES}.  click 1: press to look"), 'with what an enrolment says of them');
    is(scalar(() = $said =~ /again, click 1 of 4/g), 2, 'and they were never asked for a second time: only the four that followed were, on the whole picture and on the nearer view');
}

{
    # The terminal changes size.
    my @first = @four_presses[0 .. 7];
    my @big = ([60, 20, 60, 20], [80, 28, 40, 12]);
    my $want = join ' ', (map { click_of(@$_) } @four[0, 1]), map { click_of(@$_, cols => 120, rows => 40) } @big;
    my ($status, $why, $clicks, $said) = asked([ @first, [120, 40], map { press(@$_[0, 1]), press(@$_[2, 3]) } @big ], count => 4);
    is("$status $clicks", "$DONE $want", 'after the terminal grows, a press is on the picture as it is then drawn');
    ok(wrote($said, "\e[40;1Hclick 3 of 4"), 'and the words are on its new last row');
    ($status, $why, $clicks) = asked([ @four_presses[0 .. 1], [120, 40], press(60, 20), [80, 24], @four_presses[4 .. 15] ], count => 4);
    my ($u, $v) = Picture::Lock::Picker::_press(40, 10, $scene_w, $scene_h, 1, 80, 23);
    my $moved = join ',', Picture::Lock::Picker::_press(60, 20, $scene_w, $scene_h, 1, 120, 39, $u, $v, 4, 16);
    is("$status $clicks", "$DONE $moved " . join(' ', map { click_of(@$_) } @four[1 .. 3]), 'in the nearer view it is still about the same place');
    ($status, $why, $clicks, $said) = asked([ [1, 1], press(0, 0), [3, 1], press(1, 0), [0, 0], [80, 24], @four_presses ], count => 4);
    is("$status $clicks", "$DONE $four", 'a terminal too small to draw in draws nothing, and is asked again when it grows');
}

{
    # What cannot be asked for.
    for my $bad ([ 'a turn of 0', turn => 0 ], [ 'a turn of 9', turn => 9 ], [ 'seventeen clicks', count => 17 ]) {
        my ($what, @with) = @$bad;
        my ($status, $why, $clicks, $said) = asked(\@four_presses, @with);
        is("$status [$why] [$clicks] [$said]", "$USAGE [the picker was asked for what it cannot give] [] []", "$what: nothing is written and it says so");
    }
    # A terminal that cannot be written to.
    for my $writes (0, 1, 2, 5) {
        my ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4, writes => $writes);
        is("$status [$why] [$clicks]", "$USAGE [the terminal could not be written to] []", "a terminal that takes $writes writes and then no more: it says so");
    }
    # No memory, at each place memory is asked for. It is asked for in two
    # places: the pixels of the picture are Image::Pixels' memory, and what
    # the picker itself holds is this module's. Each is starved in turn.
    my (%seen, $n, $m);
    for ($m = 0; $m < 400; $m++) {
        Image::Pixels::_allocator_hook($m);
        my @got = eval { asked(\@four_presses, count => 4) };
        my $died = $@;
        Image::Pixels::_allocator_restore();
        last if !$died && $got[0] == $DONE && $got[2] eq $four;
        $seen{ $died =~ /\A_session: \Q$message{PICLOCK_E_MEMORY}\E/ ? 'the picture itself could not be read' : "odd: $died @got[0 .. 2]" }++;
    }
    cmp_ok($m, '>', 0, "with no memory for the picture, at each of $m places in turn");
    cmp_ok($m, '<', 400, 'and with enough it is drawn');
    is(join(', ', sort keys %seen), 'the picture itself could not be read', 'it is said that the picture could not be read, and no click is given');
    Image::Pixels::_allocator_hook(-1);
    asked(\@four_presses, count => 4);
    is(Image::Pixels::_allocator_live(), 0, 'and none of the picture\'s memory is still held when it is done');
    Image::Pixels::_allocator_restore();

    %seen = ();
    my $live = Picture::Lock::_allocator_live();
    for ($n = 0; $n < 400; $n++) {
        Picture::Lock::_allocator_hook($n);
        my @got = eval { asked(\@four_presses, count => 4) };
        my $died = $@;
        Picture::Lock::_allocator_restore();
        if ($died) {
            $seen{"died: $died"}++;
            next;
        }
        last if $got[0] == $DONE && $got[2] eq $four;
        $seen{ "$got[0] [$got[1]] [$got[2]]" eq "$USAGE [there is no memory to show the picture with] []" ? 'it said so' : "odd: @got[0 .. 2]" }++;
    }
    cmp_ok($n, '>', 10, "with no memory for the picker, at each of $n places in turn");
    is(join(', ', sort keys %seen), 'it said so', 'the picker says there is none, and gives no click');
    Picture::Lock::_allocator_hook(-1);
    asked(\@four_presses, count => 4);
    is(Picture::Lock::_allocator_live(), $live, 'and nothing it asked for is still held when it is done');
    Picture::Lock::_allocator_restore();
}

# ---- a terminal that is sent pictures --------------------------------------- #

# What iTerm2 is sent: where, the cells it is to cover, and the file.
sub pictures_sent {
    my ($said) = @_;
    my @sent;
    while ($said =~ /\e\[(\d+);(\d+)H\e\]1337;File=inline=1;size=(\d+);width=(\d+);height=(\d+);preserveAspectRatio=0:([A-Za-z0-9+\/]*={0,2})\a/g) {
        push @sent, { row => $1 - 1, col => $2 - 1, size => $3, across => $4, down => $5, file => MIME::Base64::decode_base64($6) };
    }
    return @sent;
}

{
    my @pixel = ([40, 10, 40, 10], [20, 5, 30, 12], [60, 18, 12, 5], [30, 3, 60, 20]);
    my $want = join ' ', map { click_of(@$_, reach => 8) } @pixel;
    my @presses = map { press(@$_[0, 1]), press(@$_[2, 3]) } @pixel;
    my ($status, $why, $clicks, $said) = asked(\@presses, count => 4, pictures => $ITERM, cell_wide => 16, cell_high => 35);
    is("$status $clicks", "$DONE $want", "a terminal that shows pictures gives the clicks of a nearer view half as close: $want");
    my @sent = pictures_sent($said);
    is(scalar @sent, 8, 'each time it is drawn it is sent one picture');
    is(scalar(() = $said =~ /\e\]1337;/g), 8, 'and nothing else of that kind');
    unlike($said, qr/\xE2\x96|\e\[[34]8;/, 'and no character of the picture is written');
    is(scalar(grep { $_->{size} != length $_->{file} } @sent), 0, 'each says how long its file is');
    is(substr($said, -length $leave), $leave, 'and the terminal is put back at the end');

    # The first is the whole picture. It is a PNG, and what this dist's own reader of PNGs makes of it, which the corpus
    # holds to another reader, is the view as the picker draws it.
    my @whole = Picture::Lock::Picker::_view($scene_w, $scene_h, 1, 80, 23, 16, 35);
    my %whole; @whole{@names} = @whole;
    my $first = $sent[0];
    is("$first->{col} $first->{row} $first->{across} $first->{down}", "$whole{left} $whole{top} $whole{across} " . int(($whole{down} + 1) / 2),
       'it is put at the first cell of the view and told to cover every cell of it');
    is(substr($first->{file}, 0, 8), "\x89PNG\r\n\x1a\n", 'it is a PNG');
    my ($read, $pw, $ph, $rgba) = Picture::Lock::_pixels($first->{file});
    is($read, 'ok', 'that is read whole, its checks with it');
    my ($per_w, $per_h) = ($pw / $whole{across}, $ph / int(($whole{down} + 1) / 2));
    is("$per_w $per_h", '4 8', 'of four pixels by eight to a cell: no more than the picture has under a cell, and no fewer than keep it sharp');
    my ($iw, $ih, $rgb) = Picture::Lock::Picker::_image($scene, $per_w, $per_h, $scene_w, $scene_h, 1, 80, 23, 16, 35);
    (my $flat = $rgba) =~ s/(...)./$1/gs;
    is("$pw $ph", "$iw $ih", 'the size the view is at that many pixels to a cell');
    ok($flat eq $rgb, 'and its pixels are the view\'s, every one');
    unlike($rgba, qr/\A(?:...\xFF)*...[^\xFF]/s, 'all of them solid');

    # The second is the nearer view.
    my ($u, $v) = Picture::Lock::Picker::_press(40, 10, $scene_w, $scene_h, 1, 80, 23, 16, 35);
    my @near = ($scene_w, $scene_h, 1, 80, 23, $u, $v, 4, 8);
    my %near; @near{@names} = Picture::Lock::Picker::_view(@near);
    is("$sent[1]{col} $sent[1]{row} $sent[1]{across} $sent[1]{down}", "$near{left} $near{top} $near{across} " . int(($near{down} + 1) / 2), 'the second covers the nearer view');
    ($read, $pw, $ph, $rgba) = Picture::Lock::_pixels($sent[1]{file});
    ($iw, $ih, $rgb) = Picture::Lock::Picker::_image($scene, $pw / $near{across}, $ph / int(($near{down} + 1) / 2), @near);
    ($flat = $rgba) =~ s/(...)./$1/gs;
    ok($read eq 'ok' && "$pw $ph" eq "$iw $ih" && $flat eq $rgb, 'and its pixels are that view\'s');
}

{
    # How fine the picture is: as fine as the screen, no finer than the picture, and never more than a picture may be.
    # A picture of 100 by 75, written here, which a terminal of 400 by 300 draws four dots to a pixel over 400 by 150 cells.
    my $big = do {
        my $rows = join '', map { my $y = $_; join '', map { pack 'C3', ($_ * 2) & 255, ($y * 3) & 255, ($_ + $y) & 255 } 0 .. 99 } 0 .. 74;
        'BM' . pack('VvvV', 54 + length $rows, 0, 0, 54) . pack('VVVvvVVVVVV', 40, 100, 75, 1, 24, 0, 0, 2835, 2835, 0, 0) . $rows;
    };
    is(join(' ', (Picture::Lock::_pixels($big))[0 .. 2]), 'ok 100 75', 'the larger picture is what it was written to be');
    for my $case ([ 'a cell of 16 by 35', 16, 35, 4, 8 ], [ 'a cell of 2 by 5', 2, 5, 2, 5 ], [ 'a cell of no known size', 0, 0, 4, 8 ]) {
        my ($what, $cw, $ch, $want_w, $want_h) = @$case;
        my (undef, undef, undef, $said) = asked([ 'q' ], count => 4, pictures => $ITERM, cell_wide => $cw, cell_high => $ch);
        my ($sent) = pictures_sent($said);
        my (undef, $pw, $ph) = Picture::Lock::_pixels($sent->{file});
        is(join(' ', $pw / $sent->{across}, $ph / $sent->{down}), "$want_w $want_h", "$what: $want_w by $want_h pixels of the picture to a cell");
    }
    my (undef, undef, undef, $said) = Picture::Lock::Picker::_session(image_bytes => $big, script => ['q'], cols => 400, rows => 300, radius => 4,
        count => 4, pictures => $ITERM, cell_wide => 16, cell_high => 35);
    my ($sent) = pictures_sent($said);
    my (undef, $pw, $ph) = Picture::Lock::_pixels($sent->{file});
    is("$sent->{across} $sent->{down}", '400 150', 'over 400 by 150 cells of 16 by 35');
    cmp_ok($pw * $ph, '<=', 1600000, "it is $pw by $ph: no more pixels than a picture sent to a terminal may have");
    cmp_ok($pw * $ph, '>', 800000, 'and not far short of it');
    is(join(' ', $pw % $sent->{across}, $ph % $sent->{down}), '0 0', 'and still a whole number of pixels to a cell each way');
}

{
    # Marks and the pointer are characters written over the picture, and a move of the pointer sends one cell again.
    my ($status, $why, $clicks, $said) = asked([ press(40, 10), press(40, 10), "\e[C", 'l', 'q' ], count => 4, pictures => $ITERM, marks => 1, cell_wide => 8, cell_high => 16);
    my @frames = split /\e\[0m\e\[2J/, $said;
    ok(wrote($frames[3], qr/\e\]1337;File=[^\a]*\a\e\[\d+;\d+H\e\[38;2;255;255;255;48;2;200;0;0mx\e\[0m/), 'the mark of a click is written over the picture');
    ok(wrote($frames[4], "\e[12;41H\e[38;2;0;0;0;48;2;255;255;255m+"), 'and so is the pointer');
    my ($move) = $frames[4] =~ /(\e\[12;41H\e\]1337;File=inline=1;size=\d+;width=1;height=1;preserveAspectRatio=0:[^\a]*\a\e\[0m\e\[12;42H\e\[38;2;0;0;0;48;2;255;255;255m\+\e\[0m)/;
    ok(defined $move, 'a move of the pointer sends the one cell it left, as a picture of that cell, and draws it where it now is');
    my ($patch) = pictures_sent($move // '');
    is(join(' ', (Picture::Lock::_pixels($patch->{file} // ''))[0 .. 2]), 'ok 4 8', 'and that picture is one cell of the view');
}

{
    # The other way of sending a picture: bare pixels, in pieces.
    my @pixel = ([40, 10, 40, 10], [20, 5, 30, 12], [60, 18, 12, 5], [30, 3, 60, 20]);
    my $want = join ' ', map { click_of(@$_, reach => 8) } @pixel;
    my ($status, $why, $clicks, $said) = asked([ map { press(@$_[0, 1]), press(@$_[2, 3]) } @pixel ], count => 4, pictures => $KITTY, cell_wide => 16, cell_high => 35);
    is("$status $clicks", "$DONE $want", 'a terminal that is sent bare pixels gives the same clicks');
    my $forget = "\e_Ga=d,d=A,q=2\e\\";
    is(scalar(() = $said =~ /\Q$forget\E/g), 9, 'what it was sent before is taken back each time it is drawn, and at the end');
    is(substr($said, -length($forget . $leave)), $forget . $leave, 'the last of them before the terminal is put back');
    my @frames = split /\e\[0m\e\[2J/, $said;
    my ($at, $head, $rest) = $frames[1] =~ /\A\Q$forget\E(\e\[\d+;\d+H)\e_G(a=T,f=24,s=\d+,v=\d+,c=\d+,r=\d+,z=-1,C=1,q=2,m=[01]);(.*)\z/s;
    ok(defined $head, 'a picture begins with what it is: pixels of three bytes, its size, the cells it covers, under the text, the cursor left alone, nothing to be answered');
    my ($s, $v, $c, $r) = $head =~ /s=(\d+),v=(\d+),c=(\d+),r=(\d+)/;
    my %whole; @whole{@names} = Picture::Lock::Picker::_view($scene_w, $scene_h, 1, 80, 23, 16, 35);
    is("$at $c $r", "\e[" . ($whole{top} + 1) . ';' . ($whole{left} + 1) . "H $whole{across} " . int(($whole{down} + 1) / 2), 'at the first cell of the view, over every cell of it');
    my @pieces = ($rest =~ /\A([A-Za-z0-9+\/=]*)\e\\/, $rest =~ /\e_Gm=[01];([A-Za-z0-9+\/=]*)\e\\/g);
    my @more = ($head =~ /m=([01])/, $rest =~ /\e_Gm=([01]);/g);
    cmp_ok(scalar @pieces, '>', 1, 'it comes in ' . scalar(@pieces) . ' pieces');
    is(scalar(grep { length > 4096 || length() % 4 } @pieces), 0, 'none longer than 4096 letters, each a whole number of fours');
    is(join('', @more), ('1' x $#pieces) . '0', 'each but the last says that more follows');
    my $pixels = join '', map { MIME::Base64::decode_base64($_) } @pieces;
    my ($iw, $ih, $rgb) = Picture::Lock::Picker::_image($scene, $s / $c, $v / $r, $scene_w, $scene_h, 1, 80, 23, 16, 35);
    is("$s $v", "$iw $ih", 'the pixels are as many as it said');
    ok($pixels eq $rgb, 'and they are the view\'s, every one');
}

# ---- one picture of several --------------------------------------------------- #

{
    # A file that takes several pictures is asked for each by itself, and the words say which.
    my ($status, $why, $clicks, $said) = asked(\@four_presses, count => 4, which => 2, of => 3);
    is("$status $clicks", "$DONE $four", 'one picture of three is asked for as any picture is');
    ok(wrote($said, "\e[24;1Hpicture 2 of 3, click 1 of 4: press to look closer.  q: leave"), 'and the words say which picture it is, before which click');
    ok(wrote($said, "\e[24;1Hpicture 2 of 3, click 1 of 4: press the place.  esc: back.  q: leave"), 'in the nearer view as well');
    ok(!wrote($said, 'take one back'), 'in 80 columns the key that takes a click back is not named there, for it would not fit');
    ok(!wrote($said, qr/\e\[24;1H[^\e]*(?<!q: leave)\e/), 'and no words are cut short');
    (undef, undef, undef, $said) = asked(\@four_presses, count => 4, which => 2, of => 3, cols => 100);
    ok(wrote($said, "\e[24;1Hpicture 2 of 3, click 2 of 4: press to look closer.  u: take one back.  q: leave"), 'where there is room it is');
    ($status, $why, $clicks) = asked([ @four_presses[0 .. 3], 'u', @four_presses[4 .. 15], @four_presses[0 .. 3] ], count => 4, which => 2, of => 3);
    is($status, $DONE, 'and the key works whether it is named or not');

    # Clicks that are new: as few as one, ended by enter, and not asked for again here.
    ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 3], "\r" ], which => 1, of => 3, least => 1);
    is("$status $clicks", "$DONE " . click_of(@{ $four[0] }), 'one new click on a picture of several is enough, and enter ends it');
    ok(wrote($said, "\e[24;1Hpicture 1 of 3, click 1: press to look closer.  enter: done.  q: leave"), 'as the words say');
    ($status, $why, $clicks, $said) = asked([ "\r", @four_presses[0 .. 3], "\r" ], which => 1, of => 3, least => 1);
    is("$status $clicks", "$DONE " . click_of(@{ $four[0] }), 'none is not enough');
    ok(wrote($said, "\e[24;1Ha picture takes at least one click.  picture 1 of 3, click 1: press to look"), 'and that is said');
    ($status, $why, $clicks, $said) = asked([ @four_presses[0 .. 3] ], count => 1, which => 3, of => 3, again => 1);
    is("$status $clicks", "$DONE " . click_of(@{ $four[0] }), 'asked for again, as many as the first time are waited for');
    ok(wrote($said, "\e[24;1Hpicture 3 of 3, again, click 1 of 1: press to look closer.  q: leave"), 'and the words say again');
    (undef, undef, undef, $said) = asked([ 'q' ], count => 1, which => 1, of => 3, note => 'those were not the same clicks, so begin again');
    my ($first) = $said =~ /\e\[24;1H([^\e]*)/;
    is($first, substr('those were not the same clicks, so begin again.  picture 1 of 3, click 1 of 1: press to look closer.  q: leave', 0, 79),
        'what is to be said first is said first, and the row is then cut where it ends');

    # The longest the words can be, at every width: never more than the row less a cell, and whole where they fit.
    my @long;
    for my $cols (60 .. 100) {
        my (undef, undef, undef, $out) = asked([ @four_presses[0 .. 3], 'q' ], which => 8, of => 8, count => 16, again => 1, cols => $cols);
        for my $words ($out =~ /\e\[24;1H([^\e]*)/g) {
            push @long, "$cols: " . length($words) if length($words) > $cols - 1;
            push @long, "$cols: cut: $words" if $cols >= 72 && $words !~ /q: leave\z/;
        }
    }
    is_deeply(\@long, [], 'the words of the eighth picture of eight, asked again for sixteen clicks, fit every terminal from 72 columns up, and are no longer than the row less a cell on any');
}

# ---- pick ------------------------------------------------------------------- #

{
    my $picture = "$dir/jpeg-444.jpg";
    my %refused = (
        'no image'                => [ qr/\Apick takes one of image and image_bytes at /, count => 5 ],
        'an image that is undef'  => [ qr/\Apick takes one of image and image_bytes at /, image => undef ],
        'an image both ways'      => [ qr/\Apick takes one of image and image_bytes at /, image => $picture, image_bytes => 'bytes' ],
        'which without of'        => [ qr/\Apick: which and of go together at /, image => $picture, which => 2 ],
        'the ninth of nine'       => [ qr/\Apick: of is a whole number from 1 to 8 at /, image => $picture, which => 9, of => 9 ],
        'the fourth of three'     => [ qr/\Apick: which is a whole number from 1 to 3 at /, image => $picture, which => 4, of => 3 ],
        'new clicks on one of several' => [ qr/\Apick: clicks that are new on one picture of several are asked for with count, and again with again at /,
            image => $picture, which => 1, of => 2, enrol => 1 ],
        'no clicks on one of several'  => [ qr/\Apick: count is a whole number from 1 to 16 at /, image => $picture, which => 1, of => 2, count => 0 ],
        'bytes that are no picture'    => [ qr/\Apick: the size of the image could not be read at /, image_bytes => 'not a picture' ],
        'a name it does not know' => [ qr/\Apick does not know 'picture' at /, picture => $picture ],
        'a name without a value'  => [ qr/\Apick takes name and value pairs at /, image => $picture, 'count' ],
        'three clicks'            => [ qr/\Apick: count is a whole number from 4 to 16 at /, image => $picture, count => 3 ],
        'seventeen'               => [ qr/\Apick: count is a whole number from 4 to 16 at /, image => $picture, count => 17 ],
        'a count that is words'   => [ qr/\Apick: count is a whole number from 4 to 16 at /, image => $picture, count => 'five' ],
        'a zoom of three'         => [ qr/\Apick: zoom is 2, 4 or 8 at /, image => $picture, zoom => 3 ],
        'a zoom of sixteen'       => [ qr/\Apick: zoom is 2, 4 or 8 at /, image => $picture, zoom => 16 ],
        'a radius that is words'  => [ qr/\Apick: radius is a whole number at /, image => $picture, radius => 'wide' ],
        'a path with a zero byte' => [ qr/\Apick: a path may not hold a zero byte at /, image => "$picture\0.png" ],
        'a file that is not there' => [ qr/\Acannot read \Q$dir\E\/none\.png: /, image => "$dir/none.png" ],
        'a file that is no picture' => [ qr/\Apick: \Q$message{PICLOCK_E_IMAGE}\E at /, image => "$dir/manifest.txt" ],
    );
    for my $what (sort keys %refused) {
        my ($want, @args) = @{ $refused{$what} };
        is(eval { pick(@args); 1 }, undef, "pick with $what dies");
        like($@, $want, 'and says what is wrong');
    }

    # Where there is no terminal. Never tried with one: it would be drawn on, and would wait for a person.
    # So the terminal is left behind first, and nothing is asked for unless it is gone. An alarm ends the
    # child should it wait all the same, with no handler, for a handler would be run only when pick came back.
    # Three files of the other corpus are asked for here too. Their pixels can be read and their size cannot
    # (t/71-pixels.t), and a picture is shown only where clicks can be counted on it.
    my @sizeless = map { "t/data/images/$_" } qw(jpeg-not-ff.jpg jpeg-second-soi.jpg jpeg-stuffed-zero.jpg);
  SKIP: {
        skip 'no way here to leave the terminal behind', 5 if $^O eq 'MSWin32';
        pipe(my $read, my $write) or die "cannot make a pipe: $!";
        my $pid = fork();
        die "cannot fork: $!" unless defined $pid;
        if (!$pid) {
            close $read;
            $SIG{ALRM} = 'DEFAULT';
            alarm 60;
            my @said;
            if (!defined POSIX::setsid() || open(my $terminal, '+<', '/dev/tty')) {
                @said = ('there is still a terminal');
            }
            else {
                for my $file ($picture, @sizeless) {
                    my $got = eval { pick(image => $file, count => 5) };
                    my $said = defined $got ? 'gave clicks' : $@ ? "died: $@" : 'gave none';
                    $said =~ s/\s+\z//;
                    push @said, $said;
                }
            }
            syswrite $write, join "\n", @said;
            POSIX::_exit(0);
        }
        close $write;
        my $said = do { local $/; <$read> } // '';
        waitpid $pid, 0;
        my $ended = $?;
        skip 'the terminal could not be left behind', 5 if $said eq 'there is still a terminal';
        is($ended, 0, 'where there is no terminal, pick comes back');
        my @said = split /\n/, $said;
        like($said[0] // '', Picture::Lock::Picker::_here() ? qr/\Adied: pick: there is no terminal to show the picture at at /
                                                            : qr/\Adied: pick: this system has no way here to show a picture in a terminal at /,
             'and dies, saying that there is none');
        for my $i (0 .. $#sizeless) {
            like($said[$i + 1] // '', qr/\Adied: pick: \Q$message{PICLOCK_E_IMAGE}\E at /,
                "$sizeless[$i] has pixels and no size, and is not a picture to pick on");
        }
    }
}

done_testing;
