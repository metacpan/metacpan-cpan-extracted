#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use Monitoring::Sneck::DangerNoodle::Agent;

# step types of ensure tasks
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::Agent::step_types( 'ensure', { order => [ 'kernel', 'files' ] } ) ],
	[qw(ensure kernel_config files_deploy)],
	'step types'
);
is_deeply(
	[ Monitoring::Sneck::DangerNoodle::Agent::step_types( 'ensure', {} ) ],
	[
		qw(ensure repo_config kernel_config zfs_config mount_config package_config locale_config user_config
			files_deploy service_config logging_config share_config dhcp_server_config time_config boot_config bmc_config)
	],
	'default order'
);

done_testing();
