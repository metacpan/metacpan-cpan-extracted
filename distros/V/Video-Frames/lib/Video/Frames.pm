package Video::Frames;

use 5.010;
use strict;
use warnings;

use Ex::Op;

our $VERSION = '0.07';

our (@EXPORT_OK, %EXPORT_TAGS);

BEGIN {
    @EXPORT_OK   = qw(writer reader player planes rgba coded meta amend);
    %EXPORT_TAGS = (all => [@EXPORT_OK]);
}

require XSLoader;
XSLoader::load('Video::Frames', $VERSION);

1;

__END__

=head1 NAME

Video::Frames - frames of pixels written as an H.264 video in an MP4 file

=head1 VERSION

Version 0.07

=head1 SYNOPSIS

    use Video::Frames qw(writer reader player);

    my ($width, $height, $count) = (64, 64, 30);

    my $video = writer('loop.mp4', width => $width, height => $height,
                       frames => $count, rate => 30);
    for my $n (0 .. $count - 1) {
        my $frame = join '', map {
            my ($x, $y) = ($_ % $width, int($_ / $width));
            pack 'C4', 4 * $x, 4 * $y, 8 * $n, 255;
        } 0 .. $width * $height - 1;
        $video->frame($frame);
    }
    my $about = $video->end;
    print "$about->{frames} frames in $about->{bytes} bytes\n";

    my $back = reader('loop.mp4');
    my $info = $back->info;
    printf "%d by %d, %d frames\n", @$info{qw(width height frames)};
    my $first = $back->frame(0);

    if (my $screen = player(rate => 30)) {
        for my $n (0 .. $count - 1) {
            $screen->frame($back->frame($n), $width, $height) or last;
        }
        $screen->end;
    }

    use Video::Frames qw(meta amend);

    my $tagged = writer('tagged.mp4', width => $width, height => $height, frames => 2,
                        meta => { title => 'Loop', made => time,
                                  chapters => [ { frame => 0, title => 'Start' } ] });
    $tagged->frame($first) for 1, 2;
    $tagged->end;

    print meta('tagged.mp4')->{title}, "\n";
    amend('tagged.mp4', title => 'Loop, again', comment => 'two frames');

=head1 DESCRIPTION

Video::Frames takes frames of pixels one at a time and writes them as a
video that browsers, phones and video players open. It reads such a video
back a frame at a time, and it plays frames in a terminal.

A frame is a string of bytes: four for each pixel, red, green, blue and one
more that is not read, a row at a time from the top. A video of 1080 by 1080
has frames of 4,665,600 bytes.

To write a video, call L</writer> with the path, the size, the rate and the
number of frames there will be. Hand each frame to
L<frame|Video::Frames::Writer/frame> and call
L<end|Video::Frames::Writer/end> after the last one. Each frame is coded and
written as it is handed over, so a video of an hour needs no more memory
than a video of a second.

The same frames, the same settings and the same metadata give the same file,
byte for byte, on every machine and on every day.

A video can say things of itself beside its frames: a title and other tags,
a cover picture, when it was made, the language and the name of its track,
which way up it is shown, keys of any name, a packet of XMP, chapters, and
bytes of the caller's own with each frame. L</writer> takes them as one
hash. L</meta> gives that hash back from any MP4. L</amend> changes them in a
file that is already written, with no frame coded again. L</METADATA> has
every name.

To learn what a viewer will see, call L</coded> with a frame. It gives the
frame as a decoder will give it back, with no file written.

=head1 FUNCTIONS

Nothing is exported unless it is asked for. Each of the eight can be asked
for by name, and C<:all> asks for the eight.

=head2 writer

    my $video = writer($path, width => 1080, height => 1080, frames => 300,
                       rate => 30, quality => 70);

Begins a video and gives a L<Video::Frames::Writer>.

=over 4

=item width, height

The size of a frame in pixels. Each is an even whole number from 16 to 4096.

=item frames

How many frames the video will have, from 1 to 4294967295. The video is
ended with exactly this many.

=item rate

Frames a second: a whole number, or a list of two whose first over its
second is the rate, as C<[30000, 1001]>. It is 30 when not given.

=item quality

A whole number from 1 to 100, and 70 when not given. A higher number gives a
picture nearer the frames that went in, in a larger file.

