# ABSTRACT: Forgejo Repo Reviewers API
# PODNAME: WWW::Forgejo::API::Repo::Reviewers

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Reviewers;

use Moo;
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
    return $self->_repo_path('reviewers', @path);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [@$data];
}

# requested_reviewers body: usernames and team names, each a name or a list.
sub _request_body {
    my ($self, %params) = @_;
    my %body;
    for my $key (qw(reviewers team_reviewers)) {
        next unless defined $params{$key};
        $body{$key} = ref $params{$key} ? $params{$key} : [ $params{$key} ];
    }
    return \%body;
}


sub add {
    my ($self, $index, %params) = @_;
    return $self->client->post(
        $self->_repo_path('pulls', escape_component($index), 'requested_reviewers'),
        $self->_request_body(%params),
    );
}


sub remove {
    my ($self, $index, %params) = @_;
    $self->client->delete(
        $self->_repo_path('pulls', escape_component($index), 'requested_reviewers'),
        $self->_request_body(%params),
    );
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Reviewers - Forgejo Repo Reviewers API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $reviewers = $repo->reviewers->list;

    $repo->reviewers->add(1, reviewers => ['user1', 'user2']);

    $repo->reviewers->remove(1, reviewers => 'user1');

=head1 DESCRIPTION

Controller for the reviewer endpoints of one repository: C</repos/{owner}/{repo}/reviewers> and C</repos/{owner}/{repo}/pulls/{index}/requested_reviewers>.
It is obtained through L<WWW::Forgejo::Entity::Repo/reviewers>, which binds it to
that repository; every method then addresses that repository.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $reviewers = $repo->reviewers->list;

List the users that can be asked to review a pull request of this repository,
as plain user structures in an arrayref.

=head2 add

    my $reviews = $repo->reviewers->add($index, reviewers => ['user1', 'user2']);
    my $reviews = $repo->reviewers->add($index, reviewers => 'user1', team_reviewers => ['team1']);

Request reviews for a pull request from users (C<reviewers>) and, as optional
named argument, from teams (C<team_reviewers>). Each is a single name or an
arrayref of names. The named arguments are sent as the JSON body. Returns the
resulting review structures.

=head2 remove

    $repo->reviewers->remove($index, reviewers => 'user1');
    $repo->reviewers->remove($index, reviewers => ['user1', 'user2'], team_reviewers => ['team1']);

Cancel review requests for a pull request. Takes the same named arguments as
L</add>; they are sent as the JSON body of the request.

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
