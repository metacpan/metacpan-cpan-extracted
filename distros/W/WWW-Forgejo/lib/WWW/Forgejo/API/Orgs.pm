# ABSTRACT: Forgejo Organizations API
# PODNAME: WWW::Forgejo::API::Orgs

use strict;
use warnings;

package WWW::Forgejo::API::Orgs;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use WWW::Forgejo::Entity::Org;
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);


sub _org {
    my ($self, $data) = @_;
    return WWW::Forgejo::Entity::Org->new(client => $self->client, data => $data);
}


sub list {
    my ($self, %params) = @_;
    my $data = $self->client->get('/orgs', params => \%params);
    return [ map { $self->_org($_) } @{$data} ];
}


sub get {
    my ($self, $org) = @_;
    croak "Organization name required" unless defined $org && length $org;
    return $self->_org($self->client->get("/orgs/" . escape_component($org)));
}


sub create {
    my ($self, %params) = @_;
    croak "Organization username required" unless $params{username};
    return $self->_org($self->client->post('/orgs', \%params));
}


sub edit {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless $org;
    return $self->_org($self->client->patch("/orgs/" . escape_component($org), \%params));
}


sub delete {
    my ($self, $org) = @_;
    croak "Organization name required" unless $org;
    return $self->client->delete("/orgs/" . escape_component($org));
}


sub rename {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless $org;
    croak "New name required" unless $params{new_name};
    return $self->client->post("/orgs/" . escape_component($org) . "/rename", \%params);
}


sub set_avatar {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless defined $org && length $org;
    croak "Avatar image required" unless defined $params{image} && length $params{image};
    $self->client->post("/orgs/" . escape_component($org) . "/avatar", \%params);
    return 1;
}


sub delete_avatar {
    my ($self, $org) = @_;
    croak "Organization name required" unless defined $org && length $org;
    $self->client->delete("/orgs/" . escape_component($org) . "/avatar");
    return 1;
}


sub activities {
    my ($self, $org, %params) = @_;
    croak "Organization name required" unless defined $org && length $org;
    return $self->client->get(
        "/orgs/" . escape_component($org) . "/activities/feeds", params => \%params);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Orgs - Forgejo Organizations API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $org  = $forgejo->orgs->get('my-org');
    my $orgs = $forgejo->orgs->list;
    my $new  = $forgejo->orgs->create(username => 'another-org');

=head1 DESCRIPTION

The C</orgs> endpoints. Available as C<< $forgejo->orgs >>.

Organizations are returned as L<WWW::Forgejo::Entity::Org> objects (L</list>
returns an arrayref of them), which in turn give access to the
per-organization controllers (members, teams, hooks, labels, ...).

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $orgs = $forgejo->orgs->list;
    my $orgs = $forgejo->orgs->list(limit => 50);

List the organizations of the instance (C<GET /orgs>). Named arguments are sent
as the query string of the request. Returns an arrayref of
L<WWW::Forgejo::Entity::Org> objects.

=head2 get

    my $org = $forgejo->orgs->get($org_name);

Get a specific organization by name. Returns a L<WWW::Forgejo::Entity::Org>.

=head2 create

    my $org = $forgejo->orgs->create(
        username    => 'my-org',
        description => 'My organization',
    );

Create a new organization (C<POST /orgs>). The key/value pairs are sent as the
JSON body; C<username>, the name of the organization, is required. Returns a
L<WWW::Forgejo::Entity::Org>.

=head2 edit

    my $org = $forgejo->orgs->edit($org_name, description => 'Updated description');

Edit an organization (C<PATCH /orgs/{org}>). The key/value pairs are sent as the
JSON body. Returns a L<WWW::Forgejo::Entity::Org>.

=head2 delete

    $forgejo->orgs->delete($org_name);

Delete an organization.

=head2 rename

    $forgejo->orgs->rename($org_name, new_name => 'new-org-name');

Rename an organization (C<POST /orgs/{org}/rename>). C<new_name> is required.
Returns the decoded response.

=head2 set_avatar

    $forgejo->orgs->set_avatar('my-org', image => $base64);

Set the avatar of an organization (C<POST /orgs/{org}/avatar>). The named
arguments are sent as the JSON body; the API expects the image in C<image>, as
a base64 encoded string. Returns true.

=head2 delete_avatar

    $forgejo->orgs->delete_avatar('my-org');

Delete the avatar of an organization (C<DELETE /orgs/{org}/avatar>); the
organization gets the default avatar. Returns true.

=head2 activities

    my $activities = $forgejo->orgs->activities('my-org');

Get the activity feed of an organization
(C<GET /orgs/{org}/activities/feeds>). Further named arguments are sent as the
query string of the request (C<date>, C<page>, C<limit>).

=head1 SEE ALSO

L<WWW::Forgejo::Entity::Org>, L<WWW::Forgejo>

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
