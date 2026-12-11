package Steriol::Decoder::XS;

use v5.36;
use strict;
use warnings;
use Steriol::Decoder::PP;
use Steriol::XS;

our $VERSION = '0.002';
our @ISA = ('Steriol::Decoder::PP');
$Carp::Internal{ +__PACKAGE__ }++;

# The options as the C code reads them, kept in the object; decode and
# _decode are in XS.xs, and hand anything they do not do themselves to
# the reference code.
sub new ($class, $opt = undef) {
    my $self = Steriol::Decoder::PP::new($class, $opt);
    $self->{_xs} = Steriol::XS::_dec_opts($self);
    return $self;
}

1;

__END__

=encoding utf8

=head1 NAME

Steriol::Decoder::XS - the XS backend of the Steriol decoder

=head1 SYNOPSIS

    use Steriol::Decoder;    # uses this backend when it is built

=head1 DESCRIPTION

The C backend behind L<Steriol::Decoder>. Its interface and results are
those of L<Steriol::Decoder::PP>, the reference implementation: the same
data, the same errors at the same offsets. The C code reads the Perl and
the rud1 pages itself, errors included, and runs each C<THAW> once; it
calls into Perl only where Perl does the work (C<THAW>, regexps,
v-strings, numbers beyond 64 bits, exact numbers and states, Carp for
the messages). What goes to the reference code is decided from the
header, before anything is read: a third-party plugin's page, a header
it does not know, a Sereal document of protocol 1 (whose offsets count
from the document's start), and the C<incremental> option. Sereal
documents of protocols 2 to 7 it reads itself.

=head1 METHODS

=head2 new, decode

See L<Steriol::Decoder>.

=head1 SEE ALSO

L<Steriol::Decoder>, L<Steriol::XS>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
