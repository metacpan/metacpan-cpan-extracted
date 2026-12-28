#!perl
# the embedded-test mark machinery... run_tests driving the extracted
# mark core against a throwaway store and a virtual clock, so a rule
# file proves its own branding and gating cold. exercised over ad-hoc
# json rules, no galla anywhere
use 5.006;
use strict;
use warnings;
use Test::More;

use App::Baphomet::Rule ();

# what a rule here names its offender with... where in the list it sits is
# the caller's to say, a gate on a var going ahead of it, and one on the
# offender, a mark, and a unmark behind it
my $ban_gate = { ban_var => ['ip'] };

# every rule here leads with the one gate, and the rest of its list is the
# passed rule_gates
sub results_for {
	my (%def) = @_;
	$def{rule_gates} = [ { gate => [ { field => 'event', values => ['fail'] } ] }, @{ $def{rule_gates} } ];
	my $rule = App::Baphomet::Rule->new( name => 'json/x', def => \%def );
	return $rule->run_tests;
}

sub line {
	my (%fields) = @_;
	my @parts = map { '"' . $_ . '":"' . $fields{$_} . '"' } sort( keys(%fields) );
	return '{' . join( ',', @parts ) . '}';
}

#
# a marked gate... unseeded it vetoes, seeded it holds, and the value
# compares hold or veto by the stored value
#

my $gated = results_for(
	rule_gates => [ { marked => { name => 'known', var => 'ip' } }, $ban_gate ],
	tests  => {
		positive => [
			{
				message      => line( event => 'fail', ip => '1.2.3.4' ),
				marks_before => [ { name => 'known', key => '1.2.3.4' } ],
			},
		],
		negative => [
			# the same matching line, unseeded... the gate is load-bearing
			{ message => line( event => 'fail', ip => '1.2.3.4' ) },
			# seeded on a different key, still vetoed
			{
				message      => line( event => 'fail', ip => '1.2.3.4' ),
				marks_before => [ { name => 'known', key => '5.6.7.8' } ],
			},
		],
	},
);
is( $gated->{fail}, 0, 'a seeded marked gate holds and unseeded vetoes' ) || diag( join( "\n", @{ $gated->{failures} } ) );
is( $gated->{pass}, 3, 'all three gate tests counted' );

#
# value compares on the gate, driven by the seed's value
#

my $valued = results_for(
	rule_gates => [ { marked => { name => 'acct', var => 'user', value_not => 'ip' } }, $ban_gate ],
	tests  => {
		positive => [
			{
				message      => line( event => 'fail', ip => '2.2.2.2', user => 'admin' ),
				marks_before => [ { name => 'acct', key => 'admin', value => '1.1.1.1' } ],
			},
		],
		negative => [
			{
				message      => line( event => 'fail', ip => '1.1.1.1', user => 'admin' ),
				marks_before => [ { name => 'acct', key => 'admin', value => '1.1.1.1' } ],
			},
		],
	},
);
is( $valued->{fail}, 0, 'value_not proves both ways from the seed' ) || diag( join( "\n", @{ $valued->{failures} } ) );

#
# branding asserted... marks_expected sees what the rule set, absent
# what it did not, and the compound vars key round-trips as a list
#

my $branded = results_for(
	rule_gates => [ $ban_gate, { mark => { name => 'pair', ttl => 60, vars => [ 'ip', 'user' ], value_var => 'ip' } } ],
	tests      => {
		positive => [
			{
				message        => line( event => 'fail', ip => '3.3.3.3', user => 'bob' ),
				marks_expected => [
					{ name => 'pair', key => [ '3.3.3.3', 'bob' ], value => '3.3.3.3' },
					{ name => 'pair', key => [ '3.3.3.3', 'alice' ], absent => 1 },
					{ name => 'other', key => '3.3.3.3', absent => 1 },
				],
			},
		],
	},
);
is( $branded->{fail}, 0, 'marks_expected proves the vars brand, its value, and the absences' )
	|| diag( join( "\n", @{ $branded->{failures} } ) );

