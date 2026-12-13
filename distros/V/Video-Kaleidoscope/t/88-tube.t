#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(room-reference.pl scene-text.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, size => 48);
my @mirrors = ('rosette 6', 'rectangle', '45-45-90', '60-60-60', '30-60-90');
my $one = 65536;
my $state = 4242;
sub drawn {
    $state = ($state * 16807) % 2147483647;
    return $state % $_[0];
}

# A ray followed past upright walls until it is as high as a tube is long.
# The engine replaces the ray by its image at each wall. Another making
# bounces its place on the floor off each wall in floating point. The
# walls are written here as inequalities, a room is given by its kind and
# one more under nought, and only its first walls stand.
{
    my ($len, $high) = ($one, 5 * $one);
    my @rooms = (
        [ 'a box',              [ $one, 52000, $one ], 4, [ [ 1, 0, 0 ], [ -1, 0, -$one ], [ 0, 1, 0 ], [ 0, -1, -52000 ] ] ],
        [ 'a prism 45-45-90',   [ -2, $len, $one ], 3, [ [ 0, 1, 0 ], [ 1, -1, 0 ], [ -1, 0, -$len ] ] ],
        [ 'a prism 60-60-60',   [ -8, $len, $one ], 3, [ [ 1, 0, 0 ], [ -1, sqrt(3), 0 ], [ -1, -sqrt(3), -sqrt(3) * $len ] ] ],
        [ 'a prism 30-60-90',   [ -9, $len, $one ], 3, [ [ -1, sqrt(3), 0 ], [ 1, 0, 0 ], [ -sqrt(3), -1, -2 * $len / sqrt(3) ] ] ],
    );
    for my $room (@rooms) {
        my ($name, $given, $walls, $planes) = @$room;
        my (undef, undef, undef, $corners) = Video::Kaleidoscope::_room($given);
        my @eye = map { my $k = $_; my $s = 0; $s += $corners->[$_][$k] for 0 .. $walls - 1; int($s / $walls) } 0, 1;
        my ($compared, $other, $apart_most, $left_out, $deep, $differ) = (0, 0, 0, 0, 0, 0);
        for (1 .. 2000) {
            my @way = (drawn(1 << 20) - (1 << 19), drawn(1 << 20) - (1 << 19), 1 + drawn(1 << 20));
            my @want = RoomReference::reached_in($planes, [ @eye, 0 ], \@way, $high, 12);
            if ($want[4] < 24) {
                $left_out++;
                next;
            }
            my @got = Video::Kaleidoscope::_reached($given, $walls, [ @eye, 0 ], \@way, 12, $high);
            $compared++;
            $other++ unless $got[0] == $want[0] && $got[1] == $want[1];
            $deep++ if $got[0] == 1;
            next if $got[0];
            my $apart = sqrt(($got[3] - $want[2]) ** 2 + ($got[4] - $want[3]) ** 2);
            $apart_most = $apart if $apart > $apart_most;
            # And its image in each wall arrives at the very same place.
            for my $wall (0 .. $walls - 1) {
                $differ++ unless "@got" eq join ' ', Video::Kaleidoscope::_reached($given, $walls, [ @eye, 0 ], \@way, 12, $high, $wall);
            }
        }
        cmp_ok($compared, '>', 1500, "down $name $compared rays are compared, and $left_out that graze are left out");
        is($other, 0, 'every one arrives, or is too deep, after as many walls as the bouncing ray');
        cmp_ok($apart_most, '<', 16, sprintf 'and where the bouncing ray does, to %.1f parts in 65,536 at the most', $apart_most);
        cmp_ok($deep, '>', 0, "$deep of them pass twelve walls before the end");
        is($differ, 0, 'and a ray and its image in each wall arrive at the same place, to the number');
        my @moved = Video::Kaleidoscope::_reached($given, $walls, [ @eye, 0 ], [ 3000, 2000, 60000 ], 12, $high, 0, 5000);
        my @plain = Video::Kaleidoscope::_reached($given, $walls, [ @eye, 0 ], [ 3000, 2000, 60000 ], 12, $high);
        isnt("@moved", "@plain", 'its image in a wall that is moved arrives somewhere else');
    }
    my @box = ([ $one, $one, $one ], 4);
    is_deeply([ Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 0 ], [ 0, 0, 1 ], 4, 3 * $one) ], [ 0, 0, 3 * $one, 30000, 30000, 3 * $one ],
        'a ray straight up a tube arrives over where it began, having passed no wall');
    is((Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 0 ], [ 1, 0, 0 ], 4, 3 * $one))[0], 2, 'one that does not rise never arrives');
    is((Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 0 ], [ 3, 1, -2 ], 4, 3 * $one))[0], 2, 'nor one that falls');
    is((Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 0 ], [ 2 ** 26, 2 ** 25, 1 ], 4, 3 * $one))[0], 2, 'nor one that would take 32,768 lengths to');
    is_deeply([ (Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 4 * $one ], [ 1, 2, 3 ], 4, 3 * $one))[ 0 .. 2 ] ], [ 0, 0, 0 ], 'one that begins past the end has arrived');
    is(scalar(() = Video::Kaleidoscope::_reached(@box, [ 30000, 30000, 0 ], [ 0, 0, 0 ], 4, 3 * $one)), 0, 'a way of no length is no ray');
    is(scalar(() = Video::Kaleidoscope::_reached(@box, [ 16000000, 30000, 0 ], [ 1, 2, 3 ], 4, 3 * $one)), 0, 'and an eye too far outside is refused');
    is(scalar(() = Video::Kaleidoscope::_reached([ -107, $one, $one ], 2, [ 30000, 9000, 0 ], [ 1, 2, 3 ], 4, 3 * $one, 0, 2 ** 30)), 0, 'as is the image in a wall moved out of reach');
    is((Video::Kaleidoscope::_reached([ -112, $one, $one ], 2, [ 30000, 4000, 0 ], [ -50000, 9000, 20000 ], 2, 3 * $one))[0], 1,
        'between two mirrors a ray that would pass more planes than it may has passed as many as it may');
    is((Video::Kaleidoscope::_reached([ -112, $one, $one ], 2, [ 30000, 4000, 0 ], [ -50000, 9000, 20000 ], 32, 3 * $one))[0], 0,
        'and arrives where it may pass them all');
    is_deeply([ Video::Kaleidoscope::_reached([ -106, $one, $one ], 9, [ 30000, 9000, 0 ], [ 0, 0, 5 ], 4, 3 * $one) ], [ 0, 0, 3 * $one, 30000, 9000, 3 * $one ],
        'and in a room whose every mirror stands upright, all of them are its walls');
}

# A seed seen down a tube. Its picture is the seed's own flat picture.
{
    my $flat = kaleidoscope(%how);
    my $tube = kaleidoscope(%how, tube => 1);
    my $about = $tube->about;
    is($about->{tube}, 1, 'a kaleidoscope seen down a tube says so');
    is($about->{mirrors}, $flat->about->{mirrors}, 'its mirrors are those the seed has flat');
    is($about->{shapes}, $flat->about->{shapes}, 'and its shapes');
    cmp_ok($about->{length}, '>=', 250, "the seed chose a tube $about->{length} hundredths of a cell long");
    cmp_ok($about->{length}, '<=', 430, 'and no longer than four and three tenths');
    is_deeply([ @$about{qw(look colours depth size frames)} ], [ 1, 3, 8, 48, 30 ], 'with the flat look, seen through 8 walls where it is not said');
    is(SceneText::of($tube->_seen), SceneText::of($flat->_seen), 'what the seed chose of its picture is to the letter what it chooses flat');
    is(kaleidoscope(colours => \@colours, seed => 'tulip', tube => 1)->about->{size}, 1080, 'with no size it is 1080 a side, as a flat one is');
    my $frame = $tube->frame(7);
    is(length $frame, 48 * 48 * 4, 'a frame of it is four bytes a pixel');
    is(kaleidoscope(%how, tube => 1)->frame(7), $frame, 'and the same from another made the same');
    isnt($frame, $flat->frame(7), 'it is not the flat frame');
    isnt($tube->frame(8), $frame, 'and the next frame is another picture');
    is(kaleidoscope(%how, tube => 1, length => $about->{length})->frame(7), $frame, 'the length the seed chose, said, gives the seed\'s own frame');
    isnt(kaleidoscope(%how, tube => 1, length => 700)->frame(7), $frame, 'and another length another');
    is(kaleidoscope(%how, tube => 1, length => 700)->about->{length}, 700, 'which it then says');
    isnt(kaleidoscope(%how, tube => 1, mirrors => '60-60-60', depth => 2)->frame(7), kaleidoscope(%how, tube => 1, mirrors => '60-60-60')->frame(7), 'a tube that closes, seen through fewer walls, is darker sooner');
    is(kaleidoscope(%how, tube => 1, size => 96)->about->{length}, $about->{length}, 'at another size the tube is as long');
    is(scalar(() = $tube->_pixel('fold', 7, 3, 3)), 0, 'it folds no pixel to a cell');
    ok(!eval { $tube->tile(path('none.png')); 1 } && $@ =~ /\Atile: only a kaleidoscope of one flat seed/, 'and has no tile');
    # Every pixel is weights of the colours given, ink and light.
    my $short = 0;
    for my $j (map { 6 * $_ } 0 .. 7) {
        for my $i (map { 5 * $_ } 0 .. 9) {
            my @w = $tube->_pixel('weights', 7, $i, $j);
            my $sum = 0;
            $sum += $_ for @w;
            $short++ unless @w == 5 && $sum == 65536;
        }
    }
    is($short, 0, 'a pixel of it is weights that sum to 65,536');
}

