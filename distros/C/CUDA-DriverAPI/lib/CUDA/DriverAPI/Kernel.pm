package CUDA::DriverAPI::Kernel;
use v5.40;
use Carp                    ();
use Scalar::Util            qw(looks_like_number);
use CUDA::DriverAPI::Memory ();

our $VERSION = "v0.0.2";

# pack() formats of the kernel argument types: the element types of arrays
# plus device pointers. `bytes` passes an already packed string (e.g. a
# struct) as is.
my %FORMAT = (%CUDA::DriverAPI::Memory::ELEMENT_FORMAT, ptr => 'Q');
my %SIZE   = map { $_ => length pack $FORMAT{$_}, 0 } keys %FORMAT;
my @TYPES  = (sort(keys %FORMAT), 'bytes');

my $MAX_DIM = 4294967295;
my $INT_MAX = 2147483647;    # the C int parameters of the occupancy and attribute calls

# The largest size of all kernel parameters together (CUDA 12.1 and later;
# 4096 bytes before).
my $MAX_PARAM_BYTES = 32764;

# Created by CUDA::DriverAPI::Program->kernel. Keeps its program alive.
sub _new ($class, $program, $name, $function, $sizes, $signature) {
    my $self = bless { program => $program, name => $name, function => $function, sizes => $sizes }, $class;
    $self->_set_signature($signature) if defined $signature;
    return $self;
}

sub name      ($self) { return $self->{name} }
sub program   ($self) { return $self->{program} }
sub signature ($self) { return $self->{signature} ? [ @{ $self->{signature} } ] : undef }

sub launch ($self, %args) {
    my $config = _config(\%args, qw(args stream cooperative));
    my $values = $args{args} // [];
    Carp::croak("args must be an array reference") unless ref $values eq 'ARRAY';
    $self->_launch($config, $values, $args{stream}, $args{cooperative});
    return;
}

sub configure ($self, %args) {
    my $config = _config(\%args, qw(stream cooperative));
    my ($stream, $cooperative) = @args{qw(stream cooperative)};
    return sub (@values) {
        $self->_launch($config, \@values, $stream, $cooperative);
        return;
    };
}

sub attribute ($self, $name) {
    my $device = $self->{program}->_device;
    return CUDA::DriverAPI::_function_attribute($device->_context, $self->{function},
        CUDA::DriverAPI::Device::_constant(\%CUDA::DriverAPI::Constants::FUNCTION_ATTRIBUTE, 'kernel attribute', $name)
    );
}

