#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;
use RxPerl::Test;

use RxPerl::SyncTimers ':all';

subtest 'rx_fork_join' => sub {
    my $o1 = rx_interval(1)->pipe(op_take(5));
    my $o2 = rx_interval(1)->pipe(op_take(2));
    my $o = rx_fork_join([$o1, $o2])->pipe(op_map(sub {$_->[0] + $_->[1]}));

    obs_is $o, ['-----5'], "doesn't end early";

    $o2 = rx_interval(1)->pipe(op_take(2), op_ignore_elements);
    $o = rx_fork_join([$o1, $o2])->pipe(op_map(sub {$_->[0] + $_->[1]}));

    obs_is $o, ['---'], "produces no output";
};

subtest 'op_switch_map' => sub {
    my $o = rx_EMPTY->pipe(op_switch_map(sub { rx_EMPTY }));
    obs_is $o, ['-'], 'switch_map should complete immediately';

    $o = rx_EMPTY->pipe(op_switch_all());
    obs_is $o, ['-'], 'switch_all should complete immediately';

    $o = rx_of(1)->pipe(op_switch_map(sub { rx_timer(2) }));
    obs_is $o, ['--(0|)'], 'switch ends only after inner observable completes';
};

subtest 'op_default_if_empty' => sub {
    my $completed;
    ok lives {
        rx_EMPTY->pipe(op_default_if_empty(0))->subscribe(undef, undef, sub { $completed = 1 });
    }, "doesn't die when subscriber has no next";
    ok $completed, 'completes';
};

subtest 'op_delay_when' => sub {
    my $o = rx_of(1)->pipe(op_delay_when(sub { rx_interval(1)->pipe(op_take(2)) }));
    obs_is $o, ['-1'], 'emits only on the first notifier emission';
};

subtest 'op_audit' => sub {
    my $o = rx_interval(0.99)->pipe(op_audit(sub { rx_timer(1) }), op_take(4));
    obs_is $o, ['--1-3-5-7'];

    $o = rx_interval(0.99)->pipe(op_audit(sub { rx_of(1) }), op_take(4));
    obs_is $o, ['-0123'];
};

subtest 'op_throttle' => sub {
    my $o = rx_interval(1)->pipe(op_take(4), op_throttle(sub { rx_of(1) }));
    obs_is $o, ['-0123'], 'synchronous duration does not block later values';
};

subtest 'rx_partition' => sub {
    my ($o1, $o2) = rx_partition(rx_of(10, 20, 30), sub { $_[1] % 2 == 0 });
    obs_is $o2, ['a', { a => 20 }], 'try 1';
    obs_is $o2, ['a', { a => 20 }], 'try 2 identical';
    obs_is $o1, ['(ab)', { a => 10, b => 30 }], 'first observable correct';
};

# subtest written by Claude
subtest 'op_take' => sub {
    # a subscriber that feeds the subject it listens to, from inside its own
    # next handler, must not receive more values than op_take allows
    for my $count (1, 2, 3) {
        my $subject = rx_subject->new;
        my @got;

        $subject->pipe(op_take($count))->subscribe(
            sub {
                push @got, $_[0];
                # the limit keeps this from recursing forever if the bug returns
                $subject->next($_[0] + 1) if $_[0] < 10;
            },
            undef,
            sub { push @got, 'complete' },
        );

        $subject->next(1);

        is \@got, [1 .. $count, 'complete'], "op_take($count) with re-entrant next";
    }
};

# subtest written by Claude
subtest 'exception of a dying callback survives an op_tap downstream' => sub {
    # the exception used to be passed on as $@ itself, which the eval inside
    # op_tap then emptied before it reached the subscriber
    my $boom = sub { die "boom\n" };
    my $tap = op_tap({ error => sub { 1 } });

    my %cases = (
        op_map                       => sub { rx_of(1)->pipe(op_map($boom), $tap) },
        op_filter                    => sub { rx_of(1)->pipe(op_filter($boom), $tap) },
        rx_defer                     => sub { rx_defer($boom)->pipe($tap) },
        'op_tap itself'              => sub { rx_of(1)->pipe(op_tap($boom), $tap) },
        op_find_index                => sub { rx_of(1)->pipe(op_find_index($boom), $tap) },
        op_last                      => sub { rx_of(1)->pipe(op_last($boom), $tap) },
        op_reduce                    => sub { rx_of(1, 2)->pipe(op_reduce($boom), $tap) },
        op_single                    => sub { rx_of(1)->pipe(op_single($boom), $tap) },
        op_skip_while                => sub { rx_of(1)->pipe(op_skip_while($boom), $tap) },
        'rx_generate condition'      => sub { rx_generate(1, $boom, sub { 1 })->pipe($tap) },
        'rx_generate result selector' => sub { rx_generate(1, sub { 1 }, sub { 1 }, $boom)->pipe($tap) },
        'rx_generate iterate'        => sub { rx_generate(1, sub { 1 }, $boom)->pipe($tap) },
    );

    for my $name (sort keys %cases) {
        my @errors;
        $cases{$name}->()->subscribe(sub {}, sub { push @errors, $_[0] });

        is \@errors, ["boom\n"], $name;
    }

    my $exception = { code => 42 };
    my @errors;
    rx_of(1)->pipe(op_map(sub { die $exception }), $tap, $tap)->subscribe(sub {}, sub { push @errors, $_[0] });
    is \@errors, [exact_ref($exception)], 'exception object, through two op_taps';
};

done_testing;
