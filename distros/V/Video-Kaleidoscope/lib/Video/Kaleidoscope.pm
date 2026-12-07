package Video::Kaleidoscope;

use 5.010;
use strict;
use warnings;

use Ex::Op;
use Video::Frames ();

our $VERSION = '0.01';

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

Version 0.01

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

    $k->play;

    my $held = $k->mirrors_hold(0);
    my $read = $k->decodes('tulip.mp4');
    print "the mirrors hold\n" if $held->{ok};
    print "the decoder gives back every frame\n" if $read->{ok};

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
of a seed and how many seconds it plays. See L</A CHAIN OF SEEDS>.

    seeds => [ 'tulip', [ 'amber', 4 ], 'glass' ],

=item blend

For C<seeds>: how many whole seconds each seed takes to blend into the
next, from 0 to as long as the shortest of them plays. 1 where it is not
given. With 0 each seed is cut to the next.

=item size

How many pixels a side the video is: an even whole number from 16 to 4096.
1080 where it is not given.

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

The number of the look. It is 1. See L</THE SEED>.

=item mirrors

C<rosette>, C<rectangle>, C<45-45-90>, C<60-60-60> or C<30-60-90>. See
L</THE MIRRORS>.

=item angle, copies

For a rosette. C<angle> is a list of two numbers, 180 and n, for two
mirrors that meet at 180 / n degrees. C<copies> is how many times the
picture between them is seen round the middle, which is 2n.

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

=item rate, seconds, quality, frames

The settings as they are used. C<rate> is a list of two numbers. C<frames>
is how many frames the loop has. For a chain of seeds C<seconds> and
C<frames> are of the whole chain.

=item seeds, blend, parts

For a chain of more than one seed. C<seeds> is how many there are and
C<blend> the seconds each takes to blend into the next. C<parts> is a list
of a hash for each seed in turn, with C<mirrors>, C<turn>, C<shapes> and
C<angle> and C<copies> or C<cell> and C<corner> as above, the C<frames> the
seed plays for and the frame it C<begins> at. The same names at the top of
the hash are of the first seed.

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

=head2 write

    my $made = $k->write('tulip.mp4');
    my $made = $k->write('tulip.mp4', each => sub {
        my ($done, $of) = @_;
        print STDERR "\r$done of $of";
        return 1;
    });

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

Where standard output is not a terminal it gives C<undef> and writes not
one byte.

=head2 mirrors_hold

    my $held = $k->mirrors_hold(0);
    my $held = $k->mirrors_hold(0, size => 200);

The first check. For a frame, for each mirror, and for every pixel of the
frame, it works out where the mirror sends that pixel and asks for the
picture there. A mirror that is a mirror gives the colour of the pixel
itself. All four bytes are compared and nothing is allowed for rounding.

It gives a hash.

=over 4

=item ok

True where no pixel differs.

=item walls

How many mirrors there are. A frame in which one seed blends into the next
is checked as two pictures, each in its own mirrors, and this is the
mirrors of both.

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

=head1 THE MIRRORS

A seed chooses one of five arrangements of mirrors.

=over 4

=item rosette

Two mirrors that meet at the middle of the frame, 180 / n degrees apart,
for an n from 4 to 12. The picture between them is seen 2n times round the
middle. Half of all seeds choose a rosette.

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

C<decodes> says the same.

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

=head2 The same bytes

Nothing in a frame is a floating point number. Sines come from a table,
and every product and quotient is rounded in one stated way. The seed is
hashed with FNV-1a and feeds xoshiro256**, with a stream of its own for the
mirrors, the colours, the ground, the shapes, their motion and the slide
of the plane, so that what one of them draws moves none of the others.

A point of the ground is where the two waves leave it on the ring: each
wave is a sine of how far the point lies along the wave's way, and the two
heights are added.

=head1 SEE ALSO

L<kaleidoscope>, the program.

L<Video::Frames>, which writes the video, reads it back and plays it.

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
