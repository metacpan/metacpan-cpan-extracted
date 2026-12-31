package PDL::ML::Engine::ONNX;

use strict;
use warnings;
use Exporter     qw(import);
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use XSLoader;

use PDL::Core;
use PDL::Types;
use PDL::Slices;

our $VERSION = '0.019';

our @EXPORT_OK = qw(
    onnx_version
    available_providers
    load_session
);

BEGIN {
    if ($^O eq 'MSWin32') {
        # Windows 11 ships an older inbox C:\Windows\System32\onnxruntime.dll
        # (e.g. 1.17.1) which precedes PATH in the default DLL search order.
        # Preload the Alien::libonnxruntime DLL by full path before XSLoader
        # so ONNX.xs.dll binds to the matching runtime instead of System32.
        if (eval { require Alien::libonnxruntime; require DynaLoader; require File::Spec; 1 }) {
            my @candidates;
            my $libs = Alien::libonnxruntime->libs // '';
            for my $dir ($libs =~ /-L(\S+)/g) {
                $dir =~ s/\A"(.*)"\z/$1/;
                push @candidates,
                    File::Spec->catfile($dir, 'onnxruntime.dll'),
                    File::Spec->catfile($dir, File::Spec->updir, 'bin', 'onnxruntime.dll');
            }
            if (Alien::libonnxruntime->can('dist_dir')) {
                my $dd = eval { Alien::libonnxruntime->dist_dir };
                if (defined $dd && -d $dd) {
                    push @candidates,
                        File::Spec->catfile($dd, 'dynamic', 'onnxruntime.dll'),
                        File::Spec->catfile($dd, 'bin', 'onnxruntime.dll'),
                        File::Spec->catfile($dd, 'lib', 'onnxruntime.dll');
                }
            }
            for my $dll (@candidates) {
                next unless defined $dll && -f $dll;
                last if DynaLoader::dl_load_file($dll);
            }
        }
    }
}

XSLoader::load('PDL::ML::Engine::ONNX', $VERSION);

my %COREML_OPT_MAP = (
    model_format                         => 'ModelFormat',
    compute_units                        => 'MLComputeUnits',
    require_static_input_shapes          => 'RequireStaticInputShapes',
    enable_on_subgraphs                  => 'EnableOnSubgraphs',
    specialization_strategy              => 'SpecializationStrategy',
    model_cache_directory                => 'ModelCacheDirectory',
    allow_low_precision_accumulation_on_gpu => 'AllowLowPrecisionAccumulationOnGPU',
);

my %COREML_VALID_FORMAT = map { $_ => 1 } qw(MLProgram NeuralNetwork);
my %COREML_VALID_UNITS  = map { $_ => 1 } qw(ALL CPUAndGPU CPUAndNeuralEngine CPUOnly);
my %COREML_BOOL_OPTS    = map { $_ => 1 } qw(
    require_static_input_shapes
    enable_on_subgraphs
    allow_low_precision_accumulation_on_gpu
);

sub _normalize_coreml_opts {
    my ($raw) = @_;
    my %out = ( ModelFormat => 'MLProgram' );
    return \%out unless defined $raw;
    croak 'coreml option must be a hashref' unless ref($raw) eq 'HASH';
    for my $k (sort keys %{$raw}) {
        my $ort_key = $COREML_OPT_MAP{$k};
        croak "Unknown coreml option '$k'" unless defined $ort_key;
        my $v = $raw->{$k};
        croak "coreml option '$k' must be defined" unless defined $v;
        if ($k eq 'model_format') {
            croak "Invalid coreml model_format '$v' (expected MLProgram or NeuralNetwork)"
                unless $COREML_VALID_FORMAT{$v};
            $out{$ort_key} = $v;
        } elsif ($k eq 'compute_units') {
            croak "Invalid coreml compute_units '$v' (expected ALL, CPUAndGPU, CPUAndNeuralEngine, or CPUOnly)"
                unless $COREML_VALID_UNITS{$v};
            $out{$ort_key} = $v;
        } elsif ($COREML_BOOL_OPTS{$k}) {
            $out{$ort_key} = $v ? '1' : '0';
        } else {
            $out{$ort_key} = "$v";
        }
    }
    return \%out;
}

