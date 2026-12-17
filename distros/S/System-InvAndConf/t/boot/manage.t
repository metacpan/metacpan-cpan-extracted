#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Boot::Config;
use System::InvAndConf::Test qw(plan_ok fake_commands);

require( $Bin . '/lib_fixtures.pl' );

no warnings qw(redefine once);

my $M = 'System::InvAndConf::Boot::Config';

# config checks
is_deeply( [ $M->check_config( {} ) ], [], 'empty config' );
is_deeply(
	[
		$M->check_config(
			{
				kernel_params => {
					set    => { 'bad name' => 1, mitigations => 'off x', foo => '$(reboot)', bar => '`reboot`' },
					flags  => ['quiet'],
					absent => [ 'quiet', '-r' ],
					other  => 1
				},
				grub         => { GRUB_CMDLINE_LINUX => 'x', timeout => 3, GRUB_TIMEOUT => '`reboot`' },
				loader       => { set => { zfs_load => 'YES', autoboot_delay => '3' }, absent => ['autoboot_delay'] },
				systemd_boot => { Timeout => 3, editor => '', 'console-mode' => 'max' },
				other        => 1,
			}
		)
	],
	[
		'unknown key "other", only kernel_params, grub, systemd_boot, loader, and allow_boot_params',
		'kernel_params has an unknown key "other", only set, flags, and absent',
		'kernel param name "bad name" is not valid',
		'value of kernel param bar may not have whitespace, quotes, $, `, \\, or control characters',
		'value of kernel param foo may not have whitespace, quotes, $, `, \\, or control characters',
		'value of kernel param mitigations may not have whitespace, quotes, $, `, \\, or control characters',
		'kernel param quiet is given more than once',
		'kernel param name "-r" is not valid',
		'grub GRUB_CMDLINE_LINUX is set via kernel_params',
		'value of grub GRUB_TIMEOUT may not have newlines, quotes, $, `, or \\',
		'grub setting "timeout" is not GRUB_ followed by capitals, digits, or _',
		'systemd_boot key "Timeout" is not lower case letters, digits, or -',
		'value of systemd_boot editor may not be empty or have newlines, quotes, $, `, or \\',
		'loader zfs_load loads a kernel module, which System::InvAndConf::Kernel::Config sets up',
		'loader autoboot_delay is both set and absent',
	],
	'config errors'
);

