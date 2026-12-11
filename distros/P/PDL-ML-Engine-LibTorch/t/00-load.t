use strict;
use warnings;
use Test::More;

use_ok('PDL::ML::Engine::LibTorch');
can_ok('PDL::ML::Engine::LibTorch', qw(new load run predict available_devices device));

eval { PDL::ML::Engine::LibTorch->new() };
like($@, qr/model|path|required/i, 'new() requires a TorchScript model path');

done_testing;
