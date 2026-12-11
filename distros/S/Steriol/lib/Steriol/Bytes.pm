package Steriol::Bytes;

use v5.36;
use strict;
use warnings;
use Carp ();

our $VERSION = '0.002';

sub new ($class, $bytes) {
    Carp::croak('Steriol::Bytes: not a byte string (it has characters above 0xFF)')
        unless defined $bytes && !ref $bytes && utf8::downgrade($bytes, 1);
    return bless \$bytes, $class;
}

sub bytes  ($self) { $$self }
sub length ($self) { CORE::length($$self) }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Bytes - a byte string that is not text, for the rud1 page

=head1 SYNOPSIS

    use Steriol::Bytes;

    my $blob = Steriol::Bytes->new($png_data);
    my $doc  = Steriol::Encoder->new({ plugin => 'rud1' })->encode({ icon => $blob });

    my $back = Steriol::Decoder->new->decode($doc);
    say $back->{icon}->length;

=head1 DESCRIPTION

rud1 tells text (C<str>) from bytes; Perl strings do not. On the rud1 page
the encoder writes every Perl string as C<str>, and a byte string must be
wrapped in a C<Steriol::Bytes> to travel as C<bytes>. The decoder gives a
rud1 C<bytes> value back as a C<Steriol::Bytes>, so the difference
survives a round trip.

On the Perl page a C<Steriol::Bytes> is an ordinary object.

=head1 METHODS

=head2 new

    Steriol::Bytes->new($byte_string)

Croaks on characters above 0xFF.

=head2 bytes

The byte string.

=head2 length

Its length in bytes.

=head1 SEE ALSO

L<Steriol>, L<Steriol::Spec/"THE RUD1 PAGE (plugin 1)">.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
