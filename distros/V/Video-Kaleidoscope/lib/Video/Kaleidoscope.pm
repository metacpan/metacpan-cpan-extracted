package Video::Kaleidoscope;

use 5.010;
use strict;
use warnings;

use Ex::Op;
use Video::Frames ();

our $VERSION = '0.05';

our (@EXPORT_OK, %EXPORT_TAGS);

BEGIN {
    @EXPORT_OK   = qw(kaleidoscope);
    %EXPORT_TAGS = (all => [@EXPORT_OK]);
}

require XSLoader;
XSLoader::load('Video::Kaleidoscope', $VERSION);

1;

__END__

=head1 NAME

Video::Kaleidoscope - colours and a seed made into a looping kaleidoscope video

=head1 VERSION

Version 0.05

=head1 SYNOPSIS

    use Video::Kaleidoscope qw(kaleidoscope);

    my $k = kaleidoscope(
        colours => [ '#ff0044', '#ffd400', '#0b3d91' ],
        seed    => 'tulip',
        size    => 240,
        seconds => 2,
    );

    my $about = $k->about;
    print "$about->{mirrors}, $about->{shapes} shapes, $about->{frames} frames\n";

    my $rgba = $k->frame(0);

    my $made = $k->write('tulip.mp4');
    print "$made->{path}: $made->{bytes} bytes\n";

    $k->write('tulip-said.mp4',
        meta     => { title => 'Tulip', comment => 'two seconds' },
        recipe   => 1,
        chapters => 1,
    );

    $k->play;

    $k->still('tulip.png', frame => 40);

    my $held = $k->mirrors_hold(0);
    my $read = $k->decodes('tulip.mp4');
    print "the mirrors hold\n" if $held->{ok};
    print "the decoder gives back every frame\n" if $read->{ok};

    my $room = kaleidoscope(
        colours => [ '#ff0044', '#ffd400', '#0b3d91' ],
        seed    => 'tulip',
        solid   => 1,
        mirrors => 'jewel icosahedron',
        size    => 240,
        seconds => 2,
    );
    $room->write('tulip-solid.mp4');

=head1 DESCRIPTION

Video::Kaleidoscope takes a list of colours and a seed and makes a short
video of a kaleidoscope: outlined and shaded shapes in those colours on a
plane that slides and rocks beneath mirrors, and comes back at the end to
where it began, so that the video loops with no join.

The seed chooses everything that the colours and the settings do not: how
the mirrors are arranged, how many shapes there are, what each is, where it
goes and how fast. The same colours, the same seed and the same settings
give the same video, byte for byte, on every machine and on every day. A
seed that made a picture worth keeping makes it again whenever it is asked.

With no settings the video is 1080 pixels a side, 30 frames a second and
10 seconds long, which is 300 frames. It is H.264 in an MP4 file, written
through L<Video::Frames>, and opens in a browser, on a phone and in a video
player.

With C<solid> the mirrors are in space and not on a plane. Solid shapes in
the colours given turn between them, an eye moves among them or round
them, and what it sees is the shapes and their images in the mirrors, each
image a little darker than the one before. See L</A SOLID KALEIDOSCOPE>.

With C<tube> the flat picture is seen as it is in a kaleidoscope held to
the eye: close, down a tube whose walls are the mirrors, by an eye that
moves round and goes down the tube and back. See L</DOWN A TUBE>.

With C<zoom> the picture goes in for ever. Each seed is a realm, a flat
kaleidoscope with the next one inside it at its middle, and as the frame
goes in each realm grows out of the middle of the one before. See
L</ZOOMING IN>.

A kaleidoscope also gives any of its frames as pixels, plays itself in a
terminal, and checks itself in two ways: that every mirror really is a
mirror, and that a decoder gives back every frame of a file it wrote.

The program L<kaleidoscope> does the same from a command line.

=head1 FUNCTIONS

Nothing is exported unless it is asked for. C<kaleidoscope> can be asked for
by name, and C<:all> asks for it too.

=head2 kaleidoscope

    my $k = kaleidoscope(
        colours => [ '#ff0044', '#ffd400', '#0b3d91' ],
        seed    => 'tulip',
        size    => 1080,
        rate    => 30,
        seconds => 10,
        quality => 70,
    );

Makes a kaleidoscope. C<colours> must be given, and one of C<seed> and
C<seeds>. The rest are the settings.

=over 4

=item colours

A list of 2 to 16 colours. See L</COLOURS>.

=item seed

Any bytes. See L</THE SEED>.

=item seeds

A list of 1 to 64 seeds in place of C<seed>, for a kaleidoscope that plays
each in turn and blends each into the next. An entry is a seed, or a list
of a seed and how many seconds it plays, or a hash of C<seed> and any of
C<seconds>, C<solid>, C<tube> and C<mirrors> for that seed alone. See
L</A CHAIN OF SEEDS>.

    seeds => [ 'tulip', [ 'amber', 4 ], { seed => 'glass', solid => 1, mirrors => 'box' } ],

=item mirrors

The mirrors by name, in place of those the seed would choose. The seed
still chooses everything else, and the shapes are the ones it has with its
own mirrors.

For a flat kaleidoscope it is C<rosette>, C<rectangle>, C<45-45-90>,
C<60-60-60> or C<30-60-90>, or C<rosette> and an n from 2 to 12, as
C<rosette 7> is. See L</THE MIRRORS>. For a solid one it is the name of a
room. See L</A SOLID KALEIDOSCOPE>.

The mirrors a seed would choose, given by name, make the video the seed
makes alone.

=item solid

True for mirrors in space. See L</A SOLID KALEIDOSCOPE>.

=item tube

True for the flat picture seen down a tube of its mirrors. See
L</DOWN A TUBE>. Not with C<solid>.

=item length

For a tube: how long it is, in hundredths of the length of the cell
between its mirrors, from 100 to 800. The seed chooses from 250 to 430
where it is not given.

