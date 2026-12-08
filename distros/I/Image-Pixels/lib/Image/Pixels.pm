package Image::Pixels;

use 5.010;
use strict;
use warnings;

use Ex::Op;

our $VERSION = '0.03';

our (@EXPORT_OK, %EXPORT_TAGS);

BEGIN {
    @EXPORT_OK   = qw(decode decode_file info metadata metadata_file exif exif_turned encode encode_file);
    %EXPORT_TAGS = (all => [@EXPORT_OK]);
}

require XSLoader;
XSLoader::load('Image::Pixels', $VERSION);

1;

__END__

=head1 NAME

Image::Pixels - the pixels of a PNG, JPEG, GIF, BMP or WebP file

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Image::Pixels qw(decode decode_file info encode encode_file);

    my $picture = decode_file('photo.jpg')
        or die "photo.jpg is not a picture that is drawn here\n";
    printf "%s, %d by %d\n", @{$picture}{qw(format width height)};

    my ($red, $green, $blue, $solid) = unpack 'C4', $picture->{rgba};

    my $small = decode($bytes, most => 4_000_000);

    my $about = info($bytes);
    print "$about->{format}, $about->{width} by $about->{height}\n" if $about;

    my $png = encode($picture, format => 'png');
    encode_file('copy.png', $picture);
    encode_file('smaller.jpg', $picture, quality => 70);

    use Image::Pixels qw(metadata_file exif);

    my $said = metadata_file('photo.jpg');
    my $tags = exif($said->{exif}) || {};
    print "taken $tags->{date_original}\n" if $tags->{date_original};

=head1 DESCRIPTION

Image::Pixels turns the bytes of a picture's file into its pixels: four bytes
a pixel, a row at a time from the top, whatever kind of file they came from.
It reads a PNG, a JPEG, a GIF, a BMP and a WebP, and it needs no other
library installed to do it.

It is for a program that has to look at a picture, or to draw one, and that
does not want to care which kind of file it was handed. It turns pixels back
into a file as well: a PNG, a BMP or a WebP, each of which keeps every pixel
as it was, a JPEG, which keeps a picture that looks the same in far fewer
bytes, or a GIF, which keeps a picture of 256 colours or fewer and cuts the
colours of any other to 256. It currently makes no picture larger or smaller and turns
none round.

A file may say more than its pixels: when and where a photograph was taken
and how it is to be turned, which colours its numbers stand for, a title, a
comment. That is read as well, and is handed over beside the pixels as the
bytes the file kept it in. It is written again with them, into whichever kind
of file is written, so a picture that is read and then written says in its
new file what it said in its old one. L</WHAT A FILE SAYS BESIDE ITS PIXELS>
has what is read from each kind and what each kind can hold.

Every byte is read as a stranger's. A file that was cut short, or that says
one thing of itself and holds another, is refused and never guessed at, and
nothing is looked at past the end of what was given.

What can be imported is in L</EXPORTS>. An extension written in C can ask for
all of it with no Perl call in between: see L</CALLING FROM C>.

=head1 FUNCTIONS

=head2 decode

    my $picture = decode($bytes);
    my $picture = decode($bytes, most => 4_000_000);

The pixels of a picture, from the bytes of its file. The answer is a hash
with five things in it.

=over 4

=item format

Which kind of file the bytes were: C<png>, C<jpeg>, C<gif>, C<bmp> or
C<webp>.

=item width

=item height

The size of the picture in pixels, as the file stores it.

=item rgba

The pixels, as one string of C<width * height * 4> bytes: four bytes a
pixel, a row at a time from the top. L</WHAT A PIXEL IS> says what the four
are.

=item meta

What the file says beside its pixels, as L</metadata> gives it: a hash, with
nothing in it for a file that says nothing. L</encode> writes it again with
the pixels. Take something out of it, or put something in, and that is what
is written.

=back

C<most> is the most pixels the caller is willing to hold, and a picture of
more is refused before any room is made for it. B<It is the caller's guard
against a small file that claims a vast picture, and when it is left out the
most is 256 MiB of pixels.> That is 67,108,864 of them, and giving undef is
the same as leaving it out. The header of a file can claim any size it
likes, so give a number that suits the program whenever the bytes come from
somebody else. L</HOW MUCH MEMORY> says what a picture takes while it is
read.

B<undef means that the bytes are not a picture that is drawn here, which is
the ordinary answer for a file from a stranger.> It is the answer for bytes
that are no picture at all, for a picture that was cut short or damaged, and
for a picture of one of the sorts that L</WHAT IS DRAWN> lists as left out.
Nothing is said of which, since for a caller they come to the same thing.
L</ERRORS> lists what croaks.

