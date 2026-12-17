#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file);
use JSON         ();
use MIME::Base64 qw(encode_base64);
use Monitoring::Sneck::DangerNoodle::Agent;

my $D = \&Monitoring::Sneck::DangerNoodle::Agent::task_details;

# A file as the server hands it out.
my $encode = sub { return encode_base64( JSON->new->canonical(1)->encode( $_[0] ), '' ) };

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# a config unit's type, its flags already in the config
my $given = {
	files     => { 'config.json' => $encode->( { state => { nginx => 'started' }, on_change => 'reload' } ) },
	on_change => 'reload',
	dry_run   => 1,
};
is_deeply(
	$D->( 'service_config', $given ),
	{ config => { state => { nginx => 'started' }, on_change => 'reload' }, on_change => 'reload', dry_run => 1 },
	'the config decoded as it is, the rest of the details kept'
);
ok( exists( $given->{files} ), 'what was given left alone' );
is_deeply(
	$D->(
		'service_config',
		{ files => { 'config.json' => encode_base64( qq({"state":{"caf\xC3\xA9":"started"}}), '' ) } }
	),
	{ config => { state => { "caf\x{e9}" => 'started' } } },
	'a config decoded as UTF-8'
);
is_deeply( $D->( 'kernel_config', { files => {}, dry_run => 1 } ), { dry_run => 1 }, 'no file, no config' );
is_deeply(
	$D->( 'repo_config', { files => { 'config.json' => $encode->( { repos => {} } ) } } ),
	{ config => { repos => {} } },
	'a type that is not a unit'
);

# not set up from a config
my $script = { script => "#!/bin/sh\n", files => { 'data.txt' => 'eA==' } };
is_deeply( $D->( 'script', $script ), $script, 'files for a command left alone' );
my $named = { script => "#!/bin/sh\n", files => { 'config.json' => $encode->( {} ) } };
is_deeply( $D->( 'script', $named ), $named, 'even one named config.json' );
is( $D->( 'shell', undef ), undef, 'no details' );

# bad files
like(
	$error_of->( sub { $D->( 'boot_config', { files => { 'config.json' => encode_base64('[') } } ) } ),
	qr/\Aconfig.json is not valid JSON$/,
	'not JSON'
);
like(
	$error_of->( sub { $D->( 'boot_config', { files => { 'config.json' => encode_base64('[]') } } ) } ),
	qr/\Aconfig.json is not a hash$/,
	'not a hash'
);

# files_deploy
my $deploy_files = [ { path => '/etc/motd', state => 'absent' } ];
is_deeply(
	$D->( 'files_deploy', { files => { 'config.json' => $encode->( { files => $deploy_files, force => 1 } ) } } ),
	{ config => { files => $deploy_files, force => 1 } },
	'files_deploy gets its config'
);

# user password hashes
my $users = $D->(
	'user_config',
	{
		files => {
			'config.json' => $encode->(
				{
					users => { jdoe => { password_hash_secret => 'pw' } },
					jails => { www  => { users                => { web => { password_hash_secret => 'web_pw' } } } }
				}
			),
			'user_passwords.json' =>
				$encode->( { users => { jdoe => '$6$salt$one' }, jails => { www => { web => '$6$salt$two' } } } ),
		}
	}
);
is_deeply( $users->{config}{users}{jdoe}, { password_hash => '$6$salt$one' }, 'hash filled in' );
is( $users->{config}{jails}{www}{users}{web}{password_hash}, '$6$salt$two', 'and in a jail' );
like(
	$error_of->(
		sub {
			$D->(
				'user_config',
				{
					files =>
						{ 'config.json' => $encode->( { users => { jdoe => { password_hash_secret => 'pw' } } } ) }
				}
			);
		}
	),
	qr/no password hash was handed out for user jdoe/,
	'missing hash'
);

# BMC passwords
is_deeply(
	$D->(
		'bmc_config',
		{
			files => {
				'config.json' => $encode->(
					{
						users => {
							ops   => { privilege => 'administrator', password_secret => 'bmc_ops' },
							ADMIN => { state     => 'disabled' }
						}
					}
				),
				'bmc_passwords.json' => $encode->( { users => { ops => 's3cret!x' } } ),
			}
		}
	)->{config},
	{
		users =>
			{ ops => { privilege => 'administrator', password => 's3cret!x' }, ADMIN => { state => 'disabled' } }
	},
	'password put in place of its secret'
);
like(
	$error_of->(
		sub {
			$D->(
				'bmc_config',
				{ files => { 'config.json' => $encode->( { users => { ops => { password_secret => 'x' } } } ) } }
			);
		}
	),
	qr/no password was handed out for BMC user ops/,
	'missing password'
);

