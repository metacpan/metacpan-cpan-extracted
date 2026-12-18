package Test2::Harness::UI::Request;
use strict;
use warnings;

our $VERSION = '0.001001';

use Carp qw/croak/;
use DateTime;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::UUID qw/uuid_lookup/;

use parent 'Plack::Request';

sub new {
    my $class  = shift;
    my %params = @_;

    my $env = delete $params{env} or croak "'env' is a required attribute";

    my $self = $class->SUPER::new($env);
    $self->{'config'} = delete $params{config} or croak "'config' is a required attribute";

    return $self;
}

sub orm { $_[0]->{config}->orm }

sub session {
    my $self = shift;

    return $self->{session} if $self->{session};

    my $orm = $self->orm;

    my $session;
    my $id = $self->cookies->{id};
    if (defined($id) && looks_like_uuid($id)) {
        $session = uuid_lookup($id, $self->{config}->legacy_uuid_lookup, sub { $orm->find(sessions => $_[0]) });
        $session = undef unless $session && $session->field('active');
    }

    $session ||= $orm->insert(sessions => {active => 1});

    $self->{session} = $session;

    # Vivify this
    $self->session_host;

    return $session;
}

sub session_host {
    my $self = shift;

    return $self->{session_host} if $self->{session_host};

    my $session = $self->session or return undef;

    # find_or_insert() finds the row another request inserted first, so two concurrent requests both get it.
    my $host = $self->{session_host} = $self->orm->find_or_insert(
        session_hosts => {
            session_id => $session->field('session_id'),
            address    => $self->address    // 'SOCKET',
            agent      => $self->user_agent // '',
        },
        by => [qw/session_id address agent/],
    );

    $self->_touch_host($host);

    return $host;
}

sub user {
    my $self = shift;

    return $self->{user} if exists $self->{user};
    return $self->{user} = $self->_find_user;
}

# The sweeper keeps sessions by when their hosts were last accessed. Writing that once a day is enough, and spares
# most requests a write.
sub _touch_host {
    my $self = shift;
    my ($host) = @_;

    my $now      = DateTime->now(time_zone => 'UTC');
    my $accessed = $host->field('accessed')->datetime;
    $accessed->set_time_zone('UTC') unless $accessed->time_zone->is_floating;
    return if $accessed->ymd ge $now->ymd;

    $host->update({accessed => $now});
}

sub _find_user {
    my $self = shift;

    return $self->orm->handle('users')->where({username => 'root'})->first
        if $self->{config}->single_user;

    my $host    = $self->session_host     or return undef;
    my $user_id = $host->field('user_id') or return undef;

    return $self->orm->find(users => $user_id);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Request - The request the web UI hands to controllers.

=head1 DESCRIPTION

A L<Plack::Request> that also finds the visitor's session and logged-in
user.

=head1 SYNOPSIS

    use Test2::Harness::UI::Request;
    use Test2::Harness::UI::Response qw/error/;

    my $req = Test2::Harness::UI::Request->new(env => $env, config => $config);

    my $user = $req->user or die error(401 => 'Login required');

=head1 ATTRIBUTES AND METHODS

=over 4

=item $req = Test2::Harness::UI::Request->new(env => $env, config => $config)

Builds the request from the PSGI environment. Both arguments are required.

=item $orm = $req->orm

Returns the L<Test2::Harness::UI::ORM> from the config.

=item $session = $req->session

Returns the sessions row named by the C<id> cookie. If the cookie is missing,
or names an unknown or inactive session, it inserts a new session.

=item $host = $req->session_host

Returns the session_hosts row for this session, client address, and user
agent, inserting it if needed. The first request of a day (UTC) also sets the
row's C<accessed> time, which the sweeper reads.

=item $user = $req->user

Returns the users row of the logged-in user, or undef if nobody is logged in.
In single-user mode it returns the C<root> user.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
