package PDL::ML::Engine::LibTorch::Tensor;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::Lite;
use PDL::ML::Engine::LibTorch ();

our $VERSION = '0.018';

# Canonical PDL-ordered dtype enum: all ints below all floats (requires LibTorch >= 2.1 for fp8_e4m3).
my %PDL_TO_CODE = (
    bool     => 0,
    u8       => 1,
    byte     => 1,
    i8       => 2,
    sbyte    => 2,
    i32      => 3,
    long     => 3,
    i64      => 4,
    longlong => 4,
    fp8_e4m3 => 5,
    f16      => 6,
    bf16     => 7,
    f32      => 8,
    float    => 8,
    f64      => 9,
    double   => 9,
);

my %CODE_TO_NAME = (
    0 => 'bool',
    1 => 'u8',
    2 => 'i8',
    3 => 'long',
    4 => 'longlong',
    5 => 'fp8_e4m3',
    6 => 'f16',
    7 => 'bf16',
    8 => 'float',
    9 => 'double',
);

my %CODE_TO_PDL = (
    0 => sub { PDL::byte() },
    1 => sub { PDL::byte() },
    2 => sub { PDL::sbyte() },
    3 => sub { PDL::long() },
    4 => sub { PDL::longlong() },
    5 => sub { PDL::byte() },
    6 => sub { PDL::ushort() },
    7 => sub { PDL::ushort() },
    8 => sub { PDL::float() },
    9 => sub { PDL::double() },
);

use overload
    '+'   => sub { $_[0]->_overload_binop(0, $_[1], $_[2]) },
    '-'   => sub { $_[0]->_overload_binop(1, $_[1], $_[2]) },
    '*'   => sub { $_[0]->_overload_binop(2, $_[1], $_[2]) },
    '/'   => sub { $_[0]->_overload_binop(3, $_[1], $_[2]) },
    'neg' => sub { $_[0]->neg },
    '""'  => sub {
        my ($self) = @_;
        my @s = $self->shape;
        return sprintf('PDL::ML::Engine::LibTorch::Tensor(shape=[%s], dtype=%s, device=%s)',
            join(',', @s), $self->dtype, $self->device);
    },
    fallback => 1;

sub _wrap {
    my ($class, $ptr) = @_;
    return bless { _ptr => $ptr }, $class;
}

sub _ptr {
    my ($self) = @_;
    croak 'PDL::ML::Engine::LibTorch::Tensor: handle is closed' unless $self->{_ptr};
    return $self->{_ptr};
}

sub from_pdl {
    my ($class, $pdl, %opts) = @_;
    croak 'from_pdl expects a PDL ndarray'
        unless blessed($pdl) && $pdl->isa('PDL');
    my $device   = $opts{device} // 'cpu';
    my $req_grad = $opts{requires_grad} ? 1 : 0;

    my $tname = $pdl->type->ioname;
    if ($tname eq 'indx' || $pdl->type == PDL::indx()) {
        croak 'PDL_IND is not supported for LibTorch ndarrays; cast explicitly to long or longlong';
    }
    my $code  = $PDL_TO_CODE{$tname};
    if (!defined $code) {
        $pdl  = $pdl->float;
        $code = $PDL_TO_CODE{f32};
    }
    my $phys = $pdl->make_physical;
    my @torch_dims = reverse $phys->dims;
    my $ptr = PDL::ML::Engine::LibTorch::_xs_tensor_from_raw(
        ${ $phys->get_dataref }, $code, \@torch_dims, $device, $req_grad
    );
    return $class->_wrap($ptr);
}

sub _dtype_code {
    my ($dtype) = @_;
    $dtype //= 'float';
    croak "Unsupported dtype '$dtype'" unless exists $PDL_TO_CODE{$dtype};
    return $PDL_TO_CODE{$dtype};
}

sub zeros {
    my ($class, $shape, %opts) = @_;
    croak 'shape arrayref required' unless ref($shape) eq 'ARRAY' && @$shape;
    my @tdims = reverse @$shape;
    my $ptr = PDL::ML::Engine::LibTorch::_xs_tensor_zeros(
        \@tdims, _dtype_code($opts{dtype}), $opts{device} // 'cpu', $opts{requires_grad} ? 1 : 0
    );
    return $class->_wrap($ptr);
}

