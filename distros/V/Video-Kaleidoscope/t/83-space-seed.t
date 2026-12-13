#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use Video::Kaleidoscope;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'scene-text.pl'));

sub scene { Video::Kaleidoscope::_scene3(@_) }
sub at    { [ Video::Kaleidoscope::_scene3_at(@_) ] }

my @seeds = SceneText::seeds();
my @rooms = ('box', 'prism 45-45-90', 'tetrahedron 1', 'tetrahedron 2', 'tetrahedron 3', 'jewel tetrahedron', 'jewel octahedron',
    'prism 60-60-60', 'prism 30-60-90', 'jewel icosahedron', 'rosette', 'rosette floor');

# The scene at frame n + N is the scene at frame n: the eye, the light and
# every solid, to the last number.
for my $frames (30, 300, 301) {
    my ($differ, $compared) = (0, 0);
    for my $seed (@seeds) {
        for my $n (0 .. ($frames > 100 ? 40 : $frames - 1)) {
            $compared++;
            $differ++ unless at(@$seed, -1, $n, $frames)->[6] eq at(@$seed, -1, $n + $frames, $frames)->[6];
        }
    }
    is($differ, 0, "in a loop of $frames frames every solid, the eye and the light of six seeds are at frame n + $frames where they were at frame n ($compared compared)");
}

# Something moves, and the eye never jumps: the move from the last frame to
# the first is no larger than the largest between two frames in a row.
{
    my ($still, $jumps) = (0, 0);
    for my $seed (@seeds) {
        my @place = map { at(@$seed, -1, $_, 120) } 0 .. 119;
        my @move = map { my ($a, $b) = @place[ $_, ($_ + 1) % 120 ]; sqrt(($a->[0] - $b->[0]) ** 2 + ($a->[1] - $b->[1]) ** 2 + ($a->[2] - $b->[2]) ** 2) } 0 .. 119;
        my $wrap = pop @move;
        my ($most) = sort { $b <=> $a } @move;
        $still++ unless $most > 0;
        $jumps++ if $wrap > $most + 4;
    }
    is($still, 0, 'the eye of each of six seeds moves');
    is($jumps, 0, 'and its move from the last frame to the first is a move like the others');
}

# One seed gives one scene, and a draw added to one stream moves no other.
{
    is(SceneText::of3(scene('tulip', 3)), SceneText::of3(scene('tulip', 3)), 'one seed gives one scene in space, every time');
    isnt(SceneText::of3(scene('tulip', 3)), SceneText::of3(scene('tulip ', 3)), 'another seed gives another');
    my ($plain, $extra) = (scene('tulip', 3), scene('tulip', 3, -1, 1));
    # A solid that could not be stood clear of the eye is made smaller, so
    # its sizes hang on where it stands. What it is does not.
    my @body = qw(making kind sides colour);
    is_deeply([ map { my $s = $_; [ @$s{@body} ] } @{ $plain->{solids} } ], [ map { my $s = $_; [ @$s{@body} ] } @{ $extra->{solids} } ],
        'with one more draw taken from paths every solid is the solid it was');
    is_deeply([ @$plain{qw(room size eye light_turn light_lean)} ], [ @$extra{qw(room size eye light_turn light_lean)} ], 'and so are the room, the eye and the light');
    isnt(join(' ', map { @{ $_->{begin} } } @{ $plain->{solids} }), join(' ', map { @{ $_->{begin} } } @{ $extra->{solids} }), 'and only how the solids move is not');
    is(scene('tulip', 1), undef, 'there is no scene of one colour');
    is(scene('tulip', 17), undef, 'nor of seventeen');
    is(scene('tulip', 3, 12), undef, 'nor in a room there is none of');
    is(scene('tulip', 3, 0, 0, 5), undef, 'nor of a box with an n');
    is(scene('tulip', 3, -1, 0, 5), undef, 'nor of an n and no room');
    is(scene('tulip', 3, 10, 0, 1), undef, 'nor of a rosette of one');
    is(scene('tulip', 3, 11, 0, 13), undef, 'nor of one of thirteen');
    is(scalar(@{ at('tulip', 1, -1, 0, 30) }), 0, 'and no scene stands anywhere at a frame');
}

