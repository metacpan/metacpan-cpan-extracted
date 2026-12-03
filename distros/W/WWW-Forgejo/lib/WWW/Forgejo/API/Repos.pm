# ABSTRACT: Forgejo Repos API
# PODNAME: WWW::Forgejo::API::Repos

use strict;
use warnings;

package WWW::Forgejo::API::Repos;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Repo;
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);


sub _repo_path {
    my ($self, $owner, $repo, @path) = @_;
    croak "Repository owner required" unless defined $owner && length $owner;
    croak "Repository name required"  unless defined $repo  && length $repo;
    return join '/', '/repos', escape_component($owner), escape_component($repo), @path;
}

# Wrap repository data as returned by the API; owner and name are taken from
# the data itself.
sub _repo {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::Repo->new(
        client => $self->client,
        owner  => $data->{owner}{login},
        repo   => $data->{name},
        data   => $data,
    );
}


sub search {
    my ($self, @args) = @_;
    my %params = @args % 2 ? (q => $args[0]) : @args;
    return $self->client->get('/repos/search', params => \%params);
}


sub search_issues {
    my ($self, @args) = @_;
    my %params = @args % 2 ? (q => $args[0]) : @args;
    return $self->client->get('/repos/issues/search', params => \%params);
}


sub get {
    my ($self, $owner, $repo) = @_;
    my $data = $self->client->get($self->_repo_path($owner, $repo));
    return WWW::Forgejo::Entity::Repo->new(
        client => $self->client,
        owner  => $owner,
        repo   => $repo,
        data   => $data,
    );
}


sub get_by_id {
    my ($self, $id) = @_;
    croak "Repository ID required" unless defined $id && length $id;
    my $data = $self->client->get('/repositories/' . escape_component($id));
    return $self->_repo($data);
}


sub create {
    my ($self, %params) = @_;
    return $self->_repo($self->client->post('/user/repos', \%params));
}


sub create_for_org {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless $org;
    return $self->_repo($self->client->post("/orgs/" . escape_component($org) . "/repos", \%params));
}


sub create_from_template {
    my ($self, $template_owner, $template_repo, %params) = @_;
    return $self->_repo($self->client->post($self->_repo_path($template_owner, $template_repo, 'generate'), \%params));
}


sub migrate {
    my ($self, %params) = @_;
    return $self->_repo($self->client->post('/repos/migrate', \%params));
}


sub delete {
    my ($self, $owner, $repo) = @_;
    $self->client->delete($self->_repo_path($owner, $repo));
    return 1;
}


sub transfer {
    my ($self, $owner, $repo, %params) = @_;
    return $self->_repo($self->client->post($self->_repo_path($owner, $repo, 'transfer'), \%params));
}


sub fork {
    my ($self, $owner, $repo, %params) = @_;
    return $self->_repo($self->client->post($self->_repo_path($owner, $repo, 'forks'), \%params));
}


sub mirror_sync {
    my ($self, $owner, $repo) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'mirror-sync'));
}


sub push_mirrors {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'push_mirrors'), params => \%params);
}


sub add_push_mirror {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'push_mirrors'), \%params);
}


sub delete_push_mirror {
    my ($self, $owner, $repo, $name) = @_;
    $self->client->delete($self->_repo_path($owner, $repo, 'push_mirrors', escape_component($name)));
    return 1;
}


sub list_for_org {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless $org;
    my $data = $self->client->get("/orgs/" . escape_component($org) . "/repos", params => \%params);
    return [
        map {
            WWW::Forgejo::Entity::Repo->new(client => $self->client, owner => $org, repo => $_->{name}, data => $_)
        } @{$data}
    ];
}


sub edit {
    my ($self, $owner, $repo, %params) = @_;
    return $self->_repo($self->client->patch($self->_repo_path($owner, $repo), \%params));
}


sub set_avatar {
    my ($self, $owner, $repo, %params) = @_;
    croak "Avatar image required" unless defined $params{image} && length $params{image};
    $self->client->post($self->_repo_path($owner, $repo, 'avatar'), \%params);
    return 1;
}


