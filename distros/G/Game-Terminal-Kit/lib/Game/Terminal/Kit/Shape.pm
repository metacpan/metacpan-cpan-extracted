package Game::Terminal::Kit::Shape;

use 5.014;
use strict;
use warnings;

our $VERSION = '0.06';

sub line {
	my ($x, $y, $to_x, $to_y) = map { int $_ } @_;
	my ($across, $down) = (abs($to_x - $x), abs($to_y - $y));
	my ($step_x, $step_y) = ($x < $to_x ? 1 : -1, $y < $to_y ? 1 : -1);
	my $error = $across - $down;
	my @points;
	while (1) {
		push @points, [ $x, $y ];
		last if $x == $to_x && $y == $to_y;
		my $twice = 2 * $error;
		if ($twice > -$down) {
			$error -= $down;
			$x += $step_x;
		}
		if ($twice < $across) {
			$error += $across;
			$y += $step_y;
		}
	}
	return @points;
}

sub rect {
	my ($x, $y, $width, $height) = map { int $_ } @_;
	my @points;
	for my $row ($y .. $y + $height - 1) {
		push @points, map { [ $_, $row ] } $x .. $x + $width - 1;
	}
	return @points;
}

sub outline {
	my ($x, $y, $width, $height) = map { int $_ } @_;
	return () if $width < 1 || $height < 1;
	my ($right, $bottom) = ($x + $width - 1, $y + $height - 1);
	my @points = map { [ $_, $y ] } $x .. $right;
	for my $row ($y + 1 .. $bottom - 1) {
		push @points, [ $x, $row ];
		push @points, [ $right, $row ] if $right > $x;
	}
	push @points, map { [ $_, $bottom ] } $x .. $right if $bottom > $y;
	return @points;
}

sub disc {
	my ($x, $y, $radius) = map { int $_ } @_;
	return () if $radius < 0;
	my $reach = $radius * $radius + $radius;
	my @points;
	for my $down (-$radius .. $radius) {
		my $half = int sqrt($reach - $down * $down);
		push @points, map { [ $_, $y + $down ] } $x - $half .. $x + $half;
	}
	return @points;
}

sub ring {
	my ($x, $y, $radius) = map { int $_ } @_;
	return () if $radius < 0;
	my $reach = $radius * $radius + $radius;
	my @points;
	for my $down (-$radius .. $radius) {
		my $half = int sqrt($reach - $down * $down);
		my $after = abs($down) == $radius ? -1 : int sqrt($reach - (abs($down) + 1) ** 2);
		my $inner = $after + 1 < $half ? $after + 1 : $half;
		push @points, map { [ $x - $_, $y + $down ] } reverse $inner .. $half;
		push @points, map { [ $x + $_, $y + $down ] } grep { $_ > 0 } $inner .. $half;
	}
	return @points;
}

1;

__END__

=head1 NAME

Game::Terminal::Kit::Shape - the points a shape covers

=head1 VERSION

Version 0.06

=head1 SYNOPSIS

    use Game::Terminal::Kit::Shape;

    for my $point (Game::Terminal::Kit::Shape::line($was_x, $was_y, $x, $y)) {
        for my $under (Game::Terminal::Kit::Shape::disc(@{$point}, $brush)) {
            $world->put(@{$under}, $what);
        }
    }

=head1 DESCRIPTION

Functions that answer with the whole points of a shape, each a reference to
an array of x and y. They draw nothing and know of no grid, so the same
points serve a board of characters, a L<Game::Terminal::Kit::Pixels> or a
game's own world.

A pointer that is dragged quickly is reported a few times a second and far
apart. L</line> from the last place to this one, with a L</disc> at each
point, is a stroke with no gaps in it.

Every argument is cut to a whole number. A point may be off any grid there
is, and it is for the caller to leave those out.

=head1 FUNCTIONS

Not exported. Call them by their full names.

=head2 line

    my @points = Game::Terminal::Kit::Shape::line($x, $y, $to_x, $to_y);

The points from one place to another, both ends included, in order from the
first. One point when the two are the same.

=head2 rect

    my @points = Game::Terminal::Kit::Shape::rect($x, $y, $width, $height);

Every point of a filled rectangle whose top left corner is at x and y, a row
at a time.

=head2 outline

    my @points = Game::Terminal::Kit::Shape::outline($x, $y, $width, $height);

The edge of the same rectangle and nothing inside it, no point twice.

=head2 disc

    my @points = Game::Terminal::Kit::Shape::disc($x, $y, $radius);

Every point of a filled circle about x and y, 2 * radius + 1 across. A radius
of 0 is the one point and a radius of 1 is a square of nine.

=head2 ring

    my @points = Game::Terminal::Kit::Shape::ring($x, $y, $radius);

The edge of the same circle and nothing inside it, no point twice.

=head1 SEE ALSO

L<Game::Terminal::Kit>, L<Game::Terminal::Kit::Pixels>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
