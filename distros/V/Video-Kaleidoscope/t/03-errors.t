#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames ();
use Video::Kaleidoscope qw(kaleidoscope);

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }

# Every mistake is answered in words that say what was expected. Each is
# raised here, and the words raised are held to the words the sources
# have: every croak of a function a person calls is raised by something
# below, and nothing below raises words the sources do not have.

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %small = (colours => \@colours, seed => 'tulip', size => 32, seconds => 1);
my @raised;

sub said {
    my ($what, $code, $want) = @_;
    my $lived = eval { $code->(); 1 };
    my $words = $lived ? '' : $@;
    $words =~ s/ at \S+ line \d+\.\n\z//;
    push @raised, $words unless $lived;
    like($words, $want, $what);
}

# kaleidoscope.
said('no colours', sub { kaleidoscope(seed => 'tulip') }, qr/\Akaleidoscope needs colours\z/);
said('no seed', sub { kaleidoscope(colours => \@colours) }, qr/\Akaleidoscope needs seed\z/);
said('a seed of undef', sub { kaleidoscope(colours => \@colours, seed => undef) }, qr/\Akaleidoscope needs seed\z/);
said('colours that are no list', sub { kaleidoscope(%small, colours => '#fff') }, qr/\Akaleidoscope: colours are a list\z/);
said('colours that are a hash', sub { kaleidoscope(%small, colours => {}) }, qr/\Akaleidoscope: colours are a list\z/);
said('one colour', sub { kaleidoscope(%small, colours => ['#fff']) }, qr/\Akaleidoscope: give from 2 to 16 colours\z/);
said('seventeen colours', sub { kaleidoscope(%small, colours => [ ('#fff') x 17 ]) }, qr/\Akaleidoscope: give from 2 to 16 colours\z/);
said('a colour that is a word', sub { kaleidoscope(%small, colours => [ '#fff', 'red' ]) }, qr/\Akaleidoscope: "red" is not a colour\. Write one as #rgb or #rrggbb\z/);
said('a colour of four digits', sub { kaleidoscope(%small, colours => [ '#fff', '#ffff' ]) }, qr/\Akaleidoscope: "#ffff" is not a colour\./);
said('a colour that is nothing', sub { kaleidoscope(%small, colours => [ '#fff', '' ]) }, qr/\Akaleidoscope: "" is not a colour\./);
said('a colour that is undef', sub { no warnings; kaleidoscope(%small, colours => [ '#fff', undef ]) }, qr/\Akaleidoscope: a colour is bytes, and undef was given\z/);
said('a colour that is a reference', sub { kaleidoscope(%small, colours => [ '#fff', [] ]) }, qr/\Akaleidoscope: a colour is bytes, and a reference was given\z/);
said('a colour with a character above 255', sub { kaleidoscope(%small, colours => [ '#fff', "\x{263A}" ]) }, qr/\Akaleidoscope: a colour is bytes, and this has a character above 255 in it\z/);
said('a seed that is a reference', sub { kaleidoscope(%small, seed => []) }, qr/\Akaleidoscope: a seed is bytes, and a reference was given\z/);
said('a seed with a character above 255', sub { kaleidoscope(%small, seed => "tulip \x{263A}") }, qr/\Akaleidoscope: a seed is bytes, and this has a character above 255 in it\. Encode it first\z/);
said('a size that is odd', sub { kaleidoscope(%small, size => 33) }, qr/\Akaleidoscope: size is an even whole number from 16 to 4096\z/);
said('a size that is too small', sub { kaleidoscope(%small, size => 14) }, qr/\Akaleidoscope: size is an even whole number from 16 to 4096\z/);
said('a size that is too large', sub { kaleidoscope(%small, size => 4098) }, qr/\Akaleidoscope: size is an even whole number from 16 to 4096\z/);
said('a size that is a word', sub { kaleidoscope(%small, size => 'large') }, qr/\Akaleidoscope: size is an even whole number/);
said('a size that is a fraction', sub { kaleidoscope(%small, size => 32.5) }, qr/\Akaleidoscope: size is an even whole number/);
for my $name (qw(width height)) {
    said("a $name that is odd", sub { kaleidoscope(%small, $name => 33) }, qr/\Akaleidoscope: $name is an even whole number from 16 to 4096\z/);
    said("a $name that is too small", sub { kaleidoscope(%small, $name => 14) }, qr/\Akaleidoscope: $name is an even whole number from 16 to 4096\z/);
    said("a $name that is too large", sub { kaleidoscope(%small, $name => 4098) }, qr/\Akaleidoscope: $name is an even whole number from 16 to 4096\z/);
    said("a $name that is a word", sub { kaleidoscope(%small, $name => 'long') }, qr/\Akaleidoscope: $name is an even whole number from 16 to 4096\z/);
}
{
    # A frame at another size keeps the kaleidoscope's shape, and its
    # longer side is held to what a frame may be.
    my $long = kaleidoscope(%small, width => 4096, height => 16);
    said('a frame whose longer side would be too long', sub { $long->frame(0, size => 32) },
        qr/\Aframe: at a size of 32 the longer side of this kaleidoscope, which is 4096 by 16, would be over 4096\z/);
    said('a check at such a size', sub { $long->mirrors_hold(0, size => 18) },
        qr/\Amirrors_hold: at a size of 18 the longer side of this kaleidoscope, which is 4096 by 16, would be over 4096\z/);
    ok(eval { length($long->frame(0)) == 4096 * 16 * 4 }, 'though its own frame, 4096 by 16, is drawn') or diag $@;
}
said('a rate of 0', sub { kaleidoscope(%small, rate => 0) }, qr/\Akaleidoscope: rate is a whole number from 1 to 2147483647, or a list of two of them\z/);
said('a rate of three numbers', sub { kaleidoscope(%small, rate => [ 30, 1, 1 ]) }, qr/\Akaleidoscope: rate is a whole number/);
said('a rate with a word in it', sub { kaleidoscope(%small, rate => [ 30, 'one' ]) }, qr/\Akaleidoscope: rate is a whole number/);
said('a rate that is a word', sub { kaleidoscope(%small, rate => 'fast') }, qr/\Akaleidoscope: rate is a whole number/);
said('a rate that is a hash', sub { kaleidoscope(%small, rate => {}) }, qr/\Akaleidoscope: rate is a whole number/);
said('no seconds at all', sub { kaleidoscope(%small, seconds => 0) }, qr/\Akaleidoscope: seconds is a whole number from 1 to 3600\z/);
said('more than an hour', sub { kaleidoscope(%small, seconds => 3601) }, qr/\Akaleidoscope: seconds is a whole number from 1 to 3600\z/);
said('a quality of 0', sub { kaleidoscope(%small, quality => 0) }, qr/\Akaleidoscope: quality is a whole number from 1 to 100\z/);
said('a quality of 101', sub { kaleidoscope(%small, quality => 101) }, qr/\Akaleidoscope: quality is a whole number from 1 to 100\z/);
said('a rate so slow there is no frame', sub { kaleidoscope(%small, rate => [ 1, 2 ]) }, qr/\Akaleidoscope: a video of that rate and that many seconds has no frames, or more than a file can say\z/);
said('a rate so fast a file cannot say it', sub { kaleidoscope(%small, rate => 2000000000, seconds => 3600) }, qr/\Akaleidoscope: a video of that rate and that many seconds has no frames, or more/);
said('a name that is not known', sub { kaleidoscope(%small, colour => 'full') }, qr/\Akaleidoscope: no argument is called colour\z/);
# Mirrors by name: a name of the list for the kind of kaleidoscope it is.
said('mirrors that are the nine numbers of the tests\' door', sub { kaleidoscope(%small, mirrors => [ 0, 5, 0, 0, 0, 0, 0, 0, 0 ]) }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('mirrors of no name', sub { kaleidoscope(%small, mirrors => 'hexagon') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of one', sub { kaleidoscope(%small, mirrors => 'rosette 1') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of thirteen', sub { kaleidoscope(%small, mirrors => 'rosette 13') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of nought five', sub { kaleidoscope(%small, mirrors => 'rosette 05') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of a hundred', sub { kaleidoscope(%small, mirrors => 'rosette 100') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of a word', sub { kaleidoscope(%small, mirrors => 'rosette x') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a rosette of one and a letter', sub { kaleidoscope(%small, mirrors => 'rosette 1x') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('a room for a flat kaleidoscope', sub { kaleidoscope(%small, mirrors => 'box') }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
said('flat mirrors for a solid kaleidoscope', sub { kaleidoscope(%small, solid => 1, mirrors => 'rectangle') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a room of no name', sub { kaleidoscope(%small, solid => 1, mirrors => 'dome') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a room that is a list', sub { kaleidoscope(%small, solid => 1, mirrors => []) }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of one', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 1') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of thirteen', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 13') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of nought five', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 05') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of a hundred and five', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 105') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of a word', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette six') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette on a roof', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 5 roof') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette with a letter after its n', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 5x') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette on a floor and more', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 5 floors') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a solid rosette of two fives', sub { kaleidoscope(%small, solid => 1, mirrors => 'rosette 5 5') }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
said('a depth of nought', sub { kaleidoscope(%small, solid => 1, depth => 0) }, qr/\Akaleidoscope: depth is a whole number from 1 to 32\z/);
said('a depth of 33', sub { kaleidoscope(%small, solid => 1, depth => 33) }, qr/\Akaleidoscope: depth is a whole number from 1 to 32\z/);
said('a name with no value', sub { kaleidoscope(%small, 'size') }, qr/\Akaleidoscope takes name and value pairs\z/);
{
    Video::Kaleidoscope::_allocator_hook(0);
    said('no memory for a kaleidoscope', sub { kaleidoscope(%small) }, qr/\Akaleidoscope: no memory\z/);
    Video::Kaleidoscope::_allocator_restore();
    # Memory that runs out at each asking in turn: the same words each
    # time, and nothing left held.
    Video::Kaleidoscope::_allocator_hook(-1);
    { my $counted = kaleidoscope(%small) }
    my $askings = Video::Kaleidoscope::_allocator_calls();
    cmp_ok($askings, '>=', 3, "a kaleidoscope asks for memory $askings times");
    for my $n (1 .. $askings - 1) {
        Video::Kaleidoscope::_allocator_hook($n);
        said("no memory at asking $n of a kaleidoscope", sub { kaleidoscope(%small) }, qr/\Akaleidoscope: no memory\z/);
        is(Video::Kaleidoscope::_allocator_live(), 0, 'and nothing is left held');
    }
    Video::Kaleidoscope::_allocator_restore();
}

# A number is a whole number and nothing else, however it is written.
{
    my $frame = kaleidoscope(%small)->frame(0);
    for my $size ('32', ' 32', '32 ', '+32', '32.0', '32.000', '32.', 32.0, do { my $s = '32'; my $n = $s + 0; $s }) {
        is(eval { kaleidoscope(%small, size => $size)->frame(0) }, $frame, "a size written \"$size\" is 32") or diag $@;
    }
    my $word = 'large';
    { no warnings; my $used = $word + 0 }
    for my $case ([ '-32', 'under nought' ], [ '32.5', 'a fraction as text' ], [ '32x', 'digits and a letter' ], [ '3 2', 'two numbers' ], [ '', 'nothing' ], [ '+', 'a sign alone' ],
                  [ '99999999999999999999', 'too long for a number' ], [ [], 'a reference' ], [ \'32', 'a reference to a number' ], [ $word, 'a word that was once used as a number' ],
                  [ 18446744073709551615, 'the largest whole number a perl may hold' ], [ 1e300, 'a number past every whole number' ], [ 9**9**9, 'infinity' ], [ -9**9**9, 'minus infinity' ],
                  [ 9**9**9 - 9**9**9, 'what is no number' ], [ 32.5, 'a fraction' ], [ -32, 'a number under nought' ]) {
        my ($size, $what) = @$case;
        said("a size that is $what", sub { kaleidoscope(%small, size => $size) }, qr/\Akaleidoscope: size is an even whole number from 16 to 4096\z/);
    }
}
{
    # A fold that cannot be told from a wall is refused and not guessed.
    Video::Kaleidoscope::_sine_bits(8);
    my @refused = grep { !eval { kaleidoscope(%small, size => 180, seed => "seed $_"); 1 } } 1 .. 12;
    Video::Kaleidoscope::_sine_bits(60);
    cmp_ok(scalar @refused, '>', 0, 'with sines of 8 bits some mirrors cannot be drawn');
    said('mirrors that cannot be drawn at a size', sub { Video::Kaleidoscope::_sine_bits(8); my $made = eval { kaleidoscope(%small, size => 180, seed => "seed $refused[0]") }; my $why = $@; Video::Kaleidoscope::_sine_bits(60); die $why unless $made },
        qr/\Akaleidoscope: these mirrors cannot be drawn at this size\. Give another size\z/);
}

# A chain of seeds.
{
    my %chain = (colours => \@colours, size => 32, seconds => 5);
    said('a seed and seeds', sub { kaleidoscope(%chain, seed => 'a', seeds => ['b']) }, qr/\Akaleidoscope: give seed or seeds, and not both\z/);
    said('seeds that are no list', sub { kaleidoscope(%chain, seeds => 'tulip') }, qr/\Akaleidoscope: seeds are a list of 1 to 64 seeds\z/);
    said('no seeds in the list', sub { kaleidoscope(%chain, seeds => []) }, qr/\Akaleidoscope: seeds are a list of 1 to 64 seeds\z/);
    said('65 seeds', sub { kaleidoscope(%chain, seeds => [ 1 .. 65 ]) }, qr/\Akaleidoscope: seeds are a list of 1 to 64 seeds\z/);
    said('a seed with two lengths', sub { kaleidoscope(%chain, seeds => [ [ 'a', 1, 2 ] ]) }, qr/\Akaleidoscope: a seed with its seconds is a list of the two\z/);
    said('a seed in a list by itself', sub { kaleidoscope(%chain, seeds => [ ['a'] ]) }, qr/\Akaleidoscope: a seed with its seconds is a list of the two\z/);
    said('a seed of undef in a chain', sub { kaleidoscope(%chain, seeds => [ 'a', undef ]) }, qr/\Akaleidoscope: a seed is bytes, and undef was given\z/);
    said('a seed of undef with a length', sub { kaleidoscope(%chain, seeds => [ [ undef, 2 ] ]) }, qr/\Akaleidoscope: a seed is bytes, and undef was given\z/);
    said('a seed that is a hash with no seed in it', sub { kaleidoscope(%chain, seeds => [ {} ]) }, qr/\Akaleidoscope: a seed is bytes, and undef was given\z/);
    said('a seed that is a hash with a seed of undef', sub { kaleidoscope(%chain, seeds => [ { seed => undef } ]) }, qr/\Akaleidoscope: a seed is bytes, and undef was given\z/);
    said('a seed that says its size', sub { kaleidoscope(%chain, seeds => [ { seed => 'a', size => 64 } ]) }, qr/\Akaleidoscope: a seed has seed, seconds, solid, tube, mirrors, length, shapes, solids, motion, eye and lens, and not size\z/);
    said('a seed that says no seconds', sub { kaleidoscope(%chain, seeds => [ { seed => 'a', seconds => 0 } ]) }, qr/\Akaleidoscope: seconds is a whole number from 1 to 3600\z/);
    said('a seed with mirrors of no name', sub { kaleidoscope(%chain, seeds => [ { seed => 'a', mirrors => 'dome' } ]) }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
    said('a solid seed with flat mirrors', sub { kaleidoscope(%chain, seeds => [ { seed => 'a', solid => 1, mirrors => '45-45-90' } ]) }, qr/\Akaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, prism 60-60-60, prism 30-60-90, tetrahedron 1, tetrahedron 2, tetrahedron 3, jewel tetrahedron, jewel octahedron, jewel icosahedron, rosette, rosette N from 2 to 12, and either rosette with floor after it\z/);
    said('a flat seed in a solid chain with a room', sub { kaleidoscope(%chain, solid => 1, seeds => [ { seed => 'a', solid => 0, mirrors => 'box' } ]) }, qr/\Akaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90\z/);
    said('a seed that is a list of a list', sub { kaleidoscope(%chain, seeds => [ [ [ 'a' ], 2 ] ]) }, qr/\Akaleidoscope: a seed is bytes, and a reference was given\z/);
    said('a seed that plays for no seconds', sub { kaleidoscope(%chain, seeds => [ [ 'a', 0 ] ]) }, qr/\Akaleidoscope: seconds is a whole number from 1 to 3600\z/);
    said('a seed that plays for a word', sub { kaleidoscope(%chain, seeds => [ [ 'a', 'long' ] ]) }, qr/\Akaleidoscope: seconds is a whole number from 1 to 3600\z/);
    said('a blend longer than a seed plays', sub { kaleidoscope(%chain, seeds => [ 'a', [ 'b', 2 ] ], blend => 3) },
        qr/\Akaleidoscope: blend is no longer than the shortest seed plays, which is 2 seconds\z/);
    said('a blend longer than every seed plays', sub { kaleidoscope(%chain, seeds => [ 'a', 'b' ], blend => 6) },
        qr/\Akaleidoscope: blend is no longer than the shortest seed plays, which is 5 seconds\z/);
    said('a blend that is a word', sub { kaleidoscope(%chain, seeds => [ 'a', 'b' ], blend => 'slow') }, qr/\Akaleidoscope: blend is a whole number from 0 to 3600\z/);
    said('a chain too long for a file to say', sub { kaleidoscope(%chain, seeds => [ map { [ $_, 3600 ] } 1 .. 64 ], rate => 2000000000) },
        qr/\Akaleidoscope: a video of that rate and that many seconds has no frames, or more/);
    ok(eval { kaleidoscope(%chain, seed => 'a', blend => 60); 1 }, 'a blend is nothing to a kaleidoscope of one seed') or diag $@;
}

my $k = kaleidoscope(%small);

# frame.
said('a frame past the last', sub { $k->frame(30) }, qr/\Aframe: there are 30 frames, numbered from 0\z/);
said('a frame before the first', sub { $k->frame(-1) }, qr/\Aframe: there are 30 frames, numbered from 0\z/);
said('a frame that is a word', sub { no warnings; $k->frame('first') }, qr/\Aframe: there are 30 frames, numbered from 0\z/);
said('a frame that is a fraction', sub { $k->frame(1.5) }, qr/\Aframe: there are 30 frames, numbered from 0\z/);
said('a frame of an odd size', sub { $k->frame(0, size => 33) }, qr/\Aframe: size is an even whole number from 16 to 4096\z/);
said('a frame with a name that is not known', sub { $k->frame(0, side => 32) }, qr/\Aframe: no argument is called side\z/);
said('a frame with a name and no value', sub { $k->frame(0, 'size') }, qr/\Aframe takes name and value pairs\z/);
{
    Video::Kaleidoscope::_allocator_hook(0);
    said('no memory for a frame at another size', sub { $k->frame(0, size => 64) }, qr/\Aframe: no memory\z/);
    Video::Kaleidoscope::_allocator_restore();
    is(length $k->frame(0, size => 64), 64 * 64 * 4, 'and with memory back the frame is drawn');
}

# mirrors_hold.
{
    Video::Kaleidoscope::_sine_bits(8);
    my @refused = grep { !eval { $k->mirrors_hold(0, size => $_); 1 } } 90, 180, 100, 126;
    Video::Kaleidoscope::_sine_bits(60);
    cmp_ok(scalar @refused, '>', 0, 'with sines of 8 bits check one cannot be made at some sizes');
    said('a check at a size the mirrors cannot be drawn at', sub { Video::Kaleidoscope::_sine_bits(8); my $held = eval { $k->mirrors_hold(0, size => $refused[0]) }; my $why = $@; Video::Kaleidoscope::_sine_bits(60); die $why unless $held },
        qr/\Amirrors_hold: these mirrors cannot be drawn at this size\. Give another size\z/);
    ok($k->mirrors_hold(0, size => $refused[0] // 180)->{ok}, 'and with every bit back it is made and holds');
}
said('a check of a frame past the last', sub { $k->mirrors_hold(30) }, qr/\Amirrors_hold: there are 30 frames, numbered from 0\z/);
said('a check at an odd size', sub { $k->mirrors_hold(0, size => 17) }, qr/\Amirrors_hold: size is an even whole number from 16 to 4096\z/);
said('a check with a name that is not known', sub { $k->mirrors_hold(0, walls => 2) }, qr/\Amirrors_hold: no argument is called walls\z/);

# write.
said('a path in no directory', sub { $k->write(path('no', 'such', 'x.mp4')) }, qr/\Awrite: .*x\.mp4 could not be written: \S/);
said('a path with a zero byte in it', sub { $k->write(path("x\0y.mp4")) }, qr/\Awrite: a path is at least one byte, and none of them a zero byte\z/);
said('no path', sub { $k->write('') }, qr/\Awrite: a path is at least one byte/);
said('a path that is undef', sub { no warnings; $k->write(undef) }, qr/\Awrite: a path is bytes, and undef was given\z/);
said('a path that is a reference', sub { $k->write([]) }, qr/\Awrite: a path is bytes, and a reference was given\z/);
said('a path with a character above 255', sub { $k->write(path("x\x{263A}.mp4")) }, qr/\Awrite: a path is bytes, and this has a character above 255 in it\z/);
said('each that is no code', sub { $k->write(path('x.mp4'), each => 'often') }, qr/\Awrite: each is code\z/);
said('a name that is not known', sub { $k->write(path('x.mp4'), every => sub { 1 }) }, qr/\Awrite: no argument is called every\z/);
said('a hash of metadata that is a word', sub { $k->write(path('x.mp4'), meta => 'word') }, qr/\Awrite: meta is a hash\z/);
said('chapters that are a hash', sub { $k->write(path('x.mp4'), chapters => {}) }, qr/\Awrite: chapters are a true value or a list of titles\z/);
said('two titles for one chapter', sub { $k->write(path('x.mp4'), chapters => [ 'a', 'b' ]) }, qr/\Awrite: 2 titles were given for 1 chapters\z/);
said('chapters asked for and given', sub { $k->write(path('x.mp4'), chapters => 1, meta => { chapters => [ { frame => 0, title => 'a' } ] }) },
     qr/\Awrite: chapters are given in meta or made here, and both were asked for\z/);
said('a key of the recipe\'s name beside the recipe', sub { $k->write(path('x.mp4'), recipe => 1, meta => { keys => { 'kaleidoscope.size' => 9 } }) },
     qr/\Awrite: a key named kaleidoscope\.size is the recipe's\z/);
{
    no warnings 'redefine';
    local *Video::Frames::_abi_items = sub { 'no list' };
    said('a Video::Frames that gives no list of items', sub { $k->write(path('x.mp4'), meta => { title => 'Tulip' }) }, qr/\Awrite: Video::Frames gave no list of what the video says\z/);
}
{
    Video::Frames::_allocator_hook(0);
    said('no memory in Video::Frames for a video', sub { $k->write(path('x.mp4')) }, qr/\Awrite: no memory\z/);
    Video::Frames::_allocator_restore();
    ok(!-e path('x.mp4'), 'and nothing is left at the path');
}
$k->write(path('whole.mp4'));

# decodes.
said('a file that is not there', sub { $k->decodes(path('none.mp4')) }, qr/\Adecodes: .*none\.mp4 could not be read: \S/);
{
    open my $out, '>', path('words.mp4') or die $!;
    print {$out} 'words' x 100;
    close $out;
}
said('a file of words', sub { $k->decodes(path('words.mp4')) }, qr/\Adecodes: .*words\.mp4 is not a video of a kind read here\z/);
said('a path that is undef', sub { no warnings; $k->decodes(undef) }, qr/\Adecodes: a path is bytes, and undef was given\z/);
said('each that is no code', sub { $k->decodes(path('whole.mp4'), each => [ 1 ]) }, qr/\Adecodes: each is code\z/);
{
    Video::Frames::_allocator_hook(0);
    said('no memory in Video::Frames for a reader', sub { $k->decodes(path('whole.mp4')) }, qr/\Adecodes: no memory\z/);
    Video::Frames::_allocator_restore();
}

# play.
said('loops of 0', sub { $k->play(loops => 0) }, qr/\Aplay: loops is a whole number from 1 to 1000000\z/);
said('a name that is not known', sub { $k->play(times => 2) }, qr/\Aplay: no argument is called times\z/);

# A tube.
said('a seed both solid and seen down a tube', sub { kaleidoscope(%small, solid => 1, tube => 1) }, qr/\Akaleidoscope: a seed is solid or is seen down a tube, and not both\z/);
said('a length and no tube', sub { kaleidoscope(%small, length => 400) }, qr/\Akaleidoscope: length is of a seed seen down a tube, and no seed here is one\z/);
said('a tube of no length', sub { kaleidoscope(%small, tube => 1, length => 0) }, qr/\Akaleidoscope: length is a whole number from 100 to 800\z/);

# What a caller says in a seed's place.
said('shapes for a solid kaleidoscope', sub { kaleidoscope(%small, solid => 1, shapes => 20) }, qr/\Akaleidoscope: shapes is of a flat seed or one seen down a tube, and no seed here is one\z/);
said('solids for a flat one', sub { kaleidoscope(%small, solids => 8) }, qr/\Akaleidoscope: solids is of a solid seed, and no seed here is one\z/);
said('a lens for a flat one', sub { kaleidoscope(%small, lens => 100) }, qr/\Akaleidoscope: lens is of a solid seed or one seen down a tube, and no seed here is one\z/);
said('an eye for a flat seed of a chain', sub { kaleidoscope(%small, seeds => [ { seed => 'a', eye => 'still' }, { seed => 'b', solid => 1 } ], seed => undef) },
    qr/\Akaleidoscope: eye is of a solid seed or one seen down a tube, and the seed that says it is not one\z/);
said('an eye that hovers', sub { kaleidoscope(%small, solid => 1, eye => 'hovers') }, qr/\Akaleidoscope: eye is still or round\z/);
said('an eye that is a list', sub { kaleidoscope(%small, solid => 1, eye => [ 'still' ]) }, qr/\Akaleidoscope: eye is still or round\z/);
said('five shapes', sub { kaleidoscope(%small, shapes => 5) }, qr/\Akaleidoscope: shapes is a whole number from 6 to 40\z/);
said('seventeen solids', sub { kaleidoscope(%small, solid => 1, solids => 17) }, qr/\Akaleidoscope: solids is a whole number from 1 to 16\z/);
said('motion of four', sub { kaleidoscope(%small, motion => 4) }, qr/\Akaleidoscope: motion is a whole number from 0 to 3\z/);
said('a lens of 29', sub { kaleidoscope(%small, solid => 1, lens => 29) }, qr/\Akaleidoscope: lens is a whole number from 30 to 400\z/);

# A kaleidoscope that zooms in.
said('a ratio of 3', sub { kaleidoscope(%small, zoom => 1, ratio => 3) }, qr/\Akaleidoscope: ratio is 2, 4 or 8\z/);
said('a ratio with no zoom', sub { kaleidoscope(%small, ratio => 4) }, qr/\Akaleidoscope: ratio is of a kaleidoscope that zooms in, and this is not one\z/);
said('realms with seeds', sub { kaleidoscope(%small, seed => undef, seeds => [ 'a', 'b' ], zoom => 1, realms => 2) },
    qr/\Akaleidoscope: realms is how many are made from one seed, and seeds are each a realm already\z/);
said('a zoom with a blend', sub { kaleidoscope(%small, zoom => 1, blend => 1) }, qr/\Akaleidoscope: a kaleidoscope that zooms in has no blend: each realm is inside the one before it\z/);
said('a solid zoom', sub { kaleidoscope(%small, zoom => 1, solid => 1) }, qr/\Akaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube\z/);

# still and tile.
said('a still that ends as no picture does', sub { $k->still(path('x.mp4')) }, qr/\Astill: .*x\.mp4 does not end as a picture's file does: \.png, \.jpg, \.jpeg, \.gif, \.bmp or \.webp\z/);
said('a tile that ends as no picture does', sub { $k->tile(path('x')) }, qr/\Atile: .*x does not end as a picture's file does: \.png, \.jpg, \.jpeg, \.gif, \.bmp or \.webp\z/);
said('a tile of a solid kaleidoscope', sub { kaleidoscope(%small, solid => 1)->tile(path('x.png')) },
    qr/\Atile: only a kaleidoscope of one flat seed, whose mirrors are a rectangle or a 45-45-90 triangle, has a tile\z/);
said('a still of a frame there is none of', sub { $k->still(path('x.png'), frame => 1e9) }, qr/\Astill: there are \d+ frames, numbered from 0\z/);
said('a still at a size that is odd', sub { $k->still(path('x.png'), size => 17) }, qr/\Astill: size is an even whole number from 16 to 4096\z/);
said('a still where there is no directory', sub { $k->still(path('none', 'x.png')) }, qr/\Astill: .*x\.png could not be written: /);
{
    require Image::Pixels;
    Image::Pixels::_allocator_hook(0);
    said('a still with no memory to pack it in', sub { $k->still(path('x.png')) }, qr/\Astill: Image::Pixels refused: more pixels than were allowed, or no memory for them\z/);
    Image::Pixels::_allocator_restore();
}

# A video that cannot be finished: the path becomes a directory with a
# file in it while the last frame is written.
{
    my $before = join ' ', sort glob path('*');
    said('a path that is a directory by the time the video is whole', sub {
        $k->write(path('late.mp4'), each => sub {
            if ($_[0] == $_[1]) {
                mkdir path('late.mp4') or die "cannot make the directory: $!";
                open my $in_it, '>', path('late.mp4', 'kept') or die "cannot write in it: $!";
                close $in_it;
            }
            1;
        });
    }, qr/\Awrite: .*late\.mp4 could not be written: \S/);
    unlink path('late.mp4', 'kept');
    rmdir path('late.mp4');
    is(join(' ', sort glob path('*')), $before, 'and nothing is left beside it');
}

# A disk that fails at each system call of writing a video in turn.
{
    Video::Frames::_filing_hook(-1);
    $k->write(path('counted.mp4'));
    my $calls = Video::Frames::_filing_restore();
    cmp_ok($calls, '>', 30, "a video of 30 frames is written in $calls system calls");
    my ($unsaid, $left) = (0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n);
        my $lived = eval { $k->write(path('failing.mp4')); 1 };
        Video::Frames::_filing_restore();
        $unsaid++ unless !$lived && $@ =~ /\Awrite: .*failing\.mp4 could not be written: \S/;
        $left++ if -e path('failing.mp4') || -e path('failing.mp4.writing');
    }
    is($unsaid, 0, 'with each of them failing in turn, write says the file could not be written and why');
    is($left, 0, 'and leaves neither the file nor the one beside it');
    ok($k->write(path('failing.mp4')), 'and with the disk well again the video is written');
}

# Memory in Video::Frames that runs out at each asking in turn, while a
# video is written and while one is read back.
{
    Video::Frames::_allocator_hook(-1);
    $k->write(path('counted.mp4'));
    my $writing = Video::Frames::_allocator_calls();
    Video::Frames::_allocator_hook(-1);
    $k->decodes(path('whole.mp4'));
    my $reading = Video::Frames::_allocator_calls();
    Video::Frames::_allocator_restore();
    my ($unsaid, $left, $held) = (0, 0, 0);
    for my $n (0 .. $writing - 1) {
        Video::Frames::_allocator_hook($n);
        my $lived = eval { $k->write(path('short.mp4')); 1 };
        $held++ if Video::Frames::_allocator_live();
        Video::Frames::_allocator_restore();
        $unsaid++ unless !$lived && $@ =~ /\Awrite: no memory at /;
        $left++ if -e path('short.mp4') || -e path('short.mp4.writing');
    }
    is($unsaid, 0, "with each of Video::Frames' $writing askings failing in turn, write says there is no memory");
    is($left, 0, 'and leaves no file');
    is($held, 0, 'and nothing of Video::Frames is left held');
    ($unsaid, $held) = (0, 0);
    for my $n (0 .. $reading - 1) {
        Video::Frames::_allocator_hook($n);
        my $lived = eval { $k->decodes(path('whole.mp4')); 1 };
        $held++ if Video::Frames::_allocator_live();
        Video::Frames::_allocator_restore();
        $unsaid++ unless !$lived && $@ =~ /\Adecodes: no memory at /;
    }
    is($unsaid, 0, "and with each of its $reading askings failing while a video is read back, decodes says so");
    is($held, 0, 'with nothing left held');
    push @raised, 'write: no memory', 'decodes: no memory';
    ok($k->decodes(path('whole.mp4'))->{ok}, 'and the file is as it was');
}

# A method on what is no kaleidoscope.
for my $method (qw(about frame write play mirrors_hold decodes)) {
    my $fake = bless \(my $nothing = 0), 'Video::Kaleidoscope';
    my @with = $method eq 'about' || $method eq 'play' ? () : $method eq 'write' || $method eq 'decodes' ? (path('x.mp4')) : (0);
    said("$method on a scalar blessed by hand", sub { $fake->$method(@with) }, qr/\A\Q$method\E is called on what kaleidoscope gives\z/);
}
{
    # A scalar that has something of perl's own hung on it, and nothing of
    # this module's.
    my $searched = 'a string that was searched';
    pos($searched) = 3;
    said('about on a scalar with something else hung on it', sub { (bless \$searched, 'Video::Kaleidoscope')->about }, qr/\Aabout is called on what kaleidoscope gives\z/);
}
said('about as a function of a word', sub { Video::Kaleidoscope::about('a word') }, qr/\Aabout is called on what kaleidoscope gives\z/);
said('frame of a hash blessed by hand', sub { Video::Kaleidoscope::frame(bless({}, 'Video::Kaleidoscope'), 0) }, qr/\Aframe is called on what kaleidoscope gives\z/);

# An argument changed while the others are read: a tied value whose FETCH
# frees the scalar the name beside it is in.
{
    package Video::Kaleidoscope::Freer;
    our $name;
    sub TIESCALAR { bless [], shift }
    sub FETCH { undef $name; 32 }
    package main;
    $Video::Kaleidoscope::Freer::name = 'size';
    tie my $size, 'Video::Kaleidoscope::Freer';
    said('a name freed while its value is read', sub { kaleidoscope(colours => \@colours, seed => 'tulip', $Video::Kaleidoscope::Freer::name => $size) },
         qr/\Aan argument was changed while the others were being read\z/);
}

# The two lists. A croak of the sources is its words with a pattern where
# a number or a name is put in.
{
    my @sources = map { File::Spec->catfile($here, File::Spec->updir, @$_) } [ 'Kaleidoscope.xs' ], [ 'xs', 'kaleidoscope.xs' ];
    my %source;
    for my $file (@sources) {
        open my $in, '<', $file or next;
        my $text = do { local $/; <$in> };
        close $in;
        # Only what a person can reach: the helpers and the functions of
        # the surface. The doors of the tests are in another file, and
        # the program prints its words and does not croak them.
        while ($text =~ /\b(?:croak|Perl_newSVpvf)\(\s*(?:aTHX_\s*)?((?:"(?:[^"\\]|\\.)*"\s*)+)/g) {
            my $words = join '', $1 =~ /"((?:[^"\\]|\\.)*)"/g;
            $words =~ s/\\"/"/g;
            $source{$words} = 1;
        }
        while ($text =~ /static const char \*const words = "((?:[^"\\]|\\.)*)"/g) {
            $source{$1} = 1;
        }
    }
    SKIP: {
        skip 'the sources are not beside the tests', 3 unless keys %source;
        delete $source{$_} for '%s', '%', grep { /^_/ || /^ at / } keys %source;
        my %pattern;
        for my $words (keys %source) {
            my $p = join '.*', map { quotemeta } split /%(?:s|lu|ld|d|u)/, $words, -1;
            $pattern{$words} = qr/\A$p\z/s;
        }
        # What can only be said with a terminal, or by a program of its
        # own, is named here and is not raised.
        my %not_raised = (
            'play: the frames could not be shown' => 'said where a terminal or Video::Frames fails, and raised by t/02-frames.t and xt/program-terminal.t',
            '%s: Video::Frames refused: %s' => 'said where Video::Frames is not there, and raised in a program of its own by t/02-frames.t',
            'a reference is not bytes' => 'said by the doors of the tests alone: a function of the surface says it in its own words first',
            'Video::Kaleidoscope needs Video::Frames, and could not have it: %' => 'raised in programs of their own by t/02-frames.t',
            'Video::Kaleidoscope needs Video::Frames, and could not have it: it gave no table' => 'raised in a program of its own by t/02-frames.t',
            '%s: a box has three sizes over nought' => 'said by the doors of the tests alone, and raised by t/81-room.t',
            '%s: a room has a length over nought, and a height where it is a prism' => 'said by the doors of the tests alone, and raised by t/85-rooms.t',
            '%s: a rosette has an n from 2 to 12, a length and a height over nought' => 'said by the doors of the tests alone, and raised by t/85-rooms.t',
            '%s: a picture is written by Image::Pixels, which could not be had: %' => 'said where Image::Pixels is not there, and raised in a program of its own by t/87-stills.t',
            '%s: a list of %ld numbers' => 'said by the doors of the tests alone, and raised by t/80-space.t',
            '%s: a list of no more than %d solids' => 'said by the doors of the tests alone, and raised by t/81-room.t',
            '%s: a solid has a making and a flat shape' => 'said by the doors of the tests alone, and raised by t/82-solids.t',
        );
        my @unraised;
        for my $words (sort keys %source) {
            next if $not_raised{$words};
            push @unraised, $words unless grep { $_ =~ $pattern{$words} } @raised;
        }
        is_deeply(\@unraised, [], 'every croak the sources have is raised by a test above') or diag(join "\n", @unraised);
        my @unknown = grep { my $r = $_; !grep { $r =~ $_ } values %pattern } @raised;
        is_deeply(\@unknown, [], 'and every croak raised is one the sources have') or diag(join "\n", @unknown);
        is(scalar(grep { !$source{$_} } keys %not_raised), 0, 'and each croak named as not raised is one the sources have')
            or diag(join "\n", grep { !$source{$_} } keys %not_raised);
        cmp_ok(scalar keys %source, '>=', 25, scalar(keys %source) . ' croaks are in the sources');
    }
}

done_testing;
