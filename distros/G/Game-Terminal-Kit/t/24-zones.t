#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

use Game::Terminal::Kit::Zones;

subtest 'a click is in the zone it landed on' => sub {
	plan tests => 13;
	my $zones = Game::Terminal::Kit::Zones->new;
	is_deeply [ $zones->at(1, 1) ], [], 'nothing anywhere to begin with';
	is $zones->add(board => 3, 2, 16, 8), $zones, 'add returns the object';
	$zones->add(undo => 22, 2, 6)->add(dot => 30, 9);
	is_deeply [ $zones->names ], [qw/board undo dot/], 'the names, the first added first';
	is_deeply [ $zones->at(3, 2) ], [ 'board', 0, 0 ], 'the top left corner is none across and none down';
	is_deeply [ $zones->at(18, 9) ], [ 'board', 15, 7 ], 'the bottom right is the last of each';
	is_deeply [ $zones->at(19, 9) ], [], 'a column past the edge is outside';
	is_deeply [ $zones->at(18, 10) ], [], 'so is a row past it';
	is_deeply [ $zones->at(2, 2) ], [], 'and a column before it';
	is_deeply [ $zones->at(3, 1) ], [], 'and a row before it';
	is_deeply [ $zones->at(27, 2) ], [ 'undo', 5, 0 ], 'a zone given no rows is one row';
	is_deeply [ $zones->at(27, 3) ], [], 'and only one';
	is_deeply [ $zones->at(30, 9) ], [ 'dot', 0, 0 ], 'a zone given no size is one character';
	is scalar($zones->at(27, 2)), 'undo', 'asked for one value it is the name';
};

subtest 'the zone added last is on top' => sub {
	plan tests => 8;
	my $zones = Game::Terminal::Kit::Zones->new;
	$zones->add(under => 1, 1, 10, 10)->add(over => 4, 4, 2, 2);
	is scalar($zones->at(4, 4)), 'over', 'where two overlap it is the later';
	is scalar($zones->at(3, 4)), 'under', 'and the earlier beside it';
	$zones->add(under => 1, 1, 10, 10);
	is_deeply [ $zones->names ], [qw/over under/], 'adding a name again moves it';
	is scalar($zones->at(4, 4)), 'under', 'to the top';
	is $zones->remove('under'), $zones, 'remove returns the object';
	is_deeply [ $zones->at(3, 4) ], [], 'and the zone is gone';
	$zones->remove('never');
	is scalar($zones->at(4, 4)), 'over', 'removing one that is not there removes nothing';
	is_deeply [ $zones->clear->names ], [], 'clear takes them all';
};

subtest 'what cannot be a zone or a place' => sub {
	plan tests => 4;
	my $zones = Game::Terminal::Kit::Zones->new;
	ok !eval { $zones->add(undef, 1, 1); 1 }, 'a zone with no name dies';
	like $@, qr/\AZones: a zone needs a name\n\z/, 'and says so';
	ok !eval { $zones->add('', 1, 1); 1 }, 'so does an empty name';
	$zones->add(all => 1, 1, 80, 24);
	is_deeply [ $zones->at(undef, 3) ], [], 'no column is no zone';
};

done_testing;
