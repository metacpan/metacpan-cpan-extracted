use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use IO::Handle;
use POSIX qw(HUGE_VAL _exit);
use Data::IntervalTree::Shared;

my $class = 'Data::IntervalTree::Shared';
my $dir = tempdir(CLEANUP => 1);
my $inf = HUGE_VAL;
my $nan = $inf - $inf;

{
    my $path = "$dir/float.it";
    my $tree = $class->new($path, 8, 0600, endpoints => 'f64');
    $tree->add(-$inf, -$inf, 1);
    $tree->add(-$inf, -0.25, 2);
    my $negative_zero = -1 / $inf;
    is unpack('H*', pack('d<', $negative_zero)), '0000000000000080', 'constructed a negative binary64 zero';
    $tree->add($negative_zero, 0.125, 3);
    $tree->add(0.25, $inf, 4);
    $tree->add($inf, $inf, 5);
    is_deeply [map { $_->{id} } $tree->stab(-$inf)], [1, 2], 'negative infinity is inclusive';
    is_deeply [map { $_->{id} } $tree->stab($inf)], [4, 5], 'positive infinity is inclusive';
    is_deeply [map { $_->{id} } $tree->stab(0.0)], [3], 'both signs of zero compare equal';
    is_deeply [$tree->overlaps(0.125, 0.25)],
        [{id => 3, lo => 0, hi => 0.125}, {id => 4, lo => 0.25, hi => $inf}],
        'both fractional boundaries are inclusive';
    is_deeply [$tree->stab(0.1875)], [], 'fractional gap does not truncate to zero';
    ok $tree->remove(2), 'remove an interval with an infinite endpoint';
    ok $tree->update(4, -0.375, 0.375), 'update to new fractional endpoints';
    is_deeply [$tree->stab(-0.375)], [{id => 4, lo => -0.375, hi => 0.375}], 'updated range retains precision';
    is_deeply [map { $_->{id} } $tree->stab($inf)], [5], 'update removes the old overlap';
    for my $call (['add', $nan, 1], ['add', 0, $nan], ['update', 4, $nan, 0],
                  ['update', 4, 0, $nan], ['stab', $nan], ['overlaps', $nan, 0],
                  ['overlaps', 0, $nan]) {
        my ($method, @args) = @$call;
        eval { $tree->$method(@args); };
        like $@, qr/endpoint must not be NaN/, "$method rejects NaN";
    }
    for my $call (['add', 0.75, 0.25], ['update', 4, 0.75, 0.25], ['overlaps', 0.75, 0.25]) {
        my ($method, @args) = @$call;
        eval { $tree->$method(@args); };
        like $@, qr/lo.*>.*hi/, "$method rejects reversed fractional endpoints";
    }
    my $peer = $class->new($path, 1);
    is_deeply [$peer->stab(0.3)], [{id => 4, lo => -0.375, hi => 0.375}],
        'path attach infers the stored mode';
    eval { $class->new($path, 1, endpoints => 'i64'); };
    like $@, qr/endpoints mode does not match/, 'a conflicting explicit mode croaks';
    $tree->freeze;
    my $ro = $class->new_readonly($path);
    is_deeply [$ro->stab(0.3)], [{id => 4, lo => -0.375, hi => 0.375}],
        'read-only attach preserves binary64 endpoints';
    eval { $ro->remove(4); };
    like $@, qr/frozen/, 'read-only float remove croaks';
    eval { $ro->update(4, 0.1, 0.2); };
    like $@, qr/frozen/, 'read-only float update croaks';
}
{
    my $memfd = $class->new_memfd('float', 3, endpoints => 'f64');
    my $peer = $class->new_from_fd($memfd->memfd);
    $peer->add(-1.125, -0.625, 17);
    is_deeply [$memfd->stab(-0.75)], [{id => 17, lo => -1.125, hi => -0.625}],
        'fd attach infers the stored mode for writes';
    eval { $class->new(undef, 3, endpoints => 'f32'); };
    like $@, qr/endpoints must be i64 or f64/, 'unknown endpoint mode croaks';
    my $int = $class->new(undef, 3, endpoints => 'i64');
    $int->add(9007199254740992, 9007199254740992, 31);
    is_deeply [$int->stab(9007199254740993)], [], 'integer mode distinguishes adjacent endpoints above 2^53';
}

