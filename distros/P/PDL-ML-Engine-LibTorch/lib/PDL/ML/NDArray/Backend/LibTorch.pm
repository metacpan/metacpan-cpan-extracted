package PDL::ML::NDArray::Backend::LibTorch;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::Lite;
use PDL::ML::Engine::LibTorch ();
use PDL::ML::Engine::LibTorch::Tensor ();

our $VERSION = '0.019';

my %NON_PDL_FLOAT_DTYPE = (
    f16      => 1,
    bf16     => 1,
    fp8_e4m3 => 1,
);

sub name         { 'libtorch' }
sub is_available { return 1 }

sub supports_device {
    my ($class, $device) = @_;
    return 1 if !defined $device || $device eq 'cpu';
    return $device =~ /^(?:cuda(?::\d+)?|mps|rocm(?::\d+)?)$/ ? 1 : 0;
}

sub from_pdl {
    my ($class, $pdl, %opts) = @_;
    return PDL::ML::Engine::LibTorch::Tensor->from_pdl(
        $pdl,
        device        => $opts{device} // 'cpu',
        requires_grad => 0,
    );
}

sub to_pdl   { my ($class, $h) = @_; return $h->to_pdl }
sub dtype    { my ($class, $h) = @_; return $h->dtype }
sub nelem    { my ($class, $h) = @_; return $h->nelem }
sub data_ptr { my ($class, $h) = @_; return $h->data_ptr }
sub clone    { my ($class, $h) = @_; return $h->detach }

sub shape {
    my ($class, $h) = @_;
    my @s = $h->shape;
    return @s;
}

sub ones_like {
    my ($class, $h) = @_;
    my @s = $h->shape;
    if (!@s) {
        return PDL::ML::Engine::LibTorch::Tensor->from_pdl(
            PDL->ones(PDL::float()),
            device        => $h->device,
            requires_grad => 0,
        )->to_dtype($h->dtype);
    }
    return PDL::ML::Engine::LibTorch::Tensor->ones(
        \@s,
        dtype         => $h->dtype,
        device        => $h->device,
        requires_grad => 0,
    );
}

sub _to_pdl_float_safe {
    my ($h) = @_;
    return $NON_PDL_FLOAT_DTYPE{ $h->dtype }
        ? $h->to_dtype('float')->to_pdl
        : $h->to_pdl;
}

sub _restore_like {
    my ($pdl, $orig) = @_;
    my $t = PDL::ML::Engine::LibTorch::Tensor->from_pdl(
        $pdl,
        device        => $orig->device,
        requires_grad => 0,
    );
    my $dt = $orig->dtype;
    return $t->dtype eq $dt ? $t : $t->to_dtype($dt);
}

sub _unbroadcast {
    my ($g, $target) = @_;
    my @td = $target->dims;
    my @gd = $g->dims;
    return $g if scalar(@td) == scalar(@gd) && !grep { $td[$_] != $gd[$_] } (0 .. $#td);

    if (@td == 0) {
        return $g->sum->sever;
    }
    my $cur = $g;
    while ($cur->ndims > scalar(@td)) {
        $cur = $cur->mv($cur->ndims - 1, 0)->sumover;
    }
    for my $i (0 .. $#td) {
        if ($td[$i] == 1 && $cur->dim($i) > 1) {
            $cur = $cur->mv($i, 0)->sumover->dummy($i, 1);
        }
    }
    return $cur->sever;
}

sub binop {
    my ($class, $op, $a, $b) = @_;
    if ($op eq 'add') {
        my $out = $a + $b;
        return ($out, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            my $ap = _to_pdl_float_safe($a);
            my $bp = _to_pdl_float_safe($b);
            return (
                _restore_like(_unbroadcast($gp, $ap), $a),
                _restore_like(_unbroadcast($gp, $bp), $b),
            );
        });
    }
    if ($op eq 'sub') {
        my $out = $a - $b;
        return ($out, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            my $ap = _to_pdl_float_safe($a);
            my $bp = _to_pdl_float_safe($b);
            return (
                _restore_like(_unbroadcast($gp, $ap), $a),
                _restore_like(_unbroadcast((-$gp)->sever, $bp), $b),
            );
        });
    }
    if ($op eq 'mul') {
        my $out = $a * $b;
        return ($out, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            my $ap = _to_pdl_float_safe($a);
            my $bp = _to_pdl_float_safe($b);
            return (
                _restore_like(_unbroadcast(($gp * $bp)->sever, $ap), $a),
                _restore_like(_unbroadcast(($gp * $ap)->sever, $bp), $b),
            );
        });
    }
    if ($op eq 'div') {
        my $out = $a / $b;
        return ($out, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            my $ap = _to_pdl_float_safe($a);
            my $bp = _to_pdl_float_safe($b);
            return (
                _restore_like(_unbroadcast(($gp / $bp)->sever, $ap), $a),
                _restore_like(_unbroadcast((-$gp * $ap / ($bp * $bp))->sever, $bp), $b),
            );
        });
    }
    croak "Unsupported binary op '$op'";
}

