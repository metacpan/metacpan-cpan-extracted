use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# Skips without what callers bring, as the distribution needs only Future.
BEGIN {
    for my $module (qw(Future::AsyncAwait IO::Async::Loop)) {
        eval "require $module; 1" or skip_all("needs $module");
    }
}

use Future::AsyncAwait;
use IO::Async::Loop;
use Time::HiRes qw(time);

use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(:core :flow :taps :sources :context source);
use Ekorn::Pipeline::Futures qw(in_futures in_futures_as_ready);

my $loop = IO::Async::Loop->new;


# A Future ready after $s seconds, with the values given.
sub after ($s, @values) {
    return $loop->delay_future(after => $s)->then_done(@values);
}


subtest 'the block results, in the order the values came' => sub {
    my $block = async sub ($x) {
        await after(rand 0.03);
        return $x * 10;
    };
    my @got = Ekorn::Pipeline->new(in_futures(8, $block))->(1 .. 40);
    is \@got, [map { $_ * 10 } 1 .. 40], 'in order';
};

subtest 'faster, for work that waits' => sub {
    my $start = time;
    my @got   = Ekorn::Pipeline->new(
        in_futures(10, async sub ($x) { await after(0.1); $x }))->(1 .. 50);
    my $took = time - $start;
    is \@got, [1 .. 50], 'all the values';
    ok $took < 1.0, sprintf 'took %.2fs, against 5s one at a time', $took;
};

subtest 'at most $n in flight' => sub {
    my($now, $most) = (0, 0);
    my $block = async sub ($x) {
        $now++;
        $most = $now if $now > $most;
        await after(0.01);
        $now--;
        return $x;
    };
    Ekorn::Pipeline->new(in_futures(4, $block))->(1 .. 30);
    is $most, 4, 'never more than four';
};

subtest 'unordered: as they are ready' => sub {
    my $block = async sub ($x) {
        await after($x == 1 ? 0.3 : 0.01);
        return $x;
    };
    my $start = time;
    my @got   = Ekorn::Pipeline->new(in_futures_as_ready(4, $block))->(1 .. 20);
    my $took  = time - $start;
    is [sort { $a <=> $b } @got], [1 .. 20], 'all the values';
    is $got[-1],                  1,         'the slow one last';
    ok $took < 0.5, sprintf 'took %.2fs: the rest went round it', $took;
};

subtest 'drops, many, and plain results' => sub {
    my $block = async sub ($x) {
        await after(0.001);
        return $x % 2 ? () : ($x, $x);
    };
    is [Ekorn::Pipeline->new(in_futures(3, $block))->(1 .. 6)],
        [2, 2, 4, 4, 6, 6],
        'odd values dropped, even ones doubled';
    is [Ekorn::Pipeline->new(in_futures(3, sub { $_ + 1 }))->(1, 2)], [2, 3],
        'a block giving no Future gives its results; $_ is the value';
    is [Ekorn::Pipeline->new(in_futures(3, sub { $_ }))->()], [],
        'no values, no results';
};

subtest 'an error is thrown in its turn' => sub {
    my @seen;
    my $block = async sub ($x) {
        await after($x == 3 ? 0.05 : 0.01);
        die "bad $x\n" if $x == 3;
        return $x;
    };
    my $pipeline
        = Ekorn::Pipeline->new(in_futures(4, $block), peek { push @seen, $_ });
    like dies { $pipeline->(1 .. 10) }, qr( bad\ 3 )x, 'the error, as it was';
    is \@seen, [1, 2], 'the results before it went on first';

    @seen = ();
    my $sync = sub ($x) { die "sync $x\n" if $x == 2; after(0.01, $x) };
    like dies {
        Ekorn::Pipeline->new(in_futures(4, $sync), peek { push @seen, $_ })
            ->(1 .. 5)
    },
        qr( sync\ 2 )x, 'an error thrown before any Future, in its turn too';
    is \@seen, [1], 'after the one before it';
};

subtest 'an error met with results before it, in the flush' => sub {
    # All three wait until the flush, as there's room for ten; the first
    # is slowest, so the stage takes all three at once, the failure
    # after two results, and throws it on its next turn. The two are
    # lost with the run: a flush can't give values and then die
    # (Ekorn-Pipeline 2026-0061). In a step, they'd have gone on first.
    my @seen;
    my $block = sub ($x) {
        my $f = after($x == 1 ? 0.05 : 0.01);
        return $x == 3 ? $f->then_fail("bad 3\n") : $f->then_done($x);
    };
    my $pipeline
        = Ekorn::Pipeline->new(in_futures(10, $block), peek { push @seen, $_ });
    like dies { $pipeline->(1 .. 3) }, qr( bad\ 3 )x, 'thrown';
    is \@seen, [], 'the results before it lost with the run, as a flush\'s are';
};

