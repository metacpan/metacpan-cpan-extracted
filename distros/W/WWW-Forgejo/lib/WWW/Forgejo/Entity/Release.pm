# ABSTRACT: Forgejo Release Entity
# PODNAME: WWW::Forgejo::Entity::Release

use strict;
use warnings;

package WWW::Forgejo::Entity::Release;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id { shift->data->{id} }
sub tag_name { shift->data->{tag_name} }
sub name { shift->data->{name} }
sub body { shift->data->{body} }
sub target_commitish { shift->data->{target_commitish} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::Release - Forgejo Release Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $release = $repo->releases->get_by_tag('v1.0.0');
    print $release->name, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a release as returned by
L<WWW::Forgejo::API::Repo::Releases>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the release data.

=head2 tag_name

The C<tag_name> field of the release data.

=head2 name

The C<name> field of the release data.

=head2 body

The C<body> field of the release data.

=head2 target_commitish

The C<target_commitish> field of the release data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::Releases>, L<WWW::Forgejo::Entity>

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