=head2 decode_file

    my $picture = decode_file($path);
    my $picture = decode_file($path, most => 4_000_000);

The same, for a file. It is read whole and then drawn.

C<$path> is the bytes that name the file to the system, so a name with
letters outside ASCII is encoded by the caller first. Only a plain file is
read. A directory, a device and a pipe are refused in words, since the first
has no bytes and the others may have no end.

=head2 info

    my $about = info($bytes);

What a picture's file says of itself, with none of the picture drawn. It is
quick, it makes no room for pixels, and it is the way to learn how large a
picture is before deciding whether to hold it. The answer is a hash with four
things in it.

=over 4

=item format

=item width

=item height

As L</decode> gives them.

=item turned

How the picture is meant to be shown, as a number from 1 to 8, when it is a
JPEG that says so in its Exif block. Otherwise 0. The pixels L</decode> gives
are never turned, and this is how to turn them: 1 is as they are, 3 is upside
down, 6 is a quarter turn clockwise and 8 a quarter turn the other way. 2, 4,
5 and 7 are those four as seen in a mirror.

=back

The answer is undef when no size can be read: the bytes are not one of the
five kinds, or they stop before the size, or the size they give is nothing by
something or is more than 16,777,216 on a side.

Only the beginning is looked at. For every kind but a JPEG the size is in the
first 32 bytes. A JPEG keeps it behind whatever was written before the
picture itself, which can be a great deal, so give C<info> the whole of a
JPEG when the first part of it is answered with undef.

C<info> looks at far less than L</decode> does, and so it will answer for a
file that L</decode> refuses: one that goes wrong further in, and one of a
sort that is not drawn, such as a JPEG of 12 bits. Whenever both answer, they
give the same format, width and height.

Once in a while it is the other way round, and only for a JPEG that is
damaged in one way. Stray bytes between two of its segments are stepped over
by L</decode>, as the common JPEG library steps over them, and they stop
C<info>. So undef from C<info> says that no size was read. It does not say
that L</decode> would draw nothing.

=head2 metadata

    my $said = metadata($bytes);

What a picture's file says beside its pixels, with none of the picture
drawn. The answer is a hash with a name in it for each kind of thing the
file has, and no name for a kind it has not. So a file that says nothing is
answered with a hash that has nothing in it.

=over 4

=item exif

The block a camera writes, as bytes. It begins at its byte order mark,
C<II> or C<MM>, which is the header of a TIFF: the six bytes C<Exif>, nought
and nought that a JPEG puts before one are taken off. L</exif> reads the
commonest things out of it.

=item icc

A colour profile, as bytes. Nothing here reads it or changes a pixel by it.

=item xmp

A packet of XMP, as bytes. It is XML, and is UTF-8.

=item text

Text, as a list of the pieces of it in the order the file has them. Each
piece is a hash of its C<keyword> and its C<text>. A piece from a PNG may
have a C<language> and its keyword C<translated> as well, where the file
gives them. A comment of a JPEG or of a GIF has no keyword of its own, and
is given the keyword C<Comment>, which is the word a PNG has for one.

=back

Everything in the answer is bytes. C<text> is UTF-8 wherever the file says
what its letters are. A PNG keeps its older kind of text as Latin-1, which
is turned into UTF-8 as it is read, so all the text of a PNG is UTF-8. A
JPEG and a GIF do not say what the letters of a comment are, and a comment
of theirs is as it was stored.

None of it is understood here beyond that. It is found, taken out of
whatever the kind of file wraps it in, and handed over. L</encode> wraps the
same bytes again for the kind it writes.

The whole file is walked, so give C<metadata> all of it. A JPEG may keep a
comment after its picture, and a WebP keeps its Exif block there.

B<What is not sound is passed over, and is no mistake.> A chunk of a PNG
whose check is wrong, text packed in a way that cannot be unpacked, a colour
profile of a JPEG with a piece of it missing: each is left out, and
everything sound in the file is still found. A picture is never refused for
what is said beside it. undef is the answer only for bytes that do not begin
as a PNG, a JPEG, a GIF, a BMP or a WebP begins. So C<metadata> answers for
a file that L</decode> refuses, and a file that is cut short says what it
said before the cut.

At most 16 MiB is unpacked out of one file, over all the text and the
profile it keeps packed, and at most 1024 pieces of text are kept. More than
that is passed over as well. It is what stands between a small file that
claims to say a great deal and the memory that would take.

