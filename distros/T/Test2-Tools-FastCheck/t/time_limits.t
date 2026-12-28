use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

# With a clock which only moves when the runs say so. t/real_time_limits.t uses the real one.

my $now  = 1000;
my $mock = mock 'Test2::Tools::FastCheck::Plugin' => (override => [ _now_ms => sub { $now } ]);

# Each run lasts for the number of milliseconds given by $duration_of
my sub lasting ($duration_of) {
    return fc->property(
        fc->nat(9),
        sub ($n) {
            $now += $duration_of->($n);
            1;
        }
    );
}

subtest timeout => sub {
    my @options = (seed => 1, plugins => [ fc->timeout(20) ]);

    is fc->check(lasting(sub ($n) { 19.9 }), @options)->{failed}, 0, 'just before the limit';

    my $details = fc->check(lasting(sub ($n) { $n > 3 ? 20 : 1 }), @options);
    is $details->{counterexample}[0], 4, 'the smallest value reaching the limit';
    is $details->{error_instance}, 'Property timeout: exceeded limit of 20 milliseconds', 'error';
};

subtest interrupt_after_time_limit => sub {
    my $run = lasting(sub ($n) { 10 });

    my sub check_with (@options) {
        my $plugin = fc->interrupt_after_time_limit(@options);
        return fc->check($run, num_runs => 8, plugins => [$plugin]);
    }

    like check_with(50), { failed => 0, interrupted => 1, num_runs => 5 }, 'no run after the limit';

    like check_with(41), { failed => 0, interrupted => 1, num_runs => 5 },
         'a run which has started goes to its end';

    like check_with(80), { failed => 0, interrupted => 0, num_runs => 8 }, 'enough time';
};

subtest 'errors of interrupt_after_time_limit' => sub {
    my sub error_of ($property, $limit, @options) {
        return dies {
            fc->assert(
                $property,
                seed     => 1,
                num_runs => 8,
                plugins  => [ fc->interrupt_after_time_limit($limit, @options) ]
            );
        };
    }

    my $run    = lasting(sub ($n) { 10 });
    my @strict = (fail_on_interrupt => 1);

    is error_of($run, 50), undef, 'interrupted';

    like error_of($run, 50, @strict), qr/^Property interrupted after 5 tests\n\{ seed => 1 \}/,
         'fail_on_interrupt';

    is error_of($run, 80, @strict), undef, 'enough time';
    like error_of($run, 0), qr/^Property interrupted after 0 tests/, 'not a single run';
};

subtest 'failure without the time to shrink it' => sub {
    my $property = fc->property(
        fc->nat(1000),
        sub ($n) {
            return 1 if $n <= 300;
            $now += 10;
            die "wrong\n";
        }
    );

    my sub options_with ($limit) {
        my $plugin = fc->interrupt_after_time_limit($limit, fail_on_interrupt => 1);
        return (seed => 2, plugins => [$plugin]);
    }

    is fc->check($property, options_with(10_000))->{counterexample}, [301], 'enough time';

    my $details = fc->check($property, options_with(25));
    like $details, { failed => 1, interrupted => 1 }, 'interrupted while shrinking';
    ok $details->{counterexample}[0] > 301, 'not shrunk to the end';

    like dies { fc->assert($property, options_with(25)) }, qr/^Property failed after/,
         'reported as a failure';
};

subtest 'interrupted by something else' => sub {
    my @plugins = (
        fc->interrupt_after_time_limit(50),
        fc->interrupt_after_time_limit(90, fail_on_interrupt => 1)
    );

    for my $order ([ 0, 1 ], [ 1, 0 ]) {
        my $started = $now;
        my @options = (num_runs => 8, plugins => [ @plugins[@$order] ]);

        ok lives { fc->assert(lasting(sub ($n) { 10 }), @options) },
              'the plugin which fails is not the one which interrupts';

        is $now - $started, 50, 'interrupted by the other one';
    }
};

done_testing;
