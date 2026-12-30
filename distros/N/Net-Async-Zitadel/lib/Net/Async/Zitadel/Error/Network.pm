package Net::Async::Zitadel::Error::Network;

# ABSTRACT: Raised when an HTTP request fails at the transport level

our $VERSION = '0.002';

use Moo;
extends 'Net::Async::Zitadel::Error';
use namespace::clean;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::Error::Network - Raised when an HTTP request fails at the transport level

=head1 VERSION

version 0.002

=head1 DESCRIPTION

Subclass of L<Net::Async::Zitadel::Error>. The failure of a L<Future> when a
request never reached a server: the connection was refused, the name did not
resolve, the TLS handshake failed or the request timed out, and when the answer
was cut short. A discovery document or a JWKS that cannot be fetched is
reported this way as well.
Inherits the C<message> attribute and stringification overload from the base
class.

=head1 SEE ALSO

L<Net::Async::Zitadel::Error>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-net-async-zitadel/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