=head2 metadata_file

    my $said = metadata_file($path);

The same, for a file. It is read whole, as L</decode_file> reads one, and
C<$path> is bytes in the same way.

=head2 exif

    my $tags = exif($said->{exif});

What an Exif block says of the things most often asked of one. The answer
is a hash with a name in it for each of these that the block has:

=over 4

=item orientation

How the picture is to be shown, as a number from 1 to 8. It is what
L</info> gives as C<turned>, and means what that means.

=item date

=item date_original

=item date_digitized

When the file was last changed, when the picture was taken, and when it was
made into a file. Each is text as the block has it, which is a year, a month
and a day with colons between, a space, and a time: C<2026:11:02 14:03:55>.

=item make

=item model

=item lens

=item software

The camera, its lens, and the program that wrote the file, as text.

=item artist

=item copyright

=item description

Who made the picture, whose it is, and what it is of, as text.

=item exposure_time

=item f_number

=item focal_length

=item iso

How long the shutter was open in seconds, how wide the lens, how long the
lens in millimetres, and how fast the film. Each is a number.

=item pixel_width

=item pixel_height

The size the block says the picture is. The size it is, is the one
L</decode> and L</info> give.

=item x_resolution

=item y_resolution

=item resolution_unit

How many pixels there are to a unit each way, and the unit: C<inch>,
C<centimetre>, or C<none> where the two numbers say only what shape a pixel
is.

=item latitude

=item longitude

=item altitude

Where the picture was taken. The first two are degrees, with the minutes
and the seconds as parts of a degree. North and east are above nought, and
south and west are below it. The third is metres, and is below nought for a
place under the sea.

=back

A thing the block does not have has no name in the answer, and nothing in
it is ever undef. Text is bytes, up to the first zero byte.

Give C<exif> the block as L</metadata> gives it. undef is the answer for
bytes that are not an Exif block, and for undef, which is what a file with
no block gives: so the two can be written in one line, as above.

Every byte of a block is read as a stranger's too. An entry that is not of
the kind its tag has, or whose value does not lie inside the block, is as if
it were not there. Of two entries with one tag the first decides. Three
directories of the block are read, each once, so the reading ends however
the block is made.

For a JPEG, C<orientation> is the C<turned> of L</info>, read by other
lines of code that are held to the same answer. One difference is known.
L</info> stops looking at the picture, and a block that lies after it is
found by L</metadata> and not by L</info>. For a PNG and a WebP, which
L</info> does not look into, C<exif> is the way to learn how one is turned.

=head2 exif_turned

    $picture->{meta}{exif} = exif_turned($picture->{meta}{exif}, 1);

An Exif block that says the picture is to be shown another way: a copy of
the block handed in, with the number from 1 to 8 that says so written into
it. Nothing else in the block is changed, and the block handed in is not
changed at all.

B<It is for a caller who turns the pixels.> The pixels L</decode> gives are
as the file stores them, and the block beside them says how they are to be
turned. L</encode> writes that block again. So a picture that is turned
upright and then written would say, in its new file, to turn it once more.
Write 1 into the block first, which says that the pixels are as they are to
be shown, and everything else the block says is kept: when the picture was
taken, where, and with what.

undef is the answer for bytes that are not an Exif block, and for undef.

A block that says nothing of how the picture is turned says by that, that
it is not turned. Asked to say 1, it is given back as it is. It cannot be
made to say any other number, since that would take an entry it does not
have, and the call croaks.

=head2 encode

    my $bytes = encode($picture, format => 'png');

The bytes of a file, from a picture. C<$picture> is a hash with C<width>,
C<height> and C<rgba> in it, as L</decode> gives one. What it has under
C<meta> is written with the pixels. Nothing else in it is looked at, its
C<format> among it: the kind of file to write is always said, with
C<format>. All five kinds are written: C<png>, C<bmp>, C<jpeg>, C<gif> and
C<webp>.

A PNG keeps every pixel exactly as it was handed in, and the colour of a
pixel that is wholly clear with it, so a picture read back from one is the
picture that was written. It is written in whichever form of a PNG takes the
fewest bits for each pixel: grey, a palette of up to 256 colours, or colour,
each with or without how solid a pixel is.

A BMP keeps every pixel exactly as well, and packs nothing, so its file is
the larger of the two: three bytes a pixel when every pixel is solid, and
four when one is not. In the second of those the file says where in a pixel
its red, its green, its blue and how solid it is are kept. A reader has to
know of that to show a picture that is partly clear, and one that does not
shows it as wholly solid. So a picture that is partly clear is safer in a
PNG.

