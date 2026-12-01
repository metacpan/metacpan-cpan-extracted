package Kubernetes::REST::HTTPResponse;
our $VERSION = '1.113';
# ABSTRACT: HTTP response object
use Moo;
use Types::Standard qw/Str Int HashRef ArrayRef/;


has content => (is => 'ro', isa => Str);


has status => (is => 'ro', isa => Int);


# The response headers, keyed by lowercased name, each an arrayref of that
# header's values in the order they came - a repeated Warning header gives
# several (karr k79). Optional: a backend that does not fill it gives none.
has headers => (is => 'ro', isa => HashRef[ArrayRef[Str]], default => sub { {} });


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Kubernetes::REST::HTTPResponse - HTTP response object

=head1 VERSION

version 1.113

=head1 SYNOPSIS

    use Kubernetes::REST::HTTPResponse;

    my $res = Kubernetes::REST::HTTPResponse->new(
        status => 200,
        content => '{"items":[]}',
    );

=head1 DESCRIPTION

Internal HTTP response object used by L<Kubernetes::REST>.

=head2 content

The response body content, as bytes: an IO backend must undo
C<Content-Encoding> (e.g. gzip) but leave the charset alone, and never decode
it itself. See L<Kubernetes::REST::Role::IO/Encoding contract>.

=head2 status

The HTTP status code (e.g., 200, 404, 500). C<599> is the exception: it is
not a status of the API server but how an IO backend reports a transport
failure, with the error message as C<content>. See
L<Kubernetes::REST::Role::IO/Error contract>.

=head2 headers

The response headers: a hashref keyed by lowercased header name, each value an
arrayref of that header's values in the order they came, so a repeated
C<Warning> header gives several. Values are bytes, like L</content>. Defaults
to C<{}>.

Optional for an IO backend, but without it the client sees no C<Warning>
headers and L<Kubernetes::REST/on_warning> is never called. See
L<Kubernetes::REST::Role::IO/Response headers>.

=head1 SEE ALSO

=over

=item * L<Kubernetes::REST> - Main API client

=item * L<Kubernetes::REST::HTTPRequest> - Request object

=item * L<Kubernetes::REST::Role::IO> - IO interface

=back

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/pplu/kubernetes-rest/issues>.

=head2 IRC

Join C<#kubernetes> on C<irc.perl.org> or message Getty directly.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHORS

=over 4

=item *

Torsten Raudssus <getty@cpan.org>

=item *

Jose Luis Martinez Torres <jlmartin@cpan.org>

=back

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2019-2026 by Jose Luis Martinez Torres <jlmartin@cpan.org>.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

L<https://raudssus.de/>

=cut
