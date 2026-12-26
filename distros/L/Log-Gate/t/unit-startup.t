#!perl
# direct unit tests for Log::Gate::startup
use 5.006;
use strict;
use warnings;
use Test::More;

use Log::Gate::startup ();

my $uptime;

sub startup_gate {
	my $gate = Log::Gate::startup->new( 'type' => 'startup', 'args' => { 'grace' => 120 }, 'where' => 'the gate' );
	return $gate->bound( { 'uptime' => sub { return $uptime; } }, 'the rule "x"' );
}

my $startup = startup_gate();
is( $startup->phase, 'line', 'startup is of the line phase' );
is( $startup->early, 1,      'and may be asked before anything is made of the line' );
$uptime = 0;
is( $startup->ask( { 'parsed' => {} } ), 0, 'a program just up turns the line away' );
$uptime = 119;
is( $startup->ask( { 'parsed' => {} } ), 0, 'as does one a second short of the grace' );
$uptime = 120;
is( $startup->ask( { 'parsed' => {} } ), 1, 'one up as long as the grace lets it by' );
$uptime = undef;
is( $startup->ask( { 'parsed' => {} } ), 1, 'and so does one there is no uptime of' );
ok( !eval { Log::Gate::startup->new( 'type' => 'startup', 'args' => { 'grace' => 0 }, 'where' => 'the gate' ); 1 }, 'a grace of nothing is refused' );

done_testing();
