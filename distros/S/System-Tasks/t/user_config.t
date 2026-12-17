#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file);
use System::InvAndConf::Users::Inventory::Local;
use System::Tasks::Type::user_config;
use System::InvAndConf::Users::Config;
use System::Tasks;

my $C = 'System::Tasks::Type::user_config';
my $L = 'System::InvAndConf::Users::Inventory::Local';

local *System::InvAndConf::Util::find_in_path = sub { return '/usr/sbin/' . $_[0] };

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# checking the config
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->can('plan')->( details => { config => [] } ) } ), qr/config is not a hash/, 'not a hash' );
# what the library's own check says, so its wording can change
foreach my $bad (
	[ { people => {} },                                      'unknown key' ],
	[ { users  => { jdoe => { state => 'gone' } } },         'bad state' ],
	[ { jails  => { www  => { users => { '-x' => {} } } } }, 'bad user name in a jail' ],
	)
{
	my ( $bad_config, $name ) = @{$bad};
	is( $error_of->( sub { $C->can('plan')->( details => { config => $bad_config } ) } ),
		'config is not valid, ' . join( ', ', System::InvAndConf::Users::Config->check_config($bad_config) ) . "\n",
		'invalid: ' . $name );
}

# made up facts
my $facts = sub {
	my $users
		= $L->can('parse_passwd')
		->(
		"root:x:0:0:root:/root:/bin/sh\njdoe:x:2001:2001::/home/jdoe:/bin/sh\nolduser:x:2002:2002::/home/olduser:/bin/sh\n"
		);
	$L->can('parse_shadow')->( $users, "root:*:1::::::\njdoe:*:1::::::\nolduser:*:1::::::\n" );
	return {
		users          => $users,
		groups         => $L->can('parse_group')->("root:x:0:\njdoe:x:2001:\nolduser:x:2002:\n"),
		password_known => 1,
		keys_known     => 1,
		keys           => { root => '', jdoe => '', olduser => '' },
		min_uid        => 1000,
		min_gid        => 1000,
		root           => 1,
		nss            => { users => {}, groups => {} },
	};
}; ## end $facts = sub
my $config = {
	groups => { ops => { gid => 3000 } },
	users  => {
		jdoe    => { groups => ['ops'], shell => '/bin/bash' },
		olduser => { state  => 'absent' },
		root    => { state  => 'locked' }
	},
	jails => { www => { users => { web => {} } }, db => { users => { pg => {} } } },
};
# the host and www can be read, db can not, as if not running
my $plan = $C->can('plan')->(
	details => { config => { %{$config}, allow_remove => 1 } },
	os      => 'freebsd',
	facts   => { %{ $facts->() }, jails => { www => $facts->() } },
);
is( $plan->{error}, undef, 'planned' );
my @steps      = @{ $plan->{plan}{steps} };
my @host_steps = grep { !defined( $_->{jail} ) } @steps;
my @jail_steps = grep { defined( $_->{jail} ) } @steps;
is_deeply( [ map { $_->{jail} // '' } @steps ], [ '', '', '', 'www' ], 'host first, then jails' );
is_deeply(
	[ map { $_->{name} . ' ' . $_->{item} } @host_steps ],
	[ 'group_add ops', 'user_mod jdoe', 'user_del olduser' ],
	'groups, users, removals'
);
is_deeply(
	[ map { $_->{command} } @jail_steps ],
	[ [ 'jexec', 'www', 'pw', 'useradd', '-n', 'web', '-m' ] ],
	'jail plan'
);
isnt( $host_steps[0]{group}, $jail_steps[0]{group}, 'a failure on the host does not stop the jail' );

# the whys are the library's, so only that each says one
my @skipped = @{ $plan->{plan}{skipped} };
my ($root_skipped) = grep { $_->{kind} eq 'user' && $_->{name} eq 'root' } @skipped;
my ($db_skipped)   = grep { $_->{kind} eq 'jail' && $_->{name} eq 'db' } @skipped;
is( $root_skipped->{fail}, 1, 'root refused' );
ok( defined( $root_skipped->{why} ) && $root_skipped->{why} ne '', 'saying why' );
is( $db_skipped->{fail}, 1, 'a jail not running skipped' );
ok( defined( $db_skipped->{why} ) && $db_skipped->{why} ne '', 'saying why' );
is( System::Tasks::plan_failed($plan), 1, 'refused and skipped fail the task' );

# jails off FreeBSD; what it says is the library's, so it is checked
# against what the library dies with for the same
my %linux_manage = (
	config => { users => { jdoe => {} }, jails => { www => {} } },
	os     => 'linux',
	facts  => $facts->(),
);
my $linux = $C->can('plan')->(
	details => { config => $linux_manage{config} },
	os      => $linux_manage{os},
	facts   => $linux_manage{facts}
);
my $linux_error = eval { System::InvAndConf::Users::Config->plan(%linux_manage); 1 } ? '' : $EVAL_ERROR;
isnt( $linux_error, '', 'no jails on Linux' );
is( $linux->{error} . "\n", $linux_error, 'saying why' );
is( $C->can('report')->($linux), "not done, $linux->{error}\n", 'reported' );
is( $C->can('plan')->( details => {} )->{missing}, 1, 'no config' );

# the step summaries are the library's, so the report is checked against them
my $report = $C->can('report')->(
	$plan,
	[
		{ summary => $steps[0]{summary}, state => 'ok' },
		{ summary => $steps[1]{summary}, state => 'failed' },
		{ summary => $steps[2]{summary}, state => 'not_run' },
		{ summary => $steps[3]{summary}, state => 'ok' },
	]
);
like( $report, qr/^user root: \Q$root_skipped->{why}\E$/m,      'skipped' );
like( $report, qr/^jail db: \Q$db_skipped->{why}\E$/m,          'jail skipped' );
like( $report, qr/^did: \Q$steps[0]{summary}\E$/m,              'done' );
like( $report, qr/^failed, failed: \Q$steps[1]{summary}\E$/m,   'failed' );
like( $report, qr/^not done: \Q$steps[2]{summary}\E$/m,         'not reached' );
like( $report, qr/^did: \Q$steps[3]{summary}\E$/m,              'the jail still done' );

my $dry = $C->can('plan')->(
	details => { config => { users => { jdoe => { shell => '/bin/bash' } } }, dry_run => 1 },
	os      => 'linux',
	facts   => { %{ $facts->() }, root => 0 },
);
is_deeply( [ map { $_->{name} . ' ' . $_->{item} } @{ $dry->{plan}{not_run} } ], ['user_mod jdoe'], 'dry run plan' );
is(
	$C->can('report')->($dry),
	"dry run, nothing was changed\nwould $dry->{plan}{not_run}[0]{summary}\n",
	'dry run report'
);
is( $C->can('report')->( { missing => 1, dry_run => 0 } ), "no users given, nothing to do\n", 'missing' );

# through the runner, stdin given to the step, a failure stopping its host but not the jails
{
	no warnings qw(redefine once);
	my $step = sub {
		my ( $group, $summary, $script, %extra ) = @_;
		return {
			group   => $group,
			name    => 'x',
			summary => $summary,
			command => [ '/bin/sh', '-c', $script ],
			env     => {},
			%extra
		};
	}; ## end $step = sub
	local *System::Tasks::Type::user_config::plan = sub {
		return {
			dry_run => 0,
			missing => 0,
			error   => undef,
			plan    => {
				skipped => [],
				steps   => [
					$step->( 'users', 'read stdin', 'echo got $(cat)', stdin => "hash\n" ),
					$step->( 'users', 'fail',       'exit 4' ),
					$step->( 'users', 'never',      'echo never' ),
					$step->( 'users jail www', 'jail', 'echo jail ran', jail => 'www' ),
				]
			}
		};
	}; ## end *System::Tasks::Type::user_config::plan = sub
	my $tmp    = tempdir( CLEANUP => 1 );
	my $result = System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
		task       => { id => 5, job_type => 'user_config', job_details => {}, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	is( $result->{state}, 'failed', 'a failed step fails the task' );
	is( $result->{exit},  4,        'with its exit' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^got hash$/m, 'stdin given' );
	unlike( $stdout, qr/^never$/m, 'the rest of that host is not done' );
	like( $stdout, qr/^jail ran$/m,         'but the jails still are' );
	like( $stdout, qr/^not done: never$/m, 'reported' );
	unlike( $stdout, qr/^\+ .*hash/m, 'stdin not echoed' );
}

done_testing;
