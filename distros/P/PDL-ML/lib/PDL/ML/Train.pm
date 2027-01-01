package PDL::ML::Train;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use File::Copy qw(copy move);
use File::Path qw(make_path);
use JSON::PP qw(decode_json encode_json);
use Scalar::Util qw(blessed looks_like_number);

our $VERSION   = '0.007';
our @EXPORT_OK = qw(train_loop lr_cosine lr_step);

my $VALID_ID_RE = qr/\A[A-Za-z0-9._-]+\z/;
my $PI          = 3.141592653589793;

sub _is_finite_num {
    my ($val) = @_;
    return defined($val) && looks_like_number($val) && $val == $val && abs($val) != 9**9**9;
}

sub _extract_loss {
    my ($loss, $phase, $epoch, $batch_idx) = @_;
    if (blessed($loss) && $loss->isa('PDL')) {
        croak "Non-scalar PDL loss in $phase epoch $epoch batch $batch_idx (nelem=" . $loss->nelem . ')'
            unless $loss->nelem == 1;
        if ($loss->badflag) {
            $loss->check_badflag;
            croak "BAD loss in $phase at epoch $epoch batch $batch_idx"
                if $loss->badflag;
        }
        $loss = $loss->sclr;
    }
    if (!_is_finite_num($loss)) {
        my $shown = defined($loss) ? "$loss" : 'undef';
        croak "Non-finite loss ($shown) in $phase at epoch $epoch batch $batch_idx";
    }
    return 0 + $loss;
}

sub _next_batch_iter {
    my ($source, $epoch, $phase) = @_;
    my $resolved = $source;
    if (ref($resolved) eq 'CODE') {
        $resolved = $resolved->($epoch);
    }
    if (ref($resolved) eq 'ARRAY') {
        my $i   = 0;
        my $arr = $resolved;
        return sub {
            return undef if $i >= scalar(@{$arr});
            return $arr->[$i++];
        };
    }
    if (blessed($resolved) && $resolved->can('iter')) {
        return $resolved->iter;
    }
    if (ref($resolved) eq 'CODE') {
        return $resolved;
    }
    croak "Invalid $phase source: expected arrayref, object with ->iter, or factory coderef";
}

sub _validate_batch {
    my ($batch, $phase, $epoch, $batch_idx) = @_;
    croak "Malformed $phase batch at epoch $epoch batch $batch_idx: expected 2-element arrayref [\$X, \$y]"
        unless ref($batch) eq 'ARRAY' && scalar(@{$batch}) == 2;
    return ($batch->[0], $batch->[1]);
}

sub _atomic_write_json {
    my ($path, $data) = @_;
    my $tmp = "$path.tmp-$$";
    open my $fh, '>', $tmp or croak "Cannot open $tmp for writing: $!";
    print {$fh} encode_json($data) or croak "Failed writing $tmp: $!";
    close $fh or croak "Failed closing $tmp: $!";
    move($tmp, $path) or croak "Cannot rename $tmp to $path: $!";
    return 1;
}

sub _read_json_file {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot open $path for reading: $!";
    local $/;
    my $raw = <$fh>;
    close $fh;
    my $data = eval { decode_json($raw) };
    croak "Corrupt JSON in $path: $@" if $@ || ref($data) ne 'HASH';
    return $data;
}

sub lr_cosine {
    my (%opts) = @_;
    my $hi = $opts{lr_max};
    my $lo = $opts{lr_min} // 0;
    my $E  = $opts{epochs};

    croak 'lr_cosine requires finite lr_max > 0'
        unless _is_finite_num($hi) && $hi > 0;
    croak 'lr_cosine requires finite lr_min >= 0'
        unless _is_finite_num($lo) && $lo >= 0;
    croak 'lr_cosine requires lr_min <= lr_max'
        unless $lo <= $hi;
    croak 'lr_cosine requires integer epochs >= 1'
        unless defined($E) && $E =~ /\A[1-9][0-9]*\z/;

    return sub {
        my ($epoch) = @_;
        return $hi if $E == 1;
        my $e = defined($epoch) ? $epoch : 1;
        $e = 1  if $e < 1;
        $e = $E if $e > $E;
        return $lo + 0.5 * ($hi - $lo) * (1 + cos($PI * ($e - 1) / ($E - 1)));
    };
}

