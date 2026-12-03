# ABSTRACT: Forgejo Admin Users API
# PODNAME: WWW::Forgejo::API::Admin::Users

use strict;
use warnings;

package WWW::Forgejo::API::Admin::Users;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);



sub list {
    my ($self, %params) = @_;
    return $self->client->get('/admin/users', params => \%params);
}


sub create {
    my ($self, %params) = @_;
    return $self->client->post('/admin/users', \%params);
}


sub edit {
    my ($self, $username, %params) = @_;
    return $self->client->patch('/admin/users/' . escape_component($username), \%params);
}


sub delete {
    my ($self, $username, %params) = @_;
    return $self->client->delete('/admin/users/' . escape_component($username), undef, params => \%params);
}


sub rename {
    my ($self, $username, $new_username) = @_;
    return $self->client->post('/admin/users/' . escape_component($username) . '/rename', { new_username => $new_username });
}


sub list_emails {
    my ($self, $username) = @_;
    return $self->client->get('/admin/users/' . escape_component($username) . '/emails');
}


sub delete_email {
    my ($self, $username, @emails) = @_;
    return $self->client->delete('/admin/users/' . escape_component($username) . '/emails', { emails => \@emails });
}


sub search_emails {
    my ($self, %params) = @_;
    return $self->client->get('/admin/emails/search', params => \%params);
}


sub add_key {
    my ($self, $username, %params) = @_;
    return $self->client->post('/admin/users/' . escape_component($username) . '/keys', \%params);
}


sub delete_key {
    my ($self, $username, $key_id) = @_;
    return $self->client->delete('/admin/users/' . escape_component($username) . '/keys/' . escape_component($key_id));
}


sub create_org_for {
    my ($self, $username, %params) = @_;
    return $self->client->post('/admin/users/' . escape_component($username) . '/orgs', \%params);
}


sub create_repo_for {
    my ($self, $username, %params) = @_;
    return $self->client->post('/admin/users/' . escape_component($username) . '/repos', \%params);
}


sub quota {
    my ($self, $username) = @_;
    return $self->client->get('/admin/users/' . escape_component($username) . '/quota');
}


sub set_quota_groups {
    my ($self, $username, @groups) = @_;
    return $self->client->post('/admin/users/' . escape_component($username) . '/quota/groups', { groups => \@groups });
}


sub list_tokens {
    my ($self, $username, %params) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->get(
        '/admin/users/' . escape_component($username) . '/tokens', params => \%params);
}


sub create_token {
    my ($self, $username, %params) = @_;
    croak "Username required" unless defined $username && length $username;
    return $self->client->post(
        '/admin/users/' . escape_component($username) . '/tokens', \%params);
}


sub delete_token {
    my ($self, $username, $token) = @_;
    croak "Username required" unless defined $username && length $username;
    croak "Token required" unless defined $token && length $token;
    my $path = join '/', '/admin/users', escape_component($username), 'tokens', escape_component($token);
    $self->client->delete($path);
    return 1;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Admin::Users - Forgejo Admin Users API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $users = $forgejo->admin->users->list;
    my $user  = $forgejo->admin->users->create(username => 'testuser', email => 'user@example.com');

    $forgejo->admin->users->rename('testuser', 'tester');

=head1 DESCRIPTION

The C</admin/users> site administration endpoints: create, edit, rename and
delete users and manage their emails, keys, organizations, repositories and
quota. It is obtained through L<WWW::Forgejo::API::Admin/users>.

To read a user's keys, organizations or repositories use
L<WWW::Forgejo::API::Users>; the admin API only has the write side.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $users = $forgejo->admin->users->list;

List all users. Named arguments are sent as the query string of the request.

The admin API has no call to read a single user; that is
L<WWW::Forgejo::API::Users/get> (C<< $forgejo->users->get($username) >>).

=head2 create

    my $user = $forgejo->admin->users->create(
        username => 'testuser',
        email    => 'user@example.com',
        password => 'secret',
    );

Create a new user; the API requires C<username> and C<email>. The key/value
pairs are sent as the JSON body.

=head2 edit

    my $user = $forgejo->admin->users->edit($username, full_name => 'New Name');

Edit an existing user (C<PATCH /admin/users/{username}>). The key/value
pairs are sent as the JSON body.

=head2 delete

    $forgejo->admin->users->delete($username);
    $forgejo->admin->users->delete($username, purge => 'true');

Delete a user. Named arguments are sent as the query string of the request.

=head2 rename

    $forgejo->admin->users->rename($username, $new_username);

Rename a user (C<POST /admin/users/{username}/rename>).

=head2 list_emails

    my $emails = $forgejo->admin->users->list_emails($username);

List the email addresses of a user.

=head2 delete_email

    $forgejo->admin->users->delete_email($username, 'old@example.com');

Delete one or more email addresses of a user (C<DELETE
/admin/users/{username}/emails>, the addresses travel in the request body).

=head2 search_emails

    my $results = $forgejo->admin->users->search_emails(q => 'example.com');

Search all email addresses of the instance (C<GET /admin/emails/search>);
C<q> is the search term. Named arguments are sent as the query string of the
request.

=head2 add_key

    my $key = $forgejo->admin->users->add_key($username, title => 'My Key', key => $public_key);

Add a public key to a user. The key/value pairs are sent as the JSON body.

=head2 delete_key

    $forgejo->admin->users->delete_key($username, $key_id);

Delete a public key from a user.

=head2 create_org_for

    my $org = $forgejo->admin->users->create_org_for($username, username => 'myorg');

Create an organization owned by a user; C<username> is the name of the
organization. The key/value pairs are sent as the JSON body.

=head2 create_repo_for

    my $repo = $forgejo->admin->users->create_repo_for($username, name => 'myrepo');

Create a repository for a user. The key/value pairs are sent as the JSON
body.

=head2 quota

    my $quota = $forgejo->admin->users->quota($username);

Get quota information for a user.

=head2 set_quota_groups

    $forgejo->admin->users->set_quota_groups($username, 'premium', 'staff');

Set the quota groups of a user to the given list (C<POST
/admin/users/{username}/quota/groups>).

=head2 list_tokens

    my $tokens = $forgejo->admin->users->list_tokens($username);

List the access tokens of a user (C<GET /admin/users/{username}/tokens>). Named
arguments are sent as the query string of the request.

=head2 create_token

    my $token = $forgejo->admin->users->create_token($username, name => 'My token');

Create an access token for a user (C<POST /admin/users/{username}/tokens>).
The key/value pairs are sent as the JSON body; the API takes the C<name> of
the token, the C<repositories> it may use and the C<scopes> it may have.

=head2 delete_token

    $forgejo->admin->users->delete_token($username, $token);

Delete an access token of a user
(C<DELETE /admin/users/{username}/tokens/{token}>).

=head1 SEE ALSO

L<WWW::Forgejo::API::Admin>, L<WWW::Forgejo>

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
