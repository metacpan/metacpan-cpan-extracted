use v5.38;
use Test2::V0;

use Devel::Pinpoint ();
ok lives { Devel::Pinpoint->VERSION }, 'loaded';

done_testing;