=item zoom

True for a kaleidoscope that zooms in through one realm after another.
See L</ZOOMING IN>. Not with C<solid>, C<tube> or C<blend>.

=item realms

For C<zoom> with one C<seed>: how many realms are made from it, from 1 to
64. 4 where it is not given. With C<seeds> each seed is a realm, and this
is not said.

=item ratio

For C<zoom>: how many times the size of the realm inside it a realm is.
2, 4 or 8, and 4 where it is not given.

=item depth

For a solid kaleidoscope: through how many mirrors a ray is followed in a
room that closes, from 1 to 32. 8 where it is not given. Down a tube it is
over how many walls the picture darkens to half its light.

=item shapes, solids

How many shapes a flat kaleidoscope or a tube has, from 6 to 40, and how
many solids a solid one has, from 1 to 16, in place of what the seed would
choose, which is from 14 to 24 shapes and from 5 to 10 solids. The first
of them are the ones the seed has.

=item motion

How many times the shapes or the solids go through their motions in the
loop: 0 for none at all, 1 as the seed has it, 2 or 3 for twice or three
times. Only a whole number, so that the loop still closes. A flat
kaleidoscope with a motion of 2 shows in its frame n what it shows in
frame 2n with a motion of 1. An eye goes round once whatever the motion
is.

=item eye

For a solid kaleidoscope or a tube: C<still> for an eye that stays where
it is in the first frame and looks where it looks there, or C<round> for
one that goes round, which is how it is where nothing is said.

=item lens

For a solid kaleidoscope or a tube: how long the eye's lens is, in
hundredths of the frame's shorter side, from 30 to 400. A short lens sees
wide and a long one sees close. The seed chooses from 65 to 105 for a
solid kaleidoscope, and for a tube the lens that shows as much of its end
as the seed chose.

Each of these is of every seed of a chain that it can be of, and a seed
of a chain may say any of them for itself. One that is of no seed here is
a mistake and is said to be. The value the seed would choose, which
L</about> gives, makes the video the seed makes alone.

=item threads

On how many threads a frame is drawn, from 1 to 64. Where it is not given
it is as many as the machine runs at once, to 16 at the most. The rows of
a frame are shared out among them. A frame is the same bytes whatever the
number, and so is a file.

=item blend

For C<seeds>: how many whole seconds each seed takes to blend into the
next, from 0 to as long as the shortest of them plays. 1 where it is not
given. With 0 each seed is cut to the next.

=item size

How many pixels a side the video is: an even whole number from 16 to 4096.
Where it is not given it is 1080, or 720 where any seed is solid.

=item width, height

For a video that is not square: how many pixels wide and how many high,
each an even whole number from 16 to 4096. Each is the C<size> where it is
not given, so C<< width => 1920 >> alone is 1920 by 1080.

    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', width => 1920, height => 1080);

The mirrors are placed at the middle of the frame and measured against its
shorter side. A wide frame of rectangles or triangles shows more of the
same plane at its sides. A rosette's shapes are laid out as far as the
frame's corners, whatever its shape.

=item rate

How many frames a second: a whole number, or a list of two for a rate that
is a fraction, as C<[30000, 1001]> is. 30 where it is not given.

=item seconds

How long the loop is: a whole number from 1 to 3600. 10 where it is not
given. The frames are the seconds times the rate, rounded down. With
C<seeds> it is how long each seed plays that has no length of its own.

=item quality

From 1 to 100, as L<Video::Frames> takes it. 70 where it is not given. A
higher quality is a larger file and a picture nearer to the frames as they
were drawn.

=back

Everything the seed chooses is chosen here, and the place of every pixel
between the mirrors is worked out here once. Drawing a frame afterwards is
quick: about a tenth of a second at 1080 a side on the machine this was
written on.

=head1 METHODS

=head2 about

    my $about = $k->about;

Gives what the seed chose and the settings, as a hash.

=over 4

=item look

The number of the look. It is 1, for a flat kaleidoscope and for a solid
one. See L</THE SEED>.

=item mirrors

C<rosette>, C<rectangle>, C<45-45-90>, C<60-60-60> or C<30-60-90>. See
L</THE MIRRORS>. For a solid kaleidoscope it is the name of its room, with
C<rosette> or C<rosette floor> for a rosette of any n.

=item angle, copies

For a rosette. C<angle> is a list of two numbers, 180 and n, for two
mirrors that meet at 180 / n degrees. C<copies> is how many times the
picture between them is seen round the middle, which is 2n. A solid
rosette says the same, and on a floor its copies are 4n.

=item tube, length

For a kaleidoscope seen down a tube. C<tube> is 1 and C<length> is how
long the tube is, in hundredths of the length of its cell. It says its
C<mirrors>, its C<shapes> and for a rosette its C<angle> and C<copies>, as
the flat kaleidoscope does, and its C<depth>.

=item zoom, realms, ratio

For a kaleidoscope that zooms in. C<zoom> is 1, C<realms> is how many
realms it goes through and C<ratio> how many times the one inside it each
is. C<parts> has a hash for each realm, with its C<mirrors> and C<shapes>,
its C<angle> and C<copies> where it is a rosette, the C<frames> it takes
and the frame it C<begins> at. It says no C<seeds> and no C<blend>.

=item solid, solids, depth

For a solid kaleidoscope. C<solid> is 1, C<solids> is how many solid shapes
are in the room, and C<depth> is through how many mirrors a ray is
followed. A solid kaleidoscope says no C<cell>, C<corner>, C<turn> or
C<shapes>.

=item cell, corner

For the other four. C<cell> is a list of two: how long the space between
the mirrors is in pixels, and how high. C<corner> is which of its corners
is at the middle of the frame, counted from 0.

=item turn

How far the mirrors are turned, in steps. See L</THE MIRRORS>.

=item shapes, colours

How many shapes lie on the plane beneath the mirrors, and how many colours
were given.