=item coding

Which set of choices the video is coded with. It is 1, and 1 is the only one
there is. What 1 writes for a frame does not change from one release to the
next.

=item meta

A hash of what the video says of itself. L</METADATA> has its names.

=item frame_data

The most bytes of data a frame may be handed with, from 0 to 65536. It is 0
when not given. Room for it is asked for once, when the video is begun.

=item data_id

Sixteen bytes that every frame's data is written behind, so that a reader
can tell it from data another program wrote. This module has an id of its
own, which is used when none is given.

=back

The video is written beside its path, as C<PATH.writing>, and takes the
path's place when it is ended. What was at the path until then stays there.

=head2 reader

    my $back = reader($path, most => 2_073_600);

Opens a video and gives a L<Video::Frames::Reader>. C<most> is the most
pixels of a frame the caller will hold, and is 16,777,216 when not given,
which is 4096 by 4096.

=head2 player

    my $screen = player(rate => 30);

Looks at the terminal, makes it ready and gives a L<Video::Frames::Player>,
or gives undef where standard output is not a terminal. C<rate> is as for
L</writer>. C<out> and C<in> are the descriptors of the terminal, and are
standard output and standard input when not given.

=head2 planes

    my $planes = planes($frame, width => 1080, height => 1080);

Gives a frame as the three planes a video holds: a hash of C<width>,
C<height>, C<y>, C<cb> and C<cr>. C<y> has a byte for each pixel. C<cb> and
C<cr> have a byte for each block of two pixels by two.

=head2 rgba

    my $frame = rgba($planes);

Gives planes back as a frame. The fourth byte of each pixel is 255.

=head2 coded

    my $planes = coded($frame, width => 1080, height => 1080, quality => 70);

Gives the planes a decoder will give for this frame at these settings. It
depends on the frame's own pixels and the settings and on nothing else, so
C<rgba(coded($frame, ...))> is the frame a viewer will see.

=head2 meta

    my $said = meta($path);
    print $said->{title}, "\n" if exists $said->{title};

Gives what an MP4 says of itself, as the hash of L</METADATA>. Any MP4
answers, whatever video and sound it holds, and so does a C<.mov> or an
C<.m4v>. A file that says nothing of itself gives an empty hash.

=head2 amend

    my $about = amend($path, title => 'Holiday', cover => undef);
    amend($path, clear => 1, artist => 'LNATION', to => 'copy.mp4');

Changes what an MP4 says of itself and leaves every frame as it is. Each
name of L</METADATA> that is given is set. A name given as C<undef> is
removed. Every other name is kept. Two more names may be given:

=over 4

=item to

The path of the new file. The file at C<$path> then stays as it was. When
C<to> is not given the new file takes the place of the old.

=item clear

When true, everything the file said is removed before the names given are
set.

=back

Gives a hash of C<bytes>, the length of the new file. L</AMENDING> says how
it is done.

=head1 METADATA

One hash holds everything a video says of itself. L</writer> takes it as
C<meta>, L</meta> and L<Video::Frames::Reader/meta> give it, and L</amend>
takes its names as pairs. A hash that was read can be handed back as it is.

Text is characters. It is written as UTF-8 and comes back as characters.
Text of another writer's file that is not UTF-8 comes back as its bytes. A
cover, a packet of XMP and a frame's data are bytes.

The order in a file is fixed and is never the order a hash gives its names
in, so the same hash writes the same file.

=head2 Tags

These are text:

    title        artist       album_artist  album         comment
    date         genre        composer      tool          copyright
    synopsis     keywords     grouping      lyrics        show
    episode_id   network      sort_title    sort_artist   sort_album
    description

C<date> is text as it is given, such as C<2026> or C<2026-12-13>.

These are whole numbers: C<season> and C<episode> from 0 to 4294967295,
C<tempo> from 0 to 65535, C<media_kind> from 0 to 255, and C<compilation>,
which is 0 or 1.

C<track> and C<disc> are each a list of two whole numbers from 0 to 65535:
the number, and how many there are.

    track => [ 3, 12 ]

C<cover> is the bytes of a JPEG or a PNG picture, or a list of up to 16 of
them. One cover is read back as bytes and more as a list.

=head2 Names of the caller's own

