#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 16;

use_ok('Music::AirGuitar');

my $guitar = Music::AirGuitar->new(player => 'I, me, myself', strings => 14, keys => 13, displayname => 'Golden guitar');
isa_ok($guitar, 'Music::AirGuitar');

is($guitar->displayname, 'Golden guitar', 'check displayname');
is($guitar->player, 'I, me, myself', 'check player');
is($guitar->strings, 14, 'check strings');
is($guitar->keys, 13, 'check keys');

# Test defaults:
$guitar = Music::AirGuitar->new;
is($guitar->displayname(default => 'mydefault'), 'mydefault', 'check undefined displayname with defined default');
is($guitar->displayname(default => undef), undef, 'check undefined displayname with undefined default');
my $displayname = eval {$guitar->displayname}; # no value
ok(!defined($displayname) && !!$@, 'check undefined displayname with no default');

# Only keys:
$guitar = Music::AirGuitar->new(strings => 0, keys => 32);
isa_ok($guitar, 'Music::AirGuitar');
is($guitar->strings, 0, 'check strings');
is($guitar->keys, 32, 'check keys');

# Test dull instruments:
$guitar = eval {Music::AirGuitar->new(strings => 0, keys => 0)};
ok(!defined($guitar) && $@ =~ /dull/i, 'check for dull instruments');

# Test for bad options instruments:
$guitar = eval {Music::AirGuitar->new(no_such_option => 1)};
ok(!defined($guitar) && !!$@, 'check for bad options');

# Test bad number:
$guitar = eval {Music::AirGuitar->new(strings => 'Really, this is not a number. Not even close!')};
ok(!defined($guitar) && !!$@, 'check for bad number');
$guitar = eval {Music::AirGuitar->new(strings => \'A ref, not a number!')};
ok(!defined($guitar) && !!$@, 'check for bad number');

exit 0;
