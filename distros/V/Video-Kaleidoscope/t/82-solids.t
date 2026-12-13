#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(shape-reference.pl solid-reference.pl);

sub solid { Video::Kaleidoscope::_solid(@_) }

my $one = 65536;
my $turn = 4294967296;
my $state = 8282;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

my @kind = ('disc', 'ring', 'bar', 'polygon', 'petal', 'crescent', 'cross', 'star', 'flower', 'rhombus', 'drop', 'arc', 'pie');
my %share = (4 => [ 26, 50 ], 5 => [ 60, 26 ], 7 => [ 30, 36 ], 8 => [ 28, 15 ], 9 => [ 35, 41 ], 10 => [ 160, 121 ], 12 => [ 10, 26 ]);

sub any_solid {
    my ($making, $kind) = @_;
    my $size  = 3000 + drawn(14000);
    my $other = $share{$kind} ? int($size * ($share{$kind}[0] + drawn($share{$kind}[1])) / 100) : 1000 + drawn(4000);
    return [ drawn(65536), drawn(65536), drawn(65536), $making, $kind, $size, $other, 3 + drawn(6), $making == 1 ? 1000 + drawn(6000) : drawn(16000),
        drawn(4) ? 0 : 500 + drawn(3000), drawn(65536) * 65536 + drawn(65536), drawn(65536) * 65536 + drawn(65536), drawn(65536) * 65536 + drawn(65536), 0 ];
}

# Each making of each flat shape against the making in Perl, at 600
# places: a slab and a turned solid of each of the thirteen. The bound is
# in 65,536ths of the cell: the rounding of the solid's own ways, of the
# place brought to them and of the flat distance together.
for my $making (1, 2) {
    for my $kind (0 .. 12) {
        my $worst = 0;
        for (1 .. 600) {
            my $made = any_solid($making, $kind);
            my @at = map { drawn(131072) - 32768 } 0 .. 2;
            my $off = abs(solid('distance', $made, @at) - SolidReference::distance($made, @at));
            $worst = $off if $off > $worst;
        }
        cmp_ok($worst, '<=', 8, sprintf 'a %s %s is within 8 parts in 65,536 of the making in Perl at 600 places (the most is %.2f)',
            $making == 1 ? 'slab of a' : 'turned', $kind[$kind], $worst);
    }
}