# A room that is named takes the seed's place, and moves no draw of the
# solids or of the eye.
{
    my $own = scene('tulip', 3);
    my ($kind) = grep { $rooms[$_] eq $own->{room} } 0 .. $#rooms;
    is(SceneText::of3(scene('tulip', 3, $kind)), SceneText::of3($own), "the room a seed would choose, named, is the seed's own scene ($own->{room})");
    my @body = qw(making kind sides colour);
    for my $room (0 .. $#rooms) {
        my $named = scene('tulip', 3, $room);
        is($named->{room}, $rooms[$room], "room $room is the $rooms[$room]");
        is_deeply([ map { my $s = $_; [ @$s{@body} ] } @{ $named->{solids} } ], [ map { my $s = $_; [ @$s{@body} ] } @{ $own->{solids} } ], 'and the solids in it are the seed\'s own');
        is_deeply($named->{eye}, $own->{eye}, 'as is the eye');
    }
}

# A rosette's n that is named takes the seed's place, and moves nothing.
{
    my $own = scene('tulip', 3, 10);
    for my $n (2 .. 12) {
        my $named = scene('tulip', 3, 10, 0, $n);
        is("@{ $named->{size} }", "65536 $n 65536", "a rosette of $n by name is one of $n");
        $named->{size} = $own->{size};
        is(SceneText::of3($named), SceneText::of3($own), 'and all else is the seed\'s own');
    }
    is(scene('tulip', 3, 11, 0, 4)->{room}, 'rosette floor', 'and so on a floor');
    is(SceneText::of3(scene('tulip', 3, 10, 0, $own->{size}[1])), SceneText::of3($own), 'the n a seed would choose, named, is the seed\'s own scene');
}

