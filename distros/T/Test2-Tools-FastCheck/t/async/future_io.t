use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

# With the event loop of Future::IO, used by async subs returning instances of Future

load_or_skip('Future::IO', 'Future::AsyncAwait');

run_async_suite('Future', sub () { Future::IO->sleep(0.0001) });

done_testing;
