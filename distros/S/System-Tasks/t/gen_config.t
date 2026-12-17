#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file);
use System::InvAndConf;
use System::Tasks;
use System::Tasks::Type::gen_config;

# How each core unit is planned is tested in its own test. This uses
# units of fake areas, beta needing alpha and delta only going after it,
# to check the config is handed over as it is and the units are done in
# order, those needing a failed one left alone, those only after it not.

my $G = 'System::Tasks::Type::gen_config';

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

my @planned;
{

	package Fake::Unit::Config;

	sub check_config { return () }
	sub facts        { return { root => 1 } }

	# A step running the config's run, its unit's key from the package.
	sub plan {
		my ( $class, %opts ) = @_;
		push( @planned, [ $class, \%opts ] );
		die("bad config\n") if $opts{config}{die};
		my ($key) = $class =~ /\AFake::(\w+)::Config\z/;
		$key = lc($key);
		my $step = {
			name    => 'run',
			item    => $key,
			group   => $key,
			summary => 'run ' . $key,
			command => [ '/bin/sh', '-c', $opts{config}{run} // 'true' ],
			env     => {},
		};
		my $list = 'steps';
		$list = 'not_run' if $opts{dry_run};
		my %plan = ( dry_run => ( $opts{dry_run} ? 1 : 0 ), skipped => [], steps => [], not_run => [] );
		push( @{ $plan{$list} }, $step );

		if ( $opts{config}{refuse} ) {
			push( @{ $plan{skipped} }, { kind => 'thing', name => 'x', why => 'refused', fail => 1 } );
		}
		return \%plan;
	} ## end sub plan
	sub apply { return { ok => 1 } }

	package Fake::Alpha::Config;
	our @ISA = ('Fake::Unit::Config');

	package Fake::Beta::Config;
	our @ISA = ('Fake::Unit::Config');

	package Fake::Gamma::Config;
	our @ISA = ('Fake::Unit::Config');

	package Fake::Delta::Config;
	our @ISA = ('Fake::Unit::Config');

	package Fake::Alpha;
	our %AREA = ( configs => [ { key => 'alpha', module => 'Fake::Alpha::Config' } ] );
	sub collect { return {} }

	package Fake::Beta;
	our %AREA
		= ( after => ['alpha'], configs => [ { key => 'beta', module => 'Fake::Beta::Config', needs => ['alpha'] } ] );
	sub collect { return {} }

	package Fake::Gamma;
	our %AREA = ( configs => [ { key => 'gamma', module => 'Fake::Gamma::Config' } ] );
	sub collect { return {} }

	package Fake::Delta;
	our %AREA = (
		after   => ['alpha'],
		configs => [ { key => 'delta', module => 'Fake::Delta::Config', after => ['alpha'] } ]
	);
	sub collect { return {} }

	package main;
}
$INC{$_} = __FILE__
	foreach qw(Fake/Alpha.pm Fake/Alpha/Config.pm Fake/Beta.pm Fake/Beta/Config.pm Fake/Gamma.pm Fake/Gamma/Config.pm
	Fake/Delta.pm Fake/Delta/Config.pm);
System::InvAndConf->register_area('Fake::Alpha');
System::InvAndConf->register_area('Fake::Beta');
System::InvAndConf->register_area('Fake::Gamma');
System::InvAndConf->register_area('Fake::Delta');

is( System::Tasks::type_module('gen_config'), $G, 'its own type' );

# planning
is( $G->can('plan')->( details => {} )->{missing},                               1, 'no config' );
is( $G->can('plan')->( details => { config => { alpha => undef } } )->{missing}, 1, 'no unit given' );
like( $error_of->( sub { $G->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'not a hash' );
like(
	$error_of->( sub { $G->can('plan')->( details => { config => { nope => {} } } ) } ),
	qr/no config unit named nope/,
	'a unknown unit'
);
like(
	$error_of->( sub { $G->can('plan')->( details => { config => { network => {} } } ) } ),
	qr/\Anetwork is not done by gen_config, see network_config$/m,
	'network refused'
);
@planned = ();
my $plan = $G->can('plan')->( details => { config => { beta => { force => 1 }, alpha => {} }, dry_run => 1 } );
is_deeply( $plan->{plan}{order},   [qw(alpha beta)], 'planned in the library\'s order' );
is_deeply( $planned[1][1]{config}, { force => 1 },   'the config handed over as it is, flags and all' );
is( $planned[1][1]{dry_run}, 1, 'dry_run too' );
ok( !exists( $planned[1][1]{force} ), 'flags only in the config' );

# running
my $tmp   = tempdir( CLEANUP => 1 );
my $tasks = System::Tasks->new( tmp_dir => "$tmp/tmp" );
my $id    = 0;
my $run   = sub {
	my ($details) = @_;
	$id++;
	my $result = $tasks->run(
		task       => { id => $id, job_type => 'gen_config', job_details => $details, run_timeout => 60 },
		output_dir => "$tmp/out$id",
	);
	return ( $result, scalar( read_file("$tmp/out$id/stdout") ) );
};

my ( $result, $stdout ) = $run->( { config => { alpha => { run => 'echo did alpha' }, beta => {} } } );
is( $result->{state}, 'ok', 'done' );
like( $stdout, qr/^did alpha$/m,                                         'its steps run' );
like( $stdout, qr/\nalpha:\ndid: run alpha\n\nbeta:\ndid: run beta\n\z/, 'each unit reported, in order' );

( $result, $stdout ) = $run->( { config => { alpha => { run => 'exit 3' }, beta => {}, delta => {} } } );
is( $result->{state}, 'failed', 'a failed step fails it' );
like( $stdout, qr/^failed, failed: run alpha$/m,                     'saying so' );
like( $stdout, qr/^beta:\nnot done, it needs alpha, which failed$/m, 'and what needs it is not done' );
like( $stdout, qr/^did: run delta$/m,                                'what only goes after it still done' );

( $result, $stdout ) = $run->( { config => { alpha => { die => 1 }, beta => {}, delta => {} } } );
is( $result->{state}, 'failed', 'a unit that can not be planned fails it' );
like( $stdout, qr/^alpha:\nnot done, bad config$/m,                  'saying why' );
like( $stdout, qr/^beta:\nnot done, it needs alpha, which failed$/m, 'what needs it not done' );
like( $stdout, qr/^did: run delta$/m,                                'what only goes after it done' );

( $result, $stdout ) = $run->( { config => { alpha => { refuse => 1 }, beta => {} } } );
is( $result->{state}, 'failed', 'a refused change fails it' );
like( $stdout, qr/^thing x: refused$/m, 'saying so' );
like( $stdout, qr/^did: run beta$/m,    'the rest still done' );

# a refused change wins over an earlier unit's failed step
( $result, $stdout ) = $run->( { config => { alpha => { run => 'exit 3' }, gamma => { refuse => 1 } } } );
like( $stdout, qr/\nalpha:\n.*\ngamma:\n/s, 'alpha first' );
is( $result->{state}, 'failed', 'a failed step and a refused change fail it' );
is( $result->{exit},  1,        'with exit 1, not the step\'s' );

# a timeout is what it ends with, even with a refused change
$id++;
$result = $tasks->run(
	task => {
		id          => $id,
		job_type    => 'gen_config',
		job_details => { config => { alpha => { refuse => 1 } } },
		run_timeout => 0
	},
	output_dir => "$tmp/out$id",
);
is( $result->{state}, 'run_timed_out', 'out of time with a refused change is run_timed_out' );

( $result, $stdout ) = $run->( { config => { alpha => {} }, dry_run => 1 } );
is( $result->{state}, 'ok', 'dry run' );
like( $stdout, qr/^alpha:\ndry run, nothing was changed\nwould run alpha$/m, 'says what it would do' );

( $result, $stdout ) = $run->( {} );
is( $result->{state}, 'ok', 'nothing given is ok' );
like( $stdout, qr/^no config given, nothing to do$/m, 'saying so' );

done_testing();
