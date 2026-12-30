package Net::Async::Zitadel::Error::API;

# ABSTRACT: Raised when Zitadel answers with an error or no usable body

our $VERSION = '0.002';

use Moo;
extends 'Net::Async::Zitadel::Error';
use namespace::clean;


has http_status => ( is => 'ro' );
has api_message => ( is => 'ro' );

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::Error::API - Raised when Zitadel answers with an error or no usable body

=head1 VERSION

version 0.002

=head1 DESCRIPTION

Subclass of L<Net::Async::Zitadel::Error>. Raised when the Management API or the
C<token>, C<introspect> or C<userinfo> endpoint answers without success, and
when a successful answer has a body that is not JSON. In addition to the
inherited C<message> attribute and stringification overload, it carries
C<http_status> and C<api_message>.

=head2 http_status

The HTTP status line returned by the server, e.g. C<"400 Bad Request">.

=head2 api_message

The reason the server gave, if any: the C<message> field of the JSON error
body of the Management API, the OAuth C<error_description> or C<error> of an
OIDC endpoint, or the start of the body (200 characters, followed by C<...> if
it is longer).

What the client sent in secret is replaced by C<[redacted]>. For a successful
answer that is not JSON it names status, content type and length, never the
body.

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
