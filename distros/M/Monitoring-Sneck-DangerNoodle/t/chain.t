#!perl
#
# Job chains against a real PostgreSQL database, see
# Monitoring::Sneck::DangerNoodle::Jobs CHAINS. Set up the same as
# t/pg.t, with Test::PostgreSQL or DANGERNOODLE_TEST_PG. Agents are not
# run, tasks being finished by hand in the database.
#
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);

my $test_pg;
my $pg_uri = $ENV{DANGERNOODLE_TEST_PG};
if ( !defined($pg_uri) ) {
	eval { require Test::PostgreSQL; 1 }
		or plan skip_all => 'DANGERNOODLE_TEST_PG not set and Test::PostgreSQL not available';
	$test_pg = Test::PostgreSQL->new(
		base_port => 15432 + int( rand(20000) ),
		dbname    => 'dangernoodle_test'
	) or plan skip_all => 'no throwaway PostgreSQL, ' . ( $Test::PostgreSQL::errstr // 'for no reason given' );
	$pg_uri = $test_pg->uri;
}

use Monitoring::Sneck::DangerNoodle;
use Monitoring::Sneck::DangerNoodle::Daemon;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::Migrations;
use Monitoring::Sneck::DangerNoodle::Audit;
use Monitoring::Sneck::DangerNoodle::Cron;
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::RepoJobs;
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::Prune;
use Monitoring::Sneck::DangerNoodle::Waivers;
use Monitoring::Sneck::DangerNoodle::VulnExceptions;
use Monitoring::Sneck::DangerNoodle::Sneck;
use Monitoring::Sneck::DangerNoodle::Export;
use Monitoring::Sneck::DangerNoodle::Secrets;
use JSON        ();
use File::Path  qw(make_path remove_tree);
use File::Slurp qw(write_file);

my $dir = tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/dn.yaml" ) or die $OS_ERROR;
print $fh 'base_dir: "'
	. $dir
	. '/base"' . "\n" . 'pg: "'
	. $pg_uri . '"' . "\n"
	. 'access_log_dir: "'
	. $dir . '/log"' . "\n"
	. 'secret_key_file: "'
	. $dir
	. '/secrets.key"' . "\n";
close($fh);
mkdir("$dir/log") or die $OS_ERROR;
$ENV{DANGERNOODLE_CONFIG} = "$dir/dn.yaml";

my $dn = Monitoring::Sneck::DangerNoodle->new;
Monitoring::Sneck::DangerNoodle::Migrations->migrate( $dn->pg, 0 );
is( $dn->migrate, Monitoring::Sneck::DangerNoodle::Migrations->latest, 'migrated' );

my $schema = $dn->schema;
my $jobs   = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => $schema, config => $dn->config );
{

	package FakeCtx;
	sub new      { my ( $class, %opts ) = @_; return bless {%opts}, $class }
	sub username { return $_[0]{user} }
	sub uid      { return $_[0]{uid} }
	sub groups   { return $_[0]{groups} }
}
my $daemon = Monitoring::Sneck::DangerNoodle::Daemon->new( dn => $dn );
$daemon->{schema}    = $schema;
$daemon->{jobs}      = $jobs;
$daemon->{templates} = Monitoring::Sneck::DangerNoodle::Templates->new(
	schema => $schema,
	config => $dn->config,
	jobs   => $jobs
);
$daemon->{audit} = Monitoring::Sneck::DangerNoodle::Audit->new(
	config  => $dn->config,
	process => 'daemon',
	sink    => sub { }
);
$daemon->{cron} = Monitoring::Sneck::DangerNoodle::Cron->new(
	schema    => $schema,
	config    => $dn->config,
	jobs      => $jobs,
	templates => $daemon->{templates},
);
$daemon->{cmdb} = Monitoring::Sneck::DangerNoodle::CMDB->new(
	schema => $schema,
	config => $dn->config,
	jobs   => $jobs
);
$daemon->{waivers}         = Monitoring::Sneck::DangerNoodle::Waivers->new( schema => $schema, jobs => $jobs );
$daemon->{vuln_exceptions} = Monitoring::Sneck::DangerNoodle::VulnExceptions->new( schema => $schema, jobs => $jobs );
$daemon->{sneck}           = Monitoring::Sneck::DangerNoodle::Sneck->new( schema => $schema, jobs => $jobs );
$daemon->{secrets}         = Monitoring::Sneck::DangerNoodle::Secrets->new( schema => $schema, config => $dn->config );
my $root = FakeCtx->new( user => 'root', uid => 0,    groups => ['wheel'] );
my $ops  = FakeCtx->new( user => 'jdoe', uid => 1001, groups => [ 'jdoe', 'ops' ] );

sub run_cmd {
	my ( $ctx, $command, $args ) = @_;
	return $daemon->_dispatch( $daemon->commands->{$command}, { command => $command, args => $args }, $ctx );
}

# Three instances, web-03's agent only running shell.
my $slug  = $schema->resultset('Slug')->create( { name => 'www' } );
my $group = $schema->resultset('Group')->create( { name => 'web' } );
my %instance_ids;
foreach my $name (qw(web-01 web-02 web-03)) {
	my %values = (
		name     => $name,
		slug_id  => $slug->id,
		group_id => $group->id,
		api_key  => 'x',
		lastseen => \'now()',
	);
	$values{job_types} = ['shell'] if $name eq 'web-03';
	$instance_ids{$name} = $schema->resultset('Instance')->create( \%values )->id;
} ## end foreach my $name (qw(web-01 web-02 web-03))

run_cmd( $root, 'template.create', { name => 'reboot',  job_type => 'reboot', job_details => { delay => 2 } } );
run_cmd( $root, 'template.create', { name => 'verify',  job_type => 'shell',  job_details => { run   => 'uptime' } } );
run_cmd( $root, 'template.create', { name => 'collect', job_type => 'shell',  job_details => { run   => 'dmesg' } } );

# Finishes a task by hand, as the finish endpoint would, ended_ago
# seconds ago and picked up ten before that.
my $finish = sub {
	my ( $task_id, $state, $ended_ago ) = @_;
	$ended_ago //= 0;
	$dn->pg->db->query(
		q{UPDATE tasks SET state = ?, released_at = coalesce( released_at, now() ),
			pickup_time = now() - make_interval( secs => ? ), notify_time = now() - make_interval( secs => ? )
			WHERE id = ?},
		$state, $ended_ago + 10, $ended_ago, $task_id
	);
}; ## end $finish = sub
# The task of a job on a instance.
my $task_of = sub {
	my ( $job_id, $name ) = @_;
	return $schema->resultset('Task')->find( { job_id => $job_id, instance_id => $instance_ids{$name} } );
};
my $chain_jobs = sub {
	my ($head_id) = @_;
	return [
		$schema->resultset('Job')->search( { chain_head_id => $head_id }, { order_by => 'chain_position' } )->all ];
};

my @chain_links = (
	{ template => 'reboot' },
	{ template => 'verify',  after_reboot => 1, reboot_timeout => 120 },
	{ template => 'collect', when => 'failed' },
);

# dry run
my $dry = run_cmd(
	$root,
	'job.create',
	{
		job_type      => 'shell',
		job_details   => { run => 'pkg upgrade -y' },
		group_targets => ['web'],
		links         => \@chain_links,
		dry_run       => 1
	}
);
is( scalar( @{ $dry->{chain} } ), 3, 'dry run shows each link' );
is_deeply( $dry->{chain}[0]{targets},  [ 'www:web:web-01', 'www:web:web-02' ], 'web-03 does not run reboot' );
is_deeply( $dry->{chain}[0]{refusing}, ['www:web:web-03'],                     'and is shown as refusing' );
is_deeply( $dry->{chain}[1]{targets},  [ 'www:web:web-01', 'www:web:web-02' ], 'its chain ends there' );
is( $dry->{chain}[1]{after_reboot},   1,        'link shows after_reboot' );
is( $dry->{chain}[1]{reboot_timeout}, 120,      'and reboot_timeout' );
is( $dry->{chain}[2]{when},           'failed', 'and when' );
is( $dry->{chain}[0]{job_type},       'reboot', 'link job type from its template' );
is( $schema->resultset('Job')->count, 0,        'dry run made nothing' );

# bad links
foreach my $bad (
	[ [ { template => 'nope' } ],                          qr/no template named "nope"/ ],
	[ [ { template => 'reboot', when => 'sometimes' } ],   qr/link 1: "when" must be succeeded, failed, or always/ ],
	[ [ { template => 'reboot', reboot_timeout => 600 } ], qr/link 1: "reboot_timeout" needs "after_reboot"/ ],
	[ [ { template => 'reboot', delay => 86401 } ],        qr/link 1: "delay" must be a whole number of seconds/ ],
	[ [ map { { template => 'verify' } } ( 1 .. 9 ) ],     qr/at most 8 links/ ],
	[ 'reboot',                                            qr/"links" must be a array/ ],
	[ [ { name => 'reboot' } ],                            qr/link 1: "name" is not a link key/ ],
	)
{
	my ( $given_links, $error ) = @{$bad};
	ok(
		!eval {
			run_cmd(
				$root,
				'job.create',
				{
					job_type      => 'shell',
					job_details   => { run => 'x' },
					group_targets => ['web'],
					links         => $given_links
				}
			);
			1;
		},
		'bad chain refused, ' . $error
	);
	like( $EVAL_ERROR, $error, 'saying why' );
} ## end foreach my $bad ( [ [ { template => 'nope' } ],...])
is( $schema->resultset('Job')->count, 0, 'and nothing made' );

# a link needs the permission for its own type
run_cmd( $root, 'acl.create', { permission => 'job.create.shell', nss_groups => ['ops'] } );
ok(
	!eval {
		run_cmd(
			$ops,
			'job.create',
			{
				job_type      => 'shell',
				job_details   => { run => 'x' },
				group_targets => ['web'],
				links         => [ { template => 'reboot' } ]
			}
		);
		1;
	},
	'link needing a permission the user lacks refused'
);
like( $EVAL_ERROR, qr/job\.create\.reboot/, 'naming it' );
ok(
	run_cmd(
		$ops,
		'job.create',
		{
			job_type      => 'shell',
			job_details   => { run => 'x' },
			group_targets => ['web'],
			links         => [ { template => 'verify' } ]
		}
	),
	'a link it may create is fine'
);
$jobs->cancel( $_->id ) foreach ( $schema->resultset('Job')->all );

