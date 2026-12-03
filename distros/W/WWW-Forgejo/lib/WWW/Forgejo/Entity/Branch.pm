# ABSTRACT: Forgejo Branch Entity
# PODNAME: WWW::Forgejo::Entity::Branch

use strict;
use warnings;

package WWW::Forgejo::Entity::Branch;

use Moo;
extends 'WWW::Forgejo::Entity';
use JSON::MaybeXS qw(encode_json);
use namespace::clean;

our $VERSION = '0.001';

has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


sub name { shift->data->{name} }
sub commit { shift->data->{commit} }
sub protected { shift->data->{protected} }


sub data_json {
    my ($self) = @_;
    return encode_json($self->data);
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::Branch - Forgejo Branch Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $branch = $repo->branches->get('main');
    print $branch->name, "\n";

=head1 DESCRIPTION

Wraps the decoded JSON object of a branch as returned by
L<WWW::Forgejo::API::Repo::Branches>. The accessors read single fields from
L<data|WWW::Forgejo::Entity/data>, which always holds the complete structure.

Inherits from L<WWW::Forgejo::Entity>.

=head2 owner

Owner (user or organization name) of the repository this object belongs to.
Required.

=head2 repo

Name of the repository this object belongs to. Required.

=head2 name

The C<name> field of the branch data.

=head2 commit

The C<commit> field of the branch data.

=head2 protected

The C<protected> field of the branch data.

=head2 data_json

Returns L<data|WWW::Forgejo::Entity/data> encoded as a JSON string.

=head1 SEE ALSO

L<WWW::Forgejo::API::Repo::Branches>, L<WWW::Forgejo::Entity>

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
