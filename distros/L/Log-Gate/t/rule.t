#!perl
# Log::Gate::Rule, a list of gates taken from a line to a verdict with nothing
# but this dist... every type of line, what a list is refused for, and the
# state kept between lines
use 5.006;
use strict;
use warnings;
use Test::More;
use lib 't/lib';

use Log::Gate       qw( bind_rule_gates walk_offense );
use Log::Gate::Rule ();
use Log::Parser     ();

# what a rule is refused with, or a empty string for one that is not
sub refusal {
	my (%opts) = @_;

	return '' if eval { Log::Gate::Rule->new(%opts); 1 };
	return $@ =~ s/ at \S+ line \d+\.\n\z//r;
}

#
# the whole of it, as the synopsis of Log::Gate has it
#

my $guesses = Log::Gate::Rule->new(
	'name'       => 'guesses',
	'type'       => 'syslog',
	'rule_gates' => [
		{ 'daemons'        => ['sshd'] },
		{ 'message_regexp' => ['^Invalid user (?<USER>\S+) from %%%%SRC%%%%'] },
		{ 'country'        => { 'isnot' => ['US'], 'vars' => ['SRC'] } },
		{ 'mark'           => { 'name'  => 'guessed', 'ttl' => 21600, 'var' => 'SRC' } },
	],
);
isa_ok( $guesses, 'Log::Gate::Rule' );
is( $guesses->type, 'syslog', 'its type' );
is_deeply(
	[ map { $_->{type} } @{ $guesses->rule_gates } ],
	[ 'daemons', 'message_regexp', 'country', 'mark' ],
	'its gates, in the order written'
);

my %country = ( '192.0.2.7' => 'NL', '198.51.100.4' => 'US' );
my %marks;
my $bound = bind_rule_gates(
	$guesses->rule_gates,
	{ 'locator' => sub { return $country{ $_[0] }; }, 'marks' => sub { return \%marks; } },
	'The rule "guesses"'
);

# the users of the offenses a line leaves standing
sub guessed {
	my ($line) = @_;

	my @stood;
	foreach my $offense ( @{ $guesses->walk_line( $bound, Log::Parser::parse( 'syslog', $line ) ) } ) {
		if ( walk_offense( $bound, $offense ) ) {
			push( @stood, $offense->{data}{USER} );
		}
	}
	return \@stood;
} ## end sub guessed

is_deeply( guessed('Jul 12 08:15:50 mail01 sshd[1]: Invalid user neti from 192.0.2.7'), ['neti'], 'a line every gate lets by stands' );
is_deeply( [ keys( %{ $marks{guessed} } ) ], ['192.0.2.7'], 'and is marked' );
cmp_ok( $marks{guessed}{'192.0.2.7'}{expires}, '>', time + 21500, 'for its ttl from the time of the line' );
is_deeply( guessed('Jul 12 08:15:50 mail01 sshd[1]: Invalid user neti from 198.51.100.4'), [], 'one a offense gate vetoes does not' );
is_deeply( guessed('Jul 12 08:15:50 mail01 cron[1]: Invalid user neti from 192.0.2.7'), [], 'nor one a line gate turns away' );
is_deeply( guessed('Jul 12 08:15:50 mail01 sshd[1]: Server listening on 192.0.2.7'), [], 'nor one that does not match' );
is_deeply( [ keys( %{ $marks{guessed} } ) ], ['192.0.2.7'], 'and none of those are marked' );
is_deeply( $guesses->walk_line( $bound, undef ), [], 'a line that did not parse makes nothing' );

#
# a rule of each of the other types
#

