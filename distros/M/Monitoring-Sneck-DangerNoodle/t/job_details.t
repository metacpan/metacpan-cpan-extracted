#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON        ();
use File::Temp  ();
use Digest::SHA ();
use Monitoring::Sneck::DangerNoodle::App;

# Building job details from the options job, template, and cron share.

my $app = Monitoring::Sneck::DangerNoodle::App->new;
my ($job) = $app->prepare_command('job');

is_deeply(
	$job->job_details(
		{ action => 'install', package => ['tmux,curl'], simulate => 1, jail_package => [ 'www=nginx', 'db' ] }
	),
	{
		action   => 'install',
		packages => [ 'tmux', 'curl' ],
		dry_run  => JSON::true(),
		jails    => { www => ['nginx'], db => [] },
	},
	'package job details, a jail alone for refresh'
);
is_deeply(
	$job->job_details( { action => 'upgrade', full => 1, update_db => 1 } ),
	{ action => 'upgrade', full => JSON::true(), update_db => JSON::true() },
	'full upgrade'
);
ok( !exists( $job->job_details( { action => 'refresh' } )->{dry_run} ), 'no dry_run unless simulated' );
ok( !eval { $job->job_details( { jail_package => ['=nginx'] } ); 1 },   'bad jail mapping' );
ok( $job->has_job_details( { simulate => 1 } ),                         'simulate counts as job details' );
ok( $job->has_job_details( { action => 'refresh' } ),                   'action counts as job details' );
is( $job->job_details( { include_phased => 1 } )->{include_phased}, JSON::true(), '--include-phased' );
ok( $job->has_job_details( { include_phased => 1 } ), 'include_phased counts as job details' );

is_deeply(
	$job->job_details(
		{
			action          => 'stop',
			service         => ['nginx,redis'],
			jail_service    => ['www=nginx'],
			machine_service => [ 'web=cups', 'web=sshd' ],
			force           => 1
		}
	),
	{
		action   => 'stop',
		services => [ 'nginx', 'redis' ],
		jails    => { www => ['nginx'] },
		machines => { web => [ 'cups', 'sshd' ] },
		force    => JSON::true(),
	},
	'service job details'
);
ok( !eval { $job->job_details( { machine_service => ['web'] } );                           1 }, 'machine needs names' );
ok( !eval { $job->job_details( { jail_service => ['www=a'], jail_package => ['www=b'] } ); 1 }, 'not both jail kinds' );
ok( $job->has_job_details( { force => 1 } ), 'force counts as job details' );

is_deeply(
	$job->option_values->{action},
	[
		sort(
			qw(install remove upgrade refresh hold unhold start stop restart reload enable disable mask unmask add set unset)
		)
	],
	'--action values for completion'
);
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{package} ), 'package is a job type' );
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{service} ), 'service is a job type' );
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{repo} ),    'repo is a job type' );
is_deeply( $job->option_values->{'url-type'}, [qw(baseurl metalink mirrorlist)], '--url-type values' );

# repo jobs
my $pem
	= "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqwerty==\n-----END PUBLIC KEY-----\n";
my $dir = File::Temp::tempdir( CLEANUP => 1 );
open( my $fh, '>', "$dir/local.pem" ) or die($OS_ERROR);
print $fh $pem;
close($fh);
is_deeply(
	$job->job_details(
		{
			action      => 'add',
			repo        => 'local',
			url         => 'pkg+https://pkg.example.com/${ABI}',
			key_file    => "$dir/local.pem",
			fingerprint => Digest::SHA::sha256_hex($pem),
			priority    => 10,
			repo_jail   => ['www,db'],
			repo_host   => 1,
			update_db   => 1,
		}
	),
	{
		action    => 'add',
		name      => 'local',
		url       => 'pkg+https://pkg.example.com/${ABI}',
		key       => $pem,
		priority  => 10,
		jails     => [ 'www', 'db' ],
		host      => JSON::true(),
		update_db => JSON::true(),
	},
	'repo job details, key read and checked'
);
is_deeply(
	$job->job_details(
		{
			action         => 'add',
			repo           => 'docker',
			suite          => ['trixie'],
			component      => ['stable,test'],
			allow_unsigned => 1
		}
	),
	{
		action         => 'add',
		name           => 'docker',
		suites         => ['trixie'],
		components     => [ 'stable', 'test' ],
		allow_unsigned => JSON::true(),
	},
	'suites and components'
);
ok( !eval { $job->job_details( { key_file    => "$dir/local.pem", fingerprint => 'AA' } ); 1 }, 'wrong fingerprint' );
ok( !eval { $job->job_details( { fingerprint => 'AA' } ); 1 }, 'fingerprint needs a key' );
ok( !eval { $job->job_details( { key_file => "$dir/local.pem", key_url => 'https://x' } ); 1 }, 'not both key kinds' );
ok( !eval { $job->job_details( { repo_jail => ['www'], jail_service => ['www=a'] } ); 1 },
	'not with other jail options' );
ok( $job->has_job_details( { repo => 'x' } ), 'repo counts as job details' );