C<own> holds any names, each in a space:

    own => { 'com.apple.iTunes' => { SEED => 'tulip' } }

A space and a name are each 1 to 255 bytes. The value is text.

C<unknown> is a list of tags by their four byte codes, for a code that has
no name above:

    unknown => [ { code => "\xA9xyz", type => 1, value => '+51.5074-000.1278/' } ]

C<type> is the number the file gives the kind of value, where 1 is text and
0 is bytes. A code that is read also has C<in>, which says where in the file
it was: C<ilst>, C<udta> or C<3gpp>.

=head2 The header

=over 4

=item made, changed

When the video was made and when it was changed, as whole seconds from the
epoch. C<time> gives the second it is now.

=item language

The language of the track, as three letters from C<a> to C<z>, such as
C<eng> or C<fra>.

=item track_name

The name of the track, as text of at most 255 bytes.

=item rotation

How far a player is to turn the picture, clockwise: 0, 90, 180 or 270. The
frames are stored as they are given. L<Video::Frames::Reader/info> says the
rotation too.

=back

=head2 Keys

C<keys> holds QuickTime keys, which have names of any length:

    keys => { 'com.apple.quicktime.location.ISO6709' => '+51.5074-000.1278/' }

A value is text, or a hash of C<type> and C<value> for a value of another
kind. A value that is read and whose kind is a number also has C<number>.

=head2 XMP

C<xmp> is the bytes of an XMP packet. It is carried whole, as it is given.

=head2 Chapters

C<chapters> is a list of hashes, each with the C<frame> a chapter begins at
and its C<title>:

    chapters => [ { frame => 0, title => 'Opening' }, { frame => 150, title => 'Return' } ]

The first chapter begins at frame 0, and there are at most 255. A title is
text of at most 255 bytes.

A chapter that is read also has C<at>, a list of two whole numbers whose
first over its second is the second it begins at. It has C<frame> where the
video's frames all last the same time and the chapter begins on one. Either
C<frame> or C<at> places a chapter that is written.

=head2 A frame's data

Bytes of the caller's own can travel with each frame. Say how many a frame
may have with C<frame_data> when the video is begun, hand them to
L<frame|Video::Frames::Writer/frame> with the frame, and read them back with
L<data|Video::Frames::Reader/data>.

=head1 AMENDING

L</amend> writes a new file beside the path it will have, as
C<PATH.writing>, and gives it that path when it is whole. The new file holds
every frame of every track, byte for byte, and each track's index is brought
up to date with where its frames now lie. The mode of the file is kept.

A name that is set and was already there is set where it was. A name that is
new is added after those that were there. A name that is removed is taken
out of the file, and so are the titles of chapters that are replaced.

A file by another writer may say one name in more than one form. L</meta>
gives the form that most readers show. L</amend> sets that form and takes
the name out of the others, so every reader then shows the same.

Chapters can be placed by C<at> in any file that has video, and by C<frame>
where the video's frames all last the same time.

Let a L<reader|Video::Frames::Reader> of a file go before the file is
amended in its own place. Some systems keep a file that is held open where
it is.

A file is amended whole or left as it was. These are left as they were, and
the reason is said in words: a file that is no MP4, a file in fragments, a
file with places in it that this module does not know how to move, and a
file in which a frame would come to lie past 4 GiB where its place is kept
in 32 bits.

=head1 WHAT IS WRITTEN

An MP4 file that holds one track of H.264 video, constrained baseline
profile, with every frame a key frame. A player can begin from any frame.

The index of the file is at its front. A player that has the first few
kilobytes of a download has the whole index and can show each frame as it
arrives.

A side that is not a multiple of 16 is coded at the next multiple and the
file says how much of it to show. 1080 is coded as 1088 and shown as 1080.

Colour is BT.709 in the limited range, and the file says so. A colour sample
is shared by four pixels, so a line of colour one pixel wide is softened.

A file holds a time of making, the name of a tool and every other thing of
L</METADATA> where the caller gives it. A file given none holds none, and is
the same bytes whenever it is written.

Metadata lies before the frames, with the index. Tags are the list that
iTunes made common, in C<moov/udta/meta/ilst>. Keys are QuickTime's list, in
C<moov/meta>. XMP is a box of its own after the index. Chapters are written
twice, as a list in C<udta> and as a track of titles that the video track
names, so that a player that reads either shows them. A frame's data is a
unit of user data before the frame, in the video itself, which a decoder
steps over.

