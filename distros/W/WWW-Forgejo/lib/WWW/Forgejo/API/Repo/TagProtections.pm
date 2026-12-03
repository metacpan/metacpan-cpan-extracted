# ABSTRACT: Forgejo Repo Tag Protections API
# PODNAME: WWW::Forgejo::API::Repo::TagProtections

use strict;
use warnings;

package WWW::Forgejo::API::Repo::TagProtections;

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
    return $self->_repo_path('tag_protections', @path);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [@$data];
}


sub get {
    my ($self, $id) = @_;
    return $self->client->get($self->_path_for(escape_component($id)));
}


sub create {
    my ($self, %params) = @_;
    return $self->client->post($self->_path_for, \%params);
}


sub edit {
    my ($self, $id, %params) = @_;
    return $self->client->patch($self->_path_for(escape_component($id)), \%params);
}


sub update { shift->edit(@_) }


sub delete {
    my ($self, $id) = @_;
    return $self->client->delete($self->_path_for(escape_component($id)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::TagProtections - Forgejo Repo Tag Protections API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $protections = $repo->tag_protections->list;

    my $protection = $repo->tag_protections->create(
        name_pattern => 'v*',
    );

    $protection = $repo->tag_protections->get($protection->{id});

    $protection = $repo->tag_protections->edit($protection->{id}, name_pattern => 'release-*');

    $repo->tag_protections->delete($protection->{id});

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/tag_protections> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/tag_protections>, which binds it to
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

    my $protections = $repo->tag_protections->list;

List the tag protections of the repository, as plain structures in an
arrayref. Named arguments are sent as the query string.

=head2 get

    my $protection = $repo->tag_protections->get($id);

Get a specific tag protection by ID.

=head2 create

    my $protection = $repo->tag_protections->create(
        name_pattern        => 'v*',
        whitelist_usernames => ['releaser'],
    );

Create a tag protection. The named arguments are sent as the JSON body.

=head2 edit

    my $protection = $repo->tag_protections->edit($id, name_pattern => 'release-*');

Edit a tag protection; only the fields that are given are changed. The named
arguments are sent as the JSON body.

=head2 update

Alias for L</edit>.

=head2 delete

    $repo->tag_protections->delete($id);

Delete a tag protection.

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
