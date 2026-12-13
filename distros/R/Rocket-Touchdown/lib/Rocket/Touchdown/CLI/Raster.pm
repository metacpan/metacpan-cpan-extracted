package Rocket::Touchdown::CLI::Raster;

use 5.014;
use strict;
use warnings;

use Rocket::Touchdown ();

our $VERSION = '0.03';

1;

__END__

=head1 NAME

Rocket::Touchdown::CLI::Raster - a picture for a terminal

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Rocket::Touchdown::CLI::Raster;

    my $raster = Rocket::Touchdown::CLI::Raster->new(columns => 80, rows => 24);
    $raster->rect(0, 0, $raster->width, $raster->height, 0x04060f, 1, 0xe08a5a);
    $raster->poly([ 40, 20, 60, 90, 20, 90 ], 0xf0f4f8);
    $raster->dots(0, 100, 320, 60, 0x3f8cff);
    $raster->text(2, 1, 'T+ 3.0 s', 0xffffff);
    print $raster->changes;

=head1 DESCRIPTION

A picture drawn at 4 samples by 8 to a character, which makes a sample square,
with smooth edges and colours that may be seen through. Each character is then
fitted: the two colours and the block (halves, quarters, eighths, and sixths
where there are any) that come nearest to its samples. Over the samples a
character may have dots, two by four of them in braille and all of one colour,
for lines finer than a block; and over those a text.

Only what is not on the screen already is written.

It is in C, in F<include/term>. It knows nothing of rockets, and the engine
knows nothing of it.

Places are in samples from the top left, a colour is a number, C<0xff8040>, and
how much of it is seen is from 0 to 1. Those of L</text> and L</cell> are in
characters.

=head1 CONSTANTS

=head2 ACROSS

=head2 DOWN

=head2 MOST

The samples to a character, 4 and 8, and the most columns or rows, 1000.

=head1 METHODS

=head2 new

    my $raster = Rocket::Touchdown::CLI::Raster->new(
        columns => 80, rows => 24, depth => 24, ascii => 0, fine => 0);

C<depth> is 24 for any colour, 8 for the 256 and 0 for none, when it is dots by
how bright it is. C<ascii> is for a terminal that has nothing else: with colour
a character is one colour, without it one of C< .:-=+*#%@>. C<fine> says that it
has the sixths, U+1FB00 and after.

=head2 columns

=head2 rows

=head2 width

=head2 height

Its size, in characters and in samples.

=head2 clip

    $raster->clip($x, $y, $width, $height);
    $raster->clip;

Keep what is drawn to a part of it, or to all. Texts are not kept to it.

=head2 rect

    $raster->rect($x, $y, $width, $height, $rgb, $seen, $to, $to_seen);

A rectangle, its colour turning into another from its top to its bottom when
there is another.

=head2 poly

    $raster->poly(\@points, $rgb, $seen, $to, $to_seen, $x0, $y0, $x1, $y1);

A polygon of 3 to 64 corners, given one number after another. Its colour turns
along the line from one place to the other, and is as it is there before and
after.

=head2 line

    $raster->line($x0, $y0, $x1, $y1, $wide, $rgb, $seen, $to, $to_seen);

A line, so wide.

=head2 glow

    $raster->glow($x, $y, $rx, $ry, $rgb, $strength);

Light, added to what is there and fading from its middle.

=head2 jet

    $raster->jet($x0, $y0, $x1, $y1, $w0, $w1, $rgb, $to, $strength);

Light along a line, fading from its beginning to its end, its width and its
colour turning on the way.

=head2 dot

    $raster->dot($x, $y, $rgb, $seen);

A dot. Whatever solid is drawn over one afterwards hides it.

=head2 dots

    my $at = $raster->dots($x0, $y0, $x1, $y1, $rgb, $seen, $on, $off, $at);

A line of dots, so long of them and then so long of none. Returns how far along
it ended, for the next to go on from.

=head2 text

    $raster->text($column, $row, $text, $rgb, $ground, $bold);

A text, on a colour, or on what is under it when that is -1.

=head2 keep

=head2 back

Keep the picture as it is; have it back as it was kept.

=head2 changes

What to print for the screen to be as the picture is. Characters, not bytes.

=head2 lines

The characters there are, a line to a row, with no colours.

=head2 cell

    my ($glyph, $ink, $ground, $bold) = $raster->cell($column, $row);

A character as it will be shown: its code point and its colours, which in 256
are their numbers. Nothing where there is none.

=head2 sample

    my $rgb = $raster->sample($x, $y);

A sample's colour, undef where there is none.

=head1 SEE ALSO

L<Rocket::Touchdown::CLI>, L<Rocket::Touchdown::CLI::Scene>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
