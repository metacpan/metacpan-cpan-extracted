use strict;
use warnings;
use Test::More;
use Test::PDL::ML;
use PDL::LiteF;
use PDL::ML::Tune qw(cross_validate);
use PDL::ML::Engine::LibTorch::Trainer;

# 12 samples, 2 features: y = 1 + 2*x1 + 3*x2
my $X = float([
    [1, 0], [0, 1], [1, 1], [2, 1], [1, 2], [2, 2],
    [3, 0], [0, 3], [3, 1], [1, 3], [2, 3], [3, 2],
]);
my $y = float([3, 4, 6, 8, 9, 11, 7, 10, 10, 12, 14, 13]);

is_trainer_compliant(
    'PDL::ML::Engine::LibTorch::Trainer',
    X        => $X,
    y        => $y,
    X_test   => float([[0.5, 0.5], [1.5, 2.5], [2.5, 1.5]]),
    new_opts => { lr => 0.1 },
    steps    => 15,
    seed_opt => 'seed',
);

is_estimator_compliant(
    'PDL::ML::Engine::LibTorch::Trainer',
    X        => $X,
    y        => $y,
    new_opts => { lr => 0.1, epochs => 30, seed => 42 },
    ext      => '.json',
);

my $cv = cross_validate(
    sub { PDL::ML::Engine::LibTorch::Trainer->new(lr => 0.1, epochs => 20, seed => 42) },
    $X, $y,
    cv               => 'kfold',
    n_splits         => 3,
    metric           => 'mse',
    higher_is_better => 0,
);
is(scalar(@{ $cv->{scores} }), 3, 'LibTorch::Trainer works with PDL::ML::Tune::cross_validate');
ok(defined($cv->{mean}) && $cv->{mean} >= 0, "cross_validate mean MSE finite ($cv->{mean})");

my $bad_X = $X->copy;
$bad_X->badflag(1);
$bad_X->setbadat(0, 0);
my $bad_tr = PDL::ML::Engine::LibTorch::Trainer->new(device => 'cpu', lr => 0.1);
eval { $bad_tr->train_step($bad_X, $y) };
like($@, qr/BAD values/, 'LibTorch::Trainer croaks on BAD input values');

subtest 'batch_size mini-batching and lora_rank guard' => sub {
    my $ok = eval { PDL::ML::Engine::LibTorch::Trainer->new(lora_rank => 4); 1 };
    ok(!$ok && $@ =~ /lora_rank/x, 'lora_rank croaks until implemented');

    my $X = sequence(float, 2, 32) / 32.0;
    my $y = ($X->slice('(0)') * 2.0 - $X->slice('(1)') + 0.5)->sever;

    my $t_mini = PDL::ML::Engine::LibTorch::Trainer->new(
        in_features => 2, out_features => 1, lr => 0.05, epochs => 3, batch_size => 8, seed => 7,
    );
    my $t_full = PDL::ML::Engine::LibTorch::Trainer->new(
        in_features => 2, out_features => 1, lr => 0.05, epochs => 3, batch_size => 32, seed => 7,
    );
    $t_mini->fit($X, $y);
    $t_full->fit($X, $y);
    my $diff = abs($t_mini->predict($X) - $t_full->predict($X))->max->sclr;
    ok($diff > 1e-5, "mini-batching differs from full-batch (max diff=$diff)");
};

subtest 'cross-device checkpoint load override' => sub {
    require File::Temp;
    require JSON::PP;
    my $X = sequence(float, 2, 16) / 16.0;
    my $y = ($X->slice('(0)') + 1.0)->sever;
    my $t = PDL::ML::Engine::LibTorch::Trainer->new(
        in_features => 2, out_features => 1, lr => 0.05, epochs => 5, seed => 11,
    );
    $t->fit($X, $y);
    my $pred_orig = $t->predict($X);

    my ($fh, $ckpt) = File::Temp::tempfile(SUFFIX => '.json', UNLINK => 1);
    close $fh;
    $t->save_checkpoint($ckpt);

    # Rewrite checkpoint device to 'mps' to simulate loading a Mac-trained checkpoint on Linux/CPU
    open my $in, '<', $ckpt or die $!;
    local $/;
    my $data = JSON::PP::decode_json(<$in>);
    close $in;
    $data->{device} = 'mps';
    open my $out, '>', $ckpt or die $!;
    print {$out} JSON::PP::encode_json($data);
    close $out;

    my $loaded1 = PDL::ML::Engine::LibTorch::Trainer->load($ckpt, device => 'cpu');
    is($loaded1->{device}, 'cpu', 'load($path, device => cpu) overrides checkpoint device');
    ok(abs($loaded1->predict($X) - $pred_orig)->max->sclr < 1e-6, 'loaded1 predictions match');

    my $loaded2 = PDL::ML::Engine::LibTorch::Trainer->new(device => 'cpu')->load_checkpoint($ckpt);
    is($loaded2->{device}, 'cpu', 'new(device => cpu)->load_checkpoint overrides checkpoint device');
    ok(abs($loaded2->predict($X) - $pred_orig)->max->sclr < 1e-6, 'loaded2 predictions match');
};

subtest 'check_badflag allows stale badflag with no BAD values' => sub {
    my $X = sequence(float, 2, 8) / 8.0;
    my $y = ($X->slice('(0)') * 2.0)->sever;
    $X->badflag(1);
    my $t = PDL::ML::Engine::LibTorch::Trainer->new(
        in_features => 2, out_features => 1, lr => 0.05, epochs => 2, seed => 3,
    );
    my $ok = eval { $t->fit($X, $y); 1 };
    ok($ok, 'stale badflag with no BAD values is cleared by check_badflag');
};

done_testing();
