use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use PDL::LiteF;
use PDL::ML::Train qw(train_loop lr_cosine lr_step);
use PDL::ML::Registry;
use PDL::Demos::ML;
use Test::PDL::ML;

{
    package Local::LinearTrainer;
    use strict;
    use warnings;
    use JSON::PP qw(decode_json encode_json);
    use PDL::LiteF;

    sub CLONE_SKIP { return 1; }

    sub new {
        my ($class, %opts) = @_;
        my $seed = $opts{seed};
        my $w0   = defined($seed) ? (($seed % 7) * 0.01) : 0.0;
        return bless {
            w           => $w0,
            b           => 0.0,
            lr          => ($opts{lr} // 0.05),
            nan_at_call => $opts{nan_at_call},
            bad_at_call => $opts{bad_at_call},
            calls       => 0,
        }, $class;
    }

    sub set_lr {
        my ($self, $lr) = @_;
        $self->{lr} = $lr;
        return;
    }

    sub predict {
        my ($self, $X) = @_;
        return $X * $self->{w} + $self->{b};
    }

    sub eval_step {
        my ($self, $X, $y) = @_;
        my $err = $self->predict($X) - $y;
        return ($err * $err)->avg;    # 0D PDL ndarray to exercise ->sclr
    }

    sub train_step {
        my ($self, $X, $y) = @_;
        $self->{calls}++;
        if (defined($self->{nan_at_call}) && $self->{calls} == $self->{nan_at_call}) {
            return 'nan';
        }
        if (defined($self->{bad_at_call}) && $self->{calls} == $self->{bad_at_call}) {
            return pdl(float, 'BAD')->squeeze;
        }
        my $err  = $self->predict($X) - $y;
        my $loss = (($err * $err)->avg)->sclr;
        my $dw   = (2 * ($err * $X)->avg)->sclr;
        my $db   = (2 * $err->avg)->sclr;
        $self->{w} -= $self->{lr} * $dw;
        $self->{b} -= $self->{lr} * $db;
        return $loss;
    }

    sub save_checkpoint {
        my ($self, $path) = @_;
        open my $fh, '>', $path or die "open $path: $!";
        print {$fh} encode_json({ w => $self->{w}, b => $self->{b}, lr => $self->{lr} });
        close $fh;
        return 1;
    }

    sub load_checkpoint {
        my ($self, $path) = @_;
        open my $fh, '<', $path or die "open $path: $!";
        local $/;
        my $d = decode_json(<$fh>);
        close $fh;
        @{$self}{qw(w b lr)} = @{$d}{qw(w b lr)};
        return 1;
    }
}

my $X = double(1, 2, 3, 4);
my $y = 2.0 * $X + 1.0;

subtest 'is_trainer_compliant harness' => sub {
    my $ok = eval {
        is_trainer_compliant('Local::LinearTrainer', X => $X, y => $y);
        1;
    };
    ok(!$ok && $@ =~ /X_test\s+option\s+is\s+required/x, 'omitting X_test croaks');

    is_trainer_compliant(
        'Local::LinearTrainer',
        X        => $X,
        y        => $y,
        X_test   => double(5, 6),
        steps    => 10,
        seed_opt => 'seed',
    );
};

subtest 'lr_cosine and lr_step schedules' => sub {
    my $cos1 = lr_cosine(lr_max => 0.1, lr_min => 0.01, epochs => 1);
    is($cos1->(1), 0.1, 'lr_cosine with epochs=1 returns lr_max');

    my $cos = lr_cosine(lr_max => 0.1, lr_min => 0.01, epochs => 5);
    ok(abs($cos->(1) - 0.1) < 1e-12,  'lr_cosine epoch 1 == lr_max');
    ok(abs($cos->(5) - 0.01) < 1e-12, 'lr_cosine epoch E == lr_min');
    ok(abs($cos->(9) - 0.01) < 1e-12, 'lr_cosine clamps epoch > E');

    my $step = lr_step(lr_init => 0.1, step_size => 2, gamma => 0.5);
    ok(abs($step->(1) - 0.1) < 1e-12,   'lr_step epoch 1');
    ok(abs($step->(2) - 0.1) < 1e-12,   'lr_step epoch 2');
    ok(abs($step->(3) - 0.05) < 1e-12,  'lr_step epoch 3');
    ok(abs($step->(5) - 0.025) < 1e-12, 'lr_step epoch 5');
};

subtest 'convergence, checkpointing, resume, and registry' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $reg = PDL::ML::Registry->new(root => "$dir/reg");
    my $tr  = Local::LinearTrainer->new(lr => 0.05);

    my $res1 = train_loop(
        trainer        => $tr,
        train_data     => [ [ $X, $y ] ],
        val_data       => [ [ $X, $y ] ],
        epochs         => 5,
        lr_sched       => lr_cosine(lr_max => 0.05, lr_min => 0.01, epochs => 10),
        checkpoint_dir => "$dir/ckpt",
        checkpoint_ext => '.json',
    );
    is($res1->{epochs_run}, 5, 'ran 5 epochs before resume');
    ok(-f "$dir/ckpt/last.json",        'last.json written');
    ok(-f "$dir/ckpt/best.json",        'best.json written');
    ok(-f "$dir/ckpt/train_state.json", 'train_state.json written');

    my $tr2  = Local::LinearTrainer->new(lr => 0.05);
    my $res2 = train_loop(
        trainer        => $tr2,
        train_data     => sub { my ($ep) = @_; return [ [ $X, $y ] ]; },
        val_data       => [ [ $X, $y ] ],
        epochs         => 10,
        lr_sched       => lr_cosine(lr_max => 0.05, lr_min => 0.01, epochs => 10),
        checkpoint_dir => "$dir/ckpt",
        checkpoint_ext => '.json',
        resume         => 1,
        registry       => $reg,
        model_name     => 'linear-test',
        model_version  => 'v1',
    );
    is($res2->{epochs_run}, 10, 'resumed through epoch 10');
    ok($res2->{best_loss} < $res1->{history}[0]{val_loss}, 'loss decreased across resumed run');
    my $entry = $reg->get_version('linear-test', 'v1');
    ok(defined $entry, 'registered best checkpoint in PDL::ML::Registry');

    # Duplicate version fails fast before epoch 1
    eval {
        train_loop(
            trainer        => $tr2,
            train_data     => [ [ $X, $y ] ],
            epochs         => 1,
            checkpoint_dir => "$dir/ckpt",
            registry       => $reg,
            model_name     => 'linear-test',
            model_version  => 'v1',
        );
    };
    like($@, qr/already exists/, 'upfront registry collision check croaks');
};

