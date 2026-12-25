# One-to-one with author/parity/asynchronous.mjs: in which order the scheduler releases the tasks, and
# what comes out of it. Evaluated by AsyncSuite, for each class of awaitable: $CLASS is the current one.
use v5.36;
use feature 'try';
no warnings 'experimental::try';
use ParityCanon;
use Test2::Tools::FastCheck;

our $CLASS;
my $NUM_RUNS = 40;

sub describe ($scheduler, $result) {
    my @tasks = map { join ' ', @$_{ qw(id type label status) }, $_->{value} // '-', $_->{metadata} // '-' }
        $scheduler->report;
    return join(' | ', @tasks) . " => $result";
}

sub resolved ($value) { $CLASS->AWAIT_NEW_DONE($value) }

sub yes_no ($value) { $value ? 'yes' : 'no' }

async sub all (@awaitables) {
    my @results;

    for my $awaitable (@awaitables) {
        push @results, await $awaitable;
    }

    return @results;
}

# Each one receives a scheduler, and returns a text
my %programs = (
    race => async sub ($s) {
        my $stored = 0;
        my $read   = $s->schedule_function(read => async sub { return $stored });

        my $write = $s->schedule_function(
            write => async sub ($value) {
                $stored = $value;
                return;
            }
        );

        my $increment = async sub {
            my $value = await $read->();
            await $write->($value + 1);
        };

        my @running = map { $increment->() } 1 .. 3;
        await $s->wait_idle;
        await all(@running);

        return $stored;
    },
    sequences => async sub ($s) {
        my @seen;

        my $step = sub ($label) {
            return {
                label   => $label,
                builder => async sub {
                    push @seen, $label;
                    return;
                }
            };
        };

        my $first = $s->schedule_sequence([ map { $step->($_) } qw(a1 a2 a3) ]);

        my $second = $s->schedule_sequence([
            $step->('b1'),
            { label => 'b2', builder => async sub { die "boom\n" }, metadata => 'fails' },
            $step->('b3'),
        ]);

        my $alone = $s->schedule(resolved(7), 'alone', 'metadata');
        await $s->wait_idle;
        my @status = await all($first->task, $second->task);

        return join ' ', @seen, map { yes_no($_->{done}), yes_no($_->{faulty}) } @status;
    },
    empty_sequence => async sub ($s) {
        my $status = await $s->schedule_sequence([])->task;
        return yes_no($status->{done});
    },
    wait_for => async sub ($s) {
        my $get = $s->schedule_function(get => async sub ($value) { return $value });

        my $sum = async sub {
            my $total = 0;

            for my $value (1 .. 3) {
                $total += await $get->($value);
            }

            return $total;
        };

        my $total  = $sum->();
        my @others = map { $get->($_) } 10 .. 12;
        my $result = await $s->wait_for($total);

        return "$result left " . $s->count;
    },
    wait_for_failure => async sub ($s) {
        my $get = $s->schedule_function(
            get => async sub ($value) {
                die "two\n" if $value == 2;
                return $value;
            }
        );

        my $fails = async sub {
            await $get->(1);
            await $get->(2);
        };

        my $failing = $fails->();
        my $other   = $get->(3);

        try {
            await $s->wait_for($failing);
        } catch ($error) {
            chomp $error;
            return "$error left " . $s->count;
        }

        return 'nothing';
    },
    wait_next => async sub ($s) {
        my @tasks = map { $s->schedule(resolved($_), "t$_") } 1 .. 4;
        await $s->wait_next(2);
        my $left = $s->count;
        await $s->wait_next(0);
        await $s->wait_next(1);

        return "left $left " . $s->count;
    },
    wait_idle => async sub ($s) {
        my $get = $s->schedule_function(get => async sub ($value) { return $value });

        my $chain = async sub ($value) {
            await $get->($value);
            await $get->($value + 10);
        };

        my @running = map { $chain->($_) } 1, 2;
        await $s->wait_idle;
        await all(@running);

        return 'left ' . $s->count;
    },
    # Nothing is scheduled yet when it starts to wait: all of them have to be candidates
    scheduled_while_waiting => async sub ($s) {
        my @seen;

        my $get = $s->schedule_function(
            get => async sub ($value) {
                push @seen, $value;
                return $value;
            }
        );

        my $waiting = $s->wait_next(5);
        my @first   = map { $get->($_) } 1 .. 3;
        await all(@first);
        my @others = map { $get->($_) } 4 .. 6;
        await $waiting;
        my $left = $s->count;
        await $s->wait_idle;
        await all(@others);

        return "@seen left $left";
    },
    scheduled_by_a_timer => async sub ($s) {
        my $get = $s->schedule_function(get => async sub ($value) { return $value });

        my $load = async sub ($base) {
            await later();
            my ($x, $y, $z) = await all(map { $get->($base + $_) } 1 .. 3);
            return $x + $y + $z;
        };

        my $first  = await $s->wait_for($load->(10));
        my $second = await $s->wait_for($load->(20));

        return "$first $second";
    },
    several_waits => async sub ($s) {
        my @ends;
        my $get = $s->schedule_function(get => async sub ($value) { return $value });

        my $chain = async sub ($name, $length) {
            for my $i (0 .. $length - 1) {
                await $get->("$name$i");
            }

            return $name;
        };

        my $wait = async sub ($name, $length) {
            push @ends, await $s->wait_for($chain->($name, $length));
            return;
        };

        await all($wait->('a', 1), $wait->('b', 2), $wait->('c', 3));

        return "@ends left " . $s->count;
    },
    failing => async sub ($s) {
        my $get = $s->schedule_function(
            get => async sub ($value) {
                die "odd $value\n" if $value % 2;
                return $value;
            }
        );

        my $describe = async sub ($value) {
            try {
                my $result = await $get->($value);
                return "ok $result";
            } catch ($error) {
                chomp $error;
                return "ko $error";
            }
        };

        my @running = map { $describe->($_) } 1 .. 4;
        await $s->wait_idle;

        return join ', ', await all(@running);
    },
    clones => async sub ($s) {
        my @orders;

        for my $scheduler ($s->FC_CLONE, $s->FC_CLONE, $s) {
            my $order = '';

            my $append = async sub ($value) {
                $order .= await $scheduler->schedule(resolved($value));
                return;
            };

            my @running = map { $append->($_) } 1 .. 6;
            await $scheduler->wait_idle;
            await all(@running);
            push @orders, $order;
        }

        return "@orders";
    },
);

# The deeper the calls, the more awaitables between the end of a task and what comes next
for my $depth (1, 2, 4, 6) {
    $programs{"depth_$depth"} = async sub ($s) {
        my $read  = $s->schedule_function(read => async sub ($value) { return $value });
        my $write = $s->schedule_function(write => async sub ($value) { return $value });

        my $nest;

        $nest = async sub ($level, $value) {
            return await $read->($value) if $level == 0;
            return await $nest->($level - 1, $value);
        };

        my $copy = async sub ($value) {
            my $result = await $nest->($depth, $value);
            await $write->($result);
        };

        my @running = map { $copy->($_) } 1 .. 3;
        await $s->wait_idle;
        await all(@running);

        return 'left ' . $s->count;
    };
}

sub run_program ($run) {
    my @texts;

    fc->assert(
        fc->property(
            fc->scheduler,
            async sub ($s) {
                my $result = await $run->($s);
                push @texts, shorten(describe($s, $result) =~ s/\\n"/"/gr);
                return;
            }
        ),
        seed     => 42,
        num_runs => $NUM_RUNS
    );

    return \@texts;
}

sub outcome ($d) { @$d{ qw(failed num_runs num_shrinks counterexample_path) } }

# Commands on a counter. A command cannot wait for a scheduled function: only one task is released at a time.
package Increment {
    sub new ($class, $step) { bless { step => $step }, $class }

    async sub check ($self, $model) { return $model->{count} < 9 }

    async sub run ($self, $model, $real) {
        $model->{count} += $self->{step};
        push @{ $real->{running} }, $real->{increment}->($self->{step});
        return;
    }

    sub to_string ($self) { "increment($self->{step})" }
}

package Reset {
    sub new ($class) { bless {}, $class }

    sub check ($self, $model) { $model->{count} > 0 }

    async sub run ($self, $model, $real) {
        $model->{count} = 0;
        die "too many\n" if @{ $real->{running} } > 3;    # a command failing by itself
        push @{ $real->{running} }, $real->{reset}->();
        return;
    }

    sub to_string ($self) { 'reset' }
}

sub run_commands ($seed) {
    my $last;

    my $commands = fc->commands(
        [ fc->integer(min => 1, max => 3)->map(sub ($step) { Increment->new($step) }), fc->constant(Reset->new) ],
        disable_replay_log => 1
    );

    my $d = fc->check(
        fc->property(
            fc->scheduler,
            $commands,
            async sub ($s, $cmds) {
                my $stored = 0;
                my $read   = $s->schedule_function(read => async sub { return $stored });

                my $write = $s->schedule_function(
                    write => async sub ($value) {
                        $stored = $value;
                        return;
                    }
                );

                my $increment = async sub ($step) {
                    my $value = await $read->();
                    await $write->($value + $step);
                };

                my $model = { count => 0 };
                my $real  = { running => [], increment => $increment, reset => sub { $write->(0) } };

                try {
                    await fc->scheduled_model_run($s, async sub { return { model => $model, real => $real } }, $cmds);
                    await all(@{ $real->{running} });
                    die "mismatch\n" if $stored != $model->{count};
                } catch ($error) {
                    chomp $error;
                    $last = shorten(describe($s, "$error $cmds"));
                    die "$error\n";
                }

                return;
            }
        ),
        seed => $seed
    );

    return [ outcome($d), $last ];
}

{
    programs => sub {
        return { map { $_ => run_program($programs{$_}) } keys %programs };
    },
    # Shrinking the number of increments, for a given order
    shrink => sub {
        my @out;

        for my $seed (42, 1, 2) {
            my $last;

            my $d = fc->check(
                fc->property(
                    fc->scheduler,
                    fc->integer(min => 1, max => 9),
                    async sub ($s, $count) {
                        my $stored = 0;
                        my $read   = $s->schedule_function(read => async sub { return $stored });

                        my $write = $s->schedule_function(
                            write => async sub ($value) {
                                $stored = $value;
                                return;
                            }
                        );

                        my $increment = async sub {
                            my $value = await $read->();
                            await $write->($value + 1);
                        };

                        my @running = map { $increment->() } 1 .. $count;
                        await $s->wait_idle;
                        await all(@running);
                        return 1 if $stored == $count;

                        $last = shorten(describe($s, $stored));
                        return 0;
                    }
                ),
                seed => $seed
            );

            push @out, [ outcome($d), $d->{counterexample}[1], $last ];
        }

        return \@out;
    },
    scheduler_for => sub {
        my @out;

        for my $ordering ([ 1, 2, 3 ], [ 3, 1, 2 ], [ 2, 3, 1 ]) {
            my $s = fc->scheduler_for($ordering);

            my $run = async sub {
                my $seen = '';

                my $append = async sub ($name) {
                    $seen .= await $s->schedule(resolved($name), $name);
                    return;
                };

                my @running = map { $append->($_) } qw(a b c);
                await $s->wait_idle;
                await all(@running);

                return $seen;
            };

            push @out, describe($s, wait_for($run->()));
        }

        return \@out;
    },
    scheduled_commands => sub { [ map { run_commands($_) } 42, 1, 2, 3 ] },
};
