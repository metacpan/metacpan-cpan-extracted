package WWW::Forgejo::Role::IO;

# ABSTRACT: Interface role for pluggable HTTP backends

use Moo::Role;
use namespace::clean;

our $VERSION = '0.001';

requires 'call';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Role::IO - Interface role for pluggable HTTP backends

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    package My::AsyncIO;
    use Moo;
    with 'WWW::Forgejo::Role::IO';

    sub call {
        my ($self, $req) = @_;
        # Execute HTTP request, return WWW::Forgejo::HTTPResponse
        ...
    }

=head1 DESCRIPTION

This role defines the interface that HTTP backends must implement.
L<WWW::Forgejo::Role::HTTP> delegates all HTTP communication through this
interface, making it possible to swap out the transport layer.

The default backend is L<WWW::Forgejo::LWPIO> (synchronous, using
L<LWP::UserAgent>). To use an async event loop, implement this role
with e.g. L<Net::Async::HTTP> or L<Mojo::UserAgent>.

=head1 REQUIRED METHODS

=head2 call($req)

Execute an HTTP request. Receives a L<WWW::Forgejo::HTTPRequest> with
C<method>, C<url>, C<headers>, and optionally C<content> already set.

Must return a L<WWW::Forgejo::HTTPResponse> with C<status> and C<content>.
The response C<headers> should be passed along as well:
L<WWW::Forgejo::Role::HTTP/get> reads the C<X-Total-Count> header from them to
decide whether further pages have to be fetched.

=head1 SEE ALSO

L<WWW::Forgejo::LWPIO>, L<WWW::Forgejo::Role::HTTP>

=cut

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-forgejo/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
