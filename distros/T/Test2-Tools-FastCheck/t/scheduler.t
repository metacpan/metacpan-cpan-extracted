use v5.36;
use lib 't/lib';
use Test2::V0;
use Test2::Tools::FastCheck;
use TinyPromise;

# Without any library: TinyPromise plays the role of a class unknown to the port. See t/async for the
# other ones.

sub scheduler_for ($ordering) { fc->scheduler_for($ordering, future_class => 'TinyPromise') }

sub text_of ($scheduler) { "$scheduler" }

# Lets everything progress, as the end of a run does
sub settle ($promise) { TinyPromise::wait_for($promise) }

subtest register_awaitable => sub {
    my $d = fc->check(fc->property(fc->nat, sub ($n) { TinyPromise->new }), end_on_failure => 1);
    like $d->{error_instance},
         qr/Cannot wait for instances of TinyPromise.*fc->register_awaitable/,
         'a class which is not registered is an error';

    like dies { fc->register_awaitable('TinyPromise', then => sub { }, wait => sub { }) },
         qr/expects a function called 'defer'/, 'missing function';
    like dies { fc->register_awaitable('TinyPromise', when => sub { }) }, qr/unknown constraint 'when'/, 'unknown one';

    fc->register_awaitable(
        'TinyPromise',
        then  => sub ($promise, $on_done, $on_fail) { $promise->then($on_done, $on_fail) },
        defer => sub ($like) {
            my $promise = TinyPromise->new;

            return (
                $promise,
                sub (@results) { $promise->resolve(@results) },
                sub ($error, @) { $promise->reject($error) }
            );
        },
        wait => \&TinyPromise::wait_for,
    );

    $d = fc->check(fc->property(fc->nat, sub ($n) { TinyPromise->resolved($n < 5) }));
    is $d->{counterexample}, [5], 'registered';

    my sub register ($class, $result) {
        fc->register_awaitable(
            $class,
            then  => sub { },
            defer => sub { },
            wait  => sub ($value) { $result }
        );
    }

    my sub result_of ($class) {
        return Test2::Tools::FastCheck::Awaitable::wait_for(bless [], $class);
    }

    register('My::Awaitable', 'first');
    register('My::Other', 'other');
    register('My::Awaitable', 'second');
    is result_of('My::Awaitable'), 'second', 'registered again';
    is result_of('My::Other'), 'other', 'the other classes are kept';
};

subtest 'class of the awaitables without any clue' => sub {
    my sub kind_with (@files) {
        local @INC{@files} = @files;
        return Test2::Tools::FastCheck::Awaitable::default_kind();
    }

    my @loaded =
            grep { $INC{$_} } qw(Future.pm Mojo/Promise.pm Promise/XS.pm Promises.pm AnyEvent.pm);

    is \@loaded, [], 'none of them is loaded by this test';

    is kind_with(), undef, 'nothing is loaded';
    is kind_with('Promises.pm'), 'Promises::Promise', 'the only one';
    is kind_with('Promises.pm', 'AnyEvent.pm'), 'Promises::Promise', 'AnyEvent as its event loop';
    is kind_with('AnyEvent.pm'), 'AnyEvent::CondVar', 'AnyEvent alone';
    is kind_with('Promises.pm', 'Future.pm'), undef, 'no way to choose';
    is kind_with('Promises.pm', 'Future.pm', 'AnyEvent.pm'), undef, 'AnyEvent does not help';
};