my %of_type = (
	'raw' => [ 'raw', 'fail 192.0.2.7', { 'message_regexp' => ['^fail %%%%SRC%%%%'] }, 'SRC' ],
	'http' => [
		'http_access', '192.0.2.7 - - [12/Jul/2026:08:15:50 -0500] "GET /.env HTTP/1.1" 404 196',
		{ 'status' => ['404'] }, 'host'
	],
	'http_error' => [
		'apache_error', '[Wed Oct 11 14:32:52 2000] [error] [client 192.0.2.7] client denied by server configuration: /x',
		{ 'level' => ['error'] }, 'client'
	],
	'json' => [ 'json', '{"kind":"bad","peer":"192.0.2.7"}', { 'gate' => [ { 'field' => 'kind', 'values' => ['bad'] } ] }, 'peer' ],
);
foreach my $type ( sort( keys(%of_type) ) ) {
	my ( $parser, $line, $gate, $var ) = @{ $of_type{$type} };
	my $rule  = Log::Gate::Rule->new( 'name' => 'x', 'type' => $type, 'rule_gates' => [$gate] );
	my $found = $rule->check( Log::Parser::parse( $parser, $line ) );
	is( $found->{data}{$var}, '192.0.2.7', 'a ' . $type . ' rule makes a offense of its line' );
	ok( !defined( $rule->check( {} ) ), '... and not of one that is not of its type' );
}

#
# what is refused
#

my @matches = ( { 'message_regexp' => ['^fail'] } );
is( refusal( 'rule_gates' => \@matches ), 'The rule "unnamed" has no type', 'no type' );
is( refusal( 'name' => 'x', 'type' => 'csv', 'rule_gates' => \@matches ),
	'The rule "x" is of the type "csv", which is not a rule type', 'a type that is not one' );
is( refusal( 'name' => 'x', 'type' => 'raw' ),
	'The rule "x" has no gate that makes a offense of a line or judges one, so every line would be a offense', 'no gates' );
is( refusal( 'name' => 'x', 'type' => 'json', 'rule_gates' => [ { 'sample' => { 'every' => 2 } } ] ),
	'The rule "x" has no gate that makes a offense of a line or judges one, so every line would be a offense',
	'none that makes or judges' );
like( refusal( 'name' => 'x', 'type' => 'raw', 'rule_gates' => [ { 'gate' => [ { 'field' => 'a', 'values' => ['b'] } ] } ] ),
	qr/^The rule "x" has no message_regexp or stages gate.* fields to judge$/, 'a judge of fields on a message with none' );
is( refusal( 'name' => 'x', 'type' => 'raw', 'rule_gates' => [ @matches, { 'country' => { 'isnot' => ['US'] } } ] ),
	'The country gate of the rule "x" (rule_gates entry 1) keys on the offender, and no gate above it names one',
	'a gate reading the offender with none named' );
is(
	refusal( 'name' => 'x', 'type' => 'raw', 'rule_gates' => [ @matches, { 'test_offender' => ['SRC'] }, { 'country' => { 'isnot' => ['US'] } } ] ),
	'', 'which loads below a gate that names them'
);
like( refusal( 'name' => 'x', 'type' => 'http', 'rule_gates' => \@matches ), qr/ is on a http rule, and only a /, 'a gate its lines have nothing for' );

#
# what is kept between lines
#

sub correlating {
	return Log::Gate::Rule->new(
		'name'       => 'x',
		'type'       => 'raw',
		'rule_gates' => [
			{ 'capture_regexp' => [ { 'regexp' => '^from (?<id>\d+) %%%%SRC%%%%', 'key' => 'id', 'ttl' => 60 } ] },
			{ 'message_regexp' => [ { 'regexp' => '^fail (?<id>\d+)', 'key' => 'id' } ] },
		],
	);
}
sub raw { return Log::Parser::parse( 'raw', $_[0] ); }

my $first = correlating();
is( $first->dump_state, undef, 'a rule that has seen nothing has no state' );
$first->check( raw('from 7 192.0.2.7'), 'a.log', { 'now' => 1000 } );
my $state = $first->dump_state;
ok( defined($state), 'one that has kept something does' );

my $second = correlating();
ok( !defined( $second->check( raw('fail 7'), 'a.log', { 'now' => 1010 } ) ), 'a rule with out it makes nothing' );
$second->restore_state( $state, 1010 );
ok( !defined( $second->check( raw('fail 7'), 'b.log', { 'now' => 1010 } ) ), 'nor of the line of another scope' );
is( $second->check( raw('fail 7'), 'a.log', { 'now' => 1010 } )->{data}{SRC}, '192.0.2.7', 'and with it restored, it does' );
$second->sweep_state(1060);
is( $second->dump_state, undef, 'a sweep drops what has expired' );

done_testing;
