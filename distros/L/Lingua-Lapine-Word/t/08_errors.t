#!/usr/bin/perl -w

use strict;
use warnings;
use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 9;

use_ok('Lingua::Lapine::Word');

my $word;
my $v;

$word = eval {Lingua::Lapine::Word->new};
ok(!defined($word) && !!$@, 'new() no args');
$word = eval {Lingua::Lapine::Word->new('type')};
ok(!defined($word) && !!$@, 'new() type, no value');
$word = eval {Lingua::Lapine::Word->new(bad => 'x')};
ok(!defined($word) && !!$@, 'new() invalid type');
$word = eval {Lingua::Lapine::Word->new(string => 'Frith', bad_option => 1)};
ok(!defined($word) && !!$@, 'new() invalid options');

$word = Lingua::Lapine::Word->new(string => 'Frith');
isa_ok($word, 'Lingua::Lapine::Word');

$v = eval {$word->stem(bad_option => 1)};
ok(!defined($v) && !!$@, 'stem() invalid options');

$word = Lingua::Lapine::Word->new(string => 'notarealword');
isa_ok($word, 'Lingua::Lapine::Word');

$v = eval {$word->stem};
ok(!defined($v) && !!$@, 'stem() on notarealword');

exit 0;
