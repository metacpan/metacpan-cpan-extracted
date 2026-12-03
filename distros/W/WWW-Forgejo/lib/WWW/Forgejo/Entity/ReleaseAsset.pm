# ABSTRACT: Forgejo Release Asset Entity
# PODNAME: WWW::Forgejo::Entity::ReleaseAsset

use strict;
use warnings;

package WWW::Forgejo::Entity::ReleaseAsset;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id         { shift->data->{id} }
sub name       { shift->data->{name} }
sub size       { shift->data->{size} }
sub downloads   { shift->data->{download_count} }
sub type { shift->data->{type} }
sub created_at  { shift->data->{created_at} }
sub browser_download_url { shift->data->{browser_download_url} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::ReleaseAsset - Forgejo Release Asset Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $release = $repo->releases->latest;
    for my $asset (@{ $repo->releases->assets($release->id) }) {
        print $asset->name, ' ', $asset->browser_download_url, "\n";
    }

=head1 DESCRIPTION

Wraps the decoded JSON object of a release asset as returned by
L<WWW::Forgejo::API::Repo::Releases>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the release asset data.

=head2 name

The C<name> field of the release asset data.

=head2 size

The C<size> field of the release asset data.

=head2 downloads

The C<download_count> field of the release asset data.

=head2 type

The C<type> field of the release asset data.

=head2 created_at

The C<created_at> field of the release asset data.

=head2 browser_download_url

The C<browser_download_url> field of the release asset data.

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
