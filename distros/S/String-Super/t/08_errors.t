#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 12;

use_ok('String::Super');

my $super = String::Super->new;
my $v;

isa_ok($super, 'String::Super');

$v = eval {$super->add_blob([])};
ok(!defined($v) && !!$@, 'Add blob with reference');

$v = eval {$super->add_utf8([])};
ok(!defined($v) && !!$@, 'Add UTF8 with reference');

$v = eval {$super->compact(stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'compact with stray option');

$v = eval {$super->result(stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'result with stray option');

$v = eval {String::Super->new(stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'new with stray option');

$super->compact;

$v = eval {$super->offset('stray_option')};
ok(!defined($v) && $@ =~ /stray/i, 'offset with stray option');

$v = eval {$super->offset(bad_request => 1)};
ok(!defined($v) && !!$@, 'offset with bad request');

$v = eval {$super->offset(index => 999)};
ok(!defined($v) && !!$@, 'offset with non-existing index');

$v = eval {scalar $super->offset};
ok(!defined($v) && !!$@, 'offset with no result in scalar context');

$v = eval {$super->add_blob('x')};
ok(!defined($v) && !!$@, 'Add blob after compact');

exit 0;

