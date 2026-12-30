package Net::Async::Zitadel::Error;

# ABSTRACT: Structured exception base class for Net::Async::Zitadel

use Moo;

# namespace::clean must NOT be used here: it would strip the overload
# operator stub installed by 'use overload' below.
use overload '""' => sub { $_[0]->message }, fallback => 1;

our $VERSION = '0.002';


has message => (
    is       => 'ro',
    required => 1,
);

# Concrete subclasses live one-per-file (Error/Validation.pm, Error/Network.pm,
# Error/API.pm). Load them here so `use Net::Async::Zitadel::Error` still pulls
# in the whole family — callers only ever `use` this module, then reference
# ::Validation / ::Network / ::API. Required at runtime, after the base class is
# defined, so each subclass's `extends 'Net::Async::Zitadel::Error'` resolves.
require Net::Async::Zitadel::Error::Validation;
require Net::Async::Zitadel::Error::Network;
require Net::Async::Zitadel::Error::API;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Net::Async::Zitadel::Error - Structured exception base class for Net::Async::Zitadel

=head1 VERSION

version 0.002

=head1 SYNOPSIS

    use Net::Async::Zitadel::Error;

    $z->oidc->verify_token_f($jwt)->then(sub {
        my ($claims) = @_;
        ...
    })->catch(sub {
        my ($err) = @_;
        if (ref $err && $err->isa('Net::Async::Zitadel::Error::API')) {
            warn "API error (HTTP " . $err->http_status . "): $err";
        }
        elsif (ref $err && $err->isa('Net::Async::Zitadel::Error::Validation')) {
            warn "Bad argument: $err";
        }
        else {
            Future->fail($err);
        }
    });

=head1 DESCRIPTION

C<Net::Async::Zitadel::Error> is the exception base class. Loading it also loads
its three concrete subclasses, each of which C<extends> this class and inherits
the stringification overload:

=over 4

=item L<Net::Async::Zitadel::Error::Validation>

Missing/invalid arguments, empty issuer/base_url.

=item L<Net::Async::Zitadel::Error::Network>

A request that never reached a server (refused, timeout, TLS), and a discovery
document or JWKS that cannot be fetched.

=item L<Net::Async::Zitadel::Error::API>

An answer that was not successful from the Management API or from the C<token>,
C<introspect> and C<userinfo> endpoints, and a response body that is not JSON.
Carries C<http_status> and C<api_message>.

=back

All classes stringify to C<message> for backward compatibility.

=head2 message

Human-readable error description. The object stringifies to this value,
so C<eval>/C<$@>/C<Future> failure string-matching patterns continue to work.

=head1 SEE ALSO

L<Net::Async::Zitadel>, L<Net::Async::Zitadel::OIDC>, L<Net::Async::Zitadel::Management>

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
