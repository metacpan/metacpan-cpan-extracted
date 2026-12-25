package PerCUDA::Engine::GPU;
use v5.40;
use parent 'PerCUDA::Engine';
use Carp         ();
use Scalar::Util qw(blessed refaddr);
use PerCUDA::Array;
use PerCUDA::CodeGen::CUDA;
use PerCUDA::Data qw(scalar_value check_value ndarray_has_type is_ndarray int_ndarray store_ndarray driver_ndarray);
use PerCUDA::Compiler;
use PerCUDA::Reduce;

# Runs the kernel on a GPU: the CUDA C++ from PerCUDA::CodeGen::CUDA is
# compiled with NVRTC (cached on disk), arrays are converted and copied to
# reused device buffers by CUDA::DriverAPI, scalars are passed by value, and
# the returned arrays are copied back into the caller's arrays.

# The first CUDA::DriverAPI with the strict element rule and write_array's truncate
my $MIN_DRIVER = 'v0.1.0';

my %TYPE  = (i => 'i32', f => 'f32', d => 'f64');
my %SIZE  = (i => 4,     f => 4,     d => 8);
my %BLOCK = (1 => [ 256, 1, 1 ], 2 => [ 32, 8, 1 ], 3 => [ 32, 4, 2 ]);    # CUDA x, y, z

# CUDA's limit of gridDim.y and gridDim.z (x allows 2**31 - 1)
my $MAX_GRID_YZ = 65535;

sub init ($self) {
    return PerCUDA::Engine::guard(sub { $self->_init });
}

sub _init ($self) {

    # context, source, precision, cache_dir
    $self->init_storage;
    $self->{params} = $self->{analyzer}->kernel_params($self->{check});
    $self->{kernel} = $self->_program('kernel', $self->{source});
    return;
}

sub init_storage ($self) {
    $self->{buffers} = {};    # argument index => CUDA::DriverAPI::Buffer
    $self->{compiler} = PerCUDA::Compiler->new(
        context   => $self->{context},
        precision => $self->{precision},
        cache_dir => $self->{cache_dir},
    );
    return;
}

# A compiled program, from the disk cache when possible:
# { source, program, from_cache }
sub _program ($self, $key, $source) {
    return $self->{programs}{$key} //= do {
        my ($program, $from_cache) = $self->{compiler}->program($source);
        { source => $source, program => $program, from_cache => $from_cache };
    };
}

sub name ($self) { return 'gpu' }

# One context per device, shared by every runner for the life of the process:
# releasing the last reference destroys the primary context, and creating it
# again costs tens of milliseconds. %UNAVAILABLE keeps why a device could not
# be used, for the error of engine => 'gpu'.
my (%CONTEXT, %UNAVAILABLE);

sub context_available ($class, $device = 0) {
    local $@;    # the caller's $@ is not ours to clobber
    return $CONTEXT{$device} //= eval {
        require CUDA::DriverAPI;
        die "this CUDA::DriverAPI ($CUDA::DriverAPI::VERSION) is older than its object API; update it\n"
            unless CUDA::DriverAPI->can('device');
        die "PerCUDA needs CUDA::DriverAPI $MIN_DRIVER or later (this is $CUDA::DriverAPI::VERSION), which wraps\n"
            . "values that do not fit instead of refusing them; update it\n"
            unless eval { CUDA::DriverAPI->VERSION($MIN_DRIVER); 1 };
        CUDA::DriverAPI->device($device);
    } // do {
        my $err     = $@;
        my $message = blessed $err && $err->can('message') ? $err->message : "$err";
        $message =~ s/ at \S+ line \d+\.?\s*\z//;    # as Engine::rethrow: not where perl died
        $message =~ s/\s+\z//;
        $UNAVAILABLE{$device} = $message;
        undef;
    };
}

# The context of $device, or a croak saying why there is none.
sub context ($class, $device = 0) {
    return $class->context_available($device)
        // Carp::croak("PerCUDA: no usable GPU (device $device): $UNAVAILABLE{$device}");
}