sub ones {
    my ($class, $shape, %opts) = @_;
    croak 'shape arrayref required' unless ref($shape) eq 'ARRAY' && @$shape;
    my @tdims = reverse @$shape;
    my $ptr = PDL::ML::Engine::LibTorch::_xs_tensor_ones(
        \@tdims, _dtype_code($opts{dtype}), $opts{device} // 'cpu', $opts{requires_grad} ? 1 : 0
    );
    return $class->_wrap($ptr);
}

sub randn {
    my ($class, $shape, %opts) = @_;
    croak 'shape arrayref required' unless ref($shape) eq 'ARRAY' && @$shape;
    my @tdims = reverse @$shape;
    my $ptr = PDL::ML::Engine::LibTorch::_xs_tensor_randn(
        \@tdims, _dtype_code($opts{dtype}), $opts{device} // 'cpu', $opts{requires_grad} ? 1 : 0
    );
    return $class->_wrap($ptr);
}

sub to_pdl {
    my ($self) = @_;
    my ($raw, $ocode, $odims) = PDL::ML::Engine::LibTorch::_xs_tensor_to_cpu_raw($self->_ptr);
    my $otype = ($CODE_TO_PDL{$ocode} || $CODE_TO_PDL{8})->();
    my @pdl_dims = reverse @$odims;
    my $out = @pdl_dims ? PDL->zeroes($otype, @pdl_dims) : PDL->zeroes($otype);
    ${ $out->get_dataref } = $raw;
    $out->upd_data;
    return $out;
}

sub to_dtype {
    my ($self, $dtype) = @_;
    croak 'target dtype required' unless defined $dtype && length $dtype;
    my $code = _dtype_code($dtype);
    my $ptr  = PDL::ML::Engine::LibTorch::_xs_tensor_to_dtype($self->_ptr, $code);
    return (ref($self) || __PACKAGE__)->_wrap($ptr);
}

sub to {
    my ($self, @args) = @_;
    my ($device, $dtype);
    if (@args == 1) {
        $device = $args[0];
    } elsif (@args % 2 == 0) {
        my %opts = @args;
        $device = $opts{device};
        $dtype  = $opts{dtype};
    } else {
        croak 'to() expects ($device) or (device => $device, dtype => $dtype)';
    }
    my $cur = $self;
    if (defined $device && length $device && $device ne $cur->device) {
        my $ptr = PDL::ML::Engine::LibTorch::_xs_tensor_to_device($cur->_ptr, $device);
        $cur = (ref($self) || __PACKAGE__)->_wrap($ptr);
    }
    if (defined $dtype && length $dtype) {
        $cur = $cur->to_dtype($dtype);
    }
    return $cur;
}

sub data_ptr {
    my ($self) = @_;
    return PDL::ML::Engine::LibTorch::_xs_tensor_data_ptr($self->_ptr);
}

sub _info {
    my ($self) = @_;
    return PDL::ML::Engine::LibTorch::_xs_tensor_info($self->_ptr);
}

sub shape {
    my ($self) = @_;
    my (undef, $tdims) = $self->_info;
    my @pdims = reverse @$tdims;
    return wantarray ? @pdims : \@pdims;
}

sub dtype {
    my ($self) = @_;
    my ($code) = $self->_info;
    return $CODE_TO_NAME{$code} // 'float';
}

sub requires_grad {
    my ($self, $val) = @_;
    if (@_ > 1) {
        PDL::ML::Engine::LibTorch::_xs_tensor_set_requires_grad($self->_ptr, $val ? 1 : 0);
        return $self;
    }
    my (undef, undef, $req) = $self->_info;
    return $req ? 1 : 0;
}

sub device {
    my ($self) = @_;
    my (undef, undef, undef, $dev) = $self->_info;
    return $dev;
}

sub nelem {
    my ($self) = @_;
    my $n = 1;
    $n *= $_ for $self->shape;
    return $n;
}

sub _overload_binop {
    my ($self, $op, $other, $swap) = @_;
    my $cls = ref($self);
    if (blessed($other) && $other->isa(__PACKAGE__)) {
        my ($lhs, $rhs) = $swap ? ($other, $self) : ($self, $other);
        return $cls->_wrap(
            PDL::ML::Engine::LibTorch::_xs_tensor_binop($op, $lhs->_ptr, $rhs->_ptr)
        );
    }
    return $cls->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_scalar_op($op, $self->_ptr, 0 + $other, $swap ? 1 : 0)
    );
}

sub neg     { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_unary(0, $_[0]->_ptr)) }
sub relu    { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_unary(1, $_[0]->_ptr)) }
sub sigmoid { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_unary(2, $_[0]->_ptr)) }
sub gelu    { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_unary(3, $_[0]->_ptr)) }
sub silu    { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_unary(4, $_[0]->_ptr)) }

