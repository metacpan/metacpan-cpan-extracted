#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use JSON;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Util;
use System::InvAndConf::Packages::Inventory::Owners;
use System::InvAndConf::Packages::Inventory::Owners::backends::FreeBSD;
use System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Alpine;
use System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Arch;
use System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL;
use System::InvAndConf::Packages::Processes;

my $O = 'System::InvAndConf::Packages::Inventory::Owners';
my $B = 'System::InvAndConf::Packages::Inventory::Owners::backends';
my $P = 'System::InvAndConf::Packages::Processes';

# merged /usr
is_deeply(
	[ $O->can('alternates')->('/usr/lib/x86_64-linux-gnu/libc.so.6') ],
	['/lib/x86_64-linux-gnu/libc.so.6'],
	'usr to root'
);
is_deeply( [ $O->can('alternates')->('/sbin/sshd') ],       ['/usr/sbin/sshd'], 'root to usr' );
is_deeply( [ $O->can('alternates')->('/usr/lib64/ld.so') ], ['/lib64/ld.so'],   'lib64 before lib' );
is_deeply( [ $O->can('alternates')->('/opt/x') ],           [],                 'none' );

my @asked;
my $owners = $O->can('lookup')->(
	[ '/usr/lib/libc.so.6', '/usr/sbin/nginx', '/opt/x', '/usr/sbin/nginx' ],
	sub {
		my ($batch) = @_;
		push( @asked, [ @{$batch} ] );
		my %known = ( '/usr/sbin/nginx' => 'nginx', '/lib/libc.so.6' => 'libc6' );
		return { map { $_ => $known{$_} } grep { $known{$_} } @{$batch} };
	}
);
is_deeply( $owners, { '/usr/lib/libc.so.6' => 'libc6', '/usr/sbin/nginx' => 'nginx' }, 'found, one by its other name' );
is_deeply(
	\@asked,
	[ [ '/opt/x', '/usr/lib/libc.so.6', '/usr/sbin/nginx' ], ['/lib/libc.so.6'] ],
	'deduped, then the other names of those not found'
);
{
	local $System::InvAndConf::Packages::Inventory::Owners::MAX_BATCH_BYTES = 12;
	@asked = ();
	$O->can('lookup')->( [ '/a/aaaa', '/b/bbbb', '/c/cccc' ], sub { push( @asked, scalar( @{ $_[0] } ) ); return {} } );
	is_deeply( \@asked, [ 1, 1, 1 ], 'batched by bytes' );
}
is( $O->can('lookup')->( ['/x'], sub { return undef } ), undef, 'a failed batch fails it all' );

# parsers
is_deeply(
	System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Debian::parse_dpkg_search(
			  "libssl3t64:amd64: /usr/lib/x86_64-linux-gnu/libssl.so.3\n"
			. "libc6:amd64, libc6:i386: /usr/share/doc/libc6\n"
			. "openssh-server: /usr/sbin/sshd\n"
			. "diversion by dash from: /bin/sh\n"
			. "diversion by dash to: /bin/sh.distrib\n"
			. "local diversion from: /usr/bin/tool\n"
			. "local diversion to: /usr/bin/tool.distrib\n"
	),
	{
		'/usr/lib/x86_64-linux-gnu/libssl.so.3' => 'libssl3t64',
		'/usr/share/doc/libc6'                  => 'libc6',
		'/usr/sbin/sshd'                        => 'openssh-server',
	},
	'dpkg-query -S, archs and second owners dropped, diversions skipped'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL::parse_rpm_files(
		"/usr/sbin/nginx\tnginx\n/usr/share/nginx\tnginx\nfile /opt/x is not owned by any package\n"),
	{ '/usr/sbin/nginx' => 'nginx', '/usr/share/nginx' => 'nginx' },
	'rpm file lists'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Arch::parse_owned_by(
		"/proc/9/root/usr/bin/nginx is owned by nginx 1.26.2-1\nerror: No package owns /x\n",
		'/proc/9/root'
	),
	{ '/usr/bin/nginx' => 'nginx' },
	'pacman, root taken off'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Alpine::parse_owned_by(
		"/usr/sbin/nginx is owned by nginx-1.26.2-r0\n/lib/libssl.so.3 is owned by libssl3-3.3.2-r1\n", ''
	),
	{ '/usr/sbin/nginx' => 'nginx', '/lib/libssl.so.3' => 'libssl3' },
	'apk, versions taken off'
);
is_deeply(
	System::InvAndConf::Packages::Inventory::Owners::backends::FreeBSD::parse_pkg_which(
		"/usr/local/sbin/nginx was installed by package nginx-1.26.2_1,3\n/bin/sh was not found in the database\n"),
	{ '/usr/local/sbin/nginx' => 'nginx' },
	'pkg which'
);

