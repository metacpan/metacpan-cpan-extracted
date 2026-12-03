# ABSTRACT: Forgejo Deploy Key Entity
# PODNAME: WWW::Forgejo::Entity::DeployKey

use strict;
use warnings;

package WWW::Forgejo::Entity::DeployKey;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub id { shift->data->{id} }
sub title { shift->data->{title} }
sub key { shift->data->{key} }
sub read_only { shift->data->{read_only} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::DeployKey - Forgejo Deploy Key Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $key = $repo->keys->get(1);
    print $key->title, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a deploy key as returned by
L<WWW::Forgejo::API::Repo::Keys>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 id

The C<id> field of the deploy key data.

=head2 title

The C<title> field of the deploy key data.

=head2 key

The C<key> field of the deploy key data.

=head2 read_only

The C<read_only> field of the deploy key data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::Keys>, L<WWW::Forgejo::Entity>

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