sub set_attribute ($self, $name, $value) {
    my $device = $self->{program}->_device;
    my $attribute =
        CUDA::DriverAPI::Device::_constant(\%CUDA::DriverAPI::Constants::FUNCTION_ATTRIBUTE, 'kernel attribute', $name);
    Carp::croak("Invalid attribute value: " . ($value // 'undef'))
        unless defined $value && $value =~ /\A-?[0-9]+\z/ && $value >= -$INT_MAX - 1 && $value <= $INT_MAX;
    CUDA::DriverAPI::_set_function_attribute($device->_context, $self->{function}, $attribute, $value);
    return $self;
}

sub max_dynamic_shared ($self, $bytes) {
    return $self->set_attribute(max_dynamic_shared_size_bytes => CUDA::DriverAPI::Device::_size($bytes, 'size'));
}

sub max_active_blocks ($self, %args) {
    CUDA::DriverAPI::Device::_check_keys(\%args, qw(block shared));
    my $block  = _block_threads($args{block} // Carp::croak("block is required"));
    my $shared = _shared_size($args{shared});
    my $device = $self->{program}->_device;
    return CUDA::DriverAPI::_occupancy_max_blocks($device->_context, $self->{function}, $block, $shared);
}

sub suggested_block_size ($self, %args) {
    CUDA::DriverAPI::Device::_check_keys(\%args, qw(shared max_block));
    my $shared = _shared_size($args{shared});
    my $limit  = CUDA::DriverAPI::Device::_size($args{max_block} // 0, 'block size limit');
    Carp::croak("Invalid block size limit: $limit") if $limit > $INT_MAX;
    my $device = $self->{program}->_device;
    my ($min_grid, $block) =
        CUDA::DriverAPI::_occupancy_block_size($device->_context, $self->{function}, $shared, $limit);
    return wantarray ? ($min_grid, $block) : $block;
}

# Dynamic shared memory is an unsigned int in a launch; the occupancy
# functions take a size_t but truncate it.
sub _shared_size ($shared) {
    $shared = CUDA::DriverAPI::Device::_size($shared // 0, 'shared memory size');
    Carp::croak("Invalid shared memory size: $shared") if $shared > $MAX_DIM;
    return $shared;
}

# The number of threads in a block given as a number or 1 to 3 sizes.
sub _block_threads ($block) {
    my @dims    = ref $block eq 'ARRAY' ? @$block : ($block);
    my $threads = 1;
    for my $dim (@dims) {
        Carp::croak("Invalid block size: " . ($dim // 'undef')) unless defined $dim && $dim =~ /\A[1-9][0-9]*\z/;
        $threads *= $dim;
    }
    Carp::croak("block must have 1 to 3 sizes") unless @dims >= 1 && @dims <= 3;
    Carp::croak("A block of $threads threads is too large") if $threads > $INT_MAX;
    return $threads;
}

sub _set_signature ($self, $signature) {
    Carp::croak("signature must be an array reference of argument types") unless ref $signature eq 'ARRAY';
    for my $type (@$signature) {
        Carp::croak("Unknown argument type in signature: " . ($type // 'undef') . " (expected one of @TYPES)")
            unless defined $type && ($FORMAT{$type} || $type eq 'bytes');
    }

    if (my $sizes = $self->{sizes}) {
        Carp::croak("Kernel $self->{name} takes " . @$sizes . " arguments, the signature lists " . @$signature)
            unless @$signature == @$sizes;
        for my $i (0 .. $#$sizes) {
            my $type = $signature->[$i];
            next if $type eq 'bytes';
            Carp::croak(
                "Argument $i of $self->{name} is $sizes->[$i] bytes, the signature says $type ($SIZE{$type} bytes)")
                unless $SIZE{$type} == $sizes->[$i];
        }
    }
    $self->{signature} = [@$signature];
    return;
}

# The 7 values of cuLaunchKernel's launch configuration from grid, block and
# shared, plus whatever other keys the caller allows.
sub _config ($args, @other) {
    my %known   = map { $_ => 1 } qw(grid block shared), @other;
    my @unknown = sort grep { !$known{$_} } keys %$args;
    Carp::croak("Unknown launch option: @unknown") if @unknown;

    my @config;
    for my $key (qw(grid block)) {
        my $value = $args->{$key} // Carp::croak("$key is required");
        my @dims =
              ref $value eq 'ARRAY' ? @$value
            : ref $value            ? Carp::croak("$key must be a number or an array reference")
            :                         ($value);
        Carp::croak("$key must have 1 to 3 sizes") unless @dims >= 1 && @dims <= 3;
        for my $dim (@dims) {
            Carp::croak("Invalid $key size: " . ($dim // 'undef'))
                unless defined $dim && $dim =~ /\A[0-9]+\z/ && $dim >= 1 && $dim <= $MAX_DIM;
        }
        push @config, @dims, (1) x (3 - @dims);
    }
    my $shared = $args->{shared} // 0;
    Carp::croak("Invalid shared memory size: $shared") unless $shared =~ /\A[0-9]+\z/ && $shared <= $MAX_DIM;
    push @config, $shared;
    return \@config;
}

sub _launch ($self, $config, $values, $stream, $cooperative = false) {
    my $device = $self->{program}->_device;
    my $name   = $self->{name};
    my @packed;

    if (my $signature = $self->{signature}) {
        Carp::croak("Kernel $name takes " . @$signature . " arguments, got " . @$values)
            unless @$values == @$signature;
        @packed = map { _pack($device, $name, $_, $signature->[$_], $values->[$_]) } 0 .. $#$values;
    }
    else {
        @packed = map { _pack_untyped($device, $name, $_, $values->[$_]) } 0 .. $#$values;
    }

    # The driver copies as many bytes as the kernel declares for each
    # parameter, so a missing or short argument would be read past its end.
    if (my $sizes = $self->{sizes}) {
        Carp::croak("Kernel $name takes " . @$sizes . " arguments, got " . @packed) unless @packed == @$sizes;
        for my $i (0 .. $#$sizes) {
            my $length = length $packed[$i];
            Carp::croak("Argument $i of $name is $length bytes, the kernel parameter is $sizes->[$i] bytes")
                unless $length == $sizes->[$i];
        }
    }
    else {
        # Without parameter sizes (drivers before CUDA 12.4), pad each
        # argument with zeros to the largest parameter size, so that a short
        # one is not read past its end.
        $_ .= "\0" x ($MAX_PARAM_BYTES - length) for grep { length $_ < $MAX_PARAM_BYTES } @packed;
    }

    CUDA::DriverAPI::_launch(
        $device->_context,
        $self->{function},
        \@packed,
        $config,
        $device->_queue(
            $stream,
            $CUDA::DriverAPI::Graph::KEEP ? ($self->{program}, map { ref $_ eq 'ARRAY' ? @$_ : $_ } @$values) : ()
        ),
        $cooperative ? 1 : 0
    );
    return;
}

sub _pack_untyped ($device, $name, $i, $value) {
    return _pack_value($device, $name, $i, 'ptr', $value) if _is_buffer($value);
    if (ref $value eq 'ARRAY' && @$value == 2) {
        my ($type, $inner) = @$value;
        Carp::croak("Unknown type of argument $i of $name: " . ($type // 'undef') . " (expected one of @TYPES)")
            unless defined $type && ($FORMAT{$type} || $type eq 'bytes');
        return _pack_value($device, $name, $i, $type, $inner);
    }
    Carp::croak("Argument $i of $name has no type: pass a buffer or [type => value], or give the kernel a signature");
}

# An argument of a kernel with a signature: a value, or a pair of its type.
sub _pack ($device, $name, $i, $type, $value) {
    if (ref $value eq 'ARRAY') {
        Carp::croak("Argument $i of $name must be a $type value or [$type => value]")
            unless @$value == 2 && defined $value->[0] && $value->[0] eq $type;
        $value = $value->[1];
    }
    return _pack_value($device, $name, $i, $type, $value);
}

sub _pack_value ($device, $name, $i, $type, $value) {
    if ($type eq 'ptr') {
        return pack 'Q', $value->_kernel_ptr($device) if _is_buffer($value);
        Carp::croak("Argument $i of $name must be a buffer or a device pointer")
            unless defined $value
            && !ref $value
            && $value =~ /\A[0-9]+\z/
            && CUDA::DriverAPI::Memory::_digits_at_most($value, $CUDA::DriverAPI::Memory::U64_MAX);
        return pack 'Q', $value;
    }
    if ($type eq 'bytes') {
        Carp::croak("Argument $i of $name must be a packed string") unless defined $value && !ref $value;
        utf8::downgrade($value, true) or Carp::croak("Argument $i of $name must be a byte string");
        return $value;
    }
    if (my $problem = CUDA::DriverAPI::Memory::_element_problem($type, $value)) {
        Carp::croak("Argument $i of $name must be a $type value, got " . ($value // 'undef') . " ($problem)");
    }
    return $type eq q{f32} ? CUDA::DriverAPI::_pack_f32($value) : pack $FORMAT{$type}, $value;
}

sub _is_buffer ($value) {
    return blessed($value) && $value->isa('CUDA::DriverAPI::Buffer');
}

sub CLONE_SKIP { return 1 }

1;

__END__

=encoding utf-8

=for stopwords struct

=head1 NAME

CUDA::DriverAPI::Kernel - A kernel function ready to launch

=head1 SYNOPSIS

    my $kernel = $program->kernel('axpy');
    $kernel->launch(
        grid  => [ ($n + 255) >> 8 ],
        block => [256],
        args  => [ [ f32 => 2 ], $x, $y, [ i32 => $n ] ],
    );

    # With a signature, arguments are plain values.
    my $axpy = $program->kernel('axpy', signature => [qw(f32 ptr ptr i32)])
        ->configure(grid => [ ($n + 255) >> 8 ], block => [256]);
    $axpy->(2, $x, $y, $n);

=head1 DESCRIPTION

Returned by L<CUDA::DriverAPI::Program/kernel>. It keeps its program loaded.

Launches are asynchronous: they return without waiting for the kernel.
Reading memory back, synchronizing the stream or the device, and
C<< $dev->destroy >> wait for it, and an error raised by the kernel is
reported by the next of these.

=head1 METHODS

=over 4

=item C<< $kernel->launch(grid => \@grid, block => \@block, shared => $bytes, stream => $stream, cooperative => 1, args => \@args) >>

Launches the kernel. C<grid> and C<block> are the grid size in blocks and the
block size in threads, each a number or an array reference of 1 to 3 sizes
(missing sizes are 1). C<shared> is the dynamic shared memory in bytes
(default: 0). C<stream> is a L<CUDA::DriverAPI::Stream> (default: the current
stream, see L<CUDA::DriverAPI::Device/with_stream>, or the legacy default
stream). C<args> are the kernel arguments (default: none).

With C<< cooperative => 1 >>, the kernel is launched cooperatively, so that
it may synchronize the whole grid (C<cooperative_groups::this_grid().sync()>).
The grid must then fit on the device at once: see C<max_active_blocks>.

More than 48 KB of C<shared> memory needs C<max_dynamic_shared> first.

=item C<< $kernel->configure(grid => \@grid, block => \@block, shared => $bytes, stream => $stream, cooperative => $bool) >>

Returns a code reference that launches the kernel with this configuration
and the arguments it is called with. Without C<stream>, each call uses the
stream current at that time.

    my $step = $kernel->configure(grid => [ 64, 64 ], block => [ 16, 16 ]);
    $step->($a, $b) for 1 .. 100;

=item C<< $kernel->attribute($name) >>

A kernel attribute: the name of a C<CU_FUNC_ATTRIBUTE_*> constant in lower
case without the prefix, e.g. C<num_regs>, C<max_threads_per_block> or
C<shared_size_bytes> (see L<CUDA::DriverAPI::Constants>), or its number.

=item C<< $kernel->set_attribute($name, $value) >>

Sets a kernel attribute and returns the kernel. Attributes belong to the
function in its program, so they apply to every kernel object looked up under
the same name in that program.

=item C<< $kernel->max_dynamic_shared($bytes) >>

Allows launches with up to C<$bytes> of dynamic shared memory, which above
48 KB the driver requires (up to the device's
C<max_shared_memory_per_block_optin>). Returns the kernel.

=item C<< $kernel->max_active_blocks(block => \@block, shared => $bytes) >>

How many blocks of this size can be resident on one multiprocessor at once.

=item C<< $kernel->suggested_block_size(shared => $bytes, max_block => $threads) >>

The block size that maximizes occupancy. In list context it returns
C<($min_grid, $block)>, in the order of C<cuOccupancyMaxPotentialBlockSize>,
where C<$min_grid> is the smallest grid that fills the device; in scalar
context only C<$block>. C<max_block> caps
the block size (default: no cap).

=item C<< $kernel->name >>

=item C<< $kernel->program >>

=item C<< $kernel->signature >>

The name, the L<CUDA::DriverAPI::Program>, and a copy of the signature (or
C<undef>).

=back

=head2 Arguments

The argument types are C<i8>, C<u8>, C<i16>, C<u16>, C<i32>, C<u32>, C<i64>,
C<u64>, C<f32>, C<f64>, C<ptr> (a device pointer) and C<bytes> (a string
packed by the caller, e.g. with C<pack> for a struct passed by value).

Without a signature, each argument is a L<CUDA::DriverAPI::Buffer> (passed as
its pointer) or a C<< [ $type => $value ] >> pair. A plain number croaks,
since its type is unknown.

With C<< signature => [ @types ] >>, each argument is a plain value of its
type: a number, a buffer or a device pointer for C<ptr>, a string for
C<bytes>. A C<< [ $type => $value ] >> pair is accepted if its type matches.

Numeric values are converted to their type as for
L<CUDA::DriverAPI::Buffer/fill>: C<i8> to C<u32> croak for a non-integer or a
value outside their range, C<f32> rounds to the nearest float, and C<i64> and
C<u64> accept any integer of the right sign without a range check (a number
beyond 64 bits is converted by Perl's own cast). A later release (v0.1.0) will
check the 64-bit types too.

A buffer must not be freed and must belong to the same device (any device
object for the same ordinal, as they share the primary context). When the
driver can report the kernel's parameters (CUDA 12.4 or later), the number of
arguments and the size of each are checked against them before the launch,
and a signature is checked when the kernel is looked up. With an older
driver nothing is checked: pass exactly the kernel's parameters (shorter
arguments are padded with zero bytes).

=cut
