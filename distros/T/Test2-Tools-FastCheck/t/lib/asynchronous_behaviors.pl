# What the comparison with fast-check does not show. Evaluated by AsyncSuite, for each class of
# awaitable: $CLASS is the current one, later() waits for the event loop.
use v5.36;
use feature 'try';
no warnings 'experimental::try';
use List::Util qw(sum0);
use Test2::V0;
use Test2::Tools::FastCheck;

our $CLASS;

# Nothing tells how to wait for the event loop when there is none
my $has_loop = $CLASS ne 'Future' || $INC{'Future/IO.pm'};

# An account whose balance is read, then written: the updates must not be executed at the same time
package Account {
    sub new ($class, $scheduler, $is_fixed) {
        my $self = bless { balance => 0, is_fixed => $is_fixed, running => [] }, $class;

        $self->{read} = $scheduler->schedule_function(
            read => async sub {
                await AsyncSuite::Loaded::later();
                return $self->{balance};
            }
        );

        $self->{write} = $scheduler->schedule_function(
            write => async sub ($balance) {
                await AsyncSuite::Loaded::later();
                $self->{balance} = $balance;
                return;
            }
        );

        return $self;
    }

    async sub deposit ($self, $amount) {
        my $previous = $self->{last};
        await $previous if $previous && $self->{is_fixed};
        my $balance = await $self->{read}->();
        await $self->{write}->($balance + $amount);
        return;
    }

    sub start ($self, $amount) {
        $self->{last} = $self->deposit($amount);
        push @{ $self->{running} }, $self->{last};
        return;
    }

    async sub finish ($self) {
        for my $deposit (@{ $self->{running} }) {
            await $deposit;
        }

        return;
    }
}

sub deposits ($is_fixed) {
    return (
        [ fc->scheduler, fc->array(fc->integer(min => 1, max => 5), max_length => 4) ],
        async sub ($scheduler, $amounts) {
            my $account = Account->new($scheduler, $is_fixed);
            $account->start($_) for @$amounts;
            await $scheduler->wait_idle;
            await $account->finish;

            is $account->{balance}, sum0(@$amounts), 'balance';
        }
    );
}

