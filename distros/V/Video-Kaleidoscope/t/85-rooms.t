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
my $state = 5150;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

# A place somewhere in a cube: each of its three numbers from a stream of
# its own, so that the three are not tied to each other.
my @streams = (5150, 90210, 8675309);
my @by = (16807, 48271, 69621);
sub place {
    my ($within) = @_;
    return map { $streams[$_] = ($streams[$_] * $by[$_]) % 2147483647; $streams[$_] % (2 * $within) - $within } 0 .. 2;
}

sub way {
    my @way = map { drawn(1 << 21) - (1 << 20) } 0 .. 2;
    return grep({ $_ } @way) ? @way : (1, 2, 3);
}

sub followed { [ Video::Kaleidoscope::_ray_followed(@_) ] }

# Each room that is not the box, by the inequalities that say what is
# inside it, which are written here and not taken from the engine: a way
# across each mirror and where it is. A room is given to a door as its kind
# and one more taken from nought, its length and its height, and a rosette
# as a hundred under nought less twice its n, and one more for a floor.
# exact says its mirrors lie across x, y and z in whole numbers. on is how
# many mirrors the least of its corners is on.
my ($len, $high) = (int(1.3 * $one), int(0.9 * $one));
my $golden = (1 + sqrt 5) / 2;
my $pi = 4 * atan2 1, 1;
sub rosette {
    my ($n, $floor) = @_;
    return { name => $floor ? 'rosette floor' : 'rosette', given => [ -(100 + 2 * $n + $floor), $len, $high ], images => ($floor ? 4 : 2) * $n, on => 1, planes => [
        [ 0, 1, 0, 0 ], [ sin($pi / $n), -cos($pi / $n), 0, 0 ], ($floor ? [ 0, 0, 1, 0 ] : ()) ] };
}
my @rooms = (
    { name => 'prism 45-45-90', exact => 1, on => 3, given => [ -2, $len, $high ], images => 0,
      planes => [ [ 0, 1, 0, 0 ], [ 1, -1, 0, 0 ], [ -1, 0, 0, -$len ], [ 0, 0, 1, 0 ], [ 0, 0, -1, -$high ] ] },
    { name => 'tetrahedron 1', exact => 1, on => 3, given => [ -3, $len, 0 ], images => 0,
      planes => [ [ 0, 0, 1, 0 ], [ 0, 1, -1, 0 ], [ 1, -1, 0, 0 ], [ -1, 0, 0, -$len ] ] },
    { name => 'tetrahedron 2', exact => 1, on => 3, given => [ -4, $len, 0 ], images => 0,
      planes => [ [ 0, 0, 1, 0 ], [ 0, 1, -1, 0 ], [ 1, -1, 0, 0 ], [ -1, -1, 0, -$len ] ] },
    { name => 'tetrahedron 3', exact => 1, on => 3, given => [ -5, $len, 0 ], images => 0,
      planes => [ [ 0, 1, -1, 0 ], [ 0, 1, 1, 0 ], [ 1, -1, 0, 0 ], [ -1, -1, 0, -$len ] ] },
    { name => 'jewel tetrahedron', exact => 1, on => 2, given => [ -6, $len, 0 ], images => 24,
      planes => [ [ 0, 1, -1, 0 ], [ 0, 1, 1, 0 ], [ 1, -1, 0, 0 ] ] },
    { name => 'jewel octahedron', exact => 1, on => 2, given => [ -7, $len, 0 ], images => 48,
      planes => [ [ 0, 0, 1, 0 ], [ 0, 1, -1, 0 ], [ 1, -1, 0, 0 ] ] },
    # A triangle of three sides the same: x >= 0, over the line at 30
    # degrees, and under the one that falls from (0, a).
    { name => 'prism 60-60-60', on => 3, given => [ -8, $len, $high ], images => 0,
      planes => [ [ 1, 0, 0, 0 ], [ -1, sqrt(3), 0, 0 ], [ -1, -sqrt(3), 0, -sqrt(3) * $len ], [ 0, 0, 1, 0 ], [ 0, 0, -1, -$high ] ] },
    # Half of such a triangle: its square corner where the long side of
    # the two that meet there is as long as a.
    { name => 'prism 30-60-90', on => 3, given => [ -9, $len, $high ], images => 0,
      planes => [ [ -1, sqrt(3), 0, 0 ], [ 1, 0, 0, 0 ], [ -sqrt(3), -1, 0, -2 * $len / sqrt(3) ], [ 0, 0, 1, 0 ], [ 0, 0, -1, -$high ] ] },
    # Three mirrors at a half, a third and a fifth of half a turn.
    { name => 'jewel icosahedron', on => 2, given => [ -10, $len, 0 ], images => 120,
      planes => [ [ 1, 0, 0, 0 ], [ -$golden / 2, 1 / (2 * $golden), -0.5, 0 ], [ 0, 0, 1, 0 ] ] },
    rosette(2, 1), rosette(3, 0), rosette(5, 0), rosette(7, 1), rosette(12, 0), rosette(12, 1),
);