# the chain
my $created = run_cmd(
	$root,
	'job.create',
	{
		job_type      => 'shell',
		job_details   => { run => 'pkg upgrade -y' },
		group_targets => ['web'],
		links         => \@chain_links,
	}
);
my $head_id = $created->{row}{id};
my @links   = @{ $chain_jobs->($head_id) };
is( scalar(@links),                   4, 'head and three links made' );
is( scalar( @{ $created->{chain} } ), 3, 'create returns the links' );
is_deeply( [ map { $_->chain_position } @links ], [ 0, 1, 2, 3 ], 'in order' );
is( $links[1]->job_type, 'reboot', 'link job type' );
is( $links[1]->name,     'reboot', 'link named for its template' );
ok( defined( $links[1]->template_id ), 'link records its template' );
is_deeply( $links[1]->job_details, { delay => 2 }, 'link details from its template' );
is_deeply(
	$links[2]->chain_link,
	{
		when           => 'succeeded',
		after_reboot   => JSON::true(),
		reboot_timeout => 120,
		delay          => 0,
		barrier        => JSON::false(),
		require        => undef,
		only_succeeded => JSON::false(),
		delegate       => JSON::false()
	},
	'chain_link kept'
);
is( $links[1]->tasks->count,                                                 2, 'web-03 left out of reboot' );
is( $links[3]->tasks->count,                                                 2, 'and the rest of the chain' );
is( $links[1]->tasks->search( { released_at => { '!=' => undef } } )->count, 0, 'link tasks held' );
is( $links[0]->tasks->search( { released_at => undef } )->count,             0, 'head tasks released' );
is(
	$task_of->( $links[1]->id, 'web-01' )->parent_task_id,
	$task_of->( $head_id,      'web-01' )->id,
	'link task points at the one before'
);

is( $jobs->sweep->{chain_released}, 0, 'nothing released while the head runs' );

# web-01 succeeds, web-02 fails, web-03 has no chain past the head
$finish->( $task_of->( $head_id, 'web-01' )->id, 'ok' );
$finish->( $task_of->( $head_id, 'web-02' )->id, 'failed' );
$finish->( $task_of->( $head_id, 'web-03' )->id, 'ok' );
my $swept = $jobs->sweep;
is( $swept->{chain_released}, 1, 'web-01 goes on' );
is( $swept->{chain_canceled}, 3, 'web-02 does not, its whole chain canceled' );
ok( defined( $task_of->( $links[1]->id, 'web-01' )->released_at ), 'its reboot released' );
my $stopped = $task_of->( $links[1]->id, 'web-02' );
is( $stopped->state, 'canceled', 'web-02 reboot canceled' );
like( $stopped->chain_reason, qr/\Atask [0-9]+ ended failed\z/, 'saying why' );
is( $task_of->( $links[2]->id, 'web-02' )->state, 'canceled', 'the rest of its chain canceled in the same sweep' );
ok( !defined( $task_of->( $links[2]->id, 'web-02' )->released_at ), 'never released' );
is( $task_of->( $links[3]->id, 'web-02' )->state,
	'canceled', 'even a when failed link, as the one before was canceled' );

# the reboot link waits for the reboot
$finish->( $task_of->( $links[1]->id, 'web-01' )->id, 'ok' );
$jobs->sweep;
ok( !defined( $task_of->( $links[2]->id, 'web-01' )->released_at ), 'verify waits for a reboot' );
$schema->resultset('Instance')
	->find( $instance_ids{'web-01'} )
	->update( { boot_time => \'now() - interval \'1 hour\'' } );
$jobs->sweep;
ok( !defined( $task_of->( $links[2]->id, 'web-01' )->released_at ), 'a boot from before does not count' );
$schema->resultset('Instance')->find( $instance_ids{'web-01'} )->update( { boot_time => \'now()' } );
is( $jobs->sweep->{chain_released}, 1, 'released once rebooted' );

# verify ok, so the when failed link is canceled
$finish->( $task_of->( $links[2]->id, 'web-01' )->id, 'ok' );
$jobs->sweep;
like( $task_of->( $links[3]->id, 'web-01' )->chain_reason, qr/ended ok\z/, 'when failed link canceled after success' );
is( $schema->resultset('Job')->find( $links[3]->id )->state, 'done', 'last link done' );

# no reboot within the timeout
{
	my $no_reboot = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-02'],
			links            => [ { template => 'verify', after_reboot => 1, reboot_timeout => 60 } ],
		}
	);
	my $link = $chain_jobs->( $no_reboot->{row}{id} )->[1];
	$finish->( $task_of->( $no_reboot->{row}{id}, 'web-02' )->id, 'ok', 30 );
	is( $jobs->sweep->{no_reboot}, 0, 'still within reboot_timeout' );
	$finish->( $task_of->( $no_reboot->{row}{id}, 'web-02' )->id, 'ok', 61 );
	is( $jobs->sweep->{no_reboot}, 1, 'no_reboot past it' );
	my $task = $task_of->( $link->id, 'web-02' );
	is( $task->state, 'no_reboot', 'task no_reboot' );
	like( $task->chain_reason, qr/\Ano reboot within 60 seconds of task [0-9]+\z/, 'saying why' );
	my $link_row = $schema->resultset('Job')->find( $link->id );
	is( $link_row->failed_tasks, 1,      'counted as failed' );
	is( $link_row->state,        'done', 'its job done' );
}

# delay
{
	my $delayed = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-02'],
			links            => [ { template => 'verify', delay => 300, when => 'always' } ],
		}
	);
	my $link = $chain_jobs->( $delayed->{row}{id} )->[1];
	$finish->( $task_of->( $delayed->{row}{id}, 'web-02' )->id, 'failed', 200 );
	$jobs->sweep;
	ok( !defined( $task_of->( $link->id, 'web-02' )->released_at ), 'held until the delay passes' );
	$finish->( $task_of->( $delayed->{row}{id}, 'web-02' )->id, 'failed', 301 );
	$jobs->sweep;
	ok( defined( $task_of->( $link->id, 'web-02' )->released_at ), 'then released, when always taking a failure' );
}

# waiting for signatures
{
	my $signed = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-02'],
			links            => [ { template => 'verify' } ],
		}
	);
	my $link = $chain_jobs->( $signed->{row}{id} )->[1];
	$link->update( { awaiting_signatures => 1 } );
	$finish->( $task_of->( $signed->{row}{id}, 'web-02' )->id, 'ok' );
	$jobs->sweep;
	ok( !defined( $task_of->( $link->id, 'web-02' )->released_at ), 'not released while its job awaits signatures' );
	$link->update( { awaiting_signatures => 0 } );
	$jobs->sweep;
	ok( defined( $task_of->( $link->id, 'web-02' )->released_at ), 'released once signed' );
}

# canceling
{
	my $canceled = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01',                 'web-02' ],
			links            => [ { template => 'verify' }, { template => 'collect' } ],
		}
	);
	my @chain = @{ $chain_jobs->( $canceled->{row}{id} ) };
	is( run_cmd( $root, 'job.cancel', { id => $chain[1]->id } )->{canceled},
		4, 'canceling a link cancels it and the next' );
	is( $schema->resultset('Job')->find( $chain[0]->id )->cancel, 0, 'not the one before' );
	is( $schema->resultset('Job')->find( $chain[2]->id )->cancel, 1, 'but the one after' );
}

# halting and releasing
{
	my $staged = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01', 'web-02' ],
			canary           => ['www:web:web-01'],
			links            => [ { template => 'verify' }, { template => 'collect' } ],
		}
	);
	my $head_job = $staged->{row}{id};
	my @chain    = @{ $chain_jobs->($head_job) };
	$finish->( $task_of->( $head_job, 'web-01' )->id, 'failed' );
	$jobs->sweep;
	ok( $schema->resultset('Job')->find($head_job)->halted, 'failed canary halts the head' );
	is( $task_of->( $chain[2]->id, 'web-02' )->state, 'canceled', 'the held one\'s chain canceled with it' );
	$jobs->release($head_job);
	is( $task_of->( $head_job,     'web-02' )->state, 'pending', 'release brings the held task back' );
	is( $task_of->( $chain[1]->id, 'web-02' )->state, 'pending', 'and its chain' );
	is( $task_of->( $chain[2]->id, 'web-02' )->state, 'pending', 'all of it' );
	ok( !defined( $task_of->( $chain[1]->id, 'web-02' )->chain_reason ), 'reason cleared' );
	is( $task_of->( $chain[1]->id, 'web-01' )->state, 'canceled', 'not the failed canary\'s' );
	ok( !defined( $task_of->( $chain[1]->id, 'web-02' )->released_at ), 'still held for the head task' );
}