#
# the virtual clock... a seeded brand outlived by advance: expires, and
# the sequence gate orders by seeded set times
#

my $expired = results_for(
	rule_gates => [ { marked => { name => 'known', var => 'ip' } }, $ban_gate ],
	tests  => {
		negative => [
			{
				marks_before => [ { name => 'known', key => '4.4.4.4', ttl => 60 } ],
				messages     => [ { message => line( event => 'fail', ip => '4.4.4.4' ), advance => 120 } ],
			},
		],
		positive => [
			{
				marks_before => [ { name => 'known', key => '4.4.4.4', ttl => 60 } ],
				messages     => [ { message => line( event => 'fail', ip => '4.4.4.4' ), advance => 30 } ],
			},
		],
	},
);
is( $expired->{fail}, 0, 'the clock expires a seeded brand past its ttl' )
	|| diag( join( "\n", @{ $expired->{failures} } ) );

my $sequenced = results_for(
	rule_gates => [ { sequence => { marks => [ 'stage1', 'stage2' ], var => 'ip' } }, $ban_gate ],
	tests    => {
		positive => [
			{
				message      => line( event => 'fail', ip => '5.5.5.5' ),
				marks_before => [
					{ name => 'stage1', key => '5.5.5.5', set => 1_000_000_000 },
					{ name => 'stage2', key => '5.5.5.5', set => 1_000_000_100 },
				],
			},
		],
		negative => [
			# the same brands, set out of order... the sequence vetoes
			{
				message      => line( event => 'fail', ip => '5.5.5.5' ),
				marks_before => [
					{ name => 'stage1', key => '5.5.5.5', set => 1_000_000_100 },
					{ name => 'stage2', key => '5.5.5.5', set => 1_000_000_000 },
				],
			},
		],
	},
);
is( $sequenced->{fail}, 0, 'the sequence gate proves ordering from seeded set times' )
	|| diag( join( "\n", @{ $sequenced->{failures} } ) );

#
# a gate naming no var keys on the offender, and is judged per offender as
# the galla judges it... seeded on the offender it holds, unseeded it vetoes,
# and not_marked the other way round
#

my $by_offender = results_for(
	rule_gates => [ $ban_gate, { marked => { name => 'known' } } ],
	tests      => {
		positive => [
			{
				message      => line( event => 'fail', ip => '1.2.3.4' ),
				marks_before => [ { name => 'known', key => '1.2.3.4' } ],
			},
		],
		negative => [
			# unbranded, so spared
			{ message => line( event => 'fail', ip => '1.2.3.4' ) },
			# the brand is on some other address
			{
				message      => line( event => 'fail', ip => '1.2.3.4' ),
				marks_before => [ { name => 'known', key => '5.6.7.8' } ],
			},
		],
	},
);
is( $by_offender->{fail}, 0, 'a marked gate keyed by the offender holds on a branded one and vetoes a unbranded one' )
	|| diag( join( "\n", @{ $by_offender->{failures} } ) );
is( $by_offender->{pass}, 3, 'all three offender tests counted' );

# what the galla would not count, a rule's own tests may not claim
my $claimed = results_for(
	rule_gates => [ $ban_gate, { marked => { name => 'known' } } ],
	tests      => { positive => [ { message => line( event => 'fail', ip => '1.2.3.4' ) } ] },
);
is( $claimed->{fail}, 1, 'a test expecting a unbranded offender to count fails' );

my $spared = results_for(
	rule_gates => [ $ban_gate, { not_marked => { name => 'known' } } ],
	tests      => {
		positive => [ { message => line( event => 'fail', ip => '1.2.3.4' ) } ],
		negative => [
			{
				message      => line( event => 'fail', ip => '1.2.3.4' ),
				marks_before => [ { name => 'known', key => '1.2.3.4' } ],
			},
		],
	},
);
is( $spared->{fail}, 0, 'a not_marked gate keyed by the offender counts a unbranded one and spares a branded one' )
	|| diag( join( "\n", @{ $spared->{failures} } ) );

