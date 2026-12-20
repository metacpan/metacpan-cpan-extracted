use strict;
use warnings;
use File::Temp qw(tempdir);
use POSIX ();
use Test::More;
use Data::KDTree::Shared;

sub dist2 {
    my ($a, $b) = @_;
    my $sum = 0;
    $sum += ($a->[$_] - $b->[$_]) ** 2 for 0 .. $#$a;
    return $sum;
}

sub point { [map { rand(200) - 100 } 1 .. 3] }

sub check_queries {
    my ($kd, $model, $label) = @_;
    my $q = point();
    my %d2 = map { $_ => dist2($q, $model->{$_}) } keys %$model;
    my @ordered = sort { $d2{$a} <=> $d2{$b} } keys %d2;
    is $kd->count, scalar(@ordered), "$label count";
    is $kd->stats->{count}, scalar(@ordered), "$label stats count";

    my $near = $kd->nearest($q);
    my @knn = $kd->knn($q, 5);
    my @ball = $kd->radius($q, 85);
    my @inside = grep { $d2{$_} <= 85 ** 2 } @ordered;
    my @five = @ordered > 5 ? @ordered[0 .. 4] : @ordered;
    is defined($near) ? $near->{id} : undef, $ordered[0], "$label nearest id";
    is_deeply [map { $_->{id} } @knn], \@five, "$label knn ids";
    is_deeply [map { $_->{id} } @ball], \@inside, "$label radius ids";
    for my $results ([$near ? ($near) : ()], \@knn, \@ball) {
        my @bad = grep {
            !exists($d2{$_->{id}}) || !defined($_->{dist}) ||
                !(abs($_->{dist} - sqrt($d2{$_->{id}})) <= 1e-10)
        } @$results;
        is scalar(@bad), 0, "$label distances match current positions";
    }

    my $coords = pack 'd*', @$q;
    my ($ids, $dists) = $kd->knn_packed($coords, 5);
    is_deeply [unpack 'Q*', $ids], \@five, "$label packed knn ids";
    my ($ball_ids, $ball_dists, $counts) = $kd->radius_packed($coords, 85);
    is_deeply [unpack 'Q*', $ball_ids], \@inside, "$label packed radius ids";
    is_deeply [unpack 'L*', $counts], [scalar @inside], "$label packed radius count";
    for my $group ([$dists, \@five], [$ball_dists, \@inside]) {
        my ($packed_dists, $expected) = @$group;
        my @got = unpack 'd*', $packed_dists;
        is scalar(@got), scalar(@$expected), "$label packed distance count";
        my @bad = grep {
            !defined($got[$_]) || !(abs($got[$_] - sqrt($d2{$expected->[$_]})) <= 1e-10)
        } 0 .. $#$expected;
        is scalar(@bad), 0, "$label packed distances match current positions";
    }

    my @lo = map { $_ - 50 } @$q;
    my @hi = map { $_ + 50 } @$q;
    my @box = grep {
        my $p = $model->{$_};
        !grep { $p->[$_] < $lo[$_] || $p->[$_] > $hi[$_] } 0 .. $#lo;
    } keys %$model;
    is_deeply [sort { $a <=> $b } $kd->range(\@lo, \@hi)],
        [sort { $a <=> $b } @box], "$label range ids";
}

my $dir = tempdir(CLEANUP => 1);
{
    my $path = "$dir/duplicates.kd";
    my $kd = Data::KDTree::Shared->new($path, 2, 4);
    my $peer = Data::KDTree::Shared->new($path, 2, 4);
    my $large_id = unpack 'Q', "\xff" x 8;
    $kd->add([0, 0], $large_id);
    $kd->add([8, 8], 7);
    $kd->add([2, 2], $large_id);
    $kd->add([3, 3], 9);
    is $peer->nearest([0, 0])->{id}, $large_id, 'peer built the original tree';

    ok $kd->move($large_id, [5, 5]), 'move finds a full-width id in a full tree';
    is $peer->count, 4, 'move preserves multiplicity and count';
    is_deeply [$peer->range([0, 0], [2, 2])], [], 'move removes both old positions';
    is_deeply [map { $_->{id} } $peer->radius([5, 5], 0)], [$large_id, $large_id],
        'move puts both duplicates at the new location';
    ok $kd->remove($large_id), 'remove finds the id';
    ok !$kd->remove($large_id), 'remove of a missing id returns false';
    ok !$kd->move($large_id, [1, 1]), 'move of a missing id returns false';
    is_deeply [map { $_->{id} } $peer->knn([5, 5], 10)], [9, 7], 'remove frees both duplicate slots';
    is $kd->add([5, 5]), 2, 'single add reuses freed capacity';
    is $peer->nearest([5, 5])->{id}, 2, 'default id is the insertion index after removal';
    eval { $kd->move(2, [0]) };
    like $@, qr/expected 2 coordinates/, 'move validates the arrayref coordinates';
    is $peer->nearest([5, 5])->{dist}, 0, 'failed move leaves the point in place';

    ok $kd->move(9, [10, 10]), 'tree is dirty before freezing';
    $kd->freeze;
    my $ro = Data::KDTree::Shared->new_readonly($path);
    is $ro->nearest([10, 10])->{id}, 9, 'frozen view sees moved point';
    for my $handle ($kd, $peer, $ro) {
        eval { $handle->remove(9) };
        like $@, qr/read-only/, 'remove on a sealed tree croaks';
        eval { $handle->move(9, [0, 0]) };
        like $@, qr/read-only/, 'move on a sealed tree croaks';
    }
}

