package WWW::Forgejo::URL;

# ABSTRACT: Percent-encoding of the parts of a Forgejo API URL
# PODNAME: WWW::Forgejo::URL

use strict;
use warnings;

use Exporter 'import';
use URI::Escape ();

our $VERSION = '0.001';

our @EXPORT_OK = qw( escape_component );


sub escape_component {
    my ($text) = @_;
    return undef unless defined $text;
    return URI::Escape::uri_escape_utf8($text);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::URL - Percent-encoding of the parts of a Forgejo API URL

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use WWW::Forgejo::URL qw( escape_component );

    my $segment = escape_component('Buecher');

=head1 DESCRIPTION

Percent-encoding of the single parts of a Forgejo API URL. Every path segment
and every query key and value of the client goes through
L</escape_component>, so there is one place that decides how a name is
encoded.

Callers pass decoded text: characters, not percent-encoded text. A name is
encoded exactly once - the controllers escape every part of the path they
build, and the request builder passes the finished path on unchanged.

=head2 escape_component

    my $encoded = escape_component('Buecher');

Percent-encodes one part of a URL: a path segment, a query key or a query
value.

The text is encoded as UTF-8 before it is escaped. A character between
U+0080 and U+00FF therefore goes out as the two bytes of its UTF-8 form
(C<%C3%BC> for U+00FC), the same way the JSON body sends it, and a character
above U+00FF is encoded as well instead of making the escaping croak.

=head1 SEE ALSO

L<WWW::Forgejo::Role::HTTP>, L<URI::Escape>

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
