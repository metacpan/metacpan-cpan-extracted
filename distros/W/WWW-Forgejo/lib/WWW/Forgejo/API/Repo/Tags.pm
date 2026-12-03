# ABSTRACT: Forgejo Repo Tags API
# PODNAME: WWW::Forgejo::API::Repo::Tags

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Tags;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);
has owner  => (is => 'ro', required => 1);
has repo   => (is => 'ro', required => 1);


# /repos/{owner}/{repo}/... of the repository this controller is bound to.
sub _repo_path {
    my ($self, @path) = @_;
    return join '/', '/repos', escape_component($self->owner), escape_component($self->repo), @path;
}

sub _path_for {
    my ($self, @path) = @_;
    return $self->_repo_path('tags', @path);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [@$data];
}


sub get {
    my ($self, $tag_name) = @_;
    return $self->client->get($self->_path_for(escape_component($tag_name)));
}


sub create {
    my ($self, %params) = @_;
    return $self->client->post($self->_path_for, \%params);
}


sub delete {
    my ($self, $tag_name) = @_;
    return $self->client->delete($self->_path_for(escape_component($tag_name)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Tags - Forgejo Repo Tags API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $tags = $repo->tags->list;

    my $tag = $repo->tags->get('v1.0.0');

    $tag = $repo->tags->create(
        tag_name => 'v1.0.0',
        target   => 'main',
        message  => 'Release v1.0.0',
    );

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/tags> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/tags>, which binds it to
that repository; every method then addresses that repository.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $tags = $repo->tags->list;
    my $tags = $repo->tags->list(page => 2, limit => 50);

List the tags of the repository, as plain tag structures in an arrayref. Named
arguments are sent as the query string.

=head2 get

    my $tag = $repo->tags->get($tag_name);

Get a specific tag by name.

=head2 create

    my $tag = $repo->tags->create(tag_name => 'v1.0.0', target => 'main');

Create a tag; the API requires C<tag_name>. The named arguments are sent as the
JSON body.

=head2 delete

    $repo->tags->delete($tag_name);

Delete a tag.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo>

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
