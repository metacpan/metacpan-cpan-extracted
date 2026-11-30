use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# The stages' promises, tried beside the stages they don't mention, as
# Ekorn-Pipeline's 2026-0062 asks: stages that hold values back, split,
# stop and die, read every way a run is read. Nesting is t/10-workers.t's.

use FindBin qw($Bin);
use lib "$Bin/lib";

use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(
    :core :flow :batch :taps :sources :context
    source);
use Ekorn::Pipeline::Workers qw(in_workers in_workers_as_ready once_per);
use Work;


# Each way a run is read, given the stages and the values: called, read
# with all, and read with next.
sub every_way ($stages, @values) {
    my %got;
    $got{called} = [Ekorn::Pipeline->new(@$stages)->(@values)];
    $got{all}
        = [Ekorn::Pipeline->new(@$stages)->iterator(from_array(@values))->all];
    my $iter = Ekorn::Pipeline->new(@$stages)->iterator(from_array(@values));
    my @next;
    while (defined(my $value = $iter->next)) { push @next, $value }
    $got{next} = \@next;
    return \%got;
}


# A source of rows, each with an original, its row's name.
sub rows (@names) {
    return source {
        my $i = 0;
        return {
            step     => sub { $i < @names ? $i++ : () },
            original => sub { $names[$i - 1] },
        };
    };
}


my $origin = sub { result_original() // 'none' };

subtest 'every way of reading a run agrees' => sub {
    my $ordered
        = every_way([in_workers(3, 'Work::times_ten'), sub { $_ + 1 }], 1 .. 7);
    is $ordered->{$_}, [map { $_ * 10 + 1 } 1 .. 7], "in_workers, $_"
        for qw(called all next);
    my $any = every_way(
        [in_workers_as_ready(3, 'Work::times_ten'), sub { $_ + 1 }],
        1 .. 7,
    );
    is [sort { $a <=> $b } @{ $any->{$_} }], [map { $_ * 10 + 1 } 1 .. 7],
        "in_workers_as_ready, $_"
        for qw(called all next);
    my $keyed
        = every_way([once_per(sub { $_ % 3 }, 2, 'Work::times_ten')], 1 .. 7);
    is $keyed->{$_}, [map { ($_ % 3) * 10 } 1 .. 7], "once_per, $_"
        for qw(called all next);
};

subtest 'each result its own original, beside stages that hold values back' =>
    sub {
        my @names = map { "row $_" } 0 .. 5;
        is [
            Ekorn::Pipeline->new(
                in_workers(3, 'Work::times_ten'), sub { $origin->() . " gave $_" },
            )
            ->iterator(rows(@names))
            ->all
        ],
        [map { "row $_ gave " . $_ * 10 } 0 .. 5], 'after it: each its own';
        is [
            Ekorn::Pipeline->new(
                in_workers_as_ready(3, 'Work::jittery'), sub { $origin->() . " gave $_" },
            )
            ->iterator(rows(@names))
            ->all
        ]->@*, 6, 'unordered: six';
        is [
            sort map { $_ } Ekorn::Pipeline->new(
                in_workers_as_ready(3, 'Work::jittery'), sub { $origin->() . " gave $_" },
            )
            ->iterator(rows(@names))
            ->all
        ],
        [sort map { "row $_ gave " . $_ * 10 } 0 .. 5], 'unordered: each its own';
        is [
            Ekorn::Pipeline->new(
                take_last, in_workers(2, 'Work::times_ten'), sub { $origin->() },
            )
            ->iterator(rows(@names))
            ->all
        ],
        ['row 5'], 'after take_last: the last row\'s';
        is [
            Ekorn::Pipeline->new(
                in_workers(2, 'Work::times_ten'), take_last, sub { $origin->() },
            )
            ->iterator(rows(@names))
            ->all
        ],
        ['row 5'], 'take_last after it: still the last row\'s';
        is [
            Ekorn::Pipeline->new(
                in_workers(2, 'Work::times_ten'), batch(4), sub { $origin->() },
            )
            ->iterator(rows(@names))
            ->all
        ],
        ['none', 'none'], 'batch after it: none, made from many';
        is [
            Ekorn::Pipeline->new(
                once_per(sub { $_ % 2 }, 2, 'Work::times_ten'), sub { $origin->() },
            )
            ->iterator(rows(@names))
            ->all
        ],
        [@names], 'once_per: each row its own, though rows share a key';
    };

subtest 'splitting, stopping and dying around it' => sub {
    my $split = sub ($x) { ($x, $x) };
    is [Ekorn::Pipeline->new($split, in_workers(2, 'Work::times_ten'))->(1 .. 3)
        ], [10, 10, 20, 20, 30, 30],
        'after a split';
    is [
        Ekorn::Pipeline->new(
            in_workers(2, 'Work::odd_dropped_even_twice'), sub { $_ + 1 },
        )->(1 .. 4)
        ],
        [3, 3, 5, 5], 'a split in the block';
    is [
        Ekorn::Pipeline->new(in_workers(2, 'Work::times_ten'), take(2))->(1 .. 100)
    ], [10, 20], 'a stop after it';
    is [
        Ekorn::Pipeline->new(
            in_workers(2, 'Work::same'), sub { $_ == 2 ? Stop('two') : $_ },
        )->(1 .. 10)
        ],
        [1, 'two'], 'a stop after it, in a plain stage';
    my @seen;
    my $failing = Ekorn::Pipeline->new(
        in_workers(4, 'Work::bad_at_five'),
        peek { push @seen, $_ },
    );
    like dies { $failing->(1 .. 20) }, qr( bad\ 5 )x,
        'an error in the block is thrown';
    is \@seen, [1 .. 4], 'in its turn, after the results before it';
};

subtest 'an error met in the flush, after results' => sub {
    # All five wait until the flush, as there's room for ten, and each
    # naps first, so none is back before the input runs out; the error
    # is met there after four results, which are lost with the run: a
    # flush can't give values and then die (Ekorn-Pipeline 2026-0061).
    # In a step, they'd have gone on first.
    my @seen;
    my $failing = Ekorn::Pipeline->new(
        in_workers(5, 'Work::nap_bad_at_five', window => 10),
        peek { push @seen, $_ },
    );
    like dies { $failing->(1 .. 5) }, qr( bad\ 5 )x, 'thrown';
    is \@seen, [], 'the results before it lost with the run, as a flush\'s are';
};

done_testing;
