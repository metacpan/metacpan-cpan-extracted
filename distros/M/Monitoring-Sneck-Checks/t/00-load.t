#!perl
use 5.014;
use strict;
use warnings;
use Test::More;

my @modules = map { 'Monitoring::Sneck::Checks::' . $_ } (
	'accounts',       'apparmor',       'auditd',           'base',
	'bond',           'cciss',          'cert_dir',         'cert_file',
	'checksums',      'config_value',   'conntrack',        'containers',
	'debsecan',       'disk',           'dns',              'dns_sync',
	'edac',           'fail2ban',       'file_age',         'file_content',
	'file_handles',   'file_mode',      'haproxy',          'hosts',
	'http',           'http_json',      'https_cert',       'interface',
	'jails',          'kernel_modules', 'ldap',             'linux_nic_drops',
	'linux_ras',      'listening',      'load',             'log',
	'mailq',          'memory',         'mount',            'mtime',
	'neighbors',      'ntp',            'oom',              'packages',
	'pid_file',       'ping',           'pkg_audit',        'pressure',
	'procs',          'reboot_needed',  'resolv',           'selinux',
	'sensors',        'service',        'smart',            'smtp',
	'sshd_config',    'swap',           'swraid',           'sysctl',
	'systemd_failed', 'tcp',            'thermal_throttle', 'time_sync',
	'tls_protocols',  'uptime',         'vrrp',             'wireguard',
	'zfs',            'delay'
);
push( @modules, 'Monitoring::Sneck::Checks::rbl' ) if eval { require Net::IP; 1 };
foreach my $module ( 'Monitoring::Sneck::Checks', @modules ) {
	use_ok($module) || print "Bail out!\n";
}

diag("Testing Monitoring::Sneck::Checks $Monitoring::Sneck::Checks::VERSION, Perl $], $^X");

done_testing();
