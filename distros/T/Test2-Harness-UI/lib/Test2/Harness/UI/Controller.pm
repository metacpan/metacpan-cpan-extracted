package Test2::Harness::UI::Controller;
use strict;
use warnings;

our $VERSION = '0.001001';

use Carp qw/croak/;

use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::UUID qw/uuid_lookup/;
use Test2::Harness::UI::Response qw/error/;

use Object::HashBase qw/<request <config/;

sub uses_session { 1 }

sub init {
    my $self = shift;

    croak "'request' is a required attribute" unless $self->{+REQUEST};
    croak "'config' is a required attribute"  unless $self->{+CONFIG};
}

sub title  { 'Test2-Harness-UI' }
sub handle { error(501) }

sub orm { $_[0]->{+CONFIG}->orm }

sub find_uuid {
    my $self = shift;
    my ($table, $id) = @_;

    return undef unless defined($id) && looks_like_uuid($id);

    my $orm = $self->orm;
    return uuid_lookup($id, $self->{+CONFIG}->legacy_uuid_lookup, sub { $orm->find($table => $_[0]) });
}

sub find_job {
    my $self = shift;
    my ($id, $try) = @_;

    return undef unless defined($id) && looks_like_uuid($id);

    my $orm    = $self->orm;
    my $latest = sub { $orm->handle('jobs')->where({job_id => $_[0]})->order_by({-desc => 'job_try'})->one };

    my $find;
    if (defined($try) && length($try)) {
        $find = $try == -1 ? $latest : sub { $orm->handle('jobs')->where({job_id => $_[0], job_try => $try})->first };
    }
    else {
        $find = sub { $orm->find(jobs => $_[0]) || $latest->($_[0]) };
    }

    return uuid_lookup($id, $self->{+CONFIG}->legacy_uuid_lookup, $find);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller - The base class of the web controllers.

=head1 DESCRIPTION

Holds the request and the config, and finds rows by the ids that arrive in
URLs and forms.

=head1 SYNOPSIS

    package Test2::Harness::UI::Controller::Example;
    use parent 'Test2::Harness::UI::Controller';
    use Test2::Harness::UI::Response qw/resp error/;

    sub handle {
        my $self = shift;
        my ($route) = @_;

        my $run = $self->find_uuid(runs => $route->{id}) or die error(404 => 'Invalid Run');
        my $job = $self->find_job($route->{job}, $route->{try});

        my $res = resp(200);
        $res->content_type('application/json');
        $res->raw_body($run);
        return $res;
    }

=head1 ATTRIBUTES AND METHODS

=over 4

=item $res = $controller->handle(\%route)

Handles the request and returns a L<Test2::Harness::UI::Response>, or dies
with one from C<error()>. C<\%route> holds the route's placeholders and
flags. Subclasses write this. The base returns a 501 error.

=item $title = $controller->title

Returns the page title. The default is C<Test2-Harness-UI>.

=item $bool = $class->uses_session

Returns true if the UI loads the session before C<handle()> and sets its
cookie. The default is true.

=item $req = $controller->request

Returns the L<Test2::Harness::UI::Request>.

=item $config = $controller->config

Returns the L<Test2::Harness::UI::Config>.

=item $orm = $controller->orm

Returns the L<Test2::Harness::UI::ORM> from the config.

=item $row = $controller->find_uuid($table, $id)

Returns the row of the table whose primary key is C<$id>, or undef. With
legacy UUID lookup on, a miss is retried with the id an older MySQL install
stored (L<Test2::Harness::UI::UUID>).

=item $job = $controller->find_job($id)

=item $job = $controller->find_job($id, $try)

Returns a job, or undef. Without C<$try>, C<$id> is a job key, or a job id
whose latest try is returned. With C<$try>, C<$id> is a job id, and C<-1>
asks for the latest try. Legacy ids are retried as C<find_uuid()> does.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
F<http://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist@cpan.orgE<gt>

=back

=head1 COPYRIGHT

Copyright 2019 Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See F<http://dev.perl.org/licenses/>

=cut
