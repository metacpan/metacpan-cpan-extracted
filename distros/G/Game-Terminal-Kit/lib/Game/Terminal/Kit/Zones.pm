package Game::Terminal::Kit::Zones;

use 5.014;
use strict;
use warnings;

use Object::Proto::Sugar -types;

our $VERSION = '0.06';

has zones => (
	is => 'rw',
	isa => ArrayRef
);

sub BUILD {
	my ($self) = @_;
	$self->zones([]) unless $self->zones;
	return $self;
}

sub add {
	my ($self, $name, $column, $row, $columns, $rows) = @_;
	die "Zones: a zone needs a name\n" unless defined $name && length $name;
	$self->remove($name);
	push @{ $self->zones }, [ $name, $column, $row, $columns // 1, $rows // 1 ];
	return $self;
}

sub remove {
	my ($self, $name) = @_;
	$self->zones([ grep { $_->[0] ne $name } @{ $self->zones } ]);
	return $self;
}

sub clear {
	my ($self) = @_;
	$self->zones([]);
	return $self;
}

sub names {
	my ($self) = @_;
	return map { $_->[0] } @{ $self->zones };
}

sub at {
	my ($self, $column, $row) = @_;
	return () unless defined $column && defined $row;
	for my $zone (reverse @{ $self->zones }) {
		my ($name, $left, $top, $columns, $rows) = @{$zone};
		my ($across, $down) = ($column - $left, $row - $top);
		next if $across < 0 || $down < 0 || $across >= $columns || $down >= $rows;
		return wantarray ? ($name, $across, $down) : $name;
	}
	return ();
}

1;

__END__

=head1 NAME

Game::Terminal::Kit::Zones - what is under the pointer

=head1 VERSION

Version 0.06

=head1 SYNOPSIS

    use Game::Terminal::Kit::Zones;

    my $zones = Game::Terminal::Kit::Zones->new;
    $zones->add(board => 3, 2, 16, 8);
    $zones->add(undo => 22, 2, 6);
    $zones->add(quit => 22, 4, 6);

    if ($key eq 'mouse' && $keys->mouse->{type} eq 'press') {
        my ($name, $across, $down) = $zones->at($keys->mouse->{column}, $keys->mouse->{row});
        if (defined $name && $name eq 'board') {
            choose_square(int($across / 2), $down);
        }
    }

=head1 DESCRIPTION

The parts of a screen that can be clicked, by name. A game says where each
thing it drew is, and asks which of them a click landed on and how far into
it.

A zone is a rectangle of characters: the column and row of its top left
corner, counted from 1 as L<Game::Terminal::Kit::Screen/at> and the mouse of
L<Game::Terminal::Kit::Keys> count them, and how many columns and rows it
covers. Where two overlap, the one added last is on top.

Nothing is drawn and nothing is read. The zones are a list to keep beside
whatever draws the frame.

=head1 ATTRIBUTES

=head2 zones

The zones, an array reference, the first added first.

=head1 METHODS

=head2 add

    $zones->add($name, $column, $row, $columns, $rows);

Adds a zone, or moves the one of that name and puts it on top. The columns
and rows are 1 when left out. Returns the object. It dies without a name.

=head2 remove

    $zones->remove($name);

Takes a zone away. Returns the object.

=head2 clear

Takes every zone away, for a frame laid out afresh. Returns the object.

=head2 names

The names of the zones, the first added first.

=head2 at

    my ($name, $across, $down) = $zones->at($column, $row);
    my $name = $zones->at($column, $row);

The zone on top at that column and row, with how many columns across and
rows down it the place is, both counted from 0. An empty list when no zone is
there. Asked for one value, it answers with the name.

=head1 SEE ALSO

L<Game::Terminal::Kit>, L<Game::Terminal::Kit::Keys>,
L<Game::Terminal::Kit::Screen>.

=head1 AUTHOR

LNATION, C<< <email at lnation.org> >>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
