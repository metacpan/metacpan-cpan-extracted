use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::AppConfiguration::CreateSnapshotOperation {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);
    use Time::HiRes ();

    field $snapshot       :param :reader;
    field $poll_operation :param;
    field $get_snapshot   :param;
    field $clock          :param = undef;
    field $sleeper        :param = undef;
    field $completed      :reader = 0;

    ADJUST {
        croak 'CreateSnapshotOperation requires a ConfigurationSnapshot'
            unless blessed($snapshot)
            && $snapshot->isa('Azure::SDK::AppConfiguration::ConfigurationSnapshot');
        croak 'CreateSnapshotOperation poll_operation must be a code reference'
            unless ref $poll_operation eq 'CODE';
        croak 'CreateSnapshotOperation get_snapshot must be a code reference'
            unless ref $get_snapshot eq 'CODE';
        croak 'CreateSnapshotOperation clock must be a code reference'
            if defined $clock && ref $clock ne 'CODE';
        croak 'CreateSnapshotOperation sleeper must be a code reference'
            if defined $sleeper && ref $sleeper ne 'CODE';
        $clock //= sub { Time::HiRes::time() };
        $sleeper //= sub ($seconds) { Time::HiRes::sleep($seconds) };
        $completed = 1 if $snapshot->status eq 'ready';
    }

    method update_status () {
        return $snapshot if $completed;
        my $result = $poll_operation->();
        croak 'Snapshot operation poll result must be a hash reference'
            unless ref $result eq 'HASH';
        my $status = $result->{status} // '';
        if (lc($status) eq 'succeeded') {
            $snapshot = $get_snapshot->();
            $completed = 1;
            return $snapshot;
        }
        if (lc($status) eq 'failed' || lc($status) eq 'canceled') {
            my $error = ref $result->{error} eq 'HASH' ? $result->{error} : {};
            my $canceled = lc($status) eq 'canceled';
            require Azure::SDK::Core::Error;
            Azure::SDK::Core::Error->new(
                message => $error->{message} // ($canceled
                    ? 'App Configuration snapshot creation was canceled'
                    : 'App Configuration snapshot creation failed'),
                code    => $error->{code} // ($canceled ? 'Canceled' : undef),
            )->throw;
        }
        return $snapshot;
    }

    method wait_for_completion (%options) {
        my %allowed = map { $_ => 1 } qw(poll_interval timeout);
        my @unknown = sort grep { !$allowed{$_} } keys %options;
        croak 'Unknown snapshot wait option(s): ' . join(', ', @unknown)
            if @unknown;
        my $poll_interval = $options{poll_interval} // 1;
        my $timeout = $options{timeout} // 60;
        croak 'Snapshot poll_interval must be a non-negative number'
            unless defined $poll_interval && !ref $poll_interval
            && $poll_interval =~ /\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/;
        croak 'Snapshot timeout must be a positive number'
            unless defined $timeout && !ref $timeout
            && $timeout =~ /\A(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)\z/
            && $timeout > 0;

        my $deadline = $clock->() + $timeout;
        while (!$completed) {
            croak 'App Configuration snapshot creation timed out'
                if $clock->() >= $deadline;
            $self->update_status;
            last if $completed;
            my $remaining = $deadline - $clock->();
            croak 'App Configuration snapshot creation timed out'
                if $remaining <= 0;
            my $delay = $poll_interval < $remaining
                ? $poll_interval
                : $remaining;
            $sleeper->($delay) if $delay > 0;
        }
        return $snapshot;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::CreateSnapshotOperation - snapshot create poller

=head1 DESCRIPTION

Tracks an asynchronous App Configuration snapshot creation request. Polling is
bounded by an absolute deadline. Each delay is capped to the remaining timeout,
and no new poll starts after the deadline.

=head1 CONSTRUCTOR

=head2 new

Requires C<snapshot>, C<poll_operation>, and C<get_snapshot>. C<snapshot> must
be an L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>; both operations
must be code references. Optional C<clock> and C<sleeper> callbacks replace the
high-resolution system clock and sleep implementation.

=head1 METHODS

=head2 update_status

Polls once and returns the current snapshot. A successful operation fetches and
returns the final snapshot. Failed or canceled operations throw an
L<Azure::SDK::Core::Error>.

=head2 wait_for_completion

    my $snapshot = $operation->wait_for_completion(
            poll_interval => 1,
            timeout       => 60,
    );

Polls until the operation completes or the timeout expires. C<poll_interval>
defaults to one second and C<timeout> defaults to 60 seconds.

=head1 ACCESSORS

=head2 snapshot

Returns the latest snapshot model held by the operation.

=head2 completed

Returns true after the operation reaches C<Succeeded> or when its initial
snapshot is already C<ready>.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>,
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>

=cut