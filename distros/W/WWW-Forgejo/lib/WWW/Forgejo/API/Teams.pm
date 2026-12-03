# ABSTRACT: Forgejo Teams API
# PODNAME: WWW::Forgejo::API::Teams

use strict;
use warnings;

package WWW::Forgejo::API::Teams;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Team;
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);


sub _team {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::Team->new(client => $self->client, data => $data);
}

sub _team_path {
    my ($self, $team_id, @path) = @_;
    croak "Team ID required" unless $team_id;
    return join '/', '/teams', escape_component($team_id), @path;
}


sub get {
    my ($self, $team_id) = @_;
    return $self->_team($self->client->get($self->_team_path($team_id)));
}


sub create {
    my ($self, %params) = @_;
    croak "Team name required" unless $params{name};
    my $org = delete $params{org};
    croak "Organization name required" unless $org;
    return $self->_team($self->client->post("/orgs/" . escape_component($org) . "/teams", \%params));
}


sub edit {
    my ($self, $team_id, %params) = @_;
    return $self->_team($self->client->patch($self->_team_path($team_id), \%params));
}


sub delete {
    my ($self, $team_id) = @_;
    return $self->client->delete($self->_team_path($team_id));
}


sub list_members {
    my ($self, $team_id, %params) = @_;
    return $self->client->get($self->_team_path($team_id, 'members'), params => \%params);
}


sub add_member {
    my ($self, $team_id, $username) = @_;
    croak "Username required" unless $username;
    return $self->client->put($self->_team_path($team_id, 'members', escape_component($username)));
}


sub remove_member {
    my ($self, $team_id, $username) = @_;
    croak "Username required" unless $username;
    return $self->client->delete($self->_team_path($team_id, 'members', escape_component($username)));
}


sub get_member {
    my ($self, $team_id, $username) = @_;
    croak "Username required" unless $username;
    return $self->client->get($self->_team_path($team_id, 'members', escape_component($username)));
}


sub activities {
    my ($self, $team_id, %params) = @_;
    return $self->client->get($self->_team_path($team_id, 'activities', 'feeds'), params => \%params);
}


sub list_repos {
    my ($self, $team_id, %params) = @_;
    return $self->client->get($self->_team_path($team_id, 'repos'), params => \%params);
}


sub add_repo {
    my ($self, $team_id, $org, $repo) = @_;
    croak "Organization name required" unless $org;
    croak "Repository name required" unless $repo;
    return $self->client->put($self->_team_path($team_id, 'repos', escape_component($org), escape_component($repo)));
}


sub remove_repo {
    my ($self, $team_id, $org, $repo) = @_;
    croak "Organization name required" unless $org;
    croak "Repository name required" unless $repo;
    return $self->client->delete($self->_team_path($team_id, 'repos', escape_component($org), escape_component($repo)));
}


sub get_repo {
    my ($self, $team_id, $org, $repo) = @_;
    croak "Organization name required" unless $org;
    croak "Repository name required" unless $repo;
    return $self->client->get(
        $self->_team_path($team_id, 'repos', escape_component($org), escape_component($repo)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Teams - Forgejo Teams API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $team = $forgejo->teams->get($team_id);
    my $new  = $forgejo->teams->create(org => 'my-org', name => 'Developers');

    $forgejo->teams->add_member($team_id, 'username');

=head1 DESCRIPTION

Teams addressed by their numeric ID (C</teams/{id}>), their members and their
repositories. Available as C<< $forgejo->teams >>.

The API has no call that lists all teams of the instance. The teams of one
organization are listed and searched through L<WWW::Forgejo::API::Org::Teams>,
the teams of the authenticated user through
L<WWW::Forgejo::API::CurrentUser/teams>.

Teams are returned as L<WWW::Forgejo::Entity::Team> objects; the member and
repository methods return the decoded JSON response.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 get

    my $team = $forgejo->teams->get($team_id);

Get a specific team by ID. Returns a L<WWW::Forgejo::Entity::Team>.

=head2 create

    my $team = $forgejo->teams->create(
        org        => $org_name,
        name       => 'Developers',
        permission => 'write',
    );

Create a new team in an organization (C<POST /orgs/{org}/teams>). C<org> names
the organization and is not part of the request body; the other key/value
pairs are sent as the JSON body, C<name> is required. Returns a
L<WWW::Forgejo::Entity::Team>.

=head2 edit

    my $team = $forgejo->teams->edit($team_id, permission => 'admin');

Edit a team (C<PATCH /teams/{id}>). The key/value pairs are sent as the JSON
body. Returns a L<WWW::Forgejo::Entity::Team>.

=head2 delete

    $forgejo->teams->delete($team_id);

Delete a team.

=head2 list_members

    my $members = $forgejo->teams->list_members($team_id);

List all members of a team. Further named arguments are sent as the query
string of the request.

=head2 add_member

    $forgejo->teams->add_member($team_id, $username);

Add a member to a team.

=head2 remove_member

    $forgejo->teams->remove_member($team_id, $username);

Remove a member from a team.

=head2 get_member

    my $member = $forgejo->teams->get_member($team_id, $username);

Get the membership of one user in a team
(C<GET /teams/{id}/members/{username}>). The membership is returned as a plain
structure.

=head2 activities

    my $feed = $forgejo->teams->activities($team_id);

Get the activity feed of a team (C<GET /teams/{id}/activities/feeds>). Further
named arguments are sent as the query string of the request (C<date>, C<page>,
C<limit>).

=head2 list_repos

    my $repos = $forgejo->teams->list_repos($team_id);

List all repositories a team has access to. Further named arguments are sent as
the query string of the request.

=head2 add_repo

    $forgejo->teams->add_repo($team_id, $org, $repo);

Add a repository to a team (C<PUT /teams/{id}/repos/{org}/{repo}>).

=head2 remove_repo

    $forgejo->teams->remove_repo($team_id, $org, $repo);

Remove a repository from a team.

=head2 get_repo

    my $repo = $forgejo->teams->get_repo($team_id, $org, $repo);

Get one repository a team has access to
(C<GET /teams/{id}/repos/{org}/{repo}>). The repository is returned as a plain
structure.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Team>, L<WWW::Forgejo::API::Org::Teams>, L<WWW::Forgejo>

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
