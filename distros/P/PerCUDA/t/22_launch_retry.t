use v5.40;
use Test2::V0;
use PerCUDA::Engine::GPU;

# The retry of the first launch of a cached program, without a GPU: fake
# programs and a fake compiler. Only a broken image (or a failed kernel
# lookup) is repaired by compiling again; any other error is rethrown as it
# came.

package FakeError {
    sub new     ($class, $name) { return bless { name => $name }, $class }
    sub name    ($self)         { return $self->{name} }
    sub message ($self)         { return "fake $self->{name}" }
    sub isa     ($self, $class) { return $class eq 'CUDA::DriverAPI::Error' || $self->UNIVERSAL::isa($class) }
}

package FakeKernel {

    sub launch ($self, %args) {
        my $fail = $self->{program}{fail}{ $self->{name} };
        die "plain failure\n"     if $fail && $fail eq 'plain';
        die FakeError->new($fail) if $fail && !$self->{program}{fixed};
        push @{ $self->{program}{launched} }, $self->{name};
        return;
    }
}

package FakeProgram {

    sub kernel ($self, $name) {
        die FakeError->new($self->{lookup_fail}) if $self->{lookup_fail} && !$self->{fixed};
        return bless { program => $self, name => $name }, 'FakeKernel';
    }
}

package FakeCompiler {

    sub compile ($self, $source) {
        $self->{compiled}++;
        return bless { fixed => 1, launched => [] }, 'FakeProgram';
    }
}

sub setup (%program) {
    my $self = { compiler => bless({ compiled => 0 }, 'FakeCompiler') };
    my $slot = { source   => 's', from_cache => 1, program => bless({ launched => [], %program }, 'FakeProgram') };
    return ($self, $slot);
}

sub launch ($self, $slot, $name) { PerCUDA::Engine::GPU::_launch($self, $slot, $name, [], [ 1, 1, 1, 1, 1, 1, 0 ]) }

for my $code (qw(INVALID_IMAGE INVALID_PTX INVALID_SOURCE NO_BINARY_FOR_GPU UNSUPPORTED_PTX_VERSION)) {
    my ($self, $slot) = setup(fail => { k => "CUDA_ERROR_$code" });
    ok lives { launch($self, $slot, 'k') }, "$code: retried";
    is $self->{compiler}{compiled}, 1,     "$code: compiled once";
    is $slot->{program}{launched},  ['k'], "$code: launched by the new program";
}

{
    my ($self, $slot) = setup(fail => { k => 'CUDA_ERROR_LAUNCH_OUT_OF_RESOURCES' });
    my $old = $slot->{program};
    my $err = dies { launch($self, $slot, 'k') };
    isa_ok $err, ['FakeError'], 'the original error';
    is $err->name,                  'CUDA_ERROR_LAUNCH_OUT_OF_RESOURCES', 'rethrown unchanged';
    is $self->{compiler}{compiled}, 0,                                    'without compiling';
    ref_is $slot->{program}, $old, 'the program is kept';
}

{
    my ($self, $slot) = setup(lookup_fail => 'CUDA_ERROR_NOT_FOUND');
    ok lives { launch($self, $slot, 'k') }, 'a failed kernel lookup is retried';
    is $self->{compiler}{compiled}, 1, 'compiled once';
}

{
    my ($self, $slot) = setup(fail => { k => 'plain' });
    is dies { launch($self, $slot, 'k') }, "plain failure\n", 'an error that is not the driver\'s is rethrown';
    is $self->{compiler}{compiled},        0,                 'without compiling';
}

{    # every kernel name of a cached program is protected once
    my ($self, $slot) = setup();
    ok lives { launch($self, $slot, 'a') }, 'first kernel launches';
    $slot->{program}{fail}{b} = 'CUDA_ERROR_INVALID_IMAGE';
    ok lives { launch($self, $slot, 'b') }, 'second kernel of the slot: retried';
    is $self->{compiler}{compiled}, 1, 'compiled once';
}

done_testing;