=item width, height, size

How many pixels wide and high a frame is, and C<size>, which is the shorter
of the two.

=item threads

On how many threads a frame is drawn.

=item motion, eye, lens

How many times the shapes or solids go through their motions in the loop.
For a solid kaleidoscope and a tube, C<eye> is C<still> or C<round>, and
C<lens> is how long the lens is in hundredths of the frame's shorter side.

=item rate, seconds, quality, frames

The settings as they are used. C<rate> is a list of two numbers. C<frames>
is how many frames the loop has. For a chain of seeds C<seconds> and
C<frames> are of the whole chain.

=item seeds, blend, parts

For a chain of more than one seed. C<seeds> is how many there are and
C<blend> the seconds each takes to blend into the next. C<parts> is a list
of a hash for each seed in turn, with C<mirrors>, C<turn>, C<shapes> and
C<angle> and C<copies> or C<cell> and C<corner> as above, or C<solid> and
C<solids> for a solid seed, the C<frames> the seed plays for and the frame
it C<begins> at. The same names at the top of the hash are of the first
seed.

=back

=head2 frame

    my $rgba  = $k->frame(0);
    my $small = $k->frame(0, size => 200);

Gives a frame of the loop as a string of bytes: four for each pixel, red,
green, blue and 255, a row at a time from the top. Frames are numbered from
0. They may be asked for in any order, and a frame is the same however
often it is asked for.

C<size> asks for the frame at another size than the kaleidoscope's own. It
is the same picture drawn again at that size, with edges as soft as one of
its own pixels. The place of every pixel at that size is worked out the
first time and kept until yet another size is asked for.

A frame at another size has the kaleidoscope's own shape. C<size> is its
shorter side, and its longer side is in the same part to it, brought to
the nearest even number: a kaleidoscope of 1920 by 1080 asked for size 540
gives a frame of 960 by 540.

A frame of a solid kaleidoscope is worked out a ray at a time, and nothing
is kept between frames or between sizes. At 720 a side it takes about half
a second of one core on the machine this was written on, and a twelfth of
a second on its ten.

=head2 write

    my $made = $k->write('tulip.mp4');
    my $made = $k->write('tulip.mp4', each => sub {
        my ($done, $of) = @_;
        print STDERR "\r$done of $of";
        return 1;
    });
    my $made = $k->write('tulip.mp4',
        meta     => { title => 'Tulip', artist => 'LNATION' },
        recipe   => 1,
        chapters => 1,
    );

Writes the video to a path and gives a hash of C<path>, C<frames>, C<bytes>
and C<level>, the H.264 level the file declares.

Each frame is drawn, written and forgotten, so a long video takes no more
memory than a short one. The file is written beside its path under another
name and takes its own name when it is whole, so a file at the path is
always a whole video.

C<each> is called after every frame with how many frames are written and
how many there are to write. Where it gives back false the writing stops,
nothing is left at the path or beside it, and C<write> gives C<undef>.
Where it dies the same is done, and then it dies with the same words.

C<meta>, C<recipe> and C<chapters> are what the video says of itself. See
L</WHAT A VIDEO SAYS OF ITSELF>. With none of them the file says nothing,
and is the same bytes whether they are left out, undef or false.

=head2 still

    my $made = $k->still('tulip.png');
    my $made = $k->still('tulip.jpg', frame => 40, size => 540);

Writes one frame as a picture, through L<Image::Pixels>. The ending of the
path says what kind of file it is: C<.png>, C<.jpg>, C<.jpeg>, C<.gif>,
C<.bmp> or C<.webp>, in letters of either size. A PNG, a BMP and a WebP
keep every pixel as L</frame> gives it. A JPEG and a GIF do not.

C<frame> is which frame, the first where it is not given. C<size> is as
L</frame> takes it. It gives a hash of C<path>, C<width>, C<height> and
C<frame>. A file at the path is replaced once the new one is whole.

Image::Pixels is asked for when the first picture is written. Where it
cannot be had, C<still> says so and everything else works as it did.

=head2 tile

    my $made = $k->tile('tile.png');
    my $made = $k->tile('tile.png', frame => 40, size => 540);

Writes the piece of a frame that repeats with no seam: laid beside itself
and under itself, as the background of a page is, it is the picture
going on for ever. It takes what L</still> takes and gives what it gives.

A tile is twice the cell between the mirrors each way, and is the top
left of the frame. Only a kaleidoscope of one flat seed whose mirrors are
a rectangle or a 45-45-90 triangle has one. Those are the two whose cells
are whole pixels both ways, which C<mirrors> can ask for by name. The
triangles with a corner of 60 degrees repeat at a length that is no whole
number of pixels, and a rosette does not repeat.

=head2 play

    my $key = $k->play;
    my $key = $k->play(loops => 3);

Plays the loop in the terminal, as well as the terminal can show it: as a
picture where the terminal takes pictures, and in blocks of colour or in
characters where it does not. See L<Video::Frames/THE TERMINAL>.

It draws at the size the terminal can show and plays at the kaleidoscope's
own rate. Where frames cannot be drawn and shown as fast as that, the
frame shown each time is the one whose time it is, and those between are
left out, so the loop takes the time it is meant to. A key ends the
playing. It gives the code of the key that ended
it, or 0 where the loops played to their end. C<q>, Escape and Control-C
are keys like any other here, and it is for the caller to stop on them.

A solid kaleidoscope cannot be drawn as fast as it is shown, and is played
rough: at no more than 128 pixels a side, with each ray followed through
no more than 3 mirrors. It shows how the video moves and not how it looks.

Where standard output is not a terminal it gives C<undef> and writes not
one byte.

=head2 mirrors_hold

    my $held = $k->mirrors_hold(0);
    my $held = $k->mirrors_hold(0, size => 200);

The first check. For a frame, for each mirror, and for every pixel of the
frame, it works out where the mirror sends that pixel and asks for the
picture there. A mirror that is a mirror gives the colour of the pixel
itself. All four bytes are compared and nothing is allowed for rounding.

