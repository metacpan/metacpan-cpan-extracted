package PDL::ML::Engine::LibTorch::Trainer;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use JSON::PP qw(decode_json encode_json);
use Scalar::Util qw(blessed);
use PDL::LiteF;
use PDL::ML::Engine::LibTorch ();
use PDL::ML::Engine::LibTorch::Tensor ();
use PDL::ML::Engine::LibTorch::AdamW ();
use PDL::ML::Train qw(train_loop);

our $VERSION = '0.019';

sub CLONE_SKIP { return 1; }

sub engine_name {
    return 'libtorch';
}

sub backend_version {
    return PDL::ML::Engine::LibTorch->backend_version;
}

sub _xorshift32 {
    my ($state_ref) = @_;
    my $x = ${$state_ref} & 0xFFFFFFFF;
    $x = 0x6D2B79F5 if $x == 0;
    $x ^= ($x << 13) & 0xFFFFFFFF;
    $x ^= ($x >> 17) & 0xFFFFFFFF;
    $x ^= ($x << 5)  & 0xFFFFFFFF;
    ${$state_ref} = $x;
    return ($x / 4294967296.0);
}

sub new {
    my ($class, %opts) = @_;
    my $loss = $opts{loss} // 'mse';
    croak "Unsupported loss '$loss' (only 'mse' is supported)"
        unless $loss eq 'mse';
    croak 'lora_rank is not yet implemented in PDL::ML::Engine::LibTorch::Trainer'
        if defined $opts{lora_rank};
    my $batch_size = $opts{batch_size} // 32;
    croak 'batch_size must be a positive integer'
        unless $batch_size =~ /\A[1-9]\d*\z/x;

    return bless {
        in_features      => $opts{in_features},
        out_features     => $opts{out_features},
        lr               => ($opts{lr}     // 1e-2),
        epochs           => ($opts{epochs} // 20),
        batch_size       => int($batch_size),
        loss             => $loss,
        device           => ($opts{device} // 'cpu'),
        _explicit_device => (defined $opts{device} ? 1 : 0),
        seed             => $opts{seed},
        _fitted          => 0,
        _W               => undef,
        _b               => undef,
        _opt             => undef,
    }, $class;
}

sub _init_params {
    my ($self, $X, $y) = @_;
    my $d_in  = $self->{in_features}  // ($X->ndims >= 2 ? $X->dim(0) : 1);
    my $d_out = $self->{out_features} // ($y->ndims >= 2 ? $y->dim(0) : 1);
    $self->{in_features}  = $d_in;
    $self->{out_features} = $d_out;

    my $seed = defined($self->{seed}) ? int($self->{seed}) : 42;
    my @w_vals;
    for (1 .. ($d_in * $d_out)) {
        push @w_vals, (_xorshift32(\$seed) - 0.5) * 0.1;
    }
    my $w_pdl = float(\@w_vals)->reshape($d_out, $d_in)->sever;
    my $b_pdl = zeroes(float, $d_out);

    $self->{_W} = PDL::ML::Engine::LibTorch::Tensor->from_pdl($w_pdl, device => $self->{device}, requires_grad => 1);
    $self->{_b} = PDL::ML::Engine::LibTorch::Tensor->from_pdl($b_pdl, device => $self->{device}, requires_grad => 1);
    $self->{_opt} = PDL::ML::Engine::LibTorch::AdamW->new(
        params => [ $self->{_W}, $self->{_b} ],
        lr     => $self->{lr},
    );
    return;
}

sub _as_2d_row_major {
    my ($pdl) = @_;
    my $f = $pdl->float;
    if ($f->ndims == 1) {
        return $f->dummy(0, 1)->sever;
    }
    # PDL (n_features, n_samples) maps directly to Torch (n_samples, n_features) in from_pdl()
    return $f->sever;
}

sub _check_no_bad {
    my ($pdl, $name) = @_;
    if (blessed($pdl) && $pdl->isa('PDL') && $pdl->badflag) {
        $pdl->check_badflag;
        croak "$name contains BAD values (clean with setbadtonan/setbadtoval before training)"
            if $pdl->badflag;
    }
    return;
}

sub _forward_tensor {
    my ($self, $X) = @_;
    _check_no_bad($X, 'X');
    my $X_t = PDL::ML::Engine::LibTorch::Tensor->from_pdl(_as_2d_row_major($X), device => $self->{device});
    return $X_t->matmul($self->{_W}) + $self->{_b};
}

sub _target_tensor {
    my ($self, $y) = @_;
    _check_no_bad($y, 'y');
    my $f = $y->float;
    if ($f->ndims == 1) {
        $f = $f->dummy(0, 1)->sever;
    }
    else {
        $f = $f->sever;
    }
    return PDL::ML::Engine::LibTorch::Tensor->from_pdl($f, device => $self->{device});
}

sub set_lr {
    my ($self, $lr) = @_;
    $self->{lr} = $lr;
    $self->{_opt}->set_lr($lr) if defined $self->{_opt};
    return $self;
}

sub train_step {
    my ($self, $X, $y) = @_;
    $self->_init_params($X, $y) unless defined $self->{_W};
    $self->{_opt}->zero_grad;
    my $pred = $self->_forward_tensor($X);
    my $tgt  = $self->_target_tensor($y);
    my $loss = $pred->mse_loss($tgt);
    $loss->backward;
    $self->{_opt}->step;
    $self->{_fitted} = 1;
    return $loss->detach->to_pdl->sclr;
}

sub eval_step {
    my ($self, $X, $y) = @_;
    croak 'Trainer must be fitted or initialized before eval_step()'
        unless defined $self->{_W};
    my $pred = $self->_forward_tensor($X)->detach;
    my $tgt  = $self->_target_tensor($y);
    return $pred->mse_loss($tgt)->detach->to_pdl->sclr;
}

sub predict {
    my ($self, $X) = @_;
    croak 'predict() called before fit() or train_step()'
        unless $self->{_fitted} && defined $self->{_W};
    my $out = $self->_forward_tensor($X)->detach->to_pdl;
    if ($self->{out_features} == 1) {
        return $out->reshape($out->nelem)->sever;
    }
    return $out->sever;
}

sub fit {
    my ($self, $X, $y) = @_;
    # Fresh per-fit state so PDL::ML::Tune CV folds never leak state
    $self->{_W}      = undef;
    $self->{_b}      = undef;
    $self->{_opt}    = undef;
    $self->{_fitted} = 0;

    my $n_samples = $X->ndims >= 2 ? $X->dim(-1) : $X->nelem;
    my $bs = $self->{batch_size};
    my @batches;
    if ($bs >= $n_samples) {
        @batches = ( [ $X, $y ] );
    }
    else {
        for (my $start = 0; $start < $n_samples; $start += $bs) {
            my $end = $start + $bs - 1;
            $end = $n_samples - 1 if $end >= $n_samples;
            my $Xb = $X->ndims >= 2 ? $X->slice(':', "$start:$end")->sever : $X->slice("$start:$end")->sever;
            my $yb = $y->ndims >= 2 ? $y->slice(':', "$start:$end")->sever : $y->slice("$start:$end")->sever;
            push @batches, [ $Xb, $yb ];
        }
    }

    train_loop(
        trainer    => $self,
        train_data => \@batches,
        epochs     => $self->{epochs},
    );
    return $self;
}

sub save_checkpoint {
    my ($self, $path) = @_;
    croak 'save_checkpoint() called before fit() or train_step()'
        unless $self->{_fitted} && defined $self->{_W};
    my $payload = {
        version      => $VERSION,
        in_features  => $self->{in_features},
        out_features => $self->{out_features},
        lr           => $self->{lr},
        epochs       => $self->{epochs},
        batch_size   => $self->{batch_size},
        loss         => $self->{loss},
        device       => $self->{device},
        lora_rank    => $self->{lora_rank},
        seed         => $self->{seed},
        W            => [ $self->{_W}->detach->to_pdl->list ],
        b            => [ $self->{_b}->detach->to_pdl->list ],
    };
    open my $fh, '>', $path or croak "Cannot open $path for writing: $!";
    print {$fh} encode_json($payload) or croak "Failed writing $path: $!";
    close $fh or croak "Failed closing $path: $!";
    return 1;
}

sub load_checkpoint {
    my ($self, $path, %opts) = @_;
    open my $fh, '<', $path or croak "Cannot open $path for reading: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $d = eval { decode_json($raw) };
    croak "Invalid checkpoint JSON in $path: $@" if $@ || ref($d) ne 'HASH';

    for my $k (qw(in_features out_features lr epochs batch_size loss seed)) {
        $self->{$k} = $d->{$k} if exists $d->{$k};
    }
    if (defined $opts{device}) {
        $self->{device} = $opts{device};
        $self->{_explicit_device} = 1;
    }
    elsif (!$self->{_explicit_device}) {
        $self->{device} = $d->{device} // 'cpu';
    }
    my $w_pdl = float($d->{W})->reshape($self->{out_features}, $self->{in_features})->sever;
    my $b_pdl = float($d->{b})->reshape($self->{out_features})->sever;

    $self->{_W} = PDL::ML::Engine::LibTorch::Tensor->from_pdl($w_pdl, device => $self->{device}, requires_grad => 1);
    $self->{_b} = PDL::ML::Engine::LibTorch::Tensor->from_pdl($b_pdl, device => $self->{device}, requires_grad => 1);
    $self->{_opt} = PDL::ML::Engine::LibTorch::AdamW->new(
        params => [ $self->{_W}, $self->{_b} ],
        lr     => $self->{lr},
    );
    $self->{_fitted} = 1;
    return $self;
}

sub save {
    my ($self, $path) = @_;
    return $self->save_checkpoint($path);
}

sub load {
    my ($class, $path, %opts) = @_;
    my $self = $class->new(%opts);
    return $self->load_checkpoint($path, %opts);
}

1;
__END__

=head1 NAME

PDL::ML::Engine::LibTorch::Trainer - High-level LibTorch trainer and estimator for PDL::ML

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Engine::LibTorch::Trainer;

    my $trainer = PDL::ML::Engine::LibTorch::Trainer->new(
        in_features  => 2,
        out_features => 1,
        lr           => 0.05,
        epochs       => 40,
    );
    $trainer->fit($X, $y);
    my $preds = $trainer->predict($X_test);

=head1 DESCRIPTION

C<PDL::ML::Engine::LibTorch::Trainer> wraps L<PDL::ML::Engine::LibTorch::Tensor>
and L<PDL::ML::Engine::LibTorch::AdamW> behind both the C<is_trainer_compliant>
and C<is_estimator_compliant> contracts from L<Test::PDL::ML>. Checkpoints are
stored as self-contained JSON files; AdamW moment buffers are re-initialized
cleanly on C<load_checkpoint()>.

=head1 METHODS

=head2 engine_name

=for ref

Return the engine identifier string (C<'libtorch'>).

=head2 backend_version

=for ref

Return the linked LibTorch version string.

=head2 new

=for ref

Construct a new LibTorch trainer/estimator instance.

=head2 set_lr

=for ref

Update the optimizer learning rate in place.

=head2 train_step

=for ref

Run one forward/backward/AdamW step on batch C<($X, $y)> and return the scalar MSE loss.

=head2 eval_step

=for ref

Evaluate MSE loss on batch C<($X, $y)> without mutating model weights.

=head2 predict

=for ref

Run forward inference on input ndarray C<$X> (croaks if called before fitting).

=head2 fit

=for ref

Fit fresh model parameters on C<($X, $y)> via L<PDL::ML::Train/train_loop>.

=head2 save_checkpoint

=for ref

Serialize model configuration and weights to a single JSON checkpoint file.

=head2 load_checkpoint

=for ref

Restore model configuration and weights from a checkpoint file (re-initializing AdamW moments).

=head2 save

=for ref

Alias for C<save_checkpoint($path)> satisfying the estimator contract.

=head2 load

=for ref

Class method that reconstructs a fitted trainer from a checkpoint file.

=head1 AUTHOR

C.J. Collier and PDL::ML contributors.

=head1 LICENSE

Same terms as Perl itself.

=cut