# A ball, and what each making is where it can be worked out by hand.
{
    my @ball = (30000, 30000, 30000, 9000, 0);
    is(solid('distance', \@ball, 30000, 30000, 30000), -9000, 'the middle of a ball is its radius inside it');
    is(solid('distance', \@ball, 39000, 30000, 30000), 0, 'and its surface is at nought');
    is(solid('distance', \@ball, 30000, 30000, 48000), 9000, 'a place twice its radius above it is its radius away');
    is(solid('reach', \@ball, 0, 0, 0), 9000, 'and the ball that bounds it is itself');
    is_deeply([ solid('faces', \@ball, 39000, 30000, 30000) ], [ 1 << 30, 0, 0 ], 'its surface faces straight out from its middle');
    is_deeply([ solid('faces', \@ball, 30000, 30000, 30000) ], [ 0, 0, 0 ], 'and its middle faces no way at all');

    # A disc as a slab is a coin: 12,000 across and 2,000 thick each way.
    my @coin = (30000, 30000, 30000, 1, 0, 12000, 0, 0, 2000, 0, 0, 0, 0, 0);
    is(solid('distance', \@coin, 30000, 30000, 30000), -2000, 'the middle of a coin is half its thickness inside it');
    is(solid('distance', \@coin, 30000, 30000, 32000), 0, 'its face is half its thickness up');
    is(solid('distance', \@coin, 42000, 30000, 30000), 0, 'and its rim its radius out');
    is(solid('distance', \@coin, 30000, 30000, 37000), 5000, 'above its face a place is as far from it as from the face');
    is(solid('distance', \@coin, 45000, 30000, 36000), 5000, 'and past its rim and above its face, as far as from where the two meet');
    cmp_ok(solid('reach', \@coin, 0, 0, 0), '>=', int(sqrt(12000 ** 2 + 2000 ** 2)), 'the ball that bounds it reaches where its rim meets its face');
    my @faces = solid('faces', \@coin, 31000, 30500, 32000);
    cmp_ok($faces[2], '>', 0.999 * 2 ** 30, 'its face faces straight up');
    # Leant a quarter turn toward the first way, its axis lies along it.
    my @leant = (@coin[ 0 .. 9 ], 0, $turn / 4, 0, 0);
    is(solid('distance', \@leant, 32000, 30000, 30000), 0, 'a coin leant a quarter turn has its face along the way it leans');
    cmp_ok(abs(solid('distance', \@leant, 30000, 30000, 42000)), '<=', 1, 'and its rim above it');

    # A disc turned about an axis is a ring of a round section.
    my @torus = (30000, 30000, 30000, 2, 0, 3000, 0, 0, 12000, 0, 0, 0, 0, 0);
    is(solid('distance', \@torus, 42000, 30000, 30000), -3000, 'a disc turned 12,000 from an axis is deepest on the circle its middle makes');
    is(solid('distance', \@torus, 30000, 30000, 30000), 9000, 'and the axis runs through the hole in it');
    cmp_ok(abs(solid('distance', \@torus, 30000, 42000, 33000)), '<=', 1, 'its top is its section\'s radius above that circle, all the way round');
    is(solid('reach', \@torus, 0, 0, 0) >= 15000 ? 1 : 0, 1, 'the ball that bounds it reaches its outer edge');

    # A band of a flat shape, made solid.
    my @tube = (30000, 30000, 30000, 1, 0, 12000, 0, 0, 2000, 3000, 0, 0, 0, 0);
    is(solid('distance', \@tube, 30000, 30000, 30000), 9000, 'a slab of a disc drawn as a band has a hole through its middle');
    cmp_ok(abs(solid('distance', \@tube, 40500, 30000, 30000) + 1500), '<=', 1, 'and is deepest half way across the band');
}

# The ball that bounds a solid holds every place that is inside it.
{
    my ($outside, $inside) = (0, 0);
    for my $making (1, 2) {
        for my $kind (0 .. 12) {
            for (1 .. 40) {
                my $made = any_solid($making, $kind);
                my $reach = solid('reach', $made, 0, 0, 0);
                for (1 .. 40) {
                    my @at = map { $made->[$_] + drawn(60000) - 30000 } 0 .. 2;
                    next unless solid('distance', $made, @at) <= 0;
                    $inside++;
                    $outside++ if sqrt(($at[0] - $made->[0]) ** 2 + ($at[1] - $made->[1]) ** 2 + ($at[2] - $made->[2]) ** 2) > $reach;
                }
            }
        }
    }
    cmp_ok($inside, '>', 1000, "$inside places inside a solid were found");
    is($outside, 0, 'and none of them is outside the ball that bounds it');
}

# Which way a surface faces: of length one, and the way the distance grows.
{
    my ($long, $backward, $tried) = (0, 0, 0);
    for my $making (1, 2) {
        for my $kind (0 .. 12) {
            for (1 .. 30) {
                my $made = any_solid($making, $kind);
                my @at = map { $made->[$_] + drawn(40000) - 20000 } 0 .. 2;
                my @faces = solid('faces', $made, @at);
                my $length = sqrt($faces[0] ** 2 + $faces[1] ** 2 + $faces[2] ** 2) / 2 ** 30;
                next unless $length;
                $tried++;
                $long++ if abs($length - 1) > 0.001;
                # A step that way is further from the solid, or no nearer.
                my @step = map { $at[$_] + int(600 * $faces[$_] / 2 ** 30) } 0 .. 2;
                $backward++ if solid('distance', $made, @step) < solid('distance', $made, @at) - 2;
            }
        }
    }
    cmp_ok($tried, '>', 700, "the way a surface faces was asked at $tried places");
    is($long, 0, 'it is of length one');
    # A place on a ridge of the distance, where two parts of the surface are
    # equally near, has no one way to face: a few such are let by.
    cmp_ok($backward, '<=', $tried / 100, "and a step that way is no nearer the solid, but at a ridge ($backward of $tried)");
}

