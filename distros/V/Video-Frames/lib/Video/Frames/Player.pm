package Video::Frames::Player;

use 5.010;
use strict;
use warnings;

use Video::Frames ();

our $VERSION = '0.04';

1;

__END__

=head1 NAME

Video::Frames::Player - frames shown in a terminal

=head1 VERSION

Version 0.04

=head1 SYNOPSIS

    use Video::Frames qw(player);

    if (my $screen = player(rate => 30)) {
        my ($wide, $high) = $screen->size;
        while ((my $n = $screen->next) < 90) {
            my $frame = join '', map {
                my ($x, $y) = ($_ % $wide, int($_ / $wide));
                pack 'C4', ($x + 3 * $n) % 256, ($y + 2 * $n) % 256, 128, 255;
            } 0 .. $wide * $high - 1;
            $screen->frame($frame, $wide, $high) or last;
        }
        $screen->end;
    }

=head1 DESCRIPTION

What L<Video::Frames/player> gives where standard output is a terminal. It
shows each frame no sooner than its time, so frames handed over as fast as
they are made play at the rate that was asked. Every frame handed over is
shown.

Frames that take longer to make or to show than the rate allows play slowly
when each is handed over in turn. A program that can draw any frame of its
video asks L</next> which frame is due and draws that one. It then plays in
time, and the frames there was no time for are left out.

While it plays, the terminal shows its other screen with no cursor. When the
player is ended or let go, or the program is ended or stopped by a signal,
the terminal is put back as it was found.

One player plays at a time.

=head1 METHODS

=head2 kind

    my $name = $screen->kind;

The way frames are shown: C<kitty>, C<iterm>, C<sixel>, C<blocks>,
C<blocks256> or C<characters>. See L<Video::Frames/THE TERMINAL>.

=head2 size

    my ($wide, $high) = $screen->size;

The size in pixels to draw a frame at, which is the size it is sent to the
terminal at. It is the largest square the window shows, and at most 1080 a
side. For C<kitty> and C<iterm> it is at most 540 a side, and the terminal
brings the picture to the square of the window it fills. It is measured
again when the window changes.

=head2 frame

    $screen->frame($rgba, $width, $height) or last;

Shows one frame of the size given. A frame of another size than L</size> is
brought to it, with its shape kept, and put in the middle. Gives true while
the playing is to go on, and false once C<q>, Escape or Control-C has been
pressed.

=head2 next

    my $n = $screen->next;

The number of the frame that is due, where the first frame shown is 0. It is
0 until a frame has been shown. After that it is the number of frames whose
time has come since the first, and never less than the number of the frame
that follows the last one shown. The frame handed to L</frame> after it is
shown at that number's time.

    while ((my $n = $screen->next) < $loops * $frames) {
        $screen->frame(drawn($n % $frames), $wide, $high) or last;
    }

=head2 key

    my $key = $screen->key;

The key pressed since the frame before last, as the number of its byte, or
0. Any key can be read this way.

=head2 end

    $screen->end;

Puts the terminal back as it was found.

=head1 ERRORS

See L<Video::Frames/ERRORS>.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