srand(90418);
my (@batches, %model);
my $next_id = 100;
for (1 .. 24) {
    my @edits;
    for (1 .. 10) {
        my @live = sort { $a <=> $b } keys %model;
        my $choice = rand();
        if (!@live || (@live < 24 && $choice < 0.4)) {
            my $p = point();
            $model{$next_id} = $p;
            my $op = $next_id % 2 ? 'add_packed' : 'add';
            push @edits, [$op, $next_id++, $p];
        } else {
            my $id = rand() < 0.1 ? 0 : $live[int(rand @live)];
            my $exists = exists $model{$id};
            if ($choice < 0.73) {
                my $p = point();
                $model{$id} = $p if $exists;
                push @edits, [move => $id, $p, $exists];
            } else {
                delete $model{$id};
                push @edits, [remove => $id, undef, $exists];
            }
        }
    }
    push @batches, [\@edits, {%model}];
}

sub apply_edits {
    my ($kd, $edits) = @_;
    for my $edit (@$edits) {
        my ($op, $id, $p, $exists) = @$edit;
        if ($op eq 'add') {
            $kd->add($p, $id);
        } elsif ($op eq 'add_packed') {
            $kd->add_packed(pack('Q', $id), pack('d*', @$p)) == 1 or die 'short packed write';
        } else {
            my $got = $op eq 'move' ? $kd->move($id, $p) : $kd->remove($id);
            die "$op($id) returned the wrong status" if !!$got != !!$exists;
        }
    }
}

{
    my $path = "$dir/fork.kd";
    my $kd = Data::KDTree::Shared->new($path, 3, 24);
    is $kd->count, 0, 'empty tree before fork';
    open my $fh, '<:raw', $path or die "open: $!";
    sysseek($fh, 256, 0) or die "seek: $!";
    sysread($fh, my $slots, 1024 * 16) == 1024 * 16 or die "read: $!";
    close $fh;
    ok scalar(grep { $_ == $$ } unpack('(L x12)1024', $slots)), 'reader has claimed a slot before fork';
    pipe(my $start, my $go) or die "pipe: $!";
    pipe(my $ready, my $done) or die "pipe: $!";
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        close $go;
        close $ready;
        eval {
            for my $batch (@batches) {
                sysread($start, my $token, 1) == 1 or die 'parent closed pipe';
                apply_edits($kd, $batch->[0]);
                syswrite($done, 'x') == 1 or die 'could not signal reader';
            }
        };
        warn $@ if $@;
        POSIX::_exit($@ ? 1 : 0);
    }
    close $start;
    close $done;
    local $SIG{ALRM} = sub { die 'timed out waiting on forked writer' };
    alarm 10;
    for my $i (0 .. $#batches) {
        syswrite($go, 'x') == 1 or die 'could not signal writer';
        sysread($ready, my $token, 1) == 1 or die 'writer closed pipe';
        check_queries($kd, $batches[$i][1], "fork batch $i");
    }
    waitpid($pid, 0);
    is $?, 0, 'forked writer completed all edits';
    alarm 0;

    undef $kd;
    $kd = Data::KDTree::Shared->new($path, 1, 1);
    check_queries($kd, $batches[-1][1], 'reopened tree');
    $kd->remove($_) for keys %model;
    check_queries($kd, {}, 'all points removed');
    is $kd->add([1, 2, 3], 10), 0, 'adding after removing every point reuses slot zero';
    $kd->clear;
    check_queries($kd, {}, 'cleared tree');
}

done_testing;
