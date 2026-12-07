#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'shape-reference.pl'));

sub shape { Video::Kaleidoscope::_shape(@_) }

my $state = 3131;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

my @name = ('a disc', 'a ring', 'a bar', 'a polygon', 'a petal', 'a crescent', 'a cross', 'a star', 'a flower', 'a rhombus', 'a drop', 'an arc', 'a pie');
my $pi = 4 * atan2(1, 1);

# Each kind against the making in Perl, at 2,000 points. The engine's
# distance is in 65,536ths of the cell and the bound is in the same: it
# was measured here, and is the rounding of a turned point, of a root and
# of the sine table together.
my %bound = (0 => 2, 1 => 3, 2 => 2, 3 => 3, 4 => 3, 5 => 3, 6 => 3, 7 => 4, 8 => 4, 9 => 4, 10 => 4, 11 => 4, 12 => 4);
# A star's inside, a flower's lobe, a rhombus's width, a drop's length and
# how far a pie opens are parts of its size.
my %share = (4 => [ 26, 50 ], 5 => [ 60, 26 ], 7 => [ 30, 36 ], 8 => [ 28, 15 ], 9 => [ 35, 41 ], 10 => [ 160, 121 ], 12 => [ 10, 26 ]);
for my $kind (0 .. 12) {
    my $worst = 0;
    for (1 .. 2000) {
        my $size  = 2000 + drawn(24000);
        my $other = $share{$kind} ? int($size * ($share{$kind}[0] + drawn($share{$kind}[1])) / 100) : 1000 + drawn(6000);
        my @at = ($kind, $size, $other, 3 + drawn(6), drawn(65536), drawn(65536), drawn(65536) * 65536 + drawn(65536),
            drawn(20000) - 6000, drawn(98304) - 16384, drawn(98304) - 16384);
        my $off = abs(shape('distance', @at) - ShapeReference::distance(@at));
        $worst = $off if $off > $worst;
    }
    cmp_ok($worst, '<=', $bound{$kind}, sprintf '%s is within %d parts in 65,536 of the making in Perl at 2,000 points (the most is %.3f)', $name[$kind], $bound{$kind}, $worst);
}

# The list another build is held to, exactly.
{
    my $file = File::Spec->catfile($here, 'data', 'shapes', 'vectors.txt');
    open my $fh, '<', $file or die "cannot read $file: $!";
    my ($lines, @wrong) = (0);
    while (my $line = <$fh>) {
        next if $line =~ /^#/;
        my ($given, $want) = split /: /, $line;
        my @given = split ' ', $given;
        my ($distance, $cover) = split ' ', $want;
        my ($edge, $solid) = splice @given, -2;
        $lines++;
        push @wrong, $lines unless shape('distance', @given) == $distance && shape('cover', @given, $edge, $solid) == $cover;
    }
    close $fh;
    is($lines, 2600, 'the list has 200 distances for each of the thirteen kinds');
    ok(!@wrong, 'and every one is the distance and the cover made here') or diag "lines @wrong[ 0 .. ($#wrong > 9 ? 9 : $#wrong) ]";
}

# What each kind's second size is in the tests below, where it is no width.
my %other_of = (4 => 6000, 5 => 9000, 7 => 6000, 8 => 4000, 9 => 6000, 10 => 24000);
# Where each kind is deepest, where that is not its own middle: a ring
# and an arc on their circle, a crescent in the thick of it, and a pie
# where the largest disc that fits in it sits.
my %deepest = (1 => [ 42000, 30000 ], 5 => [ 30000 - 7800, 30000 ], 11 => [ 42000, 30000 ], 12 => [ 30000 + 7029, 30000 ]);

