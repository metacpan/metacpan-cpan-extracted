use strict;
use warnings;
use Test::More;

use_ok('PDL::ML::Engine::TensorRT');
can_ok('PDL::ML::Engine::TensorRT', qw(new run tensor_names));

eval { PDL::ML::Engine::TensorRT->new() };
like($@, qr/engine|path|required/i, 'new() requires an engine path');

done_testing;