A JPEG does not keep every pixel. It keeps a picture that looks the same, in
far fewer bytes, and it is the kind for a photograph. It has three settings,
which no other kind has:

=over 4

=item quality

A whole number from 1 to 100, and 85 when none is given. At 100 a picture
comes back within a few parts in 255 of what it was. At 1 it is hardly the
picture.

=item colour

C<half> or C<full>, and C<half> when it is not given. Colour is then kept at
half size both ways, as most JPEGs keep it, which the eye seldom sees in a
photograph and which takes far fewer bytes. C<full> keeps it whole. Ask for
C<full> where the colour changes from one pixel to the next, as it does in a
drawing or in small coloured letters: at half size such colour is lost,
whatever the quality.

=item over

A list of three whole numbers from 0 to 255: red, green and blue. A JPEG has
no pixel that is partly clear, so a pixel that is not solid is laid on this
colour first, and on white when none is given. It is looked at only where a
pixel is not solid.

=back

A picture that is grey in every pixel, once it is laid on its colour, is
written with no colour at all, which is smaller again. A JPEG written here
is byte for byte the one the common JPEG library writes for the same pixels
at the same quality, with its whole-number transform.

A GIF holds 256 colours, and a pixel in one is either there or it is not. So
a pixel that is less than half solid is written clear and loses its colour,
and every other pixel is written solid. A picture of 256 colours or fewer,
clear counted as one of them, is otherwise kept exactly. A picture of more
has them cut to 256 by median cut, in which a colour counts for as much as
the pixels that have it, and each pixel is then given the nearest of the 256.
Nothing is dithered, so flat colour stays flat and a smooth slope of colour
comes back in bands. A GIF takes no setting, and the one written here holds
one picture, which does not move.

A WebP has two forms, and the one written here is the one that keeps every
pixel exactly as it was handed in, the colour of a pixel that is wholly
clear with it, as a PNG does. A picture read back from one is the picture
that was written. Its file is usually shorter than a PNG of the same
picture, though not for every picture. A picture of more than 16 colours is
packed in two ways or in three, and the shortest file is the one given, so
a WebP takes longer to write than a PNG. It takes no setting. The other
form of a WebP, which keeps a picture that only looks the same, as a JPEG
does, is read here and is not written.

B<What a picture says beside its pixels is written with them.> That is the
hash under C<meta>, as L</metadata> gives one and as L</decode> puts one in a
picture. So a picture that is read and then written carries what it said
into its new file. Not every kind of file can hold every thing, and what the
kind cannot hold is left out and nothing is said: a picture can always be
written as any kind. L</WHAT A FILE SAYS BESIDE ITS PIXELS> has what each
kind holds.

Every kind takes one setting for this:

=over 4

=item meta

A hash to be written in the place of the one the picture has, which is then
not looked at. It is not added to what the picture has. Give an empty hash
to write the pixels alone.

What is given this way was asked for by name, and is held to what the kind
can hold: something in it that the kind has nowhere for is a mistake, and
is said in words. So C<< encode($picture, format => 'bmp') >> writes any
picture, and C<< encode($picture, format => 'bmp', meta => $said) >> croaks
where C<$said> says anything at all.

=back

Whichever way it comes, a hash that is not of the shape L</metadata> gives
is a mistake. A piece of text needs its C<text>, and is filed under
C<Comment> where it has no C<keyword>. Everything in it is bytes, so text
with characters in it is encoded first, as UTF-8.

Nothing else goes into the file: no date and no name of a program. So the
same picture, saying the same things, is the same bytes every time and on
every machine, for one version of this module. A picture that says nothing
is its pixels alone. A later version may pack the same picture into other
bytes, which read back as the same pixels.

A side of a PNG is no longer than 2,147,483,647 pixels. The file of a BMP is
shorter than 4 GiB, which is as much as a BMP can say of its own length. A
side of a JPEG is no longer than 65,535. Nor is a side of a GIF, and there
are readers that open no GIF with a side over 32,767. A side of a WebP is no
longer than 16,384, and there are readers that open no WebP with a side over
16,383.

=head2 encode_file

    encode_file($path, $picture);
    encode_file($path, $picture, format => 'png');

The same, written to a file. It answers nothing.

Without C<format> the kind is the one the ending of the path names: C<.png>,
C<.jpg>, C<.jpeg>, C<.gif>, C<.bmp> or C<.webp>, in letters of either size.
A path with some other ending, or none, needs C<format>, and where both are
there it is C<format> that counts.

