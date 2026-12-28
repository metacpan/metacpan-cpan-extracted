use v5.36;
use lib 't/lib';
use Test2::V0;
use Test2::Tools::FastCheck;

# What parity.t cannot cover: errors, messages, seeds

my $lt50 = fc->property(fc->nat, sub ($n) { $n < 50 });

subtest 'number of runs' => sub {
    for ([ {}, 100 ], [ { num_runs => 7 }, 7 ], [ { num_runs => 0 }, 0 ]) {
        my ($params, $expected) = @$_;
        my $num_calls = 0;
        fc->assert(fc->property(fc->nat, sub ($n) { ++$num_calls }), $params);
        is $num_calls, $expected, "$expected runs";
    }
};

subtest 'outcome of the predicate' => sub {
    my %outcomes = (
        'undef'           => [ undef, 0 ],
        'true'            => [ !!1, 0 ],
        '1'               => [ 1, 0 ],
        'a string'        => [ 'ok', 0 ],
        'false'           => [ !!0, 1 ],
        '0'               => [ 0, 1 ],
        'an empty string' => [ '', 1 ],
    );

    for my $name (sort keys %outcomes) {
        my ($value, $failed) = @{ $outcomes{$name} };
        is fc->check(fc->property(fc->nat, sub ($n) { $value }))->{failed}, $failed,
           "returns $name";
    }

    is fc->check(fc->property(fc->nat, sub ($n) { return }))->{failed}, 0, 'returns nothing';

    is fc->check(
        fc->property(
            fc->nat,
            sub ($n) {
                my @empty;
                return @empty[ 0 .. -1 ];
            }
        )
    )->{failed}, 0, 'called in scalar context';

    for my $error ("oops\n", { code => 3 }, bless({}, 'My::Error')) {
        ref_is_or_eq(
            fc->check(fc->property(fc->nat, sub ($n) { die $error }))->{error_instance},
            $error
        );
    }

    $@ = 'untouched';
    fc->check($lt50);
    is $@, 'untouched', '$@ has been preserved';
};

sub ref_is_or_eq ($got, $expected) {
    ref $expected
        ? ref_is($got, $expected, 'error kept as is')
        : is($got, $expected, 'error kept as is');
}

subtest 'modified arguments' => sub {
    my $assigned = fc->check(fc->property(fc->constant(7), sub { $_[0] = 42; 0 }));
    is $assigned->{counterexample}, [7], 'assigning to $_[0] only changes the argument';

    my $runs   = 0;
    my $mapped = fc->nat(50)->map(sub { my $n = $_[0]; $_[0] = 1000; $n });
    my $small  = fc->property($mapped, sub ($n) { ++$runs > 1000 || $n < 10 });
    is fc->check($small, seed => 42)->{counterexample}, [10], 'the same in the function of map';

    my $chained = fc->chain_until(fc->constant(7), sub { $_[0] = 42; undef });
    is [ fc->sample($chained, 1) ], [7], 'and in the one of chain_until';

    # Containers are not copied: fast-check reports the same sorted array, with as many runs
    $runs = 0;
    my $sorting = fc->property(
        fc->array(fc->integer),
        sub ($numbers) {
            ++$runs;
            my @before = @$numbers;
            @$numbers = sort { $a <=> $b } @$numbers;
            return "@before" eq "@$numbers";
        }
    );
    my $sorted = [ [ -246443128, 0, 0, 0, 0, 0, 0, 440518484 ] ];
    is fc->check($sorting, seed => 42)->{counterexample}, $sorted, 'modified arrays are not copied';
    is $runs, 251, 'number of runs';
};

subtest 'report' => sub {
    my $error = dies { fc->assert($lt50, seed => 9, num_runs => 1000) };
    isa_ok $error, 'Test2::Tools::FastCheck::Failure';

    my $details = $error->run_details;

    is "$error", <<~MESSAGE, 'message';
        Property failed after $details->{num_runs} tests
        { seed => 9, path => "$details->{counterexample_path}", end_on_failure => 1 }
        Counterexample: [50]
        Shrunk $details->{num_shrinks} time(s)
        Got error: Property failed by returning false (end it with "return;" if its result is not meant to be checked)

        Hint: Increase the verbosity level to see more details about the run
        MESSAGE

    like $error->cause, qr/returning false/, 'cause';

    my $verbose = dies {
        fc->assert(
            fc->property(
                fc->nat(3),
                sub ($n) {
                    fc->pre($n != 1);
                    $n != 2;
                }
            ),
            seed    => 1,
            verbose => 2
        )
    };

    like $verbose, qr/^Execution summary:\n(?:[v!] \[\d\]\n)*x \[2\]\n(?:\. [v!] \[\d\]\n)*\z/m,
         'verbose => 2';
    unlike $verbose, qr/Hint/, 'no more hints';
    like dies { fc->assert($lt50, seed => 9, verbose => 1) },
         qr/^Encountered failures were:\n- \[\d+\]\n(?:- \[\d+\]\n)*- \[50\]\n/m, 'verbose => 1';

    like dies {
        fc->assert(fc->property(fc->nat, sub ($n) { fc->pre(0) }), seed => 4)
    },
         qr/\AFailed to run property, too many pre-condition failures encountered\n\{ seed => 4 \}\n\nRan 0 time\(s\)\nSkipped 10001 time\(s\)\n\nHint \(1\)/,
         'too many skips';

    my $broken = sub ($index, $store) {
        +{ before_all => sub { die "no database\n" } };
    };

    like dies { fc->assert($lt50, plugins => [$broken]) },
         qr/\AProperty could not start because plugin setup failed\nGot error: no database\n/,
         'failing plugin';

    my $quiet = dies {
        fc->assert(
            $lt50,
            no_default_plugins => 1,
            plugins            => [ fc->default_reporter(no_error_in_report => 1) ]
        )
    };

    unlike $quiet, qr/Got error/, 'no_error_in_report';
    ok lives { fc->assert($lt50, no_default_plugins => 1) },
          'nothing gets reported without the default reporter';
};

