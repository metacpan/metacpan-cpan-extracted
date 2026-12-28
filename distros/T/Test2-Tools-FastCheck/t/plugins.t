use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

subtest 'life cycle' => sub {
    my @log;

    my $run = fc->property(
        fc->nat,
        sub ($n) {
            push @log, 'run';
            die "run\n";
        }
    );

    my $d = fc->check(
        $run,
        end_on_failure => 1,
        plugins        => [
            fc->before_each(sub {
                push @log, 'before';
                return;
            }),
            fc->after_each(sub { push @log, 'after' })
        ]
    );

    is \@log, [ qw(before run after) ], 'after_each gets called even if the run failed';
    is $d->{error_instance}, "run\n", 'error of the run';

    @log = ();

    $d = fc->check(
        $run,
        end_on_failure => 1,
        plugins        => [
            fc->before_each(sub { sub { push @log, 'teardown' } }),
            fc->before_each(sub { die "before\n" }),
            fc->after_each(sub { push @log, 'after' })
        ]
    );

    is \@log, [ qw(after teardown) ],
       'the run is not executed when before_each fails, but what has been set up is cleaned';
    is $d->{error_instance}, "before\n", 'error of before_each';

    $d = fc->check(
        fc->property(fc->nat, sub ($n) { 1 }),
        plugins => [ fc->after_each(sub { die "after\n" }) ]
    );

    is $d->{error_instance}, "after\n", 'error of after_each';
};

subtest 'order of the plugins' => sub {
    my @log;

    my sub logged ($text) {
        sub {
            push @log, $text;
            return;
        }
    }

    my $around = sub ($index, $store) {
        +{
            decorate_run => sub ($nested_run) {
                sub ($value) {
                    push @log, 'start';
                    my $result = $nested_run->($value);
                    push @log, 'end';
                    return $result;
                }
            }
        };
    };

    fc->assert(
        fc->property(fc->nat, sub ($n) { push @log, 'run' }),
        num_runs => 1,
        plugins  => [
            fc->before_each(logged('before 1')),
            fc->after_each(logged('after 1')),
            fc->before_each(logged('before 2')),
            fc->after_each(logged('after 2')),
            $around,
            fc->before_each(logged('before 3')),
            fc->after_each(logged('after 3'))
        ]
    );

    is \@log,
       [
           'before 1',
           'before 2',
           'start',
           'before 3',
           'run',
           'after 3',
           'end',
           'after 2',
           'after 1'
       ],
       'after_each: from the last one to the first one';
};

subtest 'global plugins' => sub {
    my @log;

    my $plugin = sub ($name) {
        sub ($index, $store) {
            +{
                before_all           => sub { push @log, "before $name" },
                after_all            => sub { push @log, "after $name" },
                on_all_runs_complete => sub ($d) { push @log, "complete $name" },
            };
        }
    };

    fc->install_global_plugin($plugin->('post'), 'post');
    fc->install_global_plugin($plugin->('pre'));
    fc->assert(fc->property(fc->nat, sub ($n) { 1 }), plugins => [ $plugin->('local') ]);

    is \@log,
       [
           map({ "before $_" } qw(pre local post)),
           map({ "complete $_" } qw(pre local post)),
           map({ "after $_" } qw(post local pre))
       ],
       'order';

    @log = ();
    fc->assert(fc->property(fc->nat, sub ($n) { 1 }), no_global_plugins => 1);
    is \@log, [], 'no_global_plugins';
    fc->reset_global_plugins;
};

subtest 'errors of the plugins' => sub {
    my $called = 0;

    my $error = dies {
        fc->assert(
            fc->property(fc->nat, sub ($n) { 1 }),
            plugins => [
                sub ($index, $store) {
                    +{ on_all_runs_complete => sub ($d) { die "first\n" } };
                },
                sub ($index, $store) {
                    +{
                        on_all_runs_complete => sub ($d) {
                            ++$called;
                            die "second\n";
                        },
                        after_all => sub { ++$called }
                    };
                },
            ]
        );
    };

    is $error, "first\n", 'the first error is reported';
    is $called, 2, 'all the callbacks are called';
};

subtest 'equal values' => sub {
    my $changing = fc->array(fc->constant(1), min_length => 1, max_length => 1);
    my $calls    = 0;

    fc->check(
        fc->property(
            $changing,
            sub ($items) {
                ++$calls;
                push @$items, $calls if $calls < 3;
                1;
            }
        ),
        num_runs => 10,
        plugins  => [ fc->ignore_equal_values ]
    );

    is $calls, 3, 'runs again when the previous run altered the value';

    my $d = fc->check(
        fc->property(fc->boolean, sub ($b) { 1 }),
        num_runs => 5,
        plugins  => [ fc->skip_equal_values ]
    );

    is $d, hash {
        field failed      => 1;
        field interrupted => 1;
        field num_runs    => 2;
        etc
    }, 'not enough distinct values';
};

done_testing;
