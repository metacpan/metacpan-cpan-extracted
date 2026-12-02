#!/usr/bin/env perl

use strict;
use warnings;

use Test::More ('tests' => 2);

use Tie::GuardedHash ();

tie(my %hash, 'Tie::GuardedHash', sub {});

is_deeply(\%hash, {}, 'tying a hash with no base hash results in an empty tied hash');

tie(%hash, 'Tie::GuardedHash', sub {}, { 'a' => 'b', 'c' => 'd', 'e' => 'f' });

is_deeply(\%hash, { 'a' => 'b', 'c' => 'd', 'e' => 'f' }, 'tying a hash with base hash results in a tied hash with the given base keys and values');
