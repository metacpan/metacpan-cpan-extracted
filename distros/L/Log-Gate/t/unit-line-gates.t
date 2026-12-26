#!perl
# the gates of the line phase over a line context... what a track files and
# tallies, how late and how far off a hit of a stages gate may be, the message a
# weigh tests, and the gates that have nothing to ask when they were never bound
use 5.006;
use strict;
use warnings;
use Test::More;
use lib 't/lib';

use Log::Gate       qw( bind_rule_gates walk_offense );
use Log::Parser     ();
use Log::Gate::Rule ();

sub rule_of {
	my ( $type, @gates ) = @_;

	return Log::Gate::Rule->new( 'name' => $type . '/x', 'type' => $type, 'rule_gates' => \@gates );
}

sub check {
	my ( $rule, $line, %line_ctx ) = @_;

	return $rule->check( Log::Parser::parse( $rule->type, $line ), 'w', \%line_ctx );
}

#
# track
#

my $refuses = { 'gate'  => [ { 'field' => 'kind', 'values' => ['bad'] } ] };
my $files   = { 'track' => { 'name'  => 'seen', 'key' => 'id', 'count' => 'LINES' } };

# what a matcher captured is filed though a gate below it refuses the offense
my $matching = rule_of( 'json', { 'match' => [ { 'field' => 'user', 'regexp' => '^(?<NAME>[^@]+)' } ] },
	$refuses, $files, { 'test_offender' => ['ip'] } );
my %tracked;
ok( !defined( check( $matching, '{"user":"neti@example.org","kind":"ok","id":"7"}', 'now' => 1000, 'tracked' => \%tracked ) ),
	'a match refused by a gate' );
is( $tracked{seen}{7}{fields}{NAME}, 'neti', 'is filed with its capture' );

my $staged = rule_of(
	'raw',
	{
		'stages' => {
			'per'    => 'id',
			'stages' => [ { 'message_regexp' => ['^a (?<id>\d+) (?<FIRST>\w+)'] }, { 'message_regexp' => ['^b (?<id>\d+)'] } ]
		}
	},
	$refuses, $files,
	{ 'test_offender' => ['id'] }
);
%tracked = ();
check( $staged, 'a 7 neti', 'now' => 1000, 'tracked' => \%tracked );
ok( !defined( check( $staged, 'b 7', 'now' => 1001, 'tracked' => \%tracked ) ), 'a completed sequence refused by a gate' );
is( $tracked{seen}{7}{fields}{FIRST}, 'neti', 'is filed with the captures of its hits' );

# a line is one line, however many offenses of the one record it comes to
my $waiting = rule_of(
	'json',
	{ 'capture' => [ { 'gate' => [ { 'field' => 't', 'values' => ['c'] } ], 'key' => 'id' } ] },
	{ 'match'   => [ { 'field' => 't', 'regexp' => '^o$' } ] },
	{ 'key'     => { 'key' => 'id', 'defer' => 60 } },
	$files,
	{ 'test_offender' => ['ip'] }
);
my $keyed = rule_of(
	'syslog',
	{ 'daemons'        => ['x'] },
	{ 'capture_regexp' => [ { 'regexp' => '^from (?<id>\d+) %%%%SRC%%%%', 'key' => 'id' } ] },
	{ 'message_regexp' => [ { 'regexp' => '^fail (?<id>\d+)', 'key' => 'id', 'defer' => 60 }, '^from (?<id>\d+)' ] },
	$files,
	{ 'test_offender' => ['SRC'] }
);
%tracked = ();
foreach my $message ( 'fail 7', 'fail 7', 'from 7 192.0.2.1' ) {
	$keyed->check( Log::Parser::parse( 'bsd_syslog', 'Jul 12 08:15:50 host1 x[1]: ' . $message ),
		'w', { 'now' => 1000, 'tracked' => \%tracked } );
}
is( $tracked{seen}{7}{fields}{LINES}, 1, 'the line that completes two and is one itself is tallied the once' );
%tracked = ();
check( $waiting, '{"t":"o","id":"7"}', 'now' => 1000 + $_, 'tracked' => \%tracked ) foreach ( 1 .. 3 );
is( $tracked{seen}{7}{fields}{LINES}, 3, 'and three lines are three' );

