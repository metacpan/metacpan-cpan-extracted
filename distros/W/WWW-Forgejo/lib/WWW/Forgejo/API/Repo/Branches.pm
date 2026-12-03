# ABSTRACT: Forgejo Repo Branches API
# PODNAME: WWW::Forgejo::API::Repo::Branches

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Branches;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Branch;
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
    return $self->_repo_path('branches', @path);
}

sub _branch {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::Branch->new(
        client => $self->client,
        owner  => $self->owner,
        repo   => $self->repo,
        data   => $data,
    );
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [ map { $self->_branch($_) } @$data ];
}


sub get {
    my ($self, $branch) = @_;
    return $self->_branch($self->client->get($self->_path_for(escape_component($branch))));
}


sub create {
    my ($self, %params) = @_;
    return $self->_branch($self->client->post($self->_path_for, \%params));
}


sub delete {
    my ($self, $branch) = @_;
    return $self->client->delete($self->_path_for(escape_component($branch)));
}


sub rename {
    my ($self, $branch, %params) = @_;
    $self->client->patch($self->_path_for(escape_component($branch)), \%params);
    return 1;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Branches - Forgejo Repo Branches API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $branches = $repo->branches->list;

    my $branch = $repo->branches->get('main');

    my $new = $repo->branches->create(
        new_branch_name => 'new-branch',
        old_ref_name    => 'main',
    );

    $repo->branches->rename('new-branch', name => 'feature');
    $repo->branches->delete('feature');

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/branches> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/branches>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::Branch>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $branches = $repo->branches->list;
    my $branches = $repo->branches->list(page => 2, limit => 50);

List all branches as L<WWW::Forgejo::Entity::Branch> objects, in an arrayref.
Named arguments are sent as the query string.

=head2 get

    my $branch = $repo->branches->get($branch_name);

Get a specific branch as a L<WWW::Forgejo::Entity::Branch>.

=head2 create

    my $branch = $repo->branches->create(
        new_branch_name => 'new-branch',
        old_ref_name    => 'main',
    );

Create a new branch; the API requires C<new_branch_name>. The named arguments
are sent as the JSON body. Returns the L<WWW::Forgejo::Entity::Branch>.

=head2 delete

    $repo->branches->delete($branch_name);

Delete a branch.

Branch protection rules are managed through
L<WWW::Forgejo::API::Repo::BranchProtections>; the branches endpoints
themselves have no operations for them.

=head2 rename

    $repo->branches->rename($branch_name, name => $new_name);

Rename a branch (C<PATCH /repos/{owner}/{repo}/branches/{branch}>). The named
arguments are sent as the JSON body. Returns true.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::Branch>, L<WWW::Forgejo>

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
