use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

# What needs nothing but Future: the stage's arguments, a block giving
# plain results or Futures already done, and its promises tried beside
# the stages they don't mention, as Ekorn-Pipeline's 2026-0062 asks:
# stages that hold values back, split, stop, die or nest, read every
# way a run is read.

use Future;
use Ekorn::Pipeline;
use Ekorn::Pipeline::Tooling qw(
    :core :flow :batch :taps :sources :context
    source);
use Ekorn::Pipeline::Futures qw(in_futures in_futures_as_ready);


# A block giving a Future already done: no loop is needed to wait.
sub done_times_ten ($x) { return Future->done($x * 10) }


# Each way a run is read, given the stages and the values: called, read
# with all, read with next, and pushed a value at a time.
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


subtest 'its arguments' => sub {
    like dies {
        in_futures(0, sub { 1 })
    }, qr( Expected\ a\ number\ in\ flight )x, 'none in flight';
    like dies { in_futures(2, 'code') }, qr( Expected\ a\ code\ reference )x,
        'a block that isn\'t code';
    like dies {
        in_futures_as_ready(-1, sub { 1 })
    }, qr( Expected\ a\ number\ in\ flight )x, 'unordered too';
    # No options, so none is quietly ignored (2026-0064's D17).
    for my $stage (\&in_futures, \&in_futures_as_ready) {
        like dies {
            $stage->(2, sub { 1 }, $_ => 0)
        },
            qr( \A Expected\ no\ option\ $_\ at\ \Q${\ __FILE__ }\E )x,
            "no $_, at the caller's line"
            for qw(ordered windw);
    }
};

subtest 'plain results, and Futures already done' => sub {
    is [Ekorn::Pipeline->new(in_futures(3, sub { $_ + 1 }))->(1 .. 5)],
        [2 .. 6], 'plain results';
    is [Ekorn::Pipeline->new(in_futures(3, \&done_times_ten))->(1 .. 5)],
        [10, 20, 30, 40, 50], 'Futures';
    is [Ekorn::Pipeline->new(in_futures(2, sub ($x) { $x % 2 ? () : ($x, $x) }))
            ->(1 .. 6)
        ], [2, 2, 4, 4, 6, 6],
        'drops and many';
    is [Ekorn::Pipeline->new(in_futures(2, sub { $_ }))->()], [], 'no values';
};

subtest 'every way of reading a run agrees' => sub {
    for my $stage (
        [in_futures          => \&in_futures],
        [in_futures_as_ready => \&in_futures_as_ready],
    ) {
        my($name, $make) = @$stage;
        my $got = every_way([$make->(3, \&done_times_ten), sub { $_ + 1 }], 1 .. 7);
        is $got->{$_}, [map { $_ * 10 + 1 } 1 .. 7], "$name, $_"
            for qw(called all next);
    }
};

