#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 8;

use_ok('Music::AirGuitar');
use_ok('Data::Identifier');

my $player = Data::Identifier->new(wd => 'Q7315', displayname => 'Pyotr Ilyich Tchaikovsky');
isa_ok($player, 'Data::Identifier');
isa_ok($player, 'Data::Identifier::Interface::Simple');

my $guitar = Music::AirGuitar->new(player => $player);
isa_ok($guitar, 'Music::AirGuitar');

ok($guitar->player->eq($player), 'check player');

# Check for bad data type:
package Broken::Record::Performer {
    sub new { bless [] }
}
$player = Broken::Record::Performer->new;
isa_ok($player, 'Broken::Record::Performer');
$guitar = eval {Music::AirGuitar->new(player => $player)};
ok(!defined($guitar) && !!$@, 'check for bad data type');

exit 0;
