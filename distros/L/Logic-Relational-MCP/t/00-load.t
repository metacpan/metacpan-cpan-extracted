#!/usr/bin/env perl

use v5.38;
use Test2::V0;

use Logic::Relational::MCP;

ok(defined $Logic::Relational::MCP::VERSION, 'VERSION is defined');
is($Logic::Relational::MCP::VERSION, '0.10', 'VERSION is 0.10');

done_testing;
