#!/usr/bin/perl -w

use strict;
use warnings;
use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 13;

use_ok('Lingua::TokiPona::Word');

my $word;

$word = eval {Lingua::TokiPona::Word->new(from => [])};
ok(!defined($word) && !!$@, 'new() with invalid from');

$word = eval {Lingua::TokiPona::Word->new(badtype => 'x')};
ok(!defined($word) && !!$@, 'new() with badtype');

$word = eval {Lingua::TokiPona::Word->new(badtype => undef)};
ok(!defined($word) && !!$@, 'new() with badtype');

$word = eval {Lingua::TokiPona::Word->new(undef, 'badvalue')};
ok(!defined($word) && !!$@, 'new() with no type');

$word = eval {Lingua::TokiPona::Word->new(undef, undef)};
ok(!defined($word) && !!$@, 'new() with no type nor value');

$word = eval {Lingua::TokiPona::Word->new(string => 'pona', stray_option => 1)};
ok(!defined($word) && !!$@, 'new() with stray option');

$word = Lingua::TokiPona::Word->new(ucsur => 0xF1954);
isa_ok($word, 'Lingua::TokiPona::Word');

foreach my $func (qw(ucsur has_type natural_language register concepts)) {
    my $cb = $word->can($func);
    my $v = eval {$word->$cb(stray_option => 1)};
    ok(!defined($v) && $@ =~ /stray/i, $func.'() with stray option');
}

exit 0;
