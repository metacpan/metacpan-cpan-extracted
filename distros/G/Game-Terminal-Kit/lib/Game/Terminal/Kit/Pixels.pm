package Game::Terminal::Kit::Pixels;

use 5.014;
use strict;
use warnings;

use Object::Proto::Sugar -types;
use Game::Terminal::Kit::Screen;
use Game::Terminal::Kit::Shape;

our $VERSION = '0.06';

has [qw/width height/] => (
	is => 'rw',
	isa => Int,
	default => 0
);

has [qw/row column/] => (
	is => 'rw',
	isa => Int,
	default => 1
);

has threshold => (
	is => 'rw',
	isa => Int,
	default => 64
);

has [qw/buffer drawn depth codes/] => (
	is => 'rw'
);

sub BUILD {
	my ($self) = @_;
	die "Pixels: a width and a height are needed\n"
		unless $self->width > 0 && $self->height > 0;
	$self->codes({});
	return $self->clear;
}

sub columns {
	my ($self) = @_;
	return $self->width;
}

sub rows {
	my ($self) = @_;
	return ($self->height + 1) >> 1;
}

sub bytes {
	my ($self) = @_;
	return ${ $self->buffer };
}

sub load {
	my ($self, $bytes) = @_;
	my $need = $self->width * $self->height * 4;
	die "Pixels: load needs $need bytes and was given " . (defined $bytes ? length $bytes : 'none') . "\n"
		unless defined $bytes && length $bytes == $need;
	$self->buffer(\$bytes);
	return $self;
}