sub delete_avatar {
    my ($self, $owner, $repo) = @_;
    $self->client->delete($self->_repo_path($owner, $repo, 'avatar'));
    return 1;
}


sub activities {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'activities', 'feeds'), params => \%params);
}


sub times {
    my ($self, $owner, $repo, %params) = @_;
    my $data = $self->client->get($self->_repo_path($owner, $repo, 'times'), params => \%params);
    return [@$data];
}


sub times_by_user {
    my ($self, $owner, $repo, $user) = @_;
    croak "User name required" unless defined $user && length $user;
    my $data = $self->client->get(
        $self->_repo_path($owner, $repo, 'times', escape_component($user)));
    return [@$data];
}


sub commits {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'commits'), params => \%params);
}


sub commit_pull {
    my ($self, $owner, $repo, $sha) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'commits', escape_component($sha), 'pull'));
}


sub commit_statuses {
    my ($self, $owner, $repo, $ref, %params) = @_;
    return $self->client->get(
        $self->_repo_path($owner, $repo, 'commits', escape_component($ref), 'statuses'),
        params => \%params);
}


sub compare {
    my ($self, $owner, $repo, $basehead) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'compare', escape_component($basehead)));
}


sub editorconfig {
    my ($self, $owner, $repo, $filepath, %params) = @_;
    my @parts = map { escape_component($_) } split m{/}, $filepath;
    return $self->client->get(
        $self->_repo_path($owner, $repo, 'editorconfig', @parts),
        params => \%params);
}


sub issue_config {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'issue_config'));
}


sub validate_issue_config {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'issue_config', 'validate'));
}


sub issue_templates {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'issue_templates'));
}


sub languages {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'languages'));
}


sub new_pin_allowed {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'new_pin_allowed'));
}


sub push_mirror {
    my ($self, $owner, $repo, $name) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'push_mirrors', escape_component($name)));
}


sub signing_key {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'signing-key.gpg'), raw => 1);
}


sub sync_fork {
    my ($self, $owner, $repo) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'sync_fork'));
}


sub sync_fork_branch {
    my ($self, $owner, $repo, $branch) = @_;
    return $self->client->get($self->_repo_path($owner, $repo, 'sync_fork', escape_component($branch)));
}


sub convert {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'convert'), \%params);
}


sub diffpatch {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'diffpatch'), \%params);
}


sub push_mirrors_sync {
    my ($self, $owner, $repo) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'push_mirrors-sync'));
}


sub start_sync_fork {
    my ($self, $owner, $repo) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'sync_fork'));
}


sub start_sync_fork_branch {
    my ($self, $owner, $repo, $branch) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'sync_fork', escape_component($branch)));
}


sub accept_transfer {
    my ($self, $owner, $repo) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'transfer', 'accept'));
}


