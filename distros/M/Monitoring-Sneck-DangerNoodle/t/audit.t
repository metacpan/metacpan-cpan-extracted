#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON;
use Monitoring::Sneck::DangerNoodle::Audit;

my @sent;
my $audit = Monitoring::Sneck::DangerNoodle::Audit->new(
	config  => {},
	process => 'daemon',
	sink    => sub { push( @sent, [@_] ) },
);

my $last = sub {
	my $entry = JSON->new->decode( $sent[-1][0] );
	return ( $entry, $sent[-1][1] );
};

my ( $entry, $priority ) = $last->();
is( $entry->{event}, 'audit.start', 'starts with audit.start' );
is( $priority,       'info',        'audit.start is info' );

$audit->log( event => 'job.create', ok => 1 );
( $entry, $priority ) = $last->();
is( $priority, 'info', 'a change is info' );

$audit->log( event => 'job.create', ok => 0, denied => 1 );
( $entry, $priority ) = $last->();
is( $priority, 'warning', 'a refusal is warning' );

$audit->log( event => 'agent.auth', ok => 0 );
is( ( $last->() )[1], 'warning', 'a failed agent login is warning' );

$audit->log( event => 'agent.auth', ok => 1 );
is( ( $last->() )[1], 'info', 'a agent login that worked is info' );

$audit->log( event => 'config.export', ok => 1, priority => 'notice' );
( $entry, $priority ) = $last->();
is( $priority, 'notice', 'a given priority is used' );
ok( !exists( $entry->{priority} ), 'priority is not put in the entry' );
is( Monitoring::Sneck::DangerNoodle::Audit::verify_chain( map { $_->[0] } @sent ),
	undef, 'the chain holds without priority in it' );

my $off = Monitoring::Sneck::DangerNoodle::Audit->new(
	config  => { syslog_audit => 0 },
	process => 'daemon',
	sink    => sub { push( @sent, [@_] ) },
);
my $count = scalar(@sent);
$off->log( event => 'job.create', ok => 1 );
is( scalar(@sent), $count, 'nothing is sent with syslog_audit off' );

done_testing;