The picture is packed whole before anything is made on the disk. It is then
written to a new file beside C<$path>, and that file is renamed to C<$path>
once all of it is there. So there is never half a picture under the name. A
file that was already there is replaced all at once, and when anything stops
the writing the new file is removed and what was at C<$path> is as it was.
Where C<$path> is a link to a file somewhere else, it is the link that is
replaced and not the file it points at.

C<$path> is bytes, as it is for L</decode_file>.

=head1 EXPORTS

Nothing is exported unless it is asked for.

    use Image::Pixels qw(decode_file encode_file);
    use Image::Pixels qw(:all);

C<:all> is the nine: C<decode>, C<decode_file>, C<info>, C<metadata>,
C<metadata_file>, C<exif>, C<exif_turned>, C<encode> and C<encode_file>.

Each can also be called by its full name, as C<Image::Pixels::decode>, with
nothing imported.

The importing is done by L<Ex::Op>, which takes what L<Exporter> takes: a
tag, a name left out with C<!>, a pattern, a version.

=head1 WHAT A PIXEL IS

A pixel is four bytes: how red it is, how green, how blue, and how solid,
from 255 for wholly there to 0 for not there at all. Rows come from the top
down, and each row from the left. So the pixel that is C<$x> across and
C<$y> down, both counted from 0, is

    my ($red, $green, $blue, $solid)
        = unpack 'C4', substr $picture->{rgba}, 4 * ($y * $picture->{width} + $x), 4;

The colour is the colour the file stores. It has not been multiplied by how
solid the pixel is, and nothing is done with what a file says of gamma or of
a colour profile: no colour is changed to suit a screen. A colour profile is
handed over as bytes, under C<meta>, for a caller that has a use for one.

B<The pixels are the picture as the file stores it, and they are never
turned.> A photograph that was taken with the camera on its side is stored
on its side, with a note of how it is to be shown. L</info> gives that note
as C<turned>, and turning the pixels is the caller's to do.

B<A caller who turns them has one more thing to do before writing them.>
The note is in the Exif block, which is written again with the pixels, and a
picture that was turned and still carries it would be turned again by
whatever shows the new file. L</exif_turned> writes into the block that the
pixels are now as they are to be shown.

A picture handed to L</encode> is the same thing: its C<width>, its
C<height>, and in C<rgba> four bytes for each pixel in that order.

=head1 WHAT IS DRAWN

Five kinds of file are read, and this is what is drawn of each. A picture of
a sort that is left out is answered with undef, and so is a file of any
other kind.

=over 4

=item PNG

Every colour type and depth, with or without a palette, interlaced or not,
and with whatever it says is see-through. A sample of 16 bits is shown by
its upper 8.

=item JPEG

The baseline kind, the extended kind and the progressive kind, at 8 bits a
sample, in grey, in colour and in four inks. A JPEG that is lossless, or
arithmetic coded, or of 12 bits, is left out. What is drawn is what the
common JPEG library draws when it is asked not to smooth: colour that was
stored at half size is doubled by repeating it.

=item GIF

The first picture in the file, laid on the screen the file says it has. A GIF
that moves is drawn as it first appears. The colour the file calls
see-through is clear, and so is whatever the first picture does not cover.

=item BMP

Every header there has been, at 1, 4, 8, 16, 24 and 32 bits a pixel, with a
palette, with bit fields and with either run length coding. A BMP with a JPEG
or a PNG inside it is left out.

=item WebP

Lossy and lossless, with how solid each pixel is where the file says. Of a
WebP that moves, the first frame, placed where it is shown.

=back

=head1 WHAT A FILE SAYS BESIDE ITS PIXELS

Four kinds of thing are read, and written: the block a camera writes, a
colour profile, a packet of XMP, and text. L</metadata> says how each is
handed over. This is where each is found, in the four kinds of file that
have anywhere to keep one.

=over 4

=item PNG

An Exif block from an C<eXIf> chunk, a profile from an C<iCCP> chunk, and
text from C<tEXt>, C<zTXt> and C<iTXt> chunks, wherever in the file they
are. A packet of XMP is the C<iTXt> chunk whose keyword is
C<XML:com.adobe.xmp>. A chunk is held to the check at its end before
anything is taken from it.

=item JPEG

An Exif block and a packet from the C<APP1> segments that say they hold one,
a profile from C<APP2> segments, put together from its pieces by their
numbers, and a comment from each C<COM> segment, the ones after the picture
among them. The first Exif segment is the one, as it is for L</info>. A
packet that is carried on in further segments, as a very long one is, is
read as far as its first.

