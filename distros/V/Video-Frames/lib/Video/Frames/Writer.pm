package Video::Frames::Writer;

use 5.010;
use strict;
use warnings;

use Video::Frames ();

our $VERSION = '0.06';

1;

__END__

=head1 NAME

Video::Frames::Writer - a video as it is written, a frame at a time

=head1 VERSION

Version 0.06

=head1 SYNOPSIS

    use Video::Frames qw(writer);

    my ($width, $height) = (32, 32);
    my $video = writer('small.mp4', width => $width, height => $height, frames => 3);
    for my $shade (0, 120, 240) {
        my $so_far = $video->frame(pack('C4', $shade, $shade, 255 - $shade, 255) x ($width * $height));
        print "$so_far written\n";
    }
    my $about = $video->end;
    print "$about->{bytes} bytes at level ", $about->{level} / 10, "\n";

=head1 DESCRIPTION

What L<Video::Frames/writer> gives. Hand it each frame in turn and end it
after the last. A frame is coded and written as it is handed over.

Until it is ended the video is beside its path, as C<PATH.writing>. A writer
that is let go before its end removes what it wrote, and what was at the
path stays as it was.

=head1 METHODS

=head2 frame

    my $so_far = $video->frame($rgba);

Codes one frame and writes it. The frame is four bytes for each pixel of the
size the writer was begun with. It is read where it is, and the same scalar
can be handed over again. Gives the number of frames written so far.

    $video->frame($rgba, $bytes);

A second argument is bytes of the caller's own that travel with the frame,
inside the video, where L<Video::Frames::Reader/data> finds them. There may
be as many as the C<frame_data> the writer was begun with. C<undef>, and
bytes of no length, are a frame with no data.

=head2 end

    my $about = $video->end;

Finishes the file and moves it to its path. Gives a hash of C<frames>,
C<bytes>, which is the length of the file, and C<level>, which is ten times
the level the video says it needs, so that 32 is level 3.2.

The video is ended with exactly the number of frames it was begun with.

=head2 abandon

    $video->abandon;

Removes what was written and ends the writer. The path is left as it was.

=head1 ERRORS

See L<Video::Frames/ERRORS>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
