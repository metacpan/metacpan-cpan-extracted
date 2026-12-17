#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(write_file);
use JSON;
use System::InvAndConf::Util;
use System::InvAndConf::Services::Stale;
use System::InvAndConf::Services::backends::FreeBSD;

my $S = 'System::InvAndConf::Services::Stale';

# parsers
is_deeply(
	$S->can('parse_maps')->(
		"7f00-7f10 r-xp 00000000 08:01 1234 /usr/lib/libssl.so.3 (deleted)\n"
			. "7f10-7f20 r--p 00000000 08:01 1234 /usr/lib/libssl.so.3 (deleted)\n"
			. "7f20-7f30 r--p 00000000 08:01 99 /usr/lib/locale/locale-archive (deleted)\n"
			. "7f30-7f40 r-xp 00000000 00:01 0 /memfd:jit (deleted)\n"
			. "7f40-7f50 r-xp 00000000 08:01 77 /usr/lib/libc.so.6\n"
			. "7f50-7f60 r-xs 00000000 00:05 5 /dev/shm/x (deleted)\n",
		qr/\A\/dev\//
	),
	['/usr/lib/libssl.so.3'],
	'maps, executable deleted files only, less inode 0 and ignored'
);
is_deeply(
	$S->can('parse_cgroup')->("0::/system.slice/nginx.service\n"),
	{ service => 'nginx.service', container => 0 },
	'cgroup v2 unit'
);
is_deeply(
	$S->can('parse_cgroup')->("12:pids:/system.slice/cron.service\n1:name=systemd:/system.slice/cron.service\n"),
	{ service => 'cron.service', container => 0 },
	'cgroup v1 unit'
);
is_deeply(
	$S->can('parse_cgroup')->("0::/machine.slice/systemd-nspawn\@web.service/payload/system.slice/nginx.service\n"),
	{ service => undef, container => 1 },
	'a container\'s'
);
is_deeply(
	$S->can('parse_cgroup')->("0::/user.slice/user-1000.slice/session-3.scope\n"),
	{ service => undef, container => 0 },
	'a login session is not a service'
);
is_deeply( $S->can('parse_cgroup')->("0::/openrc.sshd\n"), { service => 'sshd', container => 0 }, 'OpenRC' );
# procstat --libxo json, -v as pids to their vnode mappings, each
# [ path, executable ], and -b as pids to their binary
my $procstat_vm = sub {
	my (%mappings_of) = @_;
	my %vm;
	foreach my $pid ( keys(%mappings_of) ) {
		my @entries;
		foreach my $mapping ( @{ $mappings_of{$pid} } ) {
			my $exec = $mapping->[1] ? JSON::true : JSON::false;
			push( @entries, { kve_type => 'vnode', kve_protection => { exec => $exec }, kve_path => $mapping->[0] } );
		}
		$vm{$pid} = { process_id => $pid, vm => \@entries };
	}
	return { procstat => { vm => \%vm } };
};
my $procstat_binary = sub {
	my (%binary_of) = @_;
	return {
		procstat => {
			binary => { map { $_ => defined( $binary_of{$_} ) ? { pathname => $binary_of{$_} } : {} } keys(%binary_of) }
		}
	};
};
is_deeply(
	$S->can('parse_procstat_vm')->(
		$procstat_vm->( 812 => [ [ '', 1 ], [ '', 0 ] ], 813 => [ [ '/lib/libc.so.7', 1 ] ], 814 => [ [ '', 0 ] ] )
	),
	{ 812 => 1 },
	'procstat -v, executable vnodes without a path'
);
is_deeply(
	$S->can('parse_procstat_binary')->( $procstat_binary->( 0 => '-', 813 => '/usr/sbin/cron', 830 => undef ) ),
	{ 813 => 1 },
	'procstat -b, only those with a path'
);
is_deeply( $S->can('parse_procstat_vm')->( {} ), {}, 'procstat -v without its tree' );
is( System::InvAndConf::Services::backends::FreeBSD->can('pid_from_status')->("nginx is running as pid 1234.\n"),
	1234, 'pid from onestatus' );

