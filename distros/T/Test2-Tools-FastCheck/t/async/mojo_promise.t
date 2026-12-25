use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

load_or_skip('Mojo::Promise', 'Future::AsyncAwait');

run_async_suite('Mojo::Promise', sub () { Mojo::Promise->timer(0.0001) });

done_testing;
