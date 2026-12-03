# ABSTRACT: Forgejo Repo Hooks API
# PODNAME: WWW::Forgejo::API::Repo::Hooks

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Hooks;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Hook;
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
    return $self->_repo_path('hooks', @path);
}

sub _hook {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::Hook->new(
        client => $self->client,
        owner  => $self->owner,
        repo   => $self->repo,
        data   => $data,
    );
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [ map { $self->_hook($_) } @$data ];
}


sub get {
    my ($self, $id) = @_;
    return $self->_hook($self->client->get($self->_path_for(escape_component($id))));
}


sub create {
    my ($self, %params) = @_;
    return $self->_hook($self->client->post($self->_path_for, \%params));
}


sub update {
    my ($self, $id, %params) = @_;
    return $self->_hook($self->client->patch($self->_path_for(escape_component($id)), \%params));
}


sub edit { shift->update(@_) }


sub delete {
    my ($self, $id) = @_;
    return $self->client->delete($self->_path_for(escape_component($id)));
}


sub test {
    my ($self, $id, %params) = @_;
    return $self->client->post($self->_path_for(escape_component($id), 'tests'), undef, params => \%params);
}


sub list_git {
    my ($self) = @_;
    return $self->client->get($self->_repo_path('hooks', 'git'));
}


sub get_git {
    my ($self, $id) = @_;
    return $self->client->get($self->_repo_path('hooks', 'git', escape_component($id)));
}


sub update_git {
    my ($self, $id, %params) = @_;
    return $self->client->patch($self->_repo_path('hooks', 'git', escape_component($id)), \%params);
}


sub delete_git {
    my ($self, $id) = @_;
    $self->client->delete($self->_repo_path('hooks', 'git', escape_component($id)));
    return 1;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Hooks - Forgejo Repo Hooks API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $hooks = $repo->hooks->list;

    my $hook = $repo->hooks->get(1);

    $hook = $repo->hooks->create(
        type   => 'forgejo',
        config => { url => 'https://example.com/hook', content_type => 'json' },
        events => ['push', 'pull_request'],
        active => \1,
    );

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/hooks> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/hooks>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::Hook>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $hooks = $repo->hooks->list;

List all hooks as L<WWW::Forgejo::Entity::Hook> objects, in an arrayref. Named
arguments are sent as the query string.

=head2 get

    my $hook = $repo->hooks->get($id);

Get a specific hook by ID.

=head2 create

    my $hook = $repo->hooks->create(
        type   => 'forgejo',
        config => { url => 'https://example.com/hook', content_type => 'json' },
        events => ['push'],
    );

Create a new hook; the API requires C<type> and C<config>. The named arguments
are sent as the JSON body.

=head2 update

    my $hook = $repo->hooks->update($id, active => \0);

Update a hook. The named arguments are sent as the JSON body.

=head2 edit

Alias for L</update>.

=head2 delete

    $repo->hooks->delete($id);

Delete a hook.

=head2 test

    $repo->hooks->test($id);
    $repo->hooks->test($id, ref => 'main');

Trigger a test delivery of a hook. Named arguments are sent as the query
string; C<ref> names the git reference the test payload is built from. This is
the only way the API offers to exercise a hook; it has no separate ping.

=head2 list_git

    my $hooks = $repo->hooks->list_git;

List the git hooks of the repository
(C<GET /repos/{owner}/{repo}/hooks/git>). These are the hooks that live in the
repository itself (C<.githooks>), not the ones of the instance. The hooks are
returned as plain structures.

=head2 get_git

    my $hook = $repo->hooks->get_git($id);

Get one git hook of the repository
(C<GET /repos/{owner}/{repo}/hooks/git/{id}>). The hook is returned as a plain
structure.

=head2 update_git

    $repo->hooks->update_git($id, content => "#!/bin/sh\necho hook\n");

Change the content of a git hook
(C<PATCH /repos/{owner}/{repo}/hooks/git/{id}>). The named arguments are sent as
the JSON body; the API takes the new C<content> of the hook.

=head2 delete_git

    $repo->hooks->delete_git($id);

Delete a git hook of the repository. Returns true.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::Hook>, L<WWW::Forgejo>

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