# links on templates
{
	my $upgrade = run_cmd(
		$root,
		'template.create',
		{
			name          => 'upgrade',
			job_type      => 'shell',
			job_details   => { run => 'pkg upgrade -y' },
			group_targets => ['web'],
			links         =>
				[ { template => 'reboot' }, { template => 'verify', after_reboot => 1, reboot_timeout => 900 } ],
		}
	);
	is_deeply(
		[ map { $_->{template} } @{ $upgrade->{row}{links} } ],
		[ 'reboot', 'verify' ],
		'template keeps its links'
	);
	is( $upgrade->{row}{links}[1]{reboot_timeout}, 900,         'cleaned up' );
	is( $upgrade->{row}{links}[0]{when},           'succeeded', 'with defaults filled in' );
	ok(
		!eval {
			run_cmd(
				$root,
				'template.create',
				{
					name        => 'broken',
					job_type    => 'shell',
					job_details => { run => 'x' },
					links       => [ { template => 'nope' } ]
				}
			);
			1;
		},
		'template linking to one that does not exist refused'
	);
	like( $EVAL_ERROR, qr/no template named "nope"/, 'saying why' );
	ok(
		!eval {
			run_cmd(
				$root,
				'template.create',
				{
					name        => 'broken',
					job_type    => 'shell',
					job_details => { run => 'x' },
					links       => [ { template => 'reboot', when => 'later' } ]
				}
			);
			1;
		},
		'bad link refused'
	);
	like( $EVAL_ERROR, qr/link 1: "when"/, 'saying which' );

	my $from_template = run_cmd( $root, 'job.create', { template => 'upgrade' } );
	is( scalar( @{ $from_template->{chain} } ), 2, 'job from it gets its chain' );
	is( $schema->resultset('Job')->find( $from_template->{chain}[1]{id} )->chain_link->{reboot_timeout},
		900, 'as the template says' );
	my $overridden = run_cmd( $root, 'job.create', { template => 'upgrade', links => [ { template => 'collect' } ] } );
	is_deeply( [ map { $_->{name} } @{ $overridden->{chain} } ], ['collect'], 'links given replace the template\'s' );
	my $none = run_cmd( $root, 'job.create', { template => 'upgrade', links => [] } );
	ok( !defined( $none->{chain} ),              'empty links, no chain' );
	ok( !defined( $none->{row}{chain_head_id} ), 'and not a chain' );

	my $shown = run_cmd( $root, 'job.show', { id => $from_template->{chain}[0]{id} } );
	is_deeply(
		[ map { $_->{chain_position} } @{ $shown->{chain} } ],
		[ 0, 1, 2 ],
		'job.show of a link shows the whole chain'
	);
	ok( !exists( $shown->{chain}[1]{job_details} ), 'without details' );
	is_deeply(
		[
			sort { $a <=> $b }
			map  { $_->{id} } @{ run_cmd( $root, 'job.list', { chain => $from_template->{chain}[1]{id} } )->{rows} }
		],
		[ $from_template->{row}{id}, map { $_->{id} } @{ $from_template->{chain} } ],
		'job.list chain gives every job of it'
	);
	is( scalar( @{ run_cmd( $root, 'job.list', { chain => $none->{row}{id} } )->{rows} } ),
		0, 'and nothing for a job not in one' );
	ok( !exists( run_cmd( $root, 'job.show', { id => $none->{row}{id} } )->{chain} ), 'job.show of one has no chain' );

	ok( !eval { run_cmd( $root, 'template.edit', { name => 'verify', new_name => 'check' } ); 1 },
		'linked template can not be renamed' );
	like( $EVAL_ERROR, qr/links name it in: template upgrade/, 'saying where' );
	ok( !eval { run_cmd( $root, 'template.delete', { name => 'verify' } ); 1 }, 'nor deleted' );
	like( $EVAL_ERROR, qr/still named by links in: template upgrade/, 'saying where' );
	ok( run_cmd( $root, 'template.edit', { name => 'upgrade', links => [] } ), 'links can be cleared' );
	is_deeply( $daemon->{templates}->find('upgrade')->links, [], 'and are' );
	ok( run_cmd( $root, 'template.edit', { name => 'verify', new_name => 'check' } ), 'then renamed' );
	run_cmd( $root, 'template.edit', { name => 'check', new_name => 'verify' } );
	run_cmd( $root, 'template.edit',
		{ name => 'upgrade', links => [ { template => 'reboot' }, { template => 'verify', after_reboot => 1 } ] } );

	# crons take their template's links, or their own
	my $cron = run_cmd( $root, 'cron.create',
		{ name => 'nightly', schedule => '0 3 * * *', template => 'upgrade', allow_overlap => 1 } );
	ok( !defined( $cron->{row}{links} ), 'cron takes its template\'s links' );
	my $fire = sub {
		$schema->resultset('Cron')
			->search( { name     => 'nightly' } )
			->update( { next_run => \q{now() - interval '10 seconds'} } );
		return $daemon->{cron}->fire_due->[0];
	};
	my $fired = $fire->();
	like( $fired->{status}, qr/\Acreated job/, 'cron fired' );
	is_deeply(
		[ map { $_->name } @{ $chain_jobs->( $fired->{job_id} ) } ],
		[ 'nightly', 'reboot', 'verify' ],
		'its job has the template\'s chain'
	);
	run_cmd( $root, 'cron.edit', { name => 'nightly', links => [ { template => 'collect', when => 'failed' } ] } );
	$fired = $fire->();
	is_deeply( [ map { $_->name } @{ $chain_jobs->( $fired->{job_id} ) } ], [ 'nightly', 'collect' ], 'or its own' );
	is( $chain_jobs->( $fired->{job_id} )->[1]->chain_link->{when}, 'failed', 'as it says' );
	ok( !eval { run_cmd( $root, 'template.delete', { name => 'collect' } ); 1 }, 'template a cron links to kept' );
	like( $EVAL_ERROR, qr/cron nightly/, 'naming the cron' );
	ok(
		!eval {
			run_cmd( $root, 'cron.edit', { name => 'nightly', links => [ { template => 'nope' } ] } );
			1;
		},
		'cron linking to a template that does not exist refused'
	);
	run_cmd( $root, 'cron.edit', { name => 'nightly', reset => ['links'] } );
	ok( !defined( $schema->resultset('Cron')->find( { name => 'nightly' } )->links ), 'reset back to the template\'s' );
	run_cmd( $root, 'cron.edit', { name => 'nightly', enabled => 0 } );

	# whoever saves a cron needs the permissions of its links
	run_cmd( $root, 'acl.create', { permission => 'cron.create', nss_groups => ['ops'] } );
	ok(
		!eval {
			run_cmd( $ops, 'cron.create',
				{ name => 'ops-nightly', schedule => '0 4 * * *', template => 'upgrade' } );
			1;
		},
		'cron refused without the permission a link needs'
	);
	like( $EVAL_ERROR, qr/job\.create\.reboot/, 'naming it' );
	ok(
		run_cmd(
			$ops, 'cron.create',
			{ name => 'ops-nightly', schedule => '0 4 * * *', template => 'upgrade', links => [] }
		),
		'fine without links'
	);
}

# links from files_dir
{
	my $files_dir = tempdir( CLEANUP => 1 );
	make_path("$files_dir/upgrade-db");
	write_file( "$files_dir/upgrade-db/job.yaml", <<'EOF_YAML' );
job_type: shell
job_details:
  run: pkg upgrade -y
links:
  - template: reboot
  - template: verify
    after_reboot: true
    reboot_timeout: 900
  - template: collect
    when: failed
    after_reboot: false
EOF_YAML
	my $loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_dir( "$files_dir/upgrade-db", 'template' );
	my $values = $daemon->{templates}->clean_values( $loaded->{args} );
	is_deeply( [ map { $_->{template} } @{ $values->{links} } ], [ 'reboot', 'verify', 'collect' ], 'links read' );
	ok( $values->{links}[1]{after_reboot},  'after_reboot true' );
	ok( !$values->{links}[2]{after_reboot}, 'and false, not the string false' );
	is( $values->{links}[1]{reboot_timeout}, 900, 'reboot_timeout' );

	write_file( "$files_dir/upgrade-db/job.yaml", qq{job_type: shell\njob_details:\n  run: x\n} );
	$loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_dir( "$files_dir/upgrade-db", 'template' );
	is_deeply( $loaded->{args}{links}, [], 'no links is none' );
}