A cover and a packet lie before the first frame, so a player has their
bytes before it has the frame.

A file is under 4 GiB.

This table gives the bytes a frame of 1080 by 1080 took for four kinds of
picture. A blend is a slow change of colour across the frame. Discs are flat
shapes with hard edges on a flat ground. Grain is a slope with a little
noise on every pixel. Edges are a pattern of hard edges a few pixels apart.

    quality     blend     discs      grain       edges
       40       5,440    10,567      4,008     668,937
       70       8,217    17,898    110,515   1,026,694
      100      36,489    26,695    516,113   1,536,701

On the machine these were measured on, frames of 1080 by 1080 were coded at
49 to 65 a second and read back at 100 to 170 a second.

=head1 WHAT IS READ

Files this module wrote, and files from other encoders that hold the same
kind of video: an MP4 whose first video track is H.264 of the baseline
profile in which every frame is coded by itself. Slices, changes of
quantiser, the loop filter on or off and cropping on any side are all read.
The index may be before or after the frames.

A video of another kind is refused in words. A frame that is damaged is
refused in words when it is asked for, and the frames beside it are still
read.

L</meta> reads the metadata of any MP4, whatever its video is. Beside the
forms this module writes it reads text kept in C<udta> itself, the 3GPP
boxes for a title, an artist, a description, a copyright, a genre, an album
and a year, text in UTF-16, XMP kept in C<udta>, and chapters kept as a list
alone or as a track alone.

=head1 THE TERMINAL

L</player> shows frames in the best of six ways that the terminal is known
to take:

=over 4

=item kitty

Pictures by the kitty protocol, in the terminal's own pixels. A picture is
sent at 540 pixels a side at most, and the terminal brings it to the size of
the square it fills.

=item iterm

Inline pictures, as iTerm2 and WezTerm take them, sent and brought to size
in the same way.

=item sixel

Sixel pictures in 216 colours.

=item blocks

Half block characters in 24 bit colour. A character cell is one pixel across
and two down.

=item blocks256

Half block characters in the 256 colours of a colour terminal.

=item characters

Ten characters by brightness, with no colour.

=back

The terminal is known from its environment. Inside tmux or screen the best
is C<blocks>. Set C<VIDEO_FRAMES_TERMINAL> to one of the six names to choose
a way outright, or to C<none> for no player at all.

=head1 FROM C

Another extension can write, read and play video with no Perl call between.
One header is installed, F<vidfrm_abi.h>, and found through
L<ExtUtils::Configure>:

    use ExtUtils::Configure;
    WriteMakefile(..., uses => { 'Video::Frames' => '0.01' });

It declares one table of twenty-five functions, which the extension asks for
once when it loads:

    #include "vidfrm_abi.h"

    static const vidfrm_abi *VIDFRM;

    BOOT:
    {
        SV *at = eval_pv(Perl_form(aTHX_
            "require Video::Frames; Video::Frames::_abi_ptr(%lu, %lu)",
            (unsigned long)VIDFRM_ABI_VERSION,
            (unsigned long)sizeof(vidfrm_abi)), TRUE);
        VIDFRM = INT2PTR(const vidfrm_abi *, SvUV(at));
    }

and calls through:

    vidfrm_abi_how how = { sizeof how, 1080, 1080, 30, 1, 300 };
    vidfrm_abi_writer *video;
    int why;

    if ((VIDFRM->writer_begin)("loop.mp4", &how, &video, &why) == VIDFRM_ABI_OK) {
        for (n = 0; n < 300; n++)
            (VIDFRM->writer_frame)(video, drawn(n), &why);
        (VIDFRM->writer_end)(video, NULL, &why);
    }

A frame handed over this way is read where it lies and is never copied.

Metadata goes the same way. Each thing a video says of itself is one
C<vidfrm_abi_item>, and a video is begun with a list of them:

    vidfrm_abi_item said[] = {
        { VIDFRM_ABI_ITEM_TAG, VIDFRM_ABI_TYPE_TEXT, 0, "title", NULL,
          (const uint8_t *)"Tulip", 5, 0, 0 },
    };

    (VIDFRM->writer_begin_with)("loop.mp4", &how, said, 1, &video, &why);

