package Picture::Lock::Picker;

use 5.010;
use strict;
use warnings;

use Ex::Op;

our $VERSION = '0.02';

our @EXPORT_OK;

BEGIN {
    @EXPORT_OK = qw(pick);
}

use Picture::Lock ();

1;

__END__

=head1 NAME

Picture::Lock::Picker - click on a picture in the terminal

=head1 VERSION

Version 0.02

=head1 SYNOPSIS

    use Picture::Lock;
    use Picture::Lock::Picker qw(pick);

    my $clicks = pick(image => 'harbour.jpg', enrol => 1)
        or die "no clicks were made\n";
    Picture::Lock->lock(directory => 'Accounts', to => 'Accounts.plock',
                        image => 'harbour.jpg', clicks => $clicks);

    my $given = pick(image => 'harbour.jpg', count => 5);
    Picture::Lock->unlock(from => 'Accounts.plock', to => 'Accounts',
                          image => 'harbour.jpg', clicks => $given);

=head1 DESCRIPTION

Shows a picture in the terminal and gives back the places a person clicks
on it, as the clicks L<Picture::Lock> takes. It is what the L<piclock>
command asks for clicks with.

It needs no window and works over a remote login. A terminal that can show
pictures is sent the picture as one, as fine as its screen. Any other has it
drawn in coloured characters. It is drawn at the terminal the program was
started from, whatever standard input and standard output are.

=head2 Two presses to a click

The whole picture is shown first, as large as the terminal allows. A press
on it records nothing. It looks closer at the place that was pressed. A press
on that nearer view is the click, and the whole picture comes back for the
next one.

What can be pressed in the nearer view is a cell of the terminal, and a cell
is the pixel under its middle. The cells lie on a grid counted from the
corner of the picture, and the size of the grid comes from the radius. The
reach of a click, which is twice its radius and one more pixel, is at least
sixteen columns wide where the picture is drawn in characters, and at least
eight where it is sent as a picture, which shows more in every column. So the
same place pressed there is the same pixel whatever the size of the terminal
and wherever the first press fell, and a press one cell away from the place
is still well within the radius.

Those are two grids. Clicks made at a terminal of one kind and given again
at one of the other differ by less than a cell, which the radius allows for.

A press counts when the button goes down.

=head2 A picture that is shown turned

A photograph from a telephone is often stored on its side with a note that
says which way up to show it. The picture is shown the way the note says. A
click is always a pixel of the picture as it is stored, which is what
L<Picture::Lock> counts clicks on, so the turn is undone before the clicks
are given back.

=head2 Keys

A mouse is not needed. The arrow keys, or C<h>, C<j>, C<k> and C<l>, move a
pointer, and the space bar presses where it is.

=over 4

=item escape, C<b> or the right button

Back from the nearer view to the whole picture, with nothing recorded.

=item C<u> or backspace

Takes the last click back.

=item enter

That is all of the clicks, where the number of them is the person's to
choose.

=item C<q> or control and C<d>

Leaves, with no clicks made.

=back

The last row of the terminal says which click is being asked for, and which
of these keys do something where things stand. Where the picture is one of
several it says which first, as C<picture 2 of 3, click 1 of 5>. What does
not fit in the row is left out and not cut short: the key that takes a click
back first, then the key that ends or the key that goes back. The keys work
whether they are named or not.

=head2 What it needs of the terminal

iTerm2, WezTerm, kitty and Ghostty are sent the picture as a picture, and so
is the terminal of VS Code where it has been set to show them. iTerm2 is
asked how large a cell is on its screen, and the picture is made that fine.

Every other terminal, and any terminal with tmux or screen in between, has
the picture drawn in characters. Where the terminal reads UTF-8 a cell is
four dots of the picture, two by two, and elsewhere it is one. A terminal
that says what it is gets 256 colours, and one that says it shows every
colour gets every colour. One that says nothing of itself, and a person who
has set C<NO_COLOR>, get the picture in letters alone, a heavier letter for
a lighter place.

A view that is sent as a picture is sent whole each time it changes, which
can be six megabytes for a large window. Where the line is slow,
C<PICLOCK_PICTURES> turns that off.

