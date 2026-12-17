#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Path   qw(make_path);
use File::Slurp  qw(write_file);
use JSON         ();
use MIME::Base64 qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;
use Monitoring::Sneck::DangerNoodle::RepoJobs;

my $R   = 'Monitoring::Sneck::DangerNoodle::RepoJobs';
my $dir = tempdir( CLEANUP => 1 );
make_path( "$dir/jobs/deploy-web", "$dir/jobs/bad name", "$dir/jobs/broken", "$dir/crons/nightly" );

write_file( "$dir/jobs/deploy-web/job.yaml", <<'EOF_YAML' );
job_type: script
description: deploys the site
group_targets: [ web ]
group_targets_primary_only: true
stream: false
run_timeout: 600
sign_until: "2027-06-30"
script_file: deploy.sh
files: [ app.conf ]
job_details:
  env:
    DEPLOY_ENV: prod
EOF_YAML
write_file( "$dir/jobs/deploy-web/deploy.sh",         "#!/bin/sh\necho deploying\n" );
write_file( "$dir/jobs/deploy-web/app.conf",          "listen = 80\n" );
write_file( "$dir/jobs/deploy-web/notes.txt",         "not named, so ignored\n" );
write_file( "$dir/jobs/deploy-web/job.yaml.jdoe.sig", "-----BEGIN SSH SIGNATURE-----\nx\n" );

my $loaded = $R->can('load_dir')->( "$dir/jobs/deploy-web", 'template' );
is( $loaded->{name}, 'deploy-web', 'named by its dir' );
my $args = $loaded->{args};
is( $args->{group_targets_primary_only}, 1,                                    'YAML true is 1' );
is( $args->{stream},                     0,                                    'and false 0, not the string false' );
is( $args->{job_details}{script},        "#!/bin/sh\necho deploying\n",        'script_file read in' );
is( decode_base64( $args->{job_details}{files}{'app.conf'} ), "listen = 80\n", 'files read in, as base64' );
ok( !exists( $args->{job_details}{files}{'notes.txt'} ), 'files not named are ignored' );
is_deeply( $args->{job_details}{env}, { DEPLOY_ENV => 'prod' }, 'details kept' );
is( $args->{sign_until}, 1814313600, 'sign_until as seconds since the epoch' );
is_deeply( $args->{slug_targets}, [], 'keys left out get their defaults' );
is( $args->{min_interval}, 0, 'min_interval defaults to 0' );
is_deeply( [ keys( %{ $loaded->{signatures} } ) ], ['jdoe'], 'signatures by user, from the file names' );
like( $loaded->{sha256}, qr/\A[0-9a-f]{64}\z/, 'a hash of what was read' );

write_file( "$dir/jobs/deploy-web/deploy.sh", "#!/bin/sh\necho deploying again\n" );
isnt( $R->can('load_dir')->( "$dir/jobs/deploy-web", 'template' )->{sha256},
	$loaded->{sha256}, 'a bundled file changing changes the hash' );
write_file( "$dir/jobs/deploy-web/deploy.sh", "#!/bin/sh\necho deploying\n" );

# What can not be read.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};
like(
	$error_of->( sub { $R->can('load_dir')->( "$dir/jobs/bad name", 'template' ) } ),
	qr/name "bad name" is not valid/,
	'bad dir name'
);
like(
	$error_of->( sub { $R->can('load_dir')->( "$dir/jobs/broken", 'template' ) } ),
	qr/job.yaml is not there/,
	'no job.yaml'
);
foreach my $bad (
	[ "job_type: shell\nname: x\n",                                       qr/unknown key "name"/ ],
	[ "job_type: shell\nstream: maybe\n",                                 qr/"stream" must be true or false/ ],
	[ "job_type: script\nscript_file: ../x\n",                            qr/not a plain name/ ],
	[ "job_type: script\nscript_file: nope.sh\n",                         qr/nope.sh is not there/ ],
	[ "job_type: script\nscript_file: a.sh\njob_details:\n  script: x\n", qr/can not both be given/ ],
	[ "job_type: [\n",                                                    qr/not valid YAML/ ],
	[ "job_type: shell\ndescription:\n", qr/not valid YAML, "description" has no value/ ],
	[
		"job_type: shell\njob_details:\n  env: &env { A: b }\n  secret_env: *env\n",
		qr/not valid YAML, "job_details.secret_env" is a alias/
	],
	[ "- job_type: shell\n", qr/not valid YAML, the top level is not a mapping/ ],
	)
{
	write_file( "$dir/jobs/broken/job.yaml", $bad->[0] );
	write_file( "$dir/jobs/broken/a.sh",     "x\n" );
	like( $error_of->( sub { $R->can('load_dir')->( "$dir/jobs/broken", 'template' ) } ),
		$bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ "job_type: shell\nname: x\n"...])
