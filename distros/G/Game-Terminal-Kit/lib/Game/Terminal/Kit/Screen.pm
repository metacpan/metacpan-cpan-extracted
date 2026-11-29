package Game::Terminal::Kit::Screen;

use 5.014;
use strict;
use warnings;

use Object::Proto::Sugar -types;

our $VERSION = '0.06';

has out => (
	is => 'rw'
);

has [qw/interactive colour depth columns rows mouse_reporting/] => (
	is => 'rw'
);

has [qw/ascii cursor_hidden/] => (
	is => 'rw',
	isa => Bool,
	default => 0
);

sub BUILD {
	my ($self) = @_;
	$self->out(\*STDOUT) unless $self->out;
	$self->interactive(-t $self->out ? 1 : 0) unless defined $self->interactive;
	$self->colour($self->interactive && !no_colour() ? 1 : 0)
		unless defined $self->colour;
	$self->depth(!$self->colour ? 0 : ($ENV{COLORTERM} // '') =~ m/truecolor|24bit/i ? 24 : 8)
		unless defined $self->depth;
	return $self;
}

sub no_colour {
	return defined $ENV{NO_COLOR} && length $ENV{NO_COLOR} ? 1 : 0;
}

sub _print {
	my ($self, @text) = @_;
	my $out = $self->out;
	print {$out} @text;
	return $self;
}

sub flush_on {
	my ($self) = @_;
	my $previous = select $self->out;
	$| = 1;
	select $previous;
	return $self;
}

sub utf8 {
	my ($self) = @_;
	return $self if $self->ascii;
	my @layers = eval { PerlIO::get_layers($self->out) };
	return $self if $@;
	return $self if grep { m/\A(?:utf8|encoding)/ } @layers;
	binmode $self->out, ':encoding(UTF-8)';
	return $self;
}

sub say {
	my ($self, @lines) = @_;
	@lines = ('') unless @lines;
	return $self->_print(map { (defined $_ ? $_ : '') . "\n" } @lines);
}

sub write {
	my ($self, @text) = @_;
	return $self->_print(@text);
}

sub draw {
	my ($self, @text) = @_;
	my $text = join '', grep { defined } @text;
	return $self unless $self->interactive && length $text;
	return $self->_print("\e[?2026h", $text, "\e[?2026l");
}

sub clear {
	my ($self, %option) = @_;
	return $self unless $self->interactive;
	return $self->_print($option{scrollback} ? "\e[2J\e[3J\e[H" : "\e[2J\e[H");
}

sub show {
	my ($self, $lines) = @_;
	return $self->_print("\e[H", (map { "$_\e[K\n" } @{$lines}), "\e[J")
		if $self->interactive;
	return $self->_print(map { "$_\n" } @{$lines});
}

sub rewind {
	my ($self, $count) = @_;
	return $self unless $self->interactive && $count && $count > 0;
	return $self->_print("\e[${count}A\r");
}

sub at {
	my ($self, $row, $column) = @_;
	return $self unless $self->interactive;
	return $self->_print("\e[${row};${column}H");
}

sub paint {
	my ($self, $text, $code) = @_;
	return $text unless $self->colour && defined $code && length $code;
	return "\e[${code}m" . $text . "\e[0m";
}

sub palette {
	my ($colour) = @_;
	my @part = ($colour >> 16 & 255, $colour >> 8 & 255, $colour & 255);
	my @step = map { $_ < 48 ? 0 : $_ < 115 ? 1 : int(($_ - 35) / 40) } @part;
	my @cube = map { $_ ? 55 + 40 * $_ : 0 } @step;
	my $mean = int(($part[0] + $part[1] + $part[2]) / 3);
	my $ramp = $mean < 8 ? 0 : $mean > 238 ? 23 : int(($mean - 8) / 10 + 0.5);
	my $grey = 8 + 10 * $ramp;
	my ($to_cube, $to_grey) = (0, 0);
	for my $index (0 .. 2) {
		$to_cube += ($part[$index] - $cube[$index]) ** 2;
		$to_grey += ($part[$index] - $grey) ** 2;
	}
	return 232 + $ramp if $to_grey < $to_cube;
	return 16 + 36 * $step[0] + 6 * $step[1] + $step[2];
}

sub _colour_code {
	my ($self, $lead, $colour) = @_;
	return '' unless defined $colour && $self->colour && $self->depth;
	return join ';', $lead, 2, $colour >> 16 & 255, $colour >> 8 & 255, $colour & 255
		if $self->depth >= 24;
	return "$lead;5;" . palette($colour);
}

sub ink {
	my ($self, $colour) = @_;
	return $self->_colour_code(38, $colour);
}

sub ground {
	my ($self, $colour) = @_;
	return $self->_colour_code(48, $colour);
}

sub hide_cursor {
	my ($self) = @_;
	return $self unless $self->interactive && !$self->cursor_hidden;
	$self->cursor_hidden(1);
	return $self->_print("\e[?25l");
}

sub show_cursor {
	my ($self) = @_;
	return $self unless $self->cursor_hidden;
	$self->cursor_hidden(0);
	return $self->_print("\e[?25h");
}

sub mouse_on {
	my ($self, %option) = @_;
	my $motion = $option{motion} // 'drag';
	my $mode = { click => 1000, drag => 1002, all => 1003 }->{$motion}
		or die "mouse_on: motion is click, drag or all, not $motion\n";
	return $self unless $self->interactive;
	$self->mouse_off;
	$self->mouse_reporting($mode);
	return $self->_print("\e[?${mode}h\e[?1006h");
}

sub mouse_off {
	my ($self) = @_;
	my $mode = $self->mouse_reporting or return $self;
	$self->mouse_reporting(0);
	return $self->_print("\e[?1006l\e[?${mode}l");
}

sub restore {
	my ($self) = @_;
	$self->mouse_off;
	return $self unless $self->cursor_hidden;
	$self->show_cursor;
	$self->_print("\e[0m") if $self->colour;
	return $self;
}

sub measured {
	my ($self) = @_;
	return ($self->columns, $self->rows || 0) if $self->columns;
	if ($self->interactive && eval { require Term::ReadKey; 1 }) {
		my ($columns, $rows) = eval { Term::ReadKey::GetTerminalSize($self->out) };
		return ($columns, $rows || 0) if $columns;
	}
	return ($ENV{COLUMNS} + 0, ($ENV{LINES} || 0) + 0)
		if defined $ENV{COLUMNS} && $ENV{COLUMNS} =~ m/^\d+$/ && $ENV{COLUMNS} > 0;
	return ();
}

sub size {
	my ($self) = @_;
	my ($columns, $rows) = $self->measured;
	return ($columns || 80, $rows || 24);
}

sub too_small {
	my ($self, $need_columns, $need_rows) = @_;
	my ($columns, $rows) = $self->measured;
	return undef unless $columns;
	my $narrow = $columns < $need_columns;
	my $short = $need_rows && $rows && $rows < $need_rows;
	return undef unless $narrow || $short;
	return "This window is $columns columns by $rows lines and $need_columns by $need_rows are needed."
		if $need_rows && $rows;
	return "This window is $columns columns wide and $need_columns are needed.";
}

1;

__END__

=head1 NAME

Game::Terminal::Kit::Screen - what a terminal game writes to

=head1 VERSION

Version 0.06

=head1 SYNOPSIS

    use Game::Terminal::Kit::Screen;

    my $screen = Game::Terminal::Kit::Screen->new;
    $screen->utf8->flush_on->hide_cursor;

    if (defined(my $why = $screen->too_small(40, 20))) {
        $screen->say($why);
    }

    $screen->show([
        $screen->paint('Checkers', '1'),
        '',
        @board_lines,
    ]);

    $screen->restore;

=head1 DESCRIPTION

The output half of a terminal game: one handle, and whether it is a terminal,
takes colour, and takes anything but ASCII. Every method that writes an escape
sequence writes none when the handle is not a terminal, so the same game
piped to a file is plain lines.

=head2 Drawing a frame

L</show> takes the whole screen as a list of lines and draws it over the last
one: home, each line and an erase to the end of it, then an erase of
everything below. Nothing is cleared first, so a frame drawn twenty times a
second does not flicker. Off a terminal it prints the lines.

L</clear> is for the first frame, and for a game that prints as it goes.

=head2 Colour

Colour is on when the handle is a terminal and C<NO_COLOR> is unset or empty.
L</paint> takes the text and the parameters of an SGR sequence, C<'1;7'> or
C<'38;5;208'>, and returns the text alone when colour is off. A game should
never tell two things apart by colour only; see L<Game::Terminal::Kit::Frame>.

A colour can also be given as one number, red then green then blue with eight
bits each, so C<0xff8800> is an orange. L</ink> and L</ground> turn one into
the parameters L</paint> takes, for the text and for what is behind it. How
they spell it follows L</depth>: every colour there is on a terminal that
says it has them, which it does by setting C<COLORTERM> to C<truecolor> or
C<24bit>, and the nearest of 256 on any other. C<COLORTERM> is often lost on
the way through C<ssh> to a terminal that has every colour, so a game does
well to let its player say so.

=head2 A frame that is not lines

L</write> prints text as it is given, with no newline added. L</draw> is for
a frame made of cursor moves and colours, such as the one
L<Game::Terminal::Kit::Pixels/changes> makes: it goes out in one piece,
marked so that a terminal which knows how shows it all at once and never half
of it, and nothing is written off a terminal.

=head2 The mouse

L</mouse_on> asks the terminal to report the mouse and L</mouse_off> tells it
to stop. What it reports is read by L<Game::Terminal::Kit::Keys/read_key>. A
terminal left reporting types a run of characters into the shell at every
click, so L</restore> turns it off as well, and a game run under
L<Game::Terminal::Kit::Run/guard> gives it back on every way out.

While the mouse is reported a drag no longer selects text. Most terminals
select as before with shift held.

=head2 Size

L</size> is the window in columns and lines: from the terminal when
L<Term::ReadKey> is installed, else from C<COLUMNS> and C<LINES>, else 80 by
24. L</too_small> answers with a sentence for the player when the window is
known and is smaller than a game needs, and with undef when it is big enough
or cannot be known.

=head1 ATTRIBUTES

=head2 out

The handle written to. C<STDOUT> by default.

=head2 interactive

True when escape sequences may be written. By default, whether L</out> is a
terminal.

=head2 colour

True when L</paint> colours. By default L</interactive>, and off under
C<NO_COLOR>.

=head2 depth

How many colours L</ink> and L</ground> may use: 24 for all of them, 8 for
256, and 0 for none. By default 0 when L</colour> is off, 24 when
C<COLORTERM> says so, and 8 otherwise.

=head2 ascii

True when the game should draw in ASCII only. The screen does not draw; it
keeps the answer for the things that do, and L</utf8> respects it.

=head2 columns

=head2 rows

A size to believe in place of the terminal's, for a test or an option.

=head2 cursor_hidden

True after L</hide_cursor> until the cursor is shown again.

=head2 mouse_reporting

True between L</mouse_on> and L</mouse_off>.

=head1 METHODS

Every method but L</paint>, L</ink>, L</ground>, L</palette>, L</size>,
L</measured>, L</too_small> and L</no_colour> returns the screen.

=head2 say

    $screen->say('one line', 'and another');

Each line and a newline; one empty line when given none.

=head2 show

    $screen->show(\@lines);

The whole frame, drawn over the last; see L</Drawing a frame>.

=head2 write

    $screen->write('Your move: ');

The text as it is, with no newline after it.

=head2 draw

    $screen->draw($pixels->changes($screen));

A frame of escape sequences, written in one piece; see
L</A frame that is not lines>. Nothing off a terminal, and nothing for an
empty frame.

=head2 clear

    $screen->clear;
    $screen->clear(scrollback => 1);

Erases the window and homes the cursor, and with C<scrollback> erases what
has scrolled off as well. Nothing off a terminal.

=head2 rewind

    $screen->rewind(12);

Moves up that many lines to the first column, to draw again over a block just
printed without taking the whole window.

=head2 at

    $screen->at($row, $column);

Moves to a row and column, both counted from 1.

=head2 paint

    my $text = $screen->paint('your move', '1;32');

The text in that SGR and a reset after it, or the text as it was when colour
is off.

=head2 ink

=head2 ground

    my $text = $screen->paint('lava', $screen->ink(0xff4400));
    $canvas->put(2, 3, '~', ink => $screen->ink(0x88ccff), ground => $screen->ground(0x003366));

The parameters that colour the text, or what is behind it, in a colour given
as one number; see L</Colour>. The empty string when colour is off, which
L</paint> and L<Game::Terminal::Kit::Canvas> both take to mean no colour.

=head2 palette

    my $number = Game::Terminal::Kit::Screen::palette(0xff8800);

The nearest of a terminal's 256 colours to a colour given as one number,
taken from the cube of 216 and the 24 greys. A function.

=head2 hide_cursor

=head2 show_cursor

Hide the cursor on a terminal, and show it again if this screen hid it.

=head2 mouse_on

    $screen->mouse_on;
    $screen->mouse_on(motion => 'all');

Asks the terminal to report the mouse. C<motion> says how much of its
movement: C<click> for presses, releases and the wheel only, C<drag> to hear
of a move while a button is down as well, which is the default, or C<all> for
every move. Nothing off a terminal. It dies on any other C<motion>.

=head2 mouse_off

Stops the reports, if this screen asked for them.

=head2 restore

Puts back what the screen changed: the mouse if it was reported, the cursor
if it was hidden, and the colours with it. Safe to call twice, and from a
signal handler.

=head2 utf8

Makes L</out> encode to UTF-8 unless it already does or L</ascii> is set.

=head2 flush_on

Turns buffering off on L</out> and leaves the selected handle alone.

=head2 size

    my ($columns, $rows) = $screen->size;

=head2 measured

The same, but an empty list when the size is not known, and 0 for the rows
when only the columns are.

=head2 too_small

    my $why = $screen->too_small($columns, $rows);

A sentence saying what the window is and what is needed, or undef. The rows
may be left out.

=head2 no_colour

True when C<NO_COLOR> is set to anything but the empty string. A function.

=head1 SEE ALSO

L<Game::Terminal::Kit>, L<Game::Terminal::Kit::Keys>, L<https://no-color.org>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
