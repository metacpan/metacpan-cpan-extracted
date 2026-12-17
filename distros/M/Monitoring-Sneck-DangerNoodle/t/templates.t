#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON ();
use Monitoring::Sneck::DangerNoodle::Templates;

my $merge = \&Monitoring::Sneck::DangerNoodle::Templates::merge_values;

my %template = (
	job_type                   => 'shell',
	job_details                => { run => 'uptime', env => { A => 1, B => 2 }, files => { 'x.txt' => 'eA==' } },
	slug_targets               => [],
	group_targets              => ['web'],
	instance_targets           => [],
	group_targets_primary_only => 1,
	description                => 'from the template',
	run_timeout                => 60,
	pickup_timeout             => undef,
);

is_deeply( $merge->( \%template, {} ), \%template, 'no overrides' );

my $merged = $merge->(
	\%template,
	{
		job_details                => { env => { B => 3, C => 4 }, run => 'w' },
		instance_targets           => ['web-01'],
		group_targets_primary_only => 0,
		run_timeout                => undef,
		pickup_timeout             => 30,
		name                       => 'job name',
	}
);
is_deeply(
	$merged->{job_details},
	{ run => 'w', env => { A => 1, B => 3, C => 4 }, files => { 'x.txt' => 'eA==' } },
	'env merged by name, run replaced, files kept'
);
is_deeply( $merged->{group_targets},    ['web'],    'group targets kept' );
is_deeply( $merged->{instance_targets}, ['web-01'], 'instance targets replaced' );
is( $merged->{group_targets_primary_only}, 0,                   'false flag overrides' );
is( $merged->{run_timeout},                60,                  'undef override keeps the template value' );
is( $merged->{pickup_timeout},             30,                  'timeout override' );
is( $merged->{description},                'from the template', 'description kept' );
is( $merged->{name},                       'job name',          'other keys copied' );

is_deeply( $merge->( \%template, { group_targets => [] } )->{group_targets}, [], 'empty array clears' );
is_deeply(
	$merge->( \%template, { job_details => { files => { 'y.txt' => 'eQ==' } } } )->{job_details}{files},
	{ 'x.txt' => 'eA==', 'y.txt' => 'eQ==' },
	'files merged by name'
);
is( $merge->( \%template, { job_type => 'shell' } )->{job_type}, 'shell', 'matching job type' );
ok( !eval { $merge->( \%template, { job_type => 'script' } ); 1 }, 'different job type refused' );
like( $EVAL_ERROR, qr/does not match the template/, 'job type error' );
ok( !eval { $merge->( \%template, { job_details => 'nope' } ); 1 }, 'details must be a hash' );

$merged->{job_details}{env}{A} = 'changed';
push( @{ $merged->{group_targets} }, 'db' );
is( $template{job_details}{env}{A}, 1, 'template details not changed by edits to the result' );
is_deeply( $template{group_targets}, ['web'], 'template targets not changed by edits to the result' );

my $untouched = $merge->( \%template, { run_timeout => 5 } );
$untouched->{job_details}{env}{A} = 'changed';
is( $template{job_details}{env}{A}, 1, 'details deep copied when not overridden' );

# sign_until, the same on the server and in the CLI
my $T     = 'Monitoring::Sneck::DangerNoodle::Templates';
my $parse = $T->can('parse_sign_until');
is( $parse->('2027-01-01'),                1798761600, 'a date is midnight UTC' );
is( $parse->('2027-01-01T12:00:00Z'),      1798804800, 'a time in UTC' );
is( $parse->('2027-01-01 12:00:00+00'),    1798804800, 'as PostgreSQL gives it back' );
is( $parse->('2027-01-01T12:00:00+02:00'), 1798797600, 'with a offset' );
is( $parse->('2027-01-01T12:00-0130'),     1798810200, 'a negative offset, no seconds' );
is( $parse->('1798761600'),                1798761600, 'seconds since the epoch' );
ok( !eval { $parse->('next tuesday'); 1 }, 'anything else refused' );
ok( !eval { $parse->('2027-02-30');   1 }, 'as is a date that is not real' );