sub unary {
    my ($class, $op, $a) = @_;
    if ($op eq 'neg') {
        return ($a->neg, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            return (_restore_like((-$gp)->sever, $a));
        });
    }
    if ($op eq 'relu') {
        my $out = $a->relu;
        return ($out, sub {
            my ($g) = @_;
            my $gp   = _to_pdl_float_safe($g);
            my $ap   = _to_pdl_float_safe($a);
            my $mask = ($ap > 0);
            return (_restore_like(($gp * $mask)->sever, $a));
        });
    }
    if ($op eq 'sigmoid') {
        my $out = $a->sigmoid;
        return ($out, sub {
            my ($g) = @_;
            my $gp = _to_pdl_float_safe($g);
            my $op = _to_pdl_float_safe($out);
            return (_restore_like(($gp * $op * (1.0 - $op))->sever, $a));
        });
    }
    if ($op eq 'gelu') {
        return ($a->gelu, undef);
    }
    if ($op eq 'silu') {
        my $out = $a->silu;
        return ($out, sub {
            my ($g) = @_;
            my $gp    = _to_pdl_float_safe($g);
            my $xp    = _to_pdl_float_safe($a)->float;
            my $sig   = 1.0 / (1.0 + exp(-$xp));
            my $dsilu = $sig * (1.0 + $xp * (1.0 - $sig));
            return (_restore_like(($gp * $dsilu)->sever, $a));
        });
    }
    croak "Unsupported unary op '$op'";
}

sub matmul {
    my ($class, $a, $b) = @_;
    my @sa = $a->shape;
    my @sb = $b->shape;
    croak 'matmul requires 2-D ndarrays' unless @sa == 2 && @sb == 2;
    my $out = $a->matmul($b);
    return ($out, sub {
        my ($g) = @_;
        my $gp = _to_pdl_float_safe($g);
        my $ap = _to_pdl_float_safe($a);
        my $bp = _to_pdl_float_safe($b);
        my $ga = ($gp x $bp->transpose)->sever;
        my $gb = ($ap->transpose x $gp)->sever;
        return (_restore_like($ga, $a), _restore_like($gb, $b));
    });
}

sub transpose {
    my ($class, $a) = @_;
    my @s = $a->shape;
    croak 'transpose requires 2-D ndarray' unless @s == 2;
    my $nd  = scalar @s;
    my $out = $a->transpose($nd - 1, $nd - 2);
    return ($out, sub {
        my ($g) = @_;
        my @gs  = $g->shape;
        my $gnd = scalar @gs;
        return ($g->transpose($gnd - 1, $gnd - 2));
    });
}

sub reshape {
    my ($class, $a, $dims) = @_;
    my @orig = $a->shape;
    my $out  = $a->reshape($dims);
    return ($out, sub {
        my ($g) = @_;
        return ($g->reshape(\@orig));
    });
}