# Under nought at a shape's middle and over it far away. The middle of a
# ring is on its circle, and a crescent's is in the thick of it, to one
# side of what was bitten out.
{
    my %middle = map { $_ => $deepest{$_} // [ 30000, 30000 ] } 0 .. 12;
    for my $kind (0 .. 12) {
        my @is = ($kind, 12000, $other_of{$kind} // 3000, 5, 30000, 30000, 0, 0);
        cmp_ok(shape('distance', @is, @{ $middle{$kind} }), '<', 0, "$name[$kind] is under nought at its middle");
        cmp_ok(shape('distance', @is, 200000, -90000), '>', 100000, 'and over it far away');
        cmp_ok(shape('distance', @is, -2000000000, 2000000000), '>', 100000, 'and at the far end of what 32 bits hold');
        ok(shape('beyond', @is, 200000, -90000, 600), 'which is known without the distance');
        ok(!shape('beyond', @is, @{ $middle{$kind} }, 600), 'as its middle is known not to be');
    }
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 30000, 30000), -12000, 'the middle of a disc is its radius inside it');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 42000, 30000), 0, 'and its rim is at nought');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 32768, 48000, 30000), 0, 'a disc swollen by a half is half as large again');
    is(shape('distance', 1, 12000, 3000, 0, 30000, 30000, 0, 0, 30000, 30000), 10500, 'the middle of a ring is outside it');
    is(shape('distance', 2, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 + 12000, 30000 + 1500), 0, 'the end of a bar is half its width from its line');
    is(shape('distance', 2, 12000, 3000, 0, 30000, 30000, 1073741824, 0, 30000, 30000 + 12000 + 1500), 0, 'and a bar turned a quarter stands up');
    is(shape('distance', 3, 12000, 0, 4, 30000, 30000, 0, 0, 42000, 30000), 0, 'a polygon has a corner straight along from its middle');
    cmp_ok(abs(shape('distance', 3, 12000, 0, 4, 30000, 30000, 0, 0, 30000, 30000) + 8485), '<=', 1, 'and the middle of a square is half its side inside it');
    is(shape('distance', 4, 12000, 6000, 0, 30000, 30000, 0, 0, 36000, 30000), 0, 'a petal is as wide as its two discs share');
    cmp_ok(abs(shape('distance', 4, 12000, 6000, 0, 30000, 30000, 0, 0, 30000, 30000 + 10392)), '<=', 1, 'and its tip is where they cross');
    is(shape('distance', 5, 12000, 9000, 0, 30000, 30000, 0, 0, 30000, 30000), 3600, 'the middle of a crescent is inside what was bitten out of it');
    is(shape('distance', 5, 12000, 9000, 0, 30000, 30000, 0, 0, 30000 - 3600, 30000), 0, 'whose edge is 3,600 to the other side');
    is(shape('distance', 5, 12000, 9000, 0, 30000, 30000, 2147483648, 0, 30000 + 3600, 30000), 0, 'and a crescent turned half way round is bitten from the other side');
    is(shape('distance', 6, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 + 1500, 30000 - 12000), 0, 'a cross has an arm up as well as one across');
    is(shape('distance', 6, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 + 6000, 30000 + 6000), 4500, 'and between two arms a point is as far from it as from either');
    is(shape('distance', 7, 12000, 6000, 3, 30000, 30000, 0, 0, 42000, 30000), 0, 'a star has a point straight along from its middle');
    cmp_ok(abs(shape('distance', 7, 12000, 6000, 5, 30000, 30000, 0, 0, 30000 + int(6000 * cos($pi / 5) + 0.5), 30000 + int(6000 * sin($pi / 5) + 0.5))), '<=', 1,
        'and of five points two meet a tenth of a turn round, at its second size from the middle');
    cmp_ok(abs(shape('distance', 7, 12000, 6000, 3, 30000, 30000, 0, 0, 30000 + int(6000 * cos($pi / 3) + 0.5), 30000 + int(6000 * sin($pi / 3) + 0.5))), '<=', 1,
        'of three, a sixth of a turn round');
    cmp_ok(abs(shape('distance', 7, 12000, 6000, 99, 30000, 30000, 0, 0, 30000 + int(6000 * cos($pi / 8) + 0.5), 30000 + int(6000 * sin($pi / 8) + 0.5))), '<=', 1,
        'and a star of too many points has eight');
    cmp_ok(shape('distance', 7, 12000, 6000, 5, 30000, 30000, 0, 0, 30000 + int(11000 * cos($pi / 5)), 30000 + int(11000 * sin($pi / 5))), '>', 3000, 'between two points a star is not there');
    is(shape('distance', 7, 12000, 20000, 3, 30000, 30000, 0, 0, 42000, 30000), 0, 'a star whose inside is larger than it is has its inside at its points');
    is(shape('distance', 8, 12000, 4000, 3, 30000, 30000, 0, 0, 42000, 30000), 0, 'a flower has the end of a lobe straight along from its middle');
    is(shape('distance', 8, 12000, 4000, 3, 30000, 30000, 0, 0, 30000, 30000), -8000, 'and its middle is as deep as the disc its lobes sit on');
    is(shape('distance', 8, 12000, 4000, 3, 30000, 30000, 0, 0, 38000, 30000), -4000, 'the middle of a lobe is a lobe deep');
    cmp_ok(abs(shape('distance', 8, 12000, 4000, 5, 30000, 30000, 858993459, 0, 30000 + int(12000 * cos(2 * $pi / 5) + 0.5), 30000 + int(12000 * sin(2 * $pi / 5) + 0.5))), '<=', 2,
        'and a flower of five lobes turned a fifth of the way round has a lobe where one was');
    is(shape('distance', 8, 12000, 20000, 3, 30000, 30000, 0, 0, 42000, 30000), 0, 'a flower whose lobe is larger than it is a disc');
    is(shape('distance', 9, 12000, 6000, 0, 30000, 30000, 0, 0, 42000, 30000), 0, 'a rhombus has an end straight along from its middle');
    is(shape('distance', 9, 12000, 6000, 0, 30000, 30000, 0, 0, 30000, 36000), 0, 'and a side half its width up from it');
    cmp_ok(abs(shape('distance', 9, 12000, 6000, 0, 30000, 30000, 0, 0, 30000, 30000) + 5367), '<=', 1, 'its middle is as deep as a line straight out to an edge is long');
    cmp_ok(abs(shape('distance', 9, 12000, 6000, 0, 30000, 30000, 0, 0, 50000, 30000) - 8000), '<=', 1, 'and past an end a point is as far from it as from that end');
    is(shape('distance', 9, 12000, 20000, 0, 30000, 30000, 0, 0, 30000, 42000), 0, 'a rhombus wider than it is long is a square');
    is(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 30000, 30000), -12000, 'the middle of a drop\'s disc is its radius inside it');
    is(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 18000, 30000), 0, 'behind it the drop is its disc');
    is(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 54000, 30000), 0, 'and its point is as far along as its length');
    is(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 59000, 30000), 5000, 'past its point a point is as far from it as from that');
    cmp_ok(abs(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 30000 + 6000, 30000 + 10392)), '<=', 1, 'its sides leave its disc a sixth of a turn round, where its length is twice its radius');
    cmp_ok(abs(shape('distance', 10, 12000, 24000, 0, 30000, 30000, 0, 0, 30000 + 15000, 30000 + 5196)), '<=', 1, 'and run straight from there to its point');
    is(shape('distance', 10, 12000, 3000, 0, 30000, 30000, 0, 0, 42000, 30000), 0, 'a drop whose point is inside its disc is the disc');
    is(shape('distance', 11, 12000, 3000, 6, 30000, 30000, 0, 0, 42000, 30000), -1500, 'the middle of an arc is half its width inside it');
    is(shape('distance', 11, 12000, 3000, 6, 30000, 30000, 0, 0, 30000, 42000), -1500, 'an arc of six sides reaches a quarter of a turn each way');
    is(shape('distance', 11, 12000, 3000, 6, 30000, 30000, 0, 0, 30000 - 4000, 42000), 2500, 'and past its end a point is as far from it as from the end, which is round');
    cmp_ok(abs(shape('distance', 11, 12000, 3000, 6, 30000, 30000, 0, 0, 18000, 30000) - 15471), '<=', 1, 'so the far side of its ring is not there');
    is(shape('distance', 11, 12000, 3000, 6, 30000, 30000, 2147483648, 0, 18000, 30000), -1500, 'until it is turned half way round');
    is(shape('distance', 12, 12000, 3000, 0, 30000, 30000, 0, 0, 30000, 30000), 0, 'a pie is cut from its middle');
    is(shape('distance', 12, 12000, 3000, 0, 30000, 30000, 0, 0, 42000, 30000), 0, 'and reaches its radius along its middle line');
    cmp_ok(abs(shape('distance', 12, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 + 6000, 30000 + 6000)), '<=', 1, 'one whose other is a quarter of its size opens an eighth of a turn each way');
    cmp_ok(abs(shape('distance', 12, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 + 6000, 30000) + 4243), '<=', 1, 'between its straight edges a point is under nought by how far it is from the nearer');
    is(shape('distance', 12, 12000, 3000, 0, 30000, 30000, 0, 0, 30000 - 5000, 30000), 5000, 'and behind its middle a point is as far from it as from its middle');
    is(shape('distance', 12, 12000, 20000, 0, 30000, 30000, 0, 0, 18000, 30000), 0, 'a pie that opens half a turn each way is a disc');
}