subtest 'fail-closed NaN/Inf and validation guards' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $tr  = Local::LinearTrainer->new(lr => 0.05, nan_at_call => 2);
    eval {
        train_loop(
            trainer        => $tr,
            train_data     => [ [ $X, $y ] ],
            epochs         => 3,
            checkpoint_dir => "$dir/ckpt",
        );
    };
    like($@, qr/Non-finite loss/, 'croaks on NaN loss');
    ok(-f "$dir/ckpt/last.ckpt", 'epoch 1 checkpoint preserved on epoch 2 NaN');

    my $bad_tr = Local::LinearTrainer->new(lr => 0.05, bad_at_call => 1);
    eval {
        train_loop(
            trainer    => $bad_tr,
            train_data => [ [ $X, $y ] ],
            epochs     => 2,
        );
    };
    like($@, qr/BAD loss/, 'croaks on BAD PDL loss instead of treating sclr as finite');

    eval {
        train_loop(
            trainer    => Local::LinearTrainer->new,
            train_data => [],
            epochs     => 1,
        );
    };
    like($@, qr/0 batches/, 'croaks on 0-batch epoch');

    eval {
        train_loop(
            trainer    => Local::LinearTrainer->new,
            train_data => [ ['only_one'] ],
            epochs     => 1,
        );
    };
    like($@, qr/Malformed/, 'croaks on malformed batch');
};

subtest 'PDL::Demos::ML smoke test' => sub {
    my @steps = PDL::Demos::ML::demo();
    my $ran   = 0;
    for my $step (@steps) {
        next unless $step->[0] eq 'act';
        my $code = $step->[1];
        my $out  = '';
        open my $fh, '>', \$out or die $!;
        local *STDOUT = $fh;
        eval $code;
        die $@ if $@;
        close $fh;
        $ran++;
    }
    ok($ran >= 2, "PDL::Demos::ML executed $ran act blocks cleanly");
};

done_testing();