sub lr_step {
    my (%opts) = @_;
    my $lr0 = $opts{lr_init};
    my $k   = $opts{step_size};
    my $g   = $opts{gamma};

    croak 'lr_step requires finite lr_init > 0'
        unless _is_finite_num($lr0) && $lr0 > 0;
    croak 'lr_step requires integer step_size >= 1'
        unless defined($k) && $k =~ /\A[1-9][0-9]*\z/;
    croak 'lr_step requires finite gamma > 0'
        unless _is_finite_num($g) && $g > 0;

    return sub {
        my ($epoch) = @_;
        my $e = defined($epoch) ? $epoch : 1;
        $e = 1 if $e < 1;
        return $lr0 * ($g ** int(($e - 1) / $k));
    };
}

sub train_loop {
    my (%opts) = @_;

    my $trainer        = $opts{trainer};
    my $train_data     = $opts{train_data};
    my $val_data       = $opts{val_data};
    my $epochs         = $opts{epochs};
    my $lr_sched       = $opts{lr_sched};
    my $patience       = $opts{patience};
    my $min_delta      = exists $opts{min_delta} ? $opts{min_delta} : 0;
    my $checkpoint_dir = $opts{checkpoint_dir};
    my $checkpoint_ext = exists $opts{checkpoint_ext} ? $opts{checkpoint_ext} : '.ckpt';
    my $resume         = $opts{resume} ? 1 : 0;
    my $restore_best   = exists $opts{restore_best} ? ($opts{restore_best} ? 1 : 0) : 1;
    my $registry       = $opts{registry};
    my $model_name     = $opts{model_name};
    my $model_version  = $opts{model_version};
    my $on_epoch       = $opts{on_epoch};

    # Fail-fast upfront validation
    croak 'trainer object implementing train_step is required'
        unless blessed($trainer) && $trainer->can('train_step');
    croak 'train_data is required'
        unless defined $train_data;
    croak 'epochs must be an integer >= 1'
        unless defined($epochs) && $epochs =~ /\A[1-9][0-9]*\z/;
    croak 'patience must be an integer >= 1'
        if defined($patience) && $patience !~ /\A[1-9][0-9]*\z/;
    croak 'min_delta must be a finite number >= 0'
        unless _is_finite_num($min_delta) && $min_delta >= 0;
    croak 'resume requires checkpoint_dir'
        if $resume && !defined($checkpoint_dir);
    croak 'checkpoint_ext must not contain path separators or ..'
        if defined($checkpoint_ext) && ($checkpoint_ext =~ m{[\\/]} || $checkpoint_ext =~ /\.\./);
    croak 'lr_sched requires trainer->set_lr'
        if defined($lr_sched) && !$trainer->can('set_lr');
    croak 'lr_sched must be a coderef'
        if defined($lr_sched) && ref($lr_sched) ne 'CODE';
    croak 'val_data requires trainer->eval_step'
        if defined($val_data) && !$trainer->can('eval_step');
    croak 'on_epoch must be a coderef'
        if defined($on_epoch) && ref($on_epoch) ne 'CODE';
    if (defined $checkpoint_dir) {
        croak 'checkpoint_dir requires trainer->save_checkpoint and trainer->load_checkpoint'
            unless $trainer->can('save_checkpoint') && $trainer->can('load_checkpoint');
    }
    if (defined $registry) {
        croak 'registry must be an object implementing register'
            unless blessed($registry) && $registry->can('register');
        croak 'registry requires model_name, model_version, and checkpoint_dir'
            unless defined($model_name) && defined($model_version) && defined($checkpoint_dir);
        for my $pair ([ model_name => $model_name ], [ model_version => $model_version ]) {
            my ($label, $val) = @{$pair};
            croak "Invalid $label '$val': must match $VALID_ID_RE and not be '.' or '..'"
                if $val eq '.' || $val eq '..' || $val !~ $VALID_ID_RE;
        }
        if ($registry->can('get_version')) {
            my $existing = eval { $registry->get_version($model_name, $model_version) };
            croak "Model '$model_name' version '$model_version' already exists in registry"
                if defined $existing;
        }
    }

    my ($last_ckpt, $best_ckpt, $state_file);
    if (defined $checkpoint_dir) {
        make_path($checkpoint_dir) unless -d $checkpoint_dir;
        $last_ckpt  = "$checkpoint_dir/last$checkpoint_ext";
        $best_ckpt  = "$checkpoint_dir/best$checkpoint_ext";
        $state_file = "$checkpoint_dir/train_state.json";
    }

    my $start_epoch      = 1;
    my $best_epoch       = undef;
    my $best_loss        = undef;
    my $no_improve_count = 0;
    my $stopped_early    = 0;
    my @history;

    if ($resume) {
        my $has_ckpt  = -f $last_ckpt  ? 1 : 0;
        my $has_state = -f $state_file ? 1 : 0;
        if ($has_ckpt != $has_state) {
            croak "Partial checkpoint state in $checkpoint_dir (last_ckpt=$has_ckpt, train_state=$has_state)";
        }
        if ($has_ckpt && $has_state) {
            my $state = _read_json_file($state_file);
            for my $k (qw(last_epoch best_epoch best_loss no_improve_count history)) {
                croak "Missing required key '$k' in $state_file" unless exists $state->{$k};
            }
            $trainer->load_checkpoint($last_ckpt);
            $start_epoch      = $state->{last_epoch} + 1;
            $best_epoch       = $state->{best_epoch};
            $best_loss        = $state->{best_loss};
            $no_improve_count = $state->{no_improve_count};
            $stopped_early    = $state->{stopped_early} ? 1 : 0;
            @history          = @{ $state->{history} };

            if ($stopped_early || $start_epoch > $epochs) {
                if ($restore_best && -f $best_ckpt) {
                    $trainer->load_checkpoint($best_ckpt);
                }
                if (defined $registry) {
                    $registry->register(
                        $model_name,
                        $model_version,
                        artifact => $best_ckpt,
                        metadata => {
                            epochs_run => scalar(@history),
                            best_epoch => $best_epoch,
                            best_loss  => $best_loss,
                        },
                    );
                }
                return {
                    epochs_run    => scalar(@history),
                    best_epoch    => $best_epoch,
                    best_loss     => $best_loss,
                    stopped_early => $stopped_early,
                    history       => \@history,
                };
            }
        }
    }

    for my $epoch ($start_epoch .. $epochs) {
        my $lr;
        if (defined $lr_sched) {
            $lr = $lr_sched->($epoch);
            croak "lr_sched returned non-finite or negative learning rate at epoch $epoch"
                unless _is_finite_num($lr) && $lr >= 0;
            $trainer->set_lr($lr);
        }

        # Training batches
        my $t_iter  = _next_batch_iter($train_data, $epoch, 'train_data');
        my $t_sum   = 0;
        my $t_count = 0;
        while (defined(my $batch = $t_iter->())) {
            $t_count++;
            my ($X, $y) = _validate_batch($batch, 'train', $epoch, $t_count);
            my $loss = _extract_loss($trainer->train_step($X, $y), 'train', $epoch, $t_count);
            $t_sum += $loss;
        }
        croak "train_data yielded 0 batches at epoch $epoch" if $t_count == 0;
        my $train_loss = $t_sum / $t_count;

        # Optional validation batches
        my $val_loss;
        if (defined $val_data) {
            my $v_iter  = _next_batch_iter($val_data, $epoch, 'val_data');
            my $v_sum   = 0;
            my $v_count = 0;
            while (defined(my $batch = $v_iter->())) {
                $v_count++;
                my ($X, $y) = _validate_batch($batch, 'val', $epoch, $v_count);
                my $loss = _extract_loss($trainer->eval_step($X, $y), 'val', $epoch, $v_count);
                $v_sum += $loss;
            }
            croak "val_data yielded 0 batches at epoch $epoch" if $v_count == 0;
            $val_loss = $v_sum / $v_count;
        }

        my $monitored = defined($val_loss) ? $val_loss : $train_loss;
        my $is_best   = 0;
        if (!defined($best_loss) || $monitored < $best_loss - $min_delta) {
            $best_loss        = $monitored;
            $best_epoch       = $epoch;
            $no_improve_count = 0;
            $is_best          = 1;
        }
        else {
            $no_improve_count++;
        }

        my $stats = {
            epoch      => $epoch,
            train_loss => $train_loss,
            val_loss   => $val_loss,
            lr         => $lr,
            is_best    => $is_best,
        };
        push @history, $stats;

        if (defined($patience) && $no_improve_count >= $patience) {
            $stopped_early = 1;
        }

        # Atomic checkpoint commit order: last -> best (if is_best) -> train_state.json
        if (defined $checkpoint_dir) {
            my $tmp_last = "$checkpoint_dir/.tmp-$$-last$checkpoint_ext";
            $trainer->save_checkpoint($tmp_last);
            move($tmp_last, $last_ckpt) or croak "Cannot move $tmp_last to $last_ckpt: $!";
            if ($is_best) {
                my $tmp_best = "$checkpoint_dir/.tmp-$$-best$checkpoint_ext";
                copy($last_ckpt, $tmp_best) or croak "Cannot copy $last_ckpt to $tmp_best: $!";
                move($tmp_best, $best_ckpt) or croak "Cannot move $tmp_best to $best_ckpt: $!";
            }
            _atomic_write_json(
                $state_file,
                {
                    last_epoch       => $epoch,
                    best_epoch       => $best_epoch,
                    best_loss        => $best_loss,
                    no_improve_count => $no_improve_count,
                    stopped_early    => $stopped_early,
                    history          => \@history,
                },
            );
        }

        if (defined $on_epoch) {
            $on_epoch->($epoch, $stats);
        }

        last if $stopped_early;
    }

    if (defined($checkpoint_dir) && $restore_best && -f $best_ckpt) {
        $trainer->load_checkpoint($best_ckpt);
    }

    if (defined $registry) {
        $registry->register(
            $model_name,
            $model_version,
            artifact => $best_ckpt,
            metadata => {
                epochs_run => scalar(@history),
                best_epoch => $best_epoch,
                best_loss  => $best_loss,
            },
        );
    }

    return {
        epochs_run    => scalar(@history),
        best_epoch    => $best_epoch,
        best_loss     => $best_loss,
        stopped_early => $stopped_early,
        history       => \@history,
    };
}