symlink( "$dir/jobs/deploy-web/deploy.sh", "$dir/jobs/broken/link.sh" );
write_file( "$dir/jobs/broken/job.yaml", "job_type: script\nscript_file: link.sh\n" );
like(
	$error_of->( sub { $R->can('load_dir')->( "$dir/jobs/broken", 'template' ) } ),
	qr/link.sh is a symlink/,
	'symlinks refused'
);

# crons
write_file( "$dir/crons/nightly/cron.yaml", <<'EOF_YAML' );
template: deploy-web
schedule: "0 2 * * *"
catch_up: false
EOF_YAML
my $cron = $R->can('load_dir')->( "$dir/crons/nightly", 'cron' );
is( $cron->{args}{template}, 'deploy-web', 'cron template by name' );
is( $cron->{args}{catch_up}, 0,            'cron flags' );
is( $cron->{args}{timezone}, 'UTC',        'cron defaults' );
ok(
	exists( $cron->{args}{run_timeout} ) && !defined( $cron->{args}{run_timeout} ),
	'job values not given are cleared, so the template\'s are used'
);

# Signed from a dir, the payload is what the server builds once synced.
my $from_dir = $R->can('dir_payload')->("$dir/jobs/deploy-web");
{

	package Stub::ResultSet;
	sub new  { return bless {}, $_[0] }
	sub find { return undef }

	package Stub::Schema;
	sub new       { return bless {}, $_[0] }
	sub resultset { return Stub::ResultSet->new }
}
my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
my $templates
	= Monitoring::Sneck::DangerNoodle::Templates->new( schema => Stub::Schema->new, config => {}, jobs => $jobs );
my $values = $templates->clean_values( $loaded->{args} );
my $server = Monitoring::Sneck::DangerNoodle::Templates::signing_payload(
	name         => 'deploy-web',
	values       => $values,
	not_after    => Monitoring::Sneck::DangerNoodle::Templates::parse_sign_until( $values->{sign_until} ),
	min_interval => $values->{min_interval},
	salt         => '',
);
is( $from_dir, $server, 'the payload from a dir is the one the server builds' );
is( JSON->new->decode($from_dir)->{job_details}{script}, "#!/bin/sh\necho deploying\n", 'with its files in it' );

# a YAML true is not a number, though it stringifies as one
foreach my $timeout (qw(pickup_timeout run_timeout)) {
	write_file( "$dir/jobs/broken/job.yaml", "job_type: shell\n$timeout: true\njob_details:\n  run: x\n" );
	like(
		$error_of->(
			sub { $templates->clean_values( $R->can('load_dir')->( "$dir/jobs/broken", 'template' )->{args} ) }
		),
		qr/"$timeout" must be a positive integer/,
		$timeout . ' true refused'
	);
} ## end foreach my $timeout (qw(pickup_timeout run_timeout))

write_file( "$dir/jobs/broken/job.yaml", <<'EOF_YAML' );
job_type: shell
sign_until: "2027-06-30"
job_details:
  run: deploy
  secret_env:
    DB_PASS: db_password
EOF_YAML
like(
	$error_of->( sub { $R->can('dir_payload')->("$dir/jobs/broken") } ),
	qr/uses secrets, which only the server can hash/,
	'templates using secrets are signed once synced'
);
write_file( "$dir/jobs/broken/job.yaml", "job_type: shell\njob_details:\n  run: x\n" );
like(
	$error_of->( sub { $R->can('dir_payload')->("$dir/jobs/broken") } ),
	qr/needs a sign_until/,
	'signing needs sign_until'
);

# NSS groups, for checking .sig signers against the ACL
my $me = getpwuid($UID);
ok( grep( { $_ eq scalar( getgrgid( ( getpwuid($UID) )[3] ) ) } @{ $R->can('user_groups')->($me) } ),
	'a user\'s primary group' );
is( $R->can('user_groups')->('no-such-user-here'), undef, 'no such user' );

# Nothing to do without jobs or crons dirs.
my $repo = $R->new(
	schema    => {},
	config    => { files_dir => tempdir( CLEANUP => 1 ) },
	jobs      => $jobs,
	templates => $templates,
	cron      => {}
);
is_deeply(
	$repo->sync,
	{
		templates => { map { $_ => [] } qw(added changed overwritten removed errors signed signature_errors) },
		crons     => { map { $_ => [] } qw(added changed overwritten removed errors) },
	},
	'no jobs or crons dir, nothing synced'
);

done_testing;
