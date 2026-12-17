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
use Monitoring::Sneck::DangerNoodle::Inventory;
use Monitoring::Sneck::DangerNoodle::Jobs;
use Monitoring::Sneck::DangerNoodle::Templates;

my $C = 'Monitoring::Sneck::DangerNoodle::CMDB';

# validating
my $validate = $C->can('validate_kernel');
is_deeply(
	[
		$validate->(
			{
				sysctl => {
					set    => { 'kern.ipc.somaxconn' => 4096, 'net.ipv4.tcp_rmem' => '4096 87380 6291456' },
					absent => ['vm.swappiness']
				},
				modules => { if_wg => 'present', 'usb-storage' => 'blacklisted', cuse => 'absent' },
			}
		)
	],
	[],
	'fine'
);
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { tunables => {} },                                             qr/unknown key "tunables"/ ],
	[ { sysctl   => { loader => {} } },                               qr/sysctl has a unknown key "loader"/ ],
	[ { sysctl   => { set => { 'a b' => 1 } } },                      qr/sysctl name "a b" is not valid/ ],
	[ { sysctl   => { set => { 'vm..x' => 1 } } },                    qr/sysctl name "vm..x" is not valid/ ],
	[ { sysctl   => { set => { 'vm.x' => "1\n" } } },                 qr/value of sysctl vm.x must be/ ],
	[ { sysctl   => { set => { 'vm.x' => [] } } },                    qr/value of sysctl vm.x must be/ ],
	[ { sysctl   => { set => { 'vm.x' => 1 }, absent => ['vm.x'] } }, qr/both set and absent/ ],
	[ { modules  => { '-r' => 'present' } },                          qr/module name "-r" is not valid/ ],
	[ { modules  => { if_wg => 'loaded' } },                          qr/state of module if_wg "loaded"/ ],
	)
{
	like( join( ', ', $validate->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# drift
my $drift = sub {
	my ( $kernel, %opts ) = @_;
	return {
		map { $_->{name} => [ $_->{status}, $_->{why} ] } @{
			$C->can('kernel_drift')->(
				kernel  => $kernel,
				sysctls => [
					{ name => 'vm.swappiness',      value => '10',                 persisted => '10' },
					{ name => 'kern.ipc.somaxconn', value => '128',                persisted => '4096' },
					{ name => 'net.ipv4.tcp_rmem',  value => '4096 87380 6291456', persisted => undef },
					{ name => 'vm.dirty_ratio',     value => '20',                 persisted => '20' },
				],
				modules => [
					{ name => 'zfs',         loaded => 1, builtin => 0, persisted => 1, blacklisted => 0 },
					{ name => 'em',          loaded => 1, builtin => 1, persisted => 0, blacklisted => 0 },
					{ name => 'dccp',        loaded => 1, builtin => 0, persisted => 0, blacklisted => 0 },
					{ name => 'usb_storage', loaded => 0, builtin => 0, persisted => 0, blacklisted => 1 },
				],
				known => $opts{known} // 1,
			)
		}
	};
}; ## end $drift = sub
is_deeply(
	$drift->(
		{
			sysctl => {
				set => {
					'vm.swappiness'      => 10,
					'kern.ipc.somaxconn' => 4096,
					'net.ipv4.tcp_rmem'  => "4096\t87380 6291456",
					'kern.x'             => 1
				},
				absent => [ 'vm.dirty_ratio', 'vm.gone' ]
			}
		}
	),
	{
		'vm.swappiness'      => [ 'ok',    undef ],
		'kern.ipc.somaxconn' => [ 'drift', 'is 128' ],
		'net.ipv4.tcp_rmem'  => [ 'drift', 'not kept for the next boot' ],
		'kern.x'         => [ 'unknown', 'not in the inventory, set it or add it to globs of kernel.sysctls in the agent\'s inventory_options' ],
		'vm.dirty_ratio' => [ 'drift',   'still kept for the next boot' ],
		'vm.gone'        => [ 'ok',      undef ],
	},
	'sysctls, whitespace collapsed'
);
is_deeply(
	$drift->(
		{
			modules => {
				zfs           => 'present',
				em            => 'present',
				'usb-storage' => 'blacklisted',
				dccp          => 'blacklisted',
				if_wg         => 'present',
				cuse          => 'absent'
			}
		}
	),
	{
		zfs           => [ 'ok',    undef ],
		em            => [ 'ok',    undef ],
		'usb-storage' => [ 'ok',    undef ],
		dccp          => [ 'drift', 'loaded, not blacklisted' ],
		if_wg         => [ 'drift', 'not loaded, not loaded at boot' ],
		cuse          => [ 'ok',    undef ],
	},
	'modules, - and _ the same'
);
is_deeply( $drift->( { modules => { em => 'absent' } } ), { em => [ 'drift', 'built into the kernel' ] }, 'built in' );
is_deeply(
	$drift->( { modules => { zfs => 'absent' } }, known => 0 ),
	{ zfs => [ 'unknown', 'no kernel info in the inventory' ] },
	'not known'
);

# handing out
{

	package Stub::KernelSystem;
	sub new       { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub full_name { return $_[0]{full_name} }
	sub vars      { return $_[0]{vars} }
}
{
	no warnings qw(redefine once);
	my $kernel = { sysctl => { set => { 'vm.swappiness' => 10 } }, modules => { if_wg => 'present' } };
	local *Monitoring::Sneck::DangerNoodle::CMDB::system_for = sub {
		return Stub::KernelSystem->new( full_name => 'foo:web:web0', vars => { kernel => $kernel } );
	};
	my $cmdb = $C->new( schema => {}, config => {}, jobs => {} );
	ok( $cmdb->uses_cmdb( { job_type => 'kernel_config' } ), 'kernel_config always uses the CMDB' );
	my $delivered = $cmdb->deliver( { job_type => 'kernel_config' }, { dry_run => 1 }, 1 );
	is(
		decode_base64( $delivered->{files}{'config.json'} ),
		JSON->new->canonical(1)->encode($kernel),
		'config.json, canonical'
	);
	$delivered = $cmdb->deliver( { job_type => 'kernel_config' }, { force => 1, on_change => 'reload' }, 1 );
	is_deeply(
		JSON->new->decode( decode_base64( $delivered->{files}{'config.json'} ) ),
		{ %{$kernel}, force => 1 },
		'its flags in the config, not those of other types'
	);
	$kernel->{modules}{if_wg} = 'loaded';
	ok( !eval { $cmdb->deliver( { job_type => 'kernel_config' }, {}, 1 ); 1 }, 'bad kernel refused at pickup' );
	like( $EVAL_ERROR, qr/kernel var that is not valid/, 'saying why' );
}

# inventory
my $clean = Monitoring::Sneck::DangerNoodle::Inventory->new( schema => {} )->normalize(
	{
		sysctls =>
			[ { name => 'vm.swappiness', value => '10', persisted => undef }, { name => 'x.y', value => '' } ],
		kernel_modules =>
			[ { name => 'zfs', loaded => JSON::true(), builtin => JSON::false(), persisted => 1, refs => '2' } ],
	}
);
is( $clean->{sysctls}[0]{key},                'sysctls|vm.swappiness', 'sysctls keyed by name' );
is( $clean->{sysctls}[0]{persisted},          undef,           'not kept stays null' );
is( $clean->{sysctls}[1]{value},              '',              'empty value kept' );
is( $clean->{kernel_modules}[0]{refs},        2,               'refs a number' );
is( $clean->{kernel_modules}[0]{loaded},      1,               'bool' );
is( $clean->{kernel_modules}[0]{blacklisted}, undef,           'missing is null' );

# jobs
my $jobs = Monitoring::Sneck::DangerNoodle::Jobs->new( schema => {}, config => {} );
is( $jobs->validate_details( 'kernel_config', { allow_remove => 1 } )->{allow_remove}, JSON::true(), 'flags' );
ok( !eval { $jobs->validate_details( 'kernel_config', { remove_home => 1 } ); 1 }, 'only its own' );
is( Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'kernel_config', {} ),
	'job.create.kernel_config', 'permission' );
is(
	Monitoring::Sneck::DangerNoodle::Jobs::job_permission( 'kernel_config', { allow_remove => 1 } ),
	'job.create.kernel_config.remove',
	'unloading has its own'
);
like(
	Monitoring::Sneck::DangerNoodle::Templates::own_config_problem( 'kernel_config', 'templates' ),
	qr/can not be signed/,
	'templates can not sign it'
);

done_testing;
