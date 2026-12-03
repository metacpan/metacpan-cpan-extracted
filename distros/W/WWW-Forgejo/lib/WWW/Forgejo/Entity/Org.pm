# ABSTRACT: Forgejo Organization Entity
# PODNAME: WWW::Forgejo::Entity::Org

use strict;
use warnings;

package WWW::Forgejo::Entity::Org;

use Moo;
extends 'WWW::Forgejo::Entity';
use Carp qw(croak);
use WWW::Forgejo::API::Org::Members;
use WWW::Forgejo::API::Org::Teams;
use WWW::Forgejo::API::Org::Hooks;
use WWW::Forgejo::API::Org::Labels;
use WWW::Forgejo::API::Org::Actions;
use WWW::Forgejo::API::Org::Quota;
use WWW::Forgejo::API::Org::BlockedUsers;
use namespace::clean;

our $VERSION = '0.001';


sub name { $_[0]->data->{name} // $_[0]->data->{username} }


sub update {
    my ($self, %params) = @_;
    my $name = $self->name;
    croak "Organization name required for update" unless $name;
    my $new_data = $self->client->orgs->edit($name, %params);
    $self->{data} = $new_data->{data} // $new_data;
    return $self;
}


sub delete {
    my ($self) = @_;
    my $name = $self->name;
    croak "Organization name required for delete" unless $name;
    return $self->client->orgs->delete($name);
}


sub members {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Members->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub teams {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Teams->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub repos {
    my ($self) = @_;
    my $name = $self->name;
    croak "Organization name required" unless $name;
    return $self->client->repos->list_for_org($name);
}


sub hooks {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Hooks->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub labels {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Labels->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub quota {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Quota->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub actions {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::Actions->new(
        client => $self->client,
        owner  => $self->name,
    );
}


sub blocked_users {
    my ($self) = @_;
    return WWW::Forgejo::API::Org::BlockedUsers->new(
        client => $self->client,
        owner  => $self->name,
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::Entity::Org - Forgejo Organization Entity

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $org     = $forgejo->orgs->get('my-org');

    print $org->name, "\n";

    my $teams = $org->teams->list;
    my $repos = $org->repos;

    $org->update(description => 'New description');

=head1 DESCRIPTION

An organization as returned by L<WWW::Forgejo::API::Orgs>. Besides the decoded
organization data (L<data|WWW::Forgejo::Entity/data>) it gives access to the
per-organization controllers (C<WWW::Forgejo::API::Org::*>).

Those controllers are created with the L</name> of the organization as their
C<owner>.

Inherits from L<WWW::Forgejo::Entity>.

=head2 name

    my $name = $org->name;

The name of the organization: the C<name> field of the organization data, or
its deprecated twin C<username> when C<name> is missing. L</update>,
L</delete>, L</repos> and the per-organization controllers address the
organization by this name.

=head2 update

    $org->update(description => 'New description');

Update the organization data Sends the named arguments as the edit request, replaces the data of this
object with the response (in place) and returns the object itself.

=head2 delete

    $org->delete;

Delete the organization.

=head2 members

    my $members_api = $org->members;

Get the members API for this organization.

=head2 teams

    my $teams_api = $org->teams;

Get the teams API for this organization.

=head2 repos

    my $repos = $org->repos;

List the repositories of this organization. Returns an arrayref of
L<WWW::Forgejo::Entity::Repo> objects, see
L<WWW::Forgejo::API::Repos/list_for_org>. Croaks if the organization data
has no C<name>.

=head2 hooks

    my $hooks_api = $org->hooks;

Get the hooks API for this organization.

=head2 labels

    my $labels_api = $org->labels;

Get the labels API for this organization.

=head2 quota

    my $quota_api = $org->quota;

Get the quota API for this organization.

=head2 actions

    my $actions_api = $org->actions;

Get the actions API for this organization.

=head2 blocked_users

    my $blocked_api = $org->blocked_users;

Get the blocked users API for this organization.

=head1 SEE ALSO

L<WWW::Forgejo::API::Orgs>, L<WWW::Forgejo::API::Org::Actions>, L<WWW::Forgejo::API::Org::BlockedUsers>, L<WWW::Forgejo::API::Org::Hooks>, L<WWW::Forgejo::API::Org::Labels>, L<WWW::Forgejo::API::Org::Members>, L<WWW::Forgejo::API::Org::Quota>, L<WWW::Forgejo::API::Org::Teams>, L<WWW::Forgejo::Entity>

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
