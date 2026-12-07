package Video::Frames;

use 5.010;
use strict;
use warnings;

use Ex::Op;

our $VERSION = '0.04';

our (@EXPORT_OK, %EXPORT_TAGS);

BEGIN {
    @EXPORT_OK   = qw(writer reader player planes rgba coded);
    %EXPORT_TAGS = (all => [@EXPORT_OK]);
}

require XSLoader;
XSLoader::load('Video::Frames', $VERSION);

1;

__END__

=head1 NAME

Video::Frames - frames of pixels written as an H.264 video in an MP4 file

=head1 VERSION

Version 0.04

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

The same frames and the same settings give the same file, byte for byte, on
every machine and on every day.

To learn what a viewer will see, call L</coded> with a frame. It gives the
frame as a decoder will give it back, with no file written.

=head1 FUNCTIONS

Nothing is exported unless it is asked for. Each of the six can be asked for
by name, and C<:all> asks for the six.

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

No time of making and no name of a tool is written into a file.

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

It declares one table of seventeen functions, which the extension asks for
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

A frame handed over this way is read where it lies and is never copied. The
header says what each of the seventeen takes and gives.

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

=item C<writer: a path is at least one byte, and none of them a zero byte>

=item C<writer: a video of N frames is longer than a file can hold>

=item C<frame: a frame of 1080 by 1080 is 4665600 bytes and 12 were given>

=item C<frame: a frame is bytes, and this has a character above 255 in it>

=item C<frame: all 300 frames have been written>

=item C<frame: the video has been ended>

=item C<end: 12 of 300 frames were written>

=item C<reader: PATH is not a video of a kind read here>

=item C<reader: PATH could not be read: REASON>

=item C<reader: most is a whole number from 0 to 9007199254740992>

=item C<frame: there are 300 frames, numbered from 0>

=item C<frame: frame 7 of PATH is not a frame of a kind read here>

=item C<rgba: planes are a hash of width, height, y, cb and cr>

=item C<player: one player plays at a time>

=back

The same words come from C<planes> and C<coded> with their own names in
front. Where memory runs out the words are C<no memory, or no room left>.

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