subtest schedule => sub {
    my $s = scheduler_for([ 2, 1, 3 ]);
    my @seen;

    my @callbacks = (sub ($v) { push @seen, $v }, sub ($error) { push @seen, "error $error" });

    $s->schedule(TinyPromise->resolved('a'), 'first', { some => 'metadata' })->then(@callbacks);
    $s->schedule(TinyPromise->rejected("b\n"), 'second')->then(@callbacks);
    $s->schedule('not a promise')->then(@callbacks);
    $s->schedule(TinyPromise->resolved);

    is $s->count, 4, 'count';
    is \@seen, [], 'nothing is released yet';
    settle($s->wait_next(3));
    is $s->count, 1, 'released three of them';
    is \@seen, [ "error b\n", 'a', 'not a promise' ], 'the outcomes are kept, in the requested order';

    is text_of($s), <<~'TEXT' =~ s/\n\z//r, 'text';
        fc->scheduler_for('
        -> [task2] promise::second rejected with value "b\\n"
        -> [task1] promise::first resolved with value "a"
        -> [task3] promise resolved with value "not a promise"
        -> [task4] promise pending')
        TEXT

    is [ ($s->report)[ 1, 3 ] ],
       [
           {
               type     => 'promise',
               id       => 1,
               label    => 'first',
               metadata => { some => 'metadata' },
               status   => 'resolved',
               value    => '"a"',
           },
           {
               type     => 'promise',
               id       => 4,
               label    => '',
               metadata => undef,
               status   => 'pending',
               value    => undef,
           },
       ],
       'report';
};

sub named ($value) { TinyPromise->resolved($value) }

subtest schedule_function => sub {
    my $s = scheduler_for([ 1, 2, 3 ]);
    $s->schedule_function(\&named)->('it\'s');
    $s->schedule_function(sub ($x, $y) { $x + $y })->(1, 2);
    $s->schedule_function(other => sub { die "at once\n" });
    $s->schedule_function(other => \&named)->([ 1, 'a' ]);
    settle($s->wait_idle);

    is text_of($s), <<~'TEXT' =~ s/\n\z//r, 'names, arguments and results';
        fc->scheduler_for('
        -> [task1] function::named("it\'s") resolved with value "it\'s"
        -> [task2] function::(1,2) resolved with value 3
        -> [task3] function::other([1,"a"]) resolved with value [1,"a"]')
        TEXT

    like dies { $s->schedule_function('name') }, qr/code reference/, 'not a function';
    is dies { $s->schedule_function(sub { die "at once\n" })->() }, "at once\n",
         'an error thrown before any promise is not held';
    is $s->count, 0, 'nor scheduled';
};

subtest schedule_sequence => sub {
    my $s = scheduler_for([ 1, 3, 4, 2, 5 ]);
    my @seen;
    my $step = sub ($name) { sub { push @seen, $name; TinyPromise->resolved } };

    my $sequence = $s->schedule_sequence(
        [ $step->('a'), { label => 'b', builder => $step->('b') }, \&named_step ]
    );
    ok !$sequence->done, 'not done';
    is $s->count, 1, 'the next steps are scheduled one by one';

    $s->schedule('x');    # task 2
    settle($s->wait_next(2));
    is \@seen, [ 'a', 'b' ], 'steps';
    ok !$sequence->done, 'still not done';
    settle($s->wait_idle);
    ok $sequence->done, 'done';
    ok !$sequence->faulty, 'not faulty';
    is settle($sequence->task), { done => T(), faulty => F() }, 'task';
    like text_of($s), qr/\[task4\] sequence::named_step resolved/, 'name of the function';

    $s        = scheduler_for([ 1, 2 ]);
    $sequence = $s->schedule_sequence([ $step->('a'), sub { die "boom\n" }, $step->('never') ]);
    settle($s->wait_idle);
    ok $sequence->faulty, 'faulty';
    ok !$sequence->done, 'faulty: not done';
    is \@seen, [ 'a', 'b', 'a' ], 'stops at the first failure';
};

sub named_step () { TinyPromise->resolved }

subtest 'wait_for' => sub {
    my $s = scheduler_for([ 3, 1, 2 ]);
    my @released;

    for my $name (qw(a b c)) {
        $s->schedule($name)->then(sub ($v) { push @released, $v }, sub { });
    }

    is settle($s->wait_for(TinyPromise->resolved('there'))), 'there', 'already there';
    is \@released, [], 'nothing to release in this case';

    my $promise = TinyPromise->new;
    $s->schedule('d');
    my $waiting = $s->wait_for($promise);
    TinyPromise::later(sub { $promise->resolve('ended') });
    is settle($waiting), 'ended', 'settled by something else';

    is dies { settle($s->wait_for(TinyPromise->rejected("failed\n"))) }, "failed\n", 'failure';
};

subtest scheduler_for => sub {
    my $s = scheduler_for([1]);
    $s->schedule('a') for 1 .. 2;
    like dies { settle($s->wait_idle) }, qr/too many tasks/, 'more tasks than expected';

    $s = scheduler_for([5]);
    $s->schedule('a');
    like dies { settle($s->wait_idle) }, qr/task 5 is not scheduled/, 'unknown task';

    $s = scheduler_for(<<~'TEXT');
        -> [task2] promise pending
           [task1] promise::[task3] resolved with value "[task4]"
        TEXT
    $s->schedule($_) for 'a', 'b';
    settle($s->wait_idle);
    is [ map { $_->{id} } $s->report ], [ 2, 1 ], 'from a text';

    is text_of(scheduler_for([])), 'fc->scheduler_for([])', 'empty';
    like dies { fc->scheduler_for('anything') }, qr/expects an array reference of identifiers/, 'wrong text';
};

subtest scheduler => sub {
    my $order = sub ($s) {
        my $order = '';
        $s->schedule($_)->then(sub ($v) { $order .= $v }, sub { }) for 'a' .. 'h';
        settle($s->wait_idle);
        return $order;
    };

    my %seen;

    fc->assert(
        fc->property(
            fc->scheduler(future_class => 'TinyPromise'),
            sub ($s) {
                my @orders = map { $order->($_) } $s->FC_CLONE, $s->FC_CLONE, $s;
                ++$seen{ $orders[0] };
                return $orders[0] eq $orders[1] && $orders[1] eq $orders[2];
            }
        )
    );

    ok keys %seen > 90, 'various orders, the same for all the clones';

    my $property = fc->property(
        fc->scheduler(future_class => 'TinyPromise'),
        fc->integer(min => 2, max => 12),
        sub ($s, $count) {
            my @seen;
            $s->schedule($_)->then(sub ($v) { push @seen, $v }, sub { }) for 1 .. $count;
            settle($s->wait_idle);
            return $count < 6 && $seen[0] == 1;
        }
    );

    my $d      = fc->check($property, seed => 1);
    my $replay = fc->check($property, seed => 1, path => $d->{counterexample_path}, end_on_failure => 1);
    is fc->stringify($replay->{counterexample}), fc->stringify($d->{counterexample}),
       'replayed from its seed and path';

    my ($scheduler) = fc->sample(fc->scheduler, 1);
    like dies { $scheduler->wait_idle }, qr/fc->scheduler\(future_class => \.\.\.\)/,
         'cannot guess what to return';
    like dies { fc->scheduler(act => sub { }) }, qr/unknown constraint 'act'/, 'act is not available';
};

subtest 'many tasks' => sub {
    my $warnings = warnings {
        my $s = scheduler_for([ 1 .. 500 ]);
        $s->schedule($_) for 1 .. 500;
        settle($s->wait_idle);
        is $s->count, 0, 'all released';
    };

    is $warnings, [], 'no deep recursion';
};

subtest model_run => sub {
    my $command = mock({} => add => [ check => sub { 1 }, run => sub { TinyPromise->resolved } ]);

    my $d = fc->check(
        fc->property(
            fc->commands([ fc->constant($command) ])->filter(sub ($commands) { $commands->commands }),
            sub ($commands) { fc->model_run(sub { +{} }, $commands) }
        ),
        end_on_failure => 1
    );

    like $d->{error_instance},
         qr/cannot wait for asynchronous commands, use fc->async_model_run/, 'refuses promises';
};

done_testing;
