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
require(File::Spec->catfile($here, $_)) for qw(kaleidoscopes.pl written-files.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %how = (colours => \@colours, seed => 'tulip', seconds => 1, size => 48);
my @rooms = ('box', 'prism 45-45-90', 'prism 60-60-60', 'prism 30-60-90', 'tetrahedron 1', 'tetrahedron 2', 'tetrahedron 3',
    'jewel tetrahedron', 'jewel octahedron', 'jewel icosahedron', 'rosette', 'rosette floor', 'rosette 2', 'rosette 5', 'rosette 12', 'rosette 3 floor', 'rosette 12 floor');
my %mirrors = ('box' => 6, 'prism 45-45-90' => 5, 'prism 60-60-60' => 5, 'prism 30-60-90' => 5, 'tetrahedron 1' => 4, 'tetrahedron 2' => 4, 'tetrahedron 3' => 4,
    'jewel tetrahedron' => 3, 'jewel octahedron' => 3, 'jewel icosahedron' => 3, 'rosette' => 2, 'rosette floor' => 3);

# A solid kaleidoscope: mirrors in space. What it says of itself.
{
    ok($mirrors{ kaleidoscope(%how, solid => 1)->about->{mirrors} }, 'the mirrors of a solid kaleidoscope are a room');
    my $k = kaleidoscope(%how, solid => 1, mirrors => 'box');
    my $about = $k->about;
    is($about->{solid}, 1, 'a solid kaleidoscope says that it is one');
    is($about->{mirrors}, 'box', 'and its room');
    cmp_ok($about->{solids}, '>=', 5, "it has $about->{solids} solids");
    cmp_ok($about->{solids}, '<=', 10, 'and no more than ten');
    is_deeply([ @$about{qw(look colours depth size width height seconds frames)} ], [ 1, 3, 8, 48, 48, 48, 1, 30 ], 'its look is 1, and a ray is followed through 8 mirrors where it is not said');
    is_deeply([ sort keys %$about ], [ qw(colours depth eye frames height lens look mirrors motion quality rate seconds size solid solids threads width) ], 'and that is all it says');
    is(kaleidoscope(colours => \@colours, seed => 'tulip', solid => 1)->about->{size}, 720, 'with no size a solid kaleidoscope is 720 a side');
    is(kaleidoscope(colours => \@colours, seed => 'tulip')->about->{size}, 1080, 'and a flat one 1080, as it was');
    is(kaleidoscope(%how, solid => 0)->about->{solid}, undef, 'solid that is not true is a flat kaleidoscope');
    is(kaleidoscope(%how, solid => 1, depth => 3)->about->{depth}, 3, 'a depth that is said is the depth');
    is(kaleidoscope(%how, depth => 3)->about->{depth}, undef, 'and is nothing to a flat one');
}

# A frame of it.
{
    my $k = kaleidoscope(%how, solid => 1);
    my $frame = $k->frame(7);
    is(length $frame, 48 * 48 * 4, 'a frame of a solid kaleidoscope is four bytes a pixel');
    is($k->frame(7), $frame, 'and is the same asked for again');
    is(kaleidoscope(%how, solid => 1)->frame(7), $frame, 'and from another made the same');
    isnt($k->frame(8), $frame, 'the next frame is another picture');
    isnt(kaleidoscope(%how, solid => 1, seed => 'amber')->frame(7), $frame, 'and so is another seed');
    isnt(kaleidoscope(%how, solid => 1, mirrors => 'box', depth => 1)->frame(7), kaleidoscope(%how, solid => 1, mirrors => 'box')->frame(7), 'and the same seed in a box followed less deep');
    for my $room ('jewel octahedron', 'jewel icosahedron', 'rosette 12 floor') {
        is(kaleidoscope(%how, solid => 1, mirrors => $room, depth => 1)->frame(7), kaleidoscope(%how, solid => 1, mirrors => $room)->frame(7),
            "the $room does not close, and is seen whole however deep is said");
    }
    cmp_ok(TestKaleidoscopes::different($frame), '>=', 30, 'it has at least thirty different pixels');
    is(length $k->frame(7, size => 32), 32 * 32 * 4, 'a frame at another size is of that size');
    my $wide = kaleidoscope(%how, solid => 1, width => 64, height => 40);
    is(length $wide->frame(3), 64 * 40 * 4, 'and a solid kaleidoscope may be wider than it is high');
    # Every pixel is the bytes of its weights, which sum to the whole.
    my @rgb = TestKaleidoscopes::palette(@colours);
    my ($short, $wrong) = (0, 0);
    for my $j (map { 6 * $_ } 0 .. 7) {
        for my $i (map { 3 * $_ } 0 .. 15) {
            my @w = $k->_pixel('weights', 7, $i, $j);
            my $sum = 0;
            $sum += $_ for @w;
            $short++ unless @w == 5 && $sum == 65536;
            my @bytes = map { my $b = $_; my $t = 32768; $t += $w[$_] * $rgb[$_][$b] for 0 .. $#w; int($t / 65536) } 0 .. 2;
            $wrong++ unless substr($frame, ($j * 48 + $i) * 4, 4) eq pack 'C4', @bytes, 255;
        }
    }
    is($short + $wrong, 0, 'a pixel is the bytes of its weights of the colours given, ink and light, which sum to 65,536');
    is(scalar(() = $k->_pixel('fold', 7, 3, 3)), 0, 'a solid kaleidoscope folds no pixel to a cell');
    is(scalar(() = $k->_pixel('at', 7, 3, 3)), 0, 'and has no picture at a point of a plane');
    is($k->_seen->{room}, $k->about->{mirrors}, 'what it chose is a scene in space');
}

# Each room by name: it is that room, and check one holds in it. A ray and
# its image in each of the room's mirrors see the same four bytes.
for my $named (@rooms) {
    my $k = kaleidoscope(%how, solid => 1, mirrors => $named);
    my ($room, $n) = $named =~ /\Arosette (\d+)( floor)?\z/ ? ('rosette' . ($2 // ''), $1) : ($named, undef);
    my $about = $k->about;
    is($about->{mirrors}, $room, "mirrors named $named are that room");
    if ($room =~ /\Arosette/) {
        $n //= $about->{angle}[1];
        is_deeply([ $about->{angle}, $about->{copies} ], [ [ 180, $n ], ($room =~ /floor/ ? 4 : 2) * $n ], "two mirrors at 180 / $n degrees, and $about->{copies} copies of its cell");
    } else {
        is_deeply([ $about->{angle}, $about->{copies} ], [ undef, undef ], 'which says no angle, as only a rosette does');
    }
    my $held = $k->mirrors_hold(11);
    ok($held->{ok}, 'check one holds in it') or diag "$held->{differ} of $held->{compared} differ";
    is($held->{walls}, $mirrors{$room}, "which has $mirrors{$room} mirrors");
    is($held->{compared}, $mirrors{$room} * 48 * 48, 'every pixel\'s ray followed again as its image in each');
    ok($k->mirrors_hold(0)->{ok} && $k->mirrors_hold(29)->{ok}, 'and at its first frame and its last');
    ok($k->mirrors_hold(11, size => 32)->{ok}, 'and at another size');
    # The control: a mirror that is not where the room has it.
    $k->_wall_moved(0, 9000);
    my $moved = $k->mirrors_hold(11);
    ok(!$moved->{ok} && $moved->{first}{wall} == 0, 'with its first mirror moved, check one fails and names that mirror') or diag "ok $moved->{ok}";
    $k->_wall_moved(0, 0);
    ok($k->mirrors_hold(11)->{ok}, 'and holds again with it put back');
}
{
    my $k = kaleidoscope(%how, solid => 1, mirrors => 'box');
    $k->_wall_moved(9, 9000);
    ok($k->mirrors_hold(0)->{ok}, 'a mirror the room has not got is not moved');
    $k->_wall_moved(1, 400000000);
    ok(!eval { $k->mirrors_hold(0); 1 } && $@ =~ /\Amirrors_hold: /, 'and one moved out of reach is refused');
    for my $room ('jewel icosahedron', 'rosette 7 floor', 'prism 30-60-90') {
        my $other = kaleidoscope(%how, solid => 1, mirrors => $room);
        $other->_wall_moved(2, 400000000);
        ok(!eval { $other->mirrors_hold(0); 1 } && $@ =~ /\Amirrors_hold: /, "as it is in the $room");
        $other->_wall_moved(2, -3000);
        ok(!$other->mirrors_hold(0)->{ok}, 'and one moved the other way fails it');
    }
}

# The seed's own room is the room it is given by name.
{
    my $own = kaleidoscope(%how, solid => 1);
    is(kaleidoscope(%how, solid => 1, mirrors => $own->about->{mirrors})->frame(9), $own->frame(9), 'the room a seed chooses, named, gives the seed\'s own frame');
}

# A chain may hold flat seeds and solid ones, blended as any chain is.
{
    my %chain = (colours => \@colours, size => 48, rate => 10, blend => 1);
    my $mixed = kaleidoscope(%chain, seeds => [ [ 'tulip', 2 ], { seed => 'amber', solid => 1, seconds => 2, mirrors => 'box' }, { seed => 'glass', seconds => 2 } ]);
    my $about = $mixed->about;
    is_deeply([ map { $_->{solid} ? 'solid' : 'flat' } @{ $about->{parts} } ], [ qw(flat solid flat) ], 'a chain of a flat seed, a solid one and a flat one says which is which');
    is($about->{parts}[1]{mirrors}, 'box', 'and the solid one\'s room');
    is($about->{depth}, 8, 'and how deep it is seen');
    is($about->{size}, 48, 'at the size given');
    my $flat = kaleidoscope(%chain, seed => 'tulip', seconds => 2);
    my $solid = kaleidoscope(%chain, seed => 'amber', seconds => 2, solid => 1, mirrors => 'box');
    is($mixed->frame(4), $flat->frame(4), 'outside a blend a frame of the flat seed is its own');
    is($mixed->frame(24), $solid->frame(4), 'and a frame of the solid seed is its own');
    my $between = $mixed->frame(15);
    ok($between ne $flat->frame(15) && $between ne $solid->frame(15), 'where one blends into the other the frame is neither');
    my $held = $mixed->mirrors_hold(15);
    ok($held->{ok}, 'check one holds there for both, the flat seed in its mirrors and the solid seed in its room');
    is($held->{walls}, $flat->mirrors_hold(0)->{walls} + 6, 'which are the flat seed\'s mirrors and the six of the box');
    is(kaleidoscope(%chain, seeds => [ 'tulip', 'amber' ], solid => 1, seconds => 2)->about->{parts}[1]{solid}, 1, 'solid said of the whole chain is said of each seed');
    is(kaleidoscope(colours => \@colours, seeds => [ 'tulip', { seed => 'amber', solid => 1 } ])->about->{size}, 720, 'a chain with a solid seed in it is 720 a side where no size is given');
    my $unsaid = kaleidoscope(%chain, solid => 1, mirrors => 'box', seconds => 2, seeds => [ { seed => 'amber', solid => undef, mirrors => undef, seconds => undef } ]);
    is_deeply([ @{ $unsaid->about }{qw(solid mirrors seconds)} ], [ 1, 'box', 2 ], 'what a seed says as undef is as good as not said, as with any argument');
    is(kaleidoscope(%chain, seed => 'tulip', mirrors => undef, solid => undef, depth => undef)->frame(3), kaleidoscope(%chain, seed => 'tulip')->frame(3), 'and so it is of the whole');
    my $own = kaleidoscope(%chain, solid => 1, mirrors => 'box', seeds => [ 'tulip', { seed => 'amber', mirrors => 'jewel octahedron' }, { seed => 'glass', solid => 0, mirrors => 'rectangle' } ], seconds => 2);
    is_deeply([ map { $_->{mirrors} } @{ $own->about->{parts} } ], [ 'box', 'jewel octahedron', 'rectangle' ], 'and what a seed says of itself is that seed\'s, whatever is said of the whole');
}

# The video, and check two.
{
    my $k = kaleidoscope(%how, solid => 1, size => 64);
    my $made = $k->write(path('room.mp4'));
    is($made->{frames}, 30, 'a solid kaleidoscope is written');
    my $read = $k->decodes(path('room.mp4'));
    ok($read->{ok} && $read->{exact} == 30, 'and check two holds on it, every frame exact') or diag "largest $read->{largest} of $read->{bound}";
    $k->write(path('again.mp4'));
    is(WrittenFiles::digest_of(path('again.mp4')), WrittenFiles::digest_of(path('room.mp4')), 'written twice it is the same bytes');
    is($k->play(out => fileno(STDERR), in => fileno(STDERR)), undef, 'with no terminal it is not played') unless -t STDERR;
}

# Memory: nothing is kept for a pixel, and nothing for a frame.
{
    my %asked;
    for my $seconds (1, 4) {
        Video::Kaleidoscope::_allocator_hook(-1);
        {
            my $k = kaleidoscope(%how, solid => 1, seconds => $seconds);
            $k->frame($_) for 0, 13, 30 * $seconds - 1;
            $k->mirrors_hold(5, size => 32);
            $asked{$seconds} = Video::Kaleidoscope::_allocator_bytes();
        }
        is(Video::Kaleidoscope::_allocator_live(), 0, 'a solid kaleidoscope gives back all it took');
        Video::Kaleidoscope::_allocator_restore();
    }
    is($asked{1}, $asked{4}, "a loop four times as long asks for the same bytes ($asked{1})");
    cmp_ok($asked{1}, '<', 48 * 48 * 8 + 32 * 32 * 4 + 200_000, 'which is a frame and what it is made of, and no table of where each pixel folds to');
}

done_testing;