# collecting, with the commands faked
{
	no warnings qw(redefine once);
	my @ran;
	my %outputs;
	local *System::InvAndConf::Util::run_command_status = sub {
		push( @ran, join( ' ', @_ ) );
		my $found = $outputs{ $_[0] };
		return ( $found->[0], $found->[1] ) if defined($found);
		return ( undef,       -1 );
	};

	%outputs = ( 'dpkg-query' => [ "nginx: /usr/sbin/nginx\n", 1 ] );
	is_deeply(
		$O->collect( paths => [ '/usr/sbin/nginx', '/opt/*' ], family => 'debian', os => 'linux' ),
		{ '/usr/sbin/nginx' => 'nginx' },
		'Debian, not found is exit 1'
	);
	is( $ran[0], 'dpkg-query -S /usr/sbin/nginx', 'globs left out' );
	@ran = ();
	$O->collect(
		paths  => ['/usr/sbin/nginx'],
		family => 'debian',
		os     => 'linux',
		target => { root => '/proc/9/root' }
	);
	is( $ran[0], 'dpkg-query --admindir=/proc/9/root/var/lib/dpkg -S /usr/sbin/nginx', 'under a root' );
	$outputs{'dpkg-query'} = [ '', 2 ];
	is( $O->collect( paths => ['/usr/sbin/nginx'], family => 'debian', os => 'linux' ), undef, 'Debian failing' );

	@ran     = ();
	%outputs = ( rpm => [ "/usr/sbin/nginx\tnginx\n/usr/share/nginx/html\tnginx\n", 1 ] );
	is_deeply(
		$O->collect( paths => [ '/usr/sbin/nginx', '/usr/lib64/gone.so' ], family => 'rhel', os => 'linux' ),
		{ '/usr/sbin/nginx' => 'nginx' },
		'RHEL, only what was asked'
	);
	like( $ran[0], qr/\Arpm -qf --qf \S+ \/usr\/lib64\/gone\.so \/usr\/sbin\/nginx\z/, 'rpm run' );
	is_deeply(
		$O->collect( paths => ['/usr/sbin/nginx'], family => 'suse', os => 'linux' ),
		{ '/usr/sbin/nginx' => 'nginx' },
		'SUSE is rpm too'
	);

	@ran     = ();
	%outputs = ( pacman => [ "/proc/9/root/usr/bin/nginx is owned by nginx 1.26.2-1\n", 1 ] );
	is_deeply(
		$O->collect(
			paths  => ['/usr/bin/nginx'],
			family => 'arch',
			os     => 'linux',
			target => { root => '/proc/9/root' }
		),
		{ '/usr/bin/nginx' => 'nginx' },
		'Arch under a root'
	);
	is(
		$ran[0],
		'pacman --root /proc/9/root --dbpath /proc/9/root/var/lib/pacman -Qo /proc/9/root/usr/bin/nginx',
		'pacman given the paths under the root'
	);

	%outputs = ( apk => [ "/usr/sbin/nginx is owned by nginx-1.26.2-r0\n", 0 ] );
	is_deeply( $O->collect( paths => ['/usr/sbin/nginx'], family => 'alpine', os => 'linux' ),
		{ '/usr/sbin/nginx' => 'nginx' }, 'Alpine' );

	@ran     = ();
	%outputs = ( pkg => [ "/usr/local/sbin/nginx was installed by package nginx-1.26.2_1,3\n", 0 ] );
	is_deeply(
		$O->collect( paths => ['/usr/local/sbin/nginx'], os => 'freebsd', target => { jail => 'www' } ),
		{ '/usr/local/sbin/nginx' => 'nginx' },
		'FreeBSD jail'
	);
	is( $ran[0], 'pkg -j www which /usr/local/sbin/nginx', 'pkg -j' );

	is( $O->collect( paths => ['/usr/bin/x'], family => 'gentoo', os => 'linux' ), undef, 'Gentoo can not tell' );
	is_deeply( $O->collect( paths => [], family => 'debian', os => 'linux' ), {}, 'nothing asked' );
}

