package CUDA::DriverAPI::Event;
use v5.40;
use Carp ();

our $VERSION = "v0.0.1";

# Created by CUDA::DriverAPI::Device->event.
sub _new ($class, $device, $handle, $key, $token, %info) {
    return bless { device => $device, handle => $handle, key => $key, token => $token, %info }, $class;
}

sub device ($self) { return $self->{device} // Carp::croak("The event has already been released") }
sub timing ($self) { return $self->{timing} }

sub record ($self, $stream = undef) {
    my $device = $self->_device;
    CUDA::DriverAPI::_event_record($device->_context, $self->{handle}, $device->_queue($stream, $self));
    $self->{recorded} = true unless $CUDA::DriverAPI::Graph::KEEP;    # graph event nodes carry no timing
    return $self;
}

sub synchronize ($self) {
    CUDA::DriverAPI::Graph::_refuse('Synchronizing');
    my $device = $self->_device;
    CUDA::DriverAPI::_event_synchronize($device->_context, $self->{handle});
    return $self;
}

sub is_done ($self) {
    CUDA::DriverAPI::Graph::_refuse('Querying an event');
    my $device = $self->_device;
    return CUDA::DriverAPI::_event_query($device->_context, $self->{handle}) ? true : false;
}

sub elapsed_since ($self, $start) {
    my $device = $self->_device;
    Carp::croak("Expected a CUDA::DriverAPI::Event") unless blessed $start && $start->isa(__PACKAGE__);
    for my $event ($start, $self) {
        Carp::croak("Timing is disabled for this event")   unless $event->{timing};
        Carp::croak("The event has not been recorded yet") unless $event->{recorded};
    }
    return CUDA::DriverAPI::_event_elapsed($device->_context, $start->_handle_for($device), $self->{handle});
}

sub release ($self) {
    my $device = delete $self->{device} or return false;
    $device->_release_resource($self->{key}, $self->{token});
    return true;
}

sub DESTROY ($self) {
    $self->release;
    return;
}

sub CLONE_SKIP { return 1 }

sub _device ($self) {
    my $device = $self->{device} // Carp::croak("The event has already been released");
    Carp::croak("The event has already been released") unless $device->_owns($self->{key}, $self->{token});
    $device->_context;    # croaks in a forked child
    return $device;
}

sub _handle_for ($self, $device) {
    my $own = $self->_device;
    Carp::croak("The event belongs to device " . $own->ordinal . ", not " . $device->ordinal)
        unless $own->ordinal == $device->ordinal;
    return $self->{handle};
}

1;

__END__

=encoding utf-8

=head1 NAME

CUDA::DriverAPI::Event - A marker in a stream, for ordering and timing

=head1 SYNOPSIS

    my $start = $dev->event->record($stream);
    $kernel->launch(%config, args => \@args, stream => $stream);
    my $end = $dev->event->record($stream);

    $end->synchronize;
    printf "%.3f ms\n", $end->elapsed_since($start);

=head1 DESCRIPTION

Returned by L<CUDA::DriverAPI::Device/event>. An event completes when the
work queued before it on its stream has finished.

=head1 METHODS

=over 4

=item C<< $event->record($stream) >>

Records the event at the current end of C<$stream> (default: the current
stream, see L<CUDA::DriverAPI::Device/with_stream>, or the legacy default
stream). Returns the event.

=item C<< $event->synchronize >>

Waits until the event has completed. Returns the event.

=item C<< $event->is_done >>

True if the event has completed (or was never recorded).

=item C<< $event->elapsed_since($start) >>

The time in milliseconds between C<$start> and this event, both recorded and
completed, and created with timing (the default).

=item C<< $event->timing >>

Whether the event was created with timing.

=item C<< $event->device >>

The L<CUDA::DriverAPI::Device> it belongs to.

=item C<< $event->release >>

Destroys the event now. Returns false if already released.

=back

=cut
