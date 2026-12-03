# ABSTRACT: Forgejo Admin Hooks API
# PODNAME: WWW::Forgejo::API::Admin::Hooks

use strict;
use warnings;

package WWW::Forgejo::API::Admin::Hooks;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);



sub list {
    my ($self, %params) = @_;
    return $self->client->get('/admin/hooks', params => \%params);
}


sub get {
    my ($self, $id) = @_;
    return $self->client->get('/admin/hooks/' . escape_component($id));
}


sub create {
    my ($self, %params) = @_;
    return $self->client->post('/admin/hooks', \%params);
}


sub edit {
    my ($self, $id, %params) = @_;
    return $self->client->patch('/admin/hooks/' . escape_component($id), \%params);
}


sub delete {
    my ($self, $id) = @_;
    return $self->client->delete('/admin/hooks/' . escape_component($id));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Admin::Hooks - Forgejo Admin Hooks API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $hooks = $forgejo->admin->hooks->list;
    my $hook  = $forgejo->admin->hooks->get($id);

=head1 DESCRIPTION

The C</admin/hooks> site administration endpoints for system-wide webhooks.
It is obtained through L<WWW::Forgejo::API::Admin/hooks>.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $hooks = $forgejo->admin->hooks->list;

List all system-wide hooks. Named arguments are sent as the query string of
the request. Forgejo 15 lists only the system webhooks here; a hook made with
L</create> is not one of them and does not show up, though L</get>, L</edit>
and L</delete> reach it.

=head2 get

    my $hook = $forgejo->admin->hooks->get($id);

Get a specific hook by ID.

=head2 create

    my $hook = $forgejo->admin->hooks->create(
        type   => 'forgejo',
        config => { url => 'https://example.com/hook', content_type => 'json' },
    );

Create a new system hook; the API requires C<type> and C<config>. The
key/value pairs are sent as the JSON body.

=head2 edit

    my $hook = $forgejo->admin->hooks->edit($id, active => \0);

Edit an existing hook (C<PATCH /admin/hooks/{id}>). The key/value pairs are
sent as the JSON body.

=head2 delete

    $forgejo->admin->hooks->delete($id);

Delete a hook.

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
