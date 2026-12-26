#!perl
# gate types that are not of this dist... found by name once their module can
# be loaded, and as much a part of a list as any other
use 5.006;
use strict;
use warnings;
use Test::More;
use lib 't/lib';

use Log::Gate       qw( bind_rule_gates walk_offense );
use Log::Gate::Rule ();
use Log::Parser     ();

# how many offenses of a raw line stand
sub standing {
	my ( $rule, $line ) = @_;

	my $bound = bind_rule_gates( $rule->rule_gates, {}, 'The rule "x"' );
	return scalar( grep { walk_offense( $bound, $_ ) } @{ $rule->walk_line( $bound, Log::Parser::parse( 'raw', $line ) ) } );
}

# one that only judges
my $long = Log::Gate::Rule->new(
	'name'       => 'x',
	'type'       => 'raw',
	'rule_gates' => [ { 'message_regexp' => ['^user (?<USER>\S+)'] }, { 'test_long' => { 'var' => 'USER', 'over' => 4 } } ],
);
is( standing( $long, 'user ereshkigal' ), 1, 'a drop in judges, letting one by' );
is( standing( $long, 'user neti' ),       0, 'and vetoing another' );
ok(
	!eval {
		Log::Gate::Rule->new(
			'name'       => 'x',
			'type'       => 'raw',
			'rule_gates' => [ { 'message_regexp' => ['x'] }, { 'test_long' => { 'var' => 'USER' } } ]
		);
		1;
	},
	'what it refuses of what it is told'
);
like( $@, qr/^The test_long gate of the rule "x" \(rule_gates entry 1\) lacks a over/, 'is a die as any other' );

# one that makes the offense, so it is all the matcher a list needs
my $words = Log::Gate::Rule->new( 'name' => 'x', 'type' => 'raw', 'rule_gates' => [ { 'test_words' => [ 'WHO', 'WHAT' ] } ] );
my $found = $words->check( Log::Parser::parse( 'raw', 'neti knocks' ) );
is_deeply( $found->{data}, { 'WHO' => 'neti', 'WHAT' => 'knocks' }, 'a drop in makes a offense' );
ok( !defined( $words->check( Log::Parser::parse( 'raw', 'neti knocks twice' ) ) ), 'or does not' );

# one that names the offenders, for the gates that are asked of each
my $named = Log::Gate::Rule->new(
	'name'       => 'x',
	'type'       => 'raw',
	'rule_gates' => [ { 'message_regexp' => ['^from (?<A>\S+) and (?<B>\S+)'] }, { 'test_offender' => [ 'A', 'B' ] }, { 'address' => { 'isnot' => 'private' } } ],
);
my $bound   = bind_rule_gates( $named->rule_gates, {}, 'The rule "x"' );
my $offense = $named->walk_line( $bound, Log::Parser::parse( 'raw', 'from 10.0.0.1 and 8.8.8.8' ) )->[0];
ok( walk_offense( $bound, $offense ), 'a gate below one that names offenders is asked of each' );
is_deeply( $offense->{offenders}, ['8.8.8.8'], 'dropping the ones it does not hold for' );

done_testing;
