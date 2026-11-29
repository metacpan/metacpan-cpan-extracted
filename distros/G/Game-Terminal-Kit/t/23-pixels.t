#!perl
use 5.014;
use strict;
use warnings;
use utf8;
use Test::More;

use Game::Terminal::Kit::Pixels;
use Game::Terminal::Kit::Screen;

sub screen {
	my (%option) = @_;
	my $text = '';
	open my $out, '>', \$text or die $!;
	return Game::Terminal::Kit::Screen->new(out => $out, interactive => 1, colour => 1, depth => 24, %option);
}

sub picture {
	my ($pixels) = @_;
	my @rows;
	for my $y (0 .. $pixels->height - 1) {
		push @rows, join ' ', map { sprintf '%06x', $pixels->get($_, $y) } 0 .. $pixels->width - 1;
	}
	return \@rows;
}

sub shown {
	my ($text) = @_;
	$text =~ s/\e/ESC/g;
	return $text;
}

subtest 'a picture of one colour' => sub {
	plan tests => 12;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 3, height => 2);
	is_deeply picture($pixels), [ '000000 000000 000000', '000000 000000 000000' ], 'black to begin with';
	is length($pixels->bytes), 24, 'four bytes to a pixel';
	is $pixels->columns, 3, 'a column to a pixel across';
	is $pixels->rows, 1, 'and a row to two down';
	is(Game::Terminal::Kit::Pixels->new(width => 3, height => 5)->rows, 3, 'an odd height is rounded up');
	is $pixels->clear(0x102030), $pixels, 'clear returns the object';
	is_deeply picture($pixels), [ '102030 102030 102030', '102030 102030 102030' ], 'and every pixel is the colour';
	is $pixels->bytes, "\x10\x20\x30\x00" x 6, 'red, green, blue and one more, a row at a time';
	ok !eval { Game::Terminal::Kit::Pixels->new(width => 3); 1 }, 'no height dies';
	like $@, qr/\APixels: a width and a height are needed\n\z/, 'and says what is needed';
	ok !eval { Game::Terminal::Kit::Pixels->new(height => 3); 1 }, 'so does no width';
	ok !eval { Game::Terminal::Kit::Pixels->new(width => -1, height => 3); 1 }, 'and a width below nothing';
};

subtest 'one pixel' => sub {
	plan tests => 9;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 3, height => 2);
	is $pixels->set(1, 0, 0xff8800), $pixels, 'set returns the object';
	$pixels->set(2, 1, 0x0000ff)->set(0.9, 1.9, 0xffffff);
	is_deeply picture($pixels), [ '000000 ff8800 000000', 'ffffff 000000 0000ff' ], 'each where it was put';
	is $pixels->get(1, 0), 0xff8800, 'get is the colour';
	is $pixels->get(1.5, 0.5), 0xff8800, 'fractions are cut off';
	my $before = $pixels->bytes;
	$pixels->set(-1, 0, 1)->set(0, -1, 1)->set(3, 0, 1)->set(0, 2, 1);
	is $pixels->bytes, $before, 'a pixel off any edge is not drawn';
	is $pixels->get(-1, 0), undef, 'and get is undef to the left';
	is $pixels->get(3, 0), undef, 'to the right';
	is $pixels->get(0, -1), undef, 'above';
	is $pixels->get(0, 2), undef, 'and below';
};

