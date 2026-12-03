# ABSTRACT: Forgejo Repo Subscription API
# PODNAME: WWW::Forgejo::API::Repo::Subscription

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Subscription;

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
    return $self->_repo_path('subscription', @path);
}


sub get {
    my ($self) = @_;
    return $self->client->get($self->_path_for);
}


sub subscribe {
    my ($self) = @_;
    return $self->client->put($self->_path_for);
}


sub unsubscribe {
    my ($self) = @_;
    $self->client->delete($self->_path_for);
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Subscription - Forgejo Repo Subscription API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $sub = $repo->subscription->get;

    $repo->subscription->subscribe;

    $repo->subscription->unsubscribe;

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/subscription> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/subscription>, which binds it to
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

    my $sub = $repo->subscription->get;

Get the watch state of the authenticated user for the repository. Croaks when
the user is not watching it, as the API answers that with C<404>.

=head2 subscribe

    my $sub = $repo->subscription->subscribe;

Watch the repository. Returns the resulting watch state.

=head2 unsubscribe

    $repo->subscription->unsubscribe;

Stop watching the repository.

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
