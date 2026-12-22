package Math::Geometry::HexGrid::Hex;

use 5.014;
use warnings;
use Carp qw(croak);

# Ensure parent module and XS binary are loaded
require Math::Geometry::HexGrid;

our $VERSION = '0.02';

use overload
    '""'     => \&to_string,
    '=='     => \&equals,
    '!='     => sub { !equals(@_) },
    fallback => 1;

sub neighbor {
    my ($self, $dir) = @_;
    croak("neighbor requires a direction index") unless defined $dir;
    my ($c, $r) = Math::Geometry::HexGrid::hex_neighbor($self->col, $self->row, $dir);
    return ref($self)->new($c, $r);
}

sub neighbors {
    my ($self) = @_;
    my @raw = Math::Geometry::HexGrid::hex_neighbors($self->col, $self->row);
    my $class = ref($self);
    return map { $class->new($_->[0], $_->[1]) } @raw;
}

sub ray_to {
    my ($self, $other, $max_len) = @_;
    croak("ray_to called on invalid Math::Geometry::HexGrid::Hex object")
        unless ref($other) && $other->isa('Math::Geometry::HexGrid::Hex');
    $max_len //= 100;
    my @raw = Math::Geometry::HexGrid::hex_collinear_ray($self->col, $self->row, $other->col, $other->row, $max_len);
    my $class = ref($self);
    return map { $class->new($_->[0], $_->[1]) } @raw;
}

1;

=pod

=encoding utf8

=head1 NAME

Math::Geometry::HexGrid::Hex - Immutable odd-r hexagonal coordinate value object

=head1 SYNOPSIS

    use Math::Geometry::HexGrid;
  
    my $h1 = Math::Geometry::HexGrid->hex(4, 4);
    my $h2 = Math::Geometry::HexGrid::Hex->new(6, 4);
  
    say $h1->col;              # 4
    say $h1->row;              # 4
    say $h1->distance_to($h2); # 2
    say "$h1";                 # "4,4"
    my $east = $h1->neighbor(0);

=head1 DESCRIPTION

C<Math::Geometry::HexGrid::Hex> is the object-oriented coordinate value class
for L<Math::Geometry::HexGrid>. See L<Math::Geometry::HexGrid> for full API
documentation and mathematical details.

=head1 SEE ALSO

L<Math::Geometry::HexGrid>

=head1 AUTHOR

Steffen Mueller E<lt>cpan@steffen-mueller.netE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Steffen Mueller

This software is released under the MIT License. See the F<LICENSE> file included
with this distribution for full license details.

=cut

