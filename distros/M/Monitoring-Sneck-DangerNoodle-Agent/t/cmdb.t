#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use JSON         ();
use MIME::Base64 qw(encode_base64);
use Digest::SHA  qw(sha256_hex);
use Monitoring::Sneck::DangerNoodle::Agent::CMDB;
use System::Tasks;

my $C    = 'Monitoring::Sneck::DangerNoodle::Agent::CMDB';
my $base = tempdir( CLEANUP => 1 );
my $dir  = "$base/cmdb";
my $json
	= qq({"DN_FULL_NAME":"www:web:web-01","services":{"any_var":{"mongod":true},"vars":{"mongod":{"foo":"bar"}}}}\n);
my %files = (
	'cmdb.json' => encode_base64( $json,                                 '' ),
	'cmdb.yaml' => encode_base64( "DN_FULL_NAME: www:web:web-01\n",      '' ),
	'cmdb.toml' => encode_base64( "DN_FULL_NAME = \"www:web:web-01\"\n", '' ),
	'cmdb.sh'   => encode_base64( "DN_FULL_NAME='www:web:web-01'\n",     '' ),
);
my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};
my $mode_of = sub { return sprintf( '%04o', ( stat( $_[0] ) )[2] & oct('07777') ) };

# storing, every format as handed out, and what they came from
is_deeply(
	[
		$C->can('store')
			->( dir => $dir, details => { files => \%files, full_name => 'www:web:web-01' }, job_id => 7 )
	],
	[ 'cmdb.json', 'cmdb.yaml', 'cmdb.toml', 'cmdb.sh', 'cmdb_meta.json' ],
	'every file stored'
);
is( read_file("$dir/cmdb.sh"),   "DN_FULL_NAME='www:web:web-01'\n", 'shell as handed out' );
is( read_file("$dir/cmdb.json"), $json,                             'json as handed out' );
is( $mode_of->("$dir/cmdb.sh"),  '0640',                            'files 0640 by default' );
is( $mode_of->($dir),            '0750',                            'the dir searchable where readable' );
is( ( stat("$dir/cmdb.sh") )[5], ( split( ' ', $EGID ) )[0],        'the group the agent runs as by default' );
my $meta = $C->can('meta')->($dir);
is_deeply(
	[ @{$meta}{qw(full_name revision job_id)} ],
	[ 'www:web:web-01', sha256_hex($json), 7 ],
	'meta, the revision the SHA256 of cmdb.json'
);
ok( $meta->{time} > 0, 'and when' );
is_deeply( $C->can('vars')->($dir)->{services}{any_var}, { mongod => JSON::true() }, 'vars read back' );
{
	my $text_dir  = "$base/text";
	my $text_json = qq({"DN_FULL_NAME":"www:web:web-01","MOTD":"caf\xC3\xA9"});
	$C->can('store')->(
		dir     => $text_dir,
		details => { files => { 'cmdb.json' => encode_base64( $text_json, '' ) }, full_name => 'www:web:web-01' }
	);
	is( $C->can('vars')->($text_dir)->{MOTD},      "caf\x{e9}",      'vars read as UTF-8' );
	is( $C->can('meta')->($text_dir)->{full_name}, 'www:web:web-01', 'and its meta' );
}
is( scalar( grep { /\.tmp\./ } glob("$dir/*") ), 0, 'no temp files left' );

# a push without some formats removes what is left of them
$C->can('store')->( dir => $dir, details => { files => { 'cmdb.json' => $files{'cmdb.json'} } }, mode => '0600' );
ok( !-e "$dir/cmdb.sh", 'a format not handed out is removed' );
is( $mode_of->("$dir/cmdb.json"), '0600', 'mode from the config' );
is( $mode_of->($dir),             '0750', 'a dir that was there left as it is' );
$C->can('store')
	->( dir => $dir, details => { files => { 'cmdb.json' => $files{'cmdb.json'} } }, mode => '0600', own_dir => 1 );
is( $mode_of->($dir), '0700', 'the agent\'s own dir kept in step with the mode' );

# a shared dir that was there is never changed
{
	my $shared = "$base/shared";
	mkdir($shared) or die($OS_ERROR);
	chmod( oct('0755'), $shared );
	$C->can('store')->( dir => $shared, details => { files => \%files }, mode => '0600' );
	is( $mode_of->($shared),             '0755', 'its mode left be' );
	is( $mode_of->("$shared/cmdb.json"), '0600', 'only the files set' );

	my $made = "$base/made/below/cmdb";
	$C->can('store')->( dir => $made, details => { files => \%files }, mode => '0600' );
	is( $mode_of->($made), '0700', 'a dir it makes set' );
}

