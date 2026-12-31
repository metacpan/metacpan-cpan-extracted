package PDL::ML::Engine::LibTorch::LoRA;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::ML::Engine::LibTorch::Tensor ();

our $VERSION = '0.018';

sub new {
    my ($class, %opts) = @_;
    my $w = $opts{weight};
    croak 'weight => $tensor_or_pdl is required' unless defined $w;

    my $device = $opts{device} // 'cpu';
    if (blessed($w) && $w->isa('PDL')) {
        $w = PDL::ML::Engine::LibTorch::Tensor->from_pdl(
            $w, device => $device, requires_grad => 0
        );
    } elsif (blessed($w) && $w->isa('PDL::ML::Engine::LibTorch::Tensor')) {
        $w = $w->detach;
        $device = $w->device;
    } else {
        croak 'weight must be a PDL ndarray or PDL::ML::Engine::LibTorch::Tensor';
    }

    my @s = $w->shape;
    croak 'LoRA weight must be 2-D (in_features, out_features)' unless @s == 2;
    my ($out_dim, $in_dim) = @s;    # PDL dims: (cols=out_dim, rows=in_dim) -> Torch [in_dim, out_dim]

    my $rank  = $opts{rank}  // 4;
    my $alpha = $opts{alpha} // ($rank * 2.0);
    croak 'rank must be a positive integer' unless $rank && $rank > 0;

    my $dtype = $w->dtype;
    my $scale = $alpha / $rank;

    # A: PDL shape (rank, in_dim) -> Torch [in_dim, rank]
    # B: PDL shape (out_dim, rank) -> Torch [rank, out_dim]
    my $A = (PDL::ML::Engine::LibTorch::Tensor->randn(
        [ $rank, $in_dim ], dtype => $dtype, device => $device
    ) * (1.0 / sqrt($in_dim)))->detach->requires_grad(1);

    my $B = PDL::ML::Engine::LibTorch::Tensor->zeros(
        [ $out_dim, $rank ], dtype => $dtype, device => $device, requires_grad => 1
    );

    return bless {
        weight => $w,
        A      => $A,
        B      => $B,
        rank   => $rank,
        alpha  => $alpha,
        scale  => $scale,
    }, $class;
}

sub weight     { $_[0]->{weight} }
sub lora_A     { $_[0]->{A} }
sub lora_B     { $_[0]->{B} }
sub rank       { $_[0]->{rank} }
sub alpha      { $_[0]->{alpha} }
sub scale      { $_[0]->{scale} }
sub parameters { return [ $_[0]->{A}, $_[0]->{B} ] }

sub forward {
    my ($self, $x) = @_;
    my $base = $x->matmul($self->{weight});
    my $delta = $x->matmul($self->{A})->matmul($self->{B}) * $self->{scale};
    return $base + $delta;
}

sub merge {
    my ($self) = @_;
    my $delta = $self->{A}->matmul($self->{B}) * $self->{scale};
    return ($self->{weight} + $delta)->detach;
}

sub state_dict {
    my ($self) = @_;
    return {
        lora_A => $self->{A}->to_pdl,
        lora_B => $self->{B}->to_pdl,
    };
}

sub load_state_dict {
    my ($self, $sd, %opts) = @_;
    croak 'state_dict hashref required' unless ref($sd) eq 'HASH';
    my $strict = exists $opts{strict} ? $opts{strict} : 1;
    my @expected = qw(lora_A lora_B);
    if ($strict) {
        for my $k (@expected) {
            croak "missing required key '$k' in LoRA state_dict" unless exists $sd->{$k};
        }
        my %ok = map { $_ => 1 } @expected;
        for my $k (sort keys %$sd) {
            croak "unexpected key '$k' in LoRA state_dict" unless $ok{$k};
        }
    }
    my $device = $self->{weight}->device;
    if (exists $sd->{lora_A}) {
        $self->{A} = PDL::ML::Engine::LibTorch::Tensor->from_pdl(
            $sd->{lora_A}, device => $device, requires_grad => 1
        );
    }
    if (exists $sd->{lora_B}) {
        $self->{B} = PDL::ML::Engine::LibTorch::Tensor->from_pdl(
            $sd->{lora_B}, device => $device, requires_grad => 1
        );
    }
    return $self;
}

sub save {
    my ($self, $path) = @_;
    croak 'checkpoint path required' unless defined $path && length $path;
    require PDL::IO::Safetensors;
    my $meta = {
        format => 'pdl-ml-lora-v1',
        rank   => '' . $self->{rank},
        alpha  => '' . $self->{alpha},
    };
    PDL::IO::Safetensors::wsafetensors($path, $self->state_dict, $meta);
    return $path;
}