For a solid kaleidoscope a pixel is what is seen along a ray, and a mirror
sends the ray to another ray. For each mirror of the room and for every
pixel, the pixel's ray is replaced by its image in that mirror and
followed again. A mirror that is a mirror gives the same four bytes.

It gives a hash.

=over 4

=item ok

True where no pixel differs.

=item walls

How many mirrors there are. A frame in which one seed blends into the next
is checked as two pictures, each in its own mirrors, and this is the
mirrors of both. For a kaleidoscope that zooms in it is the most that any
realm on the frame has, and a pixel of a realm with fewer is held to
itself for the rest.

=item compared

How many comparisons were made: the mirrors times the pixels.

=item differ

How many of them found two colours.

=item first

C<undef> where none did. Otherwise a hash of the first that did: C<wall>,
the number of the mirror, C<across> and C<down>, the pixel, and C<pixel>
and C<image>, the two colours, each a list of four bytes.

=back

=head2 decodes

    my $read = $k->decodes('tulip.mp4');

The second check. It reads a video back and holds every frame of it to the
frame drawn again.

H.264 does not give back the pixels it was given, so each frame is held in
two ways. It must be exactly, byte for byte, what the encoder said a decoder
would give for that frame. And it must be near the frame as it was drawn:
the mean of the squares of the differences is held to a bound that falls as
the quality rises, 30 at quality 70.

It gives a hash.

=over 4

=item ok

True where the file says what was asked and every frame passes both ways.

=item said

True where the file says the kaleidoscope's own size, rate and count of
frames. Where it does not, no frame is compared.

=item frames, exact

How many frames were compared, and how many of them were exact.

=item largest, bound

The largest mean squared difference of any frame, times 100, and the bound
it is held to, times 100.

=item first

The number of the first frame that failed either way, or C<undef>.

=back

C<each> is taken as L</write> takes it, and where it gives back false the
check stops and gives C<undef>.

The quality a file is checked at is the kaleidoscope's own, so a file is
checked by a kaleidoscope made as the one that wrote it was.

=head1 COLOURS

A colour is three or six hex digits, in letters of either size, with or
without a C<#> before them. C<#f04>, C<f04>, C<#FF0044> and C<ff0044> are
one colour. A colour of three digits has each digit doubled.

From 2 to 16 colours are given. Every one of them is used: the ground runs
through all of them, and they are dealt out to the shapes like cards, two
to a shape, with none dealt twice before all have been dealt once.

Two more are drawn with beside them, whatever was given. Ink is a near
black, C<#16161e>, that outlines a shape and shades it. Light is white,
which a shape glows to and which pales the ground. Every pixel of every
frame is a mix of the colours given, ink and light, in parts that sum to
one, and nothing else.

The order the colours are given in is part of the picture. The same colours
in another order are dealt to other shapes.

In a shell a C<#> begins a comment, so the program takes colours without
it.

=head1 THE SEED

A seed is bytes, any number of them. C<'tulip'>, C<7> and C<''> are seeds.
A number is the digits it prints as, so C<7> and C<'7'> are one seed. A
string with a character above 255 in it is encoded first:

    use Encode qw(encode);
    my $k = kaleidoscope(colours => \@colours, seed => encode('UTF-8', $text));

Seeds that differ by one letter are no more alike than any other two.

What a seed chooses does not depend on the size, the shape of the frame,
the rate, the length or the quality. The same seed at 240 a side is the
same kaleidoscope as at 1080, drawn smaller, and a loop of 20 seconds is the loop of 10 played at
half the speed. What it chooses does depend on how many colours are given,
since each shape is dealt its colours from them.

What a seed means is fixed by a number, the C<look>, which L</about> gives.
It is 1. A release that would draw another picture for the same seed has
another look, so that the pictures of this one can still be asked for.

=head1 A CHAIN OF SEEDS

    my $k = kaleidoscope(
        colours => [ '#ff0044', '#ffd400', '#0b3d91' ],
        seeds   => [ [ 'tulip', 8 ], [ 'amber', 5 ], 'glass' ],
        seconds => 10,
        blend   => 2,
    );

With C<seeds> a kaleidoscope plays one seed after another in the same
colours. Each seed is the kaleidoscope it is alone: its own mirrors, its
own shapes and its own loop of the length it plays for. Here C<tulip>
plays for 8 seconds, C<amber> for 5 and C<glass> for the 10 that
C<seconds> gives, 23 seconds in all.

Over the last seconds of each seed the next comes in over it, slowly at
first, quickest half way and slowly again at the end. The seed that comes
in is then at the end of its own loop, so when the blend is over it goes
on from its first frame with no join. The last seed blends into the first
in the same way, and the whole chain loops.

A chain is one kaleidoscope: L</frame>, L</write>, L</play> and the two
checks work on it as on any other, and the same colours, seeds and
settings give the same bytes. It holds what each seed worked out when it
was made, which is eight bytes for every pixel of a frame for each seed.

=head1 A SOLID KALEIDOSCOPE

    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', solid => 1);
    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', solid => 1, mirrors => 'rosette 7 floor');

With C<solid> the kaleidoscope is a room of mirrors with from 5 to 10 solid
shapes in it. Each is a ball, or one of the thirteen flat shapes given a
thickness, or one of them turned about a line as on a lathe. Each has one
of the colours given, moves a little on a closed path, turns and rolls.
The colours are dealt as they are to flat shapes.

A solid has three tones: its colour, its colour with light where it faces
the light, and its colour with ink where it faces away. It has an outline
of ink. What is seen in a mirror is a little darker than what is seen
before it, and what is seen in nothing at all is ink. A pixel is still a
mix of the colours given, ink and light, in parts that sum to one.

A seed chooses one of twelve rooms, each as likely as the others, and
C<mirrors> names one.

=over 4

=item box

