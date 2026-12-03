# ABSTRACT: Forgejo Repo Collaborators API
# PODNAME: WWW::Forgejo::API::Repo::Collaborators

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Collaborators;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Collaborator;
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
    return $self->_repo_path('collaborators', @path);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [ map {
        WWW::Forgejo::Entity::Collaborator->new(
            client => $self->client,
            owner  => $self->owner,
            repo   => $self->repo,
            data   => $_,
        )
    } @$data ];
}


sub check {
    my ($self, $username) = @_;
    return $self->client->check($self->_path_for(escape_component($username)));
}


sub add {
    my ($self, $username, %params) = @_;
    my $body = %params ? \%params : undef;
    $self->client->put($self->_path_for(escape_component($username)), $body);
    return 1;
}


sub remove {
    my ($self, $username) = @_;
    return $self->client->delete($self->_path_for(escape_component($username)));
}


sub permission {
    my ($self, $username) = @_;
    return $self->client->get($self->_path_for(escape_component($username), 'permission'));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Collaborators - Forgejo Repo Collaborators API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $collaborators = $repo->collaborators->list;

    if ($repo->collaborators->check('username')) { ... }

    $repo->collaborators->add('username', permission => 'write');

    my $permission = $repo->collaborators->permission('username');

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/collaborators> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/collaborators>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::Collaborator>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $collaborators = $repo->collaborators->list;

List all collaborators as L<WWW::Forgejo::Entity::Collaborator> objects, in an
arrayref. Named arguments are sent as the query string.

=head2 check

    my $bool = $repo->collaborators->check($username);

Check whether a user is a collaborator of the repository. Returns true or
false; the API answers this with its status code only.

=head2 add

    $repo->collaborators->add($username, permission => 'write');

Add a collaborator, or change the permission of an existing one. C<permission>
is one of C<read>, C<write> or C<admin>. The named arguments are sent as the
JSON body; without them the request carries no body at all, which leaves the
permission of a new collaborator at the default of the instance. Returns true;
the API sends no data back.

=head2 remove

    $repo->collaborators->remove($username);

Remove a collaborator.

=head2 permission

    my $permission = $repo->collaborators->permission($username);
    print $permission->{permission};    # e.g. "write"

Get the repository permission of a user: a structure with C<permission>,
C<role_name> and C<user>.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::Collaborator>, L<WWW::Forgejo>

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
