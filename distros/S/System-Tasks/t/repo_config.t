#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use MIME::Base64 qw(encode_base64);
use System::Tasks::Type::repo_config;
use System::InvAndConf::Util;
use System::Tasks;

# How repos are changed is tested in System::InvAndConf::Packages. This checks how
# repos.json is read, planned a repo at a time, run, and reported.

my $C   = 'System::Tasks::Type::repo_config';
my $tmp = tempdir( CLEANUP => 1 );

my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# the flag error is System::InvAndConf::Util's, so its wording can change
my ($allow_remove_error) = System::InvAndConf::Util::flag_errors( { allow_remove => [] }, 'allow_remove' );
my @bad = (
	[ { repos => { epel   => { state => 'gone' } } }, qr/state of epel "gone"/,  'bad state' ],
	[ { repos => { vendor => {} } },                  qr/present without a url/, 'present needs a url' ],
	[
		{ repos => { epel => { state => 'disabled', url => 'https://x' } } },
		qr/url of epel is only for present/,
		'add keys only for present'
	],
	[ { repos  => { epel => { colour => 'red', state => 'enabled' } } }, qr/unknown key "colour"/, 'unknown key' ],
	[ { repos  => { '-x' => { state => 'enabled' } } },                  qr/repo name "-x"/,       'bad name' ],
	[ { colour => {} },                                                  qr/unknown key "colour"/, 'unknown top key' ],
	[ { allow_remove => [] }, qr/\Q$allow_remove_error\E/,                                         'flags checked' ],
	[
		{ jails => { www => { repos => { epel => 'enabled' } } } },
		qr/repo epel in jail www is not a hash/,
		'jail repos checked'
	],
);
foreach my $bad (@bad) {
	like( $error_of->( sub { $C->can('plan')->( details => { config => $bad->[0] } ) } ), $bad->[1], $bad->[2] );
}