sub load {
    my ($class, $path, %opts) = @_;
    croak 'PDL::ML::Engine::LibTorch::LoRA->load requires class invocant'
        unless defined $class && !ref($class);
    croak 'checkpoint path required' unless defined $path && length $path;
    croak 'weight => $ndarray is required' unless defined $opts{weight};
    require PDL::IO::Safetensors;
    my ($sd, $meta) = PDL::IO::Safetensors::rsafetensors($path);
    my $legacy = $opts{legacy} ? 1 : 0;
    if (!$legacy && ($meta->{format} // '') ne 'pdl-ml-lora-v1') {
        croak 'missing or unsupported LoRA checkpoint format header (pass legacy => 1 for unversioned files)';
    }
    my $rank  = $meta->{rank}  // $opts{rank}  // 4;
    my $alpha = $meta->{alpha} // $opts{alpha} // ($rank * 2.0);
    my $lora = $class->new(
        weight => $opts{weight},
        rank   => $rank,
        alpha  => $alpha,
        device => $opts{device} // 'cpu',
    );
    return $lora->load_state_dict($sd, strict => 1);
}

1;

__END__

=head1 NAME

PDL::ML::Engine::LibTorch::LoRA - Low-Rank Adaptation (LoRA) trainable layer on LibTorch tensors

=head1 SYNOPSIS

  use PDL::ML::Engine::LibTorch::LoRA;
  use PDL::ML::Engine::LibTorch::AdamW;

  my $lora = PDL::ML::Engine::LibTorch::LoRA->new(
      weight => $base_weight_pdl,
      rank   => 4,
      alpha  => 8.0,
  );
  my $opt = PDL::ML::Engine::LibTorch::AdamW->new(
      params => $lora->parameters,
      lr     => 1e-2,
  );

  my $pred = $lora->forward($x);
  my $loss = $pred->mse_loss($y);
  $opt->zero_grad;
  $loss->backward;
  $opt->step;

  # Save adapter weights via PDL::IO::Safetensors
  my $sd = $lora->state_dict;

=head1 METHODS

Dimensions are in PDL order. The tensors are
L<PDL::ML::Engine::LibTorch::Tensor> objects.

=head2 new

=for ref

Make a LoRA layer around a frozen weight matrix.

=for usage

    my $lora = PDL::ML::Engine::LibTorch::LoRA->new(
        weight => $weight,
        rank   => 4,
        alpha  => 8.0,
        device => 'cpu',
    );

C<weight> is required. It is a PDL ndarray or a tensor with the dimensions
(outputs, inputs), and is copied. C<rank> is 4 by default, and C<alpha> is twice
the rank. C<device> is C<cpu> by default, and is ignored if the weight is a
tensor, which stays on its own device.

Matrix A starts with random values, and matrix B with zeros, so a new layer
gives the same output as the weight alone. Both have the type of the weight,
which must be a floating-point type.

Dies if the weight is missing, of another class, or not two-dimensional, or if
the rank is not positive.

=head2 forward

=for ref

Apply the layer to a batch of input.

=for usage

    my $y = $lora->forward($x);

C<$x> is a tensor with the dimensions (inputs, batch), on the device and of the
type of the weight. The result has the dimensions (outputs, batch). It is
C<x W + scale * x A B>, and records gradients for A and B.

=head2 parameters

=for ref

The trainable tensors, for an optimizer.

=for usage

    my $params = $lora->parameters;

Returns a reference to an array of L</lora_A> and L</lora_B>.

=head2 weight

=for ref

The frozen weight, as a tensor.

=for usage

    my $weight = $lora->weight;

=head2 lora_A

=for ref

Matrix A, a tensor with the dimensions (rank, inputs).

=for usage

    my $A = $lora->lora_A;

=head2 lora_B

=for ref

Matrix B, a tensor with the dimensions (outputs, rank).

=for usage

    my $B = $lora->lora_B;

=head2 rank

=for ref

Rank of the adapter.

=for usage

    my $rank = $lora->rank;

=head2 alpha

=for ref

The C<alpha> value that the layer was made with.

=for usage

    my $alpha = $lora->alpha;

=head2 scale

=for ref

Factor on the output of the adapter, C<alpha / rank>.

=for usage

    my $scale = $lora->scale;

=head2 merge

=for ref

Add the adapter to the weight.

=for usage

    my $merged = $lora->merge;

Returns C<W + scale * A B> as a new tensor without gradients. The layer is not
changed.

=head2 state_dict

=for ref

Copy the adapter matrices into PDL ndarrays.

=for usage

    my $state = $lora->state_dict;

Returns a hash reference with the keys C<lora_A> and C<lora_B>. The weight,
rank, and alpha are not included. Matrices of type C<f16> or C<bf16> come back as raw
bits in C<ushort>, which L</load_state_dict> does not convert back.

=head2 load_state_dict

=for ref

Replace the adapter matrices.

=for usage

    $lora->load_state_dict($state, strict => 1);

Takes a hash reference like the one from L</state_dict>. By default it dies if
a key is missing or unknown. With C<< strict => 0 >>, a missing matrix is left
as it is and unknown keys are ignored. The dimensions and types are not checked.
Returns the layer.

The matrices become new tensors, so make a new optimizer afterwards. An older
one still updates the old tensors.

=head2 save

=for ref

Write the adapter to a Safetensors file.

=for usage

    $lora->save('adapter.safetensors');

Writes the matrices, with the rank, alpha, and format name C<pdl-ml-lora-v1> as
metadata. The weight is not saved. Returns the path. Needs
L<PDL::IO::Safetensors>. Dies if no path is given.

=head2 load

=for ref

Make a layer from a file written by L</save>.

=for usage

    my $lora = PDL::ML::Engine::LibTorch::LoRA->load(
        'adapter.safetensors',
        weight => $weight,
        device => 'cpu',
    );

C<weight> is required, and must be the weight that the adapter was trained
with. C<weight> and C<device> are as for L</new>. Needs L<PDL::IO::Safetensors>.

Dies if the file does not have the format name that L</save> writes, unless
C<< legacy => 1 >> is given. The rank and alpha come from the file. The options
C<rank> and C<alpha> are used only if the file does not have them, and
otherwise the defaults of L</new> apply.

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
