# ABSTRACT: Forgejo Repo Keys API
# PODNAME: WWW::Forgejo::API::Repo::Keys

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Keys;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::DeployKey;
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
    return $self->_repo_path('keys', @path);
}

sub _key {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::DeployKey->new(
        client => $self->client,
        owner  => $self->owner,
        repo   => $self->repo,
        data   => $data,
    );
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [ map { $self->_key($_) } @$data ];
}


sub get {
    my ($self, $id) = @_;
    return $self->_key($self->client->get($self->_path_for(escape_component($id))));
}


sub create {
    my ($self, %params) = @_;
    return $self->_key($self->client->post($self->_path_for, \%params));
}


sub delete {
    my ($self, $id) = @_;
    return $self->client->delete($self->_path_for(escape_component($id)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Keys - Forgejo Repo Keys API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $keys = $repo->keys->list;

    my $key = $repo->keys->get(1);

    $key = $repo->keys->create(
        title     => 'Deploy Key',
        key       => 'ssh-ed25519 AAAA...',
        read_only => \1,
    );

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/keys> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/keys>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::DeployKey>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $keys = $repo->keys->list;
    my $keys = $repo->keys->list(fingerprint => $fingerprint);

List the deploy keys as L<WWW::Forgejo::Entity::DeployKey> objects, in an
arrayref. Named arguments are sent as the query string (C<key_id>, C<fingerprint>,
C<page>, C<limit>).

=head2 get

    my $key = $repo->keys->get($id);

Get a specific deploy key by ID.

=head2 create

    my $key = $repo->keys->create(title => 'Deploy Key', key => 'ssh-ed25519 AAAA...');

Add a deploy key; the API requires C<title> and C<key>. The named arguments are
sent as the JSON body.

=head2 delete

    $repo->keys->delete($id);

Delete a deploy key.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::DeployKey>, L<WWW::Forgejo>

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
