# ABSTRACT: Forgejo Admin Cron API
# PODNAME: WWW::Forgejo::API::Admin::Cron

use strict;
use warnings;

package WWW::Forgejo::API::Admin::Cron;

use Moo;
use WWW::Forgejo::URL qw( escape_component );
use namespace::clean;

our $VERSION = '0.001';

has client => (is => 'ro', required => 1);



sub list {
    my ($self, %params) = @_;
    return $self->client->get('/admin/cron', params => \%params);
}


sub run {
    my ($self, $task) = @_;
    return $self->client->post('/admin/cron/' . escape_component($task));
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::Forgejo::API::Admin::Cron - Forgejo Admin Cron API

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $forgejo = WWW::Forgejo->new(url => 'https://forgejo.example.com', token => $token);

    my $tasks = $forgejo->admin->cron->list;

    $forgejo->admin->cron->run($tasks->[0]{name});

=head1 DESCRIPTION

The C</admin/cron> site administration endpoints: list the cron tasks of the
instance and trigger one. It is obtained through
L<WWW::Forgejo::API::Admin/cron>.

Methods return the decoded JSON response as plain Perl data.

=head2 client

The L<WWW::Forgejo> client the requests are sent through. Required.

=head2 list

    my $tasks = $forgejo->admin->cron->list;

List all cron tasks. Named arguments are sent as the query string of the
request.

=head2 run

    $forgejo->admin->cron->run($task_name);

Run a cron task (C<POST /admin/cron/{task}>).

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