# gen_config, its config being by unit
is_deeply(
	$D->(
		'gen_config', { dry_run => 1, files => { 'config.json' => $encode->( { time => { timezone => 'UTC' } } ) } }
	),
	{ dry_run => 1, config => { time => { timezone => 'UTC' } } },
	'gen_config gets its config'
);

# ensure
is_deeply(
	$D->(
		'ensure',
		{
			order        => [ 'packages', 'users', 'files' ],
			allow_remove => 1,
			files        => {
				'configs.json' => $encode->(
					{
						packages => { state => { tmux   => 'present' }, allow_remove => 1 },
						users    => { users => { deploy => { password_hash_secret => 'x' } } },
						files    => { files => [], force => 1 },
					}
				),
				'user_passwords.json' => $encode->( { users => { deploy => '$6$salt$hash' } } ),
			}
		}
	),
	{
		order        => [ 'packages', 'users', 'files' ],
		allow_remove => 1,
		configs      => {
			packages => { state => { tmux   => 'present' }, allow_remove => 1 },
			users    => { users => { deploy => { password_hash => '$6$salt$hash' } } },
			files    => { files => [], force => 1 },
		}
	},
	'ensure gets its configs, the users passwords filled in'
);
is_deeply( $D->( 'ensure', { order => ['packages'], files => {} } ), { order => ['packages'] }, 'no configs.json' );
like(
	$error_of->( sub { $D->( 'ensure', { files => { 'configs.json' => $encode->( { packages => [] } ) } } ) } ),
	qr/the packages config in configs.json is not a hash/,
	'a config that is not a hash'
);

# multi
is_deeply(
	$D->(
		'multi',
		{
			steps => [
				{
					name     => 'svc',
					job_type => 'service_config',
					details  => { files => { 'config.json' => $encode->( {} ) } }
				},
				{ name => 'say', job_type => 'shell', details => { run => 'true' } },
			]
		}
	),
	{
		steps => [
			{ name => 'svc', job_type => 'service_config', details => { config => {} } },
			{ name => 'say', job_type => 'shell',          details => { run    => 'true' } },
		]
	},
	'each step turned the same way'
);

# through run_task
{
	my $base = tempdir( CLEANUP => 1 );
	Monitoring::Sneck::DangerNoodle::Agent::save_state(
		"$base/agent.json",
		{
			endpoint => 'https://dn.example.org',
			slug     => 'www',
			group    => 'web',
			instance => 'web-01',
			api_key  => 'k' x 40,
		}
	);
	my $agent = Monitoring::Sneck::DangerNoodle::Agent->new( base_dir => $base );
	my $files;
	my $handed;
	no warnings qw(redefine once);
	local *Monitoring::Sneck::DangerNoodle::Agent::_request = sub {
		my ( $self, $path ) = @_;
		return FakeResponse->new(
			{
				id          => $1,
				job_id      => 3,
				job_type    => 'service_config',
				job_details => { files => $files, dry_run => 1 }
			}
		) if $path =~ m{/task/([0-9]+)/pickup\z};
		return FakeResponse->new( {} );
	}; ## end *Monitoring::Sneck::DangerNoodle::Agent::_request = sub
	local *System::Tasks::run = sub {
		my ( $self, %opts ) = @_;
		$handed = $opts{task}{job_details};
		return { state => 'ok', exit => 0, changed => 1, start_time => time, end_time => time };
	};
	use warnings qw(redefine once);

	$files = { 'config.json' => $encode->( { state => { nginx => 'started' }, on_change => 'reload' } ) };
	$agent->run_task(4);
	is_deeply(
		$handed,
		{ config => { state => { nginx => 'started' }, on_change => 'reload' }, dry_run => 1 },
		'System::Tasks gets the config'
	);

	# changed goes up with the result
	my %form;
	{
		no warnings qw(redefine once);
		local *Monitoring::Sneck::DangerNoodle::Agent::_request_with_keys = sub {
			my ( $self, %opts ) = @_;
			%form = %{ $opts{body}[1] };
			return FakeResponse->new( {} );
		};
		use warnings qw(redefine once);
		$agent->flush_outbox;
	}
	is( $form{changed}, 1, 'changed uploaded' );

	$handed = undef;
	$files  = { 'config.json' => encode_base64('[') };
	$agent->run_task(5);
	is( $handed, undef, 'not run if the files are not valid' );
	is( JSON->new->decode( scalar( read_file("$base/outbox/5/meta.json") ) )->{state}, 'errored', 'but errored' );
	like( read_file("$base/outbox/5/stderr"), qr/job details not valid, config.json is not valid JSON/, 'saying why' );
}

done_testing();

package FakeResponse;

sub new {
	my ( $class, $json ) = @_;
	return bless( { json => $json } );
}
sub is_success { return 1 }
sub code       { return 200 }
sub json       { return $_[0]{json} }
