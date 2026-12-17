#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use JSON;
use Digest::SHA qw(sha256_hex);
use Crypt::JSON::Sign;
use Monitoring::Sneck::DangerNoodle::Signing;
use Monitoring::Sneck::DangerNoodle::App;

my $signing = 'Monitoring::Sneck::DangerNoodle::Signing';

my $salt    = $signing->can('new_salt')->();
my $payload = $signing->can('payload')->(
	job_id      => '42',
	job_type    => 'shell',
	job_details => { run => "echo caf\x{e9}", secret_env => { DB_PASS => 'db_password' } },
	targets     => [ 'www:web:web-02', 'www:web:web-01', 'www:web:web-02' ],
	not_before  => '1792000000',
	not_after   => 1792086400.5,
	salt        => $salt,
	server_data => { 'www:web:web-01' => { env => { DB_PASS => 'x' }, files => {} } },
);
unlike( $payload, qr/[^\x00-\x7f]/, 'payload is ASCII' );
my $decoded = JSON->new->decode($payload);
is_deeply( $decoded->{targets}, [ 'www:web:web-01', 'www:web:web-02' ], 'targets sorted and unique' );
is( $decoded->{job_details}{run}, "echo caf\x{e9}", 'non-ASCII survives' );
is( $decoded->{job_id},           42,               'job ID a number' );
is( $decoded->{not_after},        1792086400,       'times whole seconds' );
is( $decoded->{version},          1,                'version' );
like( $salt,    qr/\A[0-9a-f]{64}\z/,   'salt' );
like( $payload, qr/\A\{"job_details":/, 'keys sorted' );

# hashes of what the server fills in
my $value_hash = $signing->can('value_hash');
is( $value_hash->( 'salt', 'env', 'A', "caf\x{e9}" ), sha256_hex("salt\0env\0A\0caf\xc3\xa9"), 'env hashed as UTF-8' );
is(
	$value_hash->( 'salt', 'files', 'a', 'aGk=' ),
	$value_hash->( 'salt', 'files', 'a', "aG\nk=" ),
	'files hashed decoded'
);
isnt( $value_hash->( 'salt', 'env', 'A', 'hi' ), $value_hash->( 'salt',   'files', 'A', 'aGk=' ), 'kind counts' );
isnt( $value_hash->( 'salt', 'env', 'A', 'hi' ), $value_hash->( 'pepper', 'env',   'A', 'hi' ),   'salt counts' );
my $hashes = $signing->can('server_data_hashes')->(
	'salt',
	{ run => 'x', env => { MODE => 'a' }, files => { 'own.sh' => 'aGk=' } },
	{
		run   => 'x',
		env   => { MODE     => 'a',    DB_PASS     => 'hunter2', CMDB_ROLE => 'web' },
		files => { 'own.sh' => 'aGk=', 'cmdb.json' => 'e30=' }
	}
);
is_deeply( [ sort keys( %{ $hashes->{env} } ) ], [ 'CMDB_ROLE', 'DB_PASS' ], 'only filled in env hashed' );
is_deeply( [ keys( %{ $hashes->{files} } ) ],    ['cmdb.json'],              'only filled in files hashed' );
my $changes = $signing->can('server_data_changes');
is_deeply( [ $changes->( $hashes, $hashes ) ], [], 'no changes' );
is_deeply(
	[
		$changes->(
			$hashes,
			{
				env   => { DB_PASS     => 'other', EXTRA => 'y' },
				files => { 'cmdb.json' => $hashes->{files}{'cmdb.json'} }
			}
		)
	],
	[ 'env CMDB_ROLE is missing', 'env DB_PASS changed', 'env EXTRA was not signed' ],
	'changes listed'
);

is( $signing->can('count')->( [] ), 0, 'count nothing' );
is( $signing->can('count')->( [ { principals => undef }, { principals => undef } ] ), 2, 'count unchecked' );
is( $signing->can('count')->( [ { principals => ['root'] }, { principals => [ 'root', 'ops' ] } ] ),
	2, 'count by principal' );

my $signer = Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::NAMESPACE );

my $dir = tempdir( CLEANUP => 1 );
# the throwaway ssh-agent, stopped at the end
my $agent_pid;
END { kill( q{TERM}, $agent_pid ) if defined($agent_pid) }