# processes, Linux, from a fake /proc
is_deeply(
	$P->can('parse_maps')->(
			  "5600-5700 r-xp 00000000 08:01 11 /usr/sbin/nginx\n"
			. "7f00-7f10 r-xp 00000000 08:01 12 /usr/lib/libssl.so.3 (deleted)\n"
			. "7f10-7f20 r--p 00000000 08:01 13 /usr/lib/locale/C.utf8\n"
			. "7f20-7f30 r-xp 00000000 00:00 0 [vdso]\n"
			. "7f30-7f40 r-xp 00000000 00:05 0 /memfd:x\n"
	),
	[ '/usr/lib/libssl.so.3', '/usr/sbin/nginx' ],
	'executable file mappings, deleted kept by name'
);
is( $P->can('service_of_cgroup')->("0::/system.slice/nginx.service\n"), 'nginx.service', 'systemd service' );
is( $P->can('service_of_cgroup')->("0::/machine.slice/libpod-x.scope/system.slice/nginx.service\n"),
	'nginx.service', 'a container\'s own' );
is( $P->can('service_of_cgroup')->("0::/user.slice/user-1000.slice/session-1.scope\n"), undef, 'a user session' );

my $root = tempdir( CLEANUP => 1 );
make_path( "$root/proc/self/ns", "$root/proc/812/ns", "$root/proc/4242/ns", "$root/proc/2" );
symlink( 'mnt:[1]',                   "$root/proc/self/ns/mnt" );
symlink( 'mnt:[1]',                   "$root/proc/812/ns/mnt" );
symlink( 'mnt:[9]',                   "$root/proc/4242/ns/mnt" );
symlink( '/usr/sbin/sshd',            "$root/proc/812/exe" );
symlink( '/usr/sbin/nginx (deleted)', "$root/proc/4242/exe" );
write_file( "$root/proc/812/maps",    "7f00-7f10 r-xp 00000000 08:01 12 /usr/lib/libc.so.6\n" );
write_file( "$root/proc/4242/maps",   "7f00-7f10 r-xp 00000000 08:01 14 /usr/lib/libssl.so.3\n" );
write_file( "$root/proc/812/comm",    "sshd\n" );
write_file( "$root/proc/4242/comm",   "nginx\n" );
write_file( "$root/proc/812/cgroup",  "0::/system.slice/ssh.service\n" );
write_file( "$root/proc/4242/cgroup", "0::/machine.slice/x.scope/system.slice/nginx.service\n" );
write_file( "$root/proc/2/comm",      "kthreadd\n" );
{
	no warnings qw(redefine once);
	local $System::InvAndConf::Util::ROOT = $root;
	my @collected;
	local *System::InvAndConf::Packages::Inventory::Owners::collect = sub {
		my ( $class, %opts ) = @_;
		push( @collected, \%opts );
		my %known = (
			'/usr/sbin/sshd'       => 'openssh-server',
			'/usr/lib/libc.so.6'   => 'libc6',
			'/usr/sbin/nginx'      => 'nginx',
			'/usr/lib/libssl.so.3' => 'libssl3',
		);
		return { map { $_ => $known{$_} } grep { $known{$_} } @{ $opts{paths} } };
	}; ## end *System::InvAndConf::Packages::Inventory::Owners::collect = sub

	is_deeply(
		$P->can('packages')->( pids => [ 812, 4242, 5555 ], os => 'linux' ),
		{ 812 => [ 'libc6', 'openssh-server' ], 4242 => [ 'libssl3', 'nginx' ] },
		'each pid\'s packages, the one gone left out'
	);
	is_deeply(
		[ map { $_->{target} } @collected ],
		[ {}, { root => '/proc/4242/root' } ],
		'another mount namespace looked up under its root'
	);
	is_deeply(
		$P->can('packages')->( pids => [812], os => 'linux', libraries => 0 ),
		{ 812 => ['openssh-server'] },
		'binary only'
	);

	my $processes = $P->can('processes')->( os => 'linux' );
	is_deeply(
		$processes,
		[
			{
				pid        => 812,
				command    => 'sshd',
				service    => 'ssh.service',
				mnt_ns     => 'mnt:[1]',
				other_root => 0,
				jail       => undef
			},
			{
				pid        => 4242,
				command    => 'nginx',
				service    => 'nginx.service',
				mnt_ns     => 'mnt:[9]',
				other_root => 1,
				jail       => undef
			},
		],
		'processes, the kernel thread left out'
	);
	is_deeply(
		$P->can('running')->( processes => [ $processes->[0] ], os => 'linux' ),
		[
			{ package => 'libc6',          commands => ['sshd'], services => ['ssh.service'] },
			{ package => 'openssh-server', commands => ['sshd'], services => ['ssh.service'] },
		],
		'running'
	);
}

