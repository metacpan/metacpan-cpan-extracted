use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# A class unknown to the port, described as in the documentation

load_or_skip('AnyEvent', 'Promise::ES6');
Promise::ES6::use_event('AnyEvent');

open my $fh, '<', $INC{'Test2/Tools/FastCheck.pm'} or die $!;

my ($code) = do {
    local $/;
    <$fh>;
}
    =~ /^    (fc->register_awaitable\(.*?^    \);)/ms;

eval "$code; 1" or die $@;

sub later (@values) {
    return Promise::ES6->new(sub ($done, $fail) {
        my $timer;

        $timer = AnyEvent->timer(
            after => 0.0001,
            cb    => sub {
                undef $timer;
                $done->(@values);
            }
        );
    });
}

my $d = fc->check(fc->property(fc->nat, sub ($n) { later($n < 5) }));
is $d->{counterexample}, [5], 'waits for it';

$d = fc->check(
    fc->property(fc->nat, sub ($n) { Promise::ES6->reject("failed\n") }),
    end_on_failure => 1
);

is $d->{error_instance}, "failed\n", 'error';

my %orders;

fc->assert(
    fc->property(
        fc->scheduler,
        sub ($scheduler) {
            my $order = '';

            my @tasks = map {
                $scheduler->schedule(later($_))->then(sub ($value) { $order .= $value })
            } 1 .. 3;

            return $scheduler->wait_idle->then(sub (@) {
                ++$orders{$order};
                return length $order == 3;
            });
        }
    )
);

is scalar(keys %orders), 6, 'all the possible orders';

done_testing;