subtest 'shapes' => sub {
	plan tests => 10;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 5, height => 4);
	my $mark = sub { [ map { s/000000/./gr =~ s/ffffff/#/gr =~ s/ //gr } @{ picture($pixels) } ] };
	is $pixels->plot([ [ 0, 0 ], [ 4, 3 ], [ 9, 9 ], [ -1, 0 ] ], 0xffffff), $pixels, 'plot returns the object';
	is_deeply $mark->(), [ '#....', '.....', '.....', '....#' ], 'and draws the points that are on the picture';
	$pixels->clear->line(0, 0, 4, 2, 0xffffff);
	is_deeply $mark->(), [ '##...', '..##.', '....#', '.....' ], 'a line';
	$pixels->clear->rect(1, 1, 3, 2, 0xffffff);
	is_deeply $mark->(), [ '.....', '.###.', '.###.', '.....' ], 'a rectangle';
	$pixels->clear->rect(-2, -2, 4, 4, 0xffffff)->rect(3, 3, 9, 9, 0xffffff);
	is_deeply $mark->(), [ '##...', '##...', '.....', '...##' ], 'a rectangle off a corner is cut to the picture';
	my $before = $pixels->bytes;
	$pixels->rect(5, 0, 2, 2, 0xffffff)->rect(0, 4, 2, 2, 0xffffff)->rect(-3, 0, 3, 2, 0xffffff)
		->rect(1, 1, 0, 2, 0xffffff)->rect(1, 1, 2, 0, 0xffffff);
	is $pixels->bytes, $before, 'and one wholly off it, or of no size, is nothing';
	$pixels->clear->outline(0, 0, 5, 4, 0xffffff);
	is_deeply $mark->(), [ '#####', '#...#', '#...#', '#####' ], 'the edge of a rectangle';
	$pixels->clear->disc(2, 1, 1, 0xffffff);
	is_deeply $mark->(), [ '.###.', '.###.', '.###.', '.....' ], 'a circle';
	$pixels->clear->ring(2, 1, 1, 0xffffff);
	is_deeply $mark->(), [ '.###.', '.#.#.', '.###.', '.....' ], 'the edge of a circle';
	$pixels->clear->disc(0, 0, 2, 0xffffff);
	is_deeply $mark->(), [ '###..', '###..', '##...', '.....' ], 'a circle off a corner is cut to the picture';
};

subtest 'the whole picture out and in' => sub {
	plan tests => 7;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 2, height => 2);
	my $bytes = "\xff\x00\x00\xff" . "\x00\xff\x00\xff" . "\x00\x00\xff\x7f" . "\x01\x02\x03\x00";
	is $pixels->load($bytes), $pixels, 'load returns the object';
	is_deeply picture($pixels), [ 'ff0000 00ff00', '0000ff 010203' ], 'four bytes to a pixel, the fourth ignored';
	is $pixels->bytes, $bytes, 'and bytes gives back what was loaded';
	$pixels->set(0, 0, 0);
	is substr($bytes, 0, 1), "\xff", 'drawing after a load leaves the string that was loaded alone';
	ok !eval { $pixels->load(substr $bytes, 1); 1 }, 'a string too short dies';
	like $@, qr/\APixels: load needs 16 bytes and was given 15\n\z/, 'saying how many it needs';
	ok !eval { $pixels->load(undef); 1 }, 'and so does none';
};

subtest 'drawn in every colour' => sub {
	plan tests => 9;
	my $screen = screen();
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 3, height => 2);
	$pixels->set(0, 0, 0xff0000)->set(0, 1, 0x0000ff)->set(1, 0, 0xff0000)->set(1, 1, 0x0000ff)->set(2, 0, 0x00ff00)->set(2, 1, 0x00ff00);
	is shown($pixels->changes($screen)),
		'ESC[1;1H' . 'ESC[48;2;0;0;255;38;2;255;0;0m▀' . '▀' . 'ESC[48;2;0;255;0m ' . 'ESC[0m',
		'a half block over a ground, a colour said once, and a space where the two are the same';
	is $pixels->changes($screen), '', 'nothing changed is nothing to draw';
	$pixels->set(2, 0, 0xffffff);
	is shown($pixels->changes($screen)), 'ESC[1;3HESC[48;2;0;255;0;38;2;255;255;255m▀ESC[0m',
		'one pixel changed is one character';
	is shown($pixels->redraw->changes($screen)),
		'ESC[1;1HESC[48;2;0;0;255;38;2;255;0;0m▀▀ESC[48;2;0;255;0;38;2;255;255;255m▀ESC[0m',
		'redraw draws it whole again';
	is shown(Game::Terminal::Kit::Pixels->new(width => 1, height => 1)->changes), 'ESC[1;1HESC[48;2;0;0;0m ESC[0m',
		'with no screen it is every colour';

	my $tall = Game::Terminal::Kit::Pixels->new(width => 4, height => 6, row => 5, column => 10);
	$tall->changes($screen);
	$tall->set(1, 2, 0x010101)->set(2, 3, 0x020202)->set(3, 5, 0x030303);
	is shown($tall->changes($screen)),
		'ESC[6;11H' . 'ESC[48;2;0;0;0;38;2;1;1;1m▀' . 'ESC[48;2;2;2;2;38;2;0;0;0m▀' . 'ESC[0m'
		. 'ESC[7;13H' . 'ESC[48;2;3;3;3;38;2;0;0;0m▀' . 'ESC[0m',
		'only the rows that changed, each from its first changed pixel to its last, where the picture is';

	my $odd = Game::Terminal::Kit::Pixels->new(width => 1, height => 3);
	$odd->clear(0xffffff);
	is shown($odd->changes($screen)),
		'ESC[1;1HESC[48;2;255;255;255m ESC[0m' . 'ESC[2;1HESC[48;2;0;0;0;38;2;255;255;255m▀ESC[0m',
		'the last row of an odd height has black below it';
	$odd->set(0, 2, 0);
	is shown($odd->changes($screen)), 'ESC[2;1HESC[48;2;0;0;0m ESC[0m', 'and changes like any other';

	my $many = Game::Terminal::Kit::Pixels->new(width => 100, height => 200);
	$many->load(join '', map { pack 'N', $_ << 8 } 1 .. 20000);
	$many->changes($screen);
	ok keys %{ $many->codes } <= 20000, 'the colours kept are not kept for ever';
};

