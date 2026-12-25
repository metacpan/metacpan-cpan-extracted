use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

load_or_skip('AnyEvent::Future', 'Future::AsyncAwait');

run_async_suite('AnyEvent::Future', sub () { AnyEvent::Future->new_delay(after => 0.0001) });

done_testing;
