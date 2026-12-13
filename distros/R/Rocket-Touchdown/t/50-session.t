#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Rocket::Touchdown::Session;

my $S = 'Rocket::Touchdown::Session';

subtest 'live' => sub {
    my $s = $S->new(seed => 6, wind => 3);
    is($s->flight->seed, 6, 'a flight');
    ok(!$s->replaying, 'which is live');
    is($s->advance, 1, 'a frame');
    is($s->input(kick => 12), 1, 'something put in');
    ok(!eval { $s->input(kick => 99); 1 }, 'but not anything');
    1 while $s->advance;
    ok($s->over, 'to its end');
    ok($s->finished, 'and there is no more to watch');
    is($s->advance, 0, 'and no more to fly');
    is($s->input(wind => 1), 0, 'and nothing more goes in');
    my $hash = $s->flight->hash;
    is($s->again, $s, 'again');
    is($s->flight->frame, 0, 'from the start');
    is_deeply($s->flight->given, { wind => 3 }, 'with what was given');
    1 while $s->advance;
    isnt($s->flight->hash, $hash, 'but without what was put in');
};

subtest 'a record' => sub {
    my $s = $S->new(seed => 6);
    for (1 .. 200) {
        $s->input(wind => 14) if $_ == 50;
        $s->input(gusts => 1) if $_ == 50;
        $s->input(kick => -15) if $_ == 120;
        $s->advance;
    }
    my $record = $s->record;
    my $r = $S->new(record => $record);
    ok($r->replaying, 'is a replay');
    is($r->input(wind => 0), 0, 'which nothing is put into');
    1 while $r->advance;
    is($r->flight->hash, $s->flight->hash, 'and is the same flight');
    ok($r->finished, 'and is over where the record is');
    ok(!$r->over, 'though it is still in the air');
    $r->again;
    ok($r->replaying, 'again it is the record again');
    $r->advance for 1 .. 60;
    $r->take_over;
    ok(!$r->replaying, 'taken over it is live');
    is($r->input(wind => -14), 1, 'and is put into');
    1 while $r->advance;
    ok($r->over, 'and flown on to its end');
    isnt($r->flight->hash, $s->flight->hash, 'another one');
    is(scalar(() = $r->record->inputs), 3, 'with what the record had put in by then');
};

subtest 'taken over when it is live' => sub {
    my $s = $S->new(seed => 6, record => undef);
    $s->advance;
    is($s->take_over, $s, 'it is as it was');
    is($s->input(kick => 3), 1, 'and is put into');
};

subtest 'trouble' => sub {
    my ($one, $two) = map { $S->new(seed => 11, chaos => 1) } 1, 2;
    for ($one, $two) { 1 while $_->advance }
    my ($input) = $one->record->inputs;
    is($input->[1], 'engine', 'an engine goes');
    cmp_ok($input->[0], '>', 60, 'some way in');
    is($one->flight->hash, $two->flight->hash, 'the same for the same seed');
    my $again = $one->again;
    1 while $again->advance;
    is($again->flight->hash, $two->flight->hash, 'and again');
    my $r = $S->new(record => $two->record, chaos => 1);
    1 while $r->advance;
    is($r->flight->hash, $two->flight->hash, 'and once in a record');
    my %which;
    for my $seed (1 .. 40) { my $t = $S->new(seed => $seed, chaos => 1); $which{ ($t->trouble)[1] }++ }
    is_deeply([ sort keys %which ], [ 1, 2, 3 ], 'any of the three');
};

done_testing;