Six mirrors that close a box. Its three sizes are the seed's.

=item prism 45-45-90, prism 60-60-60 and prism 30-60-90

A triangle of three mirrors with those angles, on a mirror floor and under
a mirror ceiling.

=item tetrahedron 1, tetrahedron 2 and tetrahedron 3

Four mirrors that close a room of four corners. These are the three such
rooms cut from a cube whose images in their own mirrors fill space.

=item jewel tetrahedron, jewel octahedron and jewel icosahedron

Three mirrors that meet at one point, at the angles between the mirrors of
that solid. They close nothing. The shapes between them are seen 24, 48 or
120 times round the point, as one jewel.

=item rosette and rosette floor

Two upright mirrors that meet in a line, 180 / n degrees apart, with a
mirror floor or without. The shapes between them are seen 2n times round
the line, and 4n on a floor. The seed chooses an n from 3 to 10.
C<rosette 7> and C<rosette 7 floor> name any n from 2 to 12.

=back

In the eight rooms that close, the eye is inside. It goes round a closed
way near the middle of the room and looks round as it goes, and every way
it looks it sees the room again in its mirrors. C<depth> is through how
many mirrors it sees. Round a jewel or a rosette the eye is outside, goes
once round it in the loop, rising and falling, and looks at its middle. A
ray there meets each mirror once at most and then leaves, so a jewel and a
rosette are seen whole whatever C<depth> is.

The eye never passes through a mirror or into a solid.

A solid kaleidoscope is 720 pixels a side where no size is given. The
video with no settings, 300 frames of that size, is written in about 25
seconds on the ten cores of the machine this was written on, and in about
three minutes on one. A flat seed and a solid seed may be in one chain, and blend
into each other as any two seeds do.

=head1 DOWN A TUBE

    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', tube => 1);
    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', tube => 1, mirrors => '60-60-60', length => 450);

With C<tube> the mirrors of the flat kaleidoscope are the walls of a tube,
the flat picture is on its far end, and the eye is at its near end, as
with a kaleidoscope that is held in the hand. The seed chooses the same
mirrors, the same shapes and the same motion as it does flat, so a tube
of a seed shows that seed's own picture.

The eye is close to the picture and never still. It goes once round a
circle about the middle of the cell, looks round a circle on the end of
the tube the other way about, and once in the loop goes down the tube
toward the picture and comes back. So the picture is seen close, grows
and shrinks, and slides across the frame, and its reflections slide over
one another as the eye moves.

What is seen directly is as it is. Each wall a reflection has passed
takes the same part of its light, until half is left after C<depth>
walls, and no more is taken after that. So a reflection is told from
what it reflects, and nothing down a tube is dark: every pixel of every
frame is the picture, and there is no border.

The seed chooses how long the tube is, how much of its end is seen and
how the eye moves, from a stream of its own that moves nothing of the
picture.

A tube of a rosette is a tube of two mirrors, whose picture darkens over
every plane those mirrors lie in, whatever C<depth> is.

A frame down a tube is quick to draw, about as quick as a flat one, and
no table of where each pixel goes is kept for it. It is played in a
terminal as it is. A seed seen down a tube may be in a chain with flat
seeds and solid ones.

=head1 ZOOMING IN

    my $k = kaleidoscope(colours => \@colours, seed => 'tulip', zoom => 1);
    my $k = kaleidoscope(colours => \@colours, seeds => [ 'tulip', 'amber', 'glass' ], zoom => 1, ratio => 2);

With C<zoom> the frame goes into the picture at a steady rate and never
comes to the end of it. A realm is one seed's flat kaleidoscope. The first
fills the frame. At its middle, inside a line of ink, is the second, a
quarter the size, and at the middle of that the third. As the frame goes
in, every ring grows. When a realm's time is up the realm that was inside
it is where it was, and has the next inside it. After the last realm
comes the first again, so when every realm has had its time the picture
is where it began, and the video loops with no join.

With C<seeds> each seed is a realm, in the order given, and each takes the
seconds it would play for in a chain to grow to the size of the realm
outside it. With one C<seed> the realms are made from it: the first is
the seed's own, and the one numbered n is the realm of the seed's bytes, a
zero byte and n. So one seed is always the same journey. C<realms> says
how many there are, and C<ratio> how many times the one inside it each
is: with 2 there are many thin rings on the frame at once, and with 8 a
realm fills most of the frame before the next is large.

Each realm has the mirrors its seed chooses, or those C<mirrors> names for
all of them. A rosette's two mirrors meet at the middle of the frame. A
tiling of rectangles or triangles has a corner of its cell there, where
its mirrors meet, so the middle of every ring is a star of that realm's
own. C<shapes> and C<motion> are of every realm. Each realm's shapes go
through their motions once in the whole video.

The line between two rings is ink, as wide everywhere, with an edge a
pixel soft. Nothing is blurred and nothing is blended: a pixel is in one
realm.

A frame is quick to draw, about as quick as a flat one. No table of where
each pixel goes is kept for it.

For the first check, see L</mirrors_hold>: in a zoom it holds each pixel
to its image in every mirror of the realm it is in. Every mirror of a
rosette passes through the middle of the frame, so a pixel's image is in
the same ring and the check is of the picture as it is seen. Most mirrors
of a tiling do not, and a ring cuts across its cells. There the check
holds a pixel to its image in its realm's own picture, as if that realm
had no ring round it.

=head1 THE MIRRORS

A seed chooses one of five arrangements of mirrors.

=over 4

=item rosette

Two mirrors that meet at the middle of the frame, 180 / n degrees apart,
for an n from 4 to 12. The picture between them is seen 2n times round the
middle. Half of all seeds choose a rosette. By name an n may be 2 or 3 as
well.

=item rectangle

Four mirrors that close a rectangle, as two pairs of mirrors that face each
other do. The picture repeats across the frame and up it, turned over each
time.

=item 45-45-90, 60-60-60 and 30-60-90

