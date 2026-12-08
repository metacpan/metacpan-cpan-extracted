#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 4;

use_ok('User::Information');

my $me = User::Information->local_node;
isa_ok($me, 'User::Information::Base');
ok(defined(eval {$me->displayname}), 'displayname');
ok($me->get([qw(local islocal)]), 'islocal');

exit 0;
