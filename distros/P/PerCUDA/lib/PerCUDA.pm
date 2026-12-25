package PerCUDA;
use v5.40;
use Carp          ();
use Cwd           ();
use Symbol        ();
use Scalar::Util  qw(looks_like_number);
use PerCUDA::Data ();
use PerCUDA::Parser;
use PerCUDA::Analyzer qw(index_dim declared_function infer_types);
use PerCUDA::CodeGen::CUDA;
use PerCUDA::CodeGen::Perl;
use PerCUDA::Engine::Perl;
use PerCUDA::Engine::GPU;

our $VERSION = "v0.0.1";

# Errors raised inside the engines point at the caller of run, not at PerCUDA.
our @CARP_NOT = qw(PerCUDA::Engine PerCUDA::Kernel PerCUDA::Context);

# The directory perl started in: kernel subs are read from their source file
# by the path perl compiled them from, which may be relative to it.
our $START_DIR = Cwd::getcwd();

# Runners, :GPU subs and CUDA objects belong to the interpreter that made
# them: perl clones them into a thread, where they cannot work (the kernel
# tables are keyed by address, and CUDA objects are not thread-safe). So a
# thread gets a clear error instead of an internal one.
my $IN_THREAD = 0;

sub CLONE { $IN_THREAD = 1; return }

sub _not_in_thread () {
    Carp::croak('PerCUDA: ithreads are not supported: use PerCUDA in the main thread (or fork: perl_processes)')
        if $IN_THREAD;
    return;
}