# signing, links carrying their templates' signatures
SKIP: {
	skip( 'ssh-keygen not found', 31 ) if !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' );
	system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', 'signer', '-f', "$dir/signer" ) == 0
		or die('ssh-keygen failed');
	my $sign_template = sub {
		my ($name) = @_;
		my $payload = run_cmd( $root, 'template.payload', { name => $name } )->{payload};
		run_cmd(
			$root,
			'template.sign',
			{
				name      => $name,
				payload   => $payload,
				signature => Crypt::JSON::Sign->new( payload_json => $payload, namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE )->sign("$dir/signer")
			}
		);
		return $payload;
	}; ## end $sign_template = sub
	$dn->config->{required_signatures} = 1;

	run_cmd(
		$root,
		'template.create',
		{
			name         => 'signed-reboot',
			job_type     => 'reboot',
			job_details  => {},
			slug_targets => ['*'],
			sign_until   => '2999-01-01'
		}
	);
	$sign_template->('signed-reboot');
	run_cmd(
		$root,
		'template.create',
		{
			name                       => 'db-reboot',
			job_type                   => 'reboot',
			job_details                => {},
			group_targets              => ['db'],
			group_targets_primary_only => 1,
			sign_until                 => '2999-01-01'
		}
	);
	$sign_template->('db-reboot');

	my %head = (
		job_type         => 'shell',
		job_details      => { run => 'pkg upgrade -y' },
		instance_targets => ['web-01'],
		links            => [ { template => 'signed-reboot' }, { template => 'verify' }, { template => 'db-reboot' } ],
	);
	my $dry = run_cmd( $root, 'job.create', { %head, dry_run => 1 } );
	is( $dry->{chain}[0]{template_signature}{used}, 1, 'dry run says a signed template covers its link' );
	like( $dry->{chain}[1]{template_signature}{why}, qr/template verify is not signed/, 'and why one is not' );

	my $signed_chain = run_cmd( $root, 'job.create', \%head );
	is( $signed_chain->{row}{awaiting_signatures},           1, 'the head is held, made by hand' );
	is( $signed_chain->{chain}[0]{awaiting_signatures},      0, 'a link from a signed template is not' );
	is( $signed_chain->{chain}[0]{template_signature}{used}, 1, 'as its template signed it' );
	my $covered = $schema->resultset('Job')->find( $signed_chain->{chain}[0]{id} );
	ok( defined( $covered->template_payload ), 'its template payload kept for agents' );
	is( $signed_chain->{chain}[1]{awaiting_signatures}, 1, 'a link from an unsigned template is held' );
	like( $signed_chain->{chain}[1]{template_signature}{why}, qr/is not signed/, 'saying why' );
	is( $signed_chain->{chain}[2]{awaiting_signatures}, 1, 'as is one its template does not cover' );
	like(
		$signed_chain->{chain}[2]{template_signature}{why},
		qr/www:web:web-01 is not in the targets signed/,
		'saying why'
	);
	run_cmd( $root, 'job.cancel', { id => $signed_chain->{row}{id} } );

	# a template's payload pins its links, only if it has any
	my $plain = JSON->new->decode( run_cmd( $root, 'template.payload', { name => 'signed-reboot' } )->{payload} );
	ok( !exists( $plain->{links} ), 'no links in the payload of a template without' );
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'signed-upgrade',
			job_type         => 'shell',
			job_details      => { run => 'pkg upgrade -y' },
			instance_targets => ['web-01'],
			sign_until       => '2999-01-01',
			links            => [ { template => 'signed-reboot' }, { template => 'verify', after_reboot => 1 } ],
		}
	);
	my $upgrade_payload = JSON->new->decode( $sign_template->('signed-upgrade') );
	is_deeply(
		$upgrade_payload->{links},
		[
			{
				template       => 'signed-reboot',
				when           => 'succeeded',
				after_reboot   => JSON::false(),
				reboot_timeout => undef,
				delay          => 0,
				barrier        => JSON::false(),
				require        => undef,
				only_succeeded => JSON::false(),
				delegate       => JSON::false()
			},
			{
				template       => 'verify',
				when           => 'succeeded',
				after_reboot   => JSON::true(),
				reboot_timeout => 3600,
				delay          => 0,
				barrier        => JSON::false(),
				require        => undef,
				only_succeeded => JSON::false(),
				delegate       => JSON::false()
			},
		],
		'its links pinned, every key filled in'
	);
	is( run_cmd( $root, 'template.show', { name => 'signed-upgrade' } )->{signature}{state}, 'valid', 'signed' );
	my $from_signed = run_cmd( $root, 'job.create', { template => 'signed-upgrade' } );
	is( $from_signed->{row}{awaiting_signatures},      0, 'its job is covered' );
	is( $from_signed->{chain}[0]{awaiting_signatures}, 0, 'and its signed link' );
	is( $from_signed->{chain}[1]{awaiting_signatures}, 1, 'but not its unsigned one' );
	run_cmd( $root, 'job.cancel',    { id   => $from_signed->{row}{id} } );
	run_cmd( $root, 'template.edit', { name => 'signed-upgrade', links => [ { template => 'signed-reboot' } ] } );
	is( run_cmd( $root, 'template.show', { name => 'signed-upgrade' } )->{signature}{state},
		'changed', 'changing its links means signing it again' );
	$sign_template->('signed-upgrade');

	# a job from it is only covered with the links it pinned
	my $pinned_job = run_cmd( $root, 'job.create', { template => 'signed-upgrade' } );
	is( $pinned_job->{row}{awaiting_signatures}, 0, 'covered with the links signed' );
	foreach my $other_links ( [], [ { template => 'signed-reboot', when => 'always' } ], [ { template => 'verify' } ] )
	{
		my $unpinned = run_cmd( $root, 'job.create', { template => 'signed-upgrade', links => $other_links } );
		is( $unpinned->{row}{awaiting_signatures},
			1, 'held with other links, ' . scalar( @{$other_links} ) . ' of them' );
		like( $unpinned->{template_signature}{why}, qr/its chain links are not those signed/, 'saying why' );
		run_cmd( $root, 'job.cancel', { id => $unpinned->{row}{id} } );
	}
	my $rerun_pinned = run_cmd( $root, 'job.rerun', { id => $pinned_job->{row}{id} } );
	is( $rerun_pinned->{row}{awaiting_signatures}, 1, 'a rerun, without the links, is held too' );
	run_cmd( $root, 'job.cancel', { id => $_ } ) foreach ( $pinned_job->{row}{id}, $rerun_pinned->{row}{id} );
	my $rerun_chain = run_cmd( $root, 'job.rerun', { id => $pinned_job->{row}{id}, with_links => 1 } );
	is( $rerun_chain->{row}{awaiting_signatures},           0, 'rerun with its links, it is covered as a link is' );
	is( $rerun_chain->{chain}[0]{awaiting_signatures},      0, 'as is its link' );
	is( $rerun_chain->{chain}[0]{template_signature}{used}, 1, 'by its template' );
	run_cmd( $root, 'job.cancel', { id => $rerun_chain->{row}{id} } );
	my $unpinned_chain = run_cmd( $root, 'job.create',
		{ template => 'signed-upgrade', links => [ { template => 'signed-reboot', when => 'always' } ] } );
	run_cmd( $root, 'job.cancel', { id => $unpinned_chain->{row}{id} } );
	my $rerun_unpinned = run_cmd( $root, 'job.rerun', { id => $unpinned_chain->{row}{id}, with_links => 1 } );
	is( $rerun_unpinned->{row}{awaiting_signatures},
		1, 'rerun with links other than those signed, its first job is still held' );
	like( $rerun_unpinned->{template_signature}{why}, qr/its chain links are not those signed/, 'saying why' );
	run_cmd( $root, 'job.cancel', { id => $rerun_unpinned->{row}{id} } );

	# the same payload from a dir in files_dir
	my $repo = tempdir( CLEANUP => 1 );
	make_path("$repo/linked-upgrade");
	write_file( "$repo/linked-upgrade/job.yaml", <<'EOF_YAML' );
job_type: shell
instance_targets: [ web-01 ]
sign_until: "2999-01-01"
job_details:
  run: pkg upgrade -y
links:
  - template: signed-reboot
  - template: verify
    after_reboot: true
EOF_YAML
	my $loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_dir( "$repo/linked-upgrade", 'template' );
	$daemon->{templates}->save( $daemon->{templates}->clean_values( $loaded->{args} ), undef, 'test' );
	is(
		Monitoring::Sneck::DangerNoodle::RepoJobs::dir_payload("$repo/linked-upgrade"),
		run_cmd( $root, 'template.payload', { name => 'linked-upgrade' } )->{payload},
		'the payload from a dir with [[links]] is the server\'s'
	);

	# signed crons need their links signed
	run_cmd(
		$root,
		'cron.create',
		{
			name          => 'signed-nightly',
			schedule      => '0 3 * * *',
			template      => 'signed-upgrade',
			links         => [ { template => 'signed-reboot' }, { template => 'verify' } ],
			allow_overlap => 1
		}
	);
	ok(
		!eval { run_cmd( $root, 'cron.payload', { name => 'signed-nightly' } ); 1 },
		'cron with a link to an unsigned template can not be signed'
	);
	like( $EVAL_ERROR, qr/its link to template verify is not validly signed/, 'saying which' );
	run_cmd( $root, 'cron.edit', { name => 'signed-nightly', reset => ['links'] } );
	my $cron_payload = run_cmd( $root, 'cron.payload', { name => 'signed-nightly' } )->{payload};
	is_deeply( [ map { $_->{template} } @{ JSON->new->decode($cron_payload)->{links} } ],
		['signed-reboot'], 'cron payload pins its links' );
	run_cmd(
		$root,
		'cron.sign',
		{
			name      => 'signed-nightly',
			payload   => $cron_payload,
			signature => Crypt::JSON::Sign->new( payload_json => $cron_payload, namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE )->sign("$dir/signer")
		}
	);
	$schema->resultset('Cron')
		->search( { name     => 'signed-nightly' } )
		->update( { next_run => \q{now() - interval '10 seconds'} } );
	my $fired = ( grep { $_->{name} eq 'signed-nightly' } @{ $daemon->{cron}->fire_due } )[0];
	like( $fired->{status}, qr/\Acreated job [0-9]+\z/, 'signed cron fired, no links held' );
	my $fired_chain = $chain_jobs->( $fired->{job_id} );
	is( $fired_chain->[0]->awaiting_signatures, 0, 'its job not held' );
	is( $fired_chain->[1]->awaiting_signatures, 0, 'nor its link' );
	ok( defined( $fired_chain->[1]->template_payload ), 'covered by its template\'s signature' );

	$dn->config->{required_signatures} = 0;
} ## end SKIP:

# barriers, links on their own targets once all before them is done
{
	my $db_group = $schema->resultset('Group')->create( { name => 'db' } );
	foreach my $name (qw(db-01 db-02)) {
		$instance_ids{$name} = $schema->resultset('Instance')->create(
			{
				name     => $name,
				slug_id  => $slug->id,
				group_id => $db_group->id,
				api_key  => 'x',
				lastseen => \'now()'
			}
		)->id;
	} ## end foreach my $name (qw(db-01 db-02))
	run_cmd(
		$root,
		'template.create',
		{
			name          => 'web-step',
			job_type      => 'shell',
			job_details   => { run => 'upgrade' },
			group_targets => ['web'],
			batch         => '2'
		}
	);
	my %db_head = ( job_type => 'shell', job_details => { run => 'upgrade' }, group_targets => ['db'] );

	my $dry = run_cmd(
		$root,
		'job.create',
		{
			%db_head,
			links => [
				{ template => 'verify' },
				{ template => 'web-step', barrier => 1, require => '50%' },
				{ template => 'collect' }
			],
			dry_run => 1
		}
	);
	is( $dry->{chain}[1]{barrier}, 1,     'dry run shows a barrier' );
	is( $dry->{chain}[1]{require}, '50%', 'and what it requires' );
	is_deeply(
		$dry->{chain}[1]{targets},
		[ 'www:web:web-01', 'www:web:web-02', 'www:web:web-03' ],
		'on its own targets'
	);
	is( scalar( @{ $dry->{chain}[1]{stages} } ), 2, 'in its own stages' );
	is_deeply( $dry->{chain}[2]{targets}, $dry->{chain}[1]{targets}, 'the link after following it' );

	my $created = run_cmd(
		$root,
		'job.create',
		{
			%db_head,
			links => [
				{ template => 'verify' },
				{ template => 'web-step', barrier => 1, require => '50%' },
				{ template => 'collect' }
			],
		}
	);
	my $head_job = $created->{row}{id};
	my @chain    = @{ $chain_jobs->($head_job) };
	my $barrier  = $chain[2];
	is( $barrier->chain_held,   1, 'barrier held as a whole' );
	is( $barrier->tasks->count, 3, 'with a task per target' );
	is( $barrier->stages,       2, 'in its stages' );
	ok( !defined( $barrier->tasks->first->parent_task_id ), 'not following a task' );
	is( $barrier->tasks->search( { released_at => { '!=' => undef } } )->count, 0, 'none released' );
	ok( !eval { $jobs->release( $barrier->id ); 1 }, 'release refused while held' );
	like( $EVAL_ERROR, qr/barrier waiting/, 'saying why' );

	$finish->( $task_of->( $head_job, 'db-01' )->id, 'ok' );
	$finish->( $task_of->( $head_job, 'db-02' )->id, 'failed' );
	is( $jobs->sweep->{barrier_opened}, 0, 'not opened while the link before has tasks to go' );
	$finish->( $task_of->( $chain[1]->id, 'db-01' )->id, 'ok' );
	my $swept = $jobs->sweep;
	is( $swept->{barrier_opened}, 1, 'opened once all before it is done, 1 of 2 ok meeting 50%' );
	$barrier->discard_changes;
	is( $barrier->chain_held, 0, 'no longer held' );
	is( $barrier->tasks->search( { stage => 0, released_at => { '!=' => undef } } )->count, 2, 'first stage released' );
	is( $barrier->tasks->search( { stage => 1, released_at => undef } )->count, 1, 'the next waiting its turn' );
	my $first = $barrier->tasks->search( { stage => 0 } )->first;
	is(
		$task_of->( $chain[3]->id, $schema->resultset('Instance')->find( $first->instance_id )->name )
			->parent_task_id,
		$first->id,
		'the link after follows the barrier\'s tasks'
	);
	run_cmd( $root, 'job.cancel', { id => $head_job } );

	# not met, canceled along with what follows
	my $unmet = run_cmd( $root, 'job.create',
		{ %db_head, links => [ { template => 'web-step', barrier => 1 }, { template => 'collect' } ] } );
	my @unmet_chain = @{ $chain_jobs->( $unmet->{row}{id} ) };
	$finish->( $task_of->( $unmet->{row}{id}, 'db-01' )->id, 'ok' );
	$finish->( $task_of->( $unmet->{row}{id}, 'db-02' )->id, 'failed' );
	$swept = $jobs->sweep;
	is( $swept->{barrier_canceled}, 1, 'barrier canceled when all are required and one failed' );
	like( $unmet_chain[1]->tasks->first->chain_reason, qr/\A1 of 2 ok in job [0-9]+, 2 needed\z/, 'saying why' );
	is( $unmet_chain[2]->tasks->search( { state => 'canceled' } )->count, 3,
		'what follows canceled in the same sweep' );

	# when failed opens on a failure
	my $on_failure = run_cmd( $root, 'job.create',
		{ %db_head, links => [ { template => 'web-step', barrier => 1, when => 'failed', require => 2 } ] } );
	$finish->( $task_of->( $on_failure->{row}{id}, 'db-01' )->id, 'ok' );
	$finish->( $task_of->( $on_failure->{row}{id}, 'db-02' )->id, 'failed' );
	is( $jobs->sweep->{barrier_opened}, 1, 'a when failed barrier opens when fewer than required were ok' );
	run_cmd( $root, 'job.cancel', { id => $on_failure->{row}{id} } );

	# only_succeeded
	my $narrowed = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01', 'web-02' ],
			links            => [ { template => 'web-step', barrier => 1, require => 1, only_succeeded => 1 } ]
		}
	);
	my $narrowed_barrier = $chain_jobs->( $narrowed->{row}{id} )->[1];
	$finish->( $task_of->( $narrowed->{row}{id}, 'web-01' )->id, 'ok' );
	$finish->( $task_of->( $narrowed->{row}{id}, 'web-02' )->id, 'failed' );
	$jobs->sweep;
	is( $task_of->( $narrowed_barrier->id, 'web-02' )->state, 'canceled', 'only_succeeded leaves out one that failed' );
	like(
		$task_of->( $narrowed_barrier->id, 'web-03' )->chain_reason,
		qr/\Anot ok in job [0-9]+\z/,
		'and one not in the job before'
	);
	is( $task_of->( $narrowed_barrier->id, 'web-01' )->state, 'pending', 'keeping one that was ok' );
	run_cmd( $root, 'job.cancel', { id => $narrowed->{row}{id} } );

	# delay, and waiting for signatures
	my $delayed = run_cmd( $root, 'job.create',
		{ %db_head, links => [ { template => 'web-step', barrier => 1, require => 0, delay => 300 } ] } );
	my $delayed_barrier = $chain_jobs->( $delayed->{row}{id} )->[1];
	$delayed_barrier->update( { awaiting_signatures => 1 } );
	$finish->( $task_of->( $delayed->{row}{id}, $_ )->id, 'ok', 200 ) foreach (qw(db-01 db-02));
	is( $jobs->sweep->{barrier_opened}, 0, 'not opened within its delay' );
	$finish->( $task_of->( $delayed->{row}{id}, $_ )->id, 'ok', 301 ) foreach (qw(db-01 db-02));
	is( $jobs->sweep->{barrier_opened}, 1, 'opened past it' );
	$delayed_barrier->discard_changes;
	is( $delayed_barrier->chain_held, 0, 'no longer held' );
	is( $delayed_barrier->tasks->search( { released_at => { '!=' => undef } } )->count,
		0, 'but nothing released while it waits for signatures' );
	run_cmd( $root, 'job.cancel', { id => $delayed->{row}{id} } );

	# a halted job before it
	my $halting = run_cmd(
		$root,
		'job.create',
		{
			%db_head,
			canary => ['www:db:db-01'],
			links  => [ { template => 'web-step', barrier => 1, when => 'always' } ]
		}
	);
	$finish->( $task_of->( $halting->{row}{id}, 'db-01' )->id, 'failed' );
	$jobs->sweep;
	ok( $schema->resultset('Job')->find( $halting->{row}{id} )->halted, 'head halted' );
	is( $jobs->sweep->{barrier_opened}, 0, 'a barrier waits on a halted job, even with when always' );
	run_cmd( $root, 'job.cancel', { id => $halting->{row}{id} } );
	is( $chain_jobs->( $halting->{row}{id} )->[1]->tasks->search( { state => 'canceled' } )->count,
		3, 'and goes with it when it is canceled' );

	# bad barrier links
	foreach my $bad (
		[ { template => 'web-step', require => 2 }, qr/"require" needs "barrier"/ ],
		[ { template => 'web-step', barrier => 1, require => '0%' }, qr/"require" must be/ ],
		[
			{ template => 'web-step', barrier => 1, after_reboot => 1 },
			qr/"after_reboot" is not for barrier links/
		],
		[ { template => 'web-step', only_succeeded => 1 }, qr/"only_succeeded" needs "barrier"/ ],
		)
	{
		ok( !eval { run_cmd( $root, 'job.create', { %db_head, links => [ $bad->[0] ] } ); 1 },
			'bad barrier link refused' );
		like( $EVAL_ERROR, $bad->[1], 'saying why' );
	} ## end foreach my $bad ( [ { template => 'web-step', require...}])

	# barrier links from files_dir
	my $files_dir = tempdir( CLEANUP => 1 );
	make_path("$files_dir/upgrade-stack");
	write_file( "$files_dir/upgrade-stack/job.yaml", <<'EOF_YAML' );
job_type: shell
job_details:
  run: upgrade
links:
  - template: web-step
    barrier: true
    require: "90%"
    only_succeeded: false
EOF_YAML
	my $loaded = Monitoring::Sneck::DangerNoodle::RepoJobs::load_dir( "$files_dir/upgrade-stack", 'template' );
	my $values = $daemon->{templates}->clean_values( $loaded->{args} );
	ok( $values->{links}[0]{barrier},         'barrier from YAML' );
	ok( !$values->{links}[0]{only_succeeded}, 'only_succeeded false, not the string false' );
	is( $values->{links}[0]{require}, '90%', 'require' );
}

