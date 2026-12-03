# ABSTRACT: Forgejo Team Entity
# PODNAME: WWW::Forgejo::Entity::Team

use strict;
use warnings;

package WWW::Forgejo::Entity::Team;

use Moo;
extends 'WWW::Forgejo::Entity';
use Carp qw(croak);
use namespace::clean;

our $VERSION = '0.001';


sub id { shift->data->{id} }


sub name { shift->data->{name} }


sub update {
    my ($self, %params) = @_;
    my $id = $self->id;
    croak "Team ID required for update" unless $id;
    my $new_data = $self->client->teams->edit($id, %params);
    $self->{data} = $new_data->{data} // $new_data;
    return $self;
}


sub delete {
    my ($self) = @_;
    my $id = $self->id;
    croak "Team ID required for delete" unless $id;
    return $self->client->teams->delete($id);
}


sub list_members {
    my ($self) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    return $self->client->teams->list_members($id);
}


sub add_member {
    my ($self, $username) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    croak "Username required" unless $username;
    return $self->client->teams->add_member($id, $username);
}


sub remove_member {
    my ($self, $username) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    croak "Username required" unless $username;
    return $self->client->teams->remove_member($id, $username);
}


sub list_repos {
    my ($self) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    return $self->client->teams->list_repos($id);
}


sub add_repo {
    my ($self, $org, $repo) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    croak "Organization name required" unless $org;
    croak "Repository name required" unless $repo;
    return $self->client->teams->add_repo($id, $org, $repo);
}


sub remove_repo {
    my ($self, $org, $repo) = @_;
    my $id = $self->id;
    croak "Team ID required" unless $id;
    croak "Organization name required" unless $org;
    croak "Repository name required" unless $repo;
    return $self->client->teams->remove_repo($id, $org, $repo);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::Team - Forgejo Team Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $team    = $forgejo->teams->get($team_id);

    print $team->name, "\n";

    $team->add_member('username');
    my $members = $team->list_members;

=head1 DESCRIPTION

A team as returned by L<WWW::Forgejo::API::Teams>. The methods below delegate
to that controller (C<< $forgejo->teams >>) using this team's L</id>; the
decoded team data is available through L<data|WWW::Forgejo::Entity/data>.

Inherits from L<WWW::Forgejo::Entity>.

=head2 id

    my $id = $team->id;

Get the team ID.

=head2 name

    my $name = $team->name;

Get the team name.

=head2 update

    $team->update(permission => 'admin');

Update the team data Sends the named arguments as the edit request, replaces the data of this
object with the response (in place) and returns the object itself.

=head2 delete

    $team->delete;

Delete the team.

=head2 list_members

    my $members = $team->list_members;

List all members of this team.

=head2 add_member

    $team->add_member($username);

Add a member to this team.

=head2 remove_member

    $team->remove_member($username);

Remove a member from this team.

=head2 list_repos

    my $repos = $team->list_repos;

List all repositories this team has access to.

=head2 add_repo

    $team->add_repo($org, $repo);

Add a repository to this team.

=head2 remove_repo

    $team->remove_repo($org, $repo);

Remove a repository from this team.

=head1 SEE ALSO

L<WWW::Forgejo::API::Teams>, L<WWW::Forgejo::Entity>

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