SKIP: {
	skip( 'ssh-keygen not found', 1 )
		if !grep { -x "$_/ssh-keygen" } split( /:/, $ENV{PATH} // '' );
	foreach my $key_name (qw(signer other)) {
		system( 'ssh-keygen', '-q', '-t', 'ed25519', '-N', '', '-C', $key_name, '-f', "$dir/$key_name" ) == 0
			or die('ssh-keygen failed');
	}
	open( my $pub, '<', "$dir/signer.pub" ) or die $OS_ERROR;
	my $public = <$pub>;
	close($pub);
	open( my $allowed, '>', "$dir/allowed_signers" ) or die $OS_ERROR;
	print $allowed 'jdoe ' . $public;
	close($allowed);

	# the CLI signs what job.show hands it and sends it back
	my $app = Monitoring::Sneck::DangerNoodle::App->new;
	my ($command) = $app->prepare_command('job');
	my @calls;
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::App::Command::job::call = sub {
		my ( $self, $name, $args ) = @_;
		push( @calls, [ $name, $args ] );
		return { row => { id => 42, signed_payload => $payload } }
			if $name eq 'job.show';
		return { signers => 1, required => 2, released => 0 };
	};

	# yes, so it never stops to ask when the tests run from a terminal.
	open( my $stdout, '>', \my $printed ) or die $OS_ERROR;
	my $old = select($stdout);
	$command->action_sign( { key_path => "$dir/signer", yes => 1 }, 42 );
	select($old);
	ok( $signer->check( $payload, $calls[1][1]{signature}, "$dir/allowed_signers" ),
		'job sign sends a good signature' );
	ok( !eval { Crypt::JSON::Sign->new( namespace => $Monitoring::Sneck::DangerNoodle::Signing::KEY_NAMESPACE )->check( $payload, $calls[1][1]{signature} ); 1 },
	'a job signature is no key proof' );
	is( $printed, "job 42 signed, 1 of 2 signer(s)\n", 'job sign says how many' );

	# signing via ssh-agent, the normal way
SKIP: {
		skip( 'ssh-agent or ssh-add not found', 1 )
			if !grep { -x "$_/ssh-agent" && -x "$_/ssh-add" } split( /:/, $ENV{PATH} // '' );
		my $agent_output = `ssh-agent -s 2>/dev/null` // '';
		my ($sock)       = $agent_output =~ /SSH_AUTH_SOCK=([^;\s]+);/;
		($agent_pid) = $agent_output =~ /SSH_AGENT_PID=([0-9]+);/;
		skip( 'ssh-agent did not start', 1 ) if !defined($sock) || !defined($agent_pid);
		local $ENV{SSH_AUTH_SOCK} = $sock;

		system("ssh-add '$dir/signer' '$dir/other' >/dev/null 2>&1") == 0 or die('ssh-add failed');
		ok( !eval { $command->signing_key( {} ); 1 }, 'two keys need picking' );
		like( $EVAL_ERROR, qr/more than one key, pick one via --key.*signer.*other/s, 'says how to pick' );

		# how the CLI picks
		{
			local $ENV{DANGERNOODLE_SIGNING_KEY} = 'other';
			is( $command->signing_key( {} )->{comment},                  'other',  'DANGERNOODLE_SIGNING_KEY picks' );
			is( $command->signing_key( { key => 'signer' } )->{comment}, 'signer', '--key wins over it' );
		}
		is( $command->signing_key( { key_path => "$dir/signer" } ), "$dir/signer", '--key-path gives the file' );
		ok( !eval { $command->signing_key( { key      => 'signer', key_path => "$dir/signer" } ); 1 }, 'not both' );
		ok( !eval { $command->signing_key( { key_path => "$dir/nope" } ); 1 }, 'missing file refused' );

		@calls = ();
		open( $stdout, '>', \$printed ) or die $OS_ERROR;
		$old = select($stdout);
		$command->action_sign( { key => 'signer', yes => 1 }, 42 );
		select($old);
		is_deeply( $signer->check( $payload, $calls[1][1]{signature}, "$dir/allowed_signers" )->{principals},
			['jdoe'], 'job sign signs via the agent' );

		kill( 'TERM', $agent_pid );
		$agent_pid = undef;
	} ## end SKIP:

	# the review shown before signing, text the UTF-8 handle encodes
	{
		local *STDERR;
		open( STDERR, '>', \my $review ) or die $OS_ERROR;
		$command->_print_review( 42, JSON->new->decode($payload) );
		close(STDERR);
		like( $review, qr/"echo caf\x{e9}"/, 'review prints the text as it is' );
	}

	# CMDB configs are checked against what was pinned before signing
	my $cmdb_salt    = 'cd' x 32;
	my $cmdb_payload = $signing->can('payload')->(
		job_id      => 43,
		job_type    => 'script',
		job_details => {
			script       => 'x',
			env          => { ROLE      => 'mine' },
			secret_files => { 'key.pem' => 'tls' }
		},
		targets     => ['www:db:db-01'],
		not_before  => 1,
		not_after   => 2,
		salt        => $cmdb_salt,
		server_data => {
			'www:db:db-01' => {
				env => {
					CMDB_ROLE => $value_hash->( $cmdb_salt, 'env', 'CMDB_ROLE', 'db' )
				},
				files => {
					'cmdb.json' => $value_hash->( $cmdb_salt, 'files', 'cmdb.json', 'e30=' ),
					'key.pem'   => $value_hash->( $cmdb_salt, 'files', 'key.pem',   'S0VZ' ),
				},
			}
		},
	);
	my $decoded_cmdb = JSON->new->decode($cmdb_payload);
	my $mismatches   = Monitoring::Sneck::DangerNoodle::App::Command::job->can('_cmdb_mismatches');
	my %cmdb_row     = (
		full_name => 'www:db:db-01',
		system    => 'db-01',
		files     => { 'cmdb.json' => 'e30=' },
		env       => { CMDB_ROLE   => 'db', ROLE => 'from the CMDB, but the job env wins' },
	);
	is_deeply( [ $mismatches->( $decoded_cmdb, [ \%cmdb_row ] ) ], [], 'CMDB configs match what was pinned' );
	is_deeply(
		[
			$mismatches->(
				$decoded_cmdb,
				[
					{
						%cmdb_row,
						files => { 'cmdb.json' => 'e30K' },
						env   => { CMDB_ROLE   => 'db', CMDB_NEW => '1' }
					}
				]
			)
		],
		[
			'www:db:db-01 env CMDB_NEW was not pinned',
			'www:db:db-01 files cmdb.json changed since the job was created'
		],
		'changed and unpinned CMDB configs found'
	);
	is_deeply(
		[ $mismatches->( $decoded_cmdb, [ { %cmdb_row, files => {} } ] ) ],
		['www:db:db-01 files cmdb.json was pinned but is not in its CMDB config'],
		'missing CMDB configs found'
	);

	@calls = ();
	my $cmdb_files = { %cmdb_row, files => { 'cmdb.json' => 'e30K' } };
	local *Monitoring::Sneck::DangerNoodle::App::Command::job::call = sub {
		my ( $self, $name, $args ) = @_;
		push( @calls, $name );
		return {
			row => {
				id             => 43,
				signed_payload => $cmdb_payload,
				cmdb_files     => { json => 'cmdb.json' }
			}
			}
			if $name eq 'job.show';
		return { uses_cmdb => 1, rows => [$cmdb_files] } if $name eq 'job.cmdb';
		return { signers => 1, required => 1, released => 1 };
	}; ## end *Monitoring::Sneck::DangerNoodle::App::Command::job::call = sub
	ok(
		!eval {
			$command->action_sign( { key_path => "$dir/signer", yes => 1 }, 43 );
			1;
		},
		'changed CMDB config not signed'
	);
	like( $EVAL_ERROR, qr/files cmdb\.json changed since the job was created/, 'says what changed' );
	is_deeply( \@calls, [ 'job.show', 'job.cmdb' ], 'nothing sent to sign' );
	$cmdb_files = \%cmdb_row;
	open( $stdout, '>', \$printed ) or die $OS_ERROR;
	$old = select($stdout);
	$command->action_sign( { key_path => "$dir/signer", yes => 1 }, 43 );
	select($old);
	is( $calls[-1], 'job.sign', 'signed once the CMDB configs match' );
} ## end SKIP:

# a files_deploy config shown file by file when signing, not as base64
require Monitoring::Sneck::DangerNoodle::App::Command::job;
require MIME::Base64;
my $deploy_review = Monitoring::Sneck::DangerNoodle::App::Command::job->can('_deploy_review')->(
	{
		force => 1,
		dirs  => [ { path => '/srv/site', mode => '0750', purge => 1, notify => { nginx => 'reload' } } ],
		files => [
			{
				path    => '/etc/motd',
				state   => 'present',
				from    => 'files/motd',
				mode    => '0644',
				content => MIME::Base64::encode_base64( "welcome\n", '' ),
				notify  => { sshd => 'reload' }
			},
			{
				path    => '/etc/blob',
				state   => 'present',
				from    => 'files/blob',
				content => MIME::Base64::encode_base64( "\xff\x00", '' ),
				sha256  => 'ab'
			},
			{ path => '/etc/old', state => 'absent' },
		]
	}
);
is(
	$deploy_review,
	"-- with force\n"
		. "-- /srv/site/\n   dir, mode 0750, purging files not declared, then reload nginx\n"
		. "-- /etc/motd\n   present, from files/motd, mode 0644, then reload sshd\nwelcome\n"
		. "-- /etc/blob\n   present, from files/blob\n   binary, 2 bytes, sha256 ab\n"
		. "-- /etc/old\n   absent\n",
	'files_deploy config reviewed file by file'
);
like(
	Monitoring::Sneck::DangerNoodle::App::Command::job->can('_deploy_review')->('{nope'),
	qr/\A-- the files to deploy, not valid\n\{nope/,
	'not JSON shown as it is'
);

done_testing;