sub reduce {
    my ($class, $op, $a) = @_;
    if ($op eq 'sum') {
        my $out = $a->sum;
        return ($out, sub {
            my ($g) = @_;
            my $gp   = _to_pdl_float_safe($g);
            my @s    = $a->shape;
            my $ones = @s ? PDL->ones($gp->type, @s) : PDL->ones($gp->type);
            return (_restore_like(($ones * $gp)->sever, $a));
        });
    }
    if ($op eq 'mean') {
        my $out = $a->mean;
        my $n   = $a->nelem || 1;
        return ($out, sub {
            my ($g) = @_;
            my $gp   = _to_pdl_float_safe($g);
            my @s    = $a->shape;
            my $ones = @s ? PDL->ones($gp->type, @s) : PDL->ones($gp->type);
            return (_restore_like(($ones * ($gp / $n))->sever, $a));
        });
    }
    if ($op eq 'max') { return ($a->max, undef); }
    if ($op eq 'min') { return ($a->min, undef); }
    croak "Unsupported reduction '$op'";
}

sub argmax {
    my ($class, $a) = @_;
    return _to_pdl_float_safe($a)->flat->maximum_ind->sclr;
}

sub softmax {
    my ($class, $a, $dim) = @_;
    $dim //= 0;
    return ($a->softmax($dim), undef);
}

sub layer_norm {
    my ($class, $a, $eps) = @_;
    $eps //= 1e-5;
    return ($a->layer_norm($eps), undef);
}

1;

__END__

=head1 NAME

PDL::ML::NDArray::Backend::LibTorch - LibTorch backend adapter for PDL::ML::NDArray

=head1 DESCRIPTION

Fills the C<libtorch> backend slot of L<PDL::ML::NDArray>, delegating
ndarray storage, device placement, and forward operations to
L<PDL::ML::Engine::LibTorch::Tensor>. L<PDL::ML::NDArray> knows the name of
this class and loads it when needed.

Forward operations execute via LibTorch; reverse-mode autograd closures
returned to L<PDL::ML::NDArray> compute gradients in PDL and restore the
original device and dtype, so L<PDL::ML::NDArray> remains the sole autograd
tape owner.

Requires C<LibTorch E<gt>= 2.1> for C<fp8_e4m3>.

=head1 METHODS

L<PDL::ML::NDArray> calls these class methods. A handle, written C<$h> below,
is a L<PDL::ML::Engine::LibTorch::Tensor>. Dimensions are in PDL order.

L</binop>, L</unary>, L</matmul>, L</transpose>, L</reshape>, L</reduce>,
L</softmax>, and L</layer_norm> return a pair: the new handle, and a code
reference for the backward pass (or C<undef> if the operation has no gradient
here).

=head2 name

=for ref

Name of the backend, C<libtorch>.

=for usage

    my $name = PDL::ML::NDArray::Backend::LibTorch->name;

=head2 is_available

=for ref

Tell whether the backend can be used. Always 1.

=for usage

    my $flag = PDL::ML::NDArray::Backend::LibTorch->is_available;

If LibTorch is missing, loading this module fails instead.

=head2 supports_device

=for ref

Tell whether the backend accepts a device name.

=for usage

    my $flag = PDL::ML::NDArray::Backend::LibTorch->supports_device('cuda');

Returns 1 for C<cpu>, C<cuda>, C<cuda:N>, C<mps>, C<rocm>, C<rocm:N>, and
C<undef>, and 0 for others. It checks only the name, not whether the device is
present. LibTorch itself has no device called C<rocm>, so L</from_pdl> dies for
it. ROCm builds of LibTorch use the name C<cuda>.

=head2 from_pdl

=for ref

Make a handle from a copy of a PDL ndarray.

=for usage

    my $h = PDL::ML::NDArray::Backend::LibTorch->from_pdl($pdl,
        device => 'cpu',
    );