sub {
    subtest 'race condition' => sub {
        my $events = intercept {
            property 'deposits' => deposits(0), seed => 42
        };

        my ($failure) = map { $_->facet_data } @$events;
        my $report = $failure->{info}[0]{details};
        ok !$failure->{assert}{pass}, 'found';
        like $report, qr/Counterexample: \[fc->scheduler_for\('\n-> \[task\d\] /, 'order of the tasks';
        like $report, qr/,\[1,1\]\]$/m, 'shrunk';
        like $report, qr/Failed assertion 'balance' at/, 'assertion executed after the end of the tasks';

        # From the report to the same failure
        my ($text)        = $report =~ /fc->scheduler_for\('(.*?)'\)/s;
        my ($arbs, $code) = deposits(0);

        my $d = fc->check(
            fc->property(
                @$arbs,
                async sub (@values) {
                    my $account = Account->new($values[0], 0);
                    $account->start($_) for @{ $values[1] };
                    await $values[0]->wait_idle;
                    await $account->finish;
                    return $account->{balance} == sum0(@{ $values[1] });
                }
            ),
            examples => [ [ fc->scheduler_for($text), [ 1, 1 ] ] ],
            num_runs => 1
        );

        is $d->{failed}, 1, 'scheduler_for replays it';
        is "$d->{counterexample}[0]" =~ s/\s+//gr, "fc->scheduler_for('$text')" =~ s/\s+//gr, 'same report';

        property 'fixed' => deposits(1), num_runs => 40;
    };

    subtest 'outcome of fc->property' => sub {
        my %predicates = (
            'dies later' => [
                async sub ($n) {
                    await later();
                    die "too large\n" if $n > 5;
                    return;
                },
                1,
                "too large\n"
            ],
            'returns false later' => [
                async sub ($n) {
                    await later();
                    return $n <= 5;
                },
                1,
                match(qr/returning false/)
            ],
            'returns true later' => [
                async sub ($n) {
                    await later();
                    return 1;
                },
                0,
                undef
            ],
            'returns nothing' => [
                async sub ($n) {
                    await later();
                    return;
                },
                0,
                undef
            ],
            'dies without a new line' => [
                async sub ($n) {
                    await later();
                    die 'too large' if $n > 5;
                    return;
                },
                1,
                match(qr/\Atoo large at t\/lib\/asynchronous_behaviors.pl line [0-9]+\.\n\z/)
            ],
            'dies at once' => [
                async sub ($n) {
                    die "too large\n" if $n > 5;
                    return;
                },
                1,
                "too large\n"
            ],
        );

        for my $name (sort keys %predicates) {
            my ($code, $is_failure, $error) = @{ $predicates{$name} };
            my $d = fc->check(fc->property(fc->nat, $code), num_runs => 50);
            is $d->{failed}, $is_failure, $name;
            is $d->{error_instance}, $error, "$name: error";
            is $d->{counterexample}, [6], "$name: shrunk" if $is_failure;
        }

        my $d = fc->check(
            fc->property(
                fc->nat,
                async sub ($n) {
                    await later();
                    fc->pre($n % 2 == 0);
                    return;
                }
            ),
            num_runs => 10,
            seed     => 42    # without it, all the values are even once in a thousand
        );

        is $d->{failed}, 0, 'pre';
        ok $d->{num_skips} > 0, 'some runs have been skipped';
    };

    subtest 'property' => sub {
        my $num_calls = 0;

        property 'assertions after await' => [ fc->nat ], async sub ($n) {
            ++$num_calls;
            await later();
            ok $n >= 0;
        }, num_runs => 10;

        is $num_calls, 10, 'runs';

        my $events = intercept {
            property 'only fails later' => [ fc->nat ], async sub ($n) {
                ok 1, 'before';
                await later();
                ok $n < 5, 'after';
            };
        };

        like $events->[0]->facet_data->{info}[0]{details}, qr/Counterexample: \[5\]\n.*'after'/s, 'seen';
    };

    subtest 'before_each and after_each' => sub {
        my @log;

        fc->assert(
            fc->property(
                fc->nat,
                async sub ($n) {
                    push @log, 'run';
                    await later();
                    push @log, 'end';
                    return;
                }
            ),
            num_runs => 2,
            plugins  => [
                fc->before_each(async sub {
                    await later();
                    push @log, 'before';

                    return async sub {
                        await later();
                        push @log, 'teardown';
                        return;
                    };
                }),
                fc->after_each(async sub {
                    await later();
                    push @log, 'after';
                    return;
                }),
            ]
        );

        is \@log, [ (qw(before run end after teardown)) x 2 ], 'waits for them';

        my $d = fc->check(
            fc->property(fc->nat, sub ($n) { 1 }),
            plugins => [ fc->before_each(async sub { await later(); die "not ready\n" }) ]
        );

        is $d->{error_instance}, "not ready\n", 'a failure of before_each fails the run';
    };

    subtest 'time limits' => sub {
        my $num_calls = 0;

        my $never_ends = fc->property(
            fc->nat,
            async sub ($n) {
                return if ++$num_calls <= 3;
                my ($pending) = Test2::Tools::FastCheck::Awaitable::defer($CLASS);
                await $pending;
            }
        );

        my $d = fc->check($never_ends, plugins => [ fc->timeout(30) ], end_on_failure => 1);
        is $d->{failed}, 1, 'timeout';

        is $d->{error_instance},
           $has_loop ? 'Property timeout: exceeded limit of 30 milliseconds' : match(qr/nothing can settle/), 'error';

        if ($has_loop) {
            $num_calls = 0;
            $d         = fc->check($never_ends, plugins => [ fc->interrupt_after_time_limit(30) ]);
            is [ @$d{ qw(failed interrupted num_runs) } ], [ 0, 1, 3 ], 'interrupt_after_time_limit';
        }

        my $num_runs = 0;

        $d = fc->check(
            fc->property(fc->nat, async sub ($n) { await later(); ++$num_runs; return }),
            num_runs => 20,
            plugins  => [ fc->timeout(2000), fc->interrupt_after_time_limit(20_000) ]
        );

        is [ $d->{failed}, $num_runs ], [ 0, 20 ], 'nothing gets interrupted before the limit';
    };

    subtest async_model_run => sub {
        my @log;

        my $command = sub ($name, $can_run) {
            return mock(
                {} => add => [
                    to_string => sub ($self) { $name },
                    check     => async sub ($self, $model) {
                        await later();
                        push @log, "check $name";
                        return $can_run;
                    },
                    run => async sub ($self, $model, $real) {
                        await later();
                        push @log, "run $name $model->{name} $real";
                        die "failed\n" if $name eq 'fails';
                        return;
                    },
                ]
            );
        };

        my $run = sub ($setup, @list) {
            @log = ();

            my $commands = Test2::Tools::FastCheck::Commands->new(
                [ map { Test2::Tools::FastCheck::CommandWrapper->new($_) } @list ],
                sub { '' }
            );

            return Test2::Tools::FastCheck::Awaitable::wait_for((async sub {
                await fc->async_model_run($setup, $commands);
                return 'ended';
            })->());
        };

        my $context = { model => { name => 'model' }, real => 'real' };
        my @list    = ($command->('a', 1), $command->('b', 0), $command->('c', 1));
        my @order   = ('check a', 'run a model real', 'check b', 'check c', 'run c model real');

        is $run->(sub { $context }, @list), 'ended', 'result';
        is \@log, \@order, 'in order, skips the ones that cannot be executed';

        $run->(async sub { await later(); push @log, 'setup'; return $context }, @list);
        is \@log, [ 'setup', @order ], 'asynchronous setup';

        is dies { $run->(sub { $context }, $command->('fails', 1), @list) }, "failed\n", 'error';
        is \@log, [ 'check fails', 'run fails model real' ], 'stops at the first error';

        is $run->(sub { $context }), 'ended', 'no command';

        my $commands = Test2::Tools::FastCheck::Commands->new([ $list[0] ], sub { '' });
        like dies { fc->model_run(sub { $context }, $commands) }, qr/use fc->async_model_run/, 'model_run refuses them';
    };

    subtest stringify => sub {
        my ($pending) = Test2::Tools::FastCheck::Awaitable::defer($CLASS);
        is fc->stringify([ $CLASS->AWAIT_NEW_DONE(1, 'a') ]), "[$CLASS->AWAIT_NEW_DONE(1,\"a\")]", 'done';
        like fc->stringify($pending), qr/\A[\w:]+->new\z/, 'pending';
    };
};
