use strict;
use warnings;
use Test2::V0;

require Future::Ready;
ok(Future::Ready->VERSION, 'Future::Ready loads and reports a version');

done_testing;
