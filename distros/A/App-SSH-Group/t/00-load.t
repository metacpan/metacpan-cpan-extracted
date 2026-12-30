use strict;
use warnings;
use Test::More tests => 2;
use_ok('App::SSH::Group');
is($App::SSH::Group::VERSION, '0.03', 'distribution version');