# delegated links, run on another instance once per instance coming through
SKIP: {
	skip( 'Test::Mojo not available', 31 ) if !eval { require Test::Mojo; 1 };
	my $lb_group = $schema->resultset('Group')->create( { name => 'lb' } );
	foreach my $name (qw(lb-01 lb-02)) {
		$instance_ids{$name} = $schema->resultset('Instance')->create(
			{
				name     => $name,
				slug_id  => $slug->id,
				group_id => $lb_group->id,
				api_key  => Monitoring::Sneck::DangerNoodle::hash_key( $name . '-key' ),
				lastseen => \'now()'
			}
		)->id;
	} ## end foreach my $name (qw(lb-01 lb-02))
	$schema->resultset('Instance')->find( $instance_ids{'web-01'} )->update( { hostname => 'web-01.example.org' } );
	$schema->resultset('Instance')->find( $instance_ids{'web-02'} )->update( { hostname => 'x; reboot' } );
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'lb-drain',
			job_type         => 'shell',
			job_details      => { run => 'drain' },
			instance_targets => ['lb-01']
		}
	);
	run_cmd( $root, 'template.create',
		{ name => 'lb-both', job_type => 'shell', job_details => { run => 'drain' }, group_targets => ['lb'] } );
	my %web_head
		= ( job_type => 'shell', job_details => { run => 'upgrade' }, instance_targets => [ 'web-01', 'web-02' ] );
	my @delegated_links = ( { template => 'lb-drain', delegate => 1 }, { template => 'verify' } );

	my $dry = run_cmd( $root, 'job.create', { %web_head, links => \@delegated_links, dry_run => 1 } );
	is( $dry->{chain}[0]{delegate}, 1, 'dry run shows a delegated link' );
	is_deeply( $dry->{chain}[0]{targets}, ['www:lb:lb-01'], 'running on its one target' );
	is_deeply( $dry->{chain}[0]{for},     [ 'www:web:web-01', 'www:web:web-02' ], 'for the instances coming through' );
	is_deeply( $dry->{chain}[1]{targets}, [ 'www:web:web-01', 'www:web:web-02' ], 'which the link after follows' );

	my $created   = run_cmd( $root, 'job.create', { %web_head, links => \@delegated_links } );
	my $head_job  = $created->{row}{id};
	my @chain     = @{ $chain_jobs->($head_job) };
	my @delegated = $chain[1]->tasks->search( {}, { order_by => 'for_instance_id' } )->all;
	is( scalar(@delegated), 2, 'a task per instance coming through' );
	is_deeply( [ map { $_->instance_id } @delegated ], [ ( $instance_ids{'lb-01'} ) x 2 ], 'all on the one target' );
	is_deeply(
		[ map { $_->for_instance_id } @delegated ],
		[ $instance_ids{'web-01'}, $instance_ids{'web-02'} ],
		'each for one of them'
	);
	is( $delegated[0]->parent_task_id, $task_of->( $head_job, 'web-01' )->id, 'following the task before on it' );
	my $verify_web01 = $task_of->( $chain[2]->id, 'web-01' );
	is( $verify_web01->parent_task_id, $delegated[0]->id, 'the link after follows the task for its instance' );
	my $shown = run_cmd( $root, 'job.show', { id => $chain[1]->id } );
	is_deeply(
		[ map { $_->{for_full_name} } @{ $shown->{tasks} } ],
		[ 'www:web:web-01', 'www:web:web-02' ],
		'job.show says who each is for'
	);

	my $t  = Test::Mojo->new('Monitoring::Sneck::DangerNoodle::Web');
	my %lb = ( 'X-DangerNoodle-Name' => 'www:lb:lb-01', 'X-DangerNoodle-API-Key' => 'lb-01-key' );
	$finish->( $task_of->( $head_job, 'web-01' )->id, 'ok' );
	$jobs->sweep;
	ok( defined( $delegated[0]->get_from_storage->released_at ),
		'released once the task before on its instance ended' );
	ok( !defined( $delegated[1]->get_from_storage->released_at ), 'not the other' );
	$t->post_ok( '/api/v1/poll' => \%lb => json => {} )->status_is(200)->json_is( '/tasks/0/id' => $delegated[0]->id );
	$t->post_ok( '/api/v1/task/' . $delegated[0]->id . '/pickup' => \%lb )
		->status_is(200)
		->json_is( '/for/full_name' => 'www:web:web-01' )
		->json_is( '/for/instance'  => 'web-01' )
		->json_is( '/for/hostname'  => 'web-01.example.org' );
	$finish->( $task_of->( $head_job, 'web-02' )->id, 'ok' );
	$jobs->sweep;
	$t->post_ok( '/api/v1/task/' . $delegated[1]->id . '/pickup' => \%lb )
		->status_is(200)
		->json_is( '/for/instance' => 'web-02' )
		->json_is( '/for/hostname' => undef );
	$finish->( $delegated[0]->id, 'ok' );
	$jobs->sweep;
	ok( defined( $verify_web01->get_from_storage->released_at ), 'the link after released on the instance it was for' );
	run_cmd( $root, 'job.cancel', { id => $head_job } );

	# why its one target is left out
	$schema->resultset('Instance')->find( $instance_ids{'lb-01'} )->update( { paused => 1 } );
	ok(
		!eval {
			run_cmd( $root, 'job.create', { %web_head, links => [ { template => 'lb-drain', delegate => 1 } ] } );
			1;
		},
		'a paused delegate refused'
	);
	like( $EVAL_ERROR, qr/must run on exactly one instance, but www:lb:lb-01 is paused/, 'saying it is paused' );
	$schema->resultset('Instance')
		->find( $instance_ids{'lb-01'} )
		->update( { paused => 0, job_types => ['inventory'] } );
	ok(
		!eval {
			run_cmd( $root, 'job.create', { %web_head, links => [ { template => 'lb-drain', delegate => 1 } ] } );
			1;
		},
		'a delegate whose agent does not run the type refused'
	);
	like( $EVAL_ERROR, qr/but www:lb:lb-01's agent does not run shell/, 'saying so' );
	$schema->resultset('Instance')->find( $instance_ids{'lb-01'} )->update( { job_types => undef } );

	foreach my $bad (
		[
			{ template => 'lb-both', delegate => 1 },
			qr/must run on exactly one instance, its targets match 2, use a link for each/
		],
		[
			{ template => 'lb-drain', delegate => 1, barrier => 1 },
			qr/"delegate" and "barrier" can not both be given/
		],
		[
			{ template => 'lb-drain', delegate => 1, after_reboot => 1 },
			qr/"after_reboot" is not for delegated links/
		],
		)
	{
		ok( !eval { run_cmd( $root, 'job.create', { %web_head, links => [ $bad->[0] ] } ); 1 },
			'bad delegated link refused' );
		like( $EVAL_ERROR, $bad->[1], 'saying why' );
	} ## end foreach my $bad ( [ { template => 'lb-both', delegate...}])
} ## end SKIP:

# extend counts chains still going, and those gone stale
{
	my $base  = run_cmd( $root, 'extend', {} )->{jobs};
	my $stuck = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-01'],
			links            => [ { template => 'verify', after_reboot => 1, reboot_timeout => 86400 } ]
		}
	);
	my $counts = run_cmd( $root, 'extend', {} )->{jobs};
	is( $counts->{chains},       $base->{chains} + 1,   'extend counts a chain still going' );
	is( $counts->{stale_chains}, $base->{stale_chains}, 'not stale yet' );
	$dn->pg->db->query( q{UPDATE jobs SET ctime = now() - interval '2 days' WHERE id = ?}, $stuck->{row}{id} );
	is(
		run_cmd( $root, 'extend', {} )->{jobs}{stale_chains},
		$base->{stale_chains} + 1,
		'stale once older than chain_max_age'
	);
	$dn->config->{chain_max_age} = 0;
	is( run_cmd( $root, 'extend', {} )->{jobs}{stale_chains}, 0, 'never with chain_max_age 0' );
	$dn->config->{chain_max_age} = 86400;
	run_cmd( $root, 'job.cancel', { id => $stuck->{row}{id} } );
	is( run_cmd( $root, 'extend', {} )->{jobs}{chains}, $base->{chains}, 'not once canceled' );
}

# prune takes a chain as a whole
{
	my $pruned = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-01'],
			links            => [ { template => 'verify' } ]
		}
	);
	my $head_id = $pruned->{row}{id};
	my $link_id = $pruned->{chain}[0]{id};
	$finish->( $task_of->( $head_id, 'web-01' )->id, 'ok' );
	$jobs->sweep;
	$finish->( $task_of->( $link_id, 'web-01' )->id, 'ok' );
	is( $schema->resultset('Job')->find($link_id)->state, 'done', 'chain done' );
	my $age = sub {
		$dn->pg->db->query( q{UPDATE jobs SET mtime = now() - interval '400 days' WHERE id = ?}, $_[0] );
	};
	$age->($head_id);
	Monitoring::Sneck::DangerNoodle::Prune->new( dn => $dn )->run;
	ok(
		defined( $schema->resultset('Job')->find($head_id) ),
		'the first job kept while the rest of its chain is newer'
	);
	$age->($link_id);
	Monitoring::Sneck::DangerNoodle::Prune->new( dn => $dn )->run;
	ok( !defined( $schema->resultset('Job')->find($head_id) ), 'pruned once all of it is old' );
	ok( !defined( $schema->resultset('Job')->find($link_id) ), 'along with its links' );
}

# a chain link can not be rerun alone, the first job can
{
	my $rerun_chain = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-01'],
			links            => [ { template => 'verify' } ]
		}
	);
	my $link_id = $rerun_chain->{chain}[0]{id};
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $link_id } ); 1 }, 'rerunning a link refused' );
	like(
		$EVAL_ERROR,
		qr/job $link_id is link 1 of the chain of job $rerun_chain->{row}{id}, and a chain link can not be rerun alone, rerun it with the links after it, dangernoodle job rerun $link_id --with-links, or make a job from its template, dangernoodle job create -T verify/,
		'saying what to do instead'
	);
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $link_id, dry_run => 1 } ); 1 }, 'a dry run too' );
	my $rerun = run_cmd( $root, 'job.rerun', { id => $rerun_chain->{row}{id} } );
	ok( !defined( $rerun->{row}{chain_head_id} ), 'the first job reruns, without its chain' );
	run_cmd( $root, 'job.cancel', { id => $_ } ) foreach ( $rerun_chain->{row}{id}, $rerun->{row}{id} );
}

