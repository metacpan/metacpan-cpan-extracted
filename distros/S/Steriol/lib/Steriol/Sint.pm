package Steriol::Sint;

use v5.36;
use strict;
use warnings;
use Carp ();
use Scalar::Util ();

our $VERSION = '0.002';

use overload
    '""'     => sub ($self, @) { '' . $$self },
    '0+'     => sub ($self, @) { $$self },
    'bool'   => sub ($self, @) { !!$$self },
    '<=>'    => sub ($x, $y, $swap) { my $c = (ref $x ? $$x : $x) <=> (ref $y && ref $y eq __PACKAGE__ ? $$y : $y); $swap ? -$c : $c },
    'cmp'    => sub ($x, $y, $swap) { my $c = "$x" cmp "$y"; $swap ? -$c : $c },
    fallback => 1;

sub new ($class, $value) {
    my $ok = defined $value && (
        ref $value
            ? Scalar::Util::blessed($value) && $value->isa('Math::BigInt') && !$value->isa('Math::BigFloat')
              && $value->is_int
            : $value =~ /\A-?[0-9]+\z/);
    Carp::croak('Steriol::Sint: the value is an integer (a native one or a Math::BigInt)') unless $ok;
    $value = 0 + $value if !ref $value && $value >= -9223372036854775808 && $value <= 18446744073709551615
        && "$value" eq '' . (0 + $value);
    return bless \$value, $class;
}

sub value ($self) { $$self }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Sint - a rud1 signed integer, the value of C<sint>

=head1 SYNOPSIS

    use Steriol::Sint;

    my $s = Steriol::Sint->new(5);
    say $s;              # 5
    say $s->value + 1;   # 6

    # On the rud1 page a ZIGZAG integer decodes as a Steriol::Sint, and a
    # Steriol::Sint encodes as ZIGZAG, so the type survives a round trip:
    my $doc  = Steriol::Encoder->new({ plugin => 'rud1' })->encode([ $s, 5 ]);
    my $back = Steriol::Decoder->new->decode($doc);   # [ Steriol::Sint 5, 5 ]

=head1 DESCRIPTION

On the rud1 page the tag gives an integer its sign
(L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">): POS_n and VARINT are unsigned,
ZIGZAG is signed, whatever its value. A Perl integer has no such type,
so a signed integer from rud1 decodes as a C<Steriol::Sint>: a small
object around the integer (a native integer or a L<Math::BigInt>). It
re-encodes as ZIGZAG, so nothing is lost.

It numifies and stringifies to its value and compares like it, so most
code can use it as a number. Inside a RATIONAL and as an argument of an
exact tree an integer has no rud1 type of its own, and a ZIGZAG there
decodes as a plain integer.

On the Perl page a C<Steriol::Sint> is an ordinary object.

=head1 METHODS

=head2 new

    Steriol::Sint->new($integer)

Croaks unless C<$integer> is an integer: a native one, a string of
digits with an optional minus sign, or a L<Math::BigInt>.

=head2 value

The integer.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">, L<rud1|https://rud1-lang.org>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
