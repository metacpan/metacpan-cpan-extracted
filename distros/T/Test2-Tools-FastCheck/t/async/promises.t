use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;
use Test2::Tools::FastCheck;

# Promises chained by then. Its backend is one of the event loops.

load_or_skip('AnyEvent', 'Promises');

sub resolved (@values) { Promises::deferred()->resolve(@values)->promise }

sub increments ($is_fixed) {
    return (
        [ fc->scheduler(future_class => 'Promises::Promise'), fc->integer(min => 1, max => 4) ],
        sub ($scheduler, $count) {
            my $stored = 0;
            my $read   = $scheduler->schedule_function(read => sub { resolved($stored) });

            my $write = $scheduler->schedule_function(
                write => sub ($value) {
                    $stored = $value;
                    return resolved();
                }
            );

            my $increment = sub (@) {
                return $read->()->then(sub ($value) { $write->($value + 1) });
            };

            if ($is_fixed) {
                my $last = resolved();
                $last = $last->then($increment) for 1 .. $count;
            } else {
                $increment->() for 1 .. $count;
            }

            return $scheduler->wait_idle->then(sub (@) { is $stored, $count, 'stored' });
        }
    );
}

my @BACKENDS = (
    { name => 'AnyEvent', loop => 'AnyEvent' },
    { name => 'Mojo', loop => 'Mojo::IOLoop' },
    { name => 'IO::Async', loop => 'IO::Async::Loop' },
);

for my $backend (@BACKENDS) {
    next unless eval "require $backend->{loop}; 1";

    subtest $backend->{name} => sub {
        Promises->import(backend => [ $backend->{name} ]);

        my $events = intercept { property 'increments' => increments(0), seed => 42 };
        my $facets = $events->[0]->facet_data;
        ok !$facets->{assert}{pass}, 'race condition found';
        like $facets->{info}[0]{details}, qr/'\),2\]$/m, 'shrunk';

        property 'fixed' => increments(1), num_runs => 20;

        my $d = fc->check(
            fc->property(fc->nat, sub ($n) { Promises::deferred()->reject("failed\n")->promise }),
            end_on_failure => 1
        );

        is $d->{error_instance}, "failed\n", 'error';
    };
}

done_testing;