sub side { my ($plane, $at) = @_; $plane->[0] * $at->[0] + $plane->[1] * $at->[1] + $plane->[2] * $at->[2] - $plane->[3] }
sub inside { my ($room, $at, $by) = @_; !grep { side($_, $at) < ($by // 0) * sqrt($_->[0] ** 2 + $_->[1] ** 2 + $_->[2] ** 2) } @{ $room->{planes} } }

for my $room (@rooms) {
    my ($name, $closed, $mirrors, $corners, $turns, $planes) = Video::Kaleidoscope::_room($room->{given});
    is($name, $room->{name}, "the room given as $room->{given}[0] is the $room->{name}");
    is($closed ? 1 : 0, $room->{images} ? 0 : 1, $room->{images} ? 'which does not close' : 'which closes');
    is(scalar @$mirrors, scalar @{ $room->{planes} }, 'it has ' . @{ $room->{planes} } . ' mirrors');

    # Its mirrors are the planes written here: each is one of them, with
    # the same inside, to a part in a million and a length of one.
    {
        my $long = sub { sqrt($_[0][0] ** 2 + $_[0][1] ** 2 + $_[0][2] ** 2) };
        my $other = 0;
        for my $m (@$mirrors) {
            my $l = $long->($m);
            $other++ unless grep { my $p = $_; my $pl = $long->($p);
                !grep({ abs($m->[$_] / $l - $p->[$_] / $pl) > 1e-6 } 0 .. 2) && abs($m->[3] / $l - $p->[3] / $pl) <= 1 } @{ $room->{planes} };
        }
        is($other, 0, 'which are the planes its inequalities say');
        is(scalar(grep { abs($_->[4] - $long->($_) ** 2) > 1e-6 } @$mirrors), 0, 'each kept with the square of how long its way across is');
    }
    if ($room->{exact}) {
        is(scalar(grep { my $m = $_; grep { $_ != int $_ } @$m } @$mirrors), 0, 'and each lies across x, y and z in whole numbers');
        is("$turns $planes", '0 0', 'so that no image of its cell need be kept');
    } elsif ($room->{images}) {
        is($turns, $room->{images}, "every one of the $room->{images} images of its cell is kept");
        cmp_ok($planes, '<=', 15, "and the $planes planes its mirrors lie in");
    }

    # Any two of its mirrors meet at a whole part of half a turn, or are
    # the two sides of one slab. That is what makes the images of the cell
    # fill space, or a ball, with no gap and none over another.
    my (%angles, $odd);
    for my $i (0 .. $#$mirrors) {
        for my $j ($i + 1 .. $#$mirrors) {
            my ($p, $q) = @$mirrors[ $i, $j ];
            my $cos = -($p->[0] * $q->[0] + $p->[1] * $q->[1] + $p->[2] * $q->[2]) / sqrt($p->[4] * $q->[4]);
            if ($cos > 0.999999) {
                $angles{'side by side'}++;
                next;
            }
            my $part = atan2(1, 1) * 4 / atan2(sqrt(1 - $cos ** 2), $cos);
            $odd++ if abs($part - sprintf '%.0f', $part) > 1e-6 || $part < 1.5;
            $angles{ sprintf '%.0f', $part }++;
        }
    }
    is($odd, undef, 'any two of them meet at half a turn over a whole number (' . join(', ', map { "$angles{$_} at $_" } sort keys %angles) . ')');

    # Every corner is inside every mirror and on three of them, or on two
    # where the room does not close and the corner only says how large.
    my ($out, $loose) = (0, 0);
    for my $corner (@$corners) {
        $out++ if grep { side($_, $corner) < -2 * sqrt($_->[0] ** 2 + $_->[1] ** 2 + $_->[2] ** 2) } @{ $room->{planes} };
        $loose++ if grep({ abs(side($_, $corner)) <= 2 * sqrt($_->[0] ** 2 + $_->[1] ** 2 + $_->[2] ** 2) } @{ $room->{planes} }) < $room->{on};
    }
    is($out, 0, 'no corner of it is outside a mirror');
    is($loose, 0, "and each is on $room->{on} of them at the least");

    # Any place near is brought into the cell by the mirrors, so there is
    # no gap. Where the cell fills a ball, a ball of places comes in from
    # each of its images in the same number.
    my ($outside, $unmoved, $lost, %counted) = (0, 0, 0);
    my $places = $room->{images} > 40 ? 12000 : 3000;
    for (1 .. $places) {
        my @at = place(2 * $len);
        my @in = Video::Kaleidoscope::_room_within($room->{given}, \@at);
        if (!@in) {
            $lost++;
            next;
        }
        $outside++ unless inside($room, [ @in[ 0 .. 2 ] ], -2);
        $unmoved++ if $in[3] == 0 && !inside($room, \@at);
        # Counted within a ball, of which a cell whose mirrors all pass
        # through its middle is the same part whichever way it points.
        if ($at[0] ** 2 + $at[1] ** 2 + $at[2] ** 2 <= (2 * $len) ** 2) {
            $counted{ball}++;
            $counted{inside}++ if inside($room, \@at);
        }
        # A reflection keeps how far a place is from the middle, where
        # every mirror passes through it.
        $outside++ if $room->{images} && abs(sqrt($in[0] ** 2 + $in[1] ** 2 + $in[2] ** 2) - sqrt($at[0] ** 2 + $at[1] ** 2 + $at[2] ** 2)) > 2;
    }
    is($lost, 0, "every one of $places places within two lengths is brought into the cell");
    is($outside, 0, 'and is then inside every mirror');
    is($unmoved, 0, 'and none that was outside is left where it was');
    if ($room->{images}) {
        my $share = $counted{inside} / $counted{ball};
        cmp_ok(abs($share * $room->{images} - 1), '<', 0.25, sprintf 'the cell is one part in %d of what is round the middle (%.1f measured)', $room->{images}, 1 / $share);
    }

    # Balls in the cell and an eye in it, by shares of its corners.
    my $placed = sub {
        my @share = @_;
        my $sum = 0;
        $sum += $_ for @share;
        return map { my $k = $_; my $s = 0; $s += $share[$_] * $corners->[$_][$k] for 0 .. $#share; int($s / $sum) } 0 .. 2;
    };
    my @shares = @$corners == 6
        ? ([ 5, 2, 2, 1, 1, 1 ], [ 1, 4, 2, 1, 1, 1 ], [ 1, 2, 5, 1, 1, 2 ], [ 1, 1, 1, 5, 2, 2 ], [ 1, 1, 1, 2, 2, 6 ])
        : ([ 5, 2, 2, 2 ], [ 2, 6, 2, 2 ], [ 2, 2, 5, 2 ], [ 2, 2, 2, 5 ], [ 3, 3, 1, 1 ]);
    # Each ball is as large as three tenths of the way to the nearest mirror.
    my @balls = map {
        my @at = $placed->(@{ $shares[$_] });
        my ($nearest) = sort { $a <=> $b } map { side($_, \@at) / sqrt($_->[0] ** 2 + $_->[1] ** 2 + $_->[2] ** 2) } @{ $room->{planes} };
        [ @at, int(0.3 * $nearest), $_ % 4 ]
    } 0 .. $#shares;
    my @eye = $placed->(@$corners == 6 ? (2, 3, 3, 3, 2, 3) : (3, 4, 3, 4));
    ok(inside($room, \@eye, 0.02 * $len), 'an eye stood in it is inside it');
    is(scalar(grep { my $b = $_; !inside($room, $b, $b->[3]) || sqrt(($b->[0] - $eye[0]) ** 2 + ($b->[1] - $eye[1]) ** 2 + ($b->[2] - $eye[2]) ** 2) <= $b->[3] } @balls), 0,
        'and so are five balls, none of which holds the eye');

    # The engine replaces a ray by its image at each mirror. Another making
    # bounces it off the mirrors in floating point. The two say the same.
    # A ray may pass as many mirrors as a room that does not close has
    # planes, which is 15 at the most.
    my $depth = $room->{images} ? 16 : 10;
    my ($compared, $other, $count, $far_off, $worst, $left_out, %ended) = (0, 0, 0, 0, 0, 0);
    for (1 .. 3000) {
        my @way = way();
        my @want = RoomReference::followed_in($room->{planes}, \@balls, \@eye, \@way, $depth);
        if ($want[4] < 24) {
            $left_out++;
            next;
        }
        my @got = @{ followed($room->{given}, \@balls, \@eye, \@way, $depth) };
        $compared++;
        $ended{ $got[0] }++;
        $other++ unless $got[0] == $want[0] && $got[1] == $want[1];
        $count++ unless $got[3] == $want[3];
        next unless $got[0] == 0;
        my $apart = abs($got[2] - $want[2]);
        $worst = $apart if $apart > $worst;
        $far_off++ if $apart > 4 + $want[2] / 1000;
    }
    cmp_ok($compared, '>', 2000, "$compared rays are compared, and $left_out that graze are left out");
    is($other, 0, 'every one ends as the bouncing ray ends, at the same ball where it meets one');
    is($count, 0, 'after passing as many mirrors');
    is($far_off, 0, sprintf 'and as far along, to a part in a thousand (the most apart is %.1f parts in 65,536)', $worst);
    cmp_ok($ended{0} // 0, '>', 100, "$ended{0} of them end at a ball");
    if ($room->{images}) {
        cmp_ok($ended{2} // 0, '>', 100, "and $ended{2} leave, since the room does not close");
        is($ended{1}, undef, 'and none is still among its mirrors after passing sixteen');
    } else {
        cmp_ok($ended{1} // 0, '>', 0, "and $ended{1} pass ten mirrors and meet none");
        is($ended{2}, undef, 'and none leaves a room that closes');
    }

    # A ray and its image in each mirror see the same thing. The image is
    # taken here only where a mirror lies across whole numbers: check one
    # holds it for every room, in t/84-space-frame.t.
    next unless $room->{exact};
    my ($differ, $images) = (0, 0);
    for (1 .. 400) {
        my @way = way();
        my $own = join ' ', @{ followed($room->{given}, \@balls, \@eye, \@way, 8) };
        for my $n (0 .. $#$mirrors) {
            my @image = Video::Kaleidoscope::_ray_image($room->{given}, \@eye, \@way, $n);
            $images++;
            $differ++ unless join(' ', @{ followed($room->{given}, \@balls, [ @image[ 0 .. 2 ] ], [ @image[ 3 .. 5 ] ], 8) }) eq $own;
        }
    }
    is($differ, 0, "and a ray and its image in each mirror meet the same ball as far along ($images images)");
}

# A ray that runs beside a mirror of a room that does not close for tens of
# thousands of lengths never meets it.
{
    is_deeply([ @{ followed([ -7, $one, 0 ], [], [ 30000, 20000, 1000 ], [ 2 ** 26, 2 ** 25, -1 ], 16) }[ 0, 3 ] ], [ 2, 0 ],
        'in the mirrors of an octahedron, a ray that would meet one 32,768 lengths away has left, and passed none');
    is_deeply([ @{ followed([ -7, $one, 0 ], [], [ 30000, 20000, 1000 ], [ 2 ** 20, 2 ** 19, -4 ], 16) }[ 0, 3 ] ], [ 2, 1 ],
        'and one that meets it nearer has passed it');
    is_deeply([ @{ followed([ -107, $one, $one ], [], [ 30000, 10000, 1000 ], [ 3 * 2 ** 24, 2 ** 24, -1 ], 16) }[ 0, 3 ] ], [ 2, 0 ],
        'as with a rosette on a floor');
    is_deeply([ @{ followed([ -107, $one, $one ], [], [ 30000, 10000, 1000 ], [ 3 * 2 ** 18, 2 ** 18, -4 ], 16) }[ 0, 3 ] ], [ 2, 1 ],
        'and its floor met nearer');
}

# What is no room.
{
    my @cube = Video::Kaleidoscope::_room([ -1, $one, 0 ]);
    is_deeply([ $cube[0], scalar @{ $cube[2] }, scalar @{ $cube[3] } ], [ 'box', 6, 8 ], 'kind 0 is a box as long each way as its length');
    is_deeply([ (Video::Kaleidoscope::_room([ $one, $one, $one ]))[2] ], [ $cube[2] ], 'which is the box of three sizes the same');
    for my $bad ([ -2, $one, 0 ], [ -2, $one, 4 * $one + 1 ], [ -8, $one, 0 ], [ -9, $one, -1 ], [ -3, 0, 0 ], [ -3, 4 * $one + 1, 0 ], [ -1, -5, 0 ], [ -11, $one, $one ], [ -12, $one, $one ]) {
        ok(!eval { Video::Kaleidoscope::_room($bad); 1 } && $@ =~ /\A_room: a room has a length over nought, and a height where it is a prism at /, "a room given as @$bad is refused");
    }
    ok(!eval { Video::Kaleidoscope::_room([ -13, $one, $one ]); 1 } && $@ =~ /\A_room: a box has three sizes over nought at /, 'and there is no kind 12');
    for my $bad ([ -102, $one, $one ], [ -103, $one, $one ], [ -126, $one, $one ], [ -110, 0, $one ], [ -110, 4 * $one + 1, $one ], [ -110, $one, 0 ], [ -111, $one, 4 * $one + 1 ]) {
        ok(!eval { Video::Kaleidoscope::_room($bad); 1 } && $@ =~ /\A_room: a rosette has an n from 2 to 12, a length and a height over nought at /, "a rosette given as @$bad is refused");
    }
    is(scalar(() = Video::Kaleidoscope::_ray_image([ -13, $one, $one ], [ 1, 1, 1 ], [ 1, 0, 0 ], 0)), 0, 'in a room there is none of a ray has no image');
    is(scalar(() = Video::Kaleidoscope::_ray_image([ -10, $one, 0 ], [ 1, 1, 1 ], [ 1, 0, 0 ], 0)), 0, 'and in a room kept as the images of its cell an image is not taken this way');
    is(scalar(() = Video::Kaleidoscope::_ray_image([ -8, $one, $one ], [ 9000, 20000, 1000 ], [ 3, 1, 2 ], 2)), 9, 'on a floor of 60 degrees it is, and said as a place and a way');
    is(scalar(() = Video::Kaleidoscope::_room_within([ -3, $one, 0 ], [ 16000000, 0, 0 ])), 0, 'a place too far outside a room is brought nowhere');
    is(scalar(() = Video::Kaleidoscope::_room_within([ -3, $one, 0 ], [ 17000000, 0, 0 ])), 0, 'nor one further than a place may be');
    is_deeply([ Video::Kaleidoscope::_room_within([ -3, $one, 0 ], [ 30000, 20000, 10000 ]) ], [ 30000, 20000, 10000, 0 ], 'and one that is inside is where it is, the image of no mirror');
}

done_testing;