my %DEVICE_USED;

sub load_session {
    my ($path, $threads, $use_coreml, $coreml_opts) = @_;
    croak 'load_session requires a model path' unless defined $path && length $path;
    my $norm_coreml = $use_coreml ? _normalize_coreml_opts($coreml_opts) : undef;
    my $sess = PDL::ML::Engine::ONNX::Session::_xs_create(
        $path, $threads // 0, $use_coreml ? 1 : 0, $norm_coreml,
    );
    $DEVICE_USED{$$sess} = $use_coreml ? undef : 'cpu';
    return $sess;
}

my %ORT_TYPE_TO_PDL = (
    1  => sub { PDL::float() },
    2  => sub { PDL::byte() },
    3  => sub { PDL::sbyte() },
    4  => sub { PDL::ushort() },
    5  => sub { PDL::short() },
    6  => sub { PDL::long() },
    7  => sub { PDL::longlong() },
    9  => sub { PDL::byte() },
    11 => sub { PDL::double() },
);

sub _map_io_info {
    my ($raw) = @_;
    return [
        map {
            my $fn = $ORT_TYPE_TO_PDL{ $_->{ort_type} // 0 };
            {
                name => $_->{name},
                dims => $_->{dims},
                type => ($fn ? $fn->() : undef),
            }
        } @$raw
    ];
}

sub engine_name     { return 'onnx'; }
sub backend_version { return onnx_version(); }
sub integer_type    { return PDL::longlong(); }

sub available_devices {
    my %provs = map { $_ => 1 } available_providers();
    my @devs;
    push @devs, 'cuda'          if $provs{CUDAExecutionProvider};
    push @devs, 'coreml', 'ane' if $provs{CoreMLExecutionProvider};
    push @devs, 'cpu';
    return @devs;
}

sub load {
    my ($class, $path, %opts) = @_;
    croak 'Usage: PDL::ML::Engine::ONNX->load($path, %opts)'
        unless defined $path && length $path;

    my %avail  = map { $_ => 1 } $class->available_devices;
    my $req    = $opts{device} // 'auto';
    my ($device, $use_coreml, $ane_mode) = ('cpu', 0, 0);
    if ($req eq 'auto') {
        if ($avail{cuda}) {
            $device = 'cuda:0';
        } elsif ($avail{coreml}) {
            $device     = 'coreml:0';
            $use_coreml = 1;
        } else {
            $device = 'cpu';
        }
    } elsif ($req eq 'cpu') {
        $device = 'cpu';
    } elsif ($req =~ /\Acuda(?::([0-9]+))?\z/) {
        my $ord = $1 // 0;
        croak "Device '$req' is not available in this ONNX Runtime build"
            unless $avail{cuda} && $ord == 0;
        $device = "cuda:$ord";
    } elsif ($req =~ /\Aane(?::([0-9]+))?\z/) {
        my $ord = $1 // 0;
        croak "Device '$req' is not available in this ONNX Runtime build"
            unless $avail{coreml} && $ord == 0;
        $device     = "ane:$ord";
        $use_coreml = 1;
        $ane_mode   = 1;
    } elsif ($req =~ /\A(?:coreml|metal|mps)(?::([0-9]+))?\z/) {
        my $ord = $1 // 0;
        croak "Device '$req' is not available in this ONNX Runtime build"
            unless $avail{coreml} && $ord == 0;
        $device     = "coreml:$ord";
        $use_coreml = 1;
    } else {
        croak "Device '$req' is not supported by PDL::ML::Engine::ONNX";
    }

    my $raw_coreml = $opts{coreml};
    if ($ane_mode) {
        $raw_coreml = {
            compute_units => 'CPUAndNeuralEngine',
            (ref($raw_coreml) eq 'HASH' ? %{$raw_coreml} : ()),
        };
    }
    my $coreml_opts = defined $raw_coreml ? _normalize_coreml_opts($raw_coreml) : undef;
    my $threads     = exists $opts{threads} ? $opts{threads} : ($use_coreml ? 1 : 0);
    my $sess        = load_session($path, $threads, $use_coreml, $use_coreml ? $raw_coreml : undef);
    return bless {
        _session => $sess,
        path     => $path,
        device   => $device,
        threads  => $threads,
        ($use_coreml ? (coreml => $coreml_opts // _normalize_coreml_opts(undef)) : ()),
    }, $class;
}

sub device { return $_[0]->{device}; }

sub device_used {
    my ($self) = @_;
    return undef unless defined $self->{_session};
    return $self->{_session}->device_used;
}

sub run_dlpack {
    my ($self, $in_capsules, $out_specs) = @_;
    croak 'in_capsules hashref required' unless ref($in_capsules) eq 'HASH';
    require PDL::ML::NDArray;
    my %in_pdl;
    for my $name (sort keys %{$in_capsules}) {
        my $cap = $in_capsules->{$name};
        my $nd  = PDL::ML::NDArray->from_dlpack($cap, backend => 'cpu');
        $in_pdl{$name} = $nd->to_pdl;
    }
    my $raw_out = $self->run(\%in_pdl);
    my %out_caps;
    for my $name (sort keys %{$raw_out}) {
        my $nd = PDL::ML::NDArray->from_pdl($raw_out->{$name}, device => 'cpu');
        $out_caps{$name} = $nd->to_dlpack(copy_on_readonly => 1, allow_bad => 0);
    }
    return \%out_caps;
}

sub inputs {
    my ($self) = @_;
    return _map_io_info($self->{_session}->_xs_input_info());
}

sub outputs {
    my ($self) = @_;
    return _map_io_info($self->{_session}->_xs_output_info());
}

sub run {
    my ($self, $in) = @_;
    croak 'run() expects a hashref of input ndarrays' unless ref($in) eq 'HASH';
    my %expected = map { $_->{name} => 1 } @{ $self->inputs };
    for my $req (keys %expected) {
        croak "Missing required input '$req'" unless exists $in->{$req};
        croak "Input '$req' must be a PDL ndarray"
            unless blessed($in->{$req}) && $in->{$req}->isa('PDL');
    }
    for my $got (keys %$in) {
        croak "Unknown input '$got'" unless $expected{$got};
    }
    croak 'ONNX Runtime OrtRun XS bridge is not yet exposed on this session handle'
        unless $self->{_session}->can('_xs_run');
    return $self->{_session}->_xs_run($in);
}

sub predict {
    my ($self, $input, $out_buf) = @_;
    my $ins = $self->inputs;
    croak 'predict() requires a single-input model; use run(\%inputs)'
        if @$ins != 1;
    my $res  = $self->run({ $ins->[0]{name} => $input });
    my @outs = map { $res->{$_->{name}} } @{ $self->outputs };
    if (defined $out_buf) {
        $out_buf .= $outs[0];
        $outs[0] = $out_buf;
    }
    return wantarray ? @outs : $outs[0];
}

sub CLONE_SKIP { 1 }
sub PDL::ML::Engine::ONNX::Session::CLONE_SKIP { 1 }

sub PDL::ML::Engine::ONNX::Session::device_used {
    my ($self) = @_;
    return undef unless defined $$self && $$self;
    return $DEVICE_USED{$$self};
}

sub PDL::ML::Engine::ONNX::Session::DESTROY {
    my ($self) = @_;
    local ($@, $!);
    delete $DEVICE_USED{$$self} if defined $$self && $$self;
    $self->_xs_destroy();
    return;
}

1;

__END__

=encoding UTF-8

=head1 NAME

PDL::ML::Engine::ONNX - ONNX Runtime C API bindings for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Engine::ONNX qw(onnx_version available_providers load_session);

    print 'ONNX Runtime: ', onnx_version(), "\n";
    print 'Providers: ', join(', ', available_providers()), "\n";

    my $sess = load_session('model.onnx');
    my @inputs  = $sess->input_names();
    my @outputs = $sess->output_names();

=head1 DESCRIPTION

C<PDL::ML::Engine::ONNX> binds L<PDL> to ONNX Runtime's pure-C API
(C<onnxruntime_c_api.h>) via C99 XS for cross-framework ML model inspection
and inference (PyTorch, TensorFlow, XGBoost, scikit-learn).

=head1 FUNCTIONS

Nothing is exported by default.

=head2 onnx_version

=for ref

Return the linked ONNX Runtime version string.

=for usage

    $ver = onnx_version();

=head2 available_providers

=for ref

Return the list of available ONNX Runtime execution providers (e.g.,
C<CPUExecutionProvider>, C<CUDAExecutionProvider>).

=for usage

    @providers = available_providers();

=head2 load_session

=for ref

Load an C<.onnx> model file into a C<PDL::ML::Engine::ONNX::Session>.

=for usage

    $sess = load_session($path);
    $sess = load_session($path, $threads, $use_coreml, \%coreml_opts);

The session can only list its inputs and outputs, with L</input_names> and
L</output_names>. Use L</load> to run a model.

C<$threads> is the number of threads for one operation. With 0, the default, ONNX
Runtime chooses. If C<$use_coreml> is true, the CoreML provider is used, with the
options that L</load> describes. Dies if the model cannot be loaded.

=head1 METHODS

L</input_names> and L</output_names> are methods of the session that
L</load_session> returns. The others are methods of C<PDL::ML::Engine::ONNX>.

PDL dimensions are in the reverse of the order that ONNX uses, so a model input
of shape (1, 3, 224, 224) is an ndarray of dimensions (224, 224, 3, 1).

=head2 load

=for ref

Load an C<.onnx> model file into a C<PDL::ML::Engine::ONNX> runner object.

=for usage

    my $eng = PDL::ML::Engine::ONNX->load(
        $path,
        device  => 'auto', # 'auto', 'cpu', 'cuda', 'coreml', 'metal', 'mps'
        threads => 0,
        coreml  => {
            model_format  => 'MLProgram', # or 'NeuralNetwork'
            compute_units => 'ALL',       # or 'CPUAndGPU', 'CPUAndNeuralEngine', 'CPUOnly'
        },
    );

C<auto>, the default, is the first of C<cuda>, C<coreml>, and C<cpu> that ONNX
Runtime was built with. C<metal> and C<mps> mean C<coreml>. A device number may
follow, as in C<cuda:0>, but only 0 is accepted. Dies if the device is not
available or the model cannot be loaded.

C<cuda> does not add the CUDA provider to the session yet, so the model runs on
the CPU although L</device> returns C<cuda:0>.

C<threads> is as for L</load_session>.

When CoreML is selected (or auto-selected on macOS), C<ModelFormat> defaults to
C<MLProgram> (via C<SessionOptionsAppendExecutionProvider> on ONNX Runtime 1.21+
or C<COREML_FLAG_CREATE_MLPROGRAM> on 1.18 to 1.20) so dynamic-input C<MatMul>
nodes run on CoreML rather than falling back to CPU. Optional keys accepted in
C<coreml>: C<model_format>, C<compute_units>, C<require_static_input_shapes>,
C<enable_on_subgraphs>, C<specialization_strategy>, C<model_cache_directory>,
and C<allow_low_precision_accumulation_on_gpu>. These options are passed to
ONNX Runtime only on 1.21 and later; on older versions they are not used.
Dies if an option is unknown, or a model format or compute unit is not valid.

=head2 run

=for ref

Run the model on named inputs.

=for usage

    my $outputs = $eng->run({ $name => $input, ... });

Takes a hashref with an ndarray for every input, and returns a hashref of all
output ndarrays by name. Inputs are not converted, so they must already have the
types and dimensions that L</inputs> gives. Boolean outputs become C<byte>.

Dies if an input is missing, unknown, not an ndarray, or of a type that is not
supported, or if ONNX Runtime reports an error.

=head2 predict

=for ref

Run a model that has a single input.

=for usage

    my $output  = $eng->predict($input);
    my @outputs = $eng->predict($input);
    $eng->predict($input, $buffer);

Returns the first output in scalar context, and all outputs in the order of
L</outputs> in list context. If C<$buffer> is given, the first output is assigned
to it, and it is returned in place of that output. Dies if the model does not
have exactly one input.

=head2 run_dlpack

=for ref

Run the model on DLPack capsules.

=for usage

    my $capsules = $eng->run_dlpack({ $name => $capsule, ... });

Takes a hashref of DLPack capsules in CPU memory by input name, and returns a
hashref of capsules by output name. The model is run with L</run>. Needs
L<PDL::ML::NDArray>. A second argument is accepted, but ignored.

=head2 inputs

=for ref

Describe the inputs of the model.

=for usage

    for my $input (@{ $eng->inputs }) {
        print "$input->{name}: $input->{type} (@{ $input->{dims} })\n";
    }

Returns an arrayref of hashrefs with C<name>, C<dims> (an arrayref in PDL order),
and C<type> (a PDL type, or undef if it is not supported). A dimension that is
not fixed is -1. The type of a boolean input is given as C<byte>.

=head2 outputs

=for ref

Describe the outputs of the model.

=for usage

    my $outputs = $eng->outputs;

Returns the same structure as L</inputs>.

=head2 input_names

=for ref

List the names of the inputs of a session.

=for usage

    my @names = $sess->input_names;

=head2 output_names

=for ref

List the names of the outputs of a session.

=for usage

    my @names = $sess->output_names;

=head2 device

=for ref

Return the name of the device that was chosen when the model was loaded.

=for usage

    my $device = $eng->device;

C<cpu>, C<cuda:0>, or C<coreml:0>. See L</load> about C<cuda:0>.

=head2 device_used

=for ref

Return the execution device actually used by the session, or C<undef> if
unknown.

=for usage

    my $used = $eng->device_used;
    my $used = $sess->device_used;

Available on both C<PDL::ML::Engine::ONNX> and
C<PDL::ML::Engine::ONNX::Session> objects. Returns C<cpu> for CPU sessions,
and C<undef> for CoreML sessions (where ONNX Runtime does not expose node
placement programmatically) or before session initialization.

=head2 available_devices

=for ref

List the devices that ONNX Runtime was built for.

=for usage

    my @devices = PDL::ML::Engine::ONNX->available_devices;

C<cuda> and C<coreml> if their providers are present, and always C<cpu>, in that
order. This does not check that the hardware is there.

=head2 engine_name

=for ref

Return the name of this engine, C<onnx>.

=for usage

    my $name = PDL::ML::Engine::ONNX->engine_name;

=head2 backend_version

=for ref

Return the version of ONNX Runtime, as L</onnx_version> does.

=for usage

    my $version = PDL::ML::Engine::ONNX->backend_version;

=head2 integer_type

=for ref

Return the PDL type that this engine prefers for integers, C<longlong>.

=for usage

    my $type = PDL::ML::Engine::ONNX->integer_type;

=head1 TUTORIAL

This tutorial adapts the ONNX Runtime C API quickstart to Perl and
L<PDL>: querying the runtime environment, checking available execution
providers, and loading an C<.onnx> model session to inspect its input and
output ndarray names.

=head2 1. Inspect the ONNX Runtime Environment

    use strict;
    use warnings;
    use PDL::ML::Engine::ONNX qw(onnx_version available_providers load_session);

    print 'ONNX Runtime version: ', onnx_version(), "\n";

    my @providers = available_providers();
    print 'Available providers:  ', join(', ', @providers), "\n";

    if (grep { $_ eq 'CUDAExecutionProvider' } @providers) {
        print 'CUDA acceleration is available', "\n";
    }

=head2 2. Load a Model Session and Inspect Graph Signatures

Use C<load_session> to open any exported C<.onnx> model (from PyTorch,
TensorFlow, scikit-learn, or XGBoost) and query its input and output ndarray
names:

    my $model_path = 'model.onnx';
    my $sess       = load_session($model_path);

    my @inputs  = $sess->input_names();
    my @outputs = $sess->output_names();

    print 'Inputs:  ', join(', ', @inputs), "\n";
    print 'Outputs: ', join(', ', @outputs), "\n";

The underlying C<OrtSession> handle is released automatically when C<$sess>
goes out of scope.

See F<examples/quickstart.pl> in the distribution for a complete runnable
script.

=head1 TYPES

Supports standard real numeric PDL types (C<byte>, C<short>, C<long>, C<longlong>, C<float>, C<double> as supported by the underlying library). Complex types (C<cfloat>, C<cdouble>) are not supported by this backend.

=head1 SEE ALSO

L<PDL>, L<PDL::Torch>, L<PDL::XGBoost>, L<PDL::FAISS>, L<PDL::GGML>

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 Google LLC

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