# Name, compute capability and memory of a device.
sub device_info ($class, $context) {
    my ($free, $total) = $context->memory_info;
    return {
        ordinal            => $context->ordinal,
        name               => $context->name,
        compute_capability => join('.', $context->compute_capability),
        total_memory       => $total,
        free_memory        => $free,
    };
}

# Every usable CUDA device, as device_info; none without CUDA::DriverAPI or a
# driver. Listing opens (and keeps) the context of every device.
sub devices ($class) {
    local $@;    # looking for CUDA must not clobber the caller's $@
    my $count = eval { require CUDA::DriverAPI; CUDA::DriverAPI->can('device') && CUDA::DriverAPI->device_count }
        || 0;
    return map { $class->device_info($_) } grep { defined } map { $class->context_available($_) } 0 .. $count - 1;
}

sub device ($self) {
    return PerCUDA::Engine::guard(sub { $self->device_info($self->{context}) });
}

sub synchronize ($self) {
    return PerCUDA::Engine::guard(sub { $self->{context}->synchronize; return });
}

# Device buffer of argument $i, reused while its size does not change.
sub _buffer ($self, $i, $size) {
    my $buf = $self->{buffers}{$i};
    return $buf if $buf && $buf->size == $size;
    undef $self->{buffers}{$i};    # free the old one first
    return $self->{buffers}{$i} = $self->{context}->buffer(size => $size);
}

# Copies a nested array or ndarray to the start of $buffer as $type. The
# driver checks the shape of a nested array; its message is reported like the
# perl engine's, naming $what. Fractions are cut toward zero (truncate), and
# any other value an int cannot hold is an error. An ndarray is copied as is,
# except that one of another type for an int is converted to long by PDL
# first, as on the perl engine; a type the driver has no element type for
# (long double) is converted to double first.
sub _upload ($self, $buffer, $data, $type, $rank, $what) {
    $data = driver_ndarray($data) if is_ndarray($data);
    $data = int_ndarray($data)    if $type eq 'i' && is_ndarray($data);
    PerCUDA::Engine::attempt($what,
        sub { $buffer->write_array($data, type => $TYPE{$type}, rank => $rank, truncate => 1) });
    return;
}

