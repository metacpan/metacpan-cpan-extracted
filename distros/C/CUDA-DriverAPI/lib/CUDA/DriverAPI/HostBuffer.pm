package CUDA::DriverAPI::HostBuffer;
use v5.40;
use Carp ();
use parent -norequire, 'CUDA::DriverAPI::Memory';

our $VERSION = "v0.1.0";

# Created by CUDA::DriverAPI::Device->host_buffer: page-locked host memory,
# which the device copies to and from asynchronously.
sub _new ($class, $device, $ptr, $size, $key, $token) {
    return bless { device => $device, ptr => $ptr, size => $size, key => $key, token => $token }, $class;
}

sub device ($self) {
    return $self->{device} // Carp::croak("The host buffer has already been freed");
}

sub free ($self) {
    my $device = delete $self->{device} or return false;
    return $device->_release_resource($self->{key}, $self->{token});
}

sub DESTROY ($self) {
    $self->free;
    return;
}

sub CLONE_SKIP { return 1 }

sub _device ($self) {
    my $device = $self->{device} // Carp::croak("The host buffer has already been freed");
    Carp::croak("The host buffer has already been freed") unless $device->_owns($self->{key}, $self->{token});
    $device->_context;    # croaks in a forked child
    return $device;
}

# Asynchronous copies from or to this memory record an event on their stream
# (one per stream and kind, so copies on several streams are all waited for).
# A copy that writes this memory ('write': copy_to, graphs) makes every host
# access wait; one that only reads it ('read': copy_from) makes host writes
# wait. $self->{waiting}{$kind}{$stream handle} holds the events.

# The device, once the copies that conflict with a host access ('read' or
# 'write') have finished. A wait is dropped only after it succeeded.
sub _ready ($self, $access) {
    my $device  = $self->_device;
    my @kinds   = $access eq 'write' ? qw(read write) : qw(write);
    my @pending = map {
        my $kind = $_;
        map { [ $kind, $_ ] } sort keys %{ $self->{waiting}{$kind} // {} }
    } @kinds;
    return $device unless @pending;

    CUDA::DriverAPI::Graph::_refuse('Waiting for a copy of a host buffer');
    for my $entry (@pending) {
        my ($kind, $handle) = @$entry;
        CUDA::DriverAPI::_event_synchronize($device->_context, $self->{waiting}{$kind}{$handle}{handle});
        delete $self->{waiting}{$kind}{$handle};    # and its event, so they do not pile up
    }
    return $device;
}

# _pending_event runs before the copy is queued and does everything that can
# fail; _record_pending runs after it. During a capture nothing runs yet: the
# buffer is noted for Graph->launch instead.
sub _pending_event ($self, $handle, $kind) {
    return if $CUDA::DriverAPI::Graph::KEEP;
    my $device = $self->_device;
    return [ $device->_context, $kind, $self->{waiting}{$kind}{$handle} // $device->event(timing => 0) ];
}

sub _record_pending ($self, $handle, $pending) {
    unless ($pending) {
        $CUDA::DriverAPI::Graph::COPIED->{ refaddr $self } = $self if $CUDA::DriverAPI::Graph::COPIED;
        return;
    }
    my ($ctx, $kind, $event) = @$pending;
    try {
        CUDA::DriverAPI::_event_record($ctx, $event->{handle}, $handle);
    }
    catch ($e) {

        # The copy is queued but cannot be tracked: wait for it here rather
        # than let a later host access race with it.
        try { CUDA::DriverAPI::_stream_synchronize($ctx, $handle) } catch ($ignored) {
        }
        die $e;
    }
    $self->{waiting}{$kind}{$handle} = $event;
    return;
}

# The host pointer to copy from or to with $device.
sub _host_ptr ($self, $device) {
    my $own = $self->_device;
    Carp::croak("The host buffer belongs to device " . $own->ordinal . ", not " . $device->ordinal)
        unless $own->ordinal == $device->ordinal;
    return $self->{ptr};
}

sub _check_stream ($self, $stream) {
    Carp::croak("A host buffer is read and written directly, without a stream") if defined $stream;
    return;
}

sub _put ($self, $data, $offset, $stream) {
    $self->_ready('write');
    my $room = $offset < $self->{size} ? $self->{size} - $offset : 0;    # never wraps around as a UV
    CUDA::DriverAPI::_host_write($self->{ptr} + $offset, $data, $room);
    return;
}

sub _get ($self, $offset, $size, $stream) {
    $self->_ready('read');
    return CUDA::DriverAPI::_host_read($self->{ptr} + $offset, $size);
}

sub _get_into ($self, $ref, $stream) {
    $self->_ready('read');
    CUDA::DriverAPI::_host_read_into($self->{ptr}, $$ref, $self->{size});
    return;
}

sub _array_put ($self, $array, $type, $rank, $stream, $truncate) {
    my $device = $self->_ready('write');
    return CUDA::DriverAPI::_write_array($device->_context, $self->{ptr}, $self->{size}, $array, $type, $rank, 0, 1,
        $truncate);
}

sub _array_get ($self, $type, $dims, $into, $stream) {
    my $device = $self->_ready('read');
    return CUDA::DriverAPI::_read_array($device->_context, $self->{ptr}, $self->{size}, $type, $dims, $into, 0, 1);
}

1;

__END__

=encoding utf-8

=for stopwords ndarray ndarrays

=head1 NAME

CUDA::DriverAPI::HostBuffer - Page-locked host memory for asynchronous copies

=head1 SYNOPSIS

    my $stream = $dev->stream;
    my $host   = $dev->host_buffer(size => 4 * $n);
    my $buffer = $dev->buffer(size => 4 * $n);

    $host->write_array(\@values, type => 'f32');
    $buffer->copy_from($host, stream => $stream);    # returns at once
    $kernel->launch(grid => ($n + 255) >> 8, block => 256, args => [ $buffer, $n ], stream => $stream);
    $buffer->copy_to($host, stream => $stream);
    my $result = $host->read_array(type => 'f32', dims => [$n]);

=head1 DESCRIPTION

Host memory allocated by L<CUDA::DriverAPI::Device/host_buffer>. The driver
copies page-locked memory without staging it, so
L<CUDA::DriverAPI::Buffer/copy_from> and L<CUDA::DriverAPI::Buffer/copy_to>
with a host buffer return before the copy has finished and overlap with work
on other streams.

Host access waits for the copies still using the memory, so the stream does
not have to be synchronized by hand: reading waits for copies into it
(C<copy_to>, and the copies of a L<CUDA::DriverAPI::Graph> launch), and
writing also waits for copies from it (C<copy_from>). The memory
is freed when the object goes out of scope; that waits for the device first.

=head1 METHODS

C<write>, C<read>, C<write_array> and C<read_array> work as for
L<CUDA::DriverAPI::Buffer>, including L<PDL> ndarrays, but access the host
memory directly and take no C<stream>.

=over 4

=item C<< $host->ptr >>

The host address.

=item C<< $host->size >>

The size in bytes.

=item C<< $host->device >>

The L<CUDA::DriverAPI::Device> it was allocated through.

=item C<< $host->free >>

Waits for the device and frees the memory now. Returns false if it was
already freed, including by L<CUDA::DriverAPI::Device/destroy>.

=back

=cut
