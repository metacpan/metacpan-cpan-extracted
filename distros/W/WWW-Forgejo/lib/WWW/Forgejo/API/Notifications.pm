# ABSTRACT: Forgejo Notifications API
# PODNAME: WWW::Forgejo::API::Notifications

use strict;
use warnings;

package WWW::Forgejo::API::Notifications;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);


sub _repo_path {
    my ($self, $owner, $repo) = @_;
    return join '/', '/repos', escape_component($owner), escape_component($repo), 'notifications';
}


sub list {
    my ($self, %params) = @_;
    return $self->client->get('/notifications', params => \%params);
}


sub check {
    my ($self) = @_;
    return $self->client->get('/notifications/new');
}


sub get_thread {
    my ($self, $thread_id) = @_;
    return $self->client->get("/notifications/threads/" . escape_component($thread_id));
}


sub mark_read {
    my ($self, %params) = @_;
    return $self->client->put('/notifications', undef, params => \%params);
}


sub mark_read_thread {
    my ($self, $thread_id, %params) = @_;
    return $self->client->patch("/notifications/threads/" . escape_component($thread_id), undef, params => \%params);
}


sub list_for_repo {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->get($self->_repo_path($owner, $repo), params => \%params);
}


sub mark_read_repo {
    my ($self, $owner, $repo, %params) = @_;
    return $self->client->put($self->_repo_path($owner, $repo), undef, params => \%params);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Notifications - Forgejo Notifications API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $notifications = $forgejo->notifications->list;
    my $new           = $forgejo->notifications->check;

    $forgejo->notifications->mark_read;

=head1 DESCRIPTION

The C</notifications> endpoints of the authenticated user, including the
per-repository notification endpoints. Available as
C<< $forgejo->notifications >>.

All methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $notifications = $forgejo->notifications->list;
    my $notifications = $forgejo->notifications->list(all => 'true');

List the notification threads of the current user (C<GET /notifications>).
Named arguments are sent as the query string of the request.

=head2 check

    my $new = $forgejo->notifications->check;

Check whether unread notifications exist (C<GET /notifications/new>). Returns
the decoded response, which carries the number of unread notifications.

=head2 get_thread

    my $thread = $forgejo->notifications->get_thread($thread_id);

Get one notification thread (C<GET /notifications/threads/{id}>).

=head2 mark_read

    $forgejo->notifications->mark_read;
    $forgejo->notifications->mark_read(last_read_at => $timestamp);

Mark the notification threads as read (C<PUT /notifications>). Named arguments
are sent as the query string of the request.

=head2 mark_read_thread

    $forgejo->notifications->mark_read_thread($thread_id);

Mark a specific thread as read (C<PATCH /notifications/threads/{id}>). Further
named arguments are sent as the query string of the request.

=head2 list_for_repo

    my $notifications = $forgejo->notifications->list_for_repo($owner, $repo);
    my $notifications = $forgejo->notifications->list_for_repo($owner, $repo, all => 'true');

List the notification threads of the current user in one repository
(C<GET /repos/{owner}/{repo}/notifications>). Further named arguments are sent
as the query string of the request.

=head2 mark_read_repo

    $forgejo->notifications->mark_read_repo($owner, $repo);
    $forgejo->notifications->mark_read_repo($owner, $repo, last_read_at => $timestamp);

Mark the notification threads of a repository as read
(C<PUT /repos/{owner}/{repo}/notifications>). Further named arguments are sent
as the query string of the request.

=head1 SEE ALSO

L<WWW::Forgejo>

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