subtest 'each result its own original, beside stages that hold values back' =>
    sub {
        my @rows   = map { "row $_" } 1 .. 6;
        my $source = sub {
            return source {
                my $i = 0;
                return {
                    step     => sub { $i < @rows ? $i++ : () },
                    original => sub { $rows[$i - 1] },
                };
            };
        };
        my $origin = sub { result_original() // 'none' };

        is [
            Ekorn::Pipeline->new(
                in_futures(3, \&done_times_ten), sub { $origin->() . " gave $_" },
            )
            ->iterator($source->())
            ->all
        ],
        [map { "row $_ gave " . ($_ - 1) * 10 } 1 .. 6], 'after it: each its own';
        is [
            Ekorn::Pipeline->new(
                take_last, in_futures(2, \&done_times_ten), sub { $origin->() },
            )
            ->iterator($source->())
            ->all
        ],
        ['row 6'], 'after take_last: the last row\'s';
        is [
            Ekorn::Pipeline->new(
                in_futures(2, \&done_times_ten), take_last, sub { $origin->() },
            )
            ->iterator($source->())
            ->all
        ],
        ['row 6'], 'take_last after it: still the last row\'s';
        is [
            Ekorn::Pipeline->new(
                in_futures(2, \&done_times_ten), batch(4), sub { $origin->() },
            )
            ->iterator($source->())
            ->all
        ],
        ['none', 'none'], 'batch after it: none, made from many';
        is [
            Ekorn::Pipeline->new(
                batch(2), in_futures(2, sub ($b) { Future->done(scalar @$b) }),
                sub { $origin->() },
            )
            ->iterator($source->())
            ->all
        ],
        ['none', 'none', 'none'], 'after batch: none, as batch gave them';
    };

subtest 'splitting, stopping and dying around it' => sub {
    my $split = sub ($x) { ($x, $x) };
    is [Ekorn::Pipeline->new($split, in_futures(2, \&done_times_ten))->(1 .. 3)
        ], [10, 10, 20, 20, 30, 30],
        'after a split';
    is [
        Ekorn::Pipeline->new(in_futures(2, \&done_times_ten), take(2))->(1 .. 100)
    ], [10, 20], 'a stop after it';
    is [
        Ekorn::Pipeline->new(in_futures(
            2, sub ($x) { $x == 3 ? Stop('last') : $x },))->(1 .. 10)
        ],
        [1, 2, 'last'], 'a stop in the block, in its turn';
    is [
        Ekorn::Pipeline->new(in_futures(
            1, sub ($x) { die bless {}, 'Ekorn::Pipeline::Stop' if $x == 2; $x },
        ))->(1 .. 4)
        ],
        [1], 'a stop that isn\'t an array, carrying nothing (2026-0064\'s D16)';
    is [
        Ekorn::Pipeline->new(
            in_futures(2, sub ($x) { Future->done($x) }),
            sub { $_ == 2 ? Stop('two') : $_ },
        )->(1 .. 10)
        ],
        [1, 'two'], 'a stop after it, in a plain stage';
    my @seen;
    my $failing = Ekorn::Pipeline->new(
        in_futures(
            3, sub ($x) { $x == 3 ? Future->fail("bad 3\n") : Future->done($x) },
        ),
        peek { push @seen, $_ },
    );
    like dies { $failing->(1 .. 10) }, qr( bad\ 3 )x,
        'a failed Future is thrown';
    is \@seen, [1, 2], 'in its turn';
    like dies {
        Ekorn::Pipeline->new(in_futures(2, sub { die "sync\n" }))->(1)
    }, qr( sync )x,
        'an error before any Future';
    my $error = dies {
        Ekorn::Pipeline->new(in_futures(2, sub { Future->fail('bad') }))->(1)
    };
    like $error, qr( ^ \s+ bad \n )xm,
        'a failure that\'s a string, as it was, on a line of its own';
    unlike $error, qr( Futures\.pm )x, 'without the stage\'s own line';
    my $object = dies {
        Ekorn::Pipeline->new(in_futures(
            2, sub { Future->fail('bad', 'http', 404) },))->(1)
    };
    isa_ok $object, ['Future::Exception'],
        'a failure with details: an object, as it was';
    is [$object->category, $object->details], ['http', 404], 'its details kept';
};

subtest 'what is and isn\'t awaited' => sub {
    my $object = bless {name => 'not awaitable'}, 'Some::Object';
    is [Ekorn::Pipeline->new(in_futures(2, sub { $object }))->(1)], [$object],
        'an object without await\'s methods is a result, as it is';
    like dies {
        in_futures(undef, sub { 1 })
    }, qr( Expected\ a\ number\ in\ flight )x, 'no number at all';
};

subtest 'a failure met in the flush, after results' => sub {
    my @seen;
    my $failing = Ekorn::Pipeline->new(
        in_futures(
            10, sub ($x) { $x == 3 ? Future->fail("bad 3\n") : Future->done($x) },
        ),
        peek { push @seen, $_ },
    );
    like dies { $failing->(1 .. 3) }, qr( bad\ 3 )x, 'thrown';
    is \@seen, [1, 2], 'after the results before it';
};

subtest 'what nothing can make ready' => sub {
    like dies {
        Ekorn::Pipeline->new(in_futures(2, sub { Future->new }))->(1 .. 3)
    },
        qr( Can't\ wait\ for\ a\ result:\ it\ was\ still\ waiting\ after\ its\ wait )x,
        'a plain Future no one makes ready: its own message';
    like dies {
        Ekorn::Pipeline->new(in_futures_as_ready(2, sub { Future->new }))->(1 .. 3)
    },
        qr( still\ waiting\ after\ its\ wait )x, 'unordered too';
};

subtest 'something whose wait returns, still waiting' => sub {
    # As a Mojo::Promise's does, inside its own running loop, of which
    # the stage asks only a Mojo::Promise.
    is [Ekorn::Pipeline->new(in_futures(2, sub ($x) { Waits::Never->new }))->()
    ], [], 'not called for no values';
    like dies {
        Ekorn::Pipeline->new(in_futures(2, sub ($x) { Waits::Never->new }))->(1)
    },
        qr( still\ waiting\ after\ its\ wait )x, 'its own message';
};

subtest 'nested in itself' => sub {
    my $inner = Ekorn::Pipeline->new(in_futures(2, \&done_times_ten));
    is [
        Ekorn::Pipeline->new(
            in_futures(2, sub ($x) { Future->done([$inner->($x, $x + 1)]) })
        )->(1, 5)
        ],
        [[10, 20], [50, 60]], 'a run of it inside its block';
};

done_testing;


# Something await could take, whose wait returns at once, still waiting.
package Waits::Never {    ## no critic (Modules::ProhibitMultiplePackages)
    sub new            ($class)          { return bless {}, $class }
    sub AWAIT_IS_READY ($self)           { return 0 }
    sub AWAIT_ON_READY ($self, $cb)      { return }
    sub AWAIT_GET      ($self)           { die "not ready\n" }
    sub AWAIT_WAIT     ($self)           { return }
    sub AWAIT_CLONE    ($self)           { return Waits::Never->new }
    sub AWAIT_DONE     ($self, @results) { return }
}
