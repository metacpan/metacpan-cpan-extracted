#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'room-reference.pl'));

my $one = 65536;
my $state = 8181;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

sub followed { [ Video::Kaleidoscope::_ray_followed(@_) ] }

# A box and six balls in it, none of which touches another or holds the
# eye.
my @size = ($one, int(0.8 * $one), int(1.2 * $one));
my @balls = map { [ (map { int($_ * $one) } @$_[ 0 .. 3 ]), $_->[4] ] }
    [ 0.30, 0.30, 0.40, 0.14, 0 ], [ 0.72, 0.55, 0.30, 0.12, 1 ], [ 0.55, 0.20, 0.95, 0.10, 2 ],
    [ 0.20, 0.62, 0.80, 0.09, 3 ], [ 0.82, 0.25, 0.70, 0.07, 0 ], [ 0.45, 0.60, 1.05, 0.08, 2 ];
my @eye = (int(0.52 * $one), int(0.42 * $one), int(0.62 * $one));

sub way {
    my @way = map { drawn(1 << 21) - (1 << 20) } 0 .. 2;
    return grep({ $_ } @way) ? @way : (1, 2, 3);
}

# The engine replaces a ray by its image at each mirror. Another making
# bounces it off the walls in floating point. The two say the same.
{
    my ($compared, $other_ball, $other_count, $far_off, $worst, $left_out) = (0, 0, 0, 0, 0, 0);
    my %ended;
    for (1 .. 5000) {
        my @way = way();
        my @want = RoomReference::followed(\@size, \@balls, \@eye, \@way, 12);
        # A ray that grazes a ball or goes through an edge of the box is a
        # toss-up between two answers that are both right.
        if ($want[4] < 24) {
            $left_out++;
            next;
        }
        my @got = @{ followed(\@size, \@balls, \@eye, \@way, 12) };
        $compared++;
        $ended{ $got[0] }++;
        $other_ball++ unless $got[0] == $want[0] && $got[1] == $want[1];
        $other_count++ unless $got[3] == $want[3];
        my $apart = abs($got[2] - $want[2]);
        $worst = $apart if $apart > $worst;
        $far_off++ if $apart > 4 + $want[2] / 1000;
    }
    cmp_ok($compared, '>', 4000, "$compared rays are compared, and $left_out that graze are left out");
    is($other_ball, 0, 'every one meets the ball the bouncing ray meets, or none as it does');
    is($other_count, 0, 'after passing as many mirrors');
    is($far_off, 0, sprintf 'and as far along, to a part in a thousand (the most apart is %.1f parts in 65,536)', $worst);
    cmp_ok($ended{0} // 0, '>', 3000, 'most rays end at a ball');
    cmp_ok($ended{1} // 0, '>', 0, 'and some pass twelve mirrors and meet none');
}

# A ray and its image in any of the six mirrors see the same thing. The
# image begins outside the box and is brought into it first.
{
    my ($differ, $compared) = (0, 0);
    for (1 .. 1500) {
        my @way = way();
        my $own = join ' ', @{ followed(\@size, \@balls, \@eye, \@way, 10) };
        for my $n (0 .. 5) {
            my @image = Video::Kaleidoscope::_ray_image(\@size, \@eye, \@way, $n);
            $compared++;
            $differ++ unless join(' ', @{ followed(\@size, \@balls, [ @image[ 0 .. 2 ] ], [ @image[ 3 .. 5 ] ], 10) }) eq $own;
            # And the image of that in another mirror, two boxes away.
            my @second = Video::Kaleidoscope::_ray_image(\@size, [ @image[ 0 .. 2 ] ], [ @image[ 3 .. 5 ] ], ($n + 3) % 6);
            $differ++ unless join(' ', @{ followed(\@size, \@balls, [ @second[ 0 .. 2 ] ], [ @second[ 3 .. 5 ] ], 10) }) eq $own;
        }
    }
    is($differ, 0, "a ray, its image in each mirror and the image of that in another all meet the same ball as far along ($compared rays)");
}

# How deep a ray is followed: at depth 0 only the box itself is seen, and
# each mirror more shows what is one mirror further.
{
    my (%by_depth, $changed);
    my @ways = map { [ way() ] } 1 .. 1500;
    my @last;
    for my $depth (0 .. 6) {
        my @now = map { followed(\@size, \@balls, \@eye, $_, $depth) } @ways;
        $by_depth{$depth} = [ map { my $k = $_; scalar grep { $_->[0] == 0 && $_->[3] == $k } @now } 0 .. 6 ];
        # A ray that met a ball within the depth before meets it still.
        $changed += grep { $last[$_][0] == 0 && "@{ $last[$_] }" ne "@{ $now[$_] }" } 0 .. $#now if @last;
        @last = @now;
    }
    is("@{ $by_depth{0} }[ 1 .. 6 ]", '0 0 0 0 0 0', 'at depth 0 no ray meets a ball past a mirror');
    cmp_ok($by_depth{0}[0], '>', 100, "and $by_depth{0}[0] of 1,500 meet one in the box itself");
    is(scalar(grep { my $d = $_; grep { $by_depth{$d}[$_] } $d + 1 .. 6 } 0 .. 5), 0, 'at depth n none meets a ball past more than n mirrors');
    is(scalar(grep { !$by_depth{$_}[$_] } 1 .. 6), 0, 'and some meet one past exactly n');
    is($changed, 0, 'a ray that met a ball at one depth meets the same ball at every depth more');
    is(followed(\@size, \@balls, \@eye, [ 0, 0, 1 ], 0)->[0], 1, 'a ray that ends for depth says so');
    is(scalar(@{ followed(\@size, \@balls, \@eye, [ 0, 0, 1 ], 33) }), 0, 'and a ray is followed through no more than 32 mirrors');
}

# A ball stood where it can be worked out by hand.
{
    my @box = ($one, $one, $one);
    my @one_ball = ([ $one / 2, $one / 2, $one / 2, $one / 8, 0 ]);
    my @got = @{ followed(\@box, \@one_ball, [ $one / 2, $one / 8, $one / 2 ], [ 0, 1, 0 ], 4) };
    is("@got[ 0 .. 6 ]", join(' ', 0, 0, $one / 4, 0, $one / 2, 3 * $one / 8, $one / 2), 'a ray straight at a ball an eighth across meets it a quarter of the way along, where its near side is');
    @got = @{ followed(\@box, \@one_ball, [ $one / 2, $one / 8, $one / 2 ], [ 0, -1, 0 ], 4) };
    is("@got[ 0 .. 3 ]", join(' ', 0, 0, $one / 2, 1), 'one straight away from it meets it in the mirror behind, after an eighth to the mirror and three more back');
    @got = @{ followed(\@box, \@one_ball, [ $one / 2, $one / 8, $one / 2 ], [ 1, 0, 0 ], 4) };
    is("@got[ 0, 1, 3 ]", '1 -1 4', 'one that runs beside it for ever passes four mirrors and meets nothing');
    is($got[7], $one / 4, 'and the nearest it came to the ball is a quarter');
    @got = @{ followed(\@box, \@one_ball, [ $one / 2, $one / 2, $one / 2 ], [ 0, 1, 0 ], 4) };
    is("@got[ 0 .. 2 ]", '0 0 0', 'an eye inside a ball meets it at once');
    is(scalar(@{ followed(\@box, [], [ $one / 2, $one / 2, $one / 2 ], [ 0, 0, 0 ], 4) }), 0, 'a way of no length is followed nowhere');
    is(followed(\@box, [], [ $one / 2, $one / 2, $one / 2 ], [ 3, 1, 2 ], 4)->[0], 1, 'and an empty box shows only its depth');
    is(scalar(@{ followed(\@box, [], [ 16000000, $one / 2, $one / 2 ], [ 3, 1, 2 ], 4) }), 0, 'an eye too far outside the box to be brought into it is refused');
    ok(!eval { followed(\@box, [ map { [ 1, 1, 1, 1, 0 ] } 1 .. 33 ], [ 1, 1, 1 ], [ 1, 0, 0 ], 1); 1 }, 'and a box holds no more than 32 balls');
    ok(!eval { followed(\@box, 'balls', [ 1, 1, 1 ], [ 1, 0, 0 ], 1); 1 }, 'which are a list');
    ok(!eval { followed([ 0, $one, $one ], [], [ 1, 1, 1 ], [ 1, 0, 0 ], 1); 1 } && $@ =~ /\A_ray_followed: a box has three sizes over nought at /, 'and a box of no width holds nothing');
}

# A frame of the box.
{
    my @colours = ('#f25c54', '#f4d35e', '#177e89', '#f7ede2');
    my @light = (int(0.42 * 2 ** 30), int(-0.55 * 2 ** 30), int(0.72 * 2 ** 30), 96, 120, int(0.012 * $one), 22);
    my @toward = (int(0.45 * $one), int(0.9 * $one), int(0.42 * $one));
    my @see = (\@colours, \@size, \@balls, \@eye, \@toward, int(0.8 * $one), \@light);
    my $frame = Video::Kaleidoscope::_room_frame(@see, 8, 64, 48);
    is(length $frame, 64 * 48 * 4, 'a frame of a box is four bytes a pixel');
    is(Video::Kaleidoscope::_room_frame(@see, 8, 64, 48), $frame, 'and is the same drawn twice');
    isnt(Video::Kaleidoscope::_room_frame(@see, 2, 64, 48), $frame, 'a frame followed less deep is another frame');
    is(scalar(grep { ord(substr $frame, 4 * $_ + 3, 1) != 255 } 0 .. 64 * 48 - 1), 0, 'every fourth byte is 255');
    my %seen;
    $seen{$_}++ for unpack '(a4)*', $frame;
    cmp_ok(scalar keys %seen, '>', 40, 'it has more than forty different pixels');
    is(Video::Kaleidoscope::_room_frame(@see[ 0 .. 3 ], \@eye, $see[5], \@light, 8, 64, 48), undef, 'an eye that looks at where it is sees nothing');
    is(Video::Kaleidoscope::_room_frame(@see[ 0 .. 3 ], [ $eye[0], $eye[1], $eye[2] + 9 ], $see[5], \@light, 8, 64, 48), undef, 'nor one that looks straight up');
    is(Video::Kaleidoscope::_room_frame(@see[ 0 .. 4 ], 0, \@light, 8, 64, 48), undef, 'nor one with no lens');
    is(Video::Kaleidoscope::_room_frame(@see, 8, 1, 48), undef, 'and a frame is two pixels wide at least');
    is(Video::Kaleidoscope::_room_frame(@see, 33, 64, 48), undef, 'and followed through no more than 32 mirrors');
}

done_testing;