sub matmul {
    my ($self, $other) = @_;
    croak 'matmul expects a PDL::ML::Engine::LibTorch::Tensor'
        unless blessed($other) && $other->isa(__PACKAGE__);
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_matmul($self->_ptr, $other->_ptr)
    );
}

sub transpose {
    my ($self, $dim0, $dim1) = @_;
    $dim0 //= 0;
    $dim1 //= 1;
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_transpose($self->_ptr, $dim0, $dim1)
    );
}

sub reshape {
    my ($self, @dims) = @_;
    my $shape = (ref($dims[0]) eq 'ARRAY') ? $dims[0] : \@dims;
    my @tdims = reverse @$shape;
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_reshape($self->_ptr, \@tdims)
    );
}

sub sum  { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_reduce(0, $_[0]->_ptr)) }
sub mean { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_reduce(1, $_[0]->_ptr)) }
sub max  { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_reduce(2, $_[0]->_ptr)) }
sub min  { ref($_[0])->_wrap(PDL::ML::Engine::LibTorch::_xs_tensor_reduce(3, $_[0]->_ptr)) }

sub argmax {
    my ($self) = @_;
    return PDL::ML::Engine::LibTorch::_xs_tensor_argmax($self->_ptr);
}

sub softmax {
    my ($self, $dim) = @_;
    $dim //= 0;
    my @s  = $self->shape;
    my $nd = scalar @s;
    $dim += $nd if $dim < 0;
    croak "softmax dim $dim out of range for $nd-D ndarray" if $dim < 0 || $dim >= $nd;
    my $torch_dim = $nd - 1 - $dim;
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_softmax($self->_ptr, $torch_dim)
    );
}

sub layer_norm {
    my ($self, $eps) = @_;
    $eps //= 1e-5;
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_layer_norm($self->_ptr, $eps)
    );
}

sub mse_loss {
    my ($self, $target) = @_;
    croak 'mse_loss expects a PDL::ML::Engine::LibTorch::Tensor'
        unless blessed($target) && $target->isa(__PACKAGE__);
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_mse_loss($self->_ptr, $target->_ptr)
    );
}

sub cross_entropy {
    my ($self, $targets) = @_;
    croak 'cross_entropy expects a PDL::ML::Engine::LibTorch::Tensor'
        unless blessed($targets) && $targets->isa(__PACKAGE__);
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_cross_entropy($self->_ptr, $targets->_ptr)
    );
}

sub backward {
    my ($self) = @_;
    PDL::ML::Engine::LibTorch::_xs_tensor_backward($self->_ptr);
    return $self;
}

sub grad {
    my ($self) = @_;
    my $gptr = PDL::ML::Engine::LibTorch::_xs_tensor_grad($self->_ptr);
    return $gptr ? ref($self)->_wrap($gptr) : undef;
}

sub detach {
    my ($self) = @_;
    return ref($self)->_wrap(
        PDL::ML::Engine::LibTorch::_xs_tensor_detach($self->_ptr)
    );
}

sub zero_grad {
    my ($self) = @_;
    PDL::ML::Engine::LibTorch::_xs_tensor_zero_grad($self->_ptr);
    return $self;
}

sub DESTROY {
    my ($self) = @_;
    PDL::ML::Engine::LibTorch::_xs_tensor_free($self->{_ptr}) if $self->{_ptr};
    $self->{_ptr} = 0;
}

sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

PDL::ML::Engine::LibTorch::Tensor - Device-resident torch::Tensor handle with autograd for PDL

=head1 SYNOPSIS

  use PDL::LiteF;
  use PDL::ML::Engine::LibTorch::Tensor;

  my $x = PDL::ML::Engine::LibTorch::Tensor->from_pdl(float([[1, 2], [3, 4]]));
  my $w = PDL::ML::Engine::LibTorch::Tensor->randn([2, 2], requires_grad => 1);
  my $loss = $x->matmul($w)->relu->sum;
  $loss->backward;
  my $dw_pdl = $w->grad->to_pdl;

=head1 METHODS

Shapes are in PDL order, the reverse of the Torch shape: PDL dimensions (3, 2)
are the Torch shape [2, 3].

The operators C<+>, C<->, C<*>, and C</> work on two tensors, or on a tensor
and a number, and broadcast by the rules of Torch. Unary minus calls L</neg>.
A tensor used as a string gives its shape, dtype, and device.