# payloads
my %signable = (
	job_type                   => 'package',
	job_details                => { action => 'upgrade', packages => ['curl'] },
	slug_targets               => ['www'],
	group_targets              => ['web'],
	instance_targets           => [],
	os_targets                 => [],
	os_release_targets         => [],
	kernel_targets             => [],
	group_targets_primary_only => 1,
	var_targets                => {},
	needs_reboot               => 0,
	cmdb_files                 => {},
	cmdb_env                   => 0,
	run_timeout                => 120,
);
my $payload = $T->can('signing_payload')->(
	name         => 'upgrade-curl',
	values       => \%signable,
	not_after    => 1798761600,
	min_interval => 0,
	salt         => '',
);
is_deeply(
	JSON->new->decode($payload),
	{
		kind        => 'template',
		version     => 1,
		name        => 'upgrade-curl',
		job_type    => 'package',
		job_details => { action => 'upgrade', packages => ['curl'] },
		targets     =>
			{ slugs => ['www'], groups => ['web'], instances => [], os => [], os_releases => [], kernels => [] },
		run_timeout  => 120,
		min_interval => 0,
		not_after    => 1798761600,
		salt         => '',
		secrets      => { env => {}, files => {} },
	},
	'template payload'
);
foreach my $bad (
	[ { job_type                   => 'files_deploy' },    qr/files_deploy templates hand out/ ],
	[ { var_targets                => { ROLE => 'web' } }, qr/CMDB var targets/ ],
	[ { needs_reboot               => 1 },                 qr/needs_reboot/ ],
	[ { cmdb_env                   => 1 },                 qr/CMDB configs/ ],
	[ { group_targets_primary_only => 0 },                 qr/group targets must be primary only/ ],
	[ { not_after                  => undef },             qr/needs a sign_until/ ],
	)
{
	my %values    = ( %signable, %{ $bad->[0] } );
	my $not_after = 1798761600;
	if ( exists( $bad->[0]{not_after} ) ) {
		$not_after = undef;
	}
	ok( !eval { $T->can('signing_payload')->( name => 'x', values => \%values, not_after => $not_after ); 1 },
		'refused: ' . $bad->[1] );
	like( $EVAL_ERROR, $bad->[1], 'saying why' );
} ## end foreach my $bad ( [ { job_type => 'files_deploy'...}])

# what a template signature covers
my $covers  = $T->can('signature_covers');
my $decoded = JSON->new->decode($payload);
my %web01   = ( full_name => 'www:web:web-01', slug => 'www', group => 'web', instance => 'web-01', os => 'freebsd' );
my %job     = (
	payload     => $decoded,
	job_type    => 'package',
	details     => { action => 'upgrade', packages => ['curl'] },
	run_timeout => 60,
	cmdb        => 0,
	matched     => [ \%web01 ],
);
is( $covers->(%job), undef, 'covered' );
is( $covers->( %job, details => { action => 'upgrade', packages => ['curl'], dry_run => JSON::true() } ),
	undef, 'a dry run is too' );
like(
	$covers->( %job, details => { action => 'upgrade', packages => ['zsh'] } ),
	qr/details are not those signed/,
	'other details not'
);
like(
	$covers->( %job, run_timeout => 600 ),
	qr/run timeout is longer than the 120 seconds signed/,
	'longer timeout not'
);
like( $covers->( %job, run_timeout => undef ), qr/run timeout is longer/,       'nor no timeout' );
like( $covers->( %job, cmdb        => 1 ),     qr/CMDB configs are not signed/, 'CMDB configs not' );
like(
	$covers->( %job, matched => [ \%web01, { %web01, full_name => 'dev:web:web-02', slug => 'dev' } ] ),
	qr/dev:web:web-02 is not in the targets signed/,
	'a target outside those signed not'
);
like( $covers->( %job, job_type => 'shell' ), qr/job type is not the one signed/, 'another job type not' );
my $shell = JSON->new->decode(
	$T->can('signing_payload')->(
		name      => 'x',
		values    => { %signable, job_type => 'shell', job_details => { run => 'uptime' } },
		not_after => 1798761600,
	)
);
like(
	$covers->(
		%job,
		payload  => $shell,
		job_type => 'shell',
		details  => { run => 'uptime', dry_run => JSON::true() }
	),
	qr/details are not those signed/,
	'dry runs only for job types that have them'
);

done_testing;