# a rule gated on the brand it sets... the first line counts and brands the
# offender, and the second is vetoed for it
my $once = results_for(
	rule_gates =>
		[ $ban_gate, { not_marked => { name => 'counted' } }, { mark => { name => 'counted', ttl => 3600 } } ],
	tests      => {
		positive => [
			{
				found    => 1,
				messages => [
					{ message => line( event => 'fail', ip => '6.6.6.6' ), found_after => 1 },
					{ message => line( event => 'fail', ip => '6.6.6.6' ), found_after => 1 },
				],
			},
		],
	},
);
is( $once->{fail}, 0, 'a brand one line sets on the offender vetoes the next' )
	|| diag( join( "\n", @{ $once->{failures} } ) );

#
# found_after and marks_after assert mid-run, and a brand set by one
# line gates a later line in the same entry
#

my $staged = results_for(
	mark_only  => 1,
	rule_gates => [ $ban_gate, { mark => { name => 'seen', ttl => 3600, var => 'ip' } } ],
	tests      => {
		positive => [
			{
				found    => 2,
				messages => [
					{
						message     => line( event => 'fail', ip => '6.6.6.6' ),
						found_after => 1,
						marks_after => [ { name => 'seen', key => '6.6.6.6' } ],
					},
					{ message => line( event => 'fail', ip => '6.6.6.6' ), found_after => 2 },
				],
			},
		],
	},
);
is( $staged->{fail}, 0, 'found_after and marks_after hold mid-run' )
	|| diag( join( "\n", @{ $staged->{failures} } ) );

#
# the typo guard... unknown keys anywhere in the new schema are failures,
# not silence
#

foreach my $broken (
	{ 'desc' => 'a test entry key', 'tests' => { positive => [ { message => line( event => 'fail', ip => '1.1.1.1' ), marks_befor => [] } ] } },
	{
		'desc'  => 'a marks_before key',
		'tests' => {
			positive => [
				{
					message      => line( event => 'fail', ip => '1.1.1.1' ),
					marks_before => [ { name => 'x', key => 'k', tttl => 5 } ],
				}
			]
		}
	},
	{
		'desc'  => 'a marks_expected key',
		'tests' => {
			positive => [
				{
					message        => line( event => 'fail', ip => '1.1.1.1' ),
					marks_expected => [ { name => 'x', key => 'k', absnt => 1 } ],
				}
			]
		}
	},
	{
		'desc'  => 'a messages entry key',
		'tests' => {
			positive => [ { messages => [ { message => line( event => 'fail', ip => '1.1.1.1' ), advanec => 5 } ] } ]
		}
	},
	)
{
	my $broken_results = results_for( rule_gates => [$ban_gate], tests => $broken->{tests} );
	cmp_ok( $broken_results->{fail}, '>', 0, 'a typo in ' . $broken->{desc} . ' fails the tests' );
}

#
# the counts are of entries, however much is wrong with one
#

my $bare_line = line( event => 'fail', ip => '192.0.2.1' );
my $counted   = results_for(
	rule_gates => [$ban_gate],
	tests      => {
		positive => [
			{ message => $bare_line, nope => 1, neither => 1, nor => 1 },
			{ message => $bare_line },
			{
				message        => $bare_line,
				marks_expected => [ { name => 'a', key => 'x' }, { name => 'b', key => 'x' } ],
			},
		],
		negative => [ { message => line( event => 'other', ip => '192.0.2.1' ) } ],
	},
);
is( $counted->{pass}, 2, 'two of four entries pass' );
is( $counted->{fail}, 2, 'and two fail, for five reasons' );
is( scalar( @{ $counted->{failures} } ), 5, 'each of which is said' );

my $misshapen = results_for(
	rule_gates => [$ban_gate],
	tests      => { positiv => [ { message => $bare_line } ], negative => { message => $bare_line } },
);
is( $misshapen->{fail}, 2, 'a section that is not one, or not a array, fails as one' );

done_testing;