# refused
like(
	$error_of->( sub { $C->can('store')->( dir => $dir, details => { files => { 'x.json' => 'e30=' } } ) } ),
	qr/"x.json" is not one of/,
	'only the known files'
);
like(
	$error_of->( sub { $C->can('store')->( dir => $dir, details => { files => {} } ) } ),
	qr/no cmdb.json/,
	'cmdb.json needed'
);
like(
	$error_of->( sub { $C->can('store')->( dir => $dir, details => { files => \%files }, mode => '0666' ) } ),
	qr/may not let the group or others write/,
	'no writable modes'
);
like(
	$error_of->( sub { $C->can('store')->( dir => $dir, details => { files => \%files }, mode => 'rw' ) } ),
	qr/is not a octal mode/,
	'not a mode'
);
like(
	$error_of->(
		sub { $C->can('store')->( dir => $dir, details => { files => \%files }, group => 'no-such-group-x' ) }
	),
	qr/is not a group/,
	'no such group'
);

# a dry run checks the same, but changes nothing
is_deeply(
	[ $C->can('store')->( dir => $dir, details => { files => \%files }, dry_run => 1 ) ],
	[ 'cmdb.json', 'cmdb.yaml', 'cmdb.toml', 'cmdb.sh', 'cmdb_meta.json' ],
	'a dry run says what would be stored'
);
ok( !-e "$dir/cmdb.sh", 'but stores nothing' );
is( $mode_of->("$dir/cmdb.json"), '0600', 'nor changes the mode of what is there' );
is( $mode_of->($dir),             '0700', 'or of the dir' );
like(
	$error_of->(
		sub { $C->can('store')->( dir => $dir, details => { files => \%files }, mode => '0666', dry_run => 1 ) }
	),
	qr/may not let the group or others write/,
	'a dry run is checked the same'
);
is_deeply(
	[ $C->can('store')->( dir => $dir, details => { remove => 1 }, dry_run => 1 ) ],
	[ 'cmdb.json', 'cmdb_meta.json' ],
	'a dry run says what would be removed'
);
ok( -e "$dir/cmdb.json" && -e "$dir/cmdb_meta.json", 'but removes nothing' );

# removing, when the instance has no CMDB system any more
is_deeply( [ $C->can('store')->( dir => $dir, details => { remove => 1 } ) ],
	[ 'cmdb.json', 'cmdb_meta.json' ], 'removed' );
is( $C->can('vars')->($dir), undef, 'nothing to read' );
is( $C->can('meta')->($dir), undef, 'nor meta' );

# through the runner
my $runner
	= System::Tasks->new( tmp_dir => "$base/tmp", cmdb_dir => "$base/runner_cmdb" );
my $result = $runner->run(
	task => {
		id          => 3,
		job_id      => 9,
		job_type    => 'cmdb_push',
		job_details => { files => \%files, full_name => 'www:web:web-01' },
		run_timeout => 60
	},
	output_dir => "$base/out",
);
is( $result->{state}, 'ok', 'cmdb_push task ok' );
like( read_file("$base/out/stdout"), qr/^stored cmdb\.sh in \Q$base\E\/runner_cmdb$/m, 'says what it stored' );
is( $C->can('meta')->("$base/runner_cmdb")->{job_id}, 9, 'the job noted' );
$result = $runner->run(
	task => {
		id          => 5,
		job_id      => 10,
		job_type    => 'cmdb_push',
		job_details => { files => { 'cmdb.json' => $files{'cmdb.json'} }, dry_run => JSON::true() },
		run_timeout => 60
	},
	output_dir => "$base/out3",
);
is( $result->{state}, 'ok', 'cmdb_push dry run ok' );
like(
	read_file("$base/out3/stdout"),
	qr/^would have stored cmdb\.json in \Q$base\E\/runner_cmdb$/m,
	'says what it would have stored'
);
ok( -e "$base/runner_cmdb/cmdb.sh", 'leaving what is there' );
is( $C->can('meta')->("$base/runner_cmdb")->{job_id}, 9, 'from the last push' );
$result = System::Tasks->new( tmp_dir => "$base/tmp" )->run(
	task       => { id => 4, job_type => 'cmdb_push', job_details => { files => \%files }, run_timeout => 60 },
	output_dir => "$base/out2",
);
is( $result->{state}, 'failed', 'without cmdb_dir it fails' );
like( read_file("$base/out2/stderr"), qr/cmdb_dir is not set/, 'saying why' );

# cmdb_own_dir handed on, so only the agent's own dir is kept in step
foreach my $own ( 0, 1 ) {
	my $runner_dir = "$base/runner_own_" . $own;
	mkdir($runner_dir) or die($OS_ERROR);
	chmod( oct('0755'), $runner_dir );
	my $own_result = System::Tasks->new( tmp_dir => "$base/tmp", cmdb_dir => $runner_dir, cmdb_own_dir => $own )->run(
		task       => { id => 6, job_type => 'cmdb_push', job_details => { files => \%files }, run_timeout => 60 },
		output_dir => "$base/out_own_" . $own,
	);
	is( $own_result->{state}, 'ok', 'cmdb_push with cmdb_own_dir ' . $own );
	my $wanted = '0755';
	if ($own) {
		$wanted = '0750';
	}
	is( $mode_of->($runner_dir), $wanted, 'its dir, own ' . $own );
} ## end foreach my $own ( 0, 1 )

done_testing;
