package CUDA::DriverAPI::Program;
use v5.40;
use Carp ();

our $VERSION = "v0.1.0";

# Created by CUDA::DriverAPI::Device->compile, ->load and ->load_file. Like a
# buffer, it keeps its device object alive and unloads its code when it goes
# away; its kernels keep it alive in turn.
sub _new ($class, $device, $library, $key, $token, $image, $log, $lowered) {
    return bless {
        device    => $device,
        library   => $library,
        key       => $key,
        token     => $token,
        image     => $image,
        log       => $log,
        lowered   => $lowered // {},    # name expression => lowered (mangled) name
        functions => {},    # kernel name => [ CUfunction, parameter sizes or undef ]
    }, $class;
}

sub log   ($self) { return $self->{log} }
sub image ($self) { return $self->{image} }

sub lowered_names ($self) { return { %{ $self->{lowered} } } }

sub device ($self) {
    return $self->{device} // Carp::croak("The program has already been released");
}

sub kernel ($self, $name, %args) {
    Carp::croak("A kernel name is required") unless defined $name && length $name;
    Carp::croak("A kernel name cannot contain a NUL byte") if $name =~ /\0/;
    CUDA::DriverAPI::Device::_check_keys(\%args, qw(signature));

    my $device = $self->_device;
    my $symbol = $self->{lowered}{$name} // $name;
    my ($function, $sizes) = @{
        $self->{functions}{$symbol} //= do {

            # The first lookup may make the driver load the code, which a
            # capture does not allow.
            CUDA::DriverAPI::Graph::_refuse('Looking up a kernel for the first time');
            my $function = CUDA::DriverAPI::_get_function($device->_context, $self->{library}, $symbol);
            [ $function, CUDA::DriverAPI::_param_sizes($device->_context, $function) ];
        }
    };
    return CUDA::DriverAPI::Kernel->_new($self, $name, $function, $sizes, $args{signature});
}

sub global ($self, $name) {
    Carp::croak("A variable name is required") unless defined $name && length $name;
    Carp::croak("A variable name cannot contain a NUL byte") if $name =~ /\0/;
    my $device = $self->_device;
    my ($ptr, $size) = @{
        $self->{globals}{$name} //= do {

            # Like a first kernel lookup, this may load code.
            CUDA::DriverAPI::Graph::_refuse('Looking up a variable for the first time');
            [
                CUDA::DriverAPI::_library_global(
                    $device->_context, $self->{library},
                    $self->{lowered}{$name} // $self->{lowered}{"&$name"} // $name
                )
            ];
        }
    };
    return CUDA::DriverAPI::Buffer->_new($device, $ptr, $size, program => $self);
}

sub release ($self) {
    my $device = delete $self->{device} or return false;
    my $live   = $device->_release_library($self->{key}, $self->{token});
    $self->@{qw(functions globals)} = ({}, {});
    return $live;
}

sub DESTROY ($self) {
    $self->release;
    return;
}

sub CLONE_SKIP { return 1 }

# Why the code is gone, or undef while it is loaded.
sub _gone ($self) {
    my $device = $self->{device};
    return $device && $device->_owns($self->{key}, $self->{token}) ? undef : "The program has already been released";
}

sub _device ($self) {
    my $gone = $self->_gone;
    Carp::croak($gone) if defined $gone;
    my $device = $self->{device};
    $device->_context;    # croaks in a forked child
    return $device;
}

1;

__END__

=encoding utf-8

=for stopwords NVRTC PTX cubin fatbin

=head1 NAME

CUDA::DriverAPI::Program - Code loaded on a device

=head1 SYNOPSIS

    my $program = $dev->compile($cuda_source, options => [ '-std=c++20' ]);
    warn $program->log if length $program->log;

    my $kernel = $program->kernel('axpy', signature => [qw(f32 ptr ptr i32)]);

=head1 DESCRIPTION

Code compiled by L<CUDA::DriverAPI::Device/compile> or loaded by
L<CUDA::DriverAPI::Device/load> and L<CUDA::DriverAPI::Device/load_file>. The
code is unloaded when the object and its kernels have gone out of scope.

=head1 METHODS

=over 4

=item C<< $program->kernel($name, signature => \@types) >>

Looks up the kernel C<$name> and returns a L<CUDA::DriverAPI::Kernel>.
Kernels compiled from CUDA C++ are found by their plain name when declared
C<extern "C">, and by a name expression given to
L<CUDA::DriverAPI::Device/compile> (e.g. C<< 'scale<float>' >>) otherwise.
C<signature> is optional; see L<CUDA::DriverAPI::Kernel/Arguments>. Looking
up the same name again is cheap.

=item C<< $program->global($name) >>

Returns a L<CUDA::DriverAPI::Buffer> for the C<__device__> or C<__constant__>
variable C<$name> (or a name expression such as C<'&table'>; C<'table'> also
finds C<'&table'>). Write it before launching kernels that read it. The
buffer keeps the program loaded and is not freed separately.

=item C<< $program->lowered_names >>

A hash reference from each name expression to its mangled name, to save with
the image and pass to L<CUDA::DriverAPI::Device/load>.

=item C<< $program->log >>

The compiler log, such as warnings. Empty when there is nothing to report or
the code was not compiled by this module.

=item C<< $program->image >>

The compiled cubin, or PTX when compiled for a virtual architecture; for
C<load>, the given image; C<undef> for C<load_file>. It can be saved to a
file and passed to L<CUDA::DriverAPI::Device/load> later.

=item C<< $program->device >>

The L<CUDA::DriverAPI::Device> the code is loaded on.

=item C<< $program->release >>

Unloads the code now instead of when the object goes out of scope. Its
kernels can no longer be launched. Returns false if it was already released,
including by L<CUDA::DriverAPI::Device/destroy>.

=back

=cut
