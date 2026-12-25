package CUDA::DriverAPI::Buffer;
use v5.40;
use Carp ();
use parent -norequire, 'CUDA::DriverAPI::Memory';

our $VERSION = "v0.1.0";

# Created by CUDA::DriverAPI::Device->buffer (token: owns its allocation),
# ->wrap_buffer (external: owns nothing) and Buffer->slice (a view, holding
# the buffer that owns the memory as parent, or the program of a global). Every buffer holds its device
# object, so that the device outlives it.
sub _new ($class, $device, $ptr, $size, %how) {
    return bless { device => $device, ptr => $ptr, size => $size, %how }, $class;
}

sub device ($self) {
    return $self->{device} // Carp::croak("The buffer has already been freed");
}

sub slice ($self, $offset, $size = undef) {
    $self->_device;
    $offset = CUDA::DriverAPI::Device::_size($offset, 'offset');
    Carp::croak("Offset $offset is outside the buffer of $self->{size} bytes") if $offset > $self->{size};
    $size = CUDA::DriverAPI::Device::_size($size // $self->{size} - $offset, 'size');
    $self->_check_range($offset, $size);

    # The view depends on what keeps the memory alive, not on this object:
    # freeing a view, global or wrapped buffer only detaches it.
    my %owner =
        defined $self->{token} ? (parent => $self) : map { $_ => $self->{$_} } grep { $self->{$_} } qw(parent program);
    return __PACKAGE__->_new($self->{device}, $self->{ptr} + $offset, $size, %owner);
}

sub fill ($self, $value = 0, %args) {
    CUDA::DriverAPI::Memory::_check_keys(\%args, qw(type stream));

    unless (exists $args{type}) {
        Carp::croak("Invalid byte: " . ($value // 'undef'))
            unless defined $value && $value =~ /\A[0-9]+\z/ && $value <= 255;
        my $device = $self->_device;
        my $stream = $device->_queue($args{stream}, $self);
        CUDA::DriverAPI::_memset($device->_context, $self->{ptr}, $value, $self->{size}, $stream) if $self->{size};
        return $self;
    }

    # The driver sets 1, 2 or 4 bytes at a time; an 8-byte value works when
    # its two halves are equal (e.g. 0).
    my $type  = $args{type} // Carp::croak("type must be an element type, not undef");
    my $bytes = CUDA::DriverAPI::Memory::_pack_element($type, $value);
    my $size  = length $bytes;
    $bytes = substr $bytes, 0, 4 if $size == 8 && substr($bytes, 0, 4) eq substr($bytes, 4);
    my $width = length $bytes;
    Carp::croak("fill cannot repeat the 8-byte $type value $value")                          if $width == 8;
    Carp::croak("The buffer of $self->{size} bytes is not a whole number of $type elements") if $self->{size} % $size;
    Carp::croak(
        "Filling $type values sets $width bytes at a time, so the buffer must start at a multiple of $width; it starts at $self->{ptr}"
    ) if $self->{ptr} % $width;
    my $device = $self->_device;
    my $stream = $device->_queue($args{stream}, $self);
    return $self unless $self->{size};

    if ($width == 1) {
        CUDA::DriverAPI::_memset($device->_context, $self->{ptr}, ord $bytes, $self->{size}, $stream);
    }
    else {
        my $pattern = unpack $width == 2 ? 'S' : 'L', $bytes;
        CUDA::DriverAPI::_memset_wide($device->_context, $self->{ptr}, $pattern, $width, $self->{size} / $width,
            $stream);
    }
    return $self;
}

sub copy_from ($self, $src, %args) {
    CUDA::DriverAPI::Memory::_check_keys(\%args, qw(size stream));
    Carp::croak("copy_from takes a CUDA::DriverAPI::Buffer or CUDA::DriverAPI::HostBuffer")
        unless blessed $src && $src->isa('CUDA::DriverAPI::Memory');
    my $device = $self->_device;
    my $size   = CUDA::DriverAPI::Device::_size($args{size} // $src->size, 'size');
    $self->_check_range(0, $size);
    Carp::croak("Copy of $size bytes exceeds the source of " . $src->size . " bytes") if $size > $src->size;

    if ($src->isa(__PACKAGE__)) {
        my $from = $src->_kernel_ptr($device);

        # The driver does not define copies between overlapping ranges
        # (easy to ask for with slices of one buffer).
        Carp::croak("The source and target of the copy overlap")
            if $size && $from < $self->{ptr} + $size && $self->{ptr} < $from + $size;
        my $stream = $device->_queue($args{stream}, $self, $src);
        CUDA::DriverAPI::_copy_d2d($device->_context, $self->{ptr}, $from, $size, $stream) if $size;
    }
    else {
        my $host   = $src->_host_ptr($device);
        my $stream = $device->_queue($args{stream}, $self, $src);
        return $self unless $size;
        my $pending = $src->_pending_event($stream, 'read');
        CUDA::DriverAPI::_copy_h2d_async($device->_context, $self->{ptr}, $host, $size, $stream);
        $src->_record_pending($stream, $pending);
    }
    return $self;
}

sub copy_to ($self, $dst, %args) {
    CUDA::DriverAPI::Memory::_check_keys(\%args, qw(size stream));
    if (blessed $dst && $dst->isa(__PACKAGE__)) {
        $dst->copy_from($self, %args);
        return $self;
    }
    Carp::croak("copy_to takes a CUDA::DriverAPI::Buffer or CUDA::DriverAPI::HostBuffer")
        unless blessed $dst && $dst->isa('CUDA::DriverAPI::HostBuffer');

    my $device = $self->_device;
    my $size   = CUDA::DriverAPI::Device::_size($args{size} // $self->{size}, 'size');
    $self->_check_range(0, $size);
    $dst->_check_range(0, $size);
    my $host   = $dst->_host_ptr($device);
    my $stream = $device->_queue($args{stream}, $self, $dst);
    return $self unless $size;
    my $pending = $dst->_pending_event($stream, 'write');
    CUDA::DriverAPI::_copy_d2h_async($device->_context, $host, $self->{ptr}, $size, $stream);
    $dst->_record_pending($stream, $pending);
    return $self;
}

sub free ($self) {
    my $live   = !defined $self->_gone;
    my $device = delete $self->{device} or return false;
    delete @$self{qw(parent program)};
    $device->_release_allocation($self->{ptr}, $self->{token}) if defined $self->{token};
    return $live;
}

sub DESTROY ($self) {
    $self->free;
    return;
}

sub CLONE_SKIP { return 1 }

# Why the memory is gone, or undef while it is alive: an owned allocation is
# gone after free and after $device->destroy, a view lives as long as its
# parent, a global variable as long as its code, and a wrapped buffer as long
# as its device. free and _device both decide with this.
sub _gone ($self) {
    my $device = $self->{device} // return "The buffer has already been freed";
    if (defined $self->{token}) {
        return $device->_owns($self->{ptr}, $self->{token}) ? undef : "The buffer has already been freed";
    }
    return $self->{parent}->_gone  if $self->{parent};
    return $self->{program}->_gone if $self->{program};
    return $device->_gone;
}

# The device, as long as this buffer's memory is still alive.
sub _device ($self) {
    my $gone = $self->_gone;
    Carp::croak($gone) if defined $gone;
    my $device = $self->{device};
    $device->_context;    # croaks in a forked child
    return $device;
}

# The pointer to use with $device. Every object for the same ordinal shares
# the primary context, where the pointer is valid.
sub _kernel_ptr ($self, $device) {
    Carp::croak("The buffer belongs to device " . $self->_device->ordinal . ", not " . $device->ordinal)
        unless $self->_device->ordinal == $device->ordinal;
    return $self->{ptr};
}

# Copies from and to Perl data go through memory that is gone when the call
# returns, so a graph could not replay them.
sub _check_stream ($self, $stream) {
    Carp::croak("Perl data cannot be copied during a capture; use copy_from and copy_to with a host buffer")
        if $CUDA::DriverAPI::Graph::KEEP;
    return;
}

sub _put ($self, $data, $offset, $stream) {
    my $device = $self->_device;
    CUDA::DriverAPI::_transfer_h2d(
        $device->_context, $data,
        $self->{ptr} + $offset,
        $self->{size} - $offset,
        $device->_stream_handle($stream)
    );
    return;
}

sub _get ($self, $offset, $size, $stream) {
    my $device = $self->_device;
    return CUDA::DriverAPI::_read($device->_context, $self->{ptr} + $offset, $size, $device->_stream_handle($stream));
}

sub _get_into ($self, $ref, $stream) {
    my $device = $self->_device;
    CUDA::DriverAPI::_transfer_d2h($device->_context, $self->{ptr}, $$ref, $self->{size},
        $device->_stream_handle($stream));
    return;
}

sub _array_put ($self, $array, $type, $rank, $stream, $truncate) {
    my $device = $self->_device;
    return CUDA::DriverAPI::_write_array($device->_context, $self->{ptr}, $self->{size}, $array, $type, $rank,
        $device->_stream_handle($stream),
        0, $truncate);
}

sub _array_get ($self, $type, $dims, $into, $stream) {
    my $device = $self->_device;
    return CUDA::DriverAPI::_read_array($device->_context, $self->{ptr}, $self->{size}, $type, $dims, $into,
        $device->_stream_handle($stream), 0);
}

1;

__END__

=encoding utf-8

=for stopwords ndarray ndarrays

=head1 NAME

CUDA::DriverAPI::Buffer - A block of device memory, usable as a kernel argument

=head1 SYNOPSIS

    my $buffer = $dev->buffer(size => 4 * 1024);
    $buffer->write(pack('f*', 1 .. 1024));
    my @values = unpack('f*', $buffer->read);

    my $second_half = $buffer->slice(2048);

=head1 DESCRIPTION

A block of device memory allocated by L<CUDA::DriverAPI::Device/buffer> (or
L<CUDA::DriverAPI::Device/managed_buffer>). It is freed when the object goes
out of scope, and can be passed directly as a kernel argument (see
L<CUDA::DriverAPI::Kernel>).

Views made by C<slice>, global variables returned by
L<CUDA::DriverAPI::Program/global> and buffers made by
L<CUDA::DriverAPI::Device/wrap_buffer> do not own their memory: a view keeps
its parent buffer alive, a global variable keeps its program loaded, and a
wrapped buffer is never freed by this module.

=head1 METHODS

=over 4

=item C<< $buffer->ptr >>

The device pointer.

=item C<< $buffer->size >>

The size in bytes.

=item C<< $buffer->device >>

The L<CUDA::DriverAPI::Device> the memory belongs to.

=item C<< $buffer->slice($offset [, $size]) >>

Returns a buffer for C<$size> bytes (default: up to the end) starting
C<$offset> bytes in. It shares the memory, keeps this buffer alive, and works
everywhere a buffer does, including as a kernel argument.

=item C<< $buffer->write($bytes, offset => $offset, stream => $stream) >>

Copies C<$bytes> to the buffer, starting C<$offset> bytes in (default: 0).
Returns the buffer. C<$bytes> is a byte string, or an object that overloads
stringification; other references croak (use C<write_array> for arrays and
ndarrays).

=item C<< $buffer->read(offset => $offset, size => $size, stream => $stream) >>

Returns C<$size> bytes copied from the buffer, starting C<$offset> bytes in.
By default it reads everything from C<$offset> (default: 0) to the end.

=item C<< $buffer->write_array($array_ref, type => $type, rank => $rank, truncate => $bool, stream => $stream) >>

Converts a rectangular nested array of depth C<$rank> (1 to 3, default 1) to
elements of C<$type> in row-major order and copies them to the start of the
buffer. The conversion runs in C, without building an intermediate string in
Perl. Returns the dimensions as an array reference, e.g. C<[ 1024, 1024 ]>.

C<$type> is one of C<i8>, C<u8>, C<i16>, C<u16>, C<i32>, C<u32>, C<i64>,
C<u64>, C<f32> and C<f64>. Every element must be a number that fits
C<$type>: integer types take only integral values in their range (the full
range of C<i64> and C<u64> included, to the last digit, also for numbers
given as strings), nothing wraps, saturates or becomes 0 silently. With
C<< truncate => 1 >>, a fraction is first cut toward zero (C<3.7> becomes 3,
C<-0.5> becomes 0) and the result must fit; nan, infinity, text that is not a
number and values out of range still croak. C<undef> elements count as 0.
C<f32> and C<f64> take any number, including nan and infinity: C<f32> rounds
to the nearest float, and a value beyond the largest float becomes infinity,
as C<pack 'f'> gives. For every type, text that is not a number croaks (it
never counts as 0 and never warns), as for L</fill> and kernel arguments. It
croaks, naming the index, on an element that does not fit (e.g. C<Invalid i8
element [1][2]: 300 (outside -128..127)>), on a row whose length differs from
the first row's, on a row that is not an array reference, and on a leaf that
is a reference. Nothing is written when it croaks.

=item C<< $buffer->write_array($ndarray, type => $type, rank => $rank, stream => $stream) >>

The same with a L<PDL> ndarray instead of a nested array. Its data is copied
as is, without per-element conversion. C<type> defaults to the ndarray's own
type (an ndarray of another type is converted first), C<rank> must match its
number of dimensions if given, and slices and other views work. The returned
dimensions are outermost first, i.e. the reverse of C<< $ndarray->dims >>.
C<truncate> has no effect on an ndarray (its elements are not converted one by one).

=item C<< $buffer->read_array(type => $type, dims => \@dims) >>

=item C<< $buffer->read_array(type => $type, dims => \@dims, into => $array_ref) >>

Copies C<product(@dims)> elements of C<$type> from the start of the buffer
and returns them as a nested array of shape C<@dims> (1 to 3 sizes). With
C<into>, it fills the given array in place instead, reusing its rows and
scalars and resizing every level to C<@dims>, and returns C<$array_ref>.

=item C<< $buffer->read_array(type => $type, dims => \@dims, as => 'pdl') >>

=item C<< $buffer->read_array(type => $type, dims => \@dims, into => $ndarray) >>

The same, returning a new L<PDL> ndarray, or filling the given one in place
(it must already have the matching type and is reshaped to C<@dims>). The
data is copied without per-element conversion, and the ndarray's dimensions
are the reverse of C<@dims>.

=item C<< $buffer->fill($byte, stream => $stream) >>

Sets every byte of the buffer to C<$byte> (0 to 255, default 0) and returns
the buffer. Like a kernel launch, it is asynchronous and ordered before later
kernels and reads.

=item C<< $buffer->fill($value, type => $type, stream => $stream) >>

Sets every element of C<$type> (C<i8> to C<f64>, as for C<write_array>) to
C<$value>, e.g. C<< $buffer->fill(1.0, type => 'f32') >>. The buffer size must
be a whole number of elements. An 8-byte value works only if its two halves are
equal, such as 0; it is then set 4 bytes at a time. The buffer's address must
be a multiple of the bytes set at a time (the element size, or 4 for an 8-byte
value), which matters for slices.

The value must fit the type: integer types take only integral values in
their range, the full range of C<i64> and C<u64> included, and croak for
anything else (a fraction, nan, infinity, text that is not a number, a value
out of range). C<f32> rounds to the nearest float as for C<write_array>.

=item C<< $buffer->copy_from($source, size => $bytes, stream => $stream) >>

Copies C<$bytes> (default: the size of C<$source>) from the start of
C<$source>, a buffer or a L<CUDA::DriverAPI::HostBuffer>, to the start of this
buffer. Returns the buffer. The copy is asynchronous: it is queued like a
kernel launch. Both buffers must belong to the same device, and the source
and target ranges must not overlap (e.g. two slices of one buffer).

=item C<< $buffer->copy_to($target, size => $bytes, stream => $stream) >>

The other way round (default size: this buffer's). Copying to a host buffer
is asynchronous too; reading the host buffer waits for the copy.

=item C<< $buffer->free >>

Frees the memory now instead of when the object goes out of scope. For a view,
a global variable or a wrapped buffer it only detaches the object. Returns
true if this call freed or detached it, and false if the memory was already
gone: freed before, through its parent buffer or program, or by
L<CUDA::DriverAPI::Device/destroy>. During a L<CUDA::DriverAPI::Stream/capture>
the object becomes unusable at once and the memory is freed once the capture
has ended.

=back

Reads and writes croak when the range does not fit in the buffer.

=head2 Streams

Every method that moves data takes a C<stream> option: a
L<CUDA::DriverAPI::Stream> to queue the work on. Without it, the current
stream (L<CUDA::DriverAPI::Device/with_stream>) or the legacy default stream
is used. C<write> and C<write_array> return once the data has been handed to
the driver, so the Perl data may change at once; C<read> and C<read_array>
wait for the stream and return the data.

=head2 Dimensions and PDL

C<dims> always lists the outermost dimension first: a nested array
C<< $m->[$row][$col] >> has C<dims> C<[ $rows, $cols ]>. A PDL ndarray lists
its innermost dimension first, so the same data as an ndarray has
C<< $ndarray->dims >> C<($cols, $rows)>. Both store the elements in the same
order in memory, which is why ndarrays need no conversion.

PDL is optional. Nothing loads it unless an ndarray is passed in or
C<< as => 'pdl' >> is requested, and the methods behave the same with or
without it. Complex and long double ndarrays are not supported.


=cut