is_deeply(
	$job->job_details(
		{
			action      => 'set',
			service     => ['nginx'],
			service_var => [ 'nginx_flags=-c /x.conf', 'nginx_enable=YES' ],
			then        => 'restart'
		}
	),
	{
		action   => 'set',
		services => ['nginx'],
		vars     => { nginx_flags => '-c /x.conf', nginx_enable => 'YES' },
		then     => 'restart'
	},
	'service set details'
);
is_deeply(
	$job->job_details( { action => 'unset', service => ['nginx'], service_var => ['nginx_flags'], any_var => 1 } ),
	{ action => 'unset', services => ['nginx'], vars => ['nginx_flags'], any_var => JSON::true() },
	'service unset details'
);
ok( !eval { $job->job_details( { action => 'unset', service_var => ['a=b'] } ); 1 }, 'unset takes names' );
ok( !eval { $job->job_details( { action => 'set',   service_var => ['a'] } );   1 }, 'set takes NAME=value' );
is_deeply(
	$job->job_details(
		{
			action      => 'set',
			service     => ['kld'],
			service_var => [ 'kld_list+=if_bridge vmm', 'nginx_flags-=-q', 'x=a+=b' ],
			any_var     => 1
		}
	),
	{
		action   => 'set',
		services => ['kld'],
		append   => { kld_list    => 'if_bridge vmm' },
		remove   => { nginx_flags => '-q' },
		vars     => { x           => 'a+=b' },
		any_var  => JSON::true()
	},
	'+= and -= become append and remove'
);
is_deeply( $job->option_values->{then}, [ 'reload', 'restart' ], '--then values' );
is_deeply( $job->option_values->{'on-change'}, [ 'none', 'reload', 'restart' ], '--on-change values' );
is_deeply(
	$job->job_details( { on_change => 'none', any_var => 1 } ),
	{ on_change => 'none', any_var => JSON::true() },
	'service_config details'
);
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{service_config} ), 'service_config is a job type' );
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{files_deploy} ),   'files_deploy is a job type' );
ok( exists( $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{package_config} ), 'package_config is a job type' );
is_deeply(
	$job->job_details( { allow_remove => 1, simulate => 1 } ),
	{ allow_remove => JSON::true(), dry_run => JSON::true() },
	'--allow-remove'
);

# reboot
is_deeply( $job->job_details( { reboot_delay => 5 } ), { delay => 5 }, q{--reboot-delay becomes delay} );
ok( $job->has_job_details( { reboot_delay => 5 } ), q{reboot_delay counts as job details} );

# chain links
is_deeply(
	$job->parse_link('verify,after-reboot,reboot-timeout=15m,delay=0,when=always'),
	{ template => 'verify', after_reboot => JSON::true(), reboot_timeout => 900, delay => 0, when => 'always' },
	'--link with every option'
);
is_deeply( $job->parse_link('reboot'), { template => 'reboot' }, '--link with only a template' );
foreach my $bad_link ( '', ',after-reboot', 'verify,soon', 'verify,when', 'verify,delay=2x', 'verify,after-reboot=1' ) {
	ok( !eval { $job->parse_link($bad_link); 1 }, 'bad --link "' . $bad_link . '"' );
}
is_deeply(
	$job->job_args( { link => [ 'reboot', 'verify,after-reboot' ] } )->{links},
	[ { template => 'reboot' }, { template => 'verify', after_reboot => JSON::true() } ],
	'--link in order'
);
is_deeply( $job->job_args( { no_links => 1 } )->{links}, [], '--no-links clears them' );
ok( !eval { $job->job_args( { no_links => 1, link => ['reboot'] } ); 1 }, 'not both' );
ok( !exists( $job->job_args( {} )->{links} ),                             'no links unless given' );
is(
	$job->link_specs(
		[
			{
				template       => 'reboot',
				when           => 'succeeded',
				after_reboot   => JSON::false(),
				reboot_timeout => undef,
				delay          => 0
			},
			{
				template       => 'verify',
				when           => 'always',
				after_reboot   => JSON::true(),
				reboot_timeout => 900,
				delay          => 60
			},
		]
	),
	'reboot; verify,when=always,after-reboot,reboot-timeout=15m,delay=1m',
	'links shown as --link values'
);
is( $job->link_specs(undef), '', 'no links shown as nothing' );

# barrier links
is_deeply(
	$job->parse_link('web-step,barrier,require=90%,only-succeeded'),
	{ template => 'web-step', barrier => JSON::true(), require => '90%', only_succeeded => JSON::true() },
	'--link barrier options'
);
is(
	$job->link_specs(
		[
			{
				template       => 'web-step',
				when           => 'succeeded',
				after_reboot   => JSON::false(),
				delay          => 0,
				barrier        => JSON::true(),
				require        => '90%',
				only_succeeded => JSON::true()
			},
			{ template => 'lb-reload', barrier => JSON::true(), require => 'all' },
		]
	),
	'web-step,barrier,require=90%,only-succeeded; lb-reload,barrier',
	'barrier links shown as --link values'
);

# delegated links
is_deeply(
	$job->parse_link('lb-drain,delegate'),
	{ template => 'lb-drain', delegate => JSON::true() },
	'--link delegate'
);
is( $job->link_specs( [ { template => 'lb-drain', when => 'succeeded', delegate => JSON::true() } ] ),
	'lb-drain,delegate', 'delegated links shown as --link values' );

done_testing;