# Along forty lines out of a disc's middle and a polygon's, the distance
# never falls.
for my $kind (0, 3) {
    for my $sides ($kind ? (3, 4, 5, 6) : (0)) {
        my $falls = 0;
        for my $line (0 .. 39) {
            my $angle = 2 * $pi * ($line + 0.37) / 40;
            my $last;
            for my $step (0 .. 400) {
                my ($u, $v) = map { 30000 + int($step * 150 * $_ + ($_ < 0 ? -0.5 : 0.5)) } cos($angle), sin($angle);
                my $distance = shape('distance', $kind, 14000, 0, $sides, 30000, 30000, 123456789, 0, $u, $v);
                $falls++ if defined $last && $distance < $last;
                $last = $distance;
            }
        }
        is($falls, 0, "along forty lines out of the middle of $name[$kind]" . ($sides ? " of $sides sides" : '') . ' the distance never falls');
    }
}

# A disc is the same all the way round.
{
    my @far;
    for my $radius (3000, 14000, 14001, 40000) {
        my @distance = map {
            my $angle = 2 * $pi * $_ / 8 + 0.2;
            shape('distance', 0, 14000, 0, 0, 30000, 30000, 0, 0, map { 30000 + int($radius * $_ + ($_ < 0 ? -0.5 : 0.5)) } cos($angle), sin($angle))
        } 0 .. 7;
        push @far, "$radius: @distance" if grep { abs($_ - ($radius - 14000)) > 2 } @distance;
    }
    ok(!@far, 'a disc\'s distance is the same at eight points equally far from its middle, to the rounding of the points') or diag join "\n", @far;
}

