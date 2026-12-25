use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# Most of the async subs do not choose any future_class: they return instances of Future, unable to
# run the event loop by themselves

BEGIN {
    load_or_skip('IO::Async::Loop', 'Future::AsyncAwait')
}

use Future::AsyncAwait;

my $loop = IO::Async::Loop->new;

async sub fetch ($value) {
    await $loop->delay_future(after => 0.0001);
    return $value;
}

sub increments ($is_fixed) {
    return (
        [ fc->scheduler, fc->integer(min => 1, max => 4) ],
        async sub ($scheduler, $count) {
            my $stored = 0;
            my $read   = $scheduler->schedule_function(read => sub { fetch($stored) });
            my $last;

            my $increment = async sub ($previous) {
                await $previous if $previous && $is_fixed;
                my $value = await $read->();
                $stored = $value + 1;
                return;
            };

            my @running = map { $last = $increment->($last) } 1 .. $count;
            await $scheduler->wait_idle;
            await Future->needs_all(@running);
            is $stored, $count, 'stored';
        }
    );
}

my $events = intercept { property 'increments' => increments(0), seed => 42 };
my $facets = $events->[0]->facet_data;
ok !$facets->{assert}{pass}, 'race condition found';
like $facets->{info}[0]{details}, qr/'\),2\]$/m, 'shrunk';

property 'fixed' => increments(1), num_runs => 40;

my $d = fc->check(
    fc->property(
        fc->nat,
        async sub ($n) {
            await $loop->delay_future(after => 60);
        }
    ),
    plugins        => [ fc->timeout(30) ],
    end_on_failure => 1
);

is $d->{error_instance}, 'Property timeout: exceeded limit of 30 milliseconds', 'timeout';

done_testing;
