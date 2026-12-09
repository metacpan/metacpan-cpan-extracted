#!/usr/bin/env perl

use v5.38;
use Test2::V0;

use Logic::Relational::MCP;

ok(defined $Logic::Relational::MCP::VERSION, 'VERSION is defined');
is($Logic::Relational::MCP::VERSION, '0.12', 'VERSION is 0.12');

done_testing;