# A ray toward a solid in a box: met where its surface is.
{
    my @box = ($one, $one, $one);
    my @coin = ($one / 2, $one / 2, $one / 2, 1, 0, 12000, 0, 0, 2000, 0, 0, 0, 0, 0);
    my @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@coin ], [ $one / 2, $one / 2, $one / 8 ], [ 0, 0, 1 ], 4);
    is("@got[ 0, 1, 3 ]", '0 0 0', 'a ray straight up at a coin meets it');
    cmp_ok(abs($got[2] - ($one / 2 - $one / 8 - 2000)), '<=', 16, 'where its lower face is, to how near counts as met');
    @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@coin ], [ $one / 2, $one / 8, $one / 2 ], [ 0, 1, 0 ], 4);
    cmp_ok(abs($got[2] - ($one / 2 - $one / 8 - 12000)), '<=', 16, 'and a ray at its rim meets its rim');
    @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@coin ], [ $one / 2, $one / 8, $one / 2 + 2500 ], [ 0, 1, 0 ], 0, 1000, 60);
    is("@got[ 0, 1 ]", '1 -1', 'a ray that passes over it misses it');
    cmp_ok(abs($got[7] - 500), '<=', 2, 'and came within 500 of it, which is noted where an outline is 1,000 wide');
    @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@coin ], [ $one / 2, $one / 8, $one / 2 + 9000 ], [ 0, 1, 0 ], 0, 1000, 60);
    is($got[7], -1, 'a ray that passes further off than the outline and a pixel more notes nothing');
    my @torus = ($one / 2, $one / 2, $one / 2, 2, 0, 3000, 0, 0, 12000, 0, 0, 0, 0, 0);
    @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@torus ], [ $one / 2, $one / 2, $one / 8 ], [ 0, 0, 1 ], 0);
    is("@got[ 0, 1 ]", '1 -1', 'a ray along the axis of a ring goes through the hole in it');
    @got = Video::Kaleidoscope::_ray_followed(\@box, [ \@torus ], [ $one / 2 + 12000, $one / 2, $one / 8 ], [ 0, 0, 1 ], 0);
    is("@got[ 0, 1 ]", '0 0', 'and one 12,000 to the side meets it');
    cmp_ok(abs($got[2] - ($one / 2 - $one / 8 - 3000)), '<=', 16, 'where its section begins');
    ok(!eval { solid('distance', [ 1, 2, 3, 9, 0, 1, 1, 3, 1, 0, 0, 0, 0, 0 ], 0, 0, 0); 1 } && $@ =~ /\A_solid: a solid has a making and a flat shape at /, 'a solid has one of three makings');
    ok(!eval { solid('distance', [ 1, 2, 3, 1, 13, 1, 1, 3, 1, 0, 0, 0, 0, 0 ], 0, 0, 0); 1 }, 'and one of thirteen flat shapes');
    ok(!eval { solid('distance', [ 1, 2, 3 ], 0, 0, 0); 1 }, 'and is five numbers or fourteen');
    ok(!eval { solid('colour', \@coin, 0, 0, 0); 1 } && $@ =~ /\A_solid: distance, reach or faces at /, 'and the door says what it can be asked');
}