=item GIF

A comment from each comment extension, a profile from the application
extension named C<ICCRGBG1012>, and a packet from the one named C<XMP
DataXMP>, before the picture or after it. A GIF has nowhere for an Exif
block.

=item WebP

An Exif block, a profile and a packet from the C<EXIF>, C<ICCP> and C<XMP >
chunks of a file of the long form. A WebP has nowhere for text.

=back

A BMP has nowhere for any of it. Of each kind of thing but text, a file has
one: where there are two, the first is the one.

Not everything a file can say is among the four. How many pixels there are
to an inch, where a file says that outside its Exif block, what a file says
of gamma, the date a PNG was last changed, and the captions a news agency
keeps in a JPEG are not read, and are not written.

What each kind of file is written with:

              exif     icc      xmp      text
    png       yes      yes      yes      yes
    jpeg      yes      yes      yes      comments
    gif       no       yes      yes      comments
    webp      yes      yes      yes      no
    bmp       no       no       no       no

C<comments> is the text whose keyword is C<Comment>, as its words alone. A
JPEG and a GIF have a place for a comment and for no other text, so a title
or an author is not written into one, and a comment loses its language.

There are limits beside those. No segment of a JPEG holds more than 65,535
bytes, so an Exif block of over 65,527 bytes, a packet of over 65,504 and a
comment of over 65,533 do not fit one. A profile is cut into pieces and may
be 16,707,345 bytes. A packet in a PNG or a GIF, and text in a PNG, has no
zero byte in it. A keyword in a PNG is 1 to 79 letters of Latin-1 that can
be printed, with no space at either end and no two together.

B<A colour profile is written where it is one of red, green and blue>, and
is otherwise left out, into whichever kind. The pixels here are always red,
green and blue, and a profile of four inks or of greys would say something
of them that is not so. With a profile beside it, a picture that is grey in
every pixel is written as a PNG or a JPEG with colour, where it would
otherwise have none.

Text goes into a PNG in one of its two kinds of chunk. The older kind holds
Latin-1 and has no language. The newer holds UTF-8. Text that is ASCII goes
into the older, and text that is UTF-8, or that has a language, into the
newer. Text that is not UTF-8 at all is taken for Latin-1 and goes into the
older as it is, which is how a comment from a JPEG that was written in
Latin-1 comes out of a PNG as UTF-8. Nothing is packed but a profile, which
a PNG has no other way to hold.

=head1 HOW MUCH MEMORY

A picture that has been read is a string of four bytes for each pixel, which
is 61 MiB for sixteen million pixels.

While it is being read it takes more than its string does. The pixels are
held twice for a moment, which is eight bytes for each pixel, and a PNG or a
JPEG takes about thirteen, with what its rows are unpacked into. So a
picture of sixteen million pixels takes from 120 to 200 MiB while it is
read.

How much that is depends on the size the file claims and not on how long the
file is, and a file of a few hundred bytes can claim thousands of millions
of pixels. C<most> is what stands between such a file and the memory it asks
for. With C<most> left out a picture may have 67,108,864 pixels, and one of
that many takes from 510 to 850 MiB while it is read. L</info> gives the size
a file claims and makes no room at all.

What a file says beside its pixels is held beside them, and C<most> has
nothing to say of it. It is no more than the file itself is long, and 16 MiB
more for what the file keeps packed.

A picture that is written takes memory beside the pixels that were handed
in. For a photograph that is about one byte for each pixel as a JPEG, seven
as a BMP, twelve as a PNG, and from thirty to thirty-five as a GIF or as a
WebP: for sixteen million pixels, from 20 MiB for a JPEG to 510 MiB for a
GIF.

=head1 WHAT IS LEFT IN MEMORY

L</decode_file> overwrites its own copy of the file's bytes before it
returns, and both it and L</decode> overwrite their own copy of the pixels.
No more is promised than that. The string in C<rgba> belongs to the caller,
and its memory goes back as the memory of any string does. Not everything
that was worked out on the way to the pixels is overwritten either.

L</encode> and L</encode_file> overwrite their own copy of the file's bytes
and everything they worked those out in. The bytes that L</encode> answers
with belong to the caller, as the picture that was handed in does.

L</metadata> and L</metadata_file> overwrite their own copy of everything
they found, and so does L</decode> of what it found beside the pixels. What
they answer with belongs to the caller.

=head1 ERRORS