sub new ($class, %args) {
    _not_in_thread();
    local $@;    # evals of the engines must not clobber the caller's $@
    _check_options({ map { $_ => $args{$_} } grep { $_ ne '_context' } keys %args }, '', 'source');

    # The options of a context (internal: from PerCUDA::Context->kernel), then
    # those of a :GPU sub's attribute, then those given here; argument types
    # and constants merge by name, and a context fixes engine and device.
    my $shared = delete $args{_context} // {};
    Carp::croak("PerCUDA: _context is internal (use PerCUDA->context(...)->kernel(...))") unless ref $shared eq 'HASH';
    my $attribute = {};
    if (ref $args{source} eq 'CODE' && $INC{'PerCUDA/Kernel.pm'}) {
        $attribute    = { %{ PerCUDA::Kernel->attribute_args($args{source}) // {} } };
        $args{source} = $attribute->{source} if $attribute->{source};
        delete @$attribute{qw(source engine device)} if %$shared;
    }
    for my $level ($shared, $attribute, \%args) {
        Carp::croak("PerCUDA: 'constant' must be a hash reference of name => number")
            if defined $level->{constant} && ref $level->{constant} ne 'HASH';
    }
    my @argument = map  { @{ $_->{argument} // [] } } $attribute, \%args;
    my @constant = grep { defined } map { $_->{constant} } $attribute, \%args;

    # A context's argument types and constants apply to the kernels that use
    # those names (barewords for constants), not to every kernel.
    my %shared          = %$shared;
    my @shared_argument = @{ delete $shared{argument} // [] };
    my %shared_constant = %{ delete $shared{constant} // {} };
    %args = (
        %shared, %$attribute, %args,
        @argument ? (argument => \@argument)                : (),
        @constant ? (constant => { map { %$_ } @constant }) : (),
    );
    my $source = $args{source}   // Carp::croak("PerCUDA: 'source' is required");
    my $pairs  = $args{argument} // (ref $source || !@shared_argument ? undef : [@shared_argument]);
    Carp::croak("PerCUDA: 'argument' is required (unless the source is a code reference)")
        if !defined $pairs && ref $source ne 'CODE';
    $pairs //= [];
    Carp::croak("PerCUDA: 'argument' must be an array reference of name => type pairs")
        unless ref $pairs eq 'ARRAY' && @$pairs % 2 == 0;
    my @arguments = map { [ $pairs->[ $_ * 2 ], $pairs->[ $_ * 2 + 1 ] ] } 0 .. @$pairs / 2 - 1;

    # source => \&sub or sub (...) { ... }: the body is read from the source
    # file, the signature gives the arguments and their order, and those
    # without a type in 'argument' get a default one.
    my $package;    # of a kernel sub, for its use constant NAME => ...
    if (ref $source eq 'CODE') {
        require PerCUDA::Kernel;
        (my $names, my $body, $package) = PerCUDA::Kernel->source_of($source);
        my %param = map { $_ => 1 } @$names;
        my %type  = (
            (
                map { $param{ $shared_argument[ $_ * 2 ] } ? @shared_argument[ $_ * 2, $_ * 2 + 1 ] : () }
                    0 .. @shared_argument / 2 - 1
            ),
            map { @$_ } @arguments
        );
        for my $pair (@arguments) {
            Carp::croak("PerCUDA: argument '$pair->[0]' is not a parameter of the kernel sub")
                unless $param{ $pair->[0] };
        }
        @arguments = map { [ $_, $type{$_} ] } @$names;
        $source    = $body;
    }
    Carp::croak("PerCUDA: 'source' must be a string or a code reference") if ref $source;

    my $precision = $args{precision} // 'single';
    Carp::croak("PerCUDA: precision must be 'single' or 'double'") unless $precision =~ /\A(?:single|double)\z/;
    my $mode = $args{mode} // 'compat';
    Carp::croak("PerCUDA: mode must be 'fast', 'compat' or 'exact'") unless $mode =~ /\A(?:fast|compat|exact)\z/;
    my $perl_processes = $args{perl_processes} // 1;
    Carp::croak("PerCUDA: perl_processes must be a positive integer or 'max'")
        unless $perl_processes =~ /\A(?:[1-9][0-9]*|max)\z/;
    $perl_processes = _cpu_count() if $perl_processes eq 'max';

    my $ast       = PerCUDA::Parser->new(source => $source)->parse;
    my $constants = $args{constant} // {};
    Carp::croak("PerCUDA: 'constant' must be a hash reference of name => number") unless ref $constants eq 'HASH';
    for my $name (keys %$constants) {
        Carp::croak("PerCUDA: constant '$name' is also an argument") if grep { $_->[0] eq $name } @arguments;
    }

    # A context's constant whose name the kernel uses for an argument or a
    # variable of its own only replaces the bareword.
    my %own = map { $_->[0] => 1 } @arguments;
    PerCUDA::Analyzer::walk(
        $ast,
        sub ($n) {
            $own{ $n->{name} } = 1 if $n->{t} eq 'my' || $n->{t} eq 'foreach';
            $own{$_} = 1 for $n->{t} eq 'index' ? @{ $n->{names} } : ();
        }
    );
    my %shared_bare = map { $_ => $shared_constant{$_} } grep { $own{$_} } keys %shared_constant;
    $constants = { (map { $_ => $shared_constant{$_} } grep { !$own{$_} } keys %shared_constant), %$constants };
    my $barewords =
        { (defined $package ? %{ PerCUDA::Kernel->package_constants($package, $ast) } : ()), %shared_bare };
    PerCUDA::Analyzer::substitute_constants($ast, $constants, $barewords);

    # The grid: the shape of an array argument, or sizes given as integers
    # and scalar argument names.
    my $size = $args{size};
    Carp::croak("PerCUDA: size must be an argument name or an array reference of 1 to 3 sizes")
        if ref $size && (ref $size ne 'ARRAY' || !@$size || @$size > 3);

    # Default types (only for a code reference source).
    my @untyped = ref $args{source} ? map { $_->[0] } grep { !defined $_->[1] } @arguments : ();
    if (@untyped) {
        my %size_names = map { $_ => 1 } grep { !/\A[0-9]+\z/ } ref $size ? @$size : ($size // ());
        my $types      = infer_types($ast, \@untyped, $precision eq 'double' ? 'd' : 'f', \%size_names);
        $_->[1] //= $types->{ $_->[0] } for @arguments;
    }

    # size => 'n' with an integer scalar n means size => ['n'] (for an unused
    # argument, the value passed to run decides)
    if (defined $size && !ref $size) {
        my ($pair) = grep { $_->[0] eq $size } @arguments;
        $size = [$size] if $pair && (PerCUDA::Data::type_code($pair->[1]) // '') eq 'i' && _used_as_scalar($ast, $size);
    }

    # The grid has as many dimensions as my (...) = thread_index() declares.
    my $declared = index_dim($ast);
    my $dim      = $declared // (ref $size ? scalar @$size : 1);
    Carp::croak("PerCUDA: size gives " . @$size . " dimension(s) but " . declared_function($ast) . " gives $dim")
        if ref $size && @$size != $dim;

    my $an  = PerCUDA::Analyzer->new(ast => $ast, dim => $dim, arguments => \@arguments, precision => $precision);
    my %arg = map { $_->{name} => $_ } @{ $an->args };

    # By default run returns every array the kernel writes.
    my $returns = $args{returns}
        // [ map { $_->{name} } grep { $_->{kind} eq 'array' && $_->{written} } @{ $an->args } ];
    $returns = [$returns] unless ref $returns;
    for my $name (@$returns) {
        Carp::croak("PerCUDA: '$name' in returns is not an argument") unless $arg{$name};
        Carp::croak("PerCUDA: '$name' in returns must be an array used in the kernel")
            unless $arg{$name}{kind} eq 'array';
    }

    if (ref $size) {
        for my $s (@$size) {
            next if defined $s && $s =~ /\A[0-9]+\z/;
            Carp::croak("PerCUDA: size '" . ($s // '') . "' must be an integer or a scalar argument")
                unless defined $s && $arg{$s} && $arg{$s}{kind} ne 'array';
            Carp::croak("PerCUDA: size '$s' must be an int argument") unless $arg{$s}{type} eq 'i';
        }
    }
    my $candidates;
    if (!ref $size && !defined $size) {

        # By default the grid is the shape of the first non-empty array passed
        # to run, among: arrays the kernel reads with at least as many
        # dimensions as the grid, other arrays with that many (any arrays if
        # none has).
        my @arrays = grep { $_->{kind} eq 'array' } @{ $an->args };
        my @full   = grep { $_->{rank} >= $dim } @arrays;
        my %seen;
        my @from = @full ? @full : @arrays;    # arrays with fewer dimensions only when nothing else
        $candidates = [ grep { !$seen{$_}++ } map { $_->{name} } (grep { $_->{read} } @from), @from ];
        Carp::croak("PerCUDA: 'size' is required when the kernel uses no arrays") unless @$candidates;
        $size = $candidates->[0];
    }
    elsif (!ref $size) {
        Carp::croak("PerCUDA: size '$size' is not an argument") unless $arg{$size};
        Carp::croak("PerCUDA: size '$size' must be an array") if $arg{$size}{kind} eq 'scalar';
    }

    my $engine = $args{engine} // PerCUDA::default_engine();

    my $check = $args{check} ? 1 : 0;
    my $self  = bless {
        analyzer   => $an,
        arguments  => \@arguments,
        mode       => $mode,
        check      => $check,
        size       => $size,
        candidates => $candidates,
        precision  => $precision,
    }, $class;
    my %common = (analyzer => $an, size => $size, candidates => $candidates, returns => $returns, check => $check);

    my $context = _select_context($engine, $args{device});

    $self->{engine} =
        $context
        ? PerCUDA::Engine::GPU->new(
        %common,
        context   => $context,
        source    => $self->cuda_source,
        precision => $precision,
        cache_dir => $args{cache_dir},
        )
        : PerCUDA::Engine::Perl->new(%common, mode => $mode, processes => $perl_processes);
    return $self;
}

sub engine ($self) { return $self->{engine}->name }

# The GPU in use (name, compute_capability, memory), or undef on the perl engine.
sub device ($self) { return $self->{engine}->device }

# Every CUDA device as $runner->device describes it.
sub devices ($class) { return PerCUDA::Engine::GPU->devices }

# The arguments in run order with their types: (name => type, ...).
sub arguments ($self) {
    return map { $_->{name} => PerCUDA::Data::type_name($_->{type}) } @{ $self->{analyzer}->args };
}

# The options of new (and of PerCUDA->context, configure and :GPU).
my @OPTIONS = qw(argument size returns constant precision mode engine check perl_processes cache_dir device);

# Checks the options in %$options as far as they can be checked without the
# kernel: removed and unknown names (listing the valid ones), then the type
# of every value, so that a wrong value is reported by name instead of
# failing later in a dereference. An undefined value is "not given". $label
# is ':GPU ' for the options of the attribute; @extra are further names
# allowed (source for new).
sub _check_options ($options, $label = '', @extra) {
    for my $key (sort keys %$options) {
        my $removed = PerCUDA::Data::removed_option($key);
        Carp::croak("PerCUDA: $removed") if $removed;
    }
    my %known = map { $_ => 1 } @OPTIONS, @extra;
    for my $key (sort keys %$options) {
        Carp::croak("PerCUDA: unknown ${label}option '$key' (valid options: " . join(', ', sort keys %known) . ')')
            unless $known{$key};
    }
    my %o    = map { defined $options->{$_} ? ($_ => $options->{$_}) : () } @OPTIONS;
    my $text = sub ($value) { ref $value ? ref $value : "'$value'" };
    my $name = sub ($value) { defined $value && !ref $value && length $value };

    if (exists $o{argument}) {
        my $argument = $o{argument};
        Carp::croak("PerCUDA: 'argument' must be an array reference of name => type pairs")
            unless ref $argument eq 'ARRAY' && @$argument % 2 == 0;
        my %seen;
        for my $i (map { $_ * 2 } 0 .. @$argument / 2 - 1) {
            my ($arg, $type) = @$argument[ $i, $i + 1 ];
            Carp::croak("PerCUDA: 'argument' names must be non-empty strings, not " . ($arg // 'undef'))
                unless $name->($arg);
            Carp::croak("PerCUDA: argument '$arg' is given twice in 'argument'") if $seen{$arg}++;
            Carp::croak("PerCUDA: argument '$arg' has unknown type " . $text->($type) . ' (use int, float or double)')
                if defined $type && !PerCUDA::Data::type_code($type);
        }
    }
    if (exists $o{size}) {
        my $size    = $o{size};
        my $message = 'PerCUDA: size must be an argument name or an array reference of 1 to 3 sizes';
        if (ref $size) {
            Carp::croak($message)
                unless ref $size eq 'ARRAY' && @$size >= 1 && @$size <= 3 && !grep { !$name->($_) } @$size;
        }
        else {
            Carp::croak($message) unless $name->($size);
        }
    }
    if (exists $o{returns}) {
        my $returns = $o{returns};
        Carp::croak('PerCUDA: returns must be an argument name or an array reference of names')
            unless ref $returns ? ref $returns eq 'ARRAY' && !grep { !$name->($_) } @$returns : $name->($returns);
    }
    Carp::croak("PerCUDA: 'constant' must be a hash reference of name => number")
        if exists $o{constant} && ref $o{constant} ne 'HASH';
    Carp::croak("PerCUDA: precision must be 'single' or 'double', not " . $text->($o{precision}))
        if exists $o{precision} && (ref $o{precision} || $o{precision} !~ /\A(?:single|double)\z/);
    Carp::croak("PerCUDA: mode must be 'fast', 'compat' or 'exact', not " . $text->($o{mode}))
        if exists $o{mode} && (ref $o{mode} || $o{mode} !~ /\A(?:fast|compat|exact)\z/);
    Carp::croak("PerCUDA: engine must be 'gpu' or 'perl', not " . $text->($o{engine}))
        if exists $o{engine} && (ref $o{engine} || $o{engine} !~ /\A(?:gpu|perl)\z/);
    Carp::croak('PerCUDA: check must be true or false, not ' . $text->($o{check}))
        if ref $o{check} && !Scalar::Util::blessed($o{check});
    Carp::croak("PerCUDA: perl_processes must be a positive integer or 'max', not " . $text->($o{perl_processes}))
        if exists $o{perl_processes} && (ref $o{perl_processes} || $o{perl_processes} !~ /\A(?:[1-9][0-9]*|max)\z/);
    Carp::croak('PerCUDA: cache_dir must be a directory name, not ' . $text->($o{cache_dir}))
        if ref $o{cache_dir};
    Carp::croak('PerCUDA: device must be a CUDA device ordinal (a non-negative integer), not ' . $text->($o{device}))
        if exists $o{device} && (ref $o{device} || $o{device} !~ /\A(?:0|[1-9][0-9]*)\z/);
    return;
}

# The GPU context for the engine and device options, or undef for the perl
# engine. $engine is undef when automatic and $device undef when not given.
# Automatic selection falls back to perl when there is no usable CUDA at all;
# a device that was asked for but does not exist (while CUDA works) is an
# error, not a silent fallback.
sub _select_context ($engine, $device) {
    return undef if defined $engine && $engine eq 'perl';    ## no critic (ProhibitExplicitReturnUndef)
    my $ordinal = $device // 0;
    return PerCUDA::Engine::GPU->context($ordinal) if defined $engine;
    my $context = PerCUDA::Engine::GPU->context_available($ordinal);
    return $context if $context;
    return PerCUDA::Engine::GPU->context($ordinal) if defined $device && _cuda_device_count() > 0;    # croaks
    return undef;    ## no critic (ProhibitExplicitReturnUndef)
}

# Number of CUDA devices; 0 without CUDA::DriverAPI or a driver.
sub _cuda_device_count () {
    local $@;
    return eval { require CUDA::DriverAPI; CUDA::DriverAPI->can('device') ? CUDA::DriverAPI->device_count : 0 } || 0;
}

# The engine when none is given: $ENV{PERCUDA_ENGINE} (gpu or perl), like
# Taichi's TI_ARCH, or undef for automatic selection.
sub default_engine () {
    my $engine = $ENV{PERCUDA_ENGINE};
    return undef unless defined $engine && length $engine;    ## no critic (ProhibitExplicitReturnUndef)
    Carp::croak("PerCUDA: the environment variable PERCUDA_ENGINE must be 'gpu' or 'perl', not '$engine'")
        unless $engine =~ /\A(?:gpu|perl)\z/;
    return $engine;
}

# Functions of the :GPU subs' world, called as PerCUDA::name(...) or
# imported (use PerCUDA qw(configure array runner synchronize)), like
# Getopt::Long::Configure. PerCUDA->name(...) works as well.
my %EXPORT = map { $_ => 1 } qw(configure array runner synchronize);

sub _function_args (@args) {
    shift @args if @args && defined $args[0] && !ref $args[0] && $args[0] eq __PACKAGE__;
    return @args;
}

# $runner->array: on the runner's engine. array(...) as a function: on the
# engine of the caller's configuration (configure), like its :GPU subs.
sub array (@args) {
    _not_in_thread();
    local $@;    # loading modules and building engines must not clobber the caller's $@
    my $self = $args[0];
    if (Scalar::Util::blessed($self) && $self->isa(__PACKAGE__)) {
        shift @args;
        return _make_array($self->{engine}, $self->{precision}, @args);
    }
    require PerCUDA::Kernel;
    return PerCUDA::Kernel->package_context(scalar caller)->array(_function_args(@args));
}

# Waits until the GPU has finished every run, reporting a kernel error; does
# nothing on the perl engine. $runner->synchronize, or as a function for the
# caller's configuration.
sub synchronize (@args) {
    _not_in_thread();
    local $@;
    my $self = $args[0];
    if (Scalar::Util::blessed($self) && $self->isa(__PACKAGE__)) {
        $self->{engine}->synchronize;
        return;
    }
    require PerCUDA::Kernel;
    PerCUDA::Kernel->package_context(scalar caller)->synchronize;
    return;
}

# use PerCUDA: subs with the :GPU attribute run as kernels, and
# thread_index() and grid_size() compile in them (use PerCUDA () does neither).
# use PerCUDA qw(configure array runner synchronize): also import those functions.
# use PerCUDA { options }: also configure(options) when compiling, like
# use Getopt::Long qw(:config ...).
sub import ($class, @tags) {
    my $package = caller;
    require PerCUDA::Kernel;
    PerCUDA::Kernel->import_into($package);
    for my $tag (@tags) {
        if (ref $tag eq 'HASH') {
            PerCUDA::Kernel->configure($package, $tag);
        }
        elsif ($EXPORT{$tag}) {
            *{ Symbol::qualify_to_ref($tag, $package) } = __PACKAGE__->can($tag);
        }
        else {
            Carp::croak(
                "PerCUDA: unknown import '$tag' (use 'configure', 'array', 'runner', 'synchronize' or a hash of options)"
            );
        }
    }
    return;
}

# Options of the caller's :GPU subs and of array(), decided at run time:
# PerCUDA::configure(engine => $engine, precision => 'double').
sub configure (@options) {
    _not_in_thread();
    local $@;    # loading modules must not clobber the caller's $@
    require PerCUDA::Kernel;
    return PerCUDA::Kernel->configure(scalar caller, _function_args(@options));
}

# The runner behind a :GPU sub, e.g. for ->array, ->arguments or ->cuda_source.
sub runner (@args) {
    _not_in_thread();
    my ($code) = _function_args(@args);
    require PerCUDA::Kernel;
    return PerCUDA::Kernel->runner_of($code);
}

sub context ($class, %defaults) {
    _not_in_thread();
    require PerCUDA::Context;
    return PerCUDA::Context->new(%defaults);
}

# PerCUDA->array and PerCUDA::Context->array on $engine. Without a type, an
# ndarray of an integer type is an int one, of float or double keeps its type,
# and anything else is a float (double with precision => 'double').
my %NDARRAY_TYPE = (
    float  => 'f',
    double => 'd',
    map { $_ => 'i' } qw(byte sbyte short ushort long ulong longlong ulonglong indx),
);

sub _make_array ($engine, $precision, @args) {
    my $data = @args && (ref $args[0] || @args % 2) ? shift @args : undef;
    Carp::croak('PerCUDA: array takes optional data, then name => value pairs (type, dims)') if @args % 2;
    my %args = @args;
    for my $key (sort keys %args) {
        Carp::croak("PerCUDA: unknown array option '$key' (valid options: dims, type)")
            unless $key eq 'dims' || $key eq 'type';
    }
    my $type;
    if (defined $args{type}) {
        $type = PerCUDA::Data::type_code($args{type})
            // Carp::croak("PerCUDA: array type must be 'int', 'float' or 'double', not '$args{type}'");
    }
    else {
        $type = PerCUDA::Data::is_ndarray($data) ? $NDARRAY_TYPE{ $data->type . '' } : undef;
        $type //= ($precision // 'single') eq 'double' ? 'd' : 'f';
    }
    my ($source, $dims, $rank) = $engine->array_shape($data, $args{dims});
    if (defined $data && defined $args{dims}) {
        my $given = $args{dims};
        Carp::croak("PerCUDA: array dims ["
                . join(', ', map { $_ // 'undef' } ref $given eq 'ARRAY' ? @$given : $given)
                . "] do not match the shape of the data ["
                . join(', ', @$dims) . ']')
            unless ref $given eq 'ARRAY'
            && @$given == @$dims
            && !grep { !defined $given->[$_] || $given->[$_] ne $dims->[$_] } 0 .. $#$dims;
    }
    return $engine->make_array($source, $dims, $rank, $type);
}

sub _used_as_scalar ($ast, $name) {
    my $used = 0;
    PerCUDA::Analyzer::walk($ast, sub ($n) { $used = 1 if $n->{t} eq 'var' && $n->{name} eq $name });
    return $used;
}

# Number of CPUs this process may use, or 1: on Linux the CPUs it may run on
# (taskset, cpusets), capped by a cgroup CPU quota (containers); elsewhere
# every online CPU (BSD and macOS sysctl). $root prefixes the paths read, for
# tests.
sub _cpu_count ($root = '') {
    my $count = _allowed_cpus("$root/proc/self/status") // _lines("$root/proc/cpuinfo", qr/^processor\s*:/);
    if (!$count && $root eq '') {
        my $sysctl = `sysctl -n hw.ncpu 2>/dev/null` // '';
        $count = $1 if $sysctl =~ /\A([1-9][0-9]*)/;
    }
    $count ||= 1;
    my $quota = _cgroup_quota($root);
    return defined $quota && $quota < $count ? $quota : $count;
}

sub _read_file ($path) {
    open my $fh, '<', $path or return undef;    ## no critic (ProhibitExplicitReturnUndef)
    my $text = do { local $/; <$fh> };
    close $fh;
    return $text;
}

sub _lines ($path, $re) {
    my $text = _read_file($path) // return 0;
    return scalar grep { $_ =~ $re } split /\n/, $text;
}

# Cpus_allowed_list: 0-3,8,10-11
sub _allowed_cpus ($path) {
    my ($list) = (_read_file($path) // '') =~ /^Cpus_allowed_list:\s*(\S+)/m or return undef;    ## no critic (ProhibitExplicitReturnUndef)
    my $count = 0;
    for (split /,/, $list) {
        my ($from, $to) = /\A(\d+)(?:-(\d+))?\z/ or return undef;    ## no critic (ProhibitExplicitReturnUndef)
        $count += ($to // $from) - $from + 1;
    }
    return $count || undef;
}

# The tightest CPU quota (quota / period, rounded up) of the process's
# cgroup and its ancestors: cpu.max in cgroup v2, cpu.cfs_quota_us and
# cpu.cfs_period_us in cgroup v1. undef without a quota.
sub _cgroup_quota ($root) {
    my @limits;
    for my $line (split /\n/, _read_file("$root/proc/self/cgroup") // '') {
        my ($controllers, $path) = $line =~ /\A\d+:([^:]*):(.*)\z/ or next;
        my @ancestors = _ancestors($path);
        if ($controllers eq '') {    # v2
            push @limits, map { _read_file("$root/sys/fs/cgroup$_/cpu.max") // '' } @ancestors;
        }
        elsif (grep { $_ eq 'cpu' } split /,/, $controllers) {    # v1, mounted by its name or as cpu
            for my $dir (map { ("$root/sys/fs/cgroup/$controllers$_", "$root/sys/fs/cgroup/cpu$_") } @ancestors) {
                my ($quota, $period) = map { _read_file("$dir/$_") // '' } qw(cpu.cfs_quota_us cpu.cfs_period_us);
                push @limits, "$quota $period";
            }
        }
    }
    my $min;
    for (@limits) {
        my ($quota, $period) = /\A\s*(\d+)\s+(\d+)\s*\z/ or next;    # "max ..." or -1: no limit
        next unless $period;
        my $cpus = int(($quota + $period - 1) / $period) || 1;
        $min = $cpus if !defined $min || $cpus < $min;
    }
    return $min;
}

# /a/b -> /a/b, /a, '' (the cgroup root)
sub _ancestors ($path) {
    $path =~ s{/+\z}{};
    my @paths = ($path);
    push @paths, $path while $path =~ s{/[^/]*\z}{} && length $path;
    push @paths, '' unless $paths[-1] eq '';
    return @paths;
}

sub cuda_source ($self) {
    return $self->{cuda_source} //=
        PerCUDA::CodeGen::CUDA->new($self->{analyzer}, mode => $self->{mode}, check => $self->{check})->generate;
}

sub perl_source ($self) {
    return $self->{perl_source} //=
        PerCUDA::CodeGen::Perl->new($self->{analyzer}, mode => $self->{mode}, check => $self->{check})->generate;
}

sub run ($self, @values) {
    _not_in_thread();
    my $want = @{ $self->{arguments} };

    # Named when the first value is a string that is not a number, or is the
    # name of an argument (such as inf) and the count does not fit positions.
    my $first = $values[0];
    @values = $self->_named_values(@values)
        if defined $first
        && !ref $first
        && (!looks_like_number($first) || (@values != $want && grep { $_->[0] eq $first } @{ $self->{arguments} }));
    Carp::croak("PerCUDA: run expects $want arguments but got " . scalar @values) unless @values == $want;
    my @results = $self->{engine}->run(@values);
    return wantarray ? @results : $results[0];
}

# run(name => value, ...): the values in declaration order. An array the
# kernel never reads may be omitted (it starts as zeros in the shape of the
# grid), and so may an unused argument.
sub _named_values ($self, @pairs) {
    Carp::croak('PerCUDA: run with named arguments expects name => value pairs') if @pairs % 2;
    my %value;
    while (my ($name, $value) = splice @pairs, 0, 2) {
        Carp::croak("PerCUDA: run got an unknown argument '$name'")
            unless grep { $_->[0] eq $name } @{ $self->{arguments} };
        Carp::croak("PerCUDA: run got argument '$name' twice") if exists $value{$name};
        $value{$name} = $value;
    }

    # an explicit size must be given; an inferred one comes from any array
    my %needed =
          $self->{candidates} ? ()
        : ref $self->{size}   ? map { $_ => 1 } @{ $self->{size} }
        :                       ($self->{size} => 1);
    my @values;
    for my $arg (@{ $self->{analyzer}->args }) {
        my $name = $arg->{name};
        if (exists $value{$name}) {
            push @values, $value{$name};
        }
        elsif ($arg->{kind} eq 'unused' && !$needed{$name}) {
            push @values, undef;
        }
        elsif ($arg->{kind} eq 'array' && !$arg->{read} && !$needed{$name}) {
            push @values, [];
        }
        else {
            Carp::croak("PerCUDA: run is missing argument '$name'");
        }
    }
    return @values;
}

1;
__END__

=encoding utf-8

=for stopwords NVRTC PerCUDA cubin Fukumoto Ishiura IEICE inf nan ms ndarray ndarrays ulp runner

=head1 NAME

PerCUDA - Write GPU kernels in Perl and run them with CUDA or in pure Perl

=head1 SYNOPSIS

    use PerCUDA qw(configure array);

    # A kernel is a sub: its body runs once per element of the grid, on the GPU.
    sub matmul :GPU ($a, $b, $c, $n) {
        my ($i, $j) = thread_index();    # this thread's element
        my $sum = 0.0;
        for (my $k = 0; $k < $n; $k++) {
            $sum += $a->[$i][$k] * $b->[$k][$j];
        }
        $c->[$i][$j] = $sum;
    }

    my $m = [ [ 1 .. 3 ], [ 4 .. 6 ], [ 7 .. 9 ] ];
    my $product = matmul($m, $m, [], 3);                # [ [ 30, 36, 42 ], ... ]
    my $same    = matmul(a => $m, b => $m, n => 3);     # named; outputs may be omitted

Nothing else needs saying: the types (float arrays, C<$n> an int as a loop
bound), the grid (2-dimensional because C<thread_index()> gives two values, the shape of
C<$a>), the result (the written C<$c>) and the engine (the GPU when there is
one, otherwise perl, with the same results) all have defaults. Options go in
a hash after the types, if any:

    sub blur :GPU(float, float, { check => 1 }) ($in, $out) { ... }

Options known only at run time apply to all the C<:GPU> subs of a package,
and device arrays keep data on the GPU between calls:

    configure(engine => $ARGV[0], precision => 'double');

    sub decay :GPU ($u, $rate) { my ($i, $j) = thread_index(); $u->[$i][$j] *= 1.0 - $rate }

    my $u = array([ map { [ (1) x 512 ] } 1 .. 512 ]);    # double, on the device
    decay($u, 0.01) for 1 .. 100;
    my $total = $u->sum;

=head1 DESCRIPTION

PerCUDA lets you write GPU kernels in Perl. The kernel source is translated
into CUDA C++, compiled with NVRTC for the device's own architecture, and
launched through L<CUDA::DriverAPI>. Compiled code is cached on disk. The
same kernel can also run in the perl interpreter, with the same results, so
scripts can be developed and tested on machines without a GPU.

    kernel (Perl) -> AST -> CUDA C++ -> NVRTC -> cubin (cached) -> CUDA::DriverAPI -> GPU
                         -> Perl (thread loops, GPU semantics) -> perl interpreter

The kernel body runs once per thread, like the body of nested loops over
the grid that runs in parallel. Each thread reads its index with
C<my ($i, $j) = thread_index();> and may read the grid size with
C<my ($ni, $nj) = grid_size();> (see L</Thread index>). The grid has as many
dimensions (1 to 3) as C<thread_index()> gives values, and its size is
given by the C<size> option (by default the shape of an array argument).

This is a rebuild of the framework described in "PerCUDA: CUDA Binding
Framework for Perl" (Fukumoto and Ishiura, IEICE Technical Report, 2014) and
"Perl meets GPU" (Perl Advent Calendar 2013).

=head1 METHODS

=over 4

=item C<< PerCUDA->new(%args) >>

Every option is checked when it is given (here, in C<configure> and in a
C<:GPU> attribute, not at the first call), and a wrong value or an unknown
option name dies with a C<PerCUDA:> message (listing the valid options). An
undefined value counts as not given. Removed options are reported by name.

=over 4

=item C<source> (required): the kernel, a sub (C<\&name> or
C<sub (...) { ... }>; see L</KERNEL SUBS>). A string also works (see
L</STRING KERNELS>).

=item C<argument>: C<< [ name => type, ... ] >>, the types of some
parameters (any order); the others get defaults (see L</Types>). Types are
C<int>, C<float> and C<double> (or C<i>, C<f> and C<d> for short). A
parameter used with subscripts in the kernel is an array (up to 3
dimensions); otherwise it is a scalar.

=item C<size>: the grid size. Either the name of the array argument whose
shape it is, the name of an C<int> scalar argument (a 1-dimensional grid of
that size), or a list of sizes, each an integer or the name of an C<int>
scalar argument, e.g. C<< size => [ 'n', 3 ] >>. The scalar and list forms
let every array start empty, e.g. a kernel that only generates data. A
list must have as many sizes as C<thread_index()> gives values (a kernel
without C<thread_index()> or C<grid_size()> takes its dimensions from the
list, otherwise it is 1-dimensional).

By default, each C<run> takes the shape of the first array passed non-empty
among: the arrays the kernel reads that have at least as many dimensions as
the grid, the other arrays with that many (in declaration order within
each group; arrays with fewer dimensions only when no array has enough).
When all of them are empty, C<run> dies instead of running no thread.
So the output can come first and be passed empty, as in C<< run([], $in) >>.
Give C<size> when the grid is not the shape of the first input, e.g. a
kernel whose first input is a lookup table.

=item C<returns>: array arguments returned by C<run> (default: every array
the kernel writes, in declaration order; C<< returns => [] >> returns
nothing). On the GPU, each nested array or ndarray in C<returns> is copied
back after the run. When every array in C<returns> is a device array, C<run> returns
without waiting for the kernel, and a kernel error surfaces at the next
C<get> or reduction instead (with C<< returns => [] >>, C<run> waits).

=item C<constant>: C<< { NAME => number, ... } >>, constants of the kernel
in addition to those of the sub's package (C<use constant NAME => ...>),
which a kernel sub sees as barewords; C<constant> takes precedence. Each
C<NAME> (or C<$NAME>) in the kernel is replaced by the number: an integer in
32-bit range becomes an int literal, anything else a float literal (of the
C<precision>): a constant keeps the number it is in Perl, so 3000000000 is
not wrapped as the same literal in the kernel would be. Give a 32-bit pattern
such as a hash constant as the negative int it stands for (C<0x9e3779b9 -
2**32>). A different value compiles a different kernel.

=item C<engine>: C<gpu> or C<perl>. When omitted, C<$ENV{PERCUDA_ENGINE}>
if set and not empty (as Taichi's C<TI_ARCH>; a value other than C<gpu> or
C<perl> dies, naming the variable), otherwise the GPU if L<CUDA::DriverAPI>
and a CUDA device are available, else perl. C<gpu> dies without a usable GPU.

=item C<precision>: C<single> (default) or C<double>, on both engines. The
type of float literals and of locals inferred as floating point (C<float> and
C<double> data keep their declared type). C<single> is faster on the GPU.

=item C<mode>: how closely the two engines agree (see
L</DIFFERENCES BETWEEN ENGINES>):

=over 4

=item C<fast>: each engine as fast as it can be. The perl engine skips single
precision rounding and 32-bit integer wrapping, so results differ slightly.
Device arrays still hold the values given to C<array>, C<set> and C<fill> as
the GPU stores them (kernels of every mode share them), but what a C<fast>
kernel stores into one is not rounded.

=item C<compat> (default): the GPU stays as fast as C<fast>; the perl engine
follows the GPU semantics, which makes it several times slower. Results are
identical unless the kernel calls C<exp>, C<log>, C<sin>, C<cos>, C<atan2> or
C<**> with a non-integer exponent: the GPU uses CUDA's functions and perl its
own, which can differ by about 1 ulp per call.

=item C<exact>: identical results, including those functions: both engines
compute them with PerCUDA's own implementation (L<PerCUDA::Math>), accurate to
about 1 to 3 ulp (more for C<**> with large results; see L<PerCUDA::Math>).
Kernels using them run slower on the GPU (about 1.4 times in single
and 2.7 times in double precision for a kernel made of little else).

=back

=item C<perl_processes>: number of processes for the perl engine, or C<max> for
one per CPU the process may use (default 1); on Linux, C<max> follows the
CPUs the process may run on (as set by C<taskset>) and a container's CPU
limit. The rows of the grid (the first value of
C<thread_index()>) are dealt out to forked processes, which send back their
rows of the arrays in C<returns>; results are the same as with one process. Only
kernels whose stores all use that value, unchanged, as the first index, and
that read the arrays they write only at that index, are split; others run in
one process, as does every kernel on a system without a real C<fork>
(Windows). Forking and sending the rows back take
time, so quick kernels, and kernels that do little per element of large
arrays, run slower than in one process.

=item C<check>: true to check every array index (default off). An index out
of range on either engine makes C<run> die with the array, the dimension, the
index, the valid range, the kernel line and the thread (by the names
C<thread_index()> gives it, or C<(thread index 0, 1)> for a kernel
without C<thread_index()>), e.g.

    PerCUDA: index out of range at kernel line 3: $in, dimension 1, index 3 is not in 0 .. 2 (thread $i=0, $j=1)

Indices are truncated toward zero first, as in C. When several accesses are
out of range, the GPU reports one of them (threads run in parallel) and perl
the first in its order; the contents of the arrays in C<returns> are then
unspecified. Checking slows kernels down (about 3 times for a stencil on the
GPU, 4 times on the perl engine) and costs nothing when off.

=item C<cache_dir>: directory of compiled kernels. When omitted (or empty),
C<$ENV{PERCUDA_CACHE_DIR}> if set, otherwise C<$ENV{XDG_CACHE_HOME}/percuda>
if set, otherwise C<~/.cache/percuda> (the home directory is C<$ENV{HOME}>,
else the one in the password database); an empty variable counts as unset.
Without any of these there is no disk cache: kernels are compiled every time
rather than kept in a directory shared with other users, who could plant
kernels there. A broken entry is compiled again on the first run.

=item C<device>: CUDA device ordinal, a non-negative integer (default 0).
Runners on the same device share one CUDA context. With the engine left to
automatic selection, a C<device> that is given but does not exist dies when
CUDA is usable (a typo is not a reason to run on the CPU). Only when there is
no usable CUDA at all (no L<CUDA::DriverAPI>, no driver, no device) does the
perl engine run whatever the C<device>, so that the same script works on a
machine without a GPU. C<< engine => 'perl' >> ignores the device.

=back

=item C<< $runner->run(@values) >>

=item C<< $runner->run(name => $value, ...) >>

Runs the kernel with one value per declared argument, in order, or with
named values in any order. With names, an array the kernel never reads (and
that is not the C<size>) may be left out: it starts empty. Array
arguments are array references; an empty array reference takes the shape of
the grid and is filled with zeros. Returns the arrays in C<returns>
(the first one in scalar context). The caller's arrays in C<returns> are also updated
in place.

An array the kernel stores to at the thread index, unconditionally (as in
C<< $o->[$i][$j] = ... >> at the top level of the kernel), must have at least
as many elements as the grid along the dimensions indexed by thread index,
or C<run> dies, naming the array (a smaller one would be written out of
bounds). Larger arrays are fine, and so are empty ones, which take the shape
of the grid. Arrays indexed in any other way (lookup tables, stores under a
condition) are not checked: with C<check> they are reported when accessed.

When calling C<run> repeatedly, passing the same output array every time is
faster than a new C<[]>: the GPU engine fills it in place, reusing its rows
and scalars.

Any array argument can also be a L<PDL> ndarray, mixed freely with nested
arrays. Dimensions are listed outermost first in PerCUDA, which is the
reverse of C<< $ndarray->dims >>: C<< $a->[$i][$j] >> in a kernel is
C<< $ndarray->at($j, $i) >>. The GPU engine copies ndarrays without any
per-element conversion, which makes it many times faster than nested arrays
(see L</PERFORMANCE>); an input ndarray of another type is converted as a
nested array would be, except that PDL itself converts it (a C<float> or
C<double> ndarray for an C<int> argument is cut toward zero by PDL's C<convert>,
and PerCUDA does not look at the values; keep them within the int range). A
returned ndarray is filled in place, fastest when it has the
type of its argument (C<long>, C<float> or C<double> for C<int>, C<float> or
C<double>); one of another type receives the values converted to its own
type, and a view (a C<slice> or C<xchg>) writes through to its parent. An
empty one takes the shape of the grid. Bad values are not supported: an
ndarray holding one makes C<run> croak. The perl engine
accepts ndarrays too, but unpacks them into nested arrays. PDL is never
loaded by PerCUDA itself.

Nested arrays must be rectangular: rows of different lengths, or a different
number of dimensions than the kernel uses, make C<run> croak on both engines.
An array without elements (C<[]>, C<[[], []]>) counts as empty.

=item C<< $runner->array($nested_or_ndarray, type => $type) >>

=item C<< $runner->array(type => $type, dims => \@dims) >>

Returns a L<PerCUDA::Array> that stays with the runner's engine between runs:
in device memory on the GPU, as a nested array already converted to C<$type>
on the perl engine. It is made from a nested array or ndarray (copied), or
filled with zeros in the shape C<@dims> (outermost first). Any runner on the
same engine accepts it in place of an array argument of the same type and
number of dimensions. C<type> is optional: an ndarray of an integer type
(C<byte>, C<long>, C<indx>, ...) makes an C<int> array, one of C<float> or
C<double> keeps its type, and anything else is a C<float> (a C<double> with
C<< precision => 'double' >>), like the default type of a kernel sub's arrays.
Only C<type> and C<dims> are accepted. With data, C<dims> is optional and must
equal the shape of the data (outermost first), or the call dies; it never
reshapes.

Runs use it in place: nothing is copied, a kernel that writes it changes it
(whether or not it is in C<returns>), and C<run> returns it when it is in C<returns>
without copying the result back. On the GPU, C<run> then returns before the
kernel finishes, and errors surface at the next C<< $array->get >> or
C<synchronize>. Copy the contents back with C<< $array->get >>. This removes
the transfers from repeated runs on the same data:

    my $cur  = $life->array($board, type => 'int');
    my $next = $life->array(type => 'int', dims => [ 1024, 1024 ]);
    for (1 .. 1000) {
        $life->run($cur, $next);
        ($cur, $next) = ($next, $cur);
    }
    my $final = $cur->get;

The same array cannot be passed for two arguments when the kernel writes
either of them. C<< $array->set($data) >> replaces its contents,
C<< $array->fill($value) >> sets every element, C<< $array->copy_from($other) >>
copies another array (on the GPU, without leaving the device) and
C<< $array->clone >> makes a copy; see L<PerCUDA::Array>.

Device arrays also reduce all their elements, on the engine that holds
them: C<< $array->sum >>, C<< $array->min >>, C<< $array->max >>,
C<< $array->argmin >> and C<< $array->argmax >> (the index of the first
minimum or maximum, outermost first, e.g. C<[ $i, $j ]>). The order of the
operations is fixed, so even floating point sums are identical on both
engines (except with C<< mode => 'fast' >>, where perl sums in its own
order). Integer sums are exact up to 64 bits; C<min> and C<max> ignore nan
unless every element is nan; reductions of an empty array give 0 (C<sum>)
or undef.

    my $hit = $runner->array(type => 'int', dims => [$samples]);
    $runner->run($hit, $seed);              # $hit->[$i] = random(...) < ... ? 1 : 0
    my $pi = 4 * $hit->sum / $samples;

=item C<< PerCUDA->context(%args) >>

Returns a L<PerCUDA::Context>: C<< $context->kernel(%more) >> is
C<< PerCUDA->new(%args, %more) >>, and C<< $context->array(...) >> makes device
arrays without a kernel. The engine is chosen once, so every kernel and
array of a context is on the same engine.

=item C<< $runner->arguments >>

The arguments in the order of C<run>, with their types:
C<< (name => type, ...) >>, e.g. to check the default types of a kernel sub.

=item C<< $runner->engine >>, C<< $runner->cuda_source >>, C<< $runner->perl_source >>

The engine in use, and the generated CUDA C++ and Perl code.

=item C<< $runner->device >>

The GPU the runner uses, or undef on the perl engine:
C<< { ordinal => 0, name => 'NVIDIA GeForce RTX 4070 SUPER', compute_capability => '8.9', total_memory => $bytes, free_memory => $bytes } >>.

=item C<< PerCUDA->devices >>

Every usable CUDA device, described as by C<device>, e.g. to choose the
C<device> option; empty without CUDA::DriverAPI or a GPU. Listing opens the
CUDA context of every device (kept for later runners).

=item C<< $runner->synchronize >>

Waits until the GPU has finished all the work queued so far (runs on device
arrays, C<fill>, C<copy_from>), and reports a kernel error. Use it before
reading a clock. On the perl engine it does nothing, since runs finish before
they return. All runners on a device share it, so any of them waits for all.

=back

=head1 FUNCTIONS

For C<:GPU> subs, called as C<PerCUDA::name(...)> or imported, like
L<Getopt::Long>'s C<Configure> (C<use PerCUDA qw(configure array runner synchronize)>):

=over 4

=item C<configure(%args)>

=item C<< use PerCUDA { %args } >>

Options of C<new> (but the per-kernel C<source>, C<argument>,
C<size> and C<returns>) for every C<:GPU> sub of the calling package, decided
at run time, e.g. C<< configure(engine => $engine, precision => 'double') >>
(the global settings of Taichi's C<ti.init>, per package). The options are
checked, and the engine is chosen, once, here. The options in a sub's attribute take precedence (except
C<engine> and C<device>). A C<:GPU> sub builds its runner at its first call,
and again after the next C<configure>. The import form configures when the
module is compiled, as C<use Getopt::Long qw(:config ...)> does. Returns the
L<PerCUDA::Context> it makes (or takes, as C<configure($context)>).

=item C<array(...)>

A device array (as C<< $runner->array >>) on the engine and with the
precision of the calling package's configuration, so that its C<:GPU> subs
accept it.

=item C<runner(\&name)>

The runner of a C<:GPU> sub, e.g. for C<< ->arguments >>, C<< ->engine >> or
C<< ->cuda_source >>.

=item C<synchronize()>

C<< $runner->synchronize >> on the engine of the calling package's
configuration.

=back

=head1 KERNEL SUBS

A kernel can be written as a Perl sub with a signature of plain scalars,
whose body is in the kernel language. The signature gives the arguments and
the order of C<run>. Pass the sub to C<new> as C<< source => \&name >> or
C<< source => sub (...) { ... } >>:

    use PerCUDA;

    sub saxpy ($a, $xs, $ys, $out) {
        my $i = thread_index();
        $out->[$i] = $a * $xs->[$i] + $ys->[$i];
    }
    my $runner = PerCUDA->new(source => \&saxpy);
    my $result = $runner->run(2, [ 1, 2 ], [ 10, 20 ], []);    # [ 12, 24 ]

or give it the C<:GPU> attribute, and calling it runs the kernel (calling it
is C<< $runner->run(@_) >>):

    sub saxpy :GPU ($a, $xs, $ys, $out) {
        my $i = thread_index();
        $out->[$i] = $a * $xs->[$i] + $ys->[$i];
    }
    my $result = saxpy(2, [ 1, 2 ], [ 10, 20 ], []);

=head2 Types

A kernel sub needs no types: each parameter without one gets a default.
Arrays are C<float> (C<double> with C<< precision => 'double' >>), and so are
scalars, except those used where CUDA needs an integer, which are C<int>: in
an array index, as an operand of C<%> or a bit operation, as an argument of
C<random()>, as the bound of a loop over an int, or as a C<size>. A scalar
only compared with the thread index (C<return if $i E<gt>= $n>) stays a
float, which is exact up to 2**24 in single precision: declare it C<int> for
larger sizes. Parameters are
told apart from variables of the kernel by scope, not by name: a C<my $s>
that has the name of a parameter does not change the parameter's type. Single
precision is the default because consumer GPUs run C<double> many times
slower. C<< $runner->arguments >> lists the types in use. Give the others in
C<< argument => [ name => type, ... ] >> (any order, any subset), or all of
them, in order, in the C<:GPU> attribute:

    my $assign = PerCUDA->new(source => \&assign, argument => [ label => 'int', changed => 'int' ]);

    sub add :GPU(float, float, float) ($a, $b, $out) { ... }

=head2 Options

The C<:GPU> attribute takes the types, if any, then a hash of the options of
C<new>, written as for C<new> (C<argument>, C<size>, C<returns>,
C<constant>, C<precision>, C<mode>, C<engine>, C<check>, C<perl_processes>,
C<cache_dir> and C<device>), like a function signature followed by keyword
arguments in Numba's C<@cuda.jit>:

    use constant SCALE => 0.5;

    sub scale :GPU({ precision => 'double' }) ($in, $out) {
        my $i = thread_index();
        $out->[$i] = $in->[$i] * SCALE;
    }
    sub table :GPU(int, int, { size => [ 'n', 3 ] }) ($out, $n) {
        my ($i, $j) = thread_index();
        $out->[$i][$j] = $i * 10 + $j;
    }

    my $scaled = scale([ 1, 2, 3 ], []);    # [ 0.5, 1, 1.5 ]
    my $t      = table([], 2);              # [ [ 0, 1, 2 ], [ 10, 11, 12 ] ]

The hash is evaluated when the sub is compiled, so its values are literals
(barewords are strings, including the type names C<int>, C<float> and C<double>, as in
C<< :GPU({ argument => [ n => int ] }) >>), not variables. Options known only at run time (an
engine from C<@ARGV>, say) go to C<configure>, which sets them
for all the C<:GPU> subs of the package; C<array> makes device
arrays to match:

    my ($engine, $n) = @ARGV;
    configure(engine => $engine, precision => 'double');

    sub step :GPU ($u, $v, $r) { ... }

    my ($u, $v) = map { array(dims => [ $n, $n ]) } 1 .. 2;
    for (1 .. 100) { step($u, $v, 0.24); ($u, $v) = ($v, $u) }

Anything not given (C<size>, C<returns>) is inferred as for C<new>.
Constants are best written with C<use constant>, as barewords: C<$NAME>
from C<< constant => { ... } >> would need C<our $NAME> to compile under
C<strict>.

=head2 Notes

In both forms, the sub is not sent to the GPU as a whole: its body is a
kernel, run once per element of the grid, in the kernel language (see
L</KERNEL LANGUAGE>). It is read from the source file (when it is passed to
C<new> or a C<:GPU> sub is compiled), so it must be in a real file: a sub
declared in C<perl -e> or a string C<eval> cannot be a kernel (see
L</STRING KERNELS>). It never runs as
Perl, so it cannot see variables outside the sub (pass them as arguments, or
use constants). C<use PerCUDA> enables the C<:GPU> attribute in the calling
package and imports C<thread_index> and C<grid_size> into it, so that the
body compiles under C<strict> (called outside a kernel, they die). A sub
the package defines by either name before C<use PerCUDA> is kept; one
defined after it replaces the import, with Perl's usual "Subroutine
redefined" warning. C<use PerCUDA ()> does neither. The runner of a C<:GPU> sub is built on the first
call; kernel line numbers in errors are lines of the file.
C<< runner(\&scale) >> returns it, e.g. for C<< ->array >>,
C<< ->arguments >> or C<< ->cuda_source >>, and
C<< PerCUDA->new(source => \&scale, ...) >> makes another one from the
attribute and the options given (which take precedence).

The declaration may be written as Perl allows: comments and line breaks
between the name, the attributes, the signature and the block (and inside the
parentheses of C<:GPU(...)>), more attributes with or without a colon
(C<sub f :GPU lvalue (...)>), and a package-qualified name (C<sub Other::f
:GPU (...)> installs the sub in C<Other>, which must C<use PerCUDA> too). A
prototype given with C<:prototype(...)> stays on the sub.

=head1 THREADS, FORKS AND KERNEL FAULTS

=over 4

=item ithreads

ithreads are not supported. A runner, a C<:GPU> sub or a context used inside
a thread (the interpreter clones them there) dies with
C<PerCUDA: ithreads are not supported: use PerCUDA in the main thread ...>;
the main thread is not affected. Run kernels in the main thread, or use
C<perl_processes> (processes, not threads) for parallel work on the perl
engine.

=item fork

A forked child cannot use the GPU once the parent has used it (a CUDA
limitation): it dies with C<CUDA objects cannot be used in a forked child
process; call CUDA::DriverAPI->device there>. Fork before the first use of the
GPU, and let each child make its own runners, or use the perl engine in the
children. The perl engine can be used after a fork. C<perl_processes> manages
its own workers and is not affected.

=item kernel faults

A GPU kernel that faults (an illegal memory access, say, which C<check =E<gt> 1>
turns into an ordinary error) leaves CUDA in a sticky error state: C<run>
dies, and so does every later call on the GPU in that process, in every runner
and device array of the device, because all runners for a device share one
CUDA context. Only a new process recovers; the perl engine is not affected.

=back

=head1 STRING KERNELS

Where a kernel sub cannot be read from a file (C<perl -e>, a string
C<eval>, a REPL) or the kernel is generated by a program, C<source> can be
the body as a string. C<argument> is then required and gives every
parameter with its type, in the order of C<run>, since nothing else names
them:

    my $runner = PerCUDA->new(
        argument => [ in => 'float', out => 'float', s => 'float' ],
        source   => 'my $i = thread_index(); $out->[$i] = $in->[$i] * $s;',
    );

Everything else works as for a kernel sub; constants are only those of
C<constant>.

=head1 KERNEL LANGUAGE

=head2 Thread index

    my ($i, $j) = thread_index();    # this thread's index, one value per axis
    my ($ni, $nj) = grid_size();     # the grid size
    my $i = thread_index();          # 1-dimensional

No variable is declared for the kernel: it reads its index with C<thread_index()> and
the grid size with C<grid_size()>, as Numba's C<cuda.grid(2)> and
C<cuda.gridsize(2)> or Warp's C<wp.tid()> do. The number of variables
(1 to 3) is the number of dimensions of the grid; when both appear, they
must give the same number. Each may appear once, as a statement of its own
at the top level of the kernel (not inside a block or the first part of a C-style C<for>),
and the variables exist from there on. Any names will do, but not those of
arguments, and each name is declared once (a later C<my> of the same name,
or the same name in both declarations, is an error); the last one runs along CUDA's x axis
(consecutive threads, coalesced access).

=head2 Statements and expressions

=over 4

=item * Scalars declared with C<my>, scalar and array arguments
(C<< $a->[$i]->[$j] >> or C<< $a->[$i][$j] >>, up to 3 dimensions). Kernels
cannot declare arrays, hashes or strings. A scalar argument is a copy for each
thread, as on the GPU: assigning to it changes neither the caller's value nor
what other threads see.

=item * Operators: C<+ - * / % **>, C<++ -->,
C<& | ^ ~ << E<gt>E<gt>>, C<&& || ! and or not>, C<< == != < > <= >= >>,
C<?:> and assignment operators. As in Perl, C<&&> and C<||> (also C<and> and
C<or>) give the deciding operand, not 0 or 1, whatever the operands change
(C<7 || $k++> is 7); the left operand is evaluated once. The regex operators
C<=~> and C<!~> are rejected, and so is C<my> with a statement modifier
(C<my $x = 5 if $i E<gt> 2>, undefined in Perl). An expression may not change a variable or
an array in one operand and use it in another (C<$x + $x++>, C<atan2($y++, $y)>),
since the GPU evaluates operands in no defined order; C<&& || and or> and the
condition of C<?:> come first, and an assignment may use its own target on
its right side (C<$x = $x + 1>). C<?:> cannot be assigned to.

=item * Control: C<if>/C<elsif>/C<else>, C<unless>, C<for (;;)>,
C<for my $i (A .. B)>, C<while>, C<until>, C<last>, C<next>, C<return>
(ends the thread), and statement modifiers C<if>/C<unless>.

=item * Constants: a bareword such as C<PI> (or C<$PI>) is a constant from
C<constant>, or from C<use constant> in the package of a kernel sub.

=item * Functions: C<sqrt>, C<abs>, C<int>, C<exp>, C<log>, C<sin>, C<cos>,
C<atan2($y, $x)>, and POSIX's C<floor> and C<ceil>. As on the GPU, C<sqrt>
of a negative number is nan and C<log> of 0 is -inf instead of an error.
C<**> with an integer exponent is repeated multiplication (identical on both
engines in every mode); with another exponent it is C<pow>. A power of two
integer literals is evaluated by the compiler and read as the literal of its
value: C<2 ** 31> is the int that the literal 2147483648 gives (a bit mask),
and a value beyond 32 bits (C<2 ** 32>, C<10 ** 10>) is a float literal
instead of an error. A power with a variable base wraps at 32 bits like any
int arithmetic.

=item * C<random($seed, $k1, $k2, $k3)> (1 to 4 integer arguments): a uniform
random number in [0, 1), with 24 random bits in single and 53 in double
precision. It is a counter-based generator: the same arguments always give
the same number, so pass what makes each draw distinct, e.g.
C<random($seed, $i, $j, $step)>. It uses 32-bit integer arithmetic only (a
chain of Chris Wellons' triple32 hash), so both engines give the same numbers
for the same int arguments in every mode. A float argument is converted to an
int as on the GPU (truncated, saturated at the int range, nan as 0) on both
engines; with C<< mode => 'fast' >>, a float argument computed by the kernel
(C<random($x * 1.5)>) skips single precision rounding on perl, so it may
become another int and give another number. It is meant for simulations, not
for cryptography.

=back

Local variables are typed by inference: a variable is an int unless a float
value is ever assigned to it. C</> always divides as floating point, as in
Perl.

Integer literals are 32-bit integers: from 2**31 to 2**32 - 1 (e.g. C<0xFFFFFFFF>
for a hash constant) they wrap around to negative values, and larger ones are
an error. This holds even where the literal is used as a float: C<$x / 2147483648>
divides by -2147483648, flipping the sign. Write C<2147483648.0> (a decimal
point or an exponent makes a float literal) to get the number itself.
A leading zero means octal, as in Perl. Chained comparisons
(C<< $a < $b < $c >>, which Perl evaluates as C<< $a < $b && $b < $c >>) are
rejected; join them with C<&&>.

=head1 DIFFERENCES BETWEEN ENGINES

The perl engine runs Perl code generated from the same kernel and follows the
GPU semantics where Perl would differ:

=over 4

=item * Single precision values (C<float> data and, by default, float locals) are
rounded to single precision after every operation. The GPU code is compiled
without fused multiply-add, so floating point results match exactly in both
precisions.

=item * Integers wrap around at 32 bits, on the GPU too: the CUDA code avoids
C++'s undefined signed overflow, which the compiler could otherwise exploit.

=item * Division by zero gives inf, -inf or nan, and modulus by zero gives 0.

=item * Comparisons and C<!> yield 0 or 1.

=item * Bit operations work on 32-bit signed integers. Shift amounts outside 0
to 31 shift every bit out: C<<< << >>> gives 0, and C<<< >> >>> gives 0, or -1
for a negative value.

=item * Values are converted like C casts as the GPU performs them: in a
kernel, a float converted to int is truncated and saturated at the int range,
nan giving 0; an int compared with a float is converted to float first.

=item * The arrays and scalars passed to C<run> (and to C<array>, C<set> and
C<fill>) are converted as the GPU stores them, and a value that cannot be
stored is an error on both engines, reported at the caller. C<int> values
are cut toward zero (3.7 gives 3, -0.5 gives 0) and must then fit in 32
bits: nan, inf, and numbers beyond -2147483648 .. 2147483647 croak, with the
message of L<CUDA::DriverAPI> (for example C<Invalid i32 element [1]: 3000000000
(outside -2147483648..2147483647)>; a scalar says C<value>, and an argument is
named). C<float> and C<double> values must be numbers: text that is not one
(C<abc>, C<12x>, an empty string) croaks too, and C<float> values are rounded
to single precision. Only undef still counts as 0, in arrays and scalars. An
integer beyond 2**53 (or a string of digits) is rounded to the nearest float
in one step, as the GPU engine does, not through a double first.

=item * The GPU engine indexes arrays with 32-bit integers, so an array (or device
array) with more than 2147483647 elements is refused with an error; the perl
engine has no such limit.

=item * Empty arrays are filled with zeros, and only the arrays in C<returns> (by
default, every array the kernel writes) are changed for the caller (other
arrays are copied first when needed).

=item * C<exp>, C<log>, C<sin>, C<cos>, C<atan2> and C<**> with a non-integer
exponent: with
C<< mode => 'exact' >>, both engines use L<PerCUDA::Math>, which is built from
the operations above only, so results are bit for bit identical. Otherwise the
GPU uses CUDA's functions (C<expf> relies on a hardware approximation that
cannot be reproduced elsewhere), and perl its own, about 1 ulp apart.

=back

With C<< mode => 'fast' >>, the perl engine skips the single precision
rounding, the 32-bit wrap and the saturating float to int conversions (the
GPU always saturates), so nan, inf and out of range values convert differently
there; loop bounds of C<foreach> and C<check> indices are still saturated.

Remaining differences:

=over 4

=item * Without C<< check => 1 >>, out of range or negative array indices are
not checked: the GPU reads garbage and may overwrite other data, while perl
reads 0 (or counts negative indices from the end) and grows the array on
writes. Use C<check> while developing a kernel.

=item * Perl keeps integral values as integers, so it loses the sign of a
negative zero. In C<compat> and C<exact> mode the perl engine gives the sign
of a zero result as the GPU does (C<-0.0 * 1.0>, C<-0.0 + -0.0>, C<-$x>,
C<0.0 / -2.0>, C<**>, the sum of a reduction), at the cost of one test per
float operation; with C<< mode => 'fast' >> it does not, and dividing by such
a zero gives inf instead of -inf.

=back

=head1 PERFORMANCE

On a GeForce RTX 4070 SUPER with a Core i7-14700F, a 1024 x 1024 single
precision matrix multiplication (C<eg/benchmark.pl>) takes per C<run> on the
GPU about 20 ms with nested arrays (13 ms when the output array is reused),
most of it converting the Perl arrays, and 2.2 ms with ndarrays, close to
hand-written CUDA. The perl engine takes 17 s with C<< perl_processes => 'max' >>
(11 s with C<< mode => 'fast' >>).

Repeated runs on the same data gain the most from device arrays. For
Conway's Game of Life on a 1024 x 1024 board (C<author/bench-life.pl>), a
step takes 7.5 ms with nested arrays, 0.95 ms with ndarrays and 0.08 ms with
device arrays (C<< $runner->array >>); the perl engine takes 250 ms with
C<< perl_processes => 'max' >>.

The GPU engine skips work it can prove unnecessary: an output that every
thread overwrites (C<< $out->[$i][$j] = ... >> with C<thread_index()>'s
variables, at the top level of the kernel, before any C<return>) is neither uploaded nor zero filled, and the
same array passed for two read-only arguments is uploaded once. Compiled
kernels and the CUDA context are reused, so only the first C<new> and C<run>
of a process pay for the CUDA initialization (about 0.15 s).

=head1 EXAMPLES

C<eg/> has samples of computations common in research, each checked against
a known answer (C<eg/README.md> lists their methods, parameters and
references):

    perl eg/heat.pl [gpu|perl] [n] [steps]              # heat equation, FTCS
    perl eg/poisson-cg.pl [gpu|perl] [n] [tolerance]    # Poisson, conjugate gradient
    perl eg/gray-scott.pl [gpu|perl] [n] [steps] [image.pgm] [F] [k]    # reaction-diffusion
    perl eg/nbody.pl [gpu|perl] [bodies] [steps] [dt]   # gravity, leapfrog
    perl eg/ising.pl [gpu|perl] [L] [sweeps] [T ...]    # Ising model, Metropolis
    perl eg/black-scholes.pl [gpu|perl] [options] [seed]    # option pricing, closed form
    perl eg/mc-option.pl [gpu|perl] [paths] [seed]      # option pricing, Monte Carlo
    perl eg/kmeans.pl [gpu|perl] [points] [K] [seed]    # k-means clustering

Others:

    perl eg/matmul.pl [gpu|perl]
    perl eg/mandelbrot.pl [gpu|perl] [width] [max_iterations] > mandelbrot.pgm
    perl eg/benchmark.pl [gpu|perl] [n]
    perl eg/pi.pl [gpu|perl] [samples] [seed]       # Monte Carlo: random() and sum
    perl author/bench-life.pl [--size N] [--steps N] [--perl-processes N|max] [nested|ndarray|device|perl ...]
    perl author/bench-math.pl [--size N] [--perl-size N] [--runs N]    # every mode

=head1 DEPENDENCIES

Perl 5.40 or later. The GPU engine needs L<CUDA::DriverAPI> with NVRTC (CUDA
12.0 or later) and an NVIDIA GPU; without them, kernels run on the perl
engine (C<< engine => 'gpu' >> croaks with the reason). CUDA::DriverAPI
v0.1.0 or later is required for the GPU engine (its object API,
C<< CUDA::DriverAPI->device >>, and the strict check of the values it is given);
older versions are reported as such. L<PDL> is optional.

The perl engine needs a perl with 64-bit integers (C<perl -V:ivsize> gives 8;
PerCUDA dies when loaded on any other perl). Its exact match with the GPU also
assumes that Perl numbers are doubles, as in a default build: on a perl built
with C<-Duselongdouble> or C<-Dusequadmath>, its results may differ from the
GPU in the last digits.

=head1 VERSIONING

Versions follow L<Semantic Versioning|https://semver.org/>, written as
dotted versions (C<v0.0.1>). Before C<v1.0.0> the interface may still
change: a release that breaks compatibility raises the minor version
(C<v0.1.0>), other releases the patch version. From C<v1.0.0> on, only the
major version marks incompatible changes. Changes in the results of the perl
engine that make it agree with the GPU, as the engines are meant to, are
fixes. F<Changes> marks every incompatible change with C<Incompatible:>.

=head1 SEE ALSO

L<CUDA::DriverAPI>, L<https://github.com/papix/CUDA-DriverAPI>,
L<https://qiita.com/papix/items/fee3e60e21f2ab1f1c76>,
L<https://ist.ksc.kwansei.ac.jp/~ishiura/publications/T2014-01b.pdf>

=head1 LICENSE

Copyright (C) papix.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

papix E<lt>mail@papix.netE<gt>

=cut