Operations return a new tensor. If LibTorch reports an error, they die with its
message.

The dtype names are C<bool>, C<u8> or C<byte>, C<i8> or C<sbyte>, C<i32> or
C<long>, C<i64> or C<longlong>, C<fp8_e4m3>, C<f16>, C<bf16>, C<f32> or
C<float>, and C<f64> or C<double>.

=head2 from_pdl

=for ref

Copy a PDL ndarray into a tensor.

=for usage

    my $t = PDL::ML::Engine::LibTorch::Tensor->from_pdl($pdl,
        device        => 'cpu',
        requires_grad => 1,
    );

C<device> is a Torch device name, C<cpu> by default. C<requires_grad> is off by
default, and needs a floating-point type.

C<byte>, C<sbyte>, C<long>, C<longlong>, C<float>, and C<double> keep their
type. Other types are converted to C<float>, except C<indx>, which makes it die. It
also dies if the argument is not a PDL ndarray.

=head2 zeros

=for ref

Make a tensor filled with zeros.

=for usage

    my $t = PDL::ML::Engine::LibTorch::Tensor->zeros([3, 2],
        dtype         => 'float',
        device        => 'cpu',
        requires_grad => 0,
    );

The shape is an array reference with at least one dimension. The options are
shown with their defaults. Dies if the dtype is unknown.

=head2 ones

=for ref

Make a tensor filled with ones.

=for usage

    my $t = PDL::ML::Engine::LibTorch::Tensor->ones([3, 2]);

The arguments are those of L</zeros>.

=head2 randn

=for ref

Make a tensor of random numbers from the standard normal distribution.

=for usage

    my $t = PDL::ML::Engine::LibTorch::Tensor->randn([3, 2]);

The arguments are those of L</zeros>, but the dtype must be a floating-point
one.
Use L<PDL::ML::Engine::LibTorch/manual_seed> for repeatable numbers.

=head2 to_pdl

=for ref

Copy a tensor into a PDL ndarray in host memory.

=for usage

    my $pdl = $t->to_pdl;

C<bool> becomes C<byte>. PDL has no type for C<fp8_e4m3>, C<f16>, and C<bf16>,
so their raw bits come back as C<byte>, C<ushort>, and C<ushort>. Convert with
C<< $t->to_dtype('float') >> first to get the values.

=head2 to_dtype

=for ref

Convert a tensor to another dtype.

=for usage

    my $half = $t->to_dtype('f16');

If the tensor was made with C<requires_grad>, the result is a new parameter that
is not connected to it, and has C<requires_grad> only for C<f16>, C<bf16>,
C<float>, and C<double>. For the result of an operation, the conversion is
recorded for autograd.

The result can share memory with the original if the dtype is the same. Dies if
the dtype is missing or unknown.

=head2 to

=for ref

Move a tensor to another device, and optionally convert it.

=for usage

    my $gpu  = $t->to('cuda:0');
    my $half = $t->to(device => 'cuda:0', dtype => 'f16');

Returns the same object if there is nothing to do. A tensor made with
C<requires_grad> gives a new parameter that is not connected to it, as for
L</to_dtype>. Dies if the arguments are not one device or a list of pairs.

=head2 data_ptr

=for ref

Address of the first element, as an integer.

=for usage

    my $address = $t->data_ptr;

For a tensor on a GPU this is not a host address. It is valid only while the
tensor exists.

=head2 shape

=for ref

Dimensions of the tensor, in PDL order.

=for usage

    my @dims = $t->shape;
    my $dims = $t->shape;

Returns a list in list context, and an array reference in scalar context.

=head2 dtype

=for ref

Name of the element type.

=for usage

    my $dtype = $t->dtype;

Returns C<bool>, C<u8>, C<i8>, C<long>, C<longlong>, C<fp8_e4m3>, C<f16>,
C<bf16>, C<float>, or C<double>.

=head2 device

=for ref

Torch name of the device, such as C<cpu> or C<cuda:0>.

=for usage

    my $device = $t->device;

=head2 nelem

=for ref

Number of elements.

=for usage

    my $n = $t->nelem;

=head2 requires_grad

=for ref

Get or set whether gradients are recorded for the tensor.

=for usage

    my $flag = $t->requires_grad;
    $t->requires_grad(1);

Returns 1 or 0 without an argument, and the tensor with one. Set it only on
floating-point tensors that are not the result of a recorded operation. An
error from LibTorch here is not turned into a Perl error, and ends the process.