Bytes that are not a picture drawn here are answered with undef and are
nobody's mistake. Everything else that stops a function is said in words,
with C<croak>:

=over 4

=item C<more pixels than were allowed, or no memory for them>

The picture has more pixels than C<most>, or there was no room to draw it,
or none for what it says beside its pixels. They are the words for no
memory wherever there is none.

=item C<cannot read PATH: REASON>

L</decode_file> or L</metadata_file> could not open or read the file, or it
is not a plain file. C<REASON> is the system's own.

=item C<cannot read a path with a zero byte in it>

=item C<Wide character in subroutine entry>

The bytes of a file, or a path, held a character above 255. Both are bytes.

=item C<a reference is not bytes>

A reference was given where bytes or a path were wanted. An object that
turns itself into a string is asked to, once, and that string is used.

=item C<decode: most is a whole number from 0 to 9007199254740992>

C<most> is read as a whole number and nothing else: no fraction, no word, no
reference and nothing under zero.

=item C<decode does not know 'NAME'>

=item C<decode takes name and value pairs>

C<most> is the only name there is.

=item C<encode needs format>

Nothing else tells L</encode> which kind of file to write.

=item C<encode_file: PATH does not end as a picture's file does, and no format was given>

=item C<encode does not know the format 'NAME'>

The kinds are C<png>, C<jpeg>, C<gif>, C<bmp> and C<webp>. C<jpg> is the
ending of a path and is not the name of a kind.

=item C<encode: a KIND has no use for NAME>

C<quality>, C<colour> and C<over> are a JPEG's. A PNG takes none of them,
and nor does a BMP, a GIF or a WebP. Or C<NAME> is C<exif>, C<icc>, C<xmp>
or C<text>, given with C<meta>, and the kind has nowhere to keep one.

=item C<encode: a KIND has no use for text with the keyword 'KEYWORD'>

A JPEG and a GIF keep text that is a comment, and no other.

=item C<encode: 'KEYWORD' is not a keyword a png can hold>

=item C<encode: a KIND has no use for NAME with a zero byte in it>

=item C<encode: NAME of N bytes is too long for a jpeg>

=item C<encode: icc is not a colour profile>

=item C<encode: icc is a colour profile that is not of red, green and blue>

Each is said of something given with C<meta> that the kind of file cannot
hold. The same thing riding along in a picture is left out, and nothing is
said.

=item C<encode: meta is a hash of exif, icc, xmp and text>

=item C<encode: text is a list of hashes, each with its text>

=item C<encode: text is no more than 1024 pieces>

What was given with C<meta>, or what the picture has under it, is not of
the shape L</metadata> gives.

=item C<exif_turned: turned is a whole number from 1 to 8>

=item C<exif_turned: the Exif block has no entry that says how the picture is turned, and none is added>

The block says nothing of it, which is to say 1, and was asked to say
another number.

=item C<encode: quality is a whole number from 1 to 100>

=item C<encode: colour is half or full>

=item C<encode: over is three whole numbers from 0 to 255: red, green and blue>

=item C<encode: a picture is a hash of width, height and rgba>

=item C<encode needs NAME>

One of C<width>, C<height> and C<rgba> is not in the picture, or is undef.

=item C<encode: width is a whole number from 1 to 4294967295>

And so is C<height>.

=item C<encode: rgba is N bytes, which is not four for each of W by H pixels>

=item C<encode: a picture of W by H is too large to be a KIND>

A side is longer than a PNG can have, the file of a BMP would be 4 GiB or
more, a side of a JPEG or of a GIF is over 65,535, or a side of a WebP is
over 16,384.

=item C<cannot write PATH: REASON>

L</encode_file> could not make its new file, write it or rename it.
C<REASON> is the system's own.

=item C<cannot write a path with a zero byte in it>

=back

=head1 CALLING FROM C

An extension written in C can ask for what every function above gives with
no Perl call in between, and links nothing to do it. It is given the pixels where they are, with no
copy made of them, and a picture is written from its own pixels where they
are. It compiles against one header, F<imgpix_abi.h>, which is installed
with this module, and is handed a table of functions when it loads.

Its F<Makefile.PL> finds the header through L<ExtUtils::Configure>:

    use ExtUtils::Configure;

    WriteMakefile(
        NAME         => 'My::Module',
        VERSION_FROM => 'lib/My/Module.pm',
        uses         => { 'Image::Pixels' => '0.01' },
    );

