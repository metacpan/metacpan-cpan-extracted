package Steriol::Packed;

use v5.36;
use strict;
use warnings;
use Carp ();

our $VERSION = '0.002';

# Element type => [pack format, byte size, minimum, maximum] (integers).
our %TYPES = (
    u8  => [ 'C',  1, 0, 255 ],
    i8  => [ 'c',  1, -128, 127 ],
    u16 => [ 'S<', 2, 0, 65535 ],
    i16 => [ 's<', 2, -32768, 32767 ],
    u32 => [ 'L<', 4, 0, 4294967295 ],
    i32 => [ 'l<', 4, -2147483648, 2147483647 ],
    u64 => [ 'Q<', 8, 0, 18446744073709551615 ],
    i64 => [ 'q<', 8, -9223372036854775808, 9223372036854775807 ],
    f32 => [ 'f<', 4 ],
    f64 => [ 'd<', 8 ],
);

sub _type ($t) {
    return $TYPES{ $t // '' }
        // Carp::croak("Steriol::Packed: unknown element type '" . ($t // 'undef') . "' (one of "
            . join(', ', sort keys %TYPES) . ')');
}

sub new ($class, $type, @values) {
    my $ty = _type($type);
    my ($fmt, $size, $min, $max) = @$ty;
    for my $i (0 .. $#values) {
        my $v = $values[$i];
        Carp::croak("Steriol::Packed: element $i is undef") unless defined $v;
        if (defined $min) {
            Carp::croak("Steriol::Packed: element $i ('$v') is not an integer in the range of $type")
                unless $v =~ /\A-?[0-9]+\z/ && $v >= $min && $v <= $max;
        }
        elsif ($v == $v) {    # not NaN: must survive the round trip
            my $back = unpack($fmt, pack($fmt, $v));
            Carp::croak("Steriol::Packed: element $i ($v) is not exactly representable as $type")
                unless $back == $v;
        }
    }
    my $bytes = pack("($fmt)*", @values);
    return bless { type => $type, count => scalar(@values), bytes => $bytes }, $class;
}

sub from_bytes ($class, $type, $bytes) {
    my $ty = _type($type);
    Carp::croak('Steriol::Packed: the bytes must be a byte string, not characters above 0xFF')
        unless utf8::downgrade($bytes, 1);
    Carp::croak("Steriol::Packed: " . length($bytes) . " bytes are no whole number of $type elements")
        if length($bytes) % $ty->[1];
    return bless { type => $type, count => length($bytes) / $ty->[1], bytes => $bytes }, $class;
}

sub type  ($self) { $self->{type} }
sub count ($self) { $self->{count} }
sub bytes ($self) { $self->{bytes} }

sub list ($self) {
    my $fmt = $TYPES{ $self->{type} }[0];
    return unpack("($fmt)*", $self->{bytes});
}

sub element_size ($self) { $TYPES{ $self->{type} }[1] }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Packed - a packed array of fixed-size numbers, the value of C<array.packed>

=head1 SYNOPSIS

    use Steriol::Packed;

    my $p = Steriol::Packed->new(u16 => 1, 2, 65535);
    say $p->type;             # u16
    say $p->count;            # 3
    say length $p->bytes;     # 6
    say join ',', $p->list;   # 1,2,65535

    my $q = Steriol::Packed->from_bytes(f64 => $raw_bytes);

=head1 DESCRIPTION

A C<Steriol::Packed> holds a run of numbers of one machine type as their
little-endian bytes: the compact way to send a long numeric vector. The
element types are C<u8>, C<i8>, C<u16>, C<i16>, C<u32>, C<i32>, C<u64>,
C<i64> (two's complement integers) and C<f32>, C<f64> (IEEE 754 binary32
and binary64).

L</new> refuses a value that the element type cannot hold exactly: an
integer out of range, a fraction for an integer type, or a number that
C<f32> would round. Float elements are raw IEEE data, so infinities and
NaN are allowed in them (unlike C<DOUBLE> on the rud1 page, see
L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">).

=head1 METHODS

=head2 new

    Steriol::Packed->new($type, @values)

=head2 from_bytes

    Steriol::Packed->from_bytes($type, $bytes)

Takes the little-endian bytes as they are; croaks when their length is no
multiple of the element size.

=head2 type

The element type name.

=head2 count

The number of elements.

=head2 bytes

The little-endian bytes.

=head2 list

The elements as Perl numbers.

=head2 element_size

The size of one element in bytes.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