subtest 'drawn in fewer colours' => sub {
	plan tests => 8;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 4, height => 2);
	$pixels->set(1, 0, 0xffffff)->set(2, 1, 0xffffff)->set(3, 0, 0xffffff)->set(3, 1, 0xffffff);
	is shown($pixels->changes(screen(depth => 8))),
		'ESC[1;1H' . 'ESC[48;5;16m ' . 'ESC[38;5;231m▀' . 'ESC[48;5;231;38;5;16m▀' . ' ' . 'ESC[0m',
		'in 256 each colour is the nearest there is';
	is shown($pixels->changes(screen(colour => 0))), 'ESC[1;1H ▀▄█',
		'with no colour a character is the halves that are lit, and it is drawn whole again';
	is shown($pixels->redraw->changes(screen(depth => 0))), 'ESC[1;1H ▀▄█', 'a depth of none is the same';
	is shown($pixels->changes(screen(ascii => 1))), q{ESC[1;1H '.:}, 'and in ASCII it is four marks';
	is $pixels->changes(screen(ascii => 1)), '', 'which are not drawn again until something changes';

	$pixels->clear->set(0, 0, 0x3f3f3f)->set(1, 0, 0x404040)->set(2, 0, 0x00ff00)->set(3, 0, 0x0000ff);
	is shown($pixels->changes(screen(colour => 0))), 'ESC[1;1H ▀▀ ', 'a pixel is lit from the threshold up, green counting for more than blue';
	$pixels->threshold(16);
	is shown($pixels->redraw->changes(screen(colour => 0))), 'ESC[1;1H▀▀▀▀', 'and the threshold can be lowered';
	is shown($pixels->changes(screen())), 'ESC[1;1HESC[48;2;0;0;0;38;2;63;63;63m▀ESC[38;2;64;64;64m▀ESC[38;2;0;255;0m▀ESC[38;2;0;0;255m▀ESC[0m',
		'going back to colour draws it whole';
};

subtest 'the pointer' => sub {
	plan tests => 9;
	my $pixels = Game::Terminal::Kit::Pixels->new(width => 10, height => 6, row => 3, column => 5);
	is_deeply [ $pixels->pixel_at(5, 3) ], [ 0, 0 ], 'the top left character is the top left pixel';
	is_deeply [ $pixels->pixel_at(14, 5) ], [ 9, 4 ], 'the bottom right character is the upper of its two';
	is_deeply [ $pixels->pixel_at(4, 3) ], [], 'a column before the picture is nowhere';
	is_deeply [ $pixels->pixel_at(15, 3) ], [], 'so is one after';
	is_deeply [ $pixels->pixel_at(5, 2) ], [], 'and a row above';
	is_deeply [ $pixels->pixel_at(5, 6) ], [], 'and below';
	is_deeply [ $pixels->pixel_at(undef, 3) ], [], 'and no place at all';
	my $odd = Game::Terminal::Kit::Pixels->new(width => 2, height => 3);
	is_deeply [ $odd->pixel_at(2, 2) ], [ 1, 2 ], 'the last row of an odd height is there';
	is_deeply [ $odd->pixel_at(2, 3) ], [], 'and the one after it is not';
};

done_testing;