subtest 'replay' => sub {
    my $first = fc->check(fc->property(fc->constant(1), sub ($n) { 0 }));
    is fc->stringify($first->{counterexample_path}), '"0"', 'a path is a string';

    my $details = fc->check($lt50, seed => 1234);
    my @params  = (seed => $details->{seed}, path => $details->{counterexample_path});
    my $again   = fc->check($lt50, @params, end_on_failure => 1);

    is $again->{counterexample}, [50], 'starts from the counterexample';
    is $again->{num_runs}, 1, 'only one run';
    is [ fc->sample(fc->nat, @params, num_runs => 1) ], [50], 'sample';

    my $third = fc->property(fc->nat, sub ($n) { state $num_calls = 0; ++$num_calls != 3 });
    is fc->check($third, seed => 1, path => '4', end_on_failure => 1)->{counterexample_path}, '6',
       'the path of a failure after the one to start from';
    like dies { fc->assert($lt50, seed => 1, path => 'a:b') },
         qr/^Unable to replay, got invalid path=a:b at t\/runner\.t line \d+/, 'invalid path';
    like dies {
        fc->assert(fc->property(fc->constant(1), sub ($n) { 1 }), seed => 1, path => '0:0:0')
    }, qr/Unable to replay, got wrong path=0:0:0/, 'wrong path';
};

subtest 'seed' => sub {
    my %seeds = map { fc->check($lt50)->{seed} => 1 } 1 .. 20;
    is scalar keys %seeds, 20, 'a new one for each run';
    ok !(grep { $_ != int $_ || abs $_ > 2 ** 31 } keys %seeds), 'signed 32-bit integers';
    srand 42;

    my $expected = rand;
    srand 42;
    fc->check($lt50);
    is rand, $expected, 'the random numbers of the test are left untouched';
};

subtest 'custom random generator' => sub {
    my @seeds;
    my $random_type = sub ($seed) {
        push @seeds, $seed;
        Test2::Tools::FastCheck::Random::XorShift128Plus->new($seed + 1);
    };

    is [ fc->sample(fc->nat, seed => 4, random_type => $random_type) ],
       [ fc->sample(fc->nat, seed => 5) ], 'used to produce the values';
    is \@seeds, [4], 'received the seed';
};

subtest 'global configuration' => sub {
    fc->configure_global(num_runs => 3, seed => 8);
    is fc->read_configure_global, { num_runs => 3, seed => 8 }, 'read';
    is scalar(my @values = fc->sample(fc->nat)), 3, 'applied';
    is scalar(@values = fc->sample(fc->nat, num_runs => 5)), 5, 'overridden';
    fc->reset_configure_global;
    is fc->read_configure_global, {}, 'reset';
    like dies { fc->configure_global(numRuns => 3) }, qr/unknown constraint 'numRuns'/, 'typo';
};

subtest 'sample and statistics' => sub {
    is scalar(my @values = fc->sample(fc->nat, 12)), 12, 'shorthand for num_runs';
    is [ fc->sample(fc->nat, seed => 1, num_runs => 4) ],
       [ (fc->sample(fc->nat, seed => 1, num_runs => 9))[ 0 .. 3 ] ], 'same beginning';

    my $num_calls = 0;
    my $property  = fc->property(fc->nat, sub ($n) { ++$num_calls });

    fc->sample($property, num_runs => 5, no_predicate_execution => 1);
    is $num_calls, 0, 'no_predicate_execution';

    my $parity = sub ($n) { $n % 2 ? 'odd' : 'even' };
    my $counts = fc->statistics(fc->nat, $parity, seed => 1);
    is $counts->{num_values}, 100, 'statistics of an arbitrary';
    is fc->statistics(fc->property(fc->nat, sub ($n) { 1 }), $parity, seed => 1), $counts,
       'the same with a property';
    is fc->statistics(fc->nat, fc->constant(1), sub (@values) { scalar @values }, num_runs => 3),
       { counts => { 2 => 3 }, num_values => 3 }, 'and with several arbitraries';

    my $output = '';
    {
        open my $fh, '>', \$output or die;
        my $stdout = select $fh;
        fc->log_statistics({ counts => { short => 3, longer => 97 }, num_values => 100 });
        select $stdout;
    }

    is $output, "longer..97.00%\nshort....3.00%\n", 'log_statistics';
};

subtest 'invalid usages' => sub {
    like dies {
        fc->assert(sub { 1 })
    }, qr/^fc->assert expects to receive a property.* at t\/runner\.t line/, 'assert';

    like dies { fc->property(fc->nat) },
         qr/^fc->property expects its last parameter to be a code reference/, 'no predicate';
    like dies {
        fc->property(3, sub { 1 })
    }, qr/^fc->property expects to receive only arbitraries/, 'not an arbitrary';

    like dies { fc->assert($lt50, num_run => 3) },
         qr/^fc->assert received an unknown constraint 'num_run'/, 'typo';
    like dies { fc->assert($lt50, seed => 'abc') }, qr/seed to be a number/, 'seed';
    like dies { fc->sample('nat') },
         qr/^fc->sample expects to receive an arbitrary or a property/, 'sample';
    like dies { fc->statistics(fc->nat) }, qr/^fc->statistics expects a function/, 'statistics';
};

done_testing;
