#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use Monitoring::Sneck::DangerNoodle::Sneck;
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::Target qw(compile_patterns);

my $state_of = \&Monitoring::Sneck::DangerNoodle::Sneck::state_of;
is( $state_of->(0),     'ok',       'exit 0' );
is( $state_of->(1),     'warning',  'exit 1' );
is( $state_of->(2),     'critical', 'exit 2' );
is( $state_of->(3),     'unknown',  'exit 3' );
is( $state_of->(4),     'errored',  'exit 4' );
is( $state_of->(-1),    'errored',  'exit -1' );
is( $state_of->(undef), 'errored',  'no exit' );

my $score = \&Monitoring::Sneck::DangerNoodle::Sneck::score;
is( $score->( { ok => 3, warning => 1, critical => 0, unknown => 0, errored => 0, waived => 5 } ),
	75, 'score leaves out waived' );
is( $score->( { ok => 1, errored => 2 } ), 33.33, 'errored counts against the score' );
is( $score->( { ok => 0, waived  => 2 } ), undef, 'nothing to score' );

my $sneck = Monitoring::Sneck::DangerNoodle::Sneck->new( schema => {}, jobs => {} );
ok( !eval { $sneck->normalize( { version => 2, data => {} } ); 1 }, 'unknown version refused' );
ok( !eval { $sneck->normalize( { version => 1 } );             1 }, 'no data refused' );
ok( !eval { $sneck->normalize( { version => 1, data => { checks => { 'bad name' => { exit => 0 } } } } ); 1 },
	'bad check name refused' );
is_deeply( $sneck->normalize( { version => 1, data => {} } ), { checks => {}, compliance => {} }, 'empty cache' );

my $clean = $sneck->normalize(
	{
		version => 1,
		data    => {
			checks => {
				http => { exit =>  0, output => 'OK', ran => '/bin/check_http', run_time => '0.25' },
				slow => { exit => -1, error  => 'timed out', output => 'x' x 5000 },
			},
			debugs     => { info => { exit => 0 } },
			compliance => {
				ssh => {
					exit         => 2,
					output       => 'root login on',
					control      => 'CIS-5.2.10',
					framework    => 'CIS',
					severity     => 'high',
					last_ran     => 1793500000,
					cached       => 1,
					waived       => 1,
					waived_until => '2026-12-31',
					waiver       => 'ticket 1',
				},
				odd => { exit => 'nope', control => '', waived_until => 'soon' },
			},
		},
	}
);
is( $clean->{checks}{http}{state},            'ok',              'check state' );
is( $clean->{checks}{http}{command},          '/bin/check_http', 'ran is the command' );
is( $clean->{checks}{http}{run_time},         0.25,              'run time' );
is( $clean->{checks}{slow}{state},            'errored',         'timed out check errored' );
is( length( $clean->{checks}{slow}{output} ), $Monitoring::Sneck::DangerNoodle::Sneck::MAX_TEXT, 'output truncated' );
ok( !exists( $clean->{checks}{info} ), 'debugs left out' );
is_deeply(
	$clean->{compliance}{ssh},
	{
		state        => 'critical',
		exit         => 2,
		output       => 'root login on',
		error        => undef,
		command      => undef,
		run_time     => undef,
		control      => 'CIS-5.2.10',
		framework    => 'CIS',
		severity     => 'high',
		waiver       => 'ticket 1',
		last_ran     => 1793500000,
		cached       => 1,
		sneck_waived => 1,
		waived_until => '2026-12-31',
	},
	'compliance result'
);
is( $clean->{compliance}{odd}{state},        'errored', 'bad exit is errored' );
is( $clean->{compliance}{odd}{control},      undef,     'empty control is undef' );
is( $clean->{compliance}{odd}{waived_until}, undef,     'bad date dropped' );

# waiver matching
my $compiled = sub {
	my (%waiver) = @_;
	my %compiled = ( id => $waiver{id}, framework => $waiver{framework} );
	foreach my $key (qw(checks controls slugs groups instances)) {
		$compiled{$key} = compile_patterns( $waiver{$key} // [] );
	}
	return \%compiled;
};
my $match    = \&Monitoring::Sneck::DangerNoodle::Waivers::match;
my $instance = { slug => 'www', group => 'web', groups => ['legacy'], instance => 'web-01' };
my @active   = (
	$compiled->( id => 1, controls => ['CIS-2.*'],  framework => 'CIS', groups => ['legacy'] ),
	$compiled->( id => 2, checks   => ['telnet_*'], controls  => ['OTHER'] ),
	$compiled->( id => 3, checks   => ['/^pkg_/'],  instances => ['db-*'] ),
);
is( $match->( \@active, $instance, { name => 'telnet_off', control => 'CIS-2.2.18', framework => 'CIS' } ),
	1, 'control and secondary group' );
is( $match->( \@active, $instance, { name => 'telnet_off', control => 'CIS-2.2.18' } ), undef, 'framework must match' );
is( $match->( \@active, $instance, { name => 'telnet_off', control => 'OTHER' } ), 2, 'check and control both match' );
is( $match->( \@active, $instance, { name => 'telnet_off' } ), undef,                 'no control when one is needed' );
is( $match->( \@active, $instance, { name => 'pkg_vulns' } ),  undef,                 'instance patterns' );
is( $match->( \@active, { %{$instance}, instance => 'db-01' }, { name => 'pkg_vulns' } ), 3, 'instance pattern match' );

done_testing;
