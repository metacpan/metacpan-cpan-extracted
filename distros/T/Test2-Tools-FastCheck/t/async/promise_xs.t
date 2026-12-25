use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

load_or_skip('AnyEvent', 'Promise::XS', 'Future::AsyncAwait');

Promise::XS::use_event('AnyEvent');

sub later () {
    my $deferred = Promise::XS::deferred();
    my $timer;

    $timer = AnyEvent->timer(
        after => 0.0001,
        cb    => sub {
            undef $timer;
            $deferred->resolve;
        }
    );

    return $deferred->promise;
}

run_async_suite('Promise::XS::Promise', \&later);

done_testing;