# Linux, from a fake /proc
my $root  = tempdir( CLEANUP => 1 );
my %procs = (
	812 => {
		maps   => "7f00-7f10 r-xp 00000000 08:01 1234 /usr/lib/libssl.so.3 (deleted)\n",
		exe    => '/usr/sbin/nginx',
		cgroup => "0::/system.slice/nginx.service\n",
		comm   => "nginx\n",
		status => "Name:\tnginx\nUid:\t0\t0\t0\t0\n",
	},
	900 => {
		maps   => "",
		exe    => '/usr/bin/vim (deleted)',
		cgroup => "0::/user.slice/user-1000.slice/session-3.scope\n",
		comm   => "vim\n",
		status => "Uid:\t4242424\t0\t0\t0\n",
	},
	901 => {
		maps   => "7f00-7f10 r-xp 00000000 08:01 1 /usr/lib/libz.so.1 (deleted)\n",
		exe    => '/usr/sbin/nginx',
		cgroup => "0::/machine.slice/systemd-nspawn\@web.service/payload\n",
		comm   => "nginx\n",
		status => "Uid:\t0\n",
	},
	950 => {
		maps   => "7f00-7f10 r-xp 00000000 08:01 1 /usr/lib/libc.so.6\n",
		exe    => '/usr/sbin/cron',
		cgroup => "0::/system.slice/cron.service\n",
		comm   => "cron\n",
		status => "Uid:\t0\n",
	},
);
foreach my $pid ( keys(%procs) ) {
	my $dir = $root . '/proc/' . $pid;
	make_path($dir);
	foreach my $file (qw(maps cgroup comm status)) {
		write_file( $dir . '/' . $file, $procs{$pid}{$file} );
	}
	symlink( $procs{$pid}{exe}, $dir . '/exe' ) or die $!;
}
make_path( $root . '/proc/self' );
{
	local $System::InvAndConf::Services::Stale::ROOT = $root;
	is_deeply(
		$S->find( os => 'linux' ),
		[
			{
				pid     => 812,
				command => 'nginx',
				user    => scalar( getpwuid(0) ),
				files   => ['/usr/lib/libssl.so.3'],
				service => 'nginx.service',
				jail    => undef
			},
			{
				pid     => 900,
				command => 'vim',
				user    => 4242424,
				files   => ['/usr/bin/vim'],
				service => undef,
				jail    => undef
			},
		],
		'Linux, a service\'s and a deleted binary, containers left out'
	);
	is_deeply( $S->find( os => 'linux', ignore => ['/usr/lib/*'] )->[0]{pid}, 900, 'ignore globs' );
	local $System::InvAndConf::Services::Stale::ROOT = $root . '/nope';
	is( $S->find( os => 'linux' ), undef, 'no /proc' );
}