subtest 'a stop in the block, after an await' => sub {
    my $block = async sub ($x) {
        await after(0.01);
        Stop("last $x") if $x == 5;
        return $x;
    };
    is [Ekorn::Pipeline->new(in_futures(3, $block))->(1 .. 100)],
        [1 .. 4, 'last 5'],
        'the stop with its values, in their turn';
};

subtest 'a stop in the flush, with all the flush took' => sub {
    # All four are in flight before the flush, which takes 1, 2 and 3 as
    # each is ready, 0.2 s apart, then meets 4's stop (2026-0064's D15).
    my $block = async sub ($x) {
        Stop('stop') if $x == 4;
        await after(0.2 * $x - 0.1);
        return $x;
    };
    is [Ekorn::Pipeline->new(in_futures(4, $block))->(1 .. 4)],
        [1, 2, 3, 'stop'], 'every result before the stop';
};

subtest 'a stop after it cancels what is in flight, and the source is told' =>
    sub {
        my(@futures, $how);
        my $block = sub ($x) {
            my $f = after(0.02 * $x, $x);
            push @futures, $f;
            return $f;
        };
        my $source = source {
            my $i = 0;
            return (sub { $i < 1000 ? ++$i : () }, sub ($h) { $how = $h });
        };
        my @got = Ekorn::Pipeline->new(in_futures(5, $block), take(3))
        ->iterator($source)
        ->all;
        is \@got, [1, 2, 3], 'the first three';
        ok @futures <= 3 + 5, scalar(@futures) . ' of 1000 started';
        ok !(grep { !$_->is_ready } @futures),         'none left in flight';
        ok scalar(grep { $_->is_cancelled } @futures), 'those in flight cancelled';
        is $how, 'stopped', 'the source told';
    };

subtest 'each result says where it came from' => sub {
    my $block = async sub ($x) {
        await after($x % 3 ? 0.03 : 0.001);
        return "r$x";
    };
    my @ordered = Ekorn::Pipeline->new(
        in_futures(4, $block),
        sub { result_original . "=$_" },
    )->(1 .. 9);
    is \@ordered, [map { "$_=r$_" } 1 .. 9], 'ordered';
    my @any = Ekorn::Pipeline->new(
        in_futures_as_ready(4, $block),
        sub { result_original . "=$_" },
    )->(1 .. 9);
    is [sort @any], [sort map { "$_=r$_" } 1 .. 9], 'unordered';
};

subtest 'the block sees its value in the stage, before its first await' => sub {
    my @before;
    my @after;
    my $block = async sub ($x) {
        push @before, result_original;
        await after($x == 1 ? 0.05 : 0.001);
        push @after, result_original;
        return $x;
    };
    Ekorn::Pipeline->new(in_futures(4, $block))->(1 .. 6);
    is \@before,  [1 .. 6], 'before the await, its own value';
    isnt \@after, [1 .. 6], 'after it, wherever the run had got to';
};

subtest 'nested in itself' => sub {
    my $inner = Ekorn::Pipeline->new(
        in_futures(3, async sub ($y) { await after(0.01); $y * 2 }));
    my $outer = Ekorn::Pipeline->new(in_futures(
        3,
        async sub ($x) {
            await after(0.01);
            return [$inner->($x .. $x + 2)];
        },
    ));
    is [$outer->(1, 10)], [[2, 4, 6], [20, 22, 24]],
        'a run of it inside its block';
};

subtest 'iterated, and pushed' => sub {
    my $stage = sub {
        in_futures(3, async sub ($x) { await after(0.005); $x + 100 });
    };
    my $iter = Ekorn::Pipeline->new($stage->())->iterator(from_array(1 .. 5));
    my @got;
    while (defined(my $v = $iter->next)) { push @got, $v }
    is \@got, [101 .. 105], 'next, one at a time';
    is [Ekorn::Pipeline->new($stage->())->iterator(from_array(1 .. 5))->all],
        [101 .. 105], 'all';
};

subtest "inside IO::Async's running loop, which runs again" => sub {
    my @got;
    $loop->later(sub {
        @got = Ekorn::Pipeline->new(in_futures(4, sub ($x) { after(0.01, $x) }))
            ->(1 .. 10);
        $loop->stop;
    });
    $loop->run;
    is \@got, [1 .. 10], 'every result, from inside a callback of the loop';
};

done_testing;