#
# stages
#

sub two_stages {
	my (%second) = @_;

	return rule_of(
		'raw',
		{
			'stages' => {
				'per'    => 'SRC',
				'stages' =>
					[ { 'message_regexp' => ['^a %%%%SRC%%%%'] }, { 'message_regexp' => ['^b %%%%SRC%%%%'], %second } ]
			}
		},
		{ 'test_offender' => ['SRC'] }
	);
} ## end sub two_stages

foreach my $bound ( [ 60, 'within' => 60 ], [600] ) {
	my ( $seconds, @within ) = @{$bound};
	foreach my $late ( 0, 1 ) {
		my $rule = two_stages(@within);
		check( $rule, 'a 192.0.2.1', 'now' => 1000 );
		$rule->sweep_state( 1000 + $seconds + $late );
		my $found = check( $rule, 'b 192.0.2.1', 'now' => 1000 + $seconds + $late );
		is( defined($found) ? 1 : 0, 1 - $late, 'a hit ' . ( $seconds + $late ) . ' seconds on with ' . ( @within ? 'a within of 60' : 'no within' ) );
	}
}

foreach my $case (
	[ 'app.log',   4,   1, 'two lines between, in the one file' ],
	[ 'app.log',   5,   0, 'three lines between, in the one file' ],
	[ 'other.log', 900, 1, 'a line of another file, wherever in it' ],
	[ 'other.log', 1,   1, 'even one early in it' ],
	)
{
	my ( $source, $seq, $wanted, $desc ) = @{$case};
	my $rule = two_stages( 'skip' => 2 );
	check( $rule, 'a 192.0.2.1', 'now' => 1000, 'seq' => 1, 'source' => 'app.log' );
	my $found = check( $rule, 'b 192.0.2.1', 'now' => 1001, 'seq' => $seq, 'source' => $source );
	is( defined($found) ? 1 : 0, $wanted, 'a skip of 2 with ' . $desc );
}

#
# weigh
#

my $weighing = rule_of(
	'raw',
	{ 'message_regexp' => ['^fail %%%%SRC%%%%'] },
	{ 'weigh'          => { 'times' => 3, 'when' => [ { 'field' => 'MESSAGE', 'op' => 'contains', 'value' => 'root' } ] } },
	{ 'test_offender'        => ['SRC'] }
);
my $weighing_bound = bind_rule_gates( $weighing->rule_gates, {}, 'w' );
foreach my $case ( [ 'fail 192.0.2.1 for root', 3 ], [ 'fail 192.0.2.1 for neti', undef ] ) {
	my $offenses = $weighing->walk_line( $weighing_bound, Log::Parser::parse( 'raw', $case->[0] ), 'w', { 'now' => 1000 } );
	walk_offense( $weighing_bound, $offenses->[0] );
	is( $offenses->[0]{weight_times}, $case->[1], 'a when on the MESSAGE of "' . $case->[0] . '"' );
}

#
# never bound, as a rule under test_line is not
#

foreach my $gate ( { 'startup' => { 'grace' => 60 } }, { 'digest' => { 'var' => 'USER' } } ) {
	my ($type) = keys( %{$gate} );
	my $rule = rule_of( 'raw', { 'message_regexp' => ['^fail %%%%SRC%%%% (?<USER>\w+)'] }, $gate, { 'test_offender' => ['SRC'] } );
	my $found = eval { check( $rule, 'fail 192.0.2.1 neti', 'now' => 1000 ) };
	is( $@, '', 'a line can be tried on a rule with a ' . $type . ' gate' );
	is( $found->{data}{USER}, 'neti', 'and is let by with its captures as they were' );
}

done_testing;
