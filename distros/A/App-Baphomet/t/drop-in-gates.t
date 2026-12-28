#!perl
# the gate types of this dist among those of Log::Gate... found by name, and
# answering for themselves what the framework and the gates beside them ask
use 5.006;
use strict;
use warnings;
use Test::More;

use App::Baphomet::Rule ();
use Log::Gate           qw( gate_class );

foreach my $type (qw( ban_not_internal ban_var banished breadth detection_var forgive namtar_list pressure scored )) {
	my $class = gate_class( $type, 'here' );
	is( $class, 'Log::Gate::' . $type, 'a ' . $type . ' gate is found' );
	ok( $class->isa('Log::Gate'), '... and is a gate' );
}

# a json rule of the passed gates, or what it is refused with
sub refusal {
	my (@gates) = @_;

	return '' if eval { App::Baphomet::Rule->new( 'name' => 'json/x', 'def' => { 'rule_gates' => \@gates } ); 1 };
	return $@ =~ s/ at \S+ line \d+\.\n\z//r;
}

my $match  = { 'match'   => [ { 'field' => 'user', 'regexp' => '^neti' } ] };
my $digest = { 'digest'  => { 'var' => 'user' } };
my $ban    = { 'ban_var' => ['ip'] };

is( refusal( $match, $digest, $ban, { 'namtar_list' => { 'list' => 'bait' } } ), '', 'a list of the offender may be beside a digest' );
is(
	refusal( $match, $digest, $ban, { 'namtar_list' => { 'list' => 'bait', 'var' => 'user' } } ),
	'The digest gate of the rule "json/x" (rule_gates entry 1) hashes user where it is, and the namtar_list gate'
		. ' that reads it would only ever see the hash... give it a into',
	'one of the var it hashes may not'
);
is(
	refusal( $match, $digest, { 'ban_var' => ['user'] } ),
	'The digest gate of the rule "json/x" (rule_gates entry 1) hashes user, which a ban_var names, and a offender has to be the value itself',
	'nor may a ban_var of it'
);
is( refusal( $match, $digest, { 'detection_var' => ['user'] } ), '', 'while a detection_var may' );

# a pressure gate that was never bound, as under test_line, has no count to ask
# for and lets every line by
my $harsher = App::Baphomet::Rule->new(
	'name' => 'raw/x',
	'def'  => {
		'rule_gates' => [
			{ 'message_regexp' => ['^fail %%%%SRC%%%% (?<USER>\w+)'] },
			{ 'pressure'       => { 'above' => 5, 'seconds' => 60 } },
			{ 'ban_var'        => ['SRC'] }
		]
	}
);
my $found = eval { $harsher->check( { 'message' => 'fail 192.0.2.1 neti' }, 'w', { 'now' => 1000 } ) };
is( $@, '', 'a line can be tried on a rule with a pressure gate' );
is( $found->{data}{USER}, 'neti', 'and is let by with its captures as they were' );

done_testing;