# Each of the five flat arrangements stood on end: check one, and its
# control. A ray and its image in each wall see the same four bytes.
for my $named (@mirrors) {
    my $k = kaleidoscope(%how, tube => 1, mirrors => $named);
    my $walls = $named =~ /rosette/ ? 2 : $named eq 'rectangle' ? 4 : 3;
    for my $frame (0, 11, 29) {
        my $held = $k->mirrors_hold($frame);
        ok($held->{ok} && $held->{walls} == $walls && $held->{compared} == $walls * 48 * 48, "down a tube of $named, check one holds at frame $frame for each of its $walls walls")
            or diag "$held->{differ} of $held->{compared} differ";
    }
    ok($k->mirrors_hold(11, size => 32)->{ok}, 'and at another size');
    $k->_wall_moved(1, 7000);
    my $moved = $k->mirrors_hold(11);
    ok(!$moved->{ok} && $moved->{first}{wall} == 1, 'with its second wall moved, check one fails and names that wall');
    $k->_wall_moved(1, 0);
    ok($k->mirrors_hold(11)->{ok}, 'and holds again with it put back');
    cmp_ok(scalar(keys %{ { map { $_ => 1 } unpack '(a4)*', $k->frame(11) } }), '>', 100, 'its frame has more than a hundred different pixels');
    is(kaleidoscope(%how, tube => 1, mirrors => $named, threads => 1)->frame(11), kaleidoscope(%how, tube => 1, mirrors => $named, threads => 7)->frame(11), 'and is the same bytes on one thread and on seven');
}
# A rosette's tube is seen whole whatever depth is said: a ray there meets
# each plane of its two mirrors once at most, and with a rosette of 12 a
# ray may pass 12.
for my $n (2, 5, 8, 10, 12) {
    my %tube = (%how, tube => 1, mirrors => "rosette $n", size => 96, eye => 'still', motion => 0);
    my $whole = kaleidoscope(%tube)->frame(0);
    is(kaleidoscope(%tube, depth => 1)->frame(0), $whole, "a tube of a rosette of $n is the same seen through 1 wall as through 8");
    is(kaleidoscope(%tube, depth => 32)->frame(0), $whole, 'and through 32');
}

