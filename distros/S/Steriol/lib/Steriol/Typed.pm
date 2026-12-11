package Steriol::Typed;

use v5.36;
use strict;
use warnings;
use Carp ();

our $VERSION = '0.002';

sub new ($class, $type, $value) {
    Carp::croak('Steriol::Typed: the type name is a non-empty string')
        unless defined $type && !ref $type && length $type;
    return bless { type => $type, value => $value }, $class;
}

sub type  ($self) { $self->{type} }
sub value ($self) { $self->{value} }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Typed - a rud1 value with its type, the value of C<rud1.typed>

=head1 SYNOPSIS

    use Steriol::Typed;
    use Math::BigRat;

    my $t = Steriol::Typed->new(f64 => Math::BigRat->new('1/10'));
    say $t->type;     # f64
    say $t->value;    # 1/10

=head1 DESCRIPTION

rud1 gives some values a type that the plain value does not show: an
C<f64> (carried as its exact rational, so nothing is rounded on the way),
a C<u64>, an amount in C<ccy_EUR>. A C<Steriol::Typed> carries the type
name and the value together. Steriol does not interpret the type name.

=head1 METHODS

=head2 new

    Steriol::Typed->new($type_name, $value)

=head2 type

The type name, a string.

=head2 value

The value, any Steriol value.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">, L<rud1|https://rud1-lang.org>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
