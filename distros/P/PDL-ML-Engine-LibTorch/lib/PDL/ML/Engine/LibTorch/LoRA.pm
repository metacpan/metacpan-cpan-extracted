package PDL::ML::Engine::LibTorch::LoRA;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::ML::Engine::LibTorch::Tensor ();

our $VERSION = '0.016';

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

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
