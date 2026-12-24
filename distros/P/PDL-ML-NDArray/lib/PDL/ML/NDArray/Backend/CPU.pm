package PDL::ML::NDArray::Backend::CPU;

use 5.016;
use strict;
use warnings;
use constant GELU_SQRT_2_OVER_PI => sqrt(2.0 / 3.14159265358979323846);
use Carp qw(croak);
use PDL::Lite;

our $VERSION = '0.002';

sub name            { 'cpu' }
sub is_available    { 1 }
sub supports_device { $_[1] eq 'cpu' }

sub from_pdl {
    my ($class, $pdl, %opts) = @_;
    return $pdl->copy->sever;
}

sub to_pdl    { $_[1]->copy->sever }
sub clone     { $_[1]->copy->sever }
sub shape     { $_[1]->dims }
sub dtype     { $_[1]->type->ioname }
sub nelem     { $_[1]->nelem }
sub ones_like { PDL->ones($_[1]->type, $_[1]->dims) }

sub data_ptr {
    my ($class, $h) = @_;
    $h->make_physical;
    return $h->address_data;
}

# Reduce broadcasted gradient back to target shape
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
        my $out = ($a + $b)->sever;
        return ($out, sub {
            my ($g) = @_;
            return (_unbroadcast($g, $a), _unbroadcast($g, $b));
        });
    }
    if ($op eq 'sub') {
        my $out = ($a - $b)->sever;
        return ($out, sub {
            my ($g) = @_;
            return (_unbroadcast($g, $a), _unbroadcast(-$g, $b));
        });
    }
    if ($op eq 'mul') {
        my $out = ($a * $b)->sever;
        return ($out, sub {
            my ($g) = @_;
            return (_unbroadcast($g * $b, $a), _unbroadcast($g * $a, $b));
        });
    }
    if ($op eq 'div') {
        my $out = ($a / $b)->sever;
        return ($out, sub {
            my ($g) = @_;
            return (_unbroadcast($g / $b, $a), _unbroadcast(-$g * $a / ($b * $b), $b));
        });
    }
    croak "Unsupported binary op '$op'";
}

sub unary {
    my ($class, $op, $a) = @_;
    if ($op eq 'neg') {
        return ((-$a)->sever, sub { return ((-$_[0])->sever) });
    }
    if ($op eq 'relu') {
        my $mask = ($a > 0);
        my $out  = ($a * $mask)->sever;
        return ($out, sub { return (($_[0] * $mask)->sever) });
    }
    if ($op eq 'sigmoid') {
        my $out = (1.0 / (1.0 + exp(-$a->float)))->sever;
        return ($out, sub { return (($_[0] * $out * (1.0 - $out))->sever) });
    }
    if ($op eq 'gelu') {
        my $x = $a->float;
        my $u = GELU_SQRT_2_OVER_PI * ($x + 0.044715 * ($x ** 3));
        my $t = (exp(2.0 * $u) - 1.0) / (exp(2.0 * $u) + 1.0);
        my $out = (0.5 * $x * (1.0 + $t))->sever;
        return ($out, undef);
    }
    if ($op eq 'silu') {
        my $x   = $a->float;
        my $sig = 1.0 / (1.0 + exp(-$x));
        my $out = ($x * $sig)->sever;
        return ($out, sub {
            my ($g) = @_;
            my $dsilu = $sig * (1.0 + $x * (1.0 - $sig));
            return (($g * $dsilu)->sever);
        });
    }
    croak "Unsupported unary op '$op'";
}

sub matmul {
    my ($class, $a, $b) = @_;
    croak 'matmul requires 2-D ndarrays' unless $a->ndims == 2 && $b->ndims == 2;
    my $out = ($a x $b)->sever;
    return ($out, sub {
        my ($g) = @_;
        my $ga = ($g x $b->transpose)->sever;
        my $gb = ($a->transpose x $g)->sever;
        return ($ga, $gb);
    });
}

sub transpose {
    my ($class, $a) = @_;
    croak 'transpose requires 2-D ndarray' unless $a->ndims == 2;
    return ($a->transpose->sever, sub { return ($_[0]->transpose->sever) });
}

sub reshape {
    my ($class, $a, $dims) = @_;
    my @orig = $a->dims;
    return ($a->copy->reshape(@$dims)->sever, sub { return ($_[0]->copy->reshape(@orig)->sever) });
}

sub reduce {
    my ($class, $op, $a) = @_;
    if ($op eq 'sum') {
        return ($a->sum->sever, sub {
            my ($g) = @_;
            return ((PDL->ones($a->type, $a->dims) * $g)->sever);
        });
    }
    if ($op eq 'mean') {
        my $n = $a->nelem || 1;
        return ($a->avg->sever, sub {
            my ($g) = @_;
            return ((PDL->ones($a->type, $a->dims) * ($g / $n))->sever);
        });
    }
    if ($op eq 'max') { return ($a->max->sever, undef); }
    if ($op eq 'min') { return ($a->min->sever, undef); }
    croak "Unsupported reduction '$op'";
}

sub argmax {
    my ($class, $a) = @_;
    return $a->flat->maximum_ind->sclr;
}

sub softmax {
    my ($class, $a, $dim) = @_;
    my $nd = $a->ndims;
    $dim += $nd if $dim < 0;
    croak "softmax dim $dim out of range for $nd-D ndarray" if $dim < 0 || $dim >= $nd;
    my $moved = ($dim == 0) ? $a->float : $a->float->mv($dim, 0);
    my $m     = $moved->maximum->dummy(0, 1);
    my $ex    = exp($moved - $m);
    my $sm    = $ex / $ex->sumover->dummy(0, 1);
    my $out   = ($dim == 0) ? $sm->sever : $sm->mv(0, $dim)->sever;
    return ($out, undef);
}

sub layer_norm {
    my ($class, $a, $eps) = @_;
    my $x    = $a->float;
    my $mean = $x->average->dummy(0, 1);
    my $diff = $x - $mean;
    my $var  = ($diff * $diff)->average->dummy(0, 1);
    my $out  = ($diff / sqrt($var + $eps))->sever;
    return ($out, undef);
}

1;

__END__

=head1 NAME

PDL::ML::NDArray::Backend::CPU - Pure-PDL CPU backend with reverse-mode autograd

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
