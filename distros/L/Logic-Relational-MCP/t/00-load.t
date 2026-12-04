#!/usr/bin/env perl

use v5.38;
use Test2::V0;

use Logic::Relational::MCP;

ok(defined $Logic::Relational::MCP::VERSION, 'VERSION is defined');
is($Logic::Relational::MCP::VERSION, '0.11', 'VERSION is 0.11');

done_testing;
