package CUDA::DriverAPI::Device;
use v5.40;
use Carp                    ();
use Scalar::Util            ();
use CUDA::DriverAPI::Memory ();

our $VERSION = "v0.1.0";

# Created by CUDA::DriverAPI->device. Retains the device's primary context
# and tracks what was allocated or loaded through it, so that destroy can
# release everything.
sub _new ($class, $ordinal) {
    Carp::croak("Invalid device ordinal: " . ($ordinal // 'undef'))
        unless defined $ordinal
        && $ordinal =~ /\A[0-9]+\z/
        && CUDA::DriverAPI::Memory::_digits_at_most($ordinal, $CUDA::DriverAPI::Memory::INT_MAX);

    my $self = bless {
        ordinal     => 0 + $ordinal,
        context     => undef,
        allocations => {},    # device pointer => size in bytes
        libraries   => {},    # library key => CUlibrary
        resources   => {},    # resource key => [ destructor, handle ] (streams, events, host memory)
        owners      => {},    # device pointer, library or resource key => token of its object
    }, $class;
    $self->{context} = CUDA::DriverAPI::Memory::_at_caller(sub { CUDA::DriverAPI::_init($self->{ordinal}) });
    $self->{pid}     = $$;
    return $self;
}

sub ordinal ($self) { return $self->{ordinal} }

sub name ($self) {
    return $self->{name} //= CUDA::DriverAPI::_device_name($self->_context, $self->{ordinal});
}

sub compute_capability ($self) {
    return CUDA::DriverAPI::_compute_capability($self->_context, $self->{ordinal});
}

sub total_memory ($self) {
    return CUDA::DriverAPI::_device_total_memory($self->_context, $self->{ordinal});
}

sub memory_info ($self) {
    return CUDA::DriverAPI::_memory_info($self->_context);
}

sub attribute ($self, $name) {
    return CUDA::DriverAPI::_device_attribute($self->_context, $self->{ordinal},
        _constant(\%CUDA::DriverAPI::Constants::DEVICE_ATTRIBUTE, 'device attribute', $name));
}

sub uuid ($self) {
    my $hex = unpack 'H*', CUDA::DriverAPI::_device_uuid($self->_context, $self->{ordinal});
    return join '-', unpack 'A8 A4 A4 A4 A12', $hex;
}

sub pci_bus_id ($self) {
    return CUDA::DriverAPI::_device_pci_bus_id($self->_context, $self->{ordinal});
}

sub limit ($self, $name, $value = undef) {
    my $limit = _constant(\%CUDA::DriverAPI::Constants::LIMIT, 'limit', $name);
    if (defined $value) {
        CUDA::DriverAPI::_set_limit($self->_context, $limit, _size($value, 'limit value'));
    }
    return CUDA::DriverAPI::_get_limit($self->_context, $limit);
}

sub synchronize ($self) {
    CUDA::DriverAPI::Graph::_refuse('Synchronizing');
    CUDA::DriverAPI::_synchronize($self->_context);
    return;
}

sub buffer ($self, %args) {
    CUDA::DriverAPI::Graph::_refuse('Allocating');
    my ($data, $size) = @args{qw(data size)};
    Carp::croak("Specify exactly one of data or size") unless defined($data) xor defined($size);
    _check_keys(\%args, qw(data size));
    CUDA::DriverAPI::Memory::_check_bytes($data) if defined $data;

    $size = _size($size // _byte_length($data), 'buffer size');

    # The driver allocates nothing for 0 bytes. An empty buffer gets one byte
    # behind its pointer, but every size-checked method sees 0 bytes.
    my $ptr = CUDA::DriverAPI::_malloc($self->_context, $size == 0 ? 1 : $size);
    $self->{allocations}{$ptr} = $size;
    my $buffer = CUDA::DriverAPI::Buffer->_new($self, $ptr, $size, token => $self->_own($ptr));
    _initialize($buffer, $data) if defined $data;
    return $buffer;
}

sub wrap_buffer ($self, %args) {
    _check_keys(\%args, qw(ptr size));
    my $ptr  = _size($args{ptr}  // Carp::croak("ptr is required"),  'pointer');
    my $size = _size($args{size} // Carp::croak("size is required"), 'buffer size');
    Carp::croak("ptr must not be 0") unless $ptr;
    $self->_context;
    return CUDA::DriverAPI::Buffer->_new($self, $ptr, $size, external => true);
}

sub managed_buffer ($self, %args) {
    CUDA::DriverAPI::Graph::_refuse('Allocating');
    my ($data, $size) = @args{qw(data size)};
    Carp::croak("Specify exactly one of data or size") unless defined($data) xor defined($size);
    _check_keys(\%args, qw(data size));
    CUDA::DriverAPI::Memory::_check_bytes($data) if defined $data;
    Carp::croak("The device does not support managed memory") unless $self->attribute('managed_memory');

    $size = _size($size // _byte_length($data), 'buffer size');
    my $ptr = CUDA::DriverAPI::_managed_alloc($self->_context, $size == 0 ? 1 : $size);
    $self->{allocations}{$ptr} = $size;    # freed with cuMemFree like other buffers
    my $buffer = CUDA::DriverAPI::Buffer->_new($self, $ptr, $size, token => $self->_own($ptr));
    _initialize($buffer, $data) if defined $data;
    return $buffer;
}

# cuLink input types (CUjitInputType) and the file extensions that select them.
my %LINK_INPUT     = (cubin => 0,       ptx => 1,     fatbin => 2,        object => 3,        library => 4);
my %LINK_EXTENSION = (cubin => 'cubin', ptx => 'ptx', fatbin => 'fatbin', o      => 'object', a       => 'library');
my %LINK_MAGIC =
    (object => [ qr/\A\x7fELF/, q{an ELF object file} ], library => [ qr/\A!<arch>\n/, q{an ar archive} ]);

sub link_code ($self, $inputs, %args) {
    _check_keys(\%args);
    Carp::croak("link_code takes an array reference of inputs") unless ref $inputs eq 'ARRAY' && @$inputs;

    my (@entries, @logs);
    for my $i (0 .. $#$inputs) {
        my $input = $inputs->[$i];
        Carp::croak("Link input $i must be a hash reference") unless ref $input eq 'HASH';
        my @kinds = grep { defined $input->{$_} } qw(source file), sort keys %LINK_INPUT;
        Carp::croak("Link input $i needs exactly one of source, file, " . join(', ', sort keys %LINK_INPUT))
            unless @kinds == 1;
        my %allowed =
            ($kinds[0] => 1, $kinds[0] eq 'file' ? () : (name => 1), $kinds[0] eq 'source' ? (options => 1) : ());
        my @unknown = sort grep { !$allowed{$_} } keys %$input;
        Carp::croak("Unknown key in link input $i: @unknown") if @unknown;

        if (defined $input->{source}) {
            my ($image, $log) = $self->_compile_relocatable($input);
            push @logs, $log if length $log;
            push @entries,
                [
                ($image =~ /\A\x7fELF/ ? $LINK_INPUT{cubin} : $LINK_INPUT{ptx}), $image,
                $input->{name} // "input$i.cu",                                  0
                ];
        }
        elsif (defined $input->{file}) {
            Carp::croak("No such file: $input->{file}") unless -f $input->{file};
            my ($ext) = $input->{file} =~ /\.(\w+)\z/;
            my $type = $LINK_EXTENSION{ lc($ext // '') }
                // Carp::croak("Cannot tell the type of $input->{file} (expected .ptx, .cubin, .fatbin, .o or .a)");
            if (my $magic = $LINK_MAGIC{$type}) {
                open my $fh, '<:raw', $input->{file} or Carp::croak("Cannot read $input->{file}: $!");
                read $fh, my $head, 8;
                close $fh;

                # A thin archive names its members by path, which only works
                # for a file.
                Carp::croak("$input->{file} is not $magic->[1]")
                    unless ($head // q{}) =~ $magic->[0] || ($type eq 'library' && ($head // q{}) eq "!<thin>\n");
            }
            push @entries, [ $LINK_INPUT{$type}, $input->{file}, $input->{file}, 1 ];
        }
        else {
            Carp::croak("Link input $i is empty") unless length $input->{ $kinds[0] };
            _check_c_string($input->{name}, 'The name');

            # The driver silently links nothing from data that is not an
            # object file or archive.
            my $magic = $LINK_MAGIC{ $kinds[0] };
            Carp::croak("Link input $i is not $magic->[1]")
                if $magic && $input->{ $kinds[0] } !~ $magic->[0];
            push @entries, [ $LINK_INPUT{ $kinds[0] }, $input->{ $kinds[0] }, $input->{name} // "input$i", 0 ];
        }
    }

    my $ctx = $self->_context;
    my ($image, $log) = @{ CUDA::DriverAPI::Memory::_at_caller(sub { [ CUDA::DriverAPI::_link($ctx, \@entries) ] }) };
    push @logs, $log if length $log;
    return $self->_program(CUDA::DriverAPI::_load_library_data($ctx, $image), $image, join("\n", @logs), {});
}

# Source for link: relocatable device code (-rdc), as PTX for the device's
# virtual architecture unless the caller chose one.
sub _compile_relocatable ($self, $input) {
    my %known   = map       { $_ => 1 } qw(source name options);
    my @unknown = sort grep { !$known{$_} } keys %$input;
    Carp::croak("Unknown link input key: @unknown") if @unknown;
    my $options = $input->{options} // [];
    Carp::croak("options must be an array reference") unless ref $options eq 'ARRAY';
    _check_c_string($input->{source}, 'The source');
    _check_c_string($input->{name},   'The name');
    _check_c_string($_,               'An option') for @$options;

    my @options = (@$options, '--relocatable-device-code=true');
    push @options, $self->_default_arch =~ s/=sm_/=compute_/r
        unless grep { /\A(?:-arch|--gpu-architecture)\b/ } @options;
    push @options, map { "--include-path=$_" } _toolkit_include_dirs();
    my ($image, $log) = CUDA::DriverAPI::_compile($input->{source}, $input->{name} // 'kernel.cu', \@options, []);
    return ($image, $log);
}

sub host_buffer ($self, %args) {
    CUDA::DriverAPI::Graph::_refuse('Allocating');
    my ($data, $size) = @args{qw(data size)};
    Carp::croak("Specify exactly one of data or size") unless defined($data) xor defined($size);
    _check_keys(\%args, qw(data size));
    CUDA::DriverAPI::Memory::_check_bytes($data) if defined $data;

    $size = _size($size // _byte_length($data), 'buffer size');
    my $ptr = CUDA::DriverAPI::_host_alloc($self->_context, $size);
    my $key = "host:$ptr";
    my $buffer =
        CUDA::DriverAPI::HostBuffer->_new($self, $ptr, $size, $key,
        $self->_own_resource($key, \&CUDA::DriverAPI::_host_free, $ptr));
    _initialize($buffer, $data) if defined $data;
    return $buffer;
}

# Streams synchronize with the legacy default stream unless non_blocking.
my $CU_STREAM_NON_BLOCKING  = 0x1;
my $CU_EVENT_DISABLE_TIMING = 0x2;

sub stream ($self, %args) {
    _check_keys(\%args, qw(priority non_blocking));
    my $priority = $args{priority} // 0;
    Carp::croak("Invalid priority: $priority")
        unless $priority =~ /\A(-?)([0-9]+)\z/
        && CUDA::DriverAPI::Memory::_digits_at_most($2, $1 ? '2147483648' : $CUDA::DriverAPI::Memory::INT_MAX);

    my $non_blocking = $args{non_blocking} ? true : false;
    my $handle =
        CUDA::DriverAPI::_stream_create($self->_context, $non_blocking ? $CU_STREAM_NON_BLOCKING : 0, $priority);
    my $key = "stream:$handle";
    return CUDA::DriverAPI::Stream->_new(
        $self, $handle, $key, $self->_own_resource($key, \&CUDA::DriverAPI::_stream_destroy, $handle),
        priority     => 0 + $priority,
        non_blocking => $non_blocking,
    );
}

sub stream_priority_range ($self) {
    return CUDA::DriverAPI::_stream_priority_range($self->_context);
}

sub event ($self, %args) {
    _check_keys(\%args, qw(timing));
    my $timing = ($args{timing} // true) ? true : false;
    my $handle = CUDA::DriverAPI::_event_create($self->_context, $timing ? 0 : $CU_EVENT_DISABLE_TIMING);
    my $key    = "event:$handle";
    return CUDA::DriverAPI::Event->_new(
        $self, $handle, $key,
        $self->_own_resource($key, \&CUDA::DriverAPI::_event_destroy, $handle),
        timing => $timing
    );
}

# The stream used by kernel launches, copies and fill that are not given one,
# per device ordinal; set dynamically by with_stream.
our %CURRENT_STREAM;

sub with_stream ($self, $stream, $code) {
    Carp::croak("Expected a CUDA::DriverAPI::Stream")
        unless blessed $stream && $stream->isa('CUDA::DriverAPI::Stream');
    Carp::croak("Expected a code reference") unless ref $code eq 'CODE';
    $self->_context;    # croaks once destroyed or in a forked child
    $stream->_handle_for($self);

    local $CURRENT_STREAM{ $self->{ordinal} } = $stream;
    return $code->();
}

sub current_stream ($self) {
    return $CURRENT_STREAM{ $self->{ordinal} };
}

sub compile ($self, $source, %args) {
    Carp::croak("The source is required") unless defined $source;
    _check_keys(\%args, qw(name options name_expressions));
    my $options = $args{options} // [];
    Carp::croak("options must be an array reference") unless ref $options eq 'ARRAY';
    my $expressions = $args{name_expressions} // [];
    Carp::croak("name_expressions must be an array reference") unless ref $expressions eq 'ARRAY';
    for my $expression (@$expressions) {
        Carp::croak("Invalid name expression: " . ($expression // 'undef'))
            unless defined $expression && !ref $expression && length $expression;
        _check_c_string($expression, 'A name expression');
    }
    _check_c_string($source,     'The source');
    _check_c_string($args{name}, 'The name');
    _check_c_string($_,          'An option') for @$options;
    my $ctx = $self->_context;    # before the compile, which takes a while

    my @options = @$options;
    push @options, $self->_default_arch
        unless grep { /\A(?:-arch|--gpu-architecture)\b/ } @options;

    # After the caller's options, so that their -I directories come first.
    push @options, map { "--include-path=$_" } _toolkit_include_dirs();

    my ($image, $log, $lowered) =
        CUDA::DriverAPI::_compile($source, $args{name} // 'kernel.cu', \@options, $expressions);
    my %lowered = map { $expressions->[$_] => $lowered->[$_] } 0 .. $#$expressions;
    my $library = CUDA::DriverAPI::Memory::_at_caller(sub { CUDA::DriverAPI::_load_library_data($ctx, $image) });
    return $self->_program($library, $image, $log, \%lowered);
}

sub load ($self, $image, %args) {
    _check_keys(\%args, qw(lowered_names));
    Carp::croak("The image is empty") unless defined $image && length $image;
    my $lowered = _lowered_names($args{lowered_names});
    my $ctx     = $self->_context;
    my $library = CUDA::DriverAPI::Memory::_at_caller(sub { CUDA::DriverAPI::_load_library_data($ctx, $image) });
    return $self->_program($library, $image, '', $lowered);
}

sub load_file ($self, $path, %args) {
    _check_keys(\%args, qw(lowered_names));
    Carp::croak("No such file: $path") unless defined $path && -f $path;
    my $lowered = _lowered_names($args{lowered_names});
    return $self->_program(CUDA::DriverAPI::_load_library($self->_context, $path), undef, '', $lowered);
}

sub _lowered_names ($names) {
    $names //= {};
    Carp::croak("lowered_names must be a hash reference") unless ref $names eq 'HASH';
    _check_c_string($names->{$_}, "The lowered name of $_") for sort keys %$names;
    return {%$names};
}

sub destroy ($self) {
    return false unless $self->{context};

    # A forked child inherits the objects but not a usable CUDA context:
    # drop them without calling the driver, which belongs to the parent.
    unless ($self->_in_owner_process) {
        delete $self->{context};
        $self->@{qw(allocations libraries resources owners)} = ({}, {}, {}, {});
        return true;
    }

    # The capturing stream and the context must outlive the capture.
    CUDA::DriverAPI::Graph::_refuse('Destroying the device');
    my $ctx = delete $self->{context};

    # Release everything even if a step fails (e.g. a sticky kernel error),
    # then report the first failure.
    my @errors;
    my $attempt = sub ($code, @args) {
        try {
            $code->(@args);
        }
        catch ($e) {
            push @errors, $e;
        }
        return;
    };
    $attempt->(\&CUDA::DriverAPI::_synchronize,    $ctx);
    $attempt->(\&CUDA::DriverAPI::_free,           $ctx, $_)      for keys %{ $self->{allocations} };
    $attempt->($_->[0],                            $ctx, $_->[1]) for values %{ $self->{resources} };
    $attempt->(\&CUDA::DriverAPI::_unload_library, $ctx, $_)      for values %{ $self->{libraries} };
    $attempt->(\&CUDA::DriverAPI::_destroy,        $self->{ordinal});
    $self->@{qw(allocations libraries resources owners)} = ({}, {}, {}, {});

    die $errors[0] if @errors;
    return true;
}

sub DESTROY ($self) {

    # A device object going out of scope during a capture (another object for
    # the same device: the capturing stream keeps its own alive) is destroyed
    # once the capture has ended, like the frees. The handles move to a copy,
    # so that this object is not resurrected.
    if ($CUDA::DriverAPI::Graph::DEFERRED && $self->{context} && $self->_in_owner_process) {
        my $copy = bless {%$self}, ref $self;
        %$self = ();
        push @$CUDA::DriverAPI::Graph::DEFERRED, sub { $copy->destroy };
        return;
    }
    $self->destroy;
    return;
}

# Driver handles must not be shared with cloned interpreters (ithreads),
# otherwise each clone would free them again in DESTROY.
sub CLONE_SKIP { return 1 }

# A thread started inside with_stream gets no streams (they are not cloned).
sub CLONE ($class) {
    %CURRENT_STREAM = ();
    return;
}

sub _context ($self) {
    my $ctx = $self->{context} // Carp::croak("The device has already been destroyed");
    Carp::croak("CUDA objects cannot be used in a forked child process; exec a new program to use the GPU there")
        unless $self->_in_owner_process;
    return $ctx;
}

sub _in_owner_process ($self) {
    return defined $self->{pid} && $self->{pid} == $$;
}

# The value of a named constant (see CUDA::DriverAPI::Constants), or a
# number given directly for a name newer than the module.
sub _constant ($table, $what, $name) {
    Carp::croak("A $what name is required") unless defined $name;
    if ($name =~ /\A[0-9]+\z/) {
        Carp::croak("Unknown $what: $name")
            unless CUDA::DriverAPI::Memory::_digits_at_most($name, $CUDA::DriverAPI::Memory::INT_MAX);
        return 0 + $name;
    }
    return $table->{$name} // Carp::croak("Unknown $what: $name");
}

# Writes the initial data of a new buffer, freeing the buffer at once if that
# fails instead of leaving it to the caller's garbage.
sub _initialize ($buffer, $data) {
    my $written = eval { $buffer->write($data); 1 };
    return if $written;
    my $error = $@;
    eval { $buffer->free; 1 } or undef;    # report the write error, not a failure to free
    die $error;
}

# A string that reaches the driver or NVRTC as a C string would be cut at a
# NUL byte.
sub _check_c_string ($value, $what) {
    Carp::croak("$what cannot contain a NUL byte") if defined $value && !ref $value && $value =~ /\0/;
    return;
}

# The length of byte data; wide characters croak at the caller's line.
sub _byte_length ($data) {
    return CUDA::DriverAPI::Memory::_at_caller(sub { CUDA::DriverAPI::_byte_length($data) });
}

# One helper for unknown named arguments, shared with the buffers.
sub _check_keys ($args, @known) {
    return CUDA::DriverAPI::Memory::_check_keys($args, @known);
}

# A non-negative integer without leading zeros. Large values stay strings, so
# sizes beyond 2**53 keep every digit.
sub _size ($value, $what) {
    Carp::croak("Invalid $what: " . ($value // 'undef'))
        unless defined $value
        && $value =~ /\A[0-9]+\z/
        && CUDA::DriverAPI::Memory::_digits_at_most($value, $CUDA::DriverAPI::Memory::U64_MAX);
    return $value =~ s/\A0+(?=[0-9])//r;
}

# Buffers and Programs identify their resource by a token as well as by its
# address: the driver reuses addresses, so after free or destroy a stale object
# could otherwise release or use a newer allocation at the same address.
my $last_token = 0;

sub _own ($self, $handle) {
    return $self->{owners}{$handle} = ++$last_token;
}

sub _owns ($self, $handle, $token) {
    return defined $token && ($self->{owners}{$handle} // 0) == $token;
}

# Why the context is gone, or undef while it is retained (like _context, but
# without the forked-child check).
sub _gone ($self) {
    return defined $self->{context} ? undef : "The device has already been destroyed";
}

# Called by Buffer and Program when they go away. A no-op once the context or
# the resource has already been released (e.g. by destroy).
# Releasing happens in two steps. The owner token goes at once, so the
# released object can no longer use the handle. The handle's record goes only
# once the driver call succeeded, so that destroy can retry it after an error
# instead of leaking it. During a capture, where the driver refuses frees, the
# driver call waits until the capture has ended.
sub _release_allocation ($self, $ptr, $token) {
    return false unless $self->_owns($ptr, $token);
    delete $self->{owners}{$ptr};
    $self->_release_now_or_later(
        sub {
            return unless exists $self->{allocations}{$ptr};
            CUDA::DriverAPI::_free($self->{context}, $ptr) if $self->{context} && $self->_in_owner_process;
            delete $self->{allocations}{$ptr};
        }
    );
    return true;
}

sub _release_library ($self, $key, $token) {
    return false unless $self->_owns($key, $token);
    delete $self->{owners}{$key};
    $self->_release_now_or_later(
        sub {
            my $library = $self->{libraries}{$key} // return;
            CUDA::DriverAPI::_unload_library($self->{context}, $library)
                if $self->{context} && $self->_in_owner_process;
            delete $self->{libraries}{$key};
        }
    );
    return true;
}

sub _own_resource ($self, $key, $destructor, $handle) {
    $self->{resources}{$key} = [ $destructor, $handle ];
    return $self->_own($key);
}

sub _release_resource ($self, $key, $token) {
    return false unless $self->_owns($key, $token);
    delete $self->{owners}{$key};
    $self->_release_now_or_later(
        sub {
            my $resource = $self->{resources}{$key} // return;
            try {
                $resource->[0]->($self->{context}, $resource->[1]) if $self->{context} && $self->_in_owner_process;
            }
            catch ($e) {

                # _host_free frees the memory even when waiting for queued
                # work before it fails: keep no record that would free it twice.
                delete $self->{resources}{$key}
                    if Scalar::Util::blessed($e) && $e->isa('CUDA::DriverAPI::Error') && $e->call eq 'CtxSynchronize';
                die $e;
            }
            delete $self->{resources}{$key};
        }
    );
    return true;
}

sub _release_now_or_later ($self, $release) {
    if ($CUDA::DriverAPI::Graph::DEFERRED) {
        push @$CUDA::DriverAPI::Graph::DEFERRED, $release;
        return;
    }
    $release->();
    return;
}

# Every method that queues device work (kernel launches, fills, device copies,
# event records, waits) gets its stream handle here, with the objects the work
# uses: during a capture the graph keeps them alive (CUDA::DriverAPI::Graph).
sub _queue ($self, $stream, @objects) {
    my $handle = $self->_stream_handle($stream);
    CUDA::DriverAPI::Graph::_keep(@objects);
    return $handle;
}

# The stream handle for device work: the given stream, the current one
# (with_stream), or 0 for the legacy default stream.
sub _stream_handle ($self, $stream) {
    my $handle = _resolve_stream($self, $stream);
    Carp::croak("During a capture, work must go to the capturing stream")
        if defined $CUDA::DriverAPI::Graph::CAPTURE_STREAM && $handle != $CUDA::DriverAPI::Graph::CAPTURE_STREAM;
    return $handle;
}

sub _resolve_stream ($self, $stream) {
    $stream //= $CURRENT_STREAM{ $self->{ordinal} } // return 0;
    Carp::croak("stream must be a CUDA::DriverAPI::Stream")
        unless blessed $stream && $stream->isa('CUDA::DriverAPI::Stream');
    return $stream->_handle_for($self);
}

sub _program ($self, $library, $image, $log, $lowered) {
    my $key = "library:$library";
    $self->{libraries}{$key} = $library;
    return CUDA::DriverAPI::Program->_new($self, $library, $key, $self->_own($key), $image, $log, $lowered);
}

# The toolkit's header directories, found when the module was built and saved
# by builder/MyBuilder.pm in the generated CUDA::DriverAPI::ConfigData.
sub _toolkit_include_dirs () {
    state $dirs = do {
        my $saved =
            eval { require CUDA::DriverAPI::ConfigData; CUDA::DriverAPI::ConfigData->config('nvrtc_include_dirs') };
        [ grep { -d } @{ $saved // [] } ];
    };
    return @$dirs;
}

# Compile for the device's own architecture (cubin, no JIT) when NVRTC supports
# it; otherwise emit PTX for the newest older architecture and let the driver
# JIT-compile it.
sub _default_arch ($self) {
    return $self->{default_arch} //= $self->_find_default_arch;
}

sub _find_default_arch ($self) {
    my ($major, $minor) = $self->compute_capability;
    my $device = $major * 10 + $minor;
    my @archs  = CUDA::DriverAPI::_nvrtc_supported_archs();

    return "--gpu-architecture=sm_$device" if grep { $_ == $device } @archs;
    my ($newest) = sort { $b <=> $a } grep { $_ < $device } @archs;
    Carp::croak("NVRTC supports no architecture for compute capability $major.$minor") unless $newest;
    return "--gpu-architecture=compute_$newest";
}

1;

__END__

=encoding utf-8

=for stopwords NVRTC PTX cubin fatbin JIT

=head1 NAME

CUDA::DriverAPI::Device - A CUDA device and its primary context

=head1 SYNOPSIS

    my $dev = CUDA::DriverAPI->device(0);
    say $dev->name, ': compute capability ', join '.', $dev->compute_capability;

    my $buffer  = $dev->buffer(size => 4096);
    my $program = $dev->compile($source);

=head1 DESCRIPTION

Returned by L<CUDA::DriverAPI/device>. It retains the device's primary
context (shared with the CUDA Runtime API and with every other object for the
same device) and allocates memory and loads code on it.

Every object created from it (buffers, programs, streams, events) keeps its
device object alive. The context is released when the device object and
everything created from it have gone out of scope, or by C<destroy>.

=head1 METHODS

=head2 Queries

=over 4

=item C<< $dev->ordinal >>

The device ordinal given to L<CUDA::DriverAPI/device>.

=item C<< $dev->name >>

The product name, e.g. C<NVIDIA GeForce RTX 4070 SUPER>.

=item C<< $dev->compute_capability >>

C<($major, $minor)>, e.g. C<(8, 9)>. Call this and the other methods
returning a pair (C<memory_info>, C<stream_priority_range>) in list context:
in scalar context they return the last number only.

=item C<< $dev->total_memory >>

The device memory in bytes.

=item C<< $dev->memory_info >>

C<($free, $total)> device memory in bytes, as the driver sees it now.

=item C<< $dev->attribute($name) >>

A device attribute: the name of a C<CU_DEVICE_ATTRIBUTE_*> constant in lower
case without the prefix, e.g. C<multiprocessor_count>, C<warp_size> or
C<max_shared_memory_per_block_optin> (see L<CUDA::DriverAPI::Constants>), or
its number.

=item C<< $dev->uuid >>

The device UUID, e.g. C<3aef0c75-9640-6e46-2f81-1f6f759f7325> (as
C<nvidia-smi -L> shows it after C<GPU->).

=item C<< $dev->pci_bus_id >>

The PCI bus id, e.g. C<0000:01:00.0>.

=item C<< $dev->limit($name) >>

=item C<< $dev->limit($name => $value) >>

Returns, or sets and returns, a limit of the primary context, such as
C<stack_size>, C<printf_fifo_size> or C<malloc_heap_size> (the
C<CU_LIMIT_*> names in lower case). The limits are shared by every user of the
primary context.

=back

=head2 Memory

=over 4

=item C<< $dev->buffer(size => $bytes) >>

=item C<< $dev->buffer(data => $bytes) >>

Allocates device memory and returns a L<CUDA::DriverAPI::Buffer>, freed when
it goes out of scope. With C<data>, the memory is C<length($bytes)> bytes and
initialized with C<$bytes> (a byte string, as for
L<CUDA::DriverAPI::Buffer/write>); with C<size>, it is uninitialized. A size
of 0 gives an empty buffer.

=item C<< $dev->wrap_buffer(ptr => $ptr, size => $bytes) >>

Returns a L<CUDA::DriverAPI::Buffer> for device memory allocated elsewhere
(e.g. by another library on the same context). It is never freed by this
module, and the caller must keep the memory alive while the buffer is used.

=item C<< $dev->host_buffer(size => $bytes) >>

=item C<< $dev->host_buffer(data => $bytes) >>

Allocates page-locked host memory and returns a
L<CUDA::DriverAPI::HostBuffer>, for asynchronous copies with
L<CUDA::DriverAPI::Buffer/copy_from> and L<CUDA::DriverAPI::Buffer/copy_to>.

=item C<< $dev->managed_buffer(size => $bytes) >>

=item C<< $dev->managed_buffer(data => $bytes) >>

Allocates managed (unified) memory and returns a L<CUDA::DriverAPI::Buffer>.
The driver migrates it between host and device on demand, so it may be larger
than the free device memory on devices that support oversubscription. It is
read and written like any buffer; this module does not touch it directly from
the host, which is unsafe while kernels run on devices without
C<concurrent_managed_access> (e.g. under WSL). Croaks if the device has no
C<managed_memory>.

=back

=head2 Streams and events

=over 4

=item C<< $dev->stream(priority => $priority, non_blocking => $bool) >>

Creates a L<CUDA::DriverAPI::Stream>. A lower C<priority> number is a higher
priority (default: 0; see C<stream_priority_range>). Unless C<non_blocking>
is true, the stream synchronizes with the legacy default stream.

=item C<< $dev->stream_priority_range >>

C<($least, $greatest)> stream priorities, e.g. C<(0, -5)>.

=item C<< $dev->event(timing => $bool) >>

Creates a L<CUDA::DriverAPI::Event>. C<timing> (default: true) enables
C<elapsed_since>; events without it are cheaper.

=item C<< $dev->with_stream($stream, sub { ... }) >>

Calls the code with C<$stream> as the current stream of this device (every
device object for the same ordinal), and returns what the code returns. Kernel
launches, C<fill>, copies, reads, writes and event records that are not given
a C<stream> use the current stream. It is restored when the code returns or
dies, and calls can nest. Work on a non-blocking stream is not ordered with
the legacy default stream, so after a C<with_stream> block on one, read the
results on that stream or synchronize it first.

=item C<< $dev->current_stream >>

The current stream, or C<undef> outside C<with_stream> (work then goes to the
legacy default stream).

=back

=head2 Code

=over 4

=item C<< $dev->compile($source, %args) >>

Compiles CUDA C++ source with NVRTC, loads it and returns a
L<CUDA::DriverAPI::Program>.

C<name> is the file name shown in compiler messages (default: C<kernel.cu>).
C<options> is an array reference of NVRTC options such as C<-std=c++20>.
Unless it contains C<--gpu-architecture> (or C<-arch>), the code is compiled
for the device's own architecture (a cubin), or for the newest older virtual
architecture NVRTC knows (PTX, compiled by the driver). The headers of the
CUDA Toolkit the module was built with (e.g. C<cuda_fp16.h>,
C<< cuda/std/... >>) are found without options; directories given with C<-I>
are searched first. (For a toolkit installed into F</usr> by distribution
packages only F</usr/include/cccl> is added, since F</usr/include> also holds
host headers; pass C<-I/usr/include> yourself if a kernel needs headers from
there.)

C<name_expressions> is an array reference of C++ names to make available
under their source spelling, e.g. C<< 'scale<float>' >> for a template
kernel instance or C<'&table'> for a variable in a namespace. Kernels and
variables declared C<extern "C"> need none.

A compile error dies with a L<CUDA::DriverAPI::Error> whose C<log> holds the
compiler output.

=item C<< $dev->load($image, lowered_names => \%names) >>

Loads a compiled image (cubin, fatbin or PTX, e.g. a saved
C<< $program->image >>) and returns a L<CUDA::DriverAPI::Program>. Use it to
cache compiled code across processes, keyed by C<compute_capability>; save
C<< $program->lowered_names >> with it and pass them back as C<lowered_names>
if it was compiled with C<name_expressions>. The driver loads code lazily, so
an invalid image is reported when a kernel is first looked up in it.
Load only images you trust: the driver takes no length and reads the sizes
recorded in the image, so a truncated or crafted one can make it read past
the end of the string.

=item C<< $dev->load_file($path, lowered_names => \%names) >>

The same for a cubin, fatbin or PTX file.

=item C<< $dev->link_code(\@inputs) >>

Links separately compiled device code, e.g. kernels that call C<__device__>
functions defined in another source, and returns the loaded
L<CUDA::DriverAPI::Program>. Its C<image> is the linked cubin and its C<log>
holds the compiler and linker messages. Each input is a hash reference:

    { source => $cuda_source, name => 'a.cu', options => [ ... ] }
    { ptx => $ptx }    { cubin => $cubin }    { fatbin => $fatbin }
    { object => $o }   { library => $a }      { file => 'path.ptx' }

A C<source> is compiled with C<--relocatable-device-code=true>, to PTX for
the device's architecture unless C<options> choose one. A C<file> is typed by
its extension (C<.ptx>, C<.cubin>, C<.fatbin>, C<.o>, C<.a>), so
F<libcudadevrt.a> of the toolkit can be added for dynamic parallelism.
C<cubin>, C<object> and C<library> inputs must hold relocatable device code
(compiled with C<--relocatable-device-code=true> or C<nvcc -dc>): the
C<image> of an ordinary C<compile> or of another link cannot be linked again.
C<name> (not for a C<file>) is used in messages; C<options> apply to a
C<source> only. A link error dies with a
L<CUDA::DriverAPI::Error> whose C<log> holds the linker output.

=back

=head2 Synchronization and lifetime

=over 4

=item C<< $dev->synchronize >>

Waits until all work queued on the device has finished, and reports an error
raised by a kernel.

=item C<< $dev->destroy >>

Waits for pending work, frees all memory, streams, events and code of this
object, and releases the primary context. Objects created from it can no
longer be used. Called automatically when the object and everything created
from it have gone out of scope. Returns false if already destroyed. Croaks
during a L<CUDA::DriverAPI::Stream/capture>; a device object going out of
scope during one is destroyed once the capture has ended.

=back

=cut