# For 3,000 seeds every number is inside the range the one table gives it,
# and each choice comes up as often as it should.
{
    my %range;
    my @ranges = Video::Kaleidoscope::_ranges3();
    while (my ($name, $least, $most) = splice @ranges, 0, 3) {
        $range{$name} = [ $least, $most ];
    }
    is(scalar keys %range, 26, 'the table of ranges in space has 26 rows');
    my $inside = sub { my ($name, $value) = @_; $value >= $range{$name}[0] && $value <= $range{$name}[1] };
    # A part of a turn is kept as twice a part of half a turn.
    my $turn = sub { my ($name, $value) = @_; $value % 2 == 0 && $value / 2 >= $range{$name}[0] && $value / 2 <= $range{$name}[1] };
    my (%outside, %room, %making, %counted, %kind, $total, $bands, $could, $plain, $turned);
    my %hollows = map { $_ => 1 } qw(disc polygon petal star flower rhombus drop pie);
    my %sized = ('box' => 'box', 'prism 45-45-90' => 'prism', 'prism 60-60-60' => 'prism', 'prism 30-60-90' => 'prism',
        'tetrahedron 1' => 'tetrahedron 1', 'tetrahedron 2' => 'tetrahedron 2', 'tetrahedron 3' => 'tetrahedron 3');
    my %copies;
    for my $seed (1 .. 3000) {
        my $colours = 2 + $seed % 15;
        my $scene = scene("seed $seed", $colours);
        $room{ $scene->{room} }++;
        my @size = @{ $scene->{size} };
        if ($scene->{room} eq 'box') {
            $outside{box}++ if grep { !$inside->('box', $_) } @size;
        } elsif ($scene->{room} =~ /^jewel/) {
            $outside{jewel}++ unless "@size" eq '65536 0 0';
        } elsif ($scene->{room} =~ /^rosette/) {
            $outside{rosette}++ unless $size[0] == 65536 && $inside->('rosette', $size[1]) && $size[2] == 65536;
            $copies{ $size[1] }++;
        } else {
            $outside{ $scene->{room} }++ unless $inside->($sized{ $scene->{room} }, $size[0]) && ($scene->{room} =~ /^prism/ ? $inside->('prism high', $size[1]) : $size[1] == 0);
        }
        my $eye = $scene->{eye};
        $outside{eye}++ unless !grep({ !$inside->('eye reach', $_) } @{ $eye->{reach} }) && $inside->('look turns', $eye->{look_turns}) && $turn->('look sway', $eye->{look_sway})
            && $turn->('look tilt', $eye->{look_tilt}) && $inside->('orbit', $eye->{orbit}) && abs($eye->{orbit_turns}) == 1 && $turn->('orbit tilt', $eye->{orbit_tilt})
            && $inside->('lens', int($eye->{lens} * 100 / 65536 + 0.5)) && $eye->{lens} == int(int($eye->{lens} * 100 / 65536 + 0.5) * 65536 / 100);
        $outside{light}++ unless $turn->('light lean', $scene->{light_lean});
        my @solids = @{ $scene->{solids} };
        $outside{solids}++ unless $inside->('solids', scalar @solids);
        $counted{ scalar @solids }++;
        # Colours are dealt: none twice before every one once.
        my %first = map { $_->{colour} => 1 } @solids[ 0 .. ($colours < @solids ? $colours : scalar @solids) - 1 ];
        $outside{'colours dealt'}++ unless keys %first == ($colours < @solids ? $colours : scalar @solids);
        for my $s (@solids) {
            $total++;
            $making{ $s->{making} }++;
            $kind{ $s->{kind} }++;
            $outside{colour}++ if $s->{colour} >= $colours;
            $outside{sides}++ unless $s->{sides} >= 3 && $s->{sides} <= 8;
            $outside{reach}++ if grep { !$inside->('reach', $_) } @{ $s->{reach} };
            $outside{times}++ if grep({ !$inside->('times', $_) } @{ $s->{times} }) || !grep { $_ } @{ $s->{times} };
            $outside{turns}++ unless $inside->('turns', $s->{turns}) && $inside->('turns', $s->{rolls});
            $outside{lean}++ unless $turn->('lean', $s->{lean}) && $turn->('sway', $s->{sway});
            my $sum = 0;
            $sum += $_ for @{ $s->{share} };
            $outside{share}++ unless $sum == 65536;
            if ($s->{making} eq 'turned') {
                $turned++;
                $plain++ unless $s->{round};
            }
            if ($s->{making} eq 'slab' && $hollows{ $s->{kind} }) {
                $could++;
                $bands++ if $s->{hollow};
            }
            $outside{hollow}++ if $s->{hollow} && !($s->{making} eq 'slab' && $hollows{ $s->{kind} });
        }
    }
    is_deeply(\%outside, {}, 'for 3,000 seeds every number of a scene in space is inside its range');
    my $near = sub { my ($got, $want, $part) = @_; abs(($got // 0) / $want - 1) <= ($part // 0.15) };
    is(scalar(grep { $near->($room{$_}, 3000 / @rooms, 0.2) } @rooms), scalar @rooms, 'each of the twelve rooms is chosen as often as the others');
    is(join(' ', sort { $a <=> $b } keys %copies), '3 4 5 6 7 8 9 10', 'and a rosette has an n from 3 to 10, each of which comes up');
    is(scalar(grep { $counted{$_} } 5 .. 10), 6, 'a room has from 5 to 10 solids, and each count comes up');
    ok($near->($making{ball}, $total / 5), "a ball for one solid in five ($making{ball} of $total)");
    ok($near->($making{slab}, 2 * $total / 5), "a slab for two ($making{slab})");
    ok($near->($making{turned}, 2 * $total / 5), "and a turned solid for two ($making{turned})");
    is(scalar(grep { $near->($kind{$_}, $total / 13, 0.2) } keys %kind), 13, 'each of the thirteen flat shapes as often as the others');
    ok($near->($plain, $turned / 3), "one turned solid in three is turned about its own middle ($plain of $turned)");
    ok($near->($bands, $could / 4, 0.2), "and one slab in four, of the kinds that can be, is a band ($bands of $could)");
}

# The eye is always inside its room, and never inside a solid or near one.
{
    my ($outside, $inside_solid, $least, $frames) = (0, 0, 1e18, 0);
    for my $seed (1 .. 200) {
        for my $n (map { 3 * $_ } 0 .. 9) {
            my @now = @{ at("seed $seed", 2 + $seed % 15, -1, $n, 30) };
            $frames++;
            $outside++ if $now[5] && $now[3] <= 0;
            $inside_solid++ if $now[4] <= 0;
            $least = $now[4] if $now[4] < $least;
        }
    }
    is($outside, 0, "at $frames frames of 200 seeds the eye is inside its room");
    is($inside_solid, 0, 'and outside every solid');
    cmp_ok($least, '>', 65536 / 20, sprintf 'by a twentieth of the cell at the least (%d parts in 65,536)', $least);
}

# The six scenes kept as text are made again exactly.
{
    my $n = 0;
    for my $seed (@seeds) {
        $n++;
        my $file = SceneText::file3(File::Spec->catdir($here, 'data', 'scenes3'), $n);
        open my $fh, '<', $file or die "cannot read $file: $!";
        my $kept = do { local $/; <$fh> };
        close $fh;
        is(SceneText::of3(scene(@$seed)), $kept, "the scene in space kept as text $n is made again exactly");
    }
}

done_testing;