sub reject_transfer {
    my ($self, $owner, $repo) = @_;
    return $self->client->post($self->_repo_path($owner, $repo, 'transfer', 'reject'));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repos - Forgejo Repos API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $repo   = $forgejo->repos->get('owner', 'repo-name');
    my $new    = $forgejo->repos->create(name => 'new-repo');
    my $result = $forgejo->repos->search(q => 'forgejo', limit => 10);
    my $repos  = $forgejo->repos->list_for_org('my-org');

=head1 DESCRIPTION

Repository-level endpoints: search, fetch, create, migrate, fork, transfer
and delete repositories, and manage mirrors. Available as
C<< $forgejo->repos >>.

Single repositories are returned as L<WWW::Forgejo::Entity::Repo> objects.
Such an object is also the entry point to everything inside a repository:
its accessors (C<issues>, C<pulls>, C<branches>, C<releases>, ...) return the
C<WWW::Forgejo::API::Repo::*> controllers bound to that repository.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 search

    my $result = $forgejo->repos->search(q => 'forgejo', limit => 10);
    my $result = $forgejo->repos->search('forgejo');   # same as q => 'forgejo'

Search repositories (C<GET /repos/search>). Named arguments are sent as the
query string of the request; a single argument is shorthand for the search
term C<q>. Returns the decoded response as sent by the server, an object whose
C<data> member holds the repositories, not L<WWW::Forgejo::Entity::Repo>
objects.

=head2 search_issues

    my $result = $forgejo->repos->search_issues(q => 'forgejo', limit => 10);
    my $result = $forgejo->repos->search_issues('forgejo');   # same as q => 'forgejo'

Search issues in all repositories of the instance (C<GET /repos/issues/search>).
Named arguments are sent as the query string of the request; a single argument
is shorthand for the search term C<q>. Returns the decoded response as sent by
the server, an object whose C<data> member holds the issues, not
L<WWW::Forgejo::Entity::Issue> objects.

=head2 get

    my $repo = $forgejo->repos->get('owner', 'repo-name');

Get a single repository as a L<WWW::Forgejo::Entity::Repo>, which also
gives access to the per-repository controllers (issues, pulls, branches, ...).

=head2 get_by_id

    my $repo = $forgejo->repos->get_by_id(42);

Get a single repository by its ID (C<GET /repositories/{id}>). Returns a
L<WWW::Forgejo::Entity::Repo>, which also gives access to the per-repository
controllers (issues, pulls, branches, ...).

=head2 create

    my $repo = $forgejo->repos->create(
        name        => 'new-repo',
        description => 'A new repository',
    );

Create a repository for the user the token belongs to (C<POST /user/repos>).
The key/value pairs are sent as the JSON body. Returns a
L<WWW::Forgejo::Entity::Repo>.

To create a repository for another user see
L<WWW::Forgejo::API::Admin::Users/create_repo_for>.

=head2 create_for_org

    my $repo = $forgejo->repos->create_for_org('my-org',
        name        => 'new-repo',
        description => 'A new repository',
    );

Create a repository in an organization (C<POST /orgs/{org}/repos>). The
key/value pairs are sent as the JSON body. Returns a
L<WWW::Forgejo::Entity::Repo>.

=head2 create_from_template

    my $repo = $forgejo->repos->create_from_template('template-owner', 'template-repo',
        owner => 'new-owner',
        name  => 'new-repo-from-template',
    );

Create a repository from a template repository
(C<POST /repos/{owner}/{repo}/generate>). The key/value pairs are sent as
the JSON body; the API requires C<owner> and C<name> of the new repository.
Returns a L<WWW::Forgejo::Entity::Repo>.

=head2 migrate

    my $repo = $forgejo->repos->migrate(
        clone_addr => 'https://example.com/example/repo.git',
        repo_name  => 'migrated-repo',
        repo_owner => 'myuser',
    );

Migrate a repository from another location (C<POST /repos/migrate>).
The key/value pairs are sent as the JSON body; the API requires C<clone_addr>
and C<repo_name>. Returns a L<WWW::Forgejo::Entity::Repo>.

=head2 delete

    $forgejo->repos->delete('owner', 'repo-name');

Delete a repository. Returns true.

=head2 transfer

    my $repo = $forgejo->repos->transfer('owner', 'repo-name',
        new_owner => 'new-owner',
    );

Transfer a repository to another owner. The key/value pairs are sent as
the JSON body. Returns a L<WWW::Forgejo::Entity::Repo>.

=head2 fork

    my $fork = $forgejo->repos->fork('owner', 'repo-name',
        organization => 'myorg',
    );

Fork a repository. The key/value pairs are sent as the JSON body. Returns
the fork as a L<WWW::Forgejo::Entity::Repo>.

=head2 mirror_sync

    $forgejo->repos->mirror_sync('owner', 'repo-name');

Sync a pull mirror repository (C<POST /repos/{owner}/{repo}/mirror-sync>).

=head2 push_mirrors

    my $mirrors = $forgejo->repos->push_mirrors('owner', 'repo-name');

Get push mirrors for a repository. Further named arguments are sent as the
query string of the request.

=head2 add_push_mirror

    my $mirror = $forgejo->repos->add_push_mirror('owner', 'repo-name',
        remote_address => 'https://example.com/example/repo.git',
        interval       => '8h0m0s',
    );

Add a push mirror to a repository. The key/value pairs are sent as the
JSON body. Returns the decoded response.

=head2 delete_push_mirror

    $forgejo->repos->delete_push_mirror('owner', 'repo-name', 'mirror-name');

Delete a push mirror from a repository. Returns true.

=head2 list_for_org

    my $repos = $forgejo->repos->list_for_org('myorg');
    my $repos = $forgejo->repos->list_for_org('myorg', limit => 50);

List the repositories of an organization. Further named arguments are sent as
the query string of the request. Returns an arrayref of
L<WWW::Forgejo::Entity::Repo> objects. Croaks without an organization name.

=head2 edit

    my $repo = $forgejo->repos->edit('owner', 'repo-name',
        description => 'A new description',
    );

Edit a repository (C<PATCH /repos/{owner}/{repo}>). The key/value pairs are
sent as the JSON body. Returns the repository as a
L<WWW::Forgejo::Entity::Repo>.

=head2 set_avatar

    $forgejo->repos->set_avatar('owner', 'repo-name', image => $base64);

Set the avatar of a repository (C<POST /repos/{owner}/{repo}/avatar>). The
named arguments are sent as the JSON body; the API expects the image in
C<image>, as a base64 encoded string. Returns true.

=head2 delete_avatar

    $forgejo->repos->delete_avatar('owner', 'repo-name');

Delete the avatar of a repository (C<DELETE /repos/{owner}/{repo}/avatar>); the
repository gets the default avatar. Returns true.

=head2 activities

    my $activities = $forgejo->repos->activities('owner', 'repo-name');

Get the activity feed of a repository
(C<GET /repos/{owner}/{repo}/activities/feeds>). Further named arguments are
sent as the query string of the request (C<date>, C<page>, C<limit>).

=head2 times

    my $times = $forgejo->repos->times('owner', 'repo-name');

Get the times of the contributors of a repository
(C<GET /repos/{owner}/{repo}/times>). Named arguments are sent as the query
string of the request (C<user>, C<since>, C<before>, C<page>, C<limit>). The
times are returned as plain structures in an arrayref.

=head2 times_by_user

    my $times = $forgejo->repos->times_by_user('owner', 'repo-name', 'user');

Get the times of one contributor of a repository
(C<GET /repos/{owner}/{repo}/times/{user}>). The times are returned as plain
structures in an arrayref.

=head2 commits

    my $commits = $forgejo->repos->commits('owner', 'repo-name');
    my $commits = $forgejo->repos->commits('owner', 'repo-name', sha => 'main');

List the commits of a repository (C<GET /repos/{owner}/{repo}/commits>). Named
arguments are sent as the query string of the request (C<sha>, C<path>,
C<stat>, C<verification>, C<files>, C<page>, C<limit>, C<not>).

=head2 commit_pull

    my $pull = $forgejo->repos->commit_pull('owner', 'repo-name', $sha);

Get the pull request a commit belongs to
(C<GET /repos/{owner}/{repo}/commits/{sha}/pull>). The commit is addressed by
its SHA.

=head2 commit_statuses

    my $statuses = $forgejo->repos->commit_statuses('owner', 'repo-name', $ref);

List the statuses of a commit
(C<GET /repos/{owner}/{repo}/commits/{ref}/statuses>). The commit is addressed
by its SHA or by a reference. Further named arguments are sent as the query
string of the request (C<sort>, C<state>, C<page>, C<limit>).

=head2 compare

    my $comparison = $forgejo->repos->compare('owner', 'repo-name', 'main...feature');

Compare two references of a repository
(C<GET /repos/{owner}/{repo}/compare/{basehead}>). The two references are given
as one argument, separated by three dots.

=head2 editorconfig

    my $config = $forgejo->repos->editorconfig('owner', 'repo-name', 'src/main.pl');

Get the editor configuration of a file of the repository
(C<GET /repos/{owner}/{repo}/editorconfig/{filepath}>). The file is named by
its path in the repository; every part of the path is escaped on its own, the
slashes between them stay. Further named arguments are sent as the query
string of the request (C<ref>).

=head2 issue_config

    my $config = $forgejo->repos->issue_config('owner', 'repo-name');

Get the issue configuration of the repository
(C<GET /repos/{owner}/{repo}/issue_config>).

=head2 validate_issue_config

    my $config = $forgejo->repos->validate_issue_config('owner', 'repo-name');

Validate the issue configuration of the repository
(C<GET /repos/{owner}/{repo}/issue_config/validate>).

=head2 issue_templates

    my $templates = $forgejo->repos->issue_templates('owner', 'repo-name');

List the issue templates of the repository
(C<GET /repos/{owner}/{repo}/issue_templates>).

=head2 languages

    my $languages = $forgejo->repos->languages('owner', 'repo-name');

Get the languages of the repository
(C<GET /repos/{owner}/{repo}/languages>).

=head2 new_pin_allowed

    my $allowed = $forgejo->repos->new_pin_allowed('owner', 'repo-name');

Tell whether the user of the token may pin a new issue of the repository
(C<GET /repos/{owner}/{repo}/new_pin_allowed>).

=head2 push_mirror

    my $mirror = $forgejo->repos->push_mirror('owner', 'repo-name', 'mirror-name');

Get one push mirror of a repository
(C<GET /repos/{owner}/{repo}/push_mirrors/{name}>).

=head2 signing_key

    my $key = $forgejo->repos->signing_key('owner', 'repo-name');

Get the signing key of the repository
(C<GET /repos/{owner}/{repo}/signing-key.gpg>). The key is armored; it is
returned as the body of the response, as bytes.

=head2 sync_fork

    my $state = $forgejo->repos->sync_fork('owner', 'repo-name');

Get the state of the synchronisation of the fork
(C<GET /repos/{owner}/{repo}/sync_fork>).

=head2 sync_fork_branch

    my $state = $forgejo->repos->sync_fork_branch('owner', 'repo-name', 'main');

Get the state of the synchronisation of the fork of a branch
(C<GET /repos/{owner}/{repo}/sync_fork/{branch}>).

=head2 convert

    my $task = $forgejo->repos->convert('owner', 'repo-name');

Convert the repository to another type
(C<POST /repos/{owner}/{repo}/convert>). The key/value pairs are sent as the
JSON body; the API takes C<type> and C<new_owner>.

=head2 diffpatch

    my $files = $forgejo->repos->diffpatch('owner', 'repo-name',
        content   => $diff,
        message   => 'Apply the patch',
        branch    => 'main',
    );

Apply a diffpatch to the repository
(C<POST /repos/{owner}/{repo}/diffpatch>). The named arguments are sent as the
JSON body; the API takes C<content> (the patch), C<message>, C<branch> and
C<sha> of the commit the patch applies to.

=head2 push_mirrors_sync

    $forgejo->repos->push_mirrors_sync('owner', 'repo-name');

Start the synchronisation of the push mirrors of a repository
(C<POST /repos/{owner}/{repo}/push_mirrors-sync>).

=head2 start_sync_fork

    $forgejo->repos->start_sync_fork('owner', 'repo-name');

Start the synchronisation of the fork of a repository
(C<POST /repos/{owner}/{repo}/sync_fork>).

=head2 start_sync_fork_branch

    $forgejo->repos->start_sync_fork_branch('owner', 'repo-name', 'main');

Start the synchronisation of the fork of a branch of a repository
(C<POST /repos/{owner}/{repo}/sync_fork/{branch}>).

=head2 accept_transfer

    $forgejo->repos->accept_transfer('owner', 'repo-name');

Accept the transfer of a repository to another owner
(C<POST /repos/{owner}/{repo}/transfer/accept>). Only the new owner of the
repository may do this.

=head2 reject_transfer

    $forgejo->repos->reject_transfer('owner', 'repo-name');

Reject the transfer of a repository to another owner
(C<POST /repos/{owner}/{repo}/transfer/reject>). Only the new owner of the
repository may do this.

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