Three mirrors that close a triangle with those angles. These are the three
triangles whose images in their own mirrors fit together with no gap and no
overlap. The picture fills the frame in squares, in triangles and in
hexagons.

=back

A rosette is turned by a whole number of steps, where a step is 180 / N
degrees and N is the least number that 4 and n both divide. The other four
are turned by 90 or by 30 degrees at a time, have one of their corners at
the middle of the frame, and have a cell that is from a half to a sixth of
the frame's shorter side long.

The mirrors do not move. Only what lies beneath them does.

=head1 THE VIDEO

The video is H.264 in an MP4 file, as L<Video::Frames> writes it. Every
frame is a whole picture, so a player can begin at any frame. The index of
the file is at its front, so it begins to play before a download of it has
finished.

The bytes of a file rest on two numbers. One is the C<look>, which fixes
what a seed draws. The other is the C<coding> of L<Video::Frames>, which
fixes how a frame becomes bytes. The same colours, seed and settings under
the same two numbers are the same file.

The loop closes exactly. Every shape crosses, climbs, turns and swells a
whole number of times in the loop, and the plane they lie on slides and
rocks once, so the frame that would come after the last is the first. A
player set to repeat shows no join.

A video of 1080 a side and 300 frames at quality 70 is tens of megabytes,
more where the picture is busier. The seed C<tulip> with the three colours
of the synopsis and no settings is 62 megabytes, and takes about 25 seconds
to write on the machine this was written on.

=head1 WHAT A VIDEO SAYS OF ITSELF

A video says nothing of itself unless L</write> is asked. It can be asked
three things, in any mix. What a file says is read with C<meta> of
L<Video::Frames>.

=over 4

=item meta

A hash of metadata, as C<writer> of L<Video::Frames> takes it: a title and
other tags, a cover picture, when the video was made, the language and the
name of its track, keys of any name, a packet of XMP, chapters. Every name
that module has is taken here, and a mistake in the hash is answered in
that module's words, after C<write:>.

    $k->write('tulip.mp4', meta => { title => 'Tulip', cover => $png });

=item recipe

True for the video to say how it was made. Each argument L</kaleidoscope>
was given is written as a key named C<kaleidoscope.> and the argument's
name, with its value as text: C<kaleidoscope.size> is C<1080>. The colours
are one key, C<kaleidoscope.colours>, each as six hex digits with a space
between. A rate of two numbers has a stroke between them. C<threads> is not
written, since it changes no byte. C<kaleidoscope.version> is the version of
this module that wrote the file.

One seed is C<kaleidoscope.seed>. A chain is C<kaleidoscope.seeds>, which is
how many there are, then C<kaleidoscope.seed.1> and so on, and what a seed
was given for itself is C<kaleidoscope.seed.2.seconds> and the like. A seed
that is UTF-8 is written as text. Any other is written as its bytes, which
C<meta> gives back as a hash of C<type> 0 and C<value>.

The same version of this module, given what the keys say, makes the same
kaleidoscope. A seed is put into a file only where this is asked for.

A key of C<meta> may not have a name that begins C<kaleidoscope.> where the
recipe is asked for.

=item chapters

True for a chapter at the frame each seed of a chain begins at, or each
realm of a kaleidoscope that zooms in. A chapter's title is its seed, where
that is text of 1 to 255 bytes, and C<Seed 2> and the like where it is not.
The realms made from one seed are C<Realm 1> and so on. A kaleidoscope of
one seed has one chapter.

A list in place of a true value gives the titles, one for each chapter:

    $k->write('chain.mp4', chapters => [ 'Opening', 'Return' ]);

Chapters are asked for here or given in C<meta>, and not both.

=back

=head1 THE TWO CHECKS

L</mirrors_hold> and L</decodes> are the two checks. They are part of the
module so that anyone with a kaleidoscope can run them, and the program
runs both with C<--check>.

The first asks whether the picture is a kaleidoscope at all. It compares
colours and allows nothing for rounding, and it can do so because the place
a mirror sends a pixel to is worked out exactly. See L</HOW IT WORKS>.

The second asks whether the file holds the frames. The encoder and the
decoder of L<Video::Frames> share no code, so a frame that is exact is one
program agreeing with another about every byte.

=head1 ERRORS

Every mistake croaks, in words that say what was expected.

=over 4

=item C<kaleidoscope needs colours>, C<kaleidoscope needs seed>

One of the two that must be given was not, or was C<undef>.

=item C<kaleidoscope: colours are a list>

C<colours> is a reference to an array.

=item C<kaleidoscope: give from 2 to 16 colours>

=item C<kaleidoscope: "TEXT" is not a colour. Write one as #rgb or #rrggbb>

=item C<kaleidoscope: a colour is bytes, and undef was given>

The same is said of a reference, and of a string with a character above 255
in it.

=item C<kaleidoscope: a seed is bytes, and a reference was given>

=item C<kaleidoscope: give seed or seeds, and not both>

=item C<kaleidoscope: seeds are a list of 1 to 64 seeds>

=item C<kaleidoscope: a seed with its seconds is a list of the two>

Said of an entry of C<seeds> that is a list of one thing, or of more than
two.

=item C<kaleidoscope: a seed has seed, seconds, solid, tube, mirrors, length, shapes, solids, motion, eye and lens, and not NAME>

Said of an entry of C<seeds> that is a hash with another name in it.

=item C<kaleidoscope: mirrors is one of rosette, rosette N from 2 to 12, rectangle, 45-45-90, 60-60-60, 30-60-90>

=item C<kaleidoscope: the mirrors of a solid kaleidoscope are one of box, prism 45-45-90, ...>

With every name of a room. Each of the two is said of the mirrors of the
other kind as well.

=item C<kaleidoscope: depth is a whole number from 1 to 32>

=item C<kaleidoscope: ratio is 2, 4 or 8>