1;
__END__

=head1 NAME

PDL::ML::Train - Pure-Perl epoch and mini-batch training loop for PDL::ML

=head1 SYNOPSIS

    use PDL;
    use PDL::ML::Train qw(train_loop lr_cosine lr_step);

    my $res = train_loop(
        trainer        => $trainer,
        train_data     => \@train_batches,
        val_data       => \@val_batches,
        epochs         => 20,
        lr_sched       => lr_cosine(lr_max => 1e-2, lr_min => 1e-4, epochs => 20),
        patience       => 5,
        checkpoint_dir => $ckpt_dir,
    );

=head1 DESCRIPTION

C<PDL::ML::Train> provides a reusable, backend-agnostic training loop with
validation loss tracking, early stopping, learning-rate scheduling, per-batch
NaN/Inf fail-closed guards, atomic checkpoint/resume, and optional
L<PDL::ML::Registry> registration.

=head1 FUNCTIONS

=head2 train_loop

=for ref

Run an epoch/mini-batch training loop with early stopping, LR scheduling, and atomic checkpointing.

    my $res = train_loop(
        trainer        => $trainer,
        train_data     => $source,
        val_data       => $val_source,
        epochs         => 20,
        lr_sched       => lr_cosine(lr_max => 1e-3, lr_min => 1e-5, epochs => 20),
        patience       => 5,
        min_delta      => 0,
        checkpoint_dir => $dir,
        checkpoint_ext => '.ckpt',
        resume         => 0,
        restore_best   => 1,
        registry       => $reg,
        model_name     => 'my-model',
        model_version  => 'v1',
        on_epoch       => sub { my ($ep, $stats) = @_; ... },
    );

Returns a hashref with C<epochs_run>, C<best_epoch>, C<best_loss>,
C<stopped_early>, and C<history>.

=head2 lr_cosine

=for ref

Construct a cosine-annealing learning-rate schedule coderef over 1-based epochs.

    my $sched = lr_cosine(lr_max => 1e-3, lr_min => 1e-5, epochs => 20);

=head2 lr_step

=for ref

Construct a step-decay learning-rate schedule coderef over 1-based epochs.

    my $sched = lr_step(lr_init => 1e-3, step_size => 5, gamma => 0.5);

=head1 AUTHOR

C.J. Collier and PDL::ML contributors.

=head1 LICENSE

Same terms as Perl itself.

=cut