# How much of a pixel a shape covers.
{
    my $edge = 2000;
    is(Video::Kaleidoscope::_cover(-5000, $edge), 256, 'a shape covers all of a pixel well inside it');
    is(Video::Kaleidoscope::_cover(5000, $edge), 0, 'and none of one well outside');
    is(Video::Kaleidoscope::_cover(-1000, $edge), 256, 'all of it half an edge inside');
    is(Video::Kaleidoscope::_cover(1000, $edge), 0, 'none of it half an edge outside');
    is(Video::Kaleidoscope::_cover(0, $edge), 128, 'and half of it on the rim');
    is(Video::Kaleidoscope::_cover(-500, $edge), 192, 'three quarters a quarter of an edge inside');
    my ($rises, $outside, $last) = (0, 0, 256);
    for my $distance (-1500 .. 1500) {
        my $cover = Video::Kaleidoscope::_cover($distance, $edge);
        $rises++ if $cover > $last;
        $outside++ if $cover < 0 || $cover > 256;
        $last = $cover;
    }
    is($rises, 0, 'across the edge the cover never rises as the distance does');
    is($outside, 0, 'and is never under 0 or over 256');

    # At the size of a terminal the edge is a large part of the cell.
    ($rises, $outside, $last) = (0, 0, 256);
    for my $distance (map { 64 * $_ } -1100 .. 1100) {
        my $cover = Video::Kaleidoscope::_cover($distance, 65536);
        $rises++ if $cover > $last;
        $outside++ if $cover < 0 || $cover > 256;
        $last = $cover;
    }
    is($rises + $outside, 0, 'nor with an edge as wide as the cell');

    my @uneven = grep { Video::Kaleidoscope::_cover($_, $edge, 128) != int(Video::Kaleidoscope::_cover($_, $edge) / 2) } -1500 .. 1500;
    is(scalar @uneven, 0, 'a shape half as solid covers half as much');
    is(Video::Kaleidoscope::_cover(-5000, $edge, 128), 128, 'which is half of a pixel inside it');
    is(Video::Kaleidoscope::_cover(-5000, $edge, 999), 256, 'and no shape is more than solid');
    is(shape('cover', 0, 12000, 0, 0, 30000, 30000, 0, 0, 30000, 30000, $edge, 200), 200, 'a disc that is 200 parts solid covers 200 parts of its middle');
}

# A shape's own colour: all of its first at its middle and all of its
# second at its rim.
{
    for my $kind (0 .. 12) {
        my @is = ($kind, 12000, $other_of{$kind} // 3000, 5, 30000, 30000, 0, 0);
        my @middle = @{ $deepest{$kind} // [ 30000, 30000 ] };
        is_deeply([ shape('weights', @is, @middle) ], [ 65536, 0 ], "$name[$kind] is all its first colour at its middle");
        cmp_ok(abs(shape('distance', @is, @middle) + shape('depth', @is, 0, 0)), '<=', 1, 'which is as deep as the shape is');
    }
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 42000, 30000) ], [ 0, 65536 ], 'a disc is all its second colour at its rim');
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 50000, 30000) ], [ 0, 65536 ], 'and past it');
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 36000, 30000) ], [ 32768, 32768 ], 'and half of each half way out');
    is(Video::Kaleidoscope::_rim_part(-12000, 12000), 0, 'at its depth a shape is none of its second colour');
    is(Video::Kaleidoscope::_rim_part(-99999, 12000), 0, 'nor deeper than that');
    is(Video::Kaleidoscope::_rim_part(0, 12000), 256, 'at its rim it is all of it');
    is(Video::Kaleidoscope::_rim_part(-3000, 12000), 192, 'and a quarter of the way in it is three quarters');
    my @falls = grep { Video::Kaleidoscope::_rim_part($_, 12000) < Video::Kaleidoscope::_rim_part($_ - 1, 12000) } -12500 .. 500;
    is(scalar @falls, 0, 'and it never falls on the way out');
}

