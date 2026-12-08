#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 3;

use_ok('User::Information');

my $me = User::Information->cgi;
isa_ok($me, 'User::Information::Base');
ok($me->get([qw(cgi iscgi)]), 'iscgi');

exit 0;
