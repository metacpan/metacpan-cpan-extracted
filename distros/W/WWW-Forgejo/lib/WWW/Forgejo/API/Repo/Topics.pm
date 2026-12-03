# ABSTRACT: Forgejo Repo Topics API
# PODNAME: WWW::Forgejo::API::Repo::Topics

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Topics;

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
    return $self->_repo_path('topics', @path);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return $data->{topics} // [];
}


sub add {
    my ($self, $topic) = @_;
    $self->client->put($self->_path_for(escape_component($topic)));
    return;
}


sub replace {
    my ($self, %params) = @_;
    $self->client->put($self->_path_for, \%params);
    return;
}


sub remove {
    my ($self, $topic) = @_;
    $self->client->delete($self->_path_for(escape_component($topic)));
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Topics - Forgejo Repo Topics API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $topics = $repo->topics->list;

    $repo->topics->add('perl');

    $repo->topics->replace(topics => ['perl', 'cpan']);

    $repo->topics->remove('old-topic');

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/topics> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/topics>, which binds it to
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

    my $topics = $repo->topics->list;

List the topics of the repository. Returns an arrayref of topic names. Named
arguments are sent as the query string.

=head2 add

    $repo->topics->add($topic);

Add one topic to the repository, keeping the others.

=head2 replace

    $repo->topics->replace(topics => ['perl', 'cpan']);

Replace the whole list of topics of the repository with the given one. The
named arguments are sent as the JSON body.

=head2 remove

    $repo->topics->remove($topic);

Remove one topic from the repository.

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