# A frame of a box that holds one of every making, and rays through it.
{
    my @box = ($one, $one, $one);
    my $at = sub { map { int($_ * $one) } @_ };
    my $part = sub { int($_[0] * $turn) % $turn };
    my @solids = (
        [ $at->(0.30, 0.38, 0.40), 1, 7, $at->(0.17, 0.08), 5, $at->(0.035), 0, $part->(0.10), $part->(0.18), $part->(0.05), 0 ],
        [ $at->(0.72, 0.62, 0.30), 2, 0, $at->(0.045), 0, 0, $at->(0.10), 0, $part->(0.30), $part->(0.12), 0, 1 ],
        [ $at->(0.55, 0.22, 0.76), 1, 8, $at->(0.12, 0.04), 6, $at->(0.03), 0, $part->(0.6), $part->(0.25), $part->(0.2), 2 ],
        [ $at->(0.20, 0.78, 0.70), 2, 4, $at->(0.10, 0.06), 0, 0, 0, $part->(0.2), $part->(0.3), 0, 0 ],
        [ $at->(0.45, 0.80, 0.22), $at->(0.08), 2 ],
        [ $at->(0.80, 0.80, 0.82), 1, 1, $at->(0.10, 0.035), 0, $at->(0.02), 0, $part->(0.7), $part->(0.2), 0, 1 ],
    );
    my @colours = ('#f25c54', '#f4d35e', '#177e89');
    my @light = (int(0.42 * 2 ** 30), int(-0.55 * 2 ** 30), int(0.72 * 2 ** 30), 96, 120, int(0.010 * $one), 22);
    my @see = (\@colours, \@box, \@solids, [ $at->(0.52, 0.08, 0.55) ], [ $at->(0.45, 0.9, 0.42) ], int(0.8 * $one), \@light);
    my $frame = Video::Kaleidoscope::_room_frame(@see, 6, 72, 72);
    is(length $frame, 72 * 72 * 4, 'a frame of a box of six solids of every making is drawn');
    is(Video::Kaleidoscope::_room_frame(@see, 6, 72, 72), $frame, 'and is the same drawn twice');
    my %seen;
    $seen{$_}++ for unpack '(a4)*', $frame;
    cmp_ok(scalar keys %seen, '>', 60, 'with more than sixty different pixels');
    # A ray and its image in each mirror meet the same solid as far along.
    my ($differ, $met) = (0, 0);
    for (1 .. 300) {
        my @way = map { drawn(1 << 21) - (1 << 20) } 0 .. 2;
        my @eye = $at->(0.52, 0.08, 0.55);
        my @own = Video::Kaleidoscope::_ray_followed(\@box, \@solids, \@eye, \@way, 6, 655, 90);
        $met++ if @own && $own[0] == 0;
        for my $n (0 .. 5) {
            my @image = Video::Kaleidoscope::_ray_image(\@box, \@eye, \@way, $n);
            $differ++ unless "@{[ Video::Kaleidoscope::_ray_followed(\@box, \@solids, [ @image[ 0 .. 2 ] ], [ @image[ 3 .. 5 ] ], 6, 655, 90) ]}" eq "@own";
        }
    }
    cmp_ok($met, '>', 100, "$met of 300 rays meet a solid");
    is($differ, 0, 'and each meets the same solid as far along as its image in each of the six mirrors');
}

# The list another build is held to, exactly.
{
    my $file = File::Spec->catfile($here, 'data', 'solids', 'vectors.txt');
    open my $fh, '<', $file or die "cannot read $file: $!";
    my ($lines, @wrong) = (0);
    while (my $line = <$fh>) {
        next if $line =~ /^#/;
        my ($given, $want) = split /: /, $line;
        my @given = split ' ', $given;
        my @at = splice @given, -3;
        $lines++;
        push @wrong, $lines unless solid('distance', \@given, @at) == $want;
    }
    close $fh;
    is($lines, 2800, 'the list has 200 distances for a ball and 100 for each of the 26 other makings');
    ok(!@wrong, 'and every one is the distance made here') or diag "lines @wrong[ 0 .. ($#wrong > 9 ? 9 : $#wrong) ]";
}

done_testing;
