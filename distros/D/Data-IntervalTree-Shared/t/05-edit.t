use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use IO::Handle;
use POSIX qw(_exit);
use Data::IntervalTree::Shared;

my $class = 'Data::IntervalTree::Shared';
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/edit.it";
my $min = -9223372036854775807 - 1;
my $max = 9223372036854775807;
my $wide_id = 18446744073709551615;

{
    my $tree = $class->new($path, 6);
    $tree->add($min, $min, $wide_id);
    $tree->add(-2, 10, 2);
    $tree->add(0, $max, $wide_id);
    $tree->add(3, 6, 3);
    $tree->add(4, 8, 44);
    $tree->add(8, 20, 55);
    $tree->build;
    is_deeply [map { $_->{id} } $tree->stab($max)], [$wide_id], 'build includes the largest id';
    ok $tree->remove($wide_id), 'remove a duplicated 64-bit id from a built tree';
    ok !$tree->remove($wide_id), 'removing the same id twice returns false';
    is $tree->stats->{dirty}, 1, 'moving a node schedules a rebuild';
    is $tree->stats->{count}, 4, 'stats count excludes both removed intervals';
    is_deeply [$tree->stab($min)], [], 'removed interval at the minimum signed endpoint is absent';
    is_deeply [map { $_->{id} } $tree->overlaps($min, $max)], [2, 3, 44, 55],
        'query returns exactly the surviving intervals after tail fill';
    $tree->sync;
}
{
    my $tree = $class->new($path, 1);
    is $tree->count, 4, 'deletion persisted on reopen';
    is_deeply [$tree->stab($max)], [], 'reopen skips the deleted interval';
    my @slots = ($tree->add(-5, -5), $tree->add(-7, -7));
    is_deeply \@slots, [4, 5], 'add appends at the live count after deletion';
    is_deeply [$tree->stab(-5)], [{lo => -5, hi => -5, id => $slots[0]}],
        'append slot is the default id';
    eval { $tree->add(21, 23); };
    like $@, qr/tree is full/, 'capacity is enforced after reuse';
    ok $tree->remove(3), 'remove a live id after filling the tree again';
    $tree->add(1, 2, 55);
    ok $tree->update(55, $max, $max), 'update changes both intervals with a duplicated id';
    is_deeply [map { $_->{id} } $tree->stab($max)], [55, 55], 'updated intervals cover the new point';
    is_deeply [$tree->stab(20)], [], 'updated intervals no longer cover their old endpoints';
    is $tree->count, 6, 'update preserves count';
    ok !$tree->update(999, 0, 1), 'update returns false for a missing id';
    eval { $tree->update(55, 2, 1); };
    like $@, qr/lo.*>.*hi/, 'update rejects reversed endpoints';
    eval { $tree->remove(undef); };
    like $@, qr/id is required/, 'remove requires a defined id';
    ok $tree->remove(55), 'remove both updated copies before freeze';
    is $tree->stats->{dirty}, 1, 'freeze will rebuild after moves';
    my $peer = $class->new($path, 6);
    $tree->freeze;
    my $ro = $class->new_readonly($path);
    for my $view ($tree, $peer, $ro) {
        is $view->count, 4, 'frozen view reports the live count';
        is_deeply [$view->stab($max)], [], 'frozen view skips deleted copies';
        is_deeply [map { $_->{id} } $view->overlaps($min, $max)],
            [$slots[1], $slots[0], 2, 44], 'frozen range query keeps the surviving intervals';
        eval { $view->remove(2); };
        like $@, qr/tree is frozen/, 'remove on a frozen tree croaks';
        eval { $view->update(2, 1, 2); };
        like $@, qr/tree is frozen/, 'update on a frozen tree croaks';
    }
}
{
    my $tree = $class->new(undef, 2);
    $tree->add(0, 1, 11);
    $tree->add(2, 3, 12);
    ok $tree->remove(11), 'remove before the first build';
    is_deeply [$tree->overlaps(0, 3)], [{id => 12, lo => 2, hi => 3}], 'build skips deleted slots';
    ok $tree->remove(12), 'remove the last live interval';
    is $tree->stats->{dirty}, 1, 'deleting the last interval schedules a rebuild';
    is_deeply [$tree->overlaps(0, 3)], [], 'rebuilding the empty tree returns no intervals';
    is $tree->stats->{dirty}, 0, 'query completes the rebuild';
    $tree->clear;
    is $tree->add(7, 9), 0, 'clear resets the insertion index';
    is_deeply [$tree->stab(9)], [{id => 0, lo => 7, hi => 9}], 'tree works after clear';
}
{
    my $tree = $class->new(undef, 4);
    $tree->add(1, 1);
    $tree->add(2, 2);
    $tree->add(3, 3);
    ok $tree->remove(0), 'remove the first default id';
    is $tree->add(4, 4, 90), 2, 'dense tail is available to append';
    is_deeply [$tree->stab(3)], [{id => 2, lo => 3, hi => 3}], 'tail fill preserves the stored default id';
    ok $tree->remove(2), 'moved interval can be removed by its original id';
    is_deeply [map { $_->{id} } $tree->overlaps(1, 4)], [1, 90], 'second tail fill preserves the explicit id';
}

