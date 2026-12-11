#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 10;

use_ok('String::Super');

my $super = String::Super->new(prefix_blob => 'XYZ');

isa_ok($super, 'String::Super');

is($super->add_blob('Hello World'), 1);
is($super->add_blob('World happiness'), 2);

my $result = $super->result;
ok(length($result) > 1, 'got result');
is($super->result, $result, 'Can call result multiple times');
is($super->offset(index => 0), 0);
ok($super->offset(index => 1) > 0);
ok($super->offset(index => 2) > 0);
ok($super->offset(index => 1) != $super->offset(index => 2));

exit 0;

