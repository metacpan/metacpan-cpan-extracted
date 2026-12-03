package WWW::Forgejo::HTTPRequest;

# ABSTRACT: HTTP request object for Forgejo API

use Moo;
use namespace::clean;

our $VERSION = '0.001';


has method => (is => 'ro', required => 1);


has url => (is => 'ro', required => 1);


has headers => (is => 'ro', default => sub { {} });


has content => (is => 'ro', predicate => 1);



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::HTTPRequest - HTTP request object for Forgejo API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use WWW::Forgejo::HTTPRequest;

    my $req = WWW::Forgejo::HTTPRequest->new(
        method  => 'GET',
        url     => 'https://forgejo.example/api/v1/user',
        headers => { Authorization => 'token token' },
    );

=head1 DESCRIPTION

Transport-independent HTTP request object. Used by L<WWW::Forgejo::Role::HTTP>
to build requests that are then executed by an L<WWW::Forgejo::Role::IO>
backend.

=head2 method

The HTTP method (GET, POST, PUT, PATCH, DELETE).

=head2 url

The complete request URL.

=head2 headers

Hashref of HTTP headers.

=head2 content

The request body content: a JSON string, or the encoded form data of an
upload. Optional; L</has_content> tells whether there is one.

=head2 has_content

    $http_request->content($req->content) if $req->has_content;

True when the request carries a body.

=head1 SEE ALSO

L<WWW::Forgejo::HTTPResponse>, L<WWW::Forgejo::Role::IO>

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
