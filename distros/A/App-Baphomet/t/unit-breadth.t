#!perl
# direct unit tests for Log::Gate::breadth
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Gate::breadth ();

# the rules with live hits against each address, and what was asked for
my %hit = (
	'203.0.113.9'  => [ 'syslog/sshd', 'syslog/vsftpd' ],
	'203.0.113.10' => ['syslog/vsftpd'],
);
my @asked;

sub breadth_gate {
	my (%args) = @_;

	my $gate = Log::Gate::breadth->new(
		'type'  => 'breadth',
		'args'  => { 'rules' => 3, 'seconds' => 3600, %args },
		'where' => 'the gate',
		'rule'  => { 'name' => 'http/scan' },
	);
	return $gate->bound( { 'rules_hit' => sub { push( @asked, [@_] ); return $hit{ $_[0] } // []; } }, 'the rule "x"' );
}

my $gate = breadth_gate();
is( $gate->{rule_name}, 'http/scan', 'it keeps the name of the rule it is of' );
is( $gate->pass, 'offender', 'with no var it is asked of each offender' );
is_deeply( [ $gate->needs ], ['rules_hit'], 'it needs the galla\'s hits' );

is( $gate->holds( {}, '203.0.113.9', 10_000 ), 1, 'two other rules and its own are three' );
is_deeply( $asked[-1], [ '203.0.113.9', 6400 ], 'the hits are read back the seconds from the line' );
is( $gate->holds( {}, '203.0.113.10', 10_000 ), 0, 'one other and its own are two' );
is( $gate->holds( {}, '198.51.100.5', 10_000 ), 0, 'none and its own is one' );
is( $gate->holds( {}, undef, 10_000 ), 0, 'no address holds on nothing' );

%hit = ( '203.0.113.9' => [ 'http/scan', 'syslog/sshd' ] );
is( $gate->holds( {}, '203.0.113.9', 10_000 ), 0, 'its own rule among the hits is counted once' );

%hit = ( '203.0.113.9' => [ 'syslog/sshd', 'syslog/vsftpd', 'syslog/dovecot' ] );
my $only = breadth_gate( 'of' => [ 'syslog/sshd', 'syslog/dovecot' ] );
is( $only->holds( {}, '203.0.113.9', 10_000 ), 1, 'with of, the rules it names and its own' );
is( breadth_gate( 'of' => 'syslog/sshd' )->holds( {}, '203.0.113.9', 10_000 ), 0, 'and no others' );

my $by_var = breadth_gate( 'var' => 'PEER', 'rules' => 2 );
is( $by_var->pass, 'result', 'with a var it is asked once of the offense' );
is( $by_var->holds( { 'PEER' => '203.0.113.9' }, '198.51.100.5', 10_000 ), 1, 'and checks the var, not the offender' );

foreach my $bad ( [ { 'rules' => 1 }, qr/^the gate has a rules that is not a int of two or more/ ], [ { 'of' => 'sshd' }, qr/^the gate has a of that is not a rule name/ ] ) {
	ok( !eval { Log::Gate::breadth->new( 'type' => 'breadth', 'args' => { 'rules' => 3, 'seconds' => 60, %{ $bad->[0] } }, 'where' => 'the gate' ); 1 },
		'a entry of ' . join( ', ', %{ $bad->[0] } ) . ' is refused' );
	like( $@, $bad->[1], 'and says why' );
}

done_testing();