# What each target has, and what was planned.
my %repos = (
	host => [
		{ name => 'epel',   url => 'https://x',   enabled => 1 },
		{ name => 'vendor', url => 'https://old', enabled => 1, managed => 1 }
	],
	www => [ { name => 'FreeBSD', url => 'pkg+https://y', enabled => 1 } ],
);
my %after;
my ( @facts_for, @plans, @refreshes );
my $steps = sub { return [ { name => 'edit', path => "$tmp/file", original => "a\n", content => "b\n" } ] };
my %refuse;
{
	no warnings qw(redefine once);
	*System::InvAndConf::Packages::Config::Repos::facts = sub {
		my ( $class, %opts ) = @_;
		my $label = $opts{target}{jail} // 'host';
		push( @facts_for, $label );
		return { root => 1, fs_root => '', repos => $repos{$label}, repos_known => 1 };
	};
	*System::InvAndConf::Packages::Config::Repos::plan = sub {
		my ( $class, %opts ) = @_;
		die( 'repo ' . $opts{name} . " exists and was not added by dangernoodle\n" ) if $refuse{ $opts{name} };
		push( @plans, \%opts );
		my $plan = {
			action  => $opts{action},
			name    => $opts{name},
			updated => 0,
			skipped => [],
			steps   => $steps->( $opts{name} ),
			not_run => []
		};
		if ( $opts{dry_run} ) {
			$plan->{not_run} = $plan->{steps};
			$plan->{steps}   = [];
		}
		return $plan;
	}; ## end *System::InvAndConf::Packages::Config::Repos::plan = sub
	*System::InvAndConf::Packages::Inventory::Repos::collect = sub {
		my ( $class, %opts ) = @_;
		return $after{ $opts{target}{jail} // 'host' };
	};
	*System::InvAndConf::Packages::Config::plan = sub {
		my ( $class, %opts ) = @_;
		push( @refreshes, $opts{target}{jail} // 'host' );
		return {
			steps   => [ { name => 'refresh', command => [ '/bin/sh', '-c', 'echo refreshed' ] } ],
			not_run => []
		};
	};
}

my $config = {
	repos => {
		vendor =>
			{ url => 'https://vendor.example.com/apt', suites => ['trixie'], components => ['main'], key => 'KEY' },
		epel => { state => 'disabled' },
		old  => { state => 'absent' },
	},
	jails => {
		www => { repos => { FreeBSD => { state => 'disabled' } } },
		db  => { repos => { FreeBSD => { state => 'enabled' } } }
	},
};

my $plan = $C->can('plan')->( details => { config => $config }, os => 'freebsd', running => sub { $_[0] eq 'www' } );
is_deeply( [ map { $_->{label} } @{ $plan->{targets} } ], [ '', 'jail/db', 'jail/www' ], 'host then jails' );
is_deeply(
	[ map { $_->{name} . ':' . $_->{action} } @{ $plan->{targets}[0]{items} } ],
	[ 'epel:disable', 'vendor:add' ],
	'items sorted, absent left out without allow_remove'
);
like( $plan->{targets}[0]{skipped}[0]{why}, qr/does not allow removing/, 'absent skipped saying so' );
is( $plan->{targets}[1]{error}, 'jail not running', 'jail not running' );
is( $plan->{targets}[2]{error}, undef,              'running jail fine' );
is_deeply(
	[
		@{ $plan->{targets}[0]{items}[1]{manage} }
			{qw(action name url suites components key allow_unsigned refresh dry_run)}
	],
	[ 'add', 'vendor', 'https://vendor.example.com/apt', ['trixie'], ['main'], 'KEY', 0, 0, 0 ],
	'add options built'
);
is_deeply( \@plans, [], 'nothing planned up front' );

$plan = $C->can('plan')->( details => { config => { %{$config}, allow_remove => 1 } }, os => 'linux' );
is_deeply( [ map { $_->{name} } @{ $plan->{targets}[0]{items} } ], [qw(epel old vendor)], 'absent with allow_remove' );
is( $plan->{targets}[1]{error}, 'jails are only managed on FreeBSD', 'jails only on FreeBSD' );

# planning one item reads the target as it is now
@facts_for = ();
my $item_plan = $C->can('plan_item')->( $plan, $plan->{targets}[0], $plan->{targets}[0]{items}[0] );
is( $item_plan->{name}, 'epel', 'item planned' );
is_deeply( $plan->{targets}[0]{items}[0]{before}, $repos{host}, 'before kept' );
is_deeply( \@facts_for,                           ['host'],     'facts read for it' );

# dry run report
$plan = $C->can('plan')->( details => { config => { repos => { epel => { state => 'disabled' } } }, dry_run => 1 } );
$C->can('plan_item')->( $plan, $plan->{targets}[0], $_ ) foreach ( @{ $plan->{targets}[0]{items} } );
is( $C->can('report')->($plan), "dry run, nothing was changed\nwould edit $tmp/file\n-a\n+b\n", 'dry run report' );
is( $C->can('report')->( { missing => 1 } ), "no repos given, nothing to do\n",                 'missing report' );

# through the runner
my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp" );
my $run    = sub {
	my ($details) = @_;
	my $result = $runner->run(
		task       => { id => 9, job_type => 'repo_config', job_details => $details, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	return ( $result, scalar( read_file("$tmp/out/stdout") ) );
};

write_file( "$tmp/file", "a\n" );
%after = (
	host => [
		{ name => 'epel',   enabled => 0 },
		{ name => 'vendor', url     => 'https://vendor.example.com/apt', enabled => 1 }
	]
);
@plans = @refreshes = ();
my ( $result, $stdout ) = $run->(
	{
		config => {
			repos => {
				epel   => { state => 'disabled' },
				vendor => { url   => 'https://vendor.example.com/apt', suites => ['trixie'] }
			},
			update_db => 1
		}
	}
);
is( $result->{state},       'failed', 'second edit of the same file fails, as it changed' );
is( $result->{changed},     1,        'changed' );
is( read_file("$tmp/file"), "b\n",    'first edit done' );
is_deeply( [ map { $_->{name} } @plans ], [qw(epel vendor)], 'planned a repo at a time' );
is_deeply( \@refreshes,                   ['host'],          'refreshed after a change' );
like( $stdout, qr/^disabled epel$/m,                       'reported what took' );
like( $stdout, qr/^failed vendor, see the output above$/m, 'reported what failed' );
like( $stdout, qr/^refreshed the package database$/m,      'reported the refresh' );

# a repo that can not be planned fails the task, the rest still done
write_file( "$tmp/file", "a\n" );
%refuse    = ( epel => 1 );
@refreshes = ();
( $result, $stdout )
	= $run->( { config => { repos => { epel => { state => 'disabled' }, vendor => { url => 'https://v' } } } } );
is( $result->{state}, 'failed', 'refused repo fails the task' );
like( $stdout, qr/^not done epel, repo epel exists and was not added by dangernoodle$/m, 'saying why' );
is( read_file("$tmp/file"), "b\n", 'the rest still done' );
is_deeply( \@refreshes, [], 'no refresh without update_db' );
%refuse = ();

# nothing to change
$steps = sub { return [] };
( $result, $stdout )
	= $run->( { config => { repos => { epel => { state => 'disabled' } }, update_db => 1 } } );
is( $result->{state},   'ok', 'nothing to do is ok' );
is( $result->{changed}, 0,    'not changed' );
like( $stdout, qr/^nothing changed$/m, 'says so' );

# without repos.json
( $result, $stdout ) = $run->( {} );
is( $result->{state}, 'ok', 'missing repos.json is ok' );
like( $stdout, qr/no repos given/, 'saying so' );

done_testing();