# A band along a shape's edge: as far inside the edge as the band is wide
# is the band's other edge, and half way between is its middle.
{
    my ($wrong, $compared) = (0, 0);
    for my $kind (0 .. 12) {
        for (1 .. 300) {
            my $size = 6000 + drawn(20000);
            my $other = $share{$kind} ? int($size * ($share{$kind}[0] + drawn($share{$kind}[1])) / 100) : 1000 + drawn(6000);
            my @at = ($kind, $size, $other, 3 + drawn(6), drawn(65536), drawn(65536), drawn(65536) * 65536 + drawn(65536), 0, drawn(98304) - 16384, drawn(98304) - 16384);
            my $hollow = 1 + drawn(9000);
            my $whole = shape('distance', @at);
            $compared++;
            $wrong++ unless shape('distance', @at, 0, 256, $hollow) == abs($whole + int($hollow / 2)) - int($hollow / 2);
        }
    }
    is($wrong, 0, "a band along the edge of each kind is where the whole shape's distance says, at $compared points");
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 42000, 30000, 0, 256, 4000), 0, 'a disc drawn as a band 4,000 wide has its rim where the disc has');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 38000, 30000, 0, 256, 4000), 0, 'and another 4,000 inside it');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 40000, 30000, 0, 256, 4000), -2000, 'between the two it is half the band deep');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 30000, 30000, 0, 256, 4000), 8000, 'and its middle is outside it');
    is(shape('distance', 0, 12000, 0, 0, 30000, 30000, 0, 0, 30000, 30000, 0, 256, -4000), -12000, 'a band of a width under nought is the whole shape');
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 30000, 30000, 0, 256, 0, 128) ], [ 65536, 0 ], 'a shape that reaches half of its second colour is all its first at its middle');
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 42000, 30000, 0, 256, 0, 128) ], [ 32768, 32768 ], 'and half of each at its rim');
    is_deeply([ shape('weights', 0, 12000, 0, 0, 30000, 30000, 0, 0, 42000, 30000, 0, 256, 0, 999) ], [ 0, 65536 ], 'and none reaches more than all of it');
}

# Nothing divides by nought.
{
    for my $kind (0 .. 12) {
        my $distance = shape('distance', $kind, 0, 0, 0, 30000, 30000, 0, 0, 33000, 34000);
        cmp_ok(abs($distance - 5000), '<=', 2, "$name[$kind] of no size is a point, and a point 5,000 away is 5,000 from it");
        is(shape('cover', $kind, 0, 0, 0, 30000, 30000, 0, 0, 33000, 34000, 0), 0, 'with no edge it covers nothing there');
        is(shape('depth', $kind, 0, 0, 0, 0, 0, 0, 0, 0, 0), 0, 'and it has no depth');
        is_deeply([ shape('weights', $kind, 0, 0, 0, 30000, 30000, 0, 0, 30000, 30000) ], [ 0, 65536 ], 'so it is all rim');
        cmp_ok(shape('distance', $kind, 12000, 3000, 5, 30000, 30000, 0, -65536, 33000, 34000), '>', 0, 'and a shape swollen to nothing is a point too');
        cmp_ok(shape('distance', $kind, 12000, 3000, 5, 30000, 30000, 0, -200000, 33000, 34000), '>', 0, 'and so is one swollen to less than nothing');
    }
    is(Video::Kaleidoscope::_cover(-1, 0), 256, 'with no edge a point inside is covered');
    is(Video::Kaleidoscope::_cover(0, 0), 0, 'and one on the rim is not');
    is(Video::Kaleidoscope::_cover(-1, -500), 256, 'and an edge under nought is no edge');
    is(Video::Kaleidoscope::_rim_part(-5, 0), 256, 'and a shape of no depth is all rim');
    cmp_ok(abs(shape('distance', 3, 12000, 0, 99, 30000, 30000, 0, 0, 30000 + int(12000 * cos($pi / 4) + 0.5), 30000 + int(12000 * sin($pi / 4) + 0.5))), '<=', 1, 'a polygon of too many sides has eight');
    is(shape('distance', 4, 12000, 20000, 0, 30000, 30000, 0, 0, 30000, 30000), 0, 'and a petal whose discs do not meet is a point');
}

done_testing;
