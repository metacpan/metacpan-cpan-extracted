#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use JSON         ();
use MIME::Base64 qw(decode_base64);
use Monitoring::Sneck::DangerNoodle::CMDB;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';
my $J = 'Monitoring::Sneck::DangerNoodle::Jobs';

# validating
my $validate = $C->can('validate_boot');
is_deeply(
	[
		$validate->(
			{
				kernel_params => { set          => { mitigations => 'off' }, flags => ['quiet'], absent => ['splash'] },
				grub          => { GRUB_TIMEOUT => 3 },
				systemd_boot  => { timeout      => 3,                       'console-mode' => 'max' },
				loader        => { set          => { autoboot_delay => 3 }, absent         => ['beastie_disable'] },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { efi           => {} }, qr/unknown key "efi"/ ],
	[ { kernel_params => { set => { 'a b' => 1 } } },     qr/kernel param name "a b" is not valid/ ],
	[ { kernel_params => { set => { x     => 'a b' } } }, qr/value of kernel param x may not have whitespace/ ],
	[
		{ kernel_params => { flags => ['quiet'], absent => ['quiet'] } },
		qr/kernel param quiet is given more than once/
	],
	[
		{ grub => { GRUB_CMDLINE_LINUX_DEFAULT => 'quiet' } },
		qr/grub GRUB_CMDLINE_LINUX_DEFAULT is set via kernel_params/
	],
	[ { grub         => { GRUB_TIMEOUT => '$(reboot)' } },        qr/value of grub GRUB_TIMEOUT may not have/ ],
	[ { grub         => { timeout => 3 } },                       qr/grub setting "timeout" is not GRUB_/ ],
	[ { systemd_boot => { Timeout => 3 } },                       qr/systemd_boot key "Timeout" is not lower case/ ],
	[ { systemd_boot => { editor => '' } },                       qr/value of systemd_boot editor may not be empty/ ],
	[ { systemd_boot => [] },                                     qr/systemd_boot is not a hash/ ],
	[ { loader       => { set => { zfs_load => 'YES' } } },       qr/loader zfs_load loads a kernel module/ ],
	[ { loader       => { set => { a => 1 }, absent => ['a'] } }, qr/loader a is both set and absent/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# drift
my @settings = (
	{ source => '/etc/default/grub',       name => 'GRUB_CMDLINE_LINUX',         value => 'console=tty0' },
	{ source => '/etc/default/grub',       name => 'GRUB_CMDLINE_LINUX_DEFAULT', value => 'quiet mitigations=off' },
	{ source => '/etc/default/grub',       name => 'GRUB_TIMEOUT',               value => '5' },
	{ source => '/boot/loader.conf',       name => 'autoboot_delay',             value => '3' },
	{ source => '/boot/loader.conf.local', name => 'autoboot_delay',             value => '1' },
	{ source => '/boot/loader.conf',       name => 'beastie_disable',            value => 'YES' },
);
my $drift = $C->can('boot_drift')->(
	boot => {
		kernel_params =>
			{ set => { mitigations => 'off', iommu => 'pt' }, flags => ['quiet'], absent => [ 'splash', 'console' ] },
		grub   => { GRUB_TIMEOUT => 3 },
		loader => { set          => { autoboot_delay => 3 }, absent => ['beastie_disable'] },
	},
	settings      => \@settings,
	kernel_params => 'root=UUID=x ro quiet splash console=tty0',
	known         => 1,
);
is_deeply(
	{ map { $_->{kind} . '/' . $_->{name} => [ $_->{status}, $_->{why} ] } @{$drift} },
	{
		'boot_param/console'          => [ 'drift',   'still set' ],
		'boot_param/iommu'            => [ 'drift',   'not set as wanted' ],
		'boot_param/mitigations'      => [ 'pending', 'set, but not booted with yet, a reboot is needed' ],
		'boot_param/quiet'            => [ 'ok',      undef ],
		'boot_param/splash'           => [ 'pending', 'set, but not booted with yet, a reboot is needed' ],
		'boot_grub/GRUB_TIMEOUT'      => [ 'drift',   'is 5' ],
		'boot_loader/autoboot_delay'  => [ 'drift',   'is 1' ],
		'boot_loader/beastie_disable' => [ 'drift',   'still set as YES' ],
	},
	'drift, pending where set but not booted with, loader.conf.local winning'
);
is(
	( grep { $_->{name} eq 'mitigations' } @{$drift} )[0]{have},
	'set as mitigations=off, not booted with',
	'have says both'
);
$drift = $C->can('boot_drift')->(
	boot          => { kernel_params => { set => { mitigations => 'off' } } },
	settings      => [ { source => 'grubby', name => 'args', value => 'ro mitigations=off' } ],
	kernel_params => 'ro mitigations=off',
	known         => 1,
);
is( $drift->[0]{status}, 'ok', 'grubby args used where there' );
# systemd-boot, every entry and /etc/kernel/cmdline, EFI variables winning
$drift = $C->can('boot_drift')->(
	boot => {
		kernel_params => { set     => { mitigations => 'off' }, flags => ['quiet'] },
		systemd_boot  => { timeout => 3, 'console-mode' => 'max', editor => 'no' },
	},
	settings => [
		{ source => '/efi/loader/loader.conf',    name => 'timeout',      value => '3' },
		{ source => '/efi/loader/loader.conf',    name => 'console-mode', value => 'max' },
		{ source => '/efi/loader/entries/a.conf', name => 'options', value => 'root=UUID=x quiet mitigations=off' },
		{ source => '/efi/loader/entries/b.conf', name => 'options', value => 'root=UUID=x quiet' },
		{ source => '/etc/kernel/cmdline',        name => 'cmdline', value => 'root=UUID=x quiet mitigations=off' },
		{ source => 'efivars',                    name => 'timeout', value => '10' },
	],
	kernel_params => 'root=UUID=x quiet',
	known         => 1,
);
is_deeply(
	{ map { $_->{kind} . '/' . $_->{name} => [ $_->{status}, $_->{have}, $_->{why} ] } @{$drift} },
	{
		'boot_param/mitigations' =>
			[ 'drift', 'not set in /efi/loader/entries/b.conf, not booted with', 'not set as wanted' ],
		'boot_param/quiet'               => [ 'ok',    'set as quiet, booted with quiet', undef ],
		'boot_systemd_boot/console-mode' => [ 'ok',    'max',                             undef ],
		'boot_systemd_boot/editor'       => [ 'drift', 'not set',                         'is not set' ],
		'boot_systemd_boot/timeout'      => [ 'drift', '10, set by bootctl',              'is 10, set by bootctl' ],
	},
	'systemd-boot drift, every entry needed, the EFI variable winning'
);
is_deeply(
	[ map { $_->{status} } @{ $C->can('boot_drift')->( boot => { grub => { GRUB_TIMEOUT => 3 } }, known => 0 ) } ],
	['unknown'],
	'no boot info, unknown'
);

# job details and permissions
my $jobs = $J->new( schema => {}, config => {} );
is_deeply( $jobs->validate_details( 'boot_config', { dry_run => 1, allow_boot_params => 0 } ),
	{ dry_run => JSON::true(), allow_boot_params => JSON::false() }, 'details' );
ok( !eval { $jobs->validate_details( 'boot_config', { force => 1 } ); 1 }, 'no force' );
is( $J->can('job_permission')->( 'boot_config', {} ), 'job.create.boot_config', 'permission' );
is(
	$J->can('job_permission')->( 'boot_config', { allow_boot_params => 1 } ),
	'job.create.boot_config.params',
	'params permission'
);
my $ensure = $jobs->validate_details( 'ensure', { allow_boot_params => 1, allow_bmc_network => 1 } );
is_deeply( [ @{ $ensure->{order} }[ -2, -1 ] ], [ 'boot', 'bmc' ], 'ensure sets boot up just before the BMC' );
my ($boot_step) = grep { $_->[0] eq 'boot' } $J->can('ensure_steps')->($ensure);
is_deeply(
	[ @{$boot_step}[ 1, 2 ] ],
	[ 'boot_config', { allow_boot_params => JSON::true() } ],
	'ensure hands the boot step only its flags'
);
ok( $Monitoring::Sneck::DangerNoodle::Jobs::MULTI_STEP_TYPES{boot_config}, 'a multi step type' );

# delivering
{

	package Stub::System;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }

	package Stub::Jobs;
	sub new { return bless {}, $_[0] }
}
{
	no warnings qw(redefine once);
	my $boot = { grub => { GRUB_TIMEOUT => 3 } };
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for
		= sub { return Stub::System->new( full_name => 'foo:web:web0', vars => { boot => $boot } ) };
	my $cmdb = $C->new( schema => {}, config => {}, jobs => Stub::Jobs->new );
	ok( $cmdb->uses_cmdb( { job_type => 'boot_config' } ), 'boot_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'boot_config' }, {}, 1 );
	is( decode_base64( $delivered->{files}{'config.json'} ), JSON->new->canonical(1)->encode($boot), 'config.json as is' );
	$boot->{grub}{GRUB_CMDLINE_LINUX} = 'quiet';
	ok( !eval { $cmdb->deliver( { job_type => 'boot_config' }, {}, 1 ); 1 }, 'a boot var not valid' );
	like( $EVAL_ERROR, qr/has a boot var that is not valid/, 'saying so' );
}

# signing
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'boot_config', 'templates' ),
	qr/boot_config templates hand out/,
	'templates of it can not be signed'
);

done_testing;
