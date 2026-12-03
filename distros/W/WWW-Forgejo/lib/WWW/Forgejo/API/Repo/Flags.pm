# ABSTRACT: Forgejo Repo Flags API
# PODNAME: WWW::Forgejo::API::Repo::Flags

use strict;
use warnings;

package WWW::Forgejo::API::Repo::Flags;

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
    return $self->_repo_path('flags', @path);
}


sub list {
    my ($self) = @_;
    my $data = $self->client->get($self->_path_for);
    return [@$data];
}


sub add {
    my ($self, $flag) = @_;
    $self->client->put($self->_path_for(escape_component($flag)));
    return;
}


sub remove {
    my ($self, $flag) = @_;
    $self->client->delete($self->_path_for(escape_component($flag)));
    return;
}


sub check {
    my ($self, $flag) = @_;
    return $self->client->check($self->_path_for(escape_component($flag)));
}


sub replace {
    my ($self, %params) = @_;
    $self->client->put($self->_path_for, \%params);
    return;
}


sub remove_all {
    my ($self) = @_;
    $self->client->delete($self->_path_for);
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::Flags - Forgejo Repo Flags API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $flags = $repo->flags->list;

    $repo->flags->add('flag-name');

    $repo->flags->remove('flag-name');

    if ($repo->flags->check('flag-name')) { ... }

    $repo->flags->replace(flags => [ 'flag-one', 'flag-two' ]);

    $repo->flags->remove_all;

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/flags> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/flags>, which binds it to
that repository; every method then addresses that repository.

L</list> returns the flags as plain strings and L</check> a boolean; the
other methods return nothing.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $flags = $repo->flags->list;

List the flags of the repository, as strings in an arrayref.

=head2 add

    $repo->flags->add($flag);

Add a flag to the repository.

=head2 remove

    $repo->flags->remove($flag);

Remove a flag from the repository.

=head2 check

    my $bool = $repo->flags->check($flag);

Whether the repository has the given flag.

=head2 replace

    $repo->flags->replace(flags => [ 'flag-one', 'flag-two' ]);

Replace all flags of the repository with the given list. The named arguments
are sent as the JSON body.

=head2 remove_all

    $repo->flags->remove_all;

Remove all flags from the repository.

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
