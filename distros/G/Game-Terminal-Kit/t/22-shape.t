#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Game::Terminal::Kit::Shape;

sub spots {
	return join ' ', map { "$_->[0],$_->[1]" } @_;
}

sub drawn {
	my ($size, @points) = @_;
	my @rows = map { [ ('.') x $size ] } 1 .. $size;
	$rows[ $_->[1] ][ $_->[0] ] = '#' for @points;
	return [ map { join '', @{$_} } @rows ];
}

sub once {
	my %seen;
	return !grep { $seen{"$_->[0],$_->[1]"}++ } @_;
}

subtest 'a line' => sub {
	plan tests => 9;
	is spots(Game::Terminal::Kit::Shape::line(2, 3, 2, 3)), '2,3', 'from a place to itself is the place';
	is spots(Game::Terminal::Kit::Shape::line(0, 0, 3, 0)), '0,0 1,0 2,0 3,0', 'along a row';
	is spots(Game::Terminal::Kit::Shape::line(3, 0, 0, 0)), '3,0 2,0 1,0 0,0', 'and back, from the first place';
	is spots(Game::Terminal::Kit::Shape::line(1, 1, 1, -1)), '1,1 1,0 1,-1', 'up a column and off the top';
	is spots(Game::Terminal::Kit::Shape::line(0, 0, 3, 3)), '0,0 1,1 2,2 3,3', 'a diagonal';
	is spots(Game::Terminal::Kit::Shape::line(0, 0, 4, 2)), '0,0 1,0 2,1 3,1 4,2', 'a shallow slope';
	is spots(Game::Terminal::Kit::Shape::line(0, 0, -2, 4)), '0,0 0,1 -1,2 -1,3 -2,4', 'a steep one to the left';
	is spots(Game::Terminal::Kit::Shape::line(0.9, 0.2, 2.7, 0)), '0,0 1,0 2,0', 'fractions are cut off';
	my @long = Game::Terminal::Kit::Shape::line(-7, 11, 23, -5);
	my @gaps = grep {
		abs($long[$_][0] - $long[ $_ - 1 ][0]) > 1 || abs($long[$_][1] - $long[ $_ - 1 ][1]) > 1
	} 1 .. $#long;
	is scalar(@gaps), 0, 'each point of a long line touches the one before';
};

subtest 'a rectangle and its edge' => sub {
	plan tests => 9;
	is spots(Game::Terminal::Kit::Shape::rect(1, 2, 3, 2)), '1,2 2,2 3,2 1,3 2,3 3,3', 'filled, a row at a time';
	is spots(Game::Terminal::Kit::Shape::rect(1, 2, 0, 2)), '', 'no width is no points';
	is spots(Game::Terminal::Kit::Shape::rect(1, 2, 2, 0)), '', 'nor is no height';
	is_deeply drawn(5, Game::Terminal::Kit::Shape::outline(1, 1, 4, 3)),
		[ '.....', '.####', '.#..#', '.####', '.....' ], 'the edge alone';
	ok once(Game::Terminal::Kit::Shape::outline(1, 1, 4, 3)), 'with no point twice';
	is spots(Game::Terminal::Kit::Shape::outline(2, 2, 1, 1)), '2,2', 'the edge of one point is the point';
	is spots(Game::Terminal::Kit::Shape::outline(0, 0, 3, 1)), '0,0 1,0 2,0', 'the edge of a row is the row';
	is spots(Game::Terminal::Kit::Shape::outline(0, 0, 1, 3)), '0,0 0,1 0,2', 'the edge of a column is the column';
	is spots(Game::Terminal::Kit::Shape::outline(0, 0, 0, 3)), '', 'and of nothing is nothing';
};

subtest 'a circle and its edge' => sub {
	plan tests => 6 + 2 * 9;
	is spots(Game::Terminal::Kit::Shape::disc(4, 5, 0)), '4,5', 'a radius of none is the point';
	is spots(Game::Terminal::Kit::Shape::disc(1, 1, 1)), '0,0 1,0 2,0 0,1 1,1 2,1 0,2 1,2 2,2', 'a radius of one is a square of nine';
	is spots(Game::Terminal::Kit::Shape::disc(1, 1, -1)), '', 'less than none is nothing';
	is_deeply drawn(7, Game::Terminal::Kit::Shape::disc(3, 3, 3)), [
		'..###..', '.#####.', '#######', '#######', '#######', '.#####.', '..###..',
	], 'a radius of three is round';
	is_deeply drawn(7, Game::Terminal::Kit::Shape::ring(3, 3, 3)), [
		'..###..', '.#...#.', '#.....#', '#.....#', '#.....#', '.#...#.', '..###..',
	], 'and its edge is the outside of it';
	is spots(Game::Terminal::Kit::Shape::ring(4, 5, 0)), '4,5', 'the edge of a point is the point';
	for my $radius (1 .. 9) {
		my %inside = map { ("$_->[0],$_->[1]" => 1) } Game::Terminal::Kit::Shape::disc(0, 0, $radius);
		my @edge = sort grep {
			my ($x, $y) = split /,/;
			grep { !$inside{$_} } ($x - 1) . ",$y", ($x + 1) . ",$y", "$x," . ($y - 1), "$x," . ($y + 1);
		} keys %inside;
		my @ring = Game::Terminal::Kit::Shape::ring(0, 0, $radius);
		is_deeply [ sort map { "$_->[0],$_->[1]" } @ring ], \@edge,
			"the edge at $radius is every point of the circle beside one that is not";
		ok once(@ring), "with no point twice at $radius";
	}
};

done_testing;