C<requires_grad> is always forced to 0 because L<PDL::ML::NDArray> owns the
autograd tape. See L<PDL::ML::Engine::LibTorch::Tensor/from_pdl> for types
and errors.

=head2 to_pdl

=for ref

Copy a handle into a PDL ndarray in host memory.

=for usage

    my $pdl = PDL::ML::NDArray::Backend::LibTorch->to_pdl($h);

=head2 shape

=for ref

Dimensions of a handle as a flat list.

=for usage

    my @dims = PDL::ML::NDArray::Backend::LibTorch->shape($h);

=head2 dtype

=for ref

Name of the element type, such as C<float>.

=for usage

    my $dtype = PDL::ML::NDArray::Backend::LibTorch->dtype($h);

See L<PDL::ML::Engine::LibTorch::Tensor/dtype> for the names.

=head2 nelem

=for ref

Number of elements.

=for usage

    my $n = PDL::ML::NDArray::Backend::LibTorch->nelem($h);

=head2 ones_like

=for ref

Make a handle of ones with the same shape, dtype, and device.

=for usage

    my $ones = PDL::ML::NDArray::Backend::LibTorch->ones_like($h);

Handles both N-D and 0-D scalar handles, preserving exact LibTorch dtypes.

=head2 data_ptr

=for ref

Address of the first element, as an integer.

=for usage

    my $address = PDL::ML::NDArray::Backend::LibTorch->data_ptr($h);

For a handle on a GPU this is not a host address.

=head2 clone

=for ref

Copy a handle, without its autograd history.

=for usage

    my $copy = PDL::ML::NDArray::Backend::LibTorch->clone($h);

=head2 binop

=for ref

Elementwise arithmetic on two handles.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->binop('add', $h1, $h2);

The operation is C<add>, C<sub>, C<mul>, or C<div>. Broadcasted upstream
gradients are summed back to each input's shape in the backward closure. Dies
for any other operation.

=head2 unary

=for ref

Elementwise function of one handle.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->unary('relu', $h);

The operation is C<neg>, C<relu>, C<sigmoid>, C<gelu>, or C<silu>. C<gelu>
returns C<undef> for its backward closure. Dies for any other operation.

=head2 matmul

=for ref

Matrix product of two 2-D handles.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->matmul($h1, $h2);

Dies unless both handles have two dimensions.

=head2 transpose

=for ref

Swap the two dimensions of a 2-D handle.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->transpose($h);

Dies unless the handle has two dimensions.

=head2 reshape

=for ref

Reshape a handle to new dimensions in PDL order.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->reshape($h, [6, 2]);

=head2 reduce

=for ref

Reduce all elements of a handle to a 0-D scalar.

=for usage

    my ($out, $backward) =
        PDL::ML::NDArray::Backend::LibTorch->reduce('sum', $h);

The operation is C<sum>, C<mean>, C<max>, or C<min>. C<max> and C<min> return
C<undef> for their backward closure. Dies for any other operation.

=head2 argmax

=for ref

Index of the largest element in the flattened handle (PDL order), as a Perl
number.

=for usage

    my $index = PDL::ML::NDArray::Backend::LibTorch->argmax($h);

=head2 softmax

=for ref

Softmax along one PDL dimension.

=for usage

    my ($out) = PDL::ML::NDArray::Backend::LibTorch->softmax($h, $dim);

C<$dim> defaults to 0; negative values count from the last dimension. Returns
C<undef> for its backward closure.

=head2 layer_norm

=for ref

Normalize to mean 0 and variance 1 along PDL dimension 0.

=for usage

    my ($out) = PDL::ML::NDArray::Backend::LibTorch->layer_norm($h, $eps);

C<$eps> defaults to C<1e-5>. Returns C<undef> for its backward closure.

=head1 AUTHOR

C.J. Collier <cjac@google.com>

=head1 LICENSE

Same terms as Perl itself.

=cut
