use strict;
use warnings;
use Test::More;
use Test::PDL::ML;
use PDL::LiteF;
use PDL::ML::Engine::Trivial;

is_runner_compliant(
    'PDL::ML::Engine::Trivial',
    model_path   => 't/trivial.fixture',
    sample_input => float([1, 2, 3]),
);

done_testing();
