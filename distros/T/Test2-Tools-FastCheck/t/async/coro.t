use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# Threads waiting for condition variables

load_or_skip('AnyEvent', 'Coro', 'Coro::AnyEvent', 'Coro::Semaphore');

sub increments ($is_fixed) {
    return (
        [ fc->scheduler, fc->integer(min => 1, max => 4) ],
        sub ($scheduler, $count) {
            my $stored = 0;
            my $lock   = Coro::Semaphore->new;

            my $read = $scheduler->schedule_function(
                read => sub {
                    my $condvar = AnyEvent->condvar;
                    $condvar->send($stored);
                    return $condvar;
                }
            );

            my $write = $scheduler->schedule_function(
                write => sub ($value) {
                    $stored = $value;
                    my $condvar = AnyEvent->condvar;
                    $condvar->send;
                    return $condvar;
                }
            );

            my @threads = map {
                Coro::async(sub {
                    my $guard = $is_fixed ? $lock->guard : undef;
                    my $value = $read->()->recv;
                    $write->($value + 1)->recv;
                });
            } 1 .. $count;

            Coro::cede();
            $scheduler->wait_idle->recv;
            is $stored, $count, 'stored';
        }
    );
}

my $events = intercept { property 'increments' => increments(0), seed => 42 };
my $facets = $events->[0]->facet_data;
ok !$facets->{assert}{pass}, 'race condition found';
like $facets->{info}[0]{details}, qr/'\),2\]$/m, 'shrunk';

property 'fixed' => increments(1), num_runs => 40;

done_testing;