=item C<kaleidoscope: ratio is of a kaleidoscope that zooms in, and this is not one>

C<realms> says the same.

=item C<kaleidoscope: realms is how many are made from one seed, and seeds are each a realm already>

=item C<kaleidoscope: a kaleidoscope that zooms in has no blend: each realm is inside the one before it>

=item C<kaleidoscope: every seed of a kaleidoscope that zooms in is a realm, and none is solid or seen down a tube>

=item C<kaleidoscope: a seed is solid or is seen down a tube, and not both>

=item C<kaleidoscope: length is a whole number from 100 to 800>

=item C<kaleidoscope: shapes is a whole number from 6 to 40>

And of C<solids> from 1 to 16, of C<motion> from 0 to 3 and of C<lens>
from 30 to 400.

=item C<kaleidoscope: eye is still or round>

=item C<kaleidoscope: length is of a seed seen down a tube, and no seed here is one>

Said of C<shapes>, C<solids>, C<eye> and C<lens> as well, each with the
kinds of seed it is of.

=item C<kaleidoscope: eye is of a solid seed or one seen down a tube, and the seed that says it is not one>

Said of any of them that a seed of a chain says for itself.

=item C<kaleidoscope: threads is a whole number from 1 to 64>

=item C<kaleidoscope: blend is a whole number from 0 to 3600>

=item C<kaleidoscope: blend is no longer than the shortest seed plays, which is N seconds>

=item C<kaleidoscope: a seed is bytes, and this has a character above 255 in it. Encode it first>

=item C<kaleidoscope: size is an even whole number from 16 to 4096>

Said by C<frame> and C<mirrors_hold> of their own C<size> as well, and in
the same words of C<width> and of C<height>.

=item C<frame: at a size of N the longer side of this kaleidoscope, which is W by H, would be over 4096>

Said by C<mirrors_hold> as well. A frame at another size keeps the
kaleidoscope's shape, and no side of a frame is over 4096.

=item C<kaleidoscope: rate is a whole number from 1 to 2147483647, or a list of two of them>

=item C<kaleidoscope: seconds is a whole number from 1 to 3600>

=item C<kaleidoscope: quality is a whole number from 1 to 100>

=item C<kaleidoscope: a video of that rate and that many seconds has no frames, or more than a file can say>

=item C<kaleidoscope: no argument is called NAME>

Said by every function and method that takes named arguments, of a name it
does not have.

=item C<kaleidoscope takes name and value pairs>

=item C<kaleidoscope: these mirrors cannot be drawn at this size. Give another size>

The place of a pixel could not be told from a place on a mirror. It is
refused and never guessed at. Every arrangement a seed can choose is drawn
at 64 and at 180 a side when this module is tested, and none of them meets
it. C<frame> and C<mirrors_hold> say the same of a size they are asked
for.

=item C<kaleidoscope: no memory>

Said by any method that needs memory and cannot have it.

=item C<frame: there are 300 frames, numbered from 0>

With the kaleidoscope's own count. C<mirrors_hold> says the same.

=item C<write: PATH could not be written: REASON>

With the system's reason.

=item C<write: a path is at least one byte, and none of them a zero byte>

=item C<write: a path is bytes, and undef was given>

The same is said of a reference, and of a string with a character above 255
in it. C<decodes> says all three of its own path.

=item C<write: each is code>

=item C<write: meta is a hash>

=item C<write: title is text, and a reference was given>

And every other refusal C<writer> of L<Video::Frames> has for its C<meta>,
each in its words after C<write:>.

=item C<write: chapters are a true value or a list of titles>

=item C<write: 3 titles were given for 2 chapters>

=item C<write: chapters are given in meta or made here, and both were asked for>

=item C<write: a key named kaleidoscope.seed is the recipe's>

=item C<write: Video::Frames gave no list of what the video says>

C<decodes> says the same.

=item C<still: PATH does not end as a picture's file does: .png, .jpg, .jpeg, .gif, .bmp or .webp>

C<tile> says the same, and both say what C<write> says of a path that
could not be written, and what C<frame> says of a frame and of a size.

=item C<tile: only a kaleidoscope of one flat seed, whose mirrors are a rectangle or a 45-45-90 triangle, has a tile>

=item C<still: a picture is written by Image::Pixels, which could not be had: REASON>

=item C<still: Image::Pixels refused: REASON>

=item C<decodes: PATH could not be read: REASON>

=item C<decodes: PATH is not a video of a kind read here>

=item C<write: Video::Frames refused: REASON>

L<Video::Frames> gave an answer that none of the above covers, in its own
words.

=item C<play: loops is a whole number from 1 to 1000000>

=item C<play: the frames could not be shown>

=item C<about is called on what kaleidoscope gives>

Said by each method, under its own name, of anything that is not a
kaleidoscope.

=item C<an argument was changed while the others were being read>

An argument that runs code when it is read changed another.

=item C<Video::Kaleidoscope needs Video::Frames, and could not have it: REASON>

Said when the module is loaded.

=back

=head1 HOW IT WORKS

=head2 Exact places

A mirror at 36 or at 60 degrees sends the middle of a pixel to a place that
is the middle of no pixel. Worked out in rounded numbers, that place and
the pixel land a hair apart between the mirrors, and at the edge of a shape
the two colours differ.

So places are not rounded. A place is held as whole numbers that multiply
the powers of one number, z, the root of unity at 360 / N degrees. The
middle of every pixel is such a place, and so is its image in any mirror,
since a mirror through such a place at a whole number of steps moves and
negates the whole numbers and does nothing else. Two places are the same
exactly when their whole numbers are the same.

N is 4, 8, 12, 20, 28, 36 or 44, by the arrangement, and a place has from
2 to 20 whole numbers.

=head2 The fold

Each pixel is sent to its place in the cell between the mirrors: while the
place is outside a mirror, it is replaced by its image in the first mirror
it is outside. Where it ends is its fold. A pixel and its image in any
mirror have the same fold, whole number for whole number, and so they have
the same colour.