# rerunning a chain from a job of it, with the links after it
{
	my $created = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01',                 'web-02' ],
			links            => [ { template => 'verify' }, { template => 'collect' } ]
		}
	);
	my $head_id   = $created->{row}{id};
	my @old       = @{ $chain_jobs->($head_id) };
	my $verify_id = $old[1]->id;
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $verify_id, with_links => 1 } ); 1 },
		'refused while the chain is going' );
	like(
		$EVAL_ERROR,
		qr/job $head_id of the chain of job $head_id is still going, so job $verify_id can not be rerun with its links until that chain is done or canceled/,
		'saying so'
	);
	$finish->( $task_of->( $head_id, $_ )->id, 'ok' ) foreach (qw(web-01 web-02));
	$jobs->sweep;
	$finish->( $task_of->( $verify_id, 'web-01' )->id, 'ok' );
	$finish->( $task_of->( $verify_id, 'web-02' )->id, 'failed' );
	$jobs->sweep;
	$finish->( $task_of->( $old[2]->id, 'web-01' )->id, 'ok' );
	is( $task_of->( $old[2]->id, 'web-02' )->state,            'canceled', 'web-02 never got to collect' );
	is( $schema->resultset('Job')->find( $old[2]->id )->state, 'done',     'the chain is done' );

	my $lone = run_cmd( $root, 'job.create',
		{ job_type => 'shell', job_details => { run => 'x' }, instance_targets => ['web-01'] } );
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $lone->{row}{id}, with_links => 1 } ); 1 },
		'a job not in a chain refused' );
	like( $EVAL_ERROR, qr/job $lone->{row}{id} is not part of a chain/, 'saying so' );
	run_cmd( $root, 'job.cancel', { id => $lone->{row}{id} } );

	my $dry = run_cmd( $root, 'job.rerun', { id => $verify_id, failed => 1, with_links => 1, dry_run => 1 } );
	is_deeply( $dry->{targets}, ['www:web:web-02'], 'dry run on the instance that failed there' );
	is_deeply( [ map { $_->{targets} } @{ $dry->{chain} } ], [ ['www:web:web-02'] ], 'the link after following' );

	my $rerun    = run_cmd( $root, 'job.rerun', { id => $verify_id, failed => 1, with_links => 1 } );
	my $new_head = $rerun->{row}{id};
	is( $rerun->{row}{rerun_of},       $verify_id, 'the first job reruns the link' );
	is( $rerun->{row}{chain_head_id},  $new_head,  'as the first of a new chain' );
	is( $rerun->{row}{chain_position}, 0,          'at its start' );
	is_deeply( [ map { $_->{full_name} } @{ $rerun->{tasks} } ],
		['www:web:web-02'], 'on the instance that failed there' );
	ok( defined( $task_of->( $new_head, 'web-02' )->released_at ), 'released as any job is' );
	is( scalar( @{ $rerun->{chain} } ), 1,           'with the link after it' );
	is( $rerun->{chain}[0]{rerun_of},   $old[2]->id, 'made from its old job' );
	my $collect_task = $task_of->( $rerun->{chain}[0]{id}, 'web-02' );
	is( $collect_task->parent_task_id, $task_of->( $new_head, 'web-02' )->id, 'following the rerun on its instance' );
	ok( !defined( $collect_task->released_at ), 'held until it ends' );
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $verify_id, with_links => 1 } ); 1 },
		'refused again while a rerun of the chain is going' );
	like( $EVAL_ERROR, qr/job $new_head of the chain of job $new_head is still going/, 'naming it' );
	$finish->( $task_of->( $new_head, 'web-02' )->id, 'ok' );
	$jobs->sweep;
	ok( defined( $collect_task->get_from_storage->released_at ), 'released once it does' );
	$finish->( $collect_task->id, 'ok' );

	$schema->resultset('Job')->find($verify_id)->update( { halted => 1 } );
	ok(
		!eval { run_cmd( $root, 'job.rerun', { id => $old[2]->id, with_links => 1 } ); 1 },
		'refused while a job of the chain is halted, as it may be released'
	);
	like( $EVAL_ERROR, qr/job $verify_id of the chain of job $head_id is halted/, 'saying so' );
	$schema->resultset('Job')->find($verify_id)->update( { halted => 0 } );

	my $all = run_cmd( $root, 'job.rerun', { id => $old[2]->id, with_links => 1, dry_run => 1 } );
	is_deeply( $all->{targets}, ['www:web:web-01'], 'without failed, the instances its chain reached' );
	ok( !eval { run_cmd( $root, 'job.rerun', { id => $verify_id } ); 1 }, 'without with_links, a link is refused' );
	like( $EVAL_ERROR, qr/dangernoodle job rerun $verify_id --with-links/, 'saying to use it' );
}

# rerunning a chain from a delegated link, for the instances it ran for
{
	my $rr_group = $schema->resultset('Group')->create( { name => 'rr' } );
	my %rr;
	foreach my $name (qw(rr-01 rr-02 rr-lb)) {
		$rr{$name} = $schema->resultset('Instance')->create(
			{
				name     => $name,
				slug_id  => $slug->id,
				group_id => $rr_group->id,
				api_key  => 'x',
				lastseen => \'now()'
			}
		);
		$instance_ids{$name} = $rr{$name}->id;
	} ## end foreach my $name (qw(rr-01 rr-02 rr-lb))
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'rr-drain',
			job_type         => 'shell',
			job_details      => { run => 'drain' },
			instance_targets => ['rr-lb']
		}
	);
	my $created = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'rr-01',                                   'rr-02' ],
			links            => [ { template => 'rr-drain', delegate => 1 }, { template => 'verify' } ]
		}
	);
	my $head_id = $created->{row}{id};
	my @old     = @{ $chain_jobs->($head_id) };
	$finish->( $task_of->( $head_id, $_ )->id, 'ok' ) foreach (qw(rr-01 rr-02));
	$jobs->sweep;
	my %drain = map { $_->for_instance_id => $_ } $old[1]->tasks->all;
	$finish->( $drain{ $instance_ids{'rr-01'} }->id, 'ok' );
	$finish->( $drain{ $instance_ids{'rr-02'} }->id, 'failed' );
	$jobs->sweep;
	$finish->( $task_of->( $old[2]->id, 'rr-01' )->id, 'ok' );
	is( $schema->resultset('Job')->find( $old[2]->id )->state, 'done', 'the chain is done' );

	my $dry = run_cmd( $root, 'job.rerun', { id => $old[1]->id, failed => 1, with_links => 1, dry_run => 1 } );
	is_deeply( $dry->{for},               ['www:rr:rr-02'], 'dry run for the instance it failed for' );
	is_deeply( $dry->{targets},           ['www:rr:rr-lb'], 'on its one target' );
	is_deeply( $dry->{chain}[0]{targets}, ['www:rr:rr-02'], 'the link after following that instance' );

	my $rerun      = run_cmd( $root, 'job.rerun', { id => $old[1]->id, failed => 1, with_links => 1 } );
	my @head_tasks = $schema->resultset('Task')->search( { job_id => $rerun->{row}{id} } )->all;
	is( scalar(@head_tasks),             1,                      'one task' );
	is( $head_tasks[0]->instance_id,     $instance_ids{'rr-lb'}, 'on its one target' );
	is( $head_tasks[0]->for_instance_id, $instance_ids{'rr-02'}, 'for the instance it failed for' );
	ok( defined( $head_tasks[0]->released_at ),                                       'released as any job is' );
	ok( $schema->resultset('Job')->find( $rerun->{row}{id} )->chain_link->{delegate}, 'marked delegated' );
	my $verify_task = $task_of->( $rerun->{chain}[0]{id}, 'rr-02' );
	is( $verify_task->parent_task_id, $head_tasks[0]->id, 'the link after follows it by the instance it ran for' );

	ok( !eval { run_cmd( $root, 'job.rerun', { id => $rerun->{row}{id}, batch => 1 } ); 1 },
		'staging a delegated job refused' );
	like( $EVAL_ERROR, qr/"batch" is not for job $rerun->{row}{id}, as it is delegated/, 'saying why' );
	my $plain = run_cmd( $root, 'job.rerun', { id => $rerun->{row}{id} } );
	is_deeply(
		[ map { [ $_->{full_name}, $_->{for_full_name} ] } @{ $plain->{tasks} } ],
		[ [ 'www:rr:rr-lb', 'www:rr:rr-02' ] ],
		'a plain rerun of a delegated first job is delegated too'
	);
	run_cmd( $root, 'job.cancel', { id => $plain->{row}{id} } );

	run_cmd( $root, 'acl.create',
		{ permission => 'job.create.shell', nss_groups => ['lbops'], instances => ['rr-lb'] } );
	run_cmd( $root, 'acl.create', { permission => 'job.list', nss_groups => ['lbops'] } );
	my $lbops = FakeCtx->new( user => 'asmith', uid => 1002, groups => [ 'asmith', 'lbops' ] );
	ok(
		!eval { run_cmd( $lbops, 'job.rerun', { id => $rerun->{row}{id} } ); 1 },
		'a delegated rerun needs the permission on who it runs for'
	);
	like( $EVAL_ERROR, qr/permission denied for: www:rr:rr-02/, 'naming them' );

	$rr{'rr-02'}->delete;
	$jobs->sweep;
	$head_tasks[0]->discard_changes;
	is( $head_tasks[0]->state,                 'canceled', 'released, but canceled once it is deleted' );
	is( $head_tasks[0]->chain_reason,          'the instance it runs for was deleted', 'saying why' );
	is( $verify_task->get_from_storage->state, 'canceled',                             'along with what follows' );
}

# a barrier's require count is capped by a smaller rerun chain
{
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'pair-check',
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01', 'web-02' ]
		}
	);
	my $created = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01', 'web-02' ],
			links            => [ { template => 'pair-check', barrier => 1, require => 2 } ]
		}
	);
	my $head_id = $created->{row}{id};
	$finish->( $task_of->( $head_id, 'web-01' )->id, 'ok' );
	$finish->( $task_of->( $head_id, 'web-02' )->id, 'failed' );
	$jobs->sweep;
	my $old_barrier = $chain_jobs->($head_id)->[1];
	is( $old_barrier->tasks->first->state, 'canceled', 'the barrier canceled, 1 of 2 ok' );

	my $rerun = run_cmd( $root, 'job.rerun', { id => $head_id, failed => 1, with_links => 1 } );
	is_deeply( [ map { $_->{full_name} } @{ $rerun->{tasks} } ],
		['www:web:web-02'], 'the first job reruns what failed' );
	my $barrier = $schema->resultset('Job')->find( $rerun->{chain}[0]{id} );
	is( $barrier->rerun_of,     $old_barrier->id, 'the barrier made from its old job' );
	is( $barrier->tasks->count, 2,                'on its targets, resolved again' );
	$finish->( $task_of->( $rerun->{row}{id}, 'web-02' )->id, 'ok' );
	$jobs->sweep;
	is( $barrier->tasks->search( { released_at => { '!=' => undef } } )->count,
		2, 'opened, 1 of 1 ok being enough for require 2' );
	run_cmd( $root, 'job.cancel', { id => $rerun->{row}{id} } );

	# rerun from a barrier, it keeps its batches
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'pair-batch',
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => [ 'web-01', 'web-02' ],
			batch            => 1,
			max_failures     => 1
		}
	);
	my $batched = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-01'],
			links            => [ { template => 'pair-batch', barrier => 1 } ]
		}
	);
	$finish->( $task_of->( $batched->{row}{id}, 'web-01' )->id, 'ok' );
	$jobs->sweep;
	my $batch_barrier = $chain_jobs->( $batched->{row}{id} )->[1];
	my @batch_tasks   = $batch_barrier->tasks->search( {}, { order_by => 'stage' } )->all;
	$finish->( $batch_tasks[0]->id, 'failed' );
	$jobs->sweep;
	$finish->( $batch_tasks[1]->get_from_storage->id, 'failed' );
	is( $batch_barrier->get_from_storage->state, 'done', 'the barrier is done' );
	my $from_barrier = run_cmd( $root, 'job.rerun', { id => $batch_barrier->id, with_links => 1, dry_run => 1 } );
	is( $from_barrier->{values}{batch},         1, 'rerun from a barrier keeps its batch' );
	is( $from_barrier->{values}{max_failures},  1, 'and max failures' );
	is( scalar( @{ $from_barrier->{stages} } ), 2, 'so is staged' );
	$from_barrier
		= run_cmd( $root, 'job.rerun', { id => $batch_barrier->id, with_links => 1, batch => 2, dry_run => 1 } );
	is( scalar( @{ $from_barrier->{stages} } ), 1, 'unless staged anew' );
}

