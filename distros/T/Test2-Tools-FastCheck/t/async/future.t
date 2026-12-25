use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

# Without any event loop

load_or_skip('Future', 'Future::AsyncAwait');

run_async_suite('Future', sub () { Future->done });

done_testing;