sub clear {
	my ($self, $colour) = @_;
	my $bytes = pack('N', ($colour // 0) << 8) x ($self->width * $self->height);
	$self->buffer(\$bytes);
	return $self;
}

sub redraw {
	my ($self) = @_;
	$self->drawn(undef);
	return $self;
}

sub get {
	my ($self, $x, $y) = @_;
	($x, $y) = (int $x, int $y);
	my $width = $self->width;
	return undef if $x < 0 || $y < 0 || $x >= $width || $y >= $self->height;
	return vec(${ $self->buffer }, $y * $width + $x, 32) >> 8;
}

sub set {
	my ($self, $x, $y, $colour) = @_;
	($x, $y) = (int $x, int $y);
	my $width = $self->width;
	return $self if $x < 0 || $y < 0 || $x >= $width || $y >= $self->height;
	vec(${ $self->buffer }, $y * $width + $x, 32) = $colour << 8;
	return $self;
}

sub plot {
	my ($self, $points, $colour) = @_;
	my ($width, $height, $buffer) = ($self->width, $self->height, $self->buffer);
	my $value = $colour << 8;
	for my $point (@{$points}) {
		my ($x, $y) = @{$point};
		next if $x < 0 || $y < 0 || $x >= $width || $y >= $height;
		vec(${$buffer}, $y * $width + $x, 32) = $value;
	}
	return $self;
}

sub rect {
	my ($self, $x, $y, $across, $down, $colour) = @_;
	my ($width, $height, $buffer) = ($self->width, $self->height, $self->buffer);
	my ($right, $bottom) = (int($x) + int($across), int($y) + int($down));
	($x, $y) = (int $x, int $y);
	$x = 0 if $x < 0;
	$y = 0 if $y < 0;
	$right = $width if $right > $width;
	$bottom = $height if $bottom > $height;
	return $self if $right <= $x || $bottom <= $y;
	my $run = pack('N', $colour << 8) x ($right - $x);
	for my $at ($y .. $bottom - 1) {
		substr(${$buffer}, ($at * $width + $x) * 4, length $run) = $run;
	}
	return $self;
}

sub line {
	my ($self, $x, $y, $to_x, $to_y, $colour) = @_;
	return $self->plot([ Game::Terminal::Kit::Shape::line($x, $y, $to_x, $to_y) ], $colour);
}

sub outline {
	my ($self, $x, $y, $across, $down, $colour) = @_;
	return $self->plot([ Game::Terminal::Kit::Shape::outline($x, $y, $across, $down) ], $colour);
}

sub disc {
	my ($self, $x, $y, $radius, $colour) = @_;
	return $self->plot([ Game::Terminal::Kit::Shape::disc($x, $y, $radius) ], $colour);
}

sub ring {
	my ($self, $x, $y, $radius, $colour) = @_;
	return $self->plot([ Game::Terminal::Kit::Shape::ring($x, $y, $radius) ], $colour);
}

sub pixel_at {
	my ($self, $column, $row) = @_;
	return () unless defined $column && defined $row;
	my ($x, $y) = ($column - $self->column, ($row - $self->row) * 2);
	return () if $x < 0 || $y < 0 || $x >= $self->width || $y >= $self->height;
	return ($x, $y);
}

sub _lit {
	my ($colour, $threshold) = @_;
	return ((($colour >> 16 & 255) * 2 + ($colour >> 8 & 255) * 5 + ($colour & 255)) >> 3) >= $threshold;
}

sub _code {
	my ($colour, $depth) = @_;
	return join ';', 2, $colour >> 16 & 255, $colour >> 8 & 255, $colour & 255 if $depth >= 24;
	return '5;' . Game::Terminal::Kit::Screen::palette($colour);
}

sub changes {
	my ($self, $screen) = @_;
	my ($width, $height) = ($self->width, $self->height);
	my $plain = $screen && $screen->ascii;
	my $depth = !$screen ? 24 : $plain || !$screen->colour ? 0 : $screen->depth || 0;
	my $codes = $self->codes;
	my $manner = $plain ? -1 : $depth;
	if (!defined $self->depth || $self->depth != $manner) {
		%{$codes} = ();
		$self->drawn(undef);
		$self->depth($manner);
	}
	%{$codes} = () if keys %{$codes} > 8192;
	my @glyphs = $plain ? (' ', q{'}, '.', ':') : (' ', "\x{2580}", "\x{2584}", "\x{2588}");
	my ($row, $column, $threshold) = ($self->row, $self->column, $self->threshold);
	my $stride = $width * 4;
	my $bytes = ${ $self->buffer };
	my $drawn = $self->drawn;
	my $blank = "\0" x $stride;
	my $out = '';
	for (my $top = 0; $top < $height; $top += 2) {
		my $paired = $top + 1 < $height;
		my $upper = substr $bytes, $top * $stride, $stride;
		my $lower = $paired ? substr($bytes, ($top + 1) * $stride, $stride) : $blank;
		my ($from, $to) = (0, $width - 1);
		if (defined $drawn) {
			my $was_upper = substr $drawn, $top * $stride, $stride;
			my $was_lower = $paired ? substr($drawn, ($top + 1) * $stride, $stride) : $blank;
			next if $upper eq $was_upper && $lower eq $was_lower;
			my $differs = ($upper ^ $was_upper) | ($lower ^ $was_lower);
			$differs =~ m/[^\0]/;
			$from = $-[0] >> 2;
			$differs =~ m/.*[^\0]/s;
			$to = ($+[0] - 1) >> 2;
		}
		$out .= "\e[" . ($row + ($top >> 1)) . ';' . ($column + $from) . 'H';
		if (!$depth) {
			for my $x ($from .. $to) {
				$out .= $glyphs[
					(_lit(vec($upper, $x, 32) >> 8, $threshold) ? 1 : 0)
					| (_lit(vec($lower, $x, 32) >> 8, $threshold) ? 2 : 0)
				];
			}
			next;
		}
		my ($ink, $ground) = (-1, -1);
		for my $x ($from .. $to) {
			my ($over, $under) = (vec($upper, $x, 32) >> 8, vec($lower, $x, 32) >> 8);
			my $set = '';
			if ($ground != $under) {
				$set = '48;' . ($codes->{$under} //= _code($under, $depth));
				$ground = $under;
			}
			if ($over == $under) {
				$out .= length $set ? "\e[${set}m " : ' ';
				next;
			}
			if ($ink != $over) {
				$set .= (length $set ? ';' : '') . '38;' . ($codes->{$over} //= _code($over, $depth));
				$ink = $over;
			}
			$out .= length $set ? "\e[${set}m\x{2580}" : "\x{2580}";
		}
		$out .= "\e[0m";
	}
	$self->drawn($bytes);
	return $out;
}

1;

__END__

=head1 NAME

Game::Terminal::Kit::Pixels - a picture drawn two pixels to a character

=head1 VERSION

Version 0.06

=head1 SYNOPSIS

    use Game::Terminal::Kit::Pixels;

    my ($columns, $rows) = $screen->size;
    my $pixels = Game::Terminal::Kit::Pixels->new(
        width  => $columns,
        height => ($rows - 1) * 2,
    );

    $screen->utf8->flush_on->hide_cursor->clear->mouse_on;

    while (1) {
        my $key = $keys->read_key(0.03) // '';
        last if $key eq 'q';
        if (my $held = $keys->held) {
            my ($x, $y) = $pixels->pixel_at($held->{column}, $held->{row});
            $pixels->disc($x, $y, 2, 0xffcc44) if defined $x;
        }
        $screen->draw($pixels->changes($screen));
    }

=head1 DESCRIPTION

A rectangle of pixels, each any colour, for a game whose board is a picture
and not a grid of characters. A character in a terminal is about twice as
tall as it is wide, so each is drawn as two pixels, one above the other, and
the pixels come out square: a window of 120 columns and 40 lines is a picture
120 wide and 80 high.

=head2 Colours and places

A colour is one number, red then green then blue with eight bits each:
C<0xff8800> is an orange and 0 is black. A place is an x and a y counted from
0 at the top left. Drawing off the edge is not an error, and the part that is
on the picture is drawn.

=head2 Drawing it

L</changes> answers with the text that turns what the terminal shows into
what the picture is now, and remembers it. The first time that is the whole
picture. After that it is only the rows that changed, and in each only from
the first changed pixel to the last, so a picture where little moves costs
little to draw. Hand it to L<Game::Terminal::Kit::Screen/draw>.

It follows the screen it is given. With every colour or with 256, a
character is an upper half block in the colour of the pixel above, on a
ground the colour of the pixel below. With colour off there are only lit
pixels and dark ones, a pixel being lit when it is at least as bright as
L</threshold>, and a character is a half block, a full block or a space. On
an ASCII screen the same four are an apostrophe, a full stop, a colon and a
space. The picture is drawn whole again when the screen's answer changes.

Anything else that writes over the picture leaves the terminal showing what
the picture does not know of. Call L</redraw> after a
L<Game::Terminal::Kit::Screen/clear>, a resize, or a message drawn over it.

=head2 A picture made elsewhere

L</bytes> is the picture as a string of four bytes to a pixel, a row at a
time from the top: red, green, blue and one that is ignored. L</load> takes
the same. A game whose world is kept and coloured by faster code than Perl
hands each frame over in one call and draws nothing a pixel at a time.

=head2 The pointer

L</pixel_at> turns the column and row of a mouse event into the place in the
picture, given where the picture is on the screen. A character is two pixels
and a terminal says only which character, so the answer is the upper of the
two.

=head1 ATTRIBUTES

=head2 width

=head2 height

The size in pixels, given to C<new> and not changed after. C<new> dies
without both.

=head2 row

=head2 column

Where on the screen the top left of the picture is drawn, both counted from
1, and both 1 by default.

=head2 threshold

How bright a pixel must be to show when there is no colour, from 0 to 255.
64 by default.

=head2 buffer

A reference to the string L</bytes> answers with.

=head2 drawn

The picture as the terminal last showed it, or undef when it is to be drawn
whole.

=head2 depth

The depth of colour the picture was last drawn in, as
L<Game::Terminal::Kit::Screen/depth> has it, or -1 for ASCII.

=head2 codes

The spelling of each colour drawn so far, a hash reference, kept so that it
is worked out once.

=head1 METHODS

Every method that draws returns the object.

=head2 clear

    $pixels->clear;
    $pixels->clear(0x101820);

Makes every pixel one colour, black when none is given.

=head2 set

=head2 get

    $pixels->set($x, $y, 0xff8800);
    my $colour = $pixels->get($x, $y);

One pixel. C<get> is undef off the picture.

=head2 plot

    $pixels->plot(\@points, $colour);

Every point of a list, each a reference to an array of x and y, such as the
functions of L<Game::Terminal::Kit::Shape> answer with.

=head2 line

    $pixels->line($x, $y, $to_x, $to_y, $colour);

=head2 rect

=head2 outline

    $pixels->rect($x, $y, $width, $height, $colour);
    $pixels->outline($x, $y, $width, $height, $colour);

A filled rectangle, and its edge alone.

=head2 disc

=head2 ring

    $pixels->disc($x, $y, $radius, $colour);
    $pixels->ring($x, $y, $radius, $colour);

A filled circle, and its edge alone.

=head2 bytes

=head2 load

    my $bytes = $pixels->bytes;
    $pixels->load($world->picture);

The whole picture out and in; see L</A picture made elsewhere>. C<load> dies
when it is not given four bytes for every pixel.

=head2 changes

    $screen->draw($pixels->changes($screen));

The text that draws what changed since it was last called, and the empty
string when nothing did. Without a screen it draws in every colour.

=head2 redraw

Forgets what the terminal shows, so that the next L</changes> is the whole
picture.

=head2 pixel_at

    my ($x, $y) = $pixels->pixel_at($column, $row);

The pixel drawn in the upper half of the character at that column and row,
or an empty list when the picture is not there.

=head2 columns

=head2 rows

How many columns and rows of characters the picture covers on the screen:
its width, and half its height rounded up.

=head1 SEE ALSO

L<Game::Terminal::Kit>, L<Game::Terminal::Kit::Screen>,
L<Game::Terminal::Kit::Shape>, L<Game::Terminal::Kit::Canvas> for a grid of
characters.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
