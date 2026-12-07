#!/usr/bin/env perl

use v5.38;
use Test2::V0;
use Logic::Relational::DBI;

ok(defined $Logic::Relational::DBI::VERSION, 'VERSION is defined');
is($Logic::Relational::DBI::VERSION, '0.01', 'VERSION is 0.01');

done_testing;
