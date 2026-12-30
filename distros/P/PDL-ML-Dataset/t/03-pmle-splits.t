use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::ML::Dataset qw(
    stratified_split
    time_series_split
    group_split
    class_weights
);

subtest 'stratified_split 2-way and 3-way with determinism' => sub {
    my $X = zeroes(float, 3, 20);
    my $y = long([ (0) x 10, (1) x 10 ]);

    my ($tr1, $te1) = stratified_split($X, $y, test_size => 0.2, seed => 42);
    my ($tr2, $te2) = stratified_split($X, $y, test_size => 0.2, seed => 42);
    is_deeply($tr1, $tr2, 'deterministic train split for same seed');
    is_deeply($te1, $te2, 'deterministic test split for same seed');

    is(scalar(@$tr1), 16, 'train size is 16');
    is(scalar(@$te1), 4,  'test size is 4');

    my %seen;
    $seen{$_}++ for (@$tr1, @$te1);
    is(scalar(keys %seen), 20, 'all 20 indices covered without duplicates');

    my %te_cls;
    $te_cls{ $y->at($_) }++ for @$te1;
    is($te_cls{0}, 2, 'class 0 stratified in test');
    is($te_cls{1}, 2, 'class 1 stratified in test');

    # 3-way split
    my ($tr3, $va3, $te3) = stratified_split(
        $X, $y, test_size => 0.2, val_size => 0.2, seed => 7,
    );
    is(scalar(@$tr3), 12, '3-way train size is 12');
    is(scalar(@$va3), 4,  '3-way val size is 4');
    is(scalar(@$te3), 4,  '3-way test size is 4');

    # Small class clamping: 3 samples in class 2 with 3-way split -> 1 each
    my $X_small = zeroes(float, 2, 9);
    my $y_small = long([ 0, 0, 0, 1, 1, 1, 2, 2, 2 ]);
    my ($trs, $vas, $tes) = stratified_split(
        $X_small, $y_small, test_size => 0.5, val_size => 0.4, seed => 0,
    );
    is(scalar(@$trs), 3, 'clamped train has at least 1 per class');
    is(scalar(@$vas), 3, 'clamped val has at least 1 per class');
    is(scalar(@$tes), 3, 'clamped test has at least 1 per class');

    # Validation errors
    ok(!eval { stratified_split($X, long([ 0, 1 ]), test_size => 0.2); 1 }, 'croaks on length mismatch');
    ok(!eval { stratified_split($X, $y, test_size => 0); 1 }, 'croaks on test_size == 0');
    ok(!eval { stratified_split($X, $y, test_size => 0.6, val_size => 0.5); 1 }, 'croaks on test_size + val_size >= 1');
    ok(!eval { stratified_split(zeroes(float, 2, 3), long([ 0, 0, 1 ]), test_size => 0.2); 1 }, 'croaks when class has too few samples');
};

subtest 'time_series_split chronological ordering, gap, and max_train_size' => sub {
    my $X = zeroes(float, 2, 12);
    my $y = sequence(long, 12);

    my $folds = time_series_split($X, $y, n_splits => 3, gap => 1, max_train_size => 4);
    is(scalar(@$folds), 3, 'returns 3 folds');

    for my $i (0 .. $#$folds) {
        my $tr = $folds->[$i]{train};
        my $te = $folds->[$i]{test};
        ok(scalar(@$tr) >= 1 && scalar(@$tr) <= 4, "fold $i respects max_train_size");
        ok(scalar(@$te) == 3, "fold $i test size is 3");
        ok($tr->[-1] + 1 < $te->[0], "fold $i enforces gap=1 with no future leakage");
    }

    ok(!eval { time_series_split($X, $y, n_splits => 0); 1 }, 'croaks on n_splits < 1');
    ok(!eval { time_series_split($X, $y, n_splits => 3, gap => 10); 1 }, 'croaks when gap empties train');
    ok(!eval { time_series_split($X, $y, n_splits => 3, max_train_size => 0); 1 }, 'croaks on max_train_size < 1');
};

subtest 'group_split keeps groups intact and handles unbalanced sizes' => sub {
    my $X      = zeroes(float, 2, 10);
    my $y      = long([ 0, 1, 0, 1, 0, 1, 0, 1, 0, 1 ]);
    my $groups = [ 'g0', 'g0', 'g0', 'g0', 'g0', 'g1', 'g1', 'g2', 'g3', 'g4' ];

    my $folds1 = group_split($X, $y, $groups, n_splits => 3, seed => 99);
    my $folds2 = group_split($X, $y, $groups, n_splits => 3, seed => 99);
    is_deeply($folds1, $folds2, 'deterministic group_split for same seed');
    is(scalar(@$folds1), 3, 'returns 3 folds');

    for my $f (0 .. $#$folds1) {
        my $tr = $folds1->[$f]{train};
        my $te = $folds1->[$f]{test};
        ok(scalar(@$tr) > 0, "fold $f train non-empty");
        ok(scalar(@$te) > 0, "fold $f test non-empty");
        my %tr_g = map { $groups->[$_] => 1 } @$tr;
        my %te_g = map { $groups->[$_] => 1 } @$te;
        my @overlap = grep { $tr_g{$_} } keys %te_g;
        is(scalar(@overlap), 0, "fold $f has zero group leakage");
    }

    ok(!eval { group_split($X, $y, $groups, n_splits => 1); 1 }, 'croaks on n_splits < 2');
    ok(!eval { group_split($X, $y, $groups, n_splits => 6); 1 }, 'croaks when distinct groups < n_splits');
};

subtest 'class_weights balanced inverse frequency' => sub {
    my $y = long([ 10, 10, 10, 20 ]);
    my $w = class_weights($y);
    ok(abs($w->{10} - (4 / (2 * 3))) < 1e-9, 'weight for majority class 10');
    ok(abs($w->{20} - (4 / (2 * 1))) < 1e-9, 'weight for minority class 20');

    my $bad_y = long([ 0, 1, 0 ])->setbadif(long([ 0, 1, 0 ]) == 1);
    ok(!eval { class_weights($bad_y); 1 }, 'croaks on BAD values');
    ok(!eval { class_weights([]); 1 }, 'croaks on empty input');
};

done_testing();
