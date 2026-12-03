# ABSTRACT: Forgejo Repo Git API
# PODNAME: WWW::Forgejo::API::Repo::Git

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Git;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use Carp qw(croak);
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
    return $self->_repo_path('git', @path);
}


sub list_refs {
    my ($self) = @_;
    return $self->client->get($self->_path_for('refs'));
}


sub get_ref {
    my ($self, $ref) = @_;
    return $self->client->get($self->_path_for('refs', map { escape_component($_) } split m{/}, $ref));
}


sub get_commit {
    my ($self, $sha, %params) = @_;
    return $self->client->get($self->_path_for('commits', escape_component($sha)), params => \%params);
}


sub diff {
    my ($self, $sha, $type) = @_;
    return $self->client->get(
        $self->_path_for('commits', escape_component($sha) . '.' . escape_component($type)), raw => 1);
}


sub get_tree {
    my ($self, $sha, %params) = @_;
    return $self->client->get($self->_path_for('trees', escape_component($sha)), params => \%params);
}


sub get_blob {
    my ($self, $sha) = @_;
    return $self->client->get($self->_path_for('blobs', escape_component($sha)));
}


sub list_blobs {
    my ($self, $shas) = @_;
    croak "Object ids required" unless defined $shas && length $shas;
    my $data = $self->client->get($self->_path_for('blobs'), params => { shas => $shas });
    return [@$data];
}


sub get_tag {
    my ($self, $sha) = @_;
    return $self->client->get($self->_path_for('tags', escape_component($sha)));
}


sub get_note {
    my ($self, $sha, %params) = @_;
    return $self->client->get($self->_path_for('notes', escape_component($sha)), params => \%params);
}


sub create_note {
    my ($self, $sha, %params) = @_;
    return $self->client->post($self->_path_for('notes', escape_component($sha)), \%params);
}


sub delete_note {
    my ($self, $sha) = @_;
    $self->client->delete($self->_path_for('notes', escape_component($sha)));
    return 1;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Git - Forgejo Repo Git API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $refs = $repo->git->list_refs;

    $refs = $repo->git->get_ref('heads/main');

    my $commit = $repo->git->get_commit($sha);

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/git> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/git>, which binds it to
that repository; every method then addresses that repository.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list_refs

    my $refs = $repo->git->list_refs;

List all git references of the repository.

=head2 get_ref

    my $ref = $repo->git->get_ref('heads/main');
    my $refs = $repo->git->get_ref('tags');

Get the git references matching a name, given without the leading C<refs/>.
The API answers with a list, as the name may match several references.

The API only reads references; branches and tags are created and deleted
through L<WWW::Forgejo::API::Repo::Branches> and
L<WWW::Forgejo::API::Repo::Tags>.

=head2 get_commit

    my $commit = $repo->git->get_commit($sha);

Get a single commit. Named arguments are sent as the query string (C<stat>,
C<verification>, C<files>).

=head2 diff

    my $diff  = $repo->git->diff($sha, 'diff');
    my $patch = $repo->git->diff($sha, 'patch');

Get the diff or the patch of a commit
(C<GET /repos/{owner}/{repo}/git/commits/{sha}.{diffType}>). The type is C<diff>
or C<patch>. Returns the body of the response as it is, as bytes.

=head2 get_tree

    my $tree = $repo->git->get_tree($sha);
    my $tree = $repo->git->get_tree($sha, recursive => 'true');

Get the tree of a commit. Named arguments are sent as the query string
(C<recursive>, C<page>, C<per_page>).

=head2 get_blob

    my $blob = $repo->git->get_blob($sha);

Get a blob.

=head2 list_blobs

    my $blobs = $repo->git->list_blobs('a1b2c3,d4e5f6');

Get the blobs of the given object ids
(C<GET /repos/{owner}/{repo}/git/blobs>). The object ids are given as one
argument, separated by commas. The blobs are returned as plain structures in
an arrayref.

=head2 get_tag

    my $tag = $repo->git->get_tag($sha);

Get the tag object of the repository
(C<GET /repos/{owner}/{repo}/git/tags/{sha}>).

=head2 get_note

    my $note = $repo->git->get_note($sha);

Get the note of a commit
(C<GET /repos/{owner}/{repo}/git/notes/{sha}>). The commit is addressed by its
SHA. Named arguments are sent as the query string (C<verification>, C<files>).

=head2 create_note

    my $note = $repo->git->create_note($sha, message => 'A note');

Add a note to a commit
(C<POST /repos/{owner}/{repo}/git/notes/{sha}>). The named arguments are sent
as the JSON body; the API takes the text of the note in C<message>.

=head2 delete_note

    $repo->git->delete_note($sha);

Delete the note of a commit
(C<DELETE /repos/{owner}/{repo}/git/notes/{sha}>). Returns true.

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
