use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

load_or_skip('Future::Mojo', 'Future::AsyncAwait');

run_async_suite('Future::Mojo', sub () { Future::Mojo->new_timer(0.0001) });

done_testing;
