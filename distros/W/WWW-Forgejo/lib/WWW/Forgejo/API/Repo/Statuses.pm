# ABSTRACT: Forgejo Repo Statuses API
# PODNAME: WWW::Forgejo::API::Repo::Statuses

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Statuses;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::CommitStatus;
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
    return $self->_repo_path('statuses', @path);
}

sub _status {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::CommitStatus->new(
        client => $self->client,
        owner  => $self->owner,
        repo   => $self->repo,
        data   => $data,
    );
}


sub list {
    my ($self, $sha, %params) = @_;
    my $data = $self->client->get($self->_path_for(escape_component($sha)), params => \%params);
    return [ map { $self->_status($_) } @$data ];
}


sub create {
    my ($self, $sha, %params) = @_;
    return $self->_status($self->client->post($self->_path_for(escape_component($sha)), \%params));
}


sub combined {
    my ($self, $ref, %params) = @_;
    return $self->client->get(
        # {ref} is one path segment: a slash in a branch name goes as %2F.
        $self->_repo_path('commits', escape_component($ref), 'status'),
        params => \%params,
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Statuses - Forgejo Repo Statuses API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $statuses = $repo->statuses->list($sha);

    my $status = $repo->statuses->create($sha,
        state       => 'success',
        target_url  => 'https://ci.example.com/build/123',
        description => 'Build passed',
        context     => 'ci/build',
    );

    my $combined = $repo->statuses->combined('main');

=head1 DESCRIPTION

Controller for the commit status endpoints of one repository: C</repos/{owner}/{repo}/statuses/{sha}> and C</repos/{owner}/{repo}/commits/{ref}/status>.
It is obtained through L<WWW::Forgejo::Entity::Repo/statuses>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::CommitStatus>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $statuses = $repo->statuses->list($sha);
    my $failed   = $repo->statuses->list($sha, state => 'failure');

List the statuses of a commit as L<WWW::Forgejo::Entity::CommitStatus> objects,
in an arrayref. Named arguments are sent as the query string (C<sort>, C<state>,
C<page>, C<limit>).

=head2 create

    my $status = $repo->statuses->create($sha, state => 'success', context => 'ci/build');

Create a status for a commit. The named arguments are sent as the JSON body.
Returns the L<WWW::Forgejo::Entity::CommitStatus>.

=head2 combined

    my $combined = $repo->statuses->combined($ref);
    print $combined->{state};

Get the combined status of a branch, tag or commit: a structure with the
overall C<state>, the C<sha> and the single C<statuses> it is made of. Named
arguments are sent as the query string. A ref with a slash (C<feature/x>) is
sent as one escaped path segment. For a commit without statuses Forgejo answers
with an empty C<state> and C<sha>.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::CommitStatus>, L<WWW::Forgejo>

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