# FreeBSD, from commands. 2 is a kernel process, 830's binary was
# deleted, so procstat -b has an empty entry for it, and 840 started after
# procstat ran.
my @ps_rows = (
	# pid, ppid, jail ID, user, command, flags
	[ 1,   0,   0, 'root', 'init',    '10004200' ],
	[ 2,   0,   0, 'root', 'clock',   '10000284' ],
	[ 812, 1,   0, 'root', 'nginx',   '10004000' ],
	[ 813, 812, 0, 'www',  'nginx',   '10004000' ],
	[ 820, 1,   2, 'root', 'php-fpm', '10004000' ],
	[ 830, 1,   0, 'jdoe', 'vim',     '10004000' ],
	[ 840, 1,   0, 'jdoe', 'sh',      '10004000' ],
);
my %answers = (
	'ps --libxo json -axww -o pid -o ppid -o jid -o user -o comm -o flags' => JSON->new->encode(
		{
			'process-information' => {
				process => [
					map {
						my %row;
						@row{qw(pid ppid jail-id user command flags)} = @{$_};
						\%row
					} @ps_rows
				]
			}
		}
	),
	'procstat --libxo json -h -a -v' => JSON->new->encode(
		$procstat_vm->(
			1   => [ [ '/sbin/init',            1 ] ],
			812 => [ [ '/usr/local/sbin/nginx', 1 ] ],
			813 => [ [ '',                      1 ] ],
			820 => [ [ '',                      1 ] ],
			830 => [ [ '/lib/libc.so.7',        1 ] ],
		)
	),
	'procstat --libxo json -h -a -b' => JSON->new->encode(
		$procstat_binary->(
			1   => '/sbin/init',
			2   => '-',
			812 => '/usr/local/sbin/nginx',
			813 => '/usr/local/sbin/nginx',
			820 => '/jails/www/usr/local/sbin/php-fpm',
			830 => undef,
		)
	),
	'jls --libxo json jid name path' => JSON->new->encode(
		{ 'jail-information' => { jail => [ { jid => '2', name => 'www', path => '/jails/www' } ] } }
	),
);
{
	no warnings 'redefine';
	*System::InvAndConf::Util::run_command_status = sub {
		my $answer = $answers{ join( ' ', @_ ) };
		return defined($answer) ? ( $answer, 0 ) : ( undef, -1 );
	};
}
is_deeply(
	$S->find(
		os       => 'freebsd',
		services =>
			[ { name => 'nginx', pid => 812, jail => undef }, { name => 'php-fpm', pid => 820, jail => 'www' } ]
	),
	[
		{
			pid     => 813,
			command => 'nginx',
			user    => 'www',
			files   => ['(deleted library)'],
			service => 'nginx',
			jail    => undef
		},
		{
			pid     => 820,
			command => 'php-fpm',
			user    => 'root',
			files   => ['(deleted library)'],
			service => 'php-fpm',
			jail    => 'www'
		},
		{
			pid     => 830,
			command => 'vim',
			user    => 'jdoe',
			files   => ['(deleted binary)'],
			service => undef,
			jail    => undef
		},
	],
	'FreeBSD, services by their parents, jails by name, kernel and new processes left out'
);
$answers{'procstat --libxo json -h -a -b'} = '{"procstat": {}}';
is( $S->find( os => 'freebsd' ), undef, 'procstat -b without its tree, not all taken as deleted' );
delete( $answers{'procstat --libxo json -h -a -v'} );
is( $S->find( os => 'freebsd' ), undef, 'procstat failing' );
is( $S->find( os => 'netbsd' ),  undef, 'another OS' );