# processes, FreeBSD, with the commands faked
my $exec_vnode = sub {
	my ( $path, $exec ) = @_;
	return { kve_type => 'vnode', kve_protection => { exec => $exec ? JSON::true : JSON::false }, kve_path => $path };
};
is_deeply(
	$P->can('parse_procstat_binaries')->(
		{
			procstat => {
				binary => { 812 => { pathname => '/usr/local/sbin/nginx' }, 813 => { pathname => '-' }, 830 => {} }
			}
		}
	),
	{ 812 => '/usr/local/sbin/nginx' },
	'procstat -b, kernel and deleted left out'
);
is_deeply(
	$P->can('parse_procstat_mappings')->(
		{
			procstat => {
				vm => {
					812 => {
						vm => [
							$exec_vnode->( '/lib/libc.so.7',      1 ),
							$exec_vnode->( '/lib/libc.so.7.data', 0 ),
							$exec_vnode->( '',                    1 ),
							{ kve_type => 'default', kve_protection => { exec => JSON::true }, kve_path => '' },
						]
					},
					813 => { vm => [] },
				}
			}
		}
	),
	{ 812 => ['/lib/libc.so.7'] },
	'procstat -v'
);
is_deeply( $P->can('parse_procstat_binaries')->(undef), {}, 'procstat -b failing' );
{
	no warnings qw(redefine once);
	# pid, ppid, jail ID, command
	my @ps_rows = (
		[ 0,    0,   0, 'kernel' ],
		[ 1,    0,   0, 'init' ],
		[ 12,   0,   0, 'audit' ],
		[ 812,  1,   0, 'nginx' ],
		[ 813,  812, 0, 'nginx' ],
		[ 3000, 1,   3, 'httpd' ],
	);
	my $ps_json = sub {
		my (@keys) = @_;
		my @processes;
		foreach my $row (@ps_rows) {
			my %all = ( pid => $row->[0], ppid => $row->[1], 'jail-id' => $row->[2], command => $row->[3] );
			push( @processes, { map { $_ => $all{$_} } @keys } );
		}
		return JSON->new->encode( { 'process-information' => { process => \@processes } } );
	};
	my %commands = (
		'ps --libxo json -axww -o pid -o jid'                 => $ps_json->( 'pid', 'jail-id' ),
		'ps --libxo json -axww -o pid -o ppid -o jid -o comm' => $ps_json->( 'pid', 'ppid', 'jail-id', 'command' ),
		'jls --libxo json jid name path'                      => JSON->new->encode(
			{ 'jail-information' => { jail => [ { jid => '3', name => 'www', path => '/jails/www' } ] } }
		),
		# 900 was not asked for
		'procstat --libxo json -h -a -b' => JSON->new->encode(
			{
				procstat => {
					binary => {
						812  => { pathname => '/usr/local/sbin/nginx' },
						900  => { pathname => '/bin/sh' },
						3000 => { pathname => '/jails/www/usr/local/sbin/httpd' },
					}
				}
			}
		),
		'procstat --libxo json -h -a -v' => JSON->new->encode(
			{ procstat => { vm => { 812 => { vm => [ $exec_vnode->( '/lib/libc.so.7', 1 ) ] } } } }
		),
	);
	local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
	my @collected;
	local *System::InvAndConf::Packages::Inventory::Owners::collect = sub {
		my ( $class, %opts ) = @_;
		push( @collected, \%opts );
		my %known = ( '/usr/local/sbin/nginx' => 'nginx', '/usr/local/sbin/httpd' => 'apache24' );
		return { map { $_ => $known{$_} } grep { $known{$_} } @{ $opts{paths} } };
	};

	is_deeply(
		$P->can('packages')->( pids => [ 812, 3000 ], os => 'freebsd' ),
		{ 812 => ['nginx'], 3000 => ['apache24'] },
		'FreeBSD, base libc has no package'
	);
	is_deeply(
		[ map { [ $_->{target}, [ sort( @{ $_->{paths} } ) ] ] } @collected ],
		[ [ {}, [ '/lib/libc.so.7', '/usr/local/sbin/nginx' ] ], [ { jail => 'www' }, ['/usr/local/sbin/httpd'] ] ],
		'the jail\'s path taken off, looked up in it'
	);
	is_deeply(
		[
			map { [ $_->{pid}, $_->{service}, $_->{jail} ] }
				@{ $P->can('processes')->( os => 'freebsd', services => [ { name => 'nginx', pid => 812 } ] ) }
		],
		[ [ 1, undef, undef ], [ 812, 'nginx', undef ], [ 813, 'nginx', undef ], [ 3000, undef, 'www' ] ],
		'FreeBSD processes, kernel ones left out, services up the parents'
	);
}