# helpers
is_deeply(
	$M->can('parse_settings')->(qq{A="quiet"\nB="\$A splash"\nC=`lsb_release -i`\nD="\$NOPE x"\n}),
	{ A => 'quiet', B => 'quiet splash', C => '`lsb_release -i`', D => '$NOPE x', _unknown => { C => 1, D => 1 } },
	'settings, variables filled in, commands and unknowns marked'
);
is_deeply(
	$M->can('parse_settings')->(qq{X="quiet"\nX="\$X splash"\n}),
	{ X => 'quiet splash', _unknown => {} },
	'a name using the one before it'
);
is(
	$M->can('edit_settings')->(
		qq{# c\nGRUB_TIMEOUT=5\nGRUB_X=1\nGRUB_TIMEOUT=7\nGRUB_GONE=1\n},
		set    => { GRUB_TIMEOUT => 3, GRUB_NEW => 'y' },
		remove => ['GRUB_GONE']
	),
	qq{# c\nGRUB_TIMEOUT=5\nGRUB_X=1\nGRUB_TIMEOUT="3"\nGRUB_NEW="y"\n},
	'edit settings, the last line replaced, new added, removed taken out'
);
is_deeply(
	[
		$M->can('edit_params')
			->( 'quiet splash mitigations=auto quiet', { mitigations => 'off' }, ['nomodeset'], ['splash'] )
	],
	[ 'quiet mitigations=off quiet nomodeset', ['splash'] ],
	'edit params'
);
is_deeply(
	[
		$M->can('edit_params')->( 'ro mitigations=auto splash', { mitigations => 'off' }, ['quiet'], ['splash'], 1 )
	],
	[ 'ro', ['splash'] ],
	'edit params, only taking out'
);

# GRUB, facts as found
my $grub_text = fixture('grub');
my $facts_for = sub {
	my (%grub) = @_;
	return {
		os     => 'linux',
		root   => 1,
		loader => 'grub',
		grub   => { text => $grub_text, dropins => {}, mkconfig => ['update-grub'], bls => undef, %grub },
	};
};
my $plan_of = sub {
	my ( $config, %opts ) = @_;
	my $made = $M->plan( config => $config, facts => delete( $opts{facts} ) // $facts_for->(), %opts );
	plan_ok( $made, 'the plan is well formed' );
	return $made;
};

my $plan = $plan_of->(
	{
		kernel_params => { set          => { mitigations => 'auto', iommu => 'pt' }, flags => ['quiet'] },
		grub          => { GRUB_TIMEOUT => 3 }
	}
);
is_deeply( $plan->{skipped}, [], 'nothing refused' );
is( $plan->{reboot_needed}, 1, 'a reboot needed' );
is_deeply( [ map { $_->{summary} } @{ $plan->{steps} } ],
	[ 'set GRUB_CMDLINE_LINUX_DEFAULT, GRUB_TIMEOUT in /etc/default/grub', 'make grub.cfg again' ], 'steps' );
like( $plan->{steps}[0]{content}, qr/^GRUB_CMDLINE_LINUX_DEFAULT="mitigations=auto iommu=pt quiet"$/m, 'params set' );
like( $plan->{steps}[0]{content}, qr/^GRUB_TIMEOUT="3"$/m,                                             'GRUB setting' );
like( $plan->{steps}[0]{content}, qr/^GRUB_DISTRIBUTOR=`lsb_release/m, 'the rest left' );
is( $plan->{steps}[0]{original}, $grub_text, 'checked against what was there' );
is_deeply( $plan->{steps}[1]{command}, ['update-grub'], 'update-grub' );

$plan = $plan_of->( { kernel_params => { set => { mitigations => 'off' } }, grub => { GRUB_TIMEOUT => '5' } } );
is_deeply( [ $plan->{steps}, $plan->{reboot_needed} ], [ [], 0 ], 'already so, nothing to do, no reboot' );

$plan = $plan_of->( { kernel_params => { absent => ['mitigations'] } } );
like( $plan->{steps}[0]{content}, qr/^GRUB_CMDLINE_LINUX_DEFAULT=""$/m, 'param taken out' );

# boot critical params
$plan = $plan_of->( { kernel_params => { set => { init => '/bin/sh' } } } );
is_deeply( $plan->{steps}, [], 'init not changed' );
is_deeply(
	$plan->{skipped},
	[
		{
			kind => 'kernel_param',
			name => 'init',
			why  => 'can keep the host from booting, so changing it needs allow_boot_params',
			fail => 1
		}
	],
	'init, why'
);
$plan = $plan_of->( { kernel_params => { set => { init => '/bin/sh' } }, allow_boot_params => 1 } );
like( $plan->{steps}[0]{content}, qr/init=\/bin\/sh/, 'init changed with allow_boot_params' );
$plan = $plan_of->( { grub => { GRUB_DEVICE => '/dev/sda1' } } );
is( $plan->{skipped}[0]{name}, 'GRUB_DEVICE', 'GRUB_DEVICE needs allow_boot_params' );

# overridden by a drop-in, or built from a command
$plan = $plan_of->(
	{ kernel_params => { flags => ['quiet'] }, grub => { GRUB_TIMEOUT => 3 } },
	facts => $facts_for->( dropins => { '/etc/default/grub.d/init.cfg' => { GRUB_CMDLINE_LINUX_DEFAULT => 'x' } } )
);
is_deeply(
	[ map { $_->{why} } @{ $plan->{skipped} } ],
	['also set in /etc/default/grub.d/init.cfg, which is read after /etc/default/grub'],
	'drop-in override refused'
);
like( $plan->{steps}[0]{content}, qr/^GRUB_TIMEOUT="3"$/m, 'the rest still done' );
unlike( $plan->{steps}[0]{content}, qr/quiet/, 'the params left' );
$plan = $plan_of->(
	{ kernel_params => { flags => ['quiet'] } },
	facts => $facts_for->( text => qq{GRUB_CMDLINE_LINUX_DEFAULT="\$(cat /etc/args)"\n} )
);
like( $plan->{skipped}[0]{why}, qr/built from a command/, 'command line from a command refused' );

# params in GRUB_CMDLINE_LINUX taken out of it
$plan = $plan_of->(
	{ kernel_params => { set => { console => 'ttyS0' }, absent => ['rhgb'] } },
	facts => $facts_for->(
		text => qq{GRUB_CMDLINE_LINUX="rhgb console=tty0 crashkernel=auto"\nGRUB_CMDLINE_LINUX_DEFAULT=""\n}
	)
);
like( $plan->{steps}[0]{content}, qr/^GRUB_CMDLINE_LINUX="crashkernel=auto"$/m, 'taken out of GRUB_CMDLINE_LINUX' );
like( $plan->{steps}[0]{content}, qr/^GRUB_CMDLINE_LINUX_DEFAULT="console=ttyS0"$/m, 'set in the default' );

# RHEL, boot loader spec entries via grubby
$plan = $plan_of->(
	{ kernel_params => { set => { mitigations => 'off', crashkernel => '1G' }, absent => ['rhgb'] } },
	facts => $facts_for->(
		text     => qq{GRUB_CMDLINE_LINUX="crashkernel=auto rhgb quiet"\n},
		mkconfig => [ 'grub2-mkconfig', '-o', '/boot/grub2/grub.cfg' ],
		bls      => { args => 'ro crashkernel=auto rhgb quiet' }
	)
);
is_deeply(
	[ map { $_->{command} } @{ $plan->{steps} }[ 1, 2 ] ],
	[
		[ 'grub2-mkconfig', '-o', '/boot/grub2/grub.cfg' ],
		[ 'grubby', '--update-kernel=ALL', '--args=crashkernel=1G mitigations=off', '--remove-args=rhgb' ],
	],
	'grub2-mkconfig, and grubby for the kernels already there'
);

# not GRUB
$plan = $plan_of->( { grub => { GRUB_TIMEOUT => 3 } }, facts => { %{ $facts_for->() }, loader => 'systemd-boot' } );
is(
	$plan->{skipped}[0]{why},
	'the boot loader is systemd-boot, which is set via systemd_boot',
	'grub on systemd-boot refused'
);
$plan = $plan_of->( { kernel_params => { flags => ['quiet'] } }, facts => { %{ $facts_for->() }, loader => undef } );
is(
	$plan->{skipped}[0]{why},
	'the boot loader is unknown, only GRUB and systemd-boot are set up',
	'unknown loader refused'
);
$plan = $plan_of->( { systemd_boot => { timeout => 3 } } );
is( $plan->{skipped}[0]{why}, 'the boot loader is grub, not systemd-boot', 'systemd_boot on GRUB refused' );
$plan = $plan_of->( { grub => { GRUB_TIMEOUT => 3 } }, facts => $facts_for->( mkconfig => undef ) );
is(
	$plan->{skipped}[0]{why},
	'no update-grub, grub2-mkconfig, or grub-mkconfig to make it again',
	'nothing to make grub.cfg'
);
$plan = $plan_of->( { loader => { set => { autoboot_delay => 3 } } } );
is(
	$plan->{skipped}[0]{why},
	'FreeBSD only, Linux uses kernel_params, grub, and systemd_boot',
	'loader on Linux refused'
);

# FreeBSD
my $loader_facts = sub {
	my (%conf) = @_;
	return {
		os          => 'freebsd',
		root        => 1,
		loader      => 'loader',
		loader_conf => { text => fixture('loader.conf'), dropins => {}, %conf }
	};
};
$plan = $plan_of->(
	{
		loader => {
			set    => { autoboot_delay => 5, 'hw.usb.no_boot_wait' => 1 },
			absent => ['security.bsd.allow_destructive_dtrace']
		}
	},
	facts => $loader_facts->()
);
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'set autoboot_delay, set hw.usb.no_boot_wait, remove security.bsd.allow_destructive_dtrace in /boot/loader.conf'
	],
	'loader.conf'
);
like( $plan->{steps}[0]{content}, qr/^autoboot_delay="5"$/m, 'set, the last line' );
like( $plan->{steps}[0]{content}, qr/^zfs_load="YES"$/m,     'modules left' );
unlike( $plan->{steps}[0]{content}, qr/allow_destructive_dtrace/, 'removed' );
$plan = $plan_of->(
	{ loader => { set => { autoboot_delay => 5 } } },
	facts => $loader_facts->( dropins => { '/boot/loader.conf.local' => { autoboot_delay => 1 } } )
);
is(
	$plan->{skipped}[0]{why},
	'also set in /boot/loader.conf.local, which is read after /boot/loader.conf',
	'loader.conf.local wins'
);
{
	my $kernel_content = "if_bridge_load=\"YES\"\n";
	$plan = $plan_of->(
		{ loader => { set => { autoboot_delay => 5 } } },
		facts   => $loader_facts->(),
		planned => {
			kernel => {
				steps =>
					[ { name => 'edit', path => '/boot/loader.conf', content => $kernel_content, original => 'x' } ]
			}
		}
	);
	is( $plan->{steps}[0]{original}, $kernel_content, 'loader.conf edited after the kernel unit\'s edit' );
	is( $plan->{steps}[0]{content},  $kernel_content . "autoboot_delay=\"5\"\n", 'keeping its modules' );
}
is_deeply(
	[
		map { $_->{content} } @{
			$plan_of->(
				{ loader => { absent => ['autoboot_delay'] } },
				facts => $loader_facts->( text => qq{autoboot_delay = "3"\nzfs_load="YES"\n} )
			)->{steps}
		}
	],
	[qq{zfs_load="YES"\n}],
	'name = "value" seen and taken out'
);
is( System::InvAndConf::Boot::Config::edit_settings( qq{autoboot_delay = "3"\n}, set => { autoboot_delay => 5 } ),
	qq{autoboot_delay="5"\n}, 'and replaced, not added again' );
$plan
	= $plan_of->( { loader => { set => { 'vfs.root.mountfrom' => 'zfs:zroot/ROOT/x' } } }, facts => $loader_facts->() );
is( $plan->{skipped}[0]{name}, 'vfs.root.mountfrom', 'root needs allow_boot_params' );
$plan = $plan_of->( { kernel_params => { flags => ['quiet'] } }, facts => $loader_facts->() );
is( $plan->{skipped}[0]{why}, 'Linux only, FreeBSD uses loader', 'kernel params on FreeBSD refused' );

# systemd-boot
is(
	$M->can('edit_loader_conf')
		->( qq{# c\ntimeout 5\ndefault a.conf\ntimeout 7\n}, set => { timeout => 3, editor => 'no' } ),
	qq{# c\ntimeout 5\ndefault a.conf\ntimeout 3\neditor no\n},
	'edit loader.conf, the last line replaced, new added'
);
is(
	$M->can('edit_entry_options')
		->( qq{title A\noptions root=UUID=x\n# options old\noptions quiet\n}, 'root=UUID=x quiet splash' ),
	qq{title A\noptions root=UUID=x quiet splash\n# options old\n},
	'edit entry options, joined into one'
);
my $machine_id   = '0123456789abcdef0123456789abcdef';
my $sd_facts_for = sub {
	my (%systemd_boot) = @_;
	return {
		os           => 'linux',
		root         => 1,
		loader       => 'systemd-boot',
		systemd_boot => {
			esp     => '/efi',
			entries => [
				{
					path => '/efi/loader/entries/' . $machine_id . '-6.1.0.conf',
					text => "title Debian\nlinux /vmlinuz\noptions root=UUID=x ro\noptions quiet\n"
				},
				{
					path => '/efi/loader/entries/' . $machine_id . '-6.1.1.conf',
					text => "title Debian\nlinux /vmlinuz\noptions root=UUID=x ro quiet\n"
				},
				{
					path => '/efi/loader/entries/other-os.conf',
					text => "title Other\nlinux /vm\noptions root=UUID=y\n"
				},
			],
			uki            => [],
			kernel_cmdline => "root=UUID=x ro quiet\n",
			proc_cmdline   => "BOOT_IMAGE=/vmlinuz root=UUID=x ro quiet\n",
			machine_id     => $machine_id,
			loader_conf    => "timeout 5\n",
			efi_vars       => {},
			%systemd_boot,
		},
	};
}; ## end $sd_facts_for = sub
$plan = $plan_of->(
	{ kernel_params => { set => { mitigations => 'off' }, absent => ['quiet'] }, systemd_boot => { timeout => 3 } },
	facts => $sd_facts_for->()
);
is_deeply( $plan->{skipped}, [], 'systemd-boot, nothing skipped' );
is_deeply(
	[ map { $_->{summary} } @{ $plan->{steps} } ],
	[
		'set the kernel params in /etc/kernel/cmdline',
		'set the kernel params in /efi/loader/entries/' . $machine_id . '-6.1.0.conf',
		'set the kernel params in /efi/loader/entries/' . $machine_id . '-6.1.1.conf',
		'set timeout in /efi/loader/loader.conf',
	],
	'systemd-boot steps, entries of other installs left'
);
is( $plan->{steps}[0]{content}, "root=UUID=x ro mitigations=off\n", '/etc/kernel/cmdline' );
is( $plan->{steps}[1]{content}, "title Debian\nlinux /vmlinuz\noptions root=UUID=x ro mitigations=off\n", 'entry' );
is( $plan->{steps}[3]{content}, "timeout 3\n", 'loader.conf' );
is_deeply( [ map { $_->{no_perms} // 0 } @{ $plan->{steps} } ], [ 0, 1, 1, 1 ], 'ESP files marked' );
is_deeply(
	[ map { $_->{group} } @{ $plan->{steps} } ],
	[ map { $_->{path} } @{ $plan->{steps} } ],
	'each file its own group'
);

$plan = $plan_of->(
	{ kernel_params => { flags => ['splash'] } },
	facts => $sd_facts_for->( kernel_cmdline => undef, machine_id => undef )
);
is_deeply(
	[ map { $_->{name} . ' ' . $_->{path} } @{ $plan->{steps} } ],
	[
		'write /etc/kernel/cmdline',
		'edit /efi/loader/entries/' . $machine_id . '-6.1.0.conf',
		'edit /efi/loader/entries/' . $machine_id . '-6.1.1.conf',
		'edit /efi/loader/entries/other-os.conf',
	],
	'/etc/kernel/cmdline made, every entry without a machine ID'
);
is( $plan->{steps}[0]{content}, "root=UUID=x ro quiet splash\n", '/etc/kernel/cmdline from /proc/cmdline' );
$plan = $plan_of->( { kernel_params => { flags => ['quiet'] } }, facts => $sd_facts_for->( kernel_cmdline => undef ) );
is_deeply( $plan->{steps}, [], 'nothing to change, /etc/kernel/cmdline not made' );

$plan = $plan_of->( { kernel_params => { set => { root => 'UUID=z' } } }, facts => $sd_facts_for->() );
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	['root: can keep the host from booting, so changing it needs allow_boot_params'],
	'systemd-boot root needs allow_boot_params'
);
$plan = $plan_of->(
	{ kernel_params => { flags => ['splash'] } },
	facts => $sd_facts_for->( uki => ['/efi/EFI/Linux/debian.efi'] )
);
is(
	$plan->{skipped}[0]{why},
	'unified kernel images need rebuilding, and signing for Secure Boot, which is not done yet',
	'unified kernel images refused'
);
$plan = $plan_of->( { systemd_boot => { timeout => 3 } }, facts => $sd_facts_for->( esp => undef ) );
is( $plan->{skipped}[0]{why}, 'the EFI system partition was not found, is it mounted?', 'no ESP refused' );
$plan = $plan_of->( { kernel_params => { flags => ['splash'] } }, facts => $sd_facts_for->( entries => [] ) );
is( $plan->{skipped}[0]{why}, 'no Type #1 entries in loader/entries', 'no entries refused' );
$plan = $plan_of->(
	{ kernel_params => { flags => ['splash'] } },
	facts => $sd_facts_for->(
		entries => [ { path => '/efi/loader/entries/' . $machine_id . '-a.conf', text => "title A\n" } ]
	)
);
is(
	$plan->{skipped}[0]{why},
	'no options line, so what it boots with can not be told',
	'entry without options refused'
);
$plan = $plan_of->(
	{ systemd_boot => { timeout => 3, default => 'a.conf' } },
	facts => $sd_facts_for->( efi_vars => { timeout => 10, default => 'a.conf' } )
);
is_deeply(
	[ map { $_->{name} . ': ' . $_->{why} } @{ $plan->{skipped} } ],
	['timeout: set by bootctl set-timeout, an EFI variable which wins over loader.conf'],
	'EFI variable wins'
);
is_deeply( $plan->{steps}, [], 'EFI variable already as wanted' );
$plan = $plan_of->( { systemd_boot => { editor => 'yes' } }, facts => $sd_facts_for->() );
like( $plan->{skipped}[0]{why}, qr/turning it on needs allow_boot_params/, 'editor needs allow_boot_params' );
$plan = $plan_of->( { systemd_boot => { editor => 'yes' }, allow_boot_params => 1 }, facts => $sd_facts_for->() );
is( $plan->{steps}[0]{content}, "timeout 5\neditor yes\n", 'editor with allow_boot_params' );

# applying on the ESP, mode left
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/efi/loader/loader.conf' => "timeout 5\n" } );
	chmod( oct('0600'), $System::InvAndConf::Util::ROOT . '/efi/loader/loader.conf' );
	$plan = $plan_of->( { systemd_boot => { timeout => 2 } }, facts => $sd_facts_for->() );
	my $applied = $M->apply($plan);
	is( $applied->{ok},                          1,             'loader.conf applied' );
	is( fixture_root('/efi/loader/loader.conf'), "timeout 2\n", 'loader.conf edited' );
}

# dry runs and root
$plan = $plan_of->( { grub => { GRUB_TIMEOUT => 3 } }, dry_run => 1, facts => { %{ $facts_for->() }, root => 0 } );
is_deeply(
	[ scalar( @{ $plan->{steps} } ), scalar( @{ $plan->{not_run} } ), $plan->{reboot_needed} ],
	[ 0,                             2,                               1 ],
	'dry run'
);
ok( !eval { $plan_of->( {}, facts => { %{ $facts_for->() }, root => 0 } ); 1 }, 'not root' );

# applying, the file edited for real and mkconfig mocked
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/default/grub' => $grub_text } );
	my @ran;
	local *System::InvAndConf::Steps::run_step
		= sub { push( @ran, join( ' ', @{ $_[0]{command} } ) ); return ( 0, '' ) };
	$plan = $plan_of->( { grub => { GRUB_TIMEOUT => 3 } } );
	my $applied = $M->apply($plan);
	is_deeply( $plan->{steps}[1]{needs}, ['/etc/default/grub'], 'mkconfig needs the edit before it' );
	is( $applied->{ok}, 1, 'applied' );
	like( fixture_root('/etc/default/grub'), qr/^GRUB_TIMEOUT="3"$/m, 'file edited' );
	is_deeply( \@ran, ['update-grub'], 'grub.cfg made again' );

	# changed since the plan was made, so mkconfig is not run
	@ran     = ();
	$plan    = $plan_of->( { grub => { GRUB_TIMEOUT => 4 } } );
	$applied = $M->apply($plan);
	is( $applied->{ok}, 0, 'file changed since the plan' );
	like(
		$applied->{steps}[1]{output},
		qr{not done, as an earlier step of /etc/default/grub failed},
		'mkconfig not run after a failed edit'
	);
	is_deeply( \@ran, [], 'nothing run' );

	# a failed update-grub puts the file back, so the next run tries again
	local $System::InvAndConf::Util::ROOT      = fake_root( { '/etc/default/grub' => $grub_text } );
	local *System::InvAndConf::Steps::run_step = sub { return ( 1, "bad grub.cfg\n" ) };
	$plan    = $plan_of->( { grub => { GRUB_TIMEOUT => 3 } } );
	$applied = $M->apply($plan);
	is( $applied->{ok},                    0,          'update-grub failed' );
	is( fixture_root('/etc/default/grub'), $grub_text, 'and the edit was put back' );
}

# facts
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/etc/default/grub'            => $grub_text,
			'/etc/default/grub.d/init.cfg' => qq{GRUB_CMDLINE_LINUX_DEFAULT="quiet"\n},
			'/boot/grub/grub.cfg'          => '',
			'/boot/loader/entries/a.conf'  => '',
		}
	);
	my %installed = ( 'grub-mkconfig' => 1, grubby => 1 );
	local *System::InvAndConf::Util::find_in_path = sub { return $installed{ $_[0] } ? '/usr/sbin/' . $_[0] : undef };
	local *System::InvAndConf::Util::run_command_status
		= fake_commands( { 'grubby --info=DEFAULT' => qq{index=0\nargs="ro quiet"\n} } );

	my $facts = $M->facts( os => 'linux' );
	is( $facts->{loader},     'grub',     'facts, loader' );
	is( $facts->{grub}{text}, $grub_text, 'facts, the file' );
	is_deeply( $facts->{grub}{mkconfig}, [ 'grub-mkconfig', '-o', '/boot/grub/grub.cfg' ], 'facts, mkconfig' );
	is( $facts->{grub}{dropins}{'/etc/default/grub.d/init.cfg'}{GRUB_CMDLINE_LINUX_DEFAULT},
		'quiet', 'facts, drop-ins' );
	is_deeply( $facts->{grub}{bls}, { args => 'ro quiet' }, 'facts, boot loader spec args' );
}

# facts, systemd-boot
{
	local $System::InvAndConf::Util::ROOT = fake_root(
		{
			'/efi/loader/loader.conf'    => "timeout 5\n",
			'/efi/loader/entries/a.conf' => "title A\noptions root=UUID=x\n",
			'/etc/machine-id'            => "$machine_id\n",
			'/proc/cmdline'              => "root=UUID=x\n",
			'/sys/firmware/efi/efivars/LoaderConfigTimeout-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f' => pack( 'V', 7 )
				. pack( 'v*', map { ord($_) } split( //, "9\0" ) ),
		}
	);
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	my $facts = $M->facts( os => 'linux' );
	is( $facts->{loader}, 'systemd-boot', 'facts, systemd-boot' );
	is_deeply(
		$facts->{systemd_boot},
		{
			esp            => '/efi',
			entries        => [ { path => '/efi/loader/entries/a.conf', text => "title A\noptions root=UUID=x\n" } ],
			uki            => [],
			kernel_cmdline => undef,
			proc_cmdline   => 'root=UUID=x',
			machine_id     => $machine_id,
			loader_conf    => "timeout 5\n",
			efi_vars       => { timeout => 9 },
		},
		'facts, systemd-boot files'
	);
}

done_testing;

# fixture_root
#
# Reads a file from the fake root.
#
# Args...
#   - path :: The path in the root.
#
# Returns its text.
sub fixture_root {
	my ($path) = @_;

	return scalar( File::Slurp::read_file( $System::InvAndConf::Util::ROOT . $path ) );
}