sub matches {
    my ($live, $lo, $hi) = @_;
    return [sort { $a->{lo} <=> $b->{lo} || $a->{hi} <=> $b->{hi} || $a->{id} <=> $b->{id} }
        grep { $_->{lo} <= $hi && $_->{hi} >= $lo } @$live];
}

sub check_queries {
    my ($tree, $round, $point, $lo, $hi, $live) = @_;
    is $tree->count, scalar @$live, "live count after round $round";
    is_deeply [$tree->stab($point)], matches($live, $point, $point), "stab after round $round";
    is_deeply [$tree->overlaps($lo, $hi)], matches($live, $lo, $hi), "overlaps after round $round";
    is_deeply [$tree->overlaps(-50, 50)], matches($live, -50, 50), "all intervals after round $round";
}

sub apply_edits {
    my ($tree, $ops) = @_;
    for my $op (@$ops) {
        my ($method, $expected, @args) = @$op;
        my $result = $tree->$method(@args);
        die "$method(@args): expected $expected\n"
            if $method ne 'add' && !!$result != $expected;
    }
}

my $capacity = 29;
my (@rounds, @live);
srand(20261219);
for (1 .. 100) {
    my @ops;
    for (1 .. 1 + int rand 10) {
        my $id = int rand 23;
        my $lo = int(rand 61) - 30;
        my $hi = $lo + int rand 16;
        my $pick = int rand 10;
        if ($pick < 5 && @live < $capacity) {
            push @ops, ['add', undef, $lo, $hi, $id];
            push @live, {id => $id, lo => $lo, hi => $hi};
        } elsif ($pick < 8) {
            my $before = @live;
            @live = grep { $_->{id} != $id } @live;
            push @ops, ['remove', 0 + (@live < $before), $id];
        } else {
            my $found = grep { $_->{id} == $id } @live;
            @live = map { $_->{id} == $id ? {id => $id, lo => $lo, hi => $hi} : $_ } @live;
            push @ops, ['update', 0 + !!$found, $id, $lo, $hi];
        }
    }
    my $point = int(rand 81) - 40;
    my $lo = int(rand 81) - 40;
    push @rounds, [\@ops, $point, $lo, $lo + int(rand 21), [@live]];
}

subtest 'interleaved edits against a brute-force oracle' => sub {
    my $tree = $class->new(undef, $capacity);
    for my $i (0 .. $#rounds) {
        my ($ops, @query) = @{$rounds[$i]};
        apply_edits($tree, $ops);
        check_queries($tree, $i + 1, @query);
    }
};

subtest 'forked writer against the same oracle' => sub {
    my $tree = $class->new(undef, $capacity);
    is $tree->count, 0, 'parent claimed a reader slot before fork';
    pipe(my $ready, my $publish) or die $!;
    pipe(my $ack, my $resume) or die $!;
    $publish->autoflush(1);
    $resume->autoflush(1);
    my $pid = fork // die $!;
    if ($pid == 0) {
        close $ready;
        close $resume;
        for my $i (0 .. $#rounds) {
            unless (eval { apply_edits($tree, $rounds[$i][0]); 1 }) {
                warn $@;
                _exit(1);
            }
            print {$publish} "$i\n" or die $!;
            defined(<$ack>) or _exit(1);
        }
        _exit(0);
    }
    close $publish;
    close $ack;
    my $seen = 0;
    while (defined(my $line = <$ready>)) {
        chomp $line;
        is $line, $seen, 'writer published the expected round';
        my (undef, @query) = @{$rounds[$seen]};
        check_queries($tree, $seen + 1, @query);
        $seen++;
        print {$resume} "\n" or die $!;
    }
    close $resume;
    is waitpid($pid, 0), $pid, 'reaped writer';
    is $?, 0, 'writer completed successfully';
    is $seen, scalar @rounds, 'reader checked all writer rounds';
};

done_testing;