=head2 What it reads

PNG, JPEG, GIF, BMP and WebP pictures. A picture that moves is shown as its
first frame.

They are drawn by L<Image::Pixels>, which is installed with this module, and
it is that module which says what can be drawn. A few files that
L<Picture::Lock> can take the size of cannot be, among them a JPEG that is
arithmetic coded, lossless or twelve bits deep. The clicks for one of those
are given as numbers.

Where L<Image::Pixels> is missing, or is older than this module was built
for, no picture can be shown and L</pick> dies saying so. Clicks given as
numbers lock and unlock as they did.

=head1 ENVIRONMENT

=over 4

=item PICLOCK_PICTURES

C<iterm> or C<kitty> sends the picture as a picture in the way that terminal
takes one, whatever the terminal seems to be. Any other value, C<none> for
one, draws it in characters.

=item NO_COLOR

Set to anything, a picture that is drawn in characters is drawn in letters
alone.

=back

Which terminal it is, how many colours it shows and whether it reads UTF-8
are taken from what the terminal and the locale leave behind them:
C<TERM>, C<COLORTERM>, C<TERM_PROGRAM>, C<LC_TERMINAL>, C<TMUX>, and the
first of C<LC_ALL>, C<LC_CTYPE> and C<LANG> that is set.

=head1 EXPORTS

Nothing is imported unless it is asked for. L</pick> can be.

=head1 FUNCTIONS

=head2 pick

    my $clicks = pick(image => 'harbour.jpg', enrol => 1);
    my $clicks = pick(image => 'harbour.jpg', count => 5);

Asks for clicks and returns them as a reference to a list of C<[x, y]>
pairs, or undef when the person left before they were made. It dies with a
message when it cannot ask: there is no terminal, the picture cannot be read
or is not one that can be drawn, there is nothing here to draw it with, or
the system has no way to read a terminal a key at a time. It is never asked for where nobody is there to answer: with
no terminal it dies at once and does not wait.

=over 4

=item image

The path of the picture.

=item image_bytes

The picture as its bytes, in the place of C<image>. A picture that came out
of a locked file, with L<Picture::Lock/pictures>, has no file of its own.

=item which, of

Which picture of how many this is, from 1, where a file takes several: the
words then say so. Each picture is asked for by a call of its own. C<count>
is then from 1 to 16, and with no C<count> one click is enough and enter
ends the asking. C<enrol> is not for one picture of several: new clicks are
asked for on every picture in turn and then on every picture again, so the
second asking is a call with C<count> and C<again>, and it is the caller who
holds the second clicks against the first.

=item again

True to say C<again> in the words, for a second asking.

=item enrol

True where the clicks are new. The person chooses how many, from 4 to 16,
and is then asked for the same clicks again. Clicks that an enrolment would
refuse, and a second set that does not fall within the radius of the first,
start the asking over. It is the first set that is returned.

=item count

How many clicks to ask for, from 4 to 16, where that is known. The asking
ends with the last of them. Without it the person ends it with enter. With
C<enrol> it is not used, for the number of new clicks is the person's to
choose.

=item radius

How near a click must be to the enrolled one, in pixels, which sets how
closely the nearer view looks. The default is the radius L<Picture::Lock>
gives a picture of this size.

=item zoom

2, 4 or 8, to look that many times closer than the radius alone asks.

=item marks

True to draw a mark where each click fell. A mark helps the hand, and is for
a screen that nobody else can see.

=back

A signal that would end the program or stop it is taken while the picture is
shown. The terminal is put back as it was, the clicks are wiped, and the
signal is sent again so that it does what it was sent to do. A program that
was stopped and is carried on finds the asking over, with no clicks made.

=head1 WHAT IS KEPT

Nothing. The picture is written to the terminal and to nowhere else. The
clicks are given back, and what the picker itself held of them is wiped
before L</pick> returns.

A terminal that keeps a record of what is written to it keeps the picture,
and with C<marks> it keeps where the clicks fell.

=head1 SEE ALSO

L<piclock>, L<Picture::Lock>, L<Picture::Lock::CLI>

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
