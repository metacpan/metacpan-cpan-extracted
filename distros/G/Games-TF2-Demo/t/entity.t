use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $demo   = Games::TF2::Demo->new( file => process_6v6_demo() );
my $quiet  = TestDemos::Quiet->new;
my $frames = 0;
1 while $demo->step($quiet) && ++$frames < 3000;

my @players = grep { $_ && $_->class_name eq 'CTFPlayer' } map { $demo->entity($_) } 1 .. 32;
ok( scalar @players, 'players read between steps' );
my $player = $players[0];
isa_ok( $player, ['Games::TF2::Demo::Entity'], 'an entity' );
like(
	$player,
	object {
		call index  => match qr/\A[0-9]+\z/;
		call serial => match qr/\A[0-9]+\z/;
		call in_pvs => in_set( 0, 1 );
	},
	'index, serial, in_pvs'
);
isa_ok( $player->prop('DT_TFNonLocalPlayerExclusive.m_vecOrigin'), ['Games::TF2::Demo::Vector'], 'a vector property' );
like( $player->prop('DT_BasePlayer.m_iHealth'), qr/\A[0-9]+\z/, 'an integer property' );
is( $player->prop('DT_BasePlayer.m_iHealth'),   $player->props->{'DT_BasePlayer.m_iHealth'}, 'prop reads props' );
is( $player->prop('DT_NoSuchTable.m_iNothing'), undef,                                       'an unknown key is undef' );

my $weapon = ( grep { $_ && $_->class_name eq 'CTFBat' } map { $demo->entity($_) } 1 .. 2047 )[0];
ok( $weapon,                                                                            'a bat' );
ok( exists $weapon->props->{'DT_ScriptCreatedAttribute.m_iAttributeDefinitionIndex'},   'a repeated key keeps its first property' );
ok( exists $weapon->props->{'DT_ScriptCreatedAttribute.m_iAttributeDefinitionIndex#2'}, 'and numbers the next' );

is( $demo->entity(2047), undef, 'no entity at an index is undef' );
isa_ok( dies { $demo->entity(-1) },    ['Games::TF2::Demo::Error::Argument'], 'a negative index' );
isa_ok( dies { $demo->entity('one') }, ['Games::TF2::Demo::Error::Argument'], 'a word' );

done_testing;