# as a late part of the services area, marking the services of the host
# and its jails
{
	require System::InvAndConf::Services;
	my $report = sub {
		return {
			services => {
				rows => [
					{ name => 'sshd',  pid => 812 },
					{ name => 'nginx', pid => 900 },
					{ name => 'cron',  pid => undef }
				]
			},
			oslvm => {
				'jail/www' =>
					{ services => { rows => [ { name => 'nginx', pid => 2204 } ] }, skipped => [], errors => {} },
				'nspawn/shell' =>
					{ services => { rows => [ { name => 'sshd', pid => 31 } ] }, skipped => [], errors => {} },
				'jail/db' => { skipped => ['services'], errors => {} },
			},
			skipped => [],
			errors  => {},
		};
	}; ## end $report = sub
	is_deeply(
		[
			map { ( $_->{jail} // 'host' ) . ' ' . $_->{row}{name} }
				@{ System::InvAndConf::Services::rows_in( $report->() ) }
		],
		[ 'host sshd', 'host nginx', 'host cron', 'www nginx' ],
		'rows_in, the services of the host and of its jails, not of other OSLVMs'
	);

	my %asked;
	no warnings qw(redefine once);
	local *System::InvAndConf::Services::Stale::find = sub {
		my ( $class, %opts ) = @_;
		%asked = %opts;
		return [
			{
				pid     => 900,
				command => 'nginx',
				user    => 'www',
				files   => [ '/lib/libssl.so', '/lib/libc.so' ],
				service => 'nginx',
				jail    => undef
			},
			{
				pid     => 901,
				command => 'nginx',
				user    => 'www',
				files   => ['/lib/libz.so'],
				service => 'nginx',
				jail    => undef
			},
			{
				pid     => 2204,
				command => 'nginx',
				user    => 'www',
				files   => ['/lib/libssl.so'],
				service => 'nginx',
				jail    => 'www'
			},
			{
				pid     => 4000,
				command => 'vi',
				user    => 'jdoe',
				files   => ['/lib/libc.so'],
				service => undef,
				jail    => undef
			},
		];
	}; ## end *System::InvAndConf::Services::Stale::find = sub
	my $collected = $report->();
	my $stale     = System::InvAndConf::Services::Stale->inventory(
		collected => $collected,
		ignore    => ['/tmp/*'],
		os        => 'freebsd'
	);
	is_deeply(
		$asked{services},
		[
			{ name => 'sshd',  pid => 812,   jail => undef },
			{ name => 'nginx', pid => 900,   jail => undef },
			{ name => 'cron',  pid => undef, jail => undef },
			{ name => 'nginx', pid => 2204,  jail => 'www' },
		],
		'find given the services of the host and its jails, with their pids'
	);
	is_deeply( [ @asked{qw(ignore os)} ], [ ['/tmp/*'], 'freebsd' ], 'and ignore and os' );
	is_deeply(
		$stale->[2],
		{
			pid      => 2204,
			command  => 'nginx',
			username => 'www',
			files    => '/lib/libssl.so',
			service  => 'nginx',
			oslvm    => 'jail/www'
		},
		'a stale process as a row, one in a jail saying which'
	);
	is_deeply( [ map { $_->{pid} } @{$stale} ], [ 900, 901, 2204, 4000 ], 'every one of them, a service\'s or not' );
	is( $stale->[0]{files}, '/lib/libssl.so,/lib/libc.so', 'its files comma separated' );
	is_deeply(
		[ map { [ @{$_}{qw(name stale stale_files)} ] } @{ $collected->{services}{rows} } ],
		[ [ 'sshd', 0, undef ], [ 'nginx', 1, '/lib/libc.so,/lib/libssl.so,/lib/libz.so' ], [ 'cron', 0, undef ] ],
		'the host\'s services marked, the files of all their processes, sorted'
	);
	is_deeply(
		[ @{ $collected->{oslvm}{'jail/www'}{services}{rows}[0] }{qw(stale stale_files)} ],
		[ 1, '/lib/libssl.so' ],
		'a jail\'s services marked by its own processes'
	);
	ok( !exists( $collected->{oslvm}{'nspawn/shell'}{services}{rows}[0]{stale} ),
		'those of other OSLVMs left without' );

	local *System::InvAndConf::Services::Stale::find = sub { return undef };
	$collected = $report->();
	is( System::InvAndConf::Services::Stale->inventory( collected => $collected ), undef, 'not told, so skipped' );
	ok( !exists( $collected->{services}{rows}[0]{stale} ), 'and the services left as they were' );
	local *System::InvAndConf::Services::Stale::find = sub { die("procstat failed\n") };
	is( System::InvAndConf::Services::Stale->inventory( collected => $report->() ), undef, 'nor if it dies' );
	is( System::InvAndConf::Services::Stale->inventory( collected => { skipped => ['services'], errors => {} } ),
		undef, 'nor without the host\'s services' );

	is_deeply(
		[
			map { System::InvAndConf::Services->oslvm_options($_) } (
				{ kind => 'jail',   name => 'www',   running => 1 },
				{ kind => 'nspawn', name => 'shell', running => 1 },
				{ kind => 'jail',   name => 'old',   running => 0 },
				{ kind => 'docker', name => 'redis', running => 1 },
			)
		],
		[ { target => { jail => 'www' } }, { target => { machine => 'shell' } }, undef, undef ],
		'services reached in running jails and nspawn containers'
	);
}

done_testing();
