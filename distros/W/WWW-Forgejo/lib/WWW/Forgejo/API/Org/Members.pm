# ABSTRACT: Forgejo Organization Members API
# PODNAME: WWW::Forgejo::API::Org::Members

use strict;
use warnings;

package WWW::Forgejo::API::Org::Members;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);
has owner  => (is => 'ro', predicate => 'has_owner');


# /orgs/{org}/... for the organization this controller is bound to.
sub _org_path {
    my ($self, @path) = @_;
    my $org = $self->owner;
    croak "Organization name required" unless defined $org && length $org;
    return join '/', '/orgs', escape_component($org), @path;
}


sub list {
    my ($self, %params) = @_;
    return $self->client->get($self->_org_path('members'), params => \%params);
}


sub check {
    my ($self, $username) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->check($self->_org_path('members', escape_component($username)));
}


sub remove {
    my ($self, $username) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->delete($self->_org_path('members', escape_component($username)));
}


sub list_public {
    my ($self, %params) = @_;
    return $self->client->get($self->_org_path('public_members'), params => \%params);
}


sub check_public {
    my ($self, $username) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->check($self->_org_path('public_members', escape_component($username)));
}


sub publicize {
    my ($self, $username) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->put($self->_org_path('public_members', escape_component($username)));
}


sub conceal {
    my ($self, $username) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->delete($self->_org_path('public_members', escape_component($username)));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Org::Members - Forgejo Organization Members API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo  = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);
    my $org_name = 'my-org';
    my $org      = $forgejo->orgs->get($org_name);

    my $members = $org->members->list;

    my $is_member = $org->members->check($username);

    $org->members->remove($username);

=head1 DESCRIPTION

Controller for the C</orgs/{org}/members> and C</orgs/{org}/public_members> endpoints. It is obtained
through L<WWW::Forgejo::Entity::Org/members>.

The controller is bound to one organization: every method sends its request to
the organization the controller was obtained from (L</owner>). There is no
organization argument to pass.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 owner

Name of the organization this controller addresses. It is the
L<name|WWW::Forgejo::Entity::Org/name> of the organization the controller was
obtained from, and every method sends its request to it. A controller without
an owner croaks with C<Organization name required> when a method is called.
L</has_owner> tells whether it was passed to the constructor.

=head2 has_owner

    my $bool = $controller->has_owner;

True when an L</owner> was passed to the constructor.

=head2 list

    my $members = $org->members->list;

List all members of an organization. Further named arguments are sent as the
query string of the request.

=head2 check

    my $is_member = $org->members->check($username);

Check whether a user is a member of the organization (C<GET
/orgs/{org}/members/{username}>). Returns true or false.

=head2 remove

    $org->members->remove($username);

Remove a member from the organization.

=head2 list_public

    my $members = $org->members->list_public;

List the public members of an organization. Further named arguments are sent
as the query string of the request.

=head2 check_public

    my $is_public = $org->members->check_public($username);

Check whether a user is a public member of the organization (C<GET
/orgs/{org}/public_members/{username}>). Returns true or false.

=head2 publicize

    $org->members->publicize($username);

Make the membership of a user public.

=head2 conceal

    $org->members->conceal($username);

Make the membership of a user private.

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Org>, L<WWW::Forgejo::API::Orgs>, L<WWW::Forgejo>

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
