#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Kernel::Config;
use System::InvAndConf::Test qw(plan_ok);

my $M = 'System::InvAndConf::Kernel::Config';

# config checks
my $check = sub { return $M->check_config(@_) };
is_deeply( [ $check->( { sysctl => { set => { 'vm.swappiness' => 10 } }, modules => { if_wg => 'present' } } ) ],
	[], 'fine' );
foreach my $bad (
	[ [], qr/it is not a hash/ ],
	[ { tunables => {} },                                             qr/unknown key "tunables"/ ],
	[ { force    => 'yes' },                                          qr/force is not true or false/ ],
	[ { sysctl   => { loader => {} } },                               qr/sysctl has an unknown key "loader"/ ],
	[ { sysctl   => { set => { 'a b' => 1 } } },                      qr/sysctl name "a b" is not valid/ ],
	[ { sysctl   => { set => { 'vm.x' => "1\n2" } } },                qr/value of sysctl vm.x may not have newlines/ ],
	[ { sysctl   => { set => { 'vm.x' => 1 }, absent => ['vm.x'] } }, qr/sysctl vm.x is both set and absent/ ],
	[ { sysctl   => { absent => 'vm.x' } },                           qr/sysctl absent is not an array/ ],
	[ { modules  => { '-r' => 'present' } },                          qr/module name "-r" is not valid/ ],
	[ { modules  => { if_wg => 'loaded' } },                          qr/state of module if_wg "loaded"/ ],
	[ { modules  => { if_wg => undef } },                             qr/"null" is not absent/ ],
	)
{
	like( join( ', ', $check->( $bad->[0] ) ), $bad->[1], 'refused: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/it is not a hash/ ],...)

# the facts of a made up Linux host
my $facts_of = sub {
	my (%extra) = @_;
	return {
		os     => 'linux',
		root   => 1,
		sysctl => {
			values => {
				'vm.swappiness'       => '60',
				'net.core.somaxconn'  => '4096',
				'net.ipv4.ip_forward' => '0',
				'kernel.osrelease'    => '6.1.0',
			},
			writable  => { 'vm.swappiness' => 1, 'net.core.somaxconn' => 1, 'net.ipv4.ip_forward' => 1 },
			tunable   => {},
			conf_path => '/etc/sysctl.d/zz-dangernoodle.conf',
			conf      => "vm.dirty_ratio = 20\n",
			persisted => { 'vm.dirty_ratio' => '20' },
		},
		modules => {
			loaded         => { e1000e => { refs => 0 }, dccp => { refs => 0 }, nf_conntrack => { refs => 2 } },
			builtin        => { ext4   => 1,                         usb_storage  => 1 },
			in_use         => { e1000e => 'a device is bound to it', nf_conntrack => 'used by nf_nat' },
			persist_path   => '/etc/modules-load.d/dangernoodle.conf',
			persist        => undef,
			persisted      => {},
			blacklist_path => '/etc/modprobe.d/dangernoodle.conf',
			blacklist      =>
				"# Managed by DangerNoodle, changes here are overwritten.\nblacklist cramfs\ninstall cramfs /bin/false\n",
			blacklisted => { cramfs => 1 },
		},
		%extra,
	};
}; ## end $facts_of = sub
my $plan = sub {
	my (%opts) = @_;
	my $facts  = $facts_of->( %{ delete( $opts{facts} ) // {} } );
	my $made   = $M->plan( os => $facts->{os}, facts => $facts, %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
};
my $steps = sub {
	my @described;
	foreach my $step ( @{ $_[0]{steps} } ) {
		my $what = $step->{path};
		if ( defined( $step->{command} ) ) {
			$what = join( ' ', @{ $step->{command} } );
		}
		push( @described, $step->{name} . ' ' . $what );
	}
	return \@described;
}; ## end $steps = sub
my $skipped = sub {
	return { map { $_->{name} => [ $_->{why}, $_->{fail} ] } @{ $_[0]{skipped} } };
};

my $linux = $plan->(
	config => {
		sysctl       => { set       => { 'vm.swappiness' => 10, 'net.core.somaxconn' => 4096 } },
		modules      => { wireguard => 'present', dccp => 'blacklisted', ext4 => 'present' },
		allow_remove => 1,
	},
);
is_deeply(
	$steps->($linux),
	[
		'edit /etc/modprobe.d/dangernoodle.conf',
		'write /etc/modules-load.d/dangernoodle.conf',
		'load modprobe wireguard',
		'edit /etc/sysctl.d/zz-dangernoodle.conf',
		'sysctl sysctl -w vm.swappiness=10',
		'unload modprobe -r dccp',
	],
	'module files, loads, sysctl file, sysctls, unloads'
) or diag explain $steps->($linux);
is(
	$linux->{steps}[0]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\nblacklist dccp\ninstall dccp /bin/false\n",
	'blacklist owned whole, cramfs not in the config so dropped'
);
is(
	$linux->{steps}[1]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\nwireguard\n",
	'built in modules not loaded at boot'
);
is(
	$linux->{steps}[3]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\nnet.core.somaxconn = 4096\nvm.swappiness = 10\n",
	'sysctl file owned whole'
);
is( $linux->{steps}[3]{original},    "vm.dirty_ratio = 20\n", 'edit checks the original' );
is( $linux->{steps}[2]{env}{LC_ALL}, 'C',                     'env' );

is_deeply(
	$skipped->( $plan->( config => { modules => { dccp => 'absent' } } ) ),
	{ dccp => [ 'still loaded, unloading is not allowed', 0 ] },
	'unloading not allowed'
);
is_deeply(
	$skipped->( $plan->( config => { modules => { e1000e => 'blacklisted' }, allow_remove => 1 } ) ),
	{ e1000e => [ 'in use, a device is bound to it, so it needs force', 1 ] },
	'in use refused'
);
is_deeply(
	$steps->( $plan->( config => { modules => { e1000e => 'blacklisted' }, allow_remove => 1, force => 1 } ) ),
	[ 'edit /etc/modprobe.d/dangernoodle.conf', 'unload modprobe -r e1000e' ],
	'with force'
);
is_deeply(
	$skipped->( $plan->( config => { modules => { usb_storage => 'blacklisted' } } ) ),
	{ usb_storage => [ 'built into the kernel, so it can not be unloaded or blacklisted', 1 ] },
	'built in'
);
my $kept = $plan->( config => { modules => { cramfs => 'blacklisted', e1000e => 'absent' } } );
is_deeply( $kept->{steps}, [], 'skipped keep what the files have' );
is_deeply(
	$steps->( $plan->( config => { modules => { 'usb-storage' => 'present' } } ) ),
	['delete /etc/modprobe.d/dangernoodle.conf'],
	'- and _ the same, built in present needs nothing, empty file deleted'
);

# sysctl refusals
is_deeply(
	$skipped->( $plan->( config => { sysctl => { set => { 'nope.nope' => 1 } } } ) ),
	{ 'nope.nope' => [ 'no such sysctl, is its module loaded?', 1 ] },
	'no such sysctl'
);
is_deeply(
	$steps->(
		$plan->( config => { sysctl => { set => { 'net.wg.x' => 1 } }, modules => { wireguard => 'present' } } )
	),
	[
		'delete /etc/modprobe.d/dangernoodle.conf',
		'write /etc/modules-load.d/dangernoodle.conf',
		'load modprobe wireguard',
		'edit /etc/sysctl.d/zz-dangernoodle.conf',
		'sysctl sysctl -w net.wg.x=1'
	],
	'unless a module is being loaded'
);
is_deeply(
	$skipped->( $plan->( config => { sysctl => { set => { 'kernel.osrelease' => 'x' } } } ) ),
	{ 'kernel.osrelease' => [ 'read only', 1 ] },
	'read only'
);
is_deeply( $skipped->( $plan->( config => { sysctl => { set => { 'net.ipv4.ip_forward' => 1 } } } ) ),
	{ 'net.ipv4.ip_forward' => [ 'changing it needs force', 1 ] }, 'dangerous' );
is_deeply(
	$steps->( $plan->( config => { sysctl => { set => { 'net.ipv4.ip_forward' => 1 } }, force => 1 } ) ),
	[ 'edit /etc/sysctl.d/zz-dangernoodle.conf', 'sysctl sysctl -w net.ipv4.ip_forward=1' ],
	'with force'
);
is_deeply(
	$steps->( $plan->( config => { sysctl => { set => { 'vm.swappiness' => " 60 " } } } ) ),
	['edit /etc/sysctl.d/zz-dangernoodle.conf'],
	'already so now, only the file'
);

# dry runs and root
my $dry = $plan->( config => { sysctl => { set => { 'vm.swappiness' => 10 } } }, dry_run => 1, facts => { root => 0 } );
is_deeply( $dry->{steps}, [], 'dry run does nothing' );
is( $dry->{not_run}[-1]{summary}, 'set vm.swappiness to 10', 'what it would do' );
ok( !eval { $plan->( config => {}, facts => { root => 0 } ); 1 }, 'root needed' );
like( $EVAL_ERROR, qr/need to run as root/, 'saying so' );
ok( !eval { $plan->( config => { modules => { x => 'gone' } } ); 1 }, 'bad config' );

# FreeBSD
my $freebsd = $M->plan(
	os    => 'freebsd',
	facts => {
		os     => 'freebsd',
		root   => 1,
		sysctl => {
			values    => { 'kern.ipc.somaxconn' => '128', 'vm.swappiness' => '1', 'kern.maxusers' => '384' },
			writable  => { 'kern.ipc.somaxconn' => 1,     'vm.swappiness' => 1 },
			tunable   => { 'kern.maxusers'      => 1 },
			conf_path => '/etc/sysctl.conf',
			conf      => "# local\nkern.ipc.somaxconn=128\nvm.swappiness=1\n",
			persisted => { 'kern.ipc.somaxconn' => '128', 'vm.swappiness' => '1' },
		},
		modules => {
			loaded       => { cuse => { refs => 1 }, zfs => { refs => 1 } },
			builtin      => { em   => 1 },
			in_use       => { zfs  => 'a filesystem of type zfs is mounted' },
			persist_path => '/boot/loader.conf',
			persist      => qq{autoboot_delay="3"\nzfs_load="YES"\ncuse_load="YES"\n},
			persisted    => { zfs => 1, cuse => 1 },
		},
	},
	config => {
		sysctl  => { set   => { 'kern.ipc.somaxconn' => 4096, 'kern.maxusers' => 512 }, absent => ['vm.swappiness'] },
		modules => { if_wg => 'present', cuse => 'absent', zfs => 'absent', usb => 'blacklisted' },
		allow_remove => 1,
	},
);
is_deeply(
	$steps->($freebsd),
	[
		'edit /boot/loader.conf',
		'load kldload if_wg',
		'edit /etc/sysctl.conf',
		'sysctl sysctl kern.ipc.somaxconn=4096',
		'unload kldunload cuse',
	],
	'FreeBSD'
) or diag explain $steps->($freebsd);
is( $freebsd->{steps}[0]{content}, qq{autoboot_delay="3"\nzfs_load="YES"\nif_wg_load="YES"\n}, 'loader.conf edited' );
is( $freebsd->{steps}[2]{content}, "# local\nkern.ipc.somaxconn=4096\n", 'sysctl.conf edited, absent removed' );
is_deeply(
	$skipped->($freebsd),
	{
		'kern.maxusers' => [ 'a boot time tunable, which goes in /boot/loader.conf',   1 ],
		zfs             => [ 'in use, a filesystem of type zfs is mounted, so it needs force', 1 ],
		usb             => [ 'blacklisting is only on Linux',                          1 ],
	},
	'FreeBSD refusals'
);

# applying
my $dir   = tempdir( CLEANUP => 1 );
my $file  = "$dir/sub/sysctl.conf";
my @steps = (
	System::InvAndConf::Steps::file_step( path => $file, current => undef, content => "a=1\n" ),
	{
		name    => 'sysctl',
		item    => 'x',
		summary => 'fails',
		command => [ '/bin/sh', '-c', 'echo $X; exit 2' ],
		env     => { X => 'set' }
	},
	{ name => 'sysctl', item => 'y', summary => 'runs anyway', command => [ '/bin/echo', 'ran' ], env => {} },
);
my $result = $M->apply( { steps => \@steps } );
is( $result->{ok}, 0, 'a failure fails it' );
is_deeply(
	[ map { [ $_->{exit}, $_->{output} ] } @{ $result->{steps} } ],
	[ [ 0, "wrote $file\n" ], [ 2, "set\n" ], [ 0, "ran\n" ] ],
	'but the rest still run'
);
is( read_file($file),           "a=1\n", 'written, dir made' );
is( ( stat($file) )[2] & 07777, 0644,    'mode 0644' );
my ($edit) = System::InvAndConf::Steps::file_step( path => $file, current => "a=1\n", content => "a=2\n" );
write_file( $file, "a=9\n" );
is_deeply(
	[ System::InvAndConf::Steps::apply_file_step($edit) ],
	[ 1, "$file changed since the plan was made\n" ],
	'edit checks'
);
write_file( $file, "a=1\n" );
is( ( System::InvAndConf::Steps::apply_file_step($edit) )[0], 0,       'edited' );
is( read_file($file),                                         "a=2\n", 'with the new contents' );
my ($delete)
	= System::InvAndConf::Steps::file_step( path => $file, current => "a=2\n", content => '', delete_empty => 1 );
is( $delete->{name},                                            'delete', 'empty deletes' );
is( ( System::InvAndConf::Steps::apply_file_step($delete) )[0], 0,        'deleted' );
ok( !-e $file, 'gone' );
is_deeply( [ System::InvAndConf::Steps::file_step( path => $file, current => "x\n", content => "x\n" ) ],
	[], 'nothing when so' );

done_testing;
