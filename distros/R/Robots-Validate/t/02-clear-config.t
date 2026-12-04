#!perl

use Test2::V0 -no_srand;
use Test2::Require::Module 'Devel::Size';

use Test::File::ShareDir -share => {
    -dist => {
        "Robots-Validate" => "share"
    }
};

use Module::Load qw( autoload );

use Robots::Validate;

autoload "Devel::Size" => qw( total_size );

my $rv = Robots::Validate->new();

my $size = total_size($rv->_config);

ok $rv->_agents, 'initialised from config';

ok total_size($rv->_config) < $size, 'config is wiped after use';

is $rv->_config, [], 'empty list';

done_testing;
