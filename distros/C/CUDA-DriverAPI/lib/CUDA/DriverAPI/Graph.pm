package CUDA::DriverAPI::Graph;
use v5.40;
use Carp ();

our $VERSION = "v0.1.0";

# While a stream captures, the objects that captured work uses (programs,
# buffers, host buffers, events, graphs) are collected here by address, so
# that the graph can keep them alive: a graph replays raw pointers and
# functions.
our $KEEP;

# The handle of the stream being captured: work queued elsewhere during a
# capture would run at once instead of being recorded.
our $CAPTURE_STREAM;

# The host buffers that captured copies read or write: host access to them
# waits for each launch of the graph.
our $COPIED;

# Releases requested during a capture, run once it has ended.
our $DEFERRED;

# A number for each capture, so that an event knows which capture recorded it.
our $CAPTURE_ID = 0;
my $captures = 0;
sub _next_capture_id { return ++$captures }

# Created by CUDA::DriverAPI::Stream->capture.
sub _new ($class, $device, $handles, $key, $token, $keep, $copied) {
    return bless {
        device  => $device,
        handles => $handles,
        key     => $key,
        token   => $token,
        keep    => $keep,
        copied  => $copied,
    }, $class;
}

sub device ($self) { return $self->{device} // Carp::croak("The graph has already been released") }

sub launch ($self, %args) {
    Carp::croak("A graph cannot be launched during a capture") if $KEEP;
    CUDA::DriverAPI::Device::_check_keys(\%args, qw(stream));
    my $device = $self->_device;
    $_->_device for grep { $_->can('_device') } @{ $self->{keep} };    # nothing it uses has been released
    my $stream = $device->_stream_handle($args{stream});

    # Host buffers the graph copies from or to wait for it before host access.
    my @pending = map { [ $_, $_->_pending_event($stream, 'write') ] } @{ $self->{copied} };
    CUDA::DriverAPI::_graph_launch($device->_context, $self->{handles}[1], $stream);
    $_->[0]->_record_pending($stream, $_->[1]) for @pending;

    return $self;
}

sub release ($self) {
    my $device = delete $self->{device} or return false;

    # The objects the graph kept alive go after the graph, even if destroying
    # it failed (Device::destroy retries that without them).
    my $live;
    try {
        $live = $device->_release_resource($self->{key}, $self->{token});
    }
    catch ($e) {
        $self->@{qw(keep copied)} = ([], []);
        die $e;
    }
    $self->@{qw(keep copied)} = ([], []);
    return $live;
}

sub DESTROY ($self) {
    $self->release;
    return;
}

sub CLONE_SKIP { return 1 }

sub _device ($self) {
    my $device = $self->{device} // Carp::croak("The graph has already been released");
    Carp::croak("The graph has already been released") unless $device->_owns($self->{key}, $self->{token});
    $device->_context;    # croaks in a forked child
    return $device;
}

# Croaks during a capture, for calls that would wait for or change the device.
sub _refuse ($what) {
    Carp::croak("$what is not allowed during a capture") if $KEEP;
    return;
}

# Remembers objects used by work queued during a capture.
sub _keep (@objects) {
    return unless $KEEP;
    $KEEP->{ refaddr $_ } = $_ for grep { blessed $_ } @objects;
    return;
}

# Each handle is forgotten once destroyed, so that a retry after a failure
# (Device::destroy keeps the record) destroys only what is left.
sub _destroy_handles ($ctx, $handles) {
    my $error;

    # The exec first: it was instantiated from the graph.
    for my $step ([ 1, \&CUDA::DriverAPI::_graph_exec_destroy ], [ 0, \&CUDA::DriverAPI::_graph_destroy ]) {
        my ($i, $destroy) = @$step;
        next unless $handles->[$i];
        try {
            $destroy->($ctx, $handles->[$i]);
            $handles->[$i] = 0;
        }
        catch ($e) {
            $error //= $e;    # report the first failure
        }
    }
    die $error if defined $error;
    return;
}

1;

__END__

=encoding utf-8

=head1 NAME

CUDA::DriverAPI::Graph - Recorded device work, replayed with one call

=head1 SYNOPSIS

    my $stream = $dev->stream;
    my $graph  = $stream->capture(sub {
        $step->($a, $b) for 1 .. 100;    # recorded, not run
        $b->fill(0);
    });

    $graph->launch(stream => $stream) for 1 .. 1000;
    $stream->synchronize;

=head1 DESCRIPTION

Returned by L<CUDA::DriverAPI::Stream/capture>. A graph replays the recorded
kernel launches, fills and copies with the same arguments, at a fraction of
the cost of launching them one by one, which matters in Perl where each
launch has its own overhead.

The graph keeps the programs and buffers used by the recorded work alive, and
C<launch> croaks if one of them was freed or released explicitly.

Events recorded during the capture order the replayed work but carry no
timing, and cannot be waited for or queried outside the capture until they
are recorded again; to time a graph, record events on the stream around
C<launch>.

=head1 METHODS

=over 4

=item C<< $graph->launch(stream => $stream) >>

Queues the recorded work on C<$stream> (default: the current stream, see
L<CUDA::DriverAPI::Device/with_stream>, or the legacy default stream).
Asynchronous like a kernel launch. Returns the graph.

=item C<< $graph->device >>

The L<CUDA::DriverAPI::Device> it belongs to.

=item C<< $graph->release >>

Destroys the graph now. Returns false if it was already released, including
by L<CUDA::DriverAPI::Device/destroy>.

=back

=cut
