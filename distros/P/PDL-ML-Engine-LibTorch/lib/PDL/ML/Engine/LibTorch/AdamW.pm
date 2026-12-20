package PDL::ML::Engine::LibTorch::AdamW;

use 5.016;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use PDL::ML::Engine::LibTorch ();
use PDL::ML::Engine::LibTorch::Tensor ();

our $VERSION = '0.016';

sub new {
    my ($class, %opts) = @_;
    my $params = $opts{params};
    croak 'params => \@tensors is required'
        unless ref($params) eq 'ARRAY' && @$params;

    my @ptrs;
    for my $p (@$params) {
        croak 'Every entry in params must be a PDL::ML::Engine::LibTorch::Tensor'
            unless blessed($p) && $p->isa('PDL::ML::Engine::LibTorch::Tensor');
        push @ptrs, $p->_ptr;
    }

    my $lr           = $opts{lr}           // 1e-3;
    my $betas        = $opts{betas}        // [ 0.9, 0.999 ];
    my $eps          = $opts{eps}          // 1e-8;
    my $weight_decay = $opts{weight_decay} // 0.01;

    my $ptr = PDL::ML::Engine::LibTorch::_xs_adamw_new(
        \@ptrs, $lr, $betas->[0], $betas->[1], $eps, $weight_decay
    );
    return bless {
        _ptr    => $ptr,
        _params => [ @$params ],
    }, $class;
}

sub step {
    my ($self) = @_;
    croak 'PDL::ML::Engine::LibTorch::AdamW: handle is closed' unless $self->{_ptr};
    PDL::ML::Engine::LibTorch::_xs_adamw_step($self->{_ptr});
    return $self;
}

sub zero_grad {
    my ($self) = @_;
    PDL::ML::Engine::LibTorch::_xs_adamw_zero_grad($self->{_ptr}) if $self->{_ptr};
    return $self;
}

sub DESTROY {
    my ($self) = @_;
    PDL::ML::Engine::LibTorch::_xs_adamw_free($self->{_ptr}) if $self->{_ptr};
    $self->{_ptr} = 0;
}

sub CLONE_SKIP { 1 }

1;

__END__

=head1 NAME

PDL::ML::Engine::LibTorch::AdamW - LibTorch C++ torch::optim::AdamW optimizer for PDL

=head1 SYNOPSIS

  use PDL::ML::Engine::LibTorch::AdamW;

  my $opt = PDL::ML::Engine::LibTorch::AdamW->new(
      params       => [ $w, $b ],
      lr           => 1e-2,
      weight_decay => 0.01,
  );
  $opt->zero_grad;
  $loss->backward;
  $opt->step;

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Google LLC. Same terms as Perl itself.

=cut
