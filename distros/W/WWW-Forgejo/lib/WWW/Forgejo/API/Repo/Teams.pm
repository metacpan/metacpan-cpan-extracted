# ABSTRACT: Forgejo Repo Teams API
# PODNAME: WWW::Forgejo::API::Repo::Teams

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Teams;

use Moo;
use Carp qw(croak);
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
    return $self->_repo_path('teams', @path);
}


sub list {
    my ($self) = @_;
    my $data = $self->client->get($self->_path_for);
    return [@$data];
}


sub get {
    my ($self, $team_id) = @_;
    croak "Team ID required" unless defined $team_id && length $team_id;
    return $self->client->get($self->_path_for(escape_component($team_id)));
}


sub add {
    my ($self, $team_id) = @_;
    croak "Team ID required" unless defined $team_id && length $team_id;
    $self->client->put($self->_path_for(escape_component($team_id)));
    return 1;
}


sub remove {
    my ($self, $team_id) = @_;
    croak "Team ID required" unless defined $team_id && length $team_id;
    $self->client->delete($self->_path_for(escape_component($team_id)));
    return 1;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Teams - Forgejo Repo Teams API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $teams = $repo->teams->list;

    $repo->teams->add($team_id);

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/teams> endpoints of one repository:
the teams that have access to it. It is obtained through
L<WWW::Forgejo::Entity::Repo/teams>, which binds it to that repository; every
method then addresses that repository.

Methods return the decoded JSON response as plain Perl data; the list of the
teams is returned as an arrayref.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $teams = $repo->teams->list;

List the teams that have access to the repository
(C<GET /repos/{owner}/{repo}/teams>). The teams are returned as plain
structures in an arrayref.

=head2 get

    my $team = $repo->teams->get($team_id);

Get one team that has access to the repository
(C<GET /repos/{owner}/{repo}/teams/{team}>). The team is returned as a plain
structure.

=head2 add

    $repo->teams->add($team_id);

Give a team access to the repository
(C<PUT /repos/{owner}/{repo}/teams/{team}>). Returns true.

=head2 remove

    $repo->teams->remove($team_id);

Take the access of a team to the repository away
(C<DELETE /repos/{owner}/{repo}/teams/{team}>). Returns true.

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