And this is the whole of its F<Module.xs>, with one function, which counts
the pixels of a picture that are wholly clear:

    #include "EXTERN.h"
    #include "perl.h"
    #include "XSUB.h"
    #include "imgpix_abi.h"

    static const imgpix_abi *IMGPIX = NULL;

    MODULE = My::Module  PACKAGE = My::Module

    BOOT:
    {
        SV *at = eval_pv(Perl_form(aTHX_
            "require Image::Pixels; Image::Pixels::_abi_ptr(%lu, %lu)",
            (unsigned long)IMGPIX_ABI_VERSION,
            (unsigned long)sizeof(imgpix_abi)), TRUE);
        IMGPIX = INT2PTR(const imgpix_abi *, SvUV(at));
    }

    SV *
    clear_pixels(data)
        SV *data
      PREINIT:
        STRLEN len;
        const char *bytes;
        imgpix_abi_pixels picture;
        size_t nth, count;
        UV clear = 0;
        int code;
      CODE:
        if (!IMGPIX)
            croak("My::Module did not load");
        bytes = SvPVbyte(data, len);
        code  = (IMGPIX->decode)((const uint8_t *)bytes, len, IMGPIX_ABI_MOST, &picture);
        if (code == IMGPIX_ABI_E_IMAGE)
            XSRETURN_UNDEF;
        if (code != IMGPIX_ABI_OK)
            croak("%s", (IMGPIX->error_message)(code));
        count = (size_t)picture.width * picture.height;
        for (nth = 0; nth < count; nth++)
            clear += picture.rgba[4 * nth + 3] == 0;
        (IMGPIX->free_pixels)(&picture);
        RETVAL = newSVuv(clear);
      OUTPUT:
        RETVAL

The two numbers it asks with are the version of the table that its header has
and the size the table has in that header. Where this module's table is of an
earlier version, or is shorter, the call croaks naming both numbers and the
extension does not load. Any later table is handed over. The table only ever
grows at its end: a member is never taken out of it, moved or given another
meaning, and a release that adds one adds one to the version.

B<Every function that calls through the table tests the pointer first>, as
C<clear_pixels> does. Perl is given all the functions of an extension before
its C<BOOT> block runs. So where the load is refused, the functions are still
there for a program that caught the refusal, and one that went through the
table then would follow a pointer that was never set. An extension with many
such functions can set the pointer, before it asks, to a table of its own
whose every member croaks, and then test nowhere.

The brackets in C<< (IMGPIX->decode)(...) >> keep a member's name from being
read as a macro of the same name, which perl's own headers make of a number
of ordinary names.

Version 1 of the table has ten members:

    decode             the pixels of a picture, from the bytes of its file
    decode_file        the same for a file, read whole
    free_pixels        gives those pixels back
    info               the kind and the size, with nothing drawn
    inflate            a zlib stream unpacked into room of an exact size
    format_name        the word for a kind
    error_message      words for an answer
    encode             the bytes of a file, from pixels
    encode_file        the same, written to a file
    free_bytes         gives those bytes back

Version 2 added seven, for what a file says beside its pixels:

    meta               what the bytes of a file say beside their pixels
    meta_file          the same for a file, read whole
    free_meta          gives that back
    encode_meta        the bytes of a file, from pixels and what is said
    encode_file_meta   the same, written to a file
    exif               what an Exif block says
    exif_turn          writes into one how the picture is turned

An extension that was built against version 1 goes on working, since the ten
it knows are where they were. One that is built against version 2 and can
do without the seven asks for version 1 and for the size the table had with
ten members, and learns whether a member is there from C<IMGPIX_ABI_HAS>,
which the header has.

C<encode_meta> holds what it is handed to what the kind of file can hold,
as L</encode> holds what is given with C<meta>, unless a flag of the header
says that what does not fit is to be left out, as it is for what rides
along in a picture.

None takes anything of perl's and none calls Perl. None keeps a pointer after
it returns. A NULL where bytes or a structure are needed is refused. One that
makes something answers 0, or one of five numbers that the header names: the
caller's mistake, more pixels than were allowed or no memory for them, bytes
that are not a picture drawn here, a file that could not be read, and a file
that could not be written. The header says what each takes and answers.

Pixels asked for that way are this module's own memory. They are given back
through the table, which overwrites them first. So an extension that must
not leave a picture lying in memory asks that way, and not through
L</decode>. The bytes of a file made that way are this module's memory as
well, and are overwritten and given back in the same way. So is what a file
said beside its pixels.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to C<bug-image-pixels at rt.cpan.org>,
or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Image-Pixels>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Image::Pixels

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
