#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 26;
use File::Temp;
use File::Spec;

use_ok('Music::AirGuitar');

my $guitar = Music::AirGuitar->new(player => 'I, me, myself');
isa_ok($guitar, 'Music::AirGuitar');

my $performance = $guitar->perform(duration => '4:33');
isa_ok($performance, 'Music::AirGuitar::Performance');
is($performance->guitar, $guitar, 'check guitar');
is($performance->duration, 4*60 + 33, 'check duration');
is($performance->player, 'I, me, myself', 'check player');

my $rating = $performance->rating; # default scale is 'of10'.
ok(defined($rating), 'defined rating');
ok($rating >=  0, 'rating is >=  0');
ok($rating <= 10, 'rating is <= 10');

$rating = $performance->rating(scale => 'of10'); # explicit default.
ok(defined($rating), 'defined rating');
ok($rating >=  0, 'rating is >=  0');
ok($rating <= 10, 'rating is <= 10');

$rating = eval {$performance->rating(scale => 'badscale')}; # a non-existing scale
ok(!defined($rating) && !!$@, 'Bad scale dies');

# Perform with default duration:
$performance = $guitar->perform;
isa_ok($performance, 'Music::AirGuitar::Performance');
is($performance->guitar, $guitar, 'check guitar');
is($performance->duration, 5*60 + 55, 'check duration');

# Perform with default duration in seconds:
$performance = $guitar->perform(duration => 123);
isa_ok($performance, 'Music::AirGuitar::Performance');
is($performance->guitar, $guitar, 'check guitar');
is($performance->duration, 123, 'check duration');

{
    my $data = '';
    open(my $fh, '>', \$data);
    $performance->record($fh);

    ok(length($data) >= 44, 'Recording filesize');
    is(substr($data, 0, 4), 'RIFF', 'Recording as RIFF');
    is(substr($data, 8, 4), 'WAVE', 'Recording as RIFF/WAVE');
}

{
    my $f = File::Temp->new;
    $performance->record($f->filename);
    is(-s $f, 44 + 123*48000*2, 'Recording filesize');
    $f->read(my $data, 12);
    is(substr($data, 0, 4), 'RIFF', 'Recording as RIFF');
    is(substr($data, 8, 4), 'WAVE', 'Recording as RIFF/WAVE');
}

{
    my $v = eval {$performance->record(File::Spec->rootdir); 1};
    ok(!defined($v) && !!$@, 'Died on invalid filename');
}

exit 0;