Which side of a mirror a place is on is the sign of a sum of its whole
numbers times sines held to 60 bits. The sum's rounding has a bound. A
place nearer a mirror than the bound is on the mirror if it is its own
image, which is a comparison of whole numbers, and is refused otherwise.
Measured at 1080 a side, the nearest a pixel comes to a mirror it is not
on is about a thousand million times the bound.

The fold of every pixel is worked out once, when the kaleidoscope is made,
and kept as two numbers: how far along the cell and how far across it.

=head2 The picture

Beneath the mirrors there is a plane with a ground and from 14 to 24 shapes
on it.

The ground is every colour given, set in a ring, with two waves crossing
the cell. Where a point stands on the ring is where the waves push it, so
the ground is bands of the colours given that bend and flow, each flat,
with a short blend into the next. An eighth of it is light. The shapes
cover most of it.

A shape is one of thirteen kinds: a disc, a ring, a bar, a polygon of 3 to
8 sides, a petal, a crescent, a cross, a star of 3 to 8 points, a flower
of 3 to 8 lobes, a rhombus, a drop, which is a disc drawn out to a point,
an arc, which is a part of a ring with round ends, or a pie, which is a
part of a disc cut from its middle. One in four of the kinds that can be
is drawn as a band along its own edge. Seven in eight have an outline of
ink.

A shape has two colours, laid out in one of eight ways, each as likely as
the others. A smaller one of its second colour sits inside it, with an
outline between the two. Or its first colour runs from its middle to its
second at its edge. Or it has stripes of the two that follow its edge, one
inside another. Or it glows, from its colour at the middle to light at the
edge. Or it is rounded, from its colour at the middle part of the way to
ink at the edge. Or, for two of the eight, it is shaded from one side to
the other, part of the way to ink, and since the shade does not match
across a mirror, a mirror shows there as a crease. Or it has stripes of
its two colours across it.

The shapes are in four ranks, back to front. The first is the base, five
times the size its kind has, and it is striped or rounded. Three more are
3.2 times the size, and are never plain. These four hide what is behind
them. Three in five of the rest are twice the size. Those in front are
small, and are ornaments: each sits on one of the shapes of twice the size
and goes where it goes, with a spin and a swell of its own. Of the shapes
in front of the four at the back, one in four lets what is behind it
through.

Each shape moves a little on a closed path of its own, turns and swells, a
whole number of times in the loop. The whole plane moves as well: it
slides once round a closed way in the loop and rocks once, by up to a
twelfth of a turn each way, so that shapes come in through one mirror and
leave through another.

A pixel is held as how much it has of each colour given, of ink and of
light, in parts of 65,536. It begins as the ground, and each shape in turn is laid over it by
how much of the pixel the shape covers, with an edge one pixel soft. The
parts always sum to the whole. They become bytes only at the end.

Where one seed blends into the next, a pixel is worked out for each of the
two and the parts are mixed by how far the blend has come. That is the
smooth step 3t squared less 2t cubed of the time gone, so a blend neither
begins nor ends with a jolt. The mixed parts sum to the whole as well.

=head2 In space

A pixel of a solid kaleidoscope is what is seen along one ray from the
eye. The ray is followed through the room. Where it meets a mirror it is
replaced by its image in that mirror and goes on, so the solids never
move and only the ray does. The first solid it meets is what the pixel
shows.

Which mirror a ray meets first is a comparison of fractions of whole
numbers, and is never rounded. The image of a ray is exact as well. In a
box, in the 45-45-90 prism, in the three tetrahedral rooms and in the
jewels of the tetrahedron and the octahedron, every mirror lies across x,
y and z so that its image swaps two of them, changes a sign or adds a
whole number. On the floor of the other two prisms a place is held as
three whole numbers that sum to nought, and there a mirror does the same
to those.

The mirrors of an icosahedron and of a rosette are at angles that no such
numbers hold. There the room keeps every image of its cell, 120 of them
for the icosahedron, each as the turn that brings it back to the cell,
with the plane each of its mirrors lies in. A ray crosses each plane once
at most, and where is worked out once. In each image of the cell it
passes through, the solids see it as that image's turn makes it. Which
image a place is in is decided by the side of each plane it is on, and a
place on a plane is on one side by rule, so a ray and its image in a
mirror are always followed alike. That is why the first check can compare
four bytes with four bytes in these rooms too.

How far a place is from a solid is worked out from the same distances the
flat shapes have. A ray is stepped toward a solid by that distance, which
is never more than the truth, so it never passes through one. The outline
is drawn where a ray passes a solid closer than the outline is wide.

A room keeps no table of where each pixel goes, as a flat kaleidoscope
does, so a solid kaleidoscope takes little memory and its frames take
longer.

A tube is such a room with no floor and no ceiling. A ray is followed
past its walls, as exactly, until it is as far along the tube as the tube
is long, and the pixel is the flat picture at the place in the cell where
it arrives. A ray and its image in a wall arrive at the same place, to
the number, which is the first check for a tube.

=head2 The same bytes

Nothing in a frame is a floating point number. Sines come from a table,
and every product and quotient is rounded in one stated way. The seed is
hashed with FNV-1a and feeds xoshiro256**, with a stream of its own for the
mirrors, the colours, the ground, the shapes, their motion and the slide
of the plane, so that what one of them draws moves none of the others. A
solid seed has streams of its own for its room, its solids, their paths,
the eye, the light and the colours of the solids.

A point of the ground is where the two waves leave it on the ring: each
wave is a sine of how far the point lies along the wave's way, and the two
heights are added.

=head1 SEE ALSO

L<kaleidoscope>, the program.

L<Video::Frames>, which writes the video, reads it back and plays it.

L<Image::Pixels>, which writes a still picture.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to C<bug-video-kaleidoscope at rt.cpan.org>,
or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Video-Kaleidoscope>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
