# ABSTRACT: Forgejo Repo Contents API
# PODNAME: WWW::Forgejo::API::Repo::Contents

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Contents;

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
    return $self->_repo_path('contents', @path);
}

# A file path keeps its slashes; every segment between them is escaped.
sub _file_path {
    my ($self, $path) = @_;
    return map { escape_component($_) } grep { length } split m{/}, $path // '';
}


sub get {
    my ($self, $path, %params) = @_;
    return $self->client->get($self->_path_for($self->_file_path($path)), params => \%params);
}


sub get_archive {
    my ($self, $archive) = @_;
    return $self->client->get($self->_repo_path('archive', $self->_file_path($archive)), raw => 1);
}


sub create {
    my ($self, $path, %params) = @_;
    return $self->client->post($self->_path_for($self->_file_path($path)), \%params);
}


sub update {
    my ($self, $path, %params) = @_;
    return $self->client->put($self->_path_for($self->_file_path($path)), \%params);
}


sub delete {
    my ($self, $path, %params) = @_;
    croak "sha required to delete a file" unless defined $params{sha};
    return $self->client->delete($self->_path_for($self->_file_path($path)), \%params);
}


sub raw {
    my ($self, $path, %params) = @_;
    return $self->client->get($self->_repo_path('raw', $self->_file_path($path)), params => \%params, raw => 1);
}


sub media {
    my ($self, $path, %params) = @_;
    return $self->client->get($self->_repo_path('media', $self->_file_path($path)), params => \%params, raw => 1);
}


sub create_files {
    my ($self, %params) = @_;
    return $self->client->post($self->_path_for, \%params);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Contents - Forgejo Repo Contents API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $content = $repo->contents->get('path/to/file.txt');

    my $file = $repo->contents->create('path/to/file.txt',
        message => 'Add file',
        content => $base64_encoded_content,
        branch  => 'main',
    );

    $repo->contents->delete('path/to/file.txt',
        sha     => $content->{sha},
        message => 'Remove file',
    );

    my $zip = $repo->contents->get_archive('main.zip');

=head1 DESCRIPTION

Controller for the file endpoints of one repository: C</repos/{owner}/{repo}/contents>, C</raw>, C</media> and C</archive>.
It is obtained through L<WWW::Forgejo::Entity::Repo/contents>, which binds it to
that repository; every method then addresses that repository.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 get

    my $content = $repo->contents->get($path);
    my $content = $repo->contents->get($path, ref => 'develop');
    my $entries = $repo->contents->get('');

Get the metadata and contents of a file, or the entries of a directory. An
empty path addresses the root directory. Named arguments are sent as the query
string; C<ref> selects the branch, tag or commit.

=head2 get_archive

    my $zip = $repo->contents->get_archive('main.zip');

Download an archive of the repository. The argument is a git reference with the
archive format attached, e.g. C<main.zip>. Returns the archive as bytes.

=head2 create

    my $file = $repo->contents->create($path,
        content => $base64_encoded_content,
        message => 'Add file',
        branch  => 'main',
    );

Create a file; the API requires the base64 encoded C<content>. The named
arguments are sent as the JSON body.

=head2 update

    my $file = $repo->contents->update($path,
        content => $base64_encoded_content,
        sha     => $current_sha,
        message => 'Update file',
    );

Update a file; the API requires C<content> and the C<sha> of the file being
replaced. The named arguments are sent as the JSON body.

=head2 delete

    my $result = $repo->contents->delete($path,
        sha     => $current_sha,
        message => 'Remove file',
        branch  => 'main',
    );

Delete a file. The named arguments are sent as the JSON body of the request;
the API requires the C<sha> of the file being deleted and this method croaks
without it. Returns the decoded response, which describes the resulting commit.

=head2 raw

    my $bytes = $repo->contents->raw($path);
    my $bytes = $repo->contents->raw($path, ref => 'develop');

Get the raw contents of a file, as the bytes stored in the repository: a
text file is not decoded from its charset, a JSON file is not parsed. Named
arguments are sent as the query string.

=head2 media

    my $bytes = $repo->contents->media($path);

Get the raw contents of a file like L</raw>, but with an LFS pointer resolved
to the file it stands for. Named arguments are sent as the query string.

=head2 create_files

    my $files = $repo->contents->create_files(
        files   => [ { path => 'a.txt', content => $base64 } ],
        message => 'Add files',
    );

Create several files in one commit
(C<POST /repos/{owner}/{repo}/contents>). The named arguments are sent as the
JSON body; the API takes the C<files> (a list of paths with their base64
encoded content), the C<message> of the commit and the C<branch> to commit on.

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
