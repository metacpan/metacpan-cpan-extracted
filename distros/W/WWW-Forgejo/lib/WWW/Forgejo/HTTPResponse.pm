package WWW::Forgejo::HTTPResponse;

# ABSTRACT: HTTP response object for Forgejo API

use Moo;
use namespace::clean;

our $VERSION = '0.001';


has status => (is => 'ro', required => 1);


has content => (is => 'ro', default => '');


has headers => (
    is      => 'ro',
    coerce  => sub {
        my $h = shift;
        return {} unless defined $h;
        return { map { lc($_) => $h->{$_} } keys %$h };
    },
    default => sub { {} },
);



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::HTTPResponse - HTTP response object for Forgejo API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use WWW::Forgejo::HTTPResponse;

    my $res = WWW::Forgejo::HTTPResponse->new(
        status  => 200,
        content => '{"ok":true}',
        headers => { 'X-Total-Count' => 42 },
    );

    my $total = $res->headers->{'x-total-count'};

=head1 DESCRIPTION

Transport-independent HTTP response object. Returned by L<WWW::Forgejo::Role::IO>
backends and processed by L<WWW::Forgejo::Role::HTTP>.

=head2 status

The HTTP status code (e.g., 200, 404, 500).

=head2 content

The response body: its bytes, with a C<Content-Encoding> such as gzip undone,
but not decoded from its charset. L<WWW::Forgejo::Role::HTTP/_parse_response>
decides which bodies are JSON or text; a backend that hands on text it already
decoded to characters is tolerated there.

=head2 headers

The response headers as a hashref. Keys are always lower-cased at
construction, so a header passed as C<X-Total-Count> is retrieved via
C<< $res->headers->{'x-total-count'} >>; values are preserved as-is.
Defaults to an empty hashref when omitted.

=head1 SEE ALSO

L<WWW::Forgejo::HTTPRequest>, L<WWW::Forgejo::Role::IO>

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