C<meta_open>, C<meta_item> and C<meta_close> read what any MP4 says, an item
at a time. C<amend> changes it in a file that exists. C<writer_frame_with>
writes a frame with data, and C<reader_frame_data> reads it back.

An extension that is given the hash L</writer> takes, by a person calling
it from Perl, has it made into such a list here:

    Video::Frames::_abi_items('write', \%meta, $frames, $rate_upper, $rate_lower)

The first argument is the name of the extension's own function, which
begins every refusal. What comes back is a list. Its first member is a
string of C<vidfrm_abi_item> structures, one after another, and the members
after it are what they point at. The structures are good for as long as
the list is held and nothing in it is changed. It came with version 0.06
of this module, so an extension that calls it asks for that one.

The header says what each of the twenty-five takes and gives. The eight for
metadata came with version 0.05 of this module, so an extension that calls
them asks for that version:

    WriteMakefile(..., uses => { 'Video::Frames' => '0.05' });

=head1 ERRORS

Each function croaks in words that begin with its name and say what was
expected.

=over 4

=item C<writer: width is an even whole number from 16 to 4096>

And the same for C<height>.

=item C<writer: frames is a whole number from 1 to 4294967295>

=item C<writer: quality is a whole number from 1 to 100>

=item C<writer: rate is a whole number from 1 to 2147483647, or a list of two of them>

=item C<writer: coding is 1>

=item C<writer needs width>

And the same for C<height> and C<frames>.

=item C<writer: no argument is called NAME>

=item C<writer takes name and value pairs>

=item C<writer: PATH could not be written: REASON>

And the same for C<frame> and C<end>.

=item C<writer: a path is at least one byte, and none of them a zero byte>

=item C<writer: a video of N frames is longer than a file can hold>

=item C<writer: a video of 4294967295 frames at that rate is longer than a file can say>

=item C<frame: a frame of 1080 by 1080 is 4665600 bytes and 12 were given>

=item C<frame: a frame is bytes, and this has a character above 255 in it>

=item C<frame: a frame is bytes, and undef was given>

=item C<frame: a frame is bytes, and a reference was given>

C<writer> and C<reader> say each of the three of C<a path>.

=item C<frame: all 300 frames have been written>

=item C<frame: the video has been ended>

And the same for C<end>.

=item C<frame is called on what writer gives>

Said by a method that is called on anything else. A reader's methods say
C<what reader gives>, and a player's C<what player gives>.

=item C<end: 12 of 300 frames were written>

=item C<reader: PATH is not a video of a kind read here>

=item C<reader: PATH could not be read: REASON>

=item C<reader: most is a whole number from 0 to 9007199254740992>

=item C<frame: there are 300 frames, numbered from 0>

=item C<frame: frame 7 of PATH is not a frame of a kind read here>

=item C<rgba: planes are a hash of width, height, y, cb and cr>

=item C<rgba: the width and the height of planes are even>

=item C<rgba: planes of 16 by 16 are 256 bytes of y and 64 each of cb and cr>

=item C<rgba: a frame of 40000 by 40000 is longer than a string can be here>

Said by a perl that counts the bytes of a string in 32 bits.

=item C<planes: no memory>

And the same for C<coded>.

=item C<an argument was changed while the others were being read>

Said where reading one argument, a tied value or an object that turns
itself into a string, changes another.

=item C<writer: meta is a hash>

=item C<writer: no metadata is called NAME>

=item C<writer: title is text of at most 1048576 bytes>

And the same for every tag that is text. For C<track_name> and for a
chapter's title the most is 255.

=item C<writer: title is text, and text holds no zero byte>

=item C<writer: title is text, and a reference was given>

=item C<writer: title is text, and this holds what is no character of Unicode>

=item C<writer: season is a whole number from 0 to 4294967295>

And the same for C<episode>, C<tempo>, C<compilation> and C<media_kind>,
each with its own range.

=item C<writer: track is a list of two whole numbers from 0 to 65535>

And the same for C<disc>.

=item C<writer: cover is a JPEG or a PNG picture, or a list of up to 16>

=item C<writer: own is a hash of spaces, each a hash of names and their text>