# Nothing down a tube is dark. The ray of every pixel arrives at the
# picture, whatever the mirrors, wherever the eye is in its loop and
# whatever shape the frame is, and no wall takes more than half its light.
{
    my ($lost, $dark, $rays, $walls_most) = (0, 0, 0, 0);
    for my $named (@mirrors, 'rosette 12', 'rosette 2') {
        for my $shape ([ size => 48 ], [ width => 96, height => 54 ], [ width => 40, height => 72 ]) {
            for my $seed (qw(tulip amber glass)) {
                my $k = kaleidoscope(colours => \@colours, seed => $seed, seconds => 1, rate => 12, @$shape, tube => 1, mirrors => $named);
                my ($wide, $high) = @{ $k->about }{qw(width height)};
                for my $frame (0, 3, 6, 9) {
                    for my $place ([ 0, 0 ], [ $wide - 1, 0 ], [ 0, $high - 1 ], [ $wide - 1, $high - 1 ], [ $wide / 2, $high / 2 ], [ $wide / 3, $high - 1 ], [ $wide - 1, $high / 4 ]) {
                        my ($ended, $walls, $ink) = $k->_pixel('tube', $frame, @$place);
                        $rays++;
                        $lost++ unless defined $ended && $ended == 0;
                        $dark++ if ($ink // 999) > 128;
                        $walls_most = $walls if ($walls // 0) > $walls_most;
                    }
                }
            }
        }
    }
    is($lost, 0, "of $rays rays from the corners, the sides and the middle of frames square, wide and tall, every one arrives at the picture");
    is($dark, 0, 'and none has lost more than half its light');
    cmp_ok($walls_most, '<', 32, "the most walls any of them passed is $walls_most");
    my $k = kaleidoscope(%how, tube => 1, mirrors => '60-60-60', depth => 3);
    my %darkness;
    for my $j (0 .. 47) {
        for my $i (0 .. 47) {
            my (undef, $walls, $ink) = $k->_pixel('tube', 0, $i, $j);
            $darkness{ $walls > 3 ? 3 : $walls }{$ink}++;
        }
    }
    is_deeply({ map { $_ => join ' ', sort keys %{ $darkness{$_} } } sort keys %darkness }, { 0 => 0, 1 => 42, 2 => 85, 3 => 128 },
        'with a depth of 3 each wall takes a sixth of the light: none through no wall, and half through three or more');
    is(scalar(() = $k->_pixel('tube', 0, 48, 0)), 0, 'a pixel the frame has not got has no ray');
    is(scalar(() = kaleidoscope(%how)->_pixel('tube', 0, 1, 1)), 0, 'and a flat kaleidoscope has no tube for one to go down');
}

{
    my $k = kaleidoscope(%how, tube => 1, mirrors => 'rosette 9');
    $k->_wall_moved(0, 2 ** 30);
    ok(!eval { $k->mirrors_hold(0); 1 } && $@ =~ /\Amirrors_hold: /, 'a wall moved out of reach is refused');
}

# In a chain, with flat seeds and solid ones.
{
    my %chain = (colours => \@colours, size => 48, rate => 10, blend => 1, seconds => 2);
    my $mixed = kaleidoscope(%chain, seeds => [ 'tulip', { seed => 'amber', tube => 1 }, { seed => 'glass', solid => 1, mirrors => 'box' } ]);
    my $parts = $mixed->about->{parts};
    is_deeply([ map { $_->{tube} ? 'tube' : $_->{solid} ? 'solid' : 'flat' } @$parts ], [ qw(flat tube solid) ], 'a chain of a flat seed, one down a tube and a solid one says which is which');
    my $alone = kaleidoscope(%chain, seed => 'amber', tube => 1);
    is($mixed->frame(24), $alone->frame(4), 'outside a blend the frame of the seed down a tube is its own');
    ok($mixed->mirrors_hold(15)->{ok}, 'check one holds where the flat seed blends into the tube');
    ok($mixed->mirrors_hold(35)->{ok}, 'and where the tube blends into the solid seed');
    is(kaleidoscope(%chain, seeds => [ 'tulip', 'amber' ], tube => 1)->about->{parts}[1]{tube}, 1, 'tube said of the whole chain is said of each seed');
    my $own = kaleidoscope(%chain, tube => 1, length => 450, seeds => [ 'tulip', { seed => 'amber', tube => 0 }, { seed => 'glass', tube => undef } ]);
    is_deeply([ map { $_->{tube} // 0 } @{ $own->about->{parts} } ], [ 1, 0, 1 ], 'and what a seed says of itself is that seed\'s');
    is_deeply([ map { $_->{length} } @{ $own->about->{parts} } ], [ 450, undef, 450 ], 'with the length said for each that is a tube');
}

# The ranges of what a seed chooses of a tube.
{
    my %range;
    my @ranges = Video::Kaleidoscope::_ranges_tube();
    while (my ($name, $least, $most) = splice @ranges, 0, 3) {
        $range{$name} = [ $least, $most ];
    }
    is_deeply([ sort keys %range ], [ qw(dive length reach seen sway) ], 'a seed chooses five things of a tube');
    my %length;
    $length{ kaleidoscope(%how, seed => "seed $_", tube => 1)->about->{length} }++ for 1 .. 200;
    is(scalar(grep { $_ < $range{length}[0] || $_ > $range{length}[1] } keys %length), 0, 'the length of 200 seeds is inside the range the table gives it');
    cmp_ok(scalar keys %length, '>', 100, 'and they are of many lengths');
}

# The video, and check two.
{
    my $k = kaleidoscope(%how, tube => 1, size => 64);
    my $made = $k->write(path('tube.mp4'));
    is($made->{frames}, 30, 'a kaleidoscope seen down a tube is written');
    my $read = $k->decodes(path('tube.mp4'));
    ok($read->{ok} && $read->{exact} == 30, 'and check two holds on it, every frame exact') or diag "largest $read->{largest} of $read->{bound}";
    $k->write(path('again.mp4'));
    is(WrittenFiles::digest_of(path('again.mp4')), WrittenFiles::digest_of(path('tube.mp4')), 'written twice it is the same bytes');
    is($k->play(out => fileno(STDERR), in => fileno(STDERR)), undef, 'with no terminal it is not played') unless -t STDERR;
}

# Memory: no table of where each pixel folds to.
{
    Video::Kaleidoscope::_allocator_hook(-1);
    {
        my $k = kaleidoscope(%how, tube => 1, size => 96);
        $k->frame($_) for 0, 13;
        cmp_ok(Video::Kaleidoscope::_allocator_bytes(), '<', 96 * 96 * 4 + 100_000, 'a kaleidoscope seen down a tube asks for a frame and for itself, and for no fold');
    }
    is(Video::Kaleidoscope::_allocator_live(), 0, 'and gives back all it took');
    Video::Kaleidoscope::_allocator_restore();
}

# What is refused.
for my $bad (
    [ 'a seed both solid and down a tube', qr/\Akaleidoscope: a seed is solid or is seen down a tube, and not both at /, tube => 1, solid => 1 ],
    [ 'one seed of a chain both', qr/\Akaleidoscope: a seed is solid or is seen down a tube, and not both at /, seed => undef, seeds => [ 'a', { seed => 'b', tube => 1 } ], solid => 1 ],
    [ 'a length of 99', qr/\Akaleidoscope: length is a whole number from 100 to 800 at /, tube => 1, length => 99 ],
    [ 'a length of 801', qr/\Akaleidoscope: length is a whole number from 100 to 800 at /, tube => 1, length => 801 ],
    [ 'a length that is a word', qr/\Akaleidoscope: length is a whole number from 100 to 800 at /, tube => 1, length => 'long' ],
    [ 'a length with no tube', qr/\Akaleidoscope: length is of a seed seen down a tube, and no seed here is one at /, length => 400 ],
    [ 'a room for a tube', qr/\Akaleidoscope: mirrors is one of rosette, /, tube => 1, mirrors => 'box' ],
    [ 'a flat seed that says its length', qr/\Akaleidoscope: length is of a seed seen down a tube, and the seed that says it is not one at /, seed => undef, seeds => [ { seed => 'a', length => 400 } ] ],
) {
    my ($what, $want, @with) = @$bad;
    my $lived = eval { kaleidoscope(%how, @with); 1 };
    like($@, $want, "$what is refused");
}

done_testing;
