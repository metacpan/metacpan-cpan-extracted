use v5.36;
use lib 't/lib';
use AsyncSuite;
use Test2::V0;

load_or_skip('IO::Async::Loop', 'IO::Async::Future', 'Future::AsyncAwait');

my $loop = IO::Async::Loop->new;

run_async_suite('IO::Async::Future', sub () { $loop->delay_future(after => 0.0001) });

done_testing;
