package Video::Frames::Reader;

use 5.010;
use strict;
use warnings;

use Video::Frames ();

our $VERSION = '0.07';

1;

__END__

=head1 NAME

Video::Frames::Reader - a video read back, a frame at a time

=head1 VERSION

Version 0.07

=head1 SYNOPSIS

    use Video::Frames qw(writer reader);

    my $video = writer('two.mp4', width => 16, height => 16, frames => 2);
    $video->frame(pack('C4', 200, 40, 40, 255) x 256);
    $video->frame(pack('C4', 40, 40, 200, 255) x 256);
    $video->end;

    my $back = reader('two.mp4');
    my $info = $back->info;
    print "$info->{width} by $info->{height}, $info->{frames} frames, ",
          "$info->{rate}[0] over $info->{rate}[1] a second\n";
    my $last   = $back->frame($info->{frames} - 1);
    my $planes = $back->planes(0);

=head1 DESCRIPTION

What L<Video::Frames/reader> gives. Any frame can be asked for, in any
order, and each is decoded when it is asked for. A reader holds the index
of the video and room for one frame, whatever the length of the video.

=head1 METHODS

=head2 info

    my $info = $back->info;

Gives a hash of C<width> and C<height> in pixels as the video is shown,
C<rate> as a list of two whose first over its second is frames a second,
C<frames>, the number of them, and C<rotation>, which is how far the file
asks a player to turn the picture, clockwise: 0, 90, 180 or 270. Frames are
given as they are stored.

=head2 frame

    my $rgba = $back->frame($number);

Gives one frame as pixels: four bytes each, red, green, blue and 255, a row
at a time from the top. Frames are numbered from 0.

=head2 planes

    my $planes = $back->planes($number);

Gives one frame as the planes the video holds: a hash of C<width>,
C<height>, C<y>, C<cb> and C<cr>, as L<Video::Frames/planes> gives. For a
video this module wrote they are exactly L<Video::Frames/coded> of the
frame that went in.

=head2 meta

    my $said = $back->meta;

Gives what the video says of itself, as the hash of
L<Video::Frames/METADATA>. It is read from the file the reader opened.

=head2 data

    my $bytes = $back->data($number);
    my $theirs = $back->data($number, $id);

Gives the bytes that were handed to L<Video::Frames::Writer/frame> with a
frame, or C<undef> for a frame that has none. With an id of sixteen bytes it
gives the data written behind that id, which is how the data of another
program is asked for.

=head2 data_all

    for my $unit ($back->data_all($number)) {
        my ($id, $bytes) = @$unit;
    }

Gives every unit of data a frame has, each as a list of its id and its
bytes. A video from another encoder may have some of its own.

=head1 ERRORS

See L<Video::Frames/ERRORS>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