# a keyring_update link reruns with its keys filled in again
is_deeply(
	Monitoring::Sneck::DangerNoodle::Daemon::_rerun_details(
		'keyring_update', { users => ['jdoe'], keys => [], not_after => undef }
	),
	{ users => ['jdoe'] },
	'keyring keys and expiry left out'
);
is_deeply(
	Monitoring::Sneck::DangerNoodle::Daemon::_rerun_details( 'shell', { run => 'x' } ),
	{ run => 'x' },
	'other details kept'
);

# a cron is not fired again while any job of its last chain is going
{
	run_cmd(
		$root,
		'cron.create',
		{
			name             => 'chained-cron',
			schedule         => '0 4 * * *',
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['web-01'],
			links            => [ { template => 'verify' } ],
		}
	);
	my $fire = sub {
		$schema->resultset('Cron')
			->search( { name     => 'chained-cron' } )
			->update( { next_run => \q{now() - interval '10 seconds'} } );
		return ( grep { $_->{name} eq 'chained-cron' } @{ $daemon->{cron}->fire_due } )[0];
	};
	my $first = $fire->();
	like( $first->{status}, qr/\Acreated job/, 'chained cron fired' );
	my $first_chain = $chain_jobs->( $first->{job_id} );
	$finish->( $task_of->( $first->{job_id}, 'web-01' )->id, 'ok' );
	is( $schema->resultset('Job')->find( $first->{job_id} )->state, 'done', 'its first job done' );
	is(
		$fire->()->{status},
		'skipped, job ' . $first_chain->[1]->id . ' is still pending',
		'skipped while a link of its chain is still going'
	);
	run_cmd( $root, 'job.cancel', { id => $first->{job_id} } );
	like( $fire->()->{status}, qr/\Acreated job/, 'fired once the chain is over' );
	run_cmd( $root, 'cron.edit',  { name => 'chained-cron', enabled => 0 } );
	run_cmd( $root, 'job.cancel', { id   => $_->id } )
		foreach (
			$schema->resultset('Job')->search( { state => [ 'pending', 'in_progress' ], chain_position => 0 } )->all );
}

# held tasks of deleted instances are canceled, rather than waiting forever
{
	my $gone_group = $schema->resultset('Group')->create( { name => 'gone' } );
	my %gone;
	foreach my $name (qw(gone-01 gone-02 gone-lb)) {
		$gone{$name} = $schema->resultset('Instance')->create(
			{
				name     => $name,
				slug_id  => $slug->id,
				group_id => $gone_group->id,
				api_key  => 'x',
				lastseen => \'now()'
			}
		);
		$instance_ids{$name} = $gone{$name}->id;
	} ## end foreach my $name (qw(gone-01 gone-02 gone-lb))
	run_cmd(
		$root,
		'template.create',
		{
			name             => 'gone-drain',
			job_type         => 'shell',
			job_details      => { run => 'drain' },
			instance_targets => ['gone-lb']
		}
	);

	my $orphaned = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['gone-01'],
			links            => [ { template => 'verify' }, { template => 'collect' } ]
		}
	);
	my @orphaned_chain = @{ $chain_jobs->( $orphaned->{row}{id} ) };
	$gone{'gone-01'}->delete;
	my $swept = $jobs->sweep;
	is( $swept->{chain_canceled}, 2, 'held tasks of a deleted instance canceled, the rest of its chain with them' );
	my $orphan_task = $orphaned_chain[1]->tasks->first;
	is( $orphan_task->state,                                              'canceled',                 'canceled' );
	is( $orphan_task->chain_reason,                                       'its instance was deleted', 'saying why' );
	is( $schema->resultset('Job')->find( $orphaned_chain[2]->id )->state, 'done', 'so the chain can end' );

	my $delegated = run_cmd(
		$root,
		'job.create',
		{
			job_type         => 'shell',
			job_details      => { run => 'x' },
			instance_targets => ['gone-02'],
			links            => [ { template => 'gone-drain', delegate => 1 } ]
		}
	);
	my $delegated_task = $chain_jobs->( $delegated->{row}{id} )->[1]->tasks->first;
	is( $delegated_task->for_instance_id, $instance_ids{'gone-02'}, 'delegated task for gone-02' );
	$gone{'gone-02'}->delete;
	$jobs->sweep;
	$delegated_task->discard_changes;
	is( $delegated_task->state,        'canceled', 'canceled once the instance it runs for is deleted' );
	is( $delegated_task->chain_reason, 'the instance it runs for was deleted', 'saying why' );
	ok( !defined( $delegated_task->released_at ), 'never handed out' );
}

# links naming templates that will not be there, refused by sync and import
{
	my $repo_dir = tempdir( CLEANUP => 1 );
	make_path( ( map { "$repo_dir/jobs/$_" } qw(sync-a sync-b sync-c sync-d) ), "$repo_dir/crons/sync-cron" );
	my $job_yaml = sub {
		my (@linked) = @_;
		my $yaml = qq{job_type: shell\njob_details:\n  run: x\n};
		if (@linked) {
			$yaml .= "links:\n" . join( '', map { qq{  - template: $_\n} } @linked );
		}
		return $yaml;
	};
	write_file( "$repo_dir/jobs/sync-a/job.yaml", $job_yaml->('sync-b') );
	write_file( "$repo_dir/jobs/sync-b/job.yaml", $job_yaml->() );
	write_file( "$repo_dir/jobs/sync-c/job.yaml", $job_yaml->('nope') );
	write_file( "$repo_dir/jobs/sync-d/job.yaml", $job_yaml->('sync-c') );
	write_file( "$repo_dir/crons/sync-cron/cron.yaml",
			  qq{schedule: "0 5 * * *"\njob_type: shell\ninstance_targets: [ web-01 ]\nenabled: false\n}
			. qq{job_details:\n  run: x\nlinks:\n  - template: nope\n} );
	my $repo = Monitoring::Sneck::DangerNoodle::RepoJobs->new(
		schema    => $schema,
		jobs      => $jobs,
		templates => $daemon->{templates},
		cron      => $daemon->{cron},
		config    => { %{ $dn->config }, files_dir => $repo_dir },
	);
	my $report = $repo->sync( who => 'test' );
	is_deeply(
		[ sort( @{ $report->{templates}{added} } ) ],
		[ 'sync-a', 'sync-b' ],
		'templates linking to ones synced with them synced, in any order'
	);
	my %errors = map { $_->{name} => $_->{error} } @{ $report->{templates}{errors} };
	like(
		$errors{'sync-c'},
		qr/a link names template nope, which will not exist once synced/,
		'one linking to a template not there refused'
	);
	like( $errors{'sync-d'}, qr/a link names template sync-c,/, 'as is one linking to one refused' );
	ok( !defined( $schema->resultset('Template')->find( { name => 'sync-c' } ) ), 'neither made' );
	my %cron_errors = map { $_->{name} => $_->{error} } @{ $report->{crons}{errors} };
	like(
		$cron_errors{'sync-cron'},
		qr/a link names template nope, which does not exist/,
		'a cron with one refused too'
	);

	remove_tree("$repo_dir/jobs/sync-b");
	$report = $repo->sync( who => 'test' );
	%errors = map { $_->{name} => $_->{error} } @{ $report->{templates}{errors} };
	like(
		$errors{'sync-a'},
		qr/a link names template sync-b, which will not exist once synced/,
		'one linking to a template going from the dir refused'
	);
	like( $errors{'sync-b'}, qr/still named by links in: template sync-a/, 'which is kept, as it is still linked' );
	ok( defined( $schema->resultset('Template')->find( { name => 'sync-b' } ) ), 'so nothing is left dangling' );

	my $export = Monitoring::Sneck::DangerNoodle::Export->new( map { $_ => $daemon->{$_} }
			qw(schema templates cron waivers vuln_exceptions secrets) );
	my %import_a = ( name => 'import-a', job_type => 'shell', job_details => { run => 'x' } );
	ok(
		!eval {
			$export->import_config(
				{ version => 1, templates => [ { %import_a, links => [ { template => 'nope' } ] } ] },
				who => 'test' );
			1;
		},
		'import leaving a link naming a template not there fails'
	);
	like( $EVAL_ERROR, qr/templates "import-a": a link names template nope, which does not exist/, 'saying which' );
	ok( !defined( $schema->resultset('Template')->find( { name => 'import-a' } ) ), 'nothing imported' );
	ok(
		$export->import_config(
			{
				version   => 1,
				templates => [
					{ %import_a, links => [ { template => 'import-b' } ] },
					{ name => 'import-b', job_type => 'shell', job_details => { run => 'x' } },
				]
			},
			who => 'test'
		),
		'templates imported together may link to each other in any order'
	);
}

# Closes every database handle while the server is still up, then stops
# it. Otherwise global destruction may stop it first, and cached
# statements then fail to deallocate, printing "(in cleanup)" errors.
DBI->visit_handles(
	sub {
		my ( $handle, $info ) = @_;
		if ( $handle->{Type} eq 'db' ) {
			%{ $handle->{CachedKids} // {} } = ();
			$handle->disconnect;
		}
		return 1;
	}
);
undef $test_pg;

done_testing;