sub _launch ($self, $slot, $name, $args, $config) {
    my %launch = (
        grid   => [ @$config[ 0 .. 2 ] ],
        block  => [ @$config[ 3 .. 5 ] ],
        shared => $config->[6] // 0,
        args   => $args,
    );
    my $lookup = sub { $slot->{kernels}{$name} //= $slot->{program}->kernel($name) };
    return $lookup->()->launch(%launch) unless $slot->{from_cache} && !$slot->{used}{$name};

    # The driver loads a cached image on its first use, so a broken cache
    # entry fails at the first lookup of a kernel or at its first launch. A
    # failed lookup (the module did not load; the error may be anything, even
    # out of memory) or an error that names a bad image is repaired by
    # compiling again and retrying once. Any other launch error is the
    # launch's own and is rethrown unchanged. Every kernel name is checked
    # once, not only the first of its program.
    my $bad_image =
        qr/\ACUDA_ERROR_(?:INVALID_IMAGE|INVALID_PTX|INVALID_SOURCE|NO_BINARY_FOR_GPU|UNSUPPORTED_PTX_VERSION)\z/;
    my $phase = 'lookup';
    my ($ok, $err);
    {
        local $@;    # the caller's $@ stays; the error is kept in $err
        $ok  = eval { my $k = $lookup->(); $phase = 'launch'; $k->launch(%launch); 1 };
        $err = $@;
    }
    $slot->{used}{$name} = 1;
    return if $ok;
    die $err unless blessed $err && $err->isa('CUDA::DriverAPI::Error');
    die $err unless $phase eq 'lookup' || $err->name =~ $bad_image;
    $slot->{program} = $self->{compiler}->compile($slot->{source});
    $slot->{kernels} = {};
    $lookup->()->launch(%launch);
    return;
}

# Reduces a device array (see PerCUDA::Reduce). Returns (value, flat index).
sub reduce ($self, $array, $op) {
    return PerCUDA::Engine::guard(sub { $self->_reduce($array, $op) });
}

sub _reduce ($self, $array, $op) {
    my $type = $array->{type};
    my $n    = 1;
    $n *= $_ for @{ $array->{dims} };
    return ($op eq 'sum' ? 0 : undef, -1) unless $n;

    my $slot   = $self->_program("reduce_${op}_$type", PerCUDA::Reduce::cuda_source($op, $type));
    my $blocks = PerCUDA::Reduce::blocks($n);
    my $acc    = $op eq 'sum' && $type eq 'i' ? 'i64' : $TYPE{$type};
    my $size   = $acc eq 'i64'                ? 8     : $SIZE{$type};
    my ($part, $part_idx) =
        ($self->_buffer('reduce_part', $blocks * $size), $self->_buffer('reduce_part_idx', $blocks * 4));
    my ($result, $result_idx) = ($self->_buffer('reduce_result', $size), $self->_buffer('reduce_result_idx', 4));
    my $threads = $PerCUDA::Reduce::THREADS;
    $self->_launch(
        $slot,
        PerCUDA::Reduce::kernel_name($op, $type, 1),
        [ $array->{buffer}, $part_idx, [ i32 => $n ], $part, $part_idx ],
        [ $blocks, 1, 1, $threads, 1, 1, 0 ]
    );
    $self->_launch(
        $slot,
        PerCUDA::Reduce::kernel_name($op, $type, 2),
        [ $part, $part_idx, [ i32 => $blocks ], $result, $result_idx ],
        [ 1, 1, 1, $threads, 1, 1, 0 ]
    );
    my ($value) = @{ $result->read_array(type => $acc, dims => [1]) };
    my ($index) = @{ $result_idx->read_array(type => 'i32', dims => [1]) };
    return ($value, $index);
}

sub make_array ($self, $data, $dims, $rank, $type) {
    return PerCUDA::Engine::guard(sub { $self->_make_array($data, $dims, $rank, $type) });
}

# Kernels index an array with 32-bit ints (a flat index of
# (i) * size + (j) would overflow), so no array may have more elements than
# fit. The perl engine has no such limit.
my $MAX_ELEMENTS = 2**31 - 1;

sub _check_elements ($what, $dims) {
    my $n = 1;
    $n *= $_ for @$dims;
    Carp::croak("PerCUDA: $what has $n elements, more than the $MAX_ELEMENTS the GPU engine can index (32-bit indices)")
        if $n > $MAX_ELEMENTS;
    return;
}

sub _make_array ($self, $data, $dims, $rank, $type) {
    _check_elements('array', $dims);
    my $bytes = $SIZE{$type};
    $bytes *= $_ for @$dims;
    my $buffer = $self->{context}->buffer(size => $bytes || 1);
    if (!defined $data) {
        $buffer->fill(0);
    }
    elsif ($bytes) {
        $self->_upload($buffer, $data, $type, $rank, 'array data');
    }
    return PerCUDA::Array->_new(engine => 'gpu', type => $type, dims => $dims, buffer => $buffer, owner => $self);
}

# Device array contents, in place (see PerCUDA::Array): set uploads a nested
# array or ndarray of the array's shape, fill sets every element, copy copies
# another device array of the same type and shape.
sub array_set ($self, $array, $data) {
    return PerCUDA::Engine::guard(
        sub {
            $self->_upload($array->{buffer}, $data, $array->{type}, scalar @{ $array->{dims} }, 'set data');
            return;
        }
    );
}

sub array_get ($self, $array, $into) {
    return PerCUDA::Engine::guard(
        sub {
            my @args = (type => $TYPE{ $array->{type} }, dims => $array->{dims});
            return $array->{buffer}->read_array(@args, defined $into ? (into => $into) : ());
        }
    );
}

sub array_fill ($self, $array, $value) {
    return PerCUDA::Engine::guard(sub { $self->_array_fill($array, $value) });
}

sub _array_fill ($self, $array, $value) {
    $value = $array->{type} eq 'i' ? scalar_value('i', $value) : check_value($array->{type}, $value);
    my $n = 1;
    $n *= $_ for @{ $array->{dims} };
    return unless $n;
    my $buffer = $array->{buffer};
    return $buffer->fill($value, type => $TYPE{ $array->{type} }) if $array->{type} ne 'd';

    # The driver fills at most 4-byte patterns: write one double, then
    # double the filled part with copies on the device.
    my $bytes = $n * $SIZE{d};
    $buffer->write(pack 'd', $value);
    for (my $done = $SIZE{d}; $done < $bytes; $done *= 2) {
        my $size = $done < $bytes - $done ? $done : $bytes - $done;
        $buffer->slice($done, $size)->copy_from($buffer->slice(0, $size));
    }
    return;
}

sub array_copy ($self, $to, $from) {
    return PerCUDA::Engine::guard(sub { $self->_array_copy($to, $from) });
}

sub _array_copy ($self, $to, $from) {
    Carp::croak('PerCUDA: cannot copy between device arrays on different devices')
        if $to->{buffer}->device->ordinal != $from->{buffer}->device->ordinal;
    $to->{buffer}->copy_from($from->{buffer});
    return;
}

sub run ($self, @values) {
    return PerCUDA::Engine::guard(sub { $self->_run(@values) });
}

sub _run ($self, @values) {
    my $layout = $self->layout(\@values);
    my $grid   = $layout->{grid};

    my (%buf, %shared);
    for my $i (sort { $a <=> $b } keys %{ $layout->{arrays} }) {
        my $arg = $self->{args}[$i];
        my ($dims, $empty) = @{ $layout->{arrays}{$i} }{qw(dims empty)};

        # A device array is already there.
        if ($layout->{arrays}{$i}{device}) {
            $buf{$i} = $values[$i]{buffer};
            next;
        }

        # The same array passed for two read-only arguments is copied once.
        my $key = !$empty && !$arg->{written} ? join(':', refaddr $values[$i], $arg->{type}, $arg->{rank}) : undef;
        if (defined $key && defined $shared{$key}) {
            $buf{$i} = $buf{ $shared{$key} };
            next;
        }
        $shared{$key} = $i if defined $key;

        _check_elements("array '$arg->{name}'", $dims);
        my $bytes = $SIZE{ $arg->{type} };
        $bytes *= $_ for @$dims;
        $buf{$i} = $self->_buffer($i, $bytes || 1);

        # An array the kernel overwrites entirely needs no upload or zero fill.
        next if $arg->{covered} && "@$dims" eq "@{$grid}";

        if ($empty) {
            $buf{$i}->fill(0);
        }
        elsif ($bytes) {

            # a nested array is converted in C; an ndarray is copied as is
            $self->_upload($buf{$i}, $values[$i], $arg->{type}, $arg->{rank}, "argument '$arg->{name}'");
        }
    }

    my $err;
    if ($self->{check}) {    # flag, array, line, axis, index, x, y, z of the first bad access
        $err = $self->_buffer('check', 8 * 4);
        $err->fill(0);
    }
    my $dim = $self->{dim};

    # the last Perl axis runs along CUDA's x axis (see PerCUDA::CodeGen::CUDA)
    my @block  = @{ $BLOCK{$dim} };
    my @cuda   = map { $_ < $dim ? $grid->[ $dim - 1 - $_ ] : 1 } 0 .. 2;
    my @blocks = map { int(($cuda[$_] + $block[$_] - 1) / $block[$_]) } 0 .. 2;
    unless (grep { $_ == 0 } @blocks) {

        # gridDim.y and gridDim.z are limited to $MAX_GRID_YZ: a larger grid
        # is launched in chunks, each told its block offset along y and z
        # (Perl axes $dim-2 and $dim-3; see PerCUDA::Analyzer::kernel_params)
        for (my $oz = 0; $oz < $blocks[2]; $oz += $MAX_GRID_YZ) {
            my $nz = $blocks[2] - $oz;
            $nz = $MAX_GRID_YZ if $nz > $MAX_GRID_YZ;
            for (my $oy = 0; $oy < $blocks[1]; $oy += $MAX_GRID_YZ) {
                my $ny = $blocks[1] - $oy;
                $ny = $MAX_GRID_YZ if $ny > $MAX_GRID_YZ;
                my @offset = ($oy, $oz);    # CUDA y, z
                my @kernel_args = map {
                    my $p = $_;
                    $p->{kind} eq 'error'       ? $err
                        : $p->{kind} eq 'array' ? $buf{ $p->{arg} }
                        : $p->{kind} eq 'scalar'
                        ? [ $TYPE{ $p->{type} } => _scalar_arg($p->{type}, $values[ $p->{arg} ]) ]
                        : $p->{kind} eq 'size'   ? [ i32 => $grid->[ $p->{axis} ] ]
                        : $p->{kind} eq 'offset' ? [ i32 => $offset[ $dim - 2 - $p->{axis} ] ]
                        :                          [ i32 => $layout->{arrays}{ $p->{arg} }{dims}[ $p->{axis} ] ];
                } @{ $self->{params} };
                $self->_launch(
                    $self->{kernel}, $PerCUDA::CodeGen::CUDA::KERNEL_NAME,
                    \@kernel_args,   [ $blocks[0], $ny, $nz, @block, 0 ]
                );
            }
        }
    }

    # check => 1: report a bad access before anything is copied back
    if ($err) {
        my ($bad, $id, $line, $axis, $index, @thread) = @{ $err->read_array(type => 'i32', dims => [8]) };
        if ($bad) {
            my $arg   = $self->{args}[$id];
            my $names = $self->{analyzer}->thread_names;
            PerCUDA::Engine::out_of_range($arg->{name}, $line, [ map { $names->[$_] => $thread[$_] } 0 .. $dim - 1 ],
                $axis, $index, $layout->{arrays}{$id}{dims}[$axis]);
        }
    }

    my @results;
    for my $name (@{ $self->{returns} }) {
        my $i = $self->{index}{$name};

        # A device array stays on the device; run returns without waiting for
        # the kernel, and errors surface at the next copy back.
        if ($layout->{arrays}{$i}{device}) {
            push @results, $values[$i];
            next;
        }

        # An ndarray of another type receives the values converted to its
        # type (through a nested array: slower than an ndarray of the type).
        my $type = $self->{args}[$i]{type};
        if ($layout->{arrays}{$i}{ndarray} && !ndarray_has_type($values[$i], $type)) {
            my $nested = $buf{$i}->read_array(type => $TYPE{$type}, dims => $layout->{arrays}{$i}{dims});
            store_ndarray($values[$i], $nested, $layout->{arrays}{$i}{dims});
            push @results, $values[$i];
            next;
        }

        # filled in place: a nested array reuses its rows and scalars, an
        # ndarray of the type is reshaped
        $buf{$i}->read_array(
            type => $TYPE{ $self->{args}[$i]{type} },
            dims => $layout->{arrays}{$i}{dims},
            into => $values[$i],
        );
        push @results, $values[$i];
    }
    $self->{context}->synchronize unless @results;    # report kernel errors even when nothing is returned
    return @results;
}

# Scalar arguments convert as array elements do, and as the perl engine
# converts them (see PerCUDA::Data::scalar_value): undef is 0, an int is cut
# toward zero and must fit in 32 bits, and a value that is not a number is an
# error, reported at the caller of run.
sub _scalar_arg ($type, $value) { return scalar_value($type, $value) }

1;
