package PDL::ML::Engine::LibTorch::Tensor;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::Lite;
use PDL::ML::Engine::LibTorch ();

our $VERSION = '0.017';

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

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