=item C<writer: a space of own is 1 to 255 bytes, and none of them a zero byte>

And the same for a name of C<own> and a name of C<keys>.

=item C<writer: keys is a hash of names, each with text or a hash of type and value>

=item C<writer: a type is a whole number from 0 to 16777215>

=item C<writer: unknown is a list of hashes of code, type and value, and a code is four bytes>

=item C<writer: made is a whole number of seconds, no earlier than 1904>

And the same for C<changed>.

=item C<writer: language is three letters from a to z>

=item C<writer: rotation is 0, 90, 180 or 270>

=item C<writer: xmp is at least one byte>

=item C<writer: xmp is bytes, and this has a character above 255 in it>

And the same for C<cover>, for a value of C<keys> or of C<unknown> that is
bytes, and for C<data_id>.

=item C<writer: chapters is a list of hashes of frame and title>

=item C<writer: chapters are at most 255>

=item C<writer: a chapter's frame is a whole number from 0>

=item C<writer: a chapter's time is a list of two whole numbers, the second from 1 to 4294967295>

=item C<writer: a chapter's time is the time of one of the video's frames>

=item C<writer: chapters begin at frame 0 and rise, each below the 300 frames>

=item C<writer: metadata is at most 4096 things>

=item C<writer: the values of the metadata are at most 67108864 bytes together>

=item C<writer: the metadata is N bytes, and a file holds at most 67108864 of it>

=item C<writer: frame_data is a whole number from 0 to 65536>

=item C<writer: data_id is 16 bytes>

=item C<frame: this video takes 64 bytes of data a frame and 80 were given>

=item C<frame: a frame's data is bytes, and a reference was given>

=item C<data: there are 300 frames, numbered from 0>

And the same from C<data_all>.

=item C<data: an id is 16 bytes>

=item C<data_all takes a frame's number and nothing more>

=item C<data: PATH could not be read: REASON>

=item C<meta: PATH is not an MP4>

=item C<meta: PATH could not be read: REASON>

=item C<amend takes name and value pairs>

=item C<amend: PATH is not an MP4>

=item C<amend: PATH is in fragments>

=item C<amend: PATH holds places that are not moved here>

=item C<amend: a frame of PATH would lie past 4 GiB, where its place is held in 32 bits>

=item C<amend: the index of PATH would pass 4 GiB>

=item C<amend: PATH has no video track to take that, or none whose frames all last the same>

Said where a language, a track's name, a rotation or a chapter is set in a
file with no video, and where a chapter is placed by C<frame> in a video
whose frames last different times.

=item C<amend: chapters begin where the video does, and no two begin together>

=item C<amend: chapters begin where the video does, rise, and each begins before it ends>

=item C<amend: PATH could not be read: REASON>

=item C<amend: PATH could not be written: REASON>

=item C<player: one player plays at a time>

=item C<frame: the player has been ended>

And the same for C<kind>, C<size> and C<next>.

=back

The same words come from C<planes> and C<coded> with their own names in
front, and the words of metadata come from C<amend> with C<amend> in front.
Where memory runs out the words are C<no memory, or no room left>.

=head1 HOW IT WORKS

A frame is first brought from red, green and blue to one plane of brightness
and two of colour, in whole numbers, and each colour sample is the mean of
four pixels.

The frame is then coded sixteen pixels by sixteen at a time. Each such block
is predicted from the pixels above it and to its left that have already been
coded, either as a whole in one of four ways or as sixteen smaller blocks in
one of nine ways each. The way that leaves the least to say is chosen by a
fixed rule, with ties to the earlier way. What is left after prediction goes
through a transform of whole numbers and is divided by a step that the
quality sets. The numbers that remain are written in codes whose length fits
how common each is. A block that would take more bits coded than plain is
written plain.

When a frame is done the edges between its blocks are smoothed by the filter
the standard gives. A decoder does the same, so both hold the same picture.

Nothing is a floating point number at any step, which is why two machines
agree to the byte.

The file is laid out as boxes: one that names the kind of file, one that
holds the index, and one that holds the frames. The index has the length of
every frame, and the count given to L</writer> is what lets it be laid out
at the front before the first frame is coded.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to C<bug-video-frames at rt.cpan.org>,
or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Video-Frames>.

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