is( $P->can('processes')->( os => 'netbsd' ), undef, 'other OSes' );
is_deeply( $P->can('packages')->( pids => [1], os => 'netbsd' ), {}, 'other OSes give nothing' );

# a service with PrivateTmp, its own mount namespace on the host's root
{
	no warnings qw(redefine once);
	my $private = tempdir( CLEANUP => 1 );
	make_path( "$private/proc/self/ns", "$private/proc/777/ns" );
	symlink( 'mnt:[1]',           "$private/proc/self/ns/mnt" );
	symlink( 'mnt:[5]',           "$private/proc/777/ns/mnt" );
	symlink( '/usr/sbin/chronyd', "$private/proc/777/exe" );
	symlink( '/',                 "$private/proc/777/root" );
	write_file( "$private/proc/777/comm", "chronyd\n" );
	local $System::InvAndConf::Util::ROOT = $private;
	my @targets;
	local *System::InvAndConf::Packages::Inventory::Owners::collect = sub {
		my ( $class, %opts ) = @_;
		push( @targets, $opts{target} );
		return {};
	};
	is( $P->can('processes')->( os => 'linux' )->[0]{other_root}, 0, 'PrivateTmp is still the host' );
	$P->can('packages')->( pids => [777], os => 'linux', libraries => 0 );
	is_deeply( \@targets, [ {} ], 'its files looked up as the host\'s' );
}

done_testing;
