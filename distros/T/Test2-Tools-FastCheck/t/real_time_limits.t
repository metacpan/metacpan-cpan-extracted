use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;
use Time::HiRes qw(sleep);

# Apart from the others: these ones depend on the speed of the computer, which makes them unusable
# for the mutation tests. See t/time_limits.t for the details.

subtest 'timeout' => sub {
    my $d = fc->check(
        fc->property(
            fc->nat(9),
            sub ($n) {
                sleep 0.03 if $n > 3;
                1;
            }
        ),
        seed    => 1,
        plugins => [ fc->timeout(20) ]
    );

    is $d->{error_instance}, 'Property timeout: exceeded limit of 20 milliseconds', 'error';
    ok $d->{counterexample}[0] > 3, 'counterexample';
};

subtest 'interrupt_after_time_limit' => sub {
    my $slow = fc->property(
        fc->nat,
        sub ($n) {
            sleep 0.02;
            1;
        }
    );

    my $d = fc->check($slow, plugins => [ fc->interrupt_after_time_limit(50) ]);

    is $d, hash {
        field failed      => 0;
        field interrupted => 1;
        field num_runs    => D();
        etc
    }, 'interrupted without failing';

    ok 1 <= $d->{num_runs} && $d->{num_runs} <= 4, 'number of runs';

    like dies {
        fc->assert(
            $slow,
            plugins => [ fc->interrupt_after_time_limit(50, fail_on_interrupt => 1) ]
        )
    }, qr/^Property interrupted after \d tests\n\{ seed => -?\d+ \}/, 'fail_on_interrupt';

    like dies { fc->assert($slow, plugins => [ fc->interrupt_after_time_limit(0) ]) },
         qr/^Property interrupted after 0 tests/, 'not a single run';
    like dies {
        fc->assert($slow, max_skips_per_run => 0, plugins => [ fc->interrupt_after_time_limit(0) ])
    }, qr/^Property interrupted after 0 tests/, 'which is not too many skips';
};

done_testing;
