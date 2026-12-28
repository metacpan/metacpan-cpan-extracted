use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# Condition variables and callbacks, without async subs

load_or_skip('AnyEvent');

sub later (@values) {
    my $condvar = AnyEvent->condvar;
    my $timer;

    $timer = AnyEvent->timer(
        after => 0.0001,
        cb    => sub {
            undef $timer;
            $condvar->send(@values);
        }
    );

    return $condvar;
}

# Increments a number several times, reading then writing it
sub increments ($is_fixed) {
    return (
        [ fc->scheduler, fc->integer(min => 1, max => 4) ],
        sub ($scheduler, $count) {
            my $stored = 0;
            my $read   = $scheduler->schedule_function(read => sub { later($stored) });

            my $write = $scheduler->schedule_function(
                write => sub ($value) {
                    $stored = $value;
                    later();
                }
            );

            my $increment = sub ($on_end) {
                $read->()->cb(sub ($condvar) {
                    $write->($condvar->recv + 1)->cb($on_end);
                });
            };

            if ($is_fixed) {
                my $next;
                $next = sub (@) { $increment->($next) if $count-- > 0 };
                my $expected = $count;
                $next->();
                $scheduler->wait_idle->recv;
                is $stored, $expected, 'stored';
            } else {
                $increment->(sub { }) for 1 .. $count;
                $scheduler->wait_idle->recv;
                is $stored, $count, 'stored';
            }
        }
    );
}

subtest 'race condition' => sub {
    my $events = intercept { property 'increments' => increments(0), seed => 42 };
    my $facets = $events->[0]->facet_data;
    ok !$facets->{assert}{pass}, 'found';
    like $facets->{info}[0]{details}, qr/pending|resolved'\),2\]$/m, 'shrunk';

    property 'fixed' => increments(1), num_runs => 40;
};

subtest outcome => sub {
    my $property = fc->property(fc->nat, sub ($n) { later($n < 5) });
    is fc->check($property)->{counterexample}, [5], 'waits for what it returns';

    my $fails = fc->property(
        fc->nat,
        sub ($n) {
            my $condvar = AnyEvent->condvar;
            $condvar->croak('failed');
            return $condvar;
        }
    );

    is fc->check($fails)->{error_instance}, "failed\n", 'error';

    my $d = fc->check(
        fc->property(fc->nat, sub ($n) { AnyEvent->condvar }),
        plugins        => [ fc->timeout(30) ],
        end_on_failure => 1
    );

    is $d->{error_instance}, 'Property timeout: exceeded limit of 30 milliseconds', 'timeout';
};

subtest 'failure given back by the scheduler' => sub {
    my $scheduler = fc->scheduler_for([1]);
    my $condvar   = AnyEvent->condvar;
    my $error;

    $condvar->croak('out of stock');

    $scheduler->schedule($condvar)
            ->cb(sub ($condvar) { $error = eval { $condvar->recv; 'none' } // $@ });

    $scheduler->wait_idle->recv;
    like $error, qr/^out of stock/, 'same reason';
};

subtest 'callback set by the code under test' => sub {
    my $scheduler = fc->scheduler_for([1]);
    my $condvar   = later('value');
    my @seen;
    $condvar->cb(sub ($condvar) { push @seen, 'first ' . $condvar->recv });
    $scheduler->schedule($condvar)->cb(sub ($condvar) { push @seen, 'second ' . $condvar->recv });
    $scheduler->wait_idle->recv;
    is \@seen, [ 'first value', 'second value' ], 'still called';
};

done_testing;