sub matches {
    my ($live, $lo, $hi) = @_;
    return [sort { $a->{lo} <=> $b->{lo} || $a->{hi} <=> $b->{hi} || $a->{id} <=> $b->{id} }
        grep { $_->{lo} <= $hi && $_->{hi} >= $lo } @$live];
}

sub make_rounds {
    srand(20261220);
    my (@live, @rounds);
    for (1 .. 50) {
        my @edits;
        for (1 .. 6) {
            my $id = int rand 31;
            my $lo = (int(rand 401) - 200) / 8;
            my $hi = $lo + int(rand 81) / 16;
            my $choice = int rand 8;
            if ($choice < 4) {
                push @edits, ['add', $lo, $hi, $id];
                push @live, {id => $id, lo => $lo, hi => $hi};
            } elsif ($choice < 7) {
                push @edits, ['remove', $id];
                @live = grep { $_->{id} != $id } @live;
            } else {
                push @edits, ['update', $id, $lo, $hi];
                @live = map { $_->{id} == $id ? {id => $id, lo => $lo, hi => $hi} : $_ } @live;
            }
        }
        my $point = (int(rand 801) - 400) / 16;
        my $lo = (int(rand 801) - 400) / 16;
        push @rounds, [\@edits, $point, $lo, $lo + int(rand 161) / 16, [@live]];
    }
    return @rounds;
}

sub edit_tree {
    my ($tree, $edits) = @_;
    for my $edit (@$edits) {
        my ($method, @args) = @$edit;
        $tree->$method(@args);
    }
}

sub check_round {
    my ($tree, $i, $round) = @_;
    my (undef, $point, $lo, $hi, $live) = @$round;
    is $tree->count, scalar @$live, "count after round $i";
    is_deeply [$tree->stab($point)], matches($live, $point, $point), "stab after round $i";
    is_deeply [$tree->overlaps($lo, $hi)], matches($live, $lo, $hi), "overlaps after round $i";
    is_deeply [$tree->overlaps(-$inf, $inf)], matches($live, -$inf, $inf), "full range after round $i";
}

my @rounds = make_rounds();
subtest 'binary64 edits against brute force' => sub {
    my $tree = $class->new(undef, 300, endpoints => 'f64');
    for my $i (0 .. $#rounds) {
        edit_tree($tree, $rounds[$i][0]);
        check_round($tree, $i, $rounds[$i]);
    }
};

subtest 'binary64 edits from a forked writer' => sub {
    my $path = "$dir/fork.it";
    my $tree = $class->new($path, 300, endpoints => 'f64');
    pipe(my $ready, my $publish) or die $!;
    pipe(my $ack, my $resume) or die $!;
    $publish->autoflush(1);
    $resume->autoflush(1);
    my $pid = fork // die $!;
    if (!$pid) {
        close $ready;
        close $resume;
        my $writer = $class->new($path, 1);
        for my $round (@rounds) {
            edit_tree($writer, $round->[0]);
            print {$publish} "\n" or _exit(1);
            defined(<$ack>) or _exit(1);
        }
        _exit(0);
    }
    close $publish;
    close $ack;
    my $seen = 0;
    while (defined(<$ready>)) {
        check_round($tree, $seen, $rounds[$seen]);
        $seen++;
        print {$resume} "\n" or die $!;
    }
    close $resume;
    is waitpid($pid, 0), $pid, 'reaped writer';
    is $?, 0, 'writer completed successfully';
    is $seen, scalar @rounds, 'reader checked every published round';
};

done_testing;
