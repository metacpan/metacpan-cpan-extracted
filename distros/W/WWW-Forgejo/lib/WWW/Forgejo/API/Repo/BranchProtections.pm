# ABSTRACT: Forgejo Repo Branch Protections API
# PODNAME: WWW::Forgejo::API::Repo::BranchProtections

use strict;
use warnings;

package WWW::Forgejo::API::Repo::BranchProtections;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::BranchProtection;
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
    return $self->_repo_path('branch_protections', @path);
}

sub _protection {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::BranchProtection->new(
        client => $self->client,
        owner  => $self->owner,
        repo   => $self->repo,
        data   => $data,
    );
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get($self->_path_for, params => \%params);
    return [ map { $self->_protection($_) } @$data ];
}


sub get {
    my ($self, $name) = @_;
    return $self->_protection($self->client->get($self->_path_for(escape_component($name))));
}


sub create {
    my ($self, %params) = @_;
    return $self->_protection($self->client->post($self->_path_for, \%params));
}


sub update {
    my ($self, $name, %params) = @_;
    return $self->_protection($self->client->patch($self->_path_for(escape_component($name)), \%params));
}


sub edit { shift->update(@_) }


sub delete {
    my ($self, $name) = @_;
    return $self->client->delete($self->_path_for(escape_component($name)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Repo::BranchProtections - Forgejo Repo Branch Protections API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $repo    = $forgejo->repos->get('owner', 'repo-name');

    my $protections = $repo->branch_protections->list;

    my $protection = $repo->branch_protections->get('main');

    $protection = $repo->branch_protections->create(
        rule_name          => 'main',
        required_approvals => 1,
    );

=head1 DESCRIPTION

Controller for the C</repos/{owner}/{repo}/branch_protections> endpoints of one repository.
It is obtained through L<WWW::Forgejo::Entity::Repo/branch_protections>, which binds it to
that repository; every method then addresses that repository.

Depending on the method, results are L<WWW::Forgejo::Entity::BranchProtection>
objects or the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Owner (user or organization name) of the repository this controller works on.
Required.

=head2 repo

Name of the repository this controller works on. Required.

=head2 list

    my $protections = $repo->branch_protections->list;

List all branch protections as L<WWW::Forgejo::Entity::BranchProtection>
objects, in an arrayref. Named arguments are sent as the query string.

=head2 get

    my $protection = $repo->branch_protections->get($name);

Get a specific branch protection by its name.

=head2 create

    my $protection = $repo->branch_protections->create(
        rule_name          => 'main',
        required_approvals => 1,
    );

Create a new branch protection rule. The named arguments are sent as the JSON
body.

=head2 update

    my $protection = $repo->branch_protections->update($name, required_approvals => 2);

Update a branch protection rule. The named arguments are sent as the JSON body.

=head2 edit

Alias for L</update>.

=head2 delete

    $repo->branch_protections->delete($name);

Delete a branch protection rule.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Repo>, L<WWW::Forgejo::Entity::BranchProtection>, L<WWW::Forgejo>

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
