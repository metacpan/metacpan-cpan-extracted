package PDL::ML::Quantize::Calibrator;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use PDL::LiteF;

our $VERSION = '0.017';

=head1 NAME

PDL::ML::Quantize::Calibrator - O(1)-memory streaming activation observer for AWQ and NVFP4

=head1 DESCRIPTION

Accumulates per-ndarray C<amax> (for NVFP4/FP8 static scaling) and
per-channel C<mean(|x|)> (for AWQ/SmoothQuant) in constant memory per
layer, enabling layer-by-layer calibration of 100B+ parameter models.

=head1 FUNCTIONS

=head2 new

=for ref

C<new> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=head2 observe

=for ref

C<observe> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=head2 amax

=for ref

C<amax> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=head2 channel_mean_abs

=for ref

C<channel_mean_abs> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=head2 layers

=for ref

C<layers> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=head2 reset

=for ref

C<reset> in L<PDL::ML::Quantize::Calibrator> (O(1)-memory streaming activation observer for AWQ and NVFP4).

=cut

sub new {
    my ($class, %args) = @_;
    return bless {
        layers => {},
    }, $class;
}

# Observe an activation ndarray of shape (C) or (C, N, ...)
sub observe {
    my ($self, $layer, $ndarray) = @_;
    croak 'layer name required' unless defined $layer && length $layer;
    croak 'PDL ndarray required' unless defined $ndarray && ref($ndarray) && $ndarray->isa('PDL');

    my $abs = abs($ndarray->float);
    my $cur_amax = $abs->max->sclr;

    # Compute per-channel sum(|x|) and element count along all non-channel dims
    my ($ch_sum, $n_samples);
    if ($abs->ndims == 1) {
        $ch_sum    = $abs->double;
        $n_samples = 1;
    } else {
        my ($c, @rest) = $abs->dims;
        my $n = 1;
        $n *= $_ for @rest;
        my $flat = $abs->reshape($c, $n);
        $ch_sum    = $flat->transpose->sumover->double;
        $n_samples = $n;
    }

    my $st = $self->{layers}{$layer};
    if (!$st) {
        $self->{layers}{$layer} = {
            amax   => $cur_amax,
            ch_sum => $ch_sum,
            count  => $n_samples,
        };
    } else {
        $st->{amax} = $cur_amax if $cur_amax > $st->{amax};
        $st->{ch_sum} += $ch_sum;
        $st->{count}  += $n_samples;
    }
    return $self;
}

sub amax {
    my ($self, $layer) = @_;
    my $st = $self->{layers}{$layer} or croak "No observations for layer '$layer'";
    return $st->{amax};
}

sub channel_mean_abs {
    my ($self, $layer) = @_;
    my $st = $self->{layers}{$layer} or croak "No observations for layer '$layer'";
    return ($st->{ch_sum} / ($st->{count} || 1))->float;
}

sub layers {
    my ($self) = @_;
    return sort keys %{ $self->{layers} };
}

sub reset {
    my ($self, $layer) = @_;
    if (defined $layer) {
        delete $self->{layers}{$layer};
    } else {
        $self->{layers} = {};
    }
    return 1;
}

1;