=head2 neg

=for ref

Elementwise negation. Also C<-$t>.

=for usage

    my $y = $t->neg;

=head2 relu

=for ref

Replace negative elements with 0.

=for usage

    my $y = $t->relu;

=head2 sigmoid

=for ref

Logistic function, C<1 / (1 + exp(-x))>.

=for usage

    my $y = $t->sigmoid;

=head2 gelu

=for ref

Gaussian error linear unit.

=for usage

    my $y = $t->gelu;

This is the exact form, not the tanh approximation.

=head2 silu

=for ref

Sigmoid linear unit, C<x * sigmoid(x)>.

=for usage

    my $y = $t->silu;

=head2 matmul

=for ref

Matrix product, as PDL's C<x> operator.

=for usage

    my $product = $t->matmul($other);

For dimensions (k, n) and (m, k) the result has dimensions (m, n). Tensors with
one dimension, or more than two, follow the rules of C<torch::matmul>. Dies if
the argument is not a tensor of this class.

=head2 transpose

=for ref

Swap two dimensions.

=for usage

    my $y = $t->transpose;
    my $z = $t->transpose($dim0, $dim1);

The defaults are 0 and 1. Unlike elsewhere in this class, the numbers are in
Torch order, where 0 is the last PDL dimension. This makes no difference for a matrix.
The result shares memory with the original.

=head2 reshape

=for ref

Change the dimensions.

=for usage

    my $y = $t->reshape(6, 2);
    my $z = $t->reshape([6, -1]);

Takes a list or an array reference, in PDL order. One dimension can be -1, and
is found from the others. Dies if the number of elements does not match. The
result can share memory with the original.

=head2 sum

=for ref

Sum of all elements, as a tensor with no dimensions.

=for usage

    my $total = $t->sum;

=head2 mean

=for ref

Mean of all elements, as a tensor with no dimensions.

=for usage

    my $mean = $t->mean;

Dies for integer tensors.

=head2 max

=for ref

Largest element, as a tensor with no dimensions.

=for usage

    my $largest = $t->max;

=head2 min

=for ref

Smallest element, as a tensor with no dimensions.

=for usage

    my $smallest = $t->min;

=head2 argmax

=for ref

Index of the largest element, as a Perl number.

=for usage

    my $index = $t->argmax;

The index is into the flattened tensor, with PDL dimension 0 fastest.

=head2 softmax

=for ref

Scale values to positive numbers that sum to 1 along one dimension.

=for usage

    my $p = $t->softmax($dim);

C<$dim> is a PDL dimension, 0 by default. A negative number counts from the
last dimension. Dies if the dimension does not exist.

=head2 layer_norm

=for ref

Normalize to mean 0 and variance 1 along PDL dimension 0.

=for usage

    my $y = $t->layer_norm($eps);

C<$eps> is added to the variance, and is 1e-5 by default. There is no learned
scale or bias. Dies if the tensor has no dimensions.

=head2 mse_loss

=for ref

Mean squared error, as a tensor with no dimensions.

=for usage

    my $loss = $pred->mse_loss($target);

Dies if the target is not a tensor of this class.

=head2 cross_entropy

=for ref

Mean cross-entropy loss, as a tensor with no dimensions.

=for usage

    my $loss = $logits->cross_entropy($targets);

The logits have the dimensions (classes, batch) and are not normalized. The
targets are a tensor with one class number from 0 for each item in the batch.
They are converted to C<longlong>, so class probabilities cannot be used. Dies if the
targets are not a tensor of this class.

=head2 backward

=for ref

Compute gradients by autograd.

=for usage

    $loss->backward;

Adds the gradient to L</grad> of each tensor made with C<requires_grad> that
this one was computed from. The tensor must have one element. The recorded
operations are freed, so in general it works only once for each result. Returns the tensor.

=head2 grad

=for ref

Copy of the gradient accumulated by L</backward>.

=for usage

    my $grad = $t->grad;

Returns C<undef> if there is none.

=head2 zero_grad

=for ref

Set the accumulated gradient to zeros.

=for usage

    $t->zero_grad;

L</grad> then returns zeros, or still C<undef> if there was no gradient.
Returns the tensor.

=head2 detach

=for ref

Copy a tensor without its autograd history.

=for usage

    my $copy = $t->detach;

Unlike C<detach> in Torch, the result does not share memory with the original.
It has C<requires_grad> off.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
