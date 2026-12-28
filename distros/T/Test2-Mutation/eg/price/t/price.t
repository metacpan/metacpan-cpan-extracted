use v5.38;
use Test2::V0;
use Price;

is Price::shipping(9000), 0,   'free for a big order';
is Price::shipping(1000), 500, 'not for a small one';

done_testing;
