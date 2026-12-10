use strict;
use warnings;
use Test::More;

use_ok('PDL::ML::Engine::LiteRT');
can_ok('PDL::ML::Engine::LiteRT', qw(new run input_names output_names));

eval { PDL::ML::Engine::LiteRT->new() };
like($@, qr/model|path|required/i, 'new() requires a model path');

done_testing;
