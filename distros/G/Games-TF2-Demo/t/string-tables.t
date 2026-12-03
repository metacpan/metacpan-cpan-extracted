use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Test2::V0;

use lib 't/lib';
use Games::TF2::Demo;
use TestDemos qw(process_6v6_demo);

my $path = process_6v6_demo();

my $demo = Games::TF2::Demo->new( file => $path, entities => 0 );
$demo->run( TestDemos::Quiet->new );

# The tables of the tfdemo tool's stringtables command.
is(
	[ $demo->string_tables ],
	[
		qw(downloadables modelprecache genericprecache soundprecache decalprecache instancebaseline lightstyles userinfo DynamicModels server_query_info ParticleEffectNames EffectDispatch VguiScreen Materials InfoPanel Scenes ServerMapCycle ServerPopFiles ServerMapCycleMvM GameRulesCreation)
	],
	'the names'
);
my $models = $demo->string_table('modelprecache');
is( [ $models->name, $models->size, $models->text(1) ],   [ 'modelprecache', 1218, 'maps/cp_process_f12.bsp' ], 'a table, its size and a text' );
is( length $demo->string_table('userinfo')->user_data(0), 132,                                                  'user data as bytes' );
is( $demo->string_table('nonexistent'),                   undef,                                                'no such table' );
isa_ok( dies { $models->text(1218) }, ['Games::TF2::Demo::Error::Argument'], 'an index past the end' );

done_testing;
