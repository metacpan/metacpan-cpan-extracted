# ABSTRACT: Forgejo Admin Runners API
# PODNAME: WWW::Forgejo::API::Admin::Runners

use strict;
use warnings;

package WWW::Forgejo::API::Admin::Runners;

use Moo;
use Carp qw(croak);
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);



sub list {
    my ($self, %params) = @_;
    return $self->client->get('/admin/actions/runners', params => \%params);
}


sub get {
    my ($self, $runner_id) = @_;
    return $self->client->get('/admin/actions/runners/' . escape_component($runner_id));
}


sub delete {
    my ($self, $runner_id) = @_;
    return $self->client->delete('/admin/actions/runners/' . escape_component($runner_id));
}


sub registration_token {
    my ($self) = @_;
    return $self->client->get('/admin/actions/runners/registration-token');
}


sub create {
    my ($self, %params) = @_;
    croak "Runner name required" unless $params{name};
    return $self->client->post('/admin/actions/runners', \%params);
}


sub jobs {
    my ($self, %params) = @_;
    return $self->client->get('/admin/actions/runners/jobs', params => \%params);
}


sub global_jobs {
    my ($self, %params) = @_;
    return $self->client->get('/admin/runners/jobs', params => \%params);
}


sub global_registration_token {
    my ($self) = @_;
    return $self->client->get('/admin/runners/registration-token');
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Admin::Runners - Forgejo Admin Runners API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $runners = $forgejo->admin->runners->list;
    my $token   = $forgejo->admin->runners->registration_token;

=head1 DESCRIPTION

The C</admin/actions/runners> site administration endpoints for instance-wide
Actions runners. It is obtained through L<WWW::Forgejo::API::Admin/runners>.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $runners = $forgejo->admin->runners->list;

List the instance-wide Actions runners. Named arguments are sent as the
query string of the request.

=head2 get

    my $runner = $forgejo->admin->runners->get($runner_id);

Get a specific runner by ID.

=head2 delete

    $forgejo->admin->runners->delete($runner_id);

Delete a runner.

=head2 registration_token

    my $token = $forgejo->admin->runners->registration_token;

Get the token for registering an instance-wide runner.

=head2 create

    my $runner = $forgejo->admin->runners->create(
        name => 'my-runner',
    );

Register a new global runner (C<POST /admin/actions/runners>). The key/value
pairs are sent as the JSON body; the API takes the C<name> of the runner, its
C<description> and whether it is C<ephemeral>.

=head2 jobs

    my $jobs = $forgejo->admin->runners->jobs;

List the jobs of the runners of the instance
(C<GET /admin/actions/runners/jobs>). Named arguments are sent as the query
string of the request (C<labels>).

=head2 global_jobs

    my $jobs = $forgejo->admin->runners->global_jobs;

List the jobs of the global runners of the instance
(C<GET /admin/runners/jobs>). Named arguments are sent as the query string of
the request (C<labels>).

Forgejo 15 has deprecated this call in favour of L</jobs>.

=head2 global_registration_token

    my $token = $forgejo->admin->runners->global_registration_token;

Get the token for registering a global runner
(C<GET /admin/runners/registration-token>).

Forgejo 15 has deprecated this call in favour of L</registration_token>.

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
