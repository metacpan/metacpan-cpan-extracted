use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

# With fewer runs than by default, some of the expected failures may not be found
delete $ENV{FAST_CHECK_NUM_RUNS};

sub outcome ($code) {
    my $events = intercept(\&$code);
    is scalar @$events, 1, 'exactly one event' or diag explain($events);

    my $facets = $events->[0]->facet_data;

    return {
        name => $facets->{assert}{details},
        pass => $facets->{assert}{pass},
        line => $facets->{trace}{frame}[2],
        diag => join("\n", map { $_->{details} } @{ $facets->{info} // [] }),
        todo => scalar @{ $facets->{amnesty} // [] },
    };
}

sub explain ($v) { fc->stringify($v) }

subtest success => sub {
    my $result;

    is outcome(sub {
        $result = property
           'reverse' => [ fc->array(fc->nat) ],
           sub ($numbers) { is [ reverse reverse @$numbers ], $numbers }
    }),
       { name => 'reverse', pass => T(), line => E(), diag => '', todo => 0 },
       'one passing assertion, whatever the number of runs';

    ok $result, 'returns true';
};

subtest failure => sub {
    my ($result, $assertion_line);
    my $first_line = __LINE__;

    my $got = outcome(sub {
        $result = property
                'small' => [ fc->nat ],
                sub ($n) {
            $assertion_line = __LINE__ + 1;
            cmp_ok $n, '<', 50, 'less than 50';
        }, seed => 42;
    });

    my $last_line = __LINE__;

    ok !$result, 'returns false';
    is $got->{pass}, F(), 'one failing assertion';
    is $got->{name}, 'small', 'name';
    ok $first_line < $got->{line} && $got->{line} < $last_line,
       'reported where the property has been written';
    like $got->{diag},
         qr/^\{ seed => 42, path => "[0-9:]+", end_on_failure => 1 \}\nCounterexample: \[50\]\nShrunk \d+ time/m,
         'counterexample';

    like $got->{diag},
         qr/^Failed assertion 'less than 50' at \Q$0\E line $assertion_line\.\n\+-/m,
         'diagnostics of the assertion';

    is scalar(() = $got->{diag} =~ /Failed assertion/g), 1, 'only the ones of the last run';
};

subtest exception => sub {
    my $got = outcome(sub {
        property 'dies' => [ fc->nat ], sub ($n) {
            ok 1;
            die "too big: $n\n" if $n > 9;
        }
    });

    is $got->{pass}, F(), 'fails';
    like $got->{diag}, qr/^Got error: too big: 10$/m, 'error';
};

subtest 'nested assertions' => sub {
    my $got = outcome(sub {
        property 'outer' => [ fc->nat ], sub ($n) {
            subtest first  => sub { ok 1, 'fine' };
            subtest second => sub { ok $n < 5, 'inner' };
        };
    });

    is $got->{pass}, F(), 'a failing subtest makes the run fail';
    like $got->{diag}, qr/^Counterexample: \[5\]$/m, 'counterexample';
    like $got->{diag}, qr/^Got error: Failed assertion 'inner' at/m,
         'reports the innermost failure';
    unlike $got->{diag}, qr/'fine'|'second'/, 'and nothing else';
};

subtest 'preconditions' => sub {
    is outcome(sub {
        property 'pre' => [ fc->nat, fc->nat ], sub ($n, $m) {
            fc->pre($n >= $m);
            ok $n - $m >= 0;
        }
    })->{pass}, T(), 'skips';

    like outcome(sub {
        property 'pre' => [ fc->nat ], sub ($n) {
            fc->pre(0);
            ok 1;
        }
    }),
         { pass => F(), diag => qr/too many pre-condition failures/ }, 'too many skips';
};

subtest 'return value' => sub {
    is outcome(sub {
        property 'x' => [ fc->nat ], sub ($n) {
            ok 1;

            if ($n < 0) {
                ok 1;
            }
        }
    })->{pass}, T(), 'ignored';

    like outcome(sub { property 'x' => [ fc->nat ], sub ($n) { $n < 0 } }),
         { pass => F(), diag => qr/No assertions have been executed/ },
         'at least one assertion is required';
};

subtest todo => sub {
    my $got = outcome(sub {
        my $todo = todo 'later';
        property 'x' => [ fc->nat ], sub ($n) { ok 0 }
    });

    is $got, hash {
        field pass => F();
        field todo => 1;
        etc
    }, 'the property can be a todo';

    is outcome(sub {
        property 'x' => [ fc->nat ], sub ($n) {
            my $todo = todo 'later';
            ok 0;
        }
    })->{pass}, T(), 'and its assertions too';
};

subtest parameters => sub {
    my @seen;
    outcome(sub {
        property 'x' => [ fc->nat ], sub ($n) {
            push @seen, $n;
            ok 1;
        }, seed => 3, num_runs => 5;
    });

    is \@seen, [ fc->sample(fc->nat, seed => 3, num_runs => 5) ],
       'same parameters as fc->assert';
    like dies {
        property 'x' => [ fc->nat ], sub ($n) { ok 1 }, num_run => 5
    }, qr/unknown constraint 'num_run' at \Q$0\E line/, 'typo';

    like dies {
        property 'x' => fc->nat, sub ($n) { ok 1 }
    }, qr/^property expects an array reference of arbitraries at \Q$0\E line/, 'arbitraries';
};

subtest 'number of runs from the environment' => sub {
    my $count = sub (@params) {
        my $num_runs = 0;
        outcome(sub { property 'x' => [ fc->nat ], sub ($n) { ok ++$num_runs }, @params });
        return $num_runs;
    };

    local $ENV{FAST_CHECK_NUM_RUNS} = 7;
    is $count->(), 7, 'default';
    is $count->(num_runs => 3), 3, 'the property has the last word';
    is $count->({ num_runs => 3 }), 3, 'hash reference';
    is $count->(num_runs => undef), 7, 'undefined parameter';

    fc->configure_global(num_runs => 5);
    is $count->(), 7, 'precedence over the global configuration';
    $ENV{FAST_CHECK_NUM_RUNS} = '';
    is $count->(), 5, 'empty';
    fc->reset_configure_global;

    for my $invalid ('0', '-1', '1.5', 'many', "5\n") {
        $ENV{FAST_CHECK_NUM_RUNS} = $invalid;
        like dies { $count->() },
             qr/^FAST_CHECK_NUM_RUNS expects a positive integer, got '\Q$invalid\E' at \Q$0\E line/,
             fc->stringify($invalid);
    }
};

property 'usable at the top level' => [ fc->string, fc->string ], sub ($x, $y) {
    is length($x . $y), length($x) + length($y), 'length of the concatenation';
};

done_testing;
