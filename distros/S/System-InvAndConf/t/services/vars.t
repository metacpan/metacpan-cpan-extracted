#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use System::InvAndConf::Util;
use System::InvAndConf::Services;
use System::InvAndConf::Services::Vars;
use System::InvAndConf::Services::backends::FreeBSD;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::InvAndConf::Services::backends::Linux::OpenRC;

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

my $S = 'System::InvAndConf::Services';
my $V = 'System::InvAndConf::Services::Vars';

# helpers
ok( $V->can('valid_var_name')->('nginx_flags'),                       'var name' );
ok( !$V->can('valid_var_name')->('1x'),                               'no leading digit' );
ok( !$V->can('valid_var_name')->('a-b'),                              'no dash' );
ok( $V->can('valid_var_value')->('-c /usr/local/etc/nginx/alt.conf'), 'value' );
ok( !$V->can('valid_var_value')->($_), 'refused value ' . $_ ) foreach ( '$(reboot)', 'a"b', "a\nb", 'a\\b', 'a`b`' );

is_deeply(
	$V->can('parse_shell_vars')->("# opts\nexport NGINX_OPTS='-q'\nDAEMON_ARGS=\"\"\nPLAIN=1\nnot a var\n"),
	{ NGINX_OPTS => '-q', DAEMON_ARGS => '', PLAIN => '1' },
	'parse_shell_vars'
);
is(
	$V->can('set_shell_vars')->( "# opts\nexport A=\"1\"\nB=2\nA=3\nC=4\n", { A => 'x', D => 'y' }, ['C'] ),
	"# opts\nexport A=\"x\"\nB=2\nD=\"y\"\n",
	'set_shell_vars keeps comments and export, drops repeats, appends new'
);
is( $V->can('set_shell_vars')->( '', {}, [] ), '', 'nothing left is empty' );
is_deeply(
	$V->can('parse_dropin')->( $V->can('dropin_content')->( { B => '2', A => '-q x' } ) ),
	{ A => '-q x', B => '2' },
	'drop-in round trip'
);
is( $V->can('dropin_content')->( {} ), '', 'no vars, no drop-in' );
is(
	$V->can('dropin_content')->( { P => '50%h' } ),
	"# Managed by DangerNoodle, changes here are overwritten.\n[Service]\nEnvironment=\"P=50%%h\"\n",
	'a % doubled, not a specifier'
);
is_deeply(
	$V->can('parse_dropin')->( $V->can('dropin_content')->( { P => '50%h' } ) ),
	{ P => '50%h' },
	'and read back as one'
);

is_deeply( [ System::InvAndConf::Steps::file_step( path => '/x', current => "a\n", content => "a\n" ) ],
	[], 'unchanged file' );
is( ( System::InvAndConf::Steps::file_step( path => '/x', current => undef, content => "a\n" ) )[0]{name},
	'write', 'new file' );
is(
	(
		System::InvAndConf::Steps::file_step(
			path         => '/x',
			current      => "a\n",
			content      => '',
			delete_empty => 1
		)
	)[0]{name},
	'delete',
	'emptied drop-in'
);
is_deeply(
	[
		System::InvAndConf::Steps::file_step(
			path         => '/x',
			current      => undef,
			content      => '',
			delete_empty => 1
		)
	],
	[],
	'nothing to delete'
);

my $root = tempdir( CLEANUP => 1 );
my ( $exit, $output )
	= System::InvAndConf::Steps::apply_file_step( { name => 'write', path => "$root/a/b.conf", content => "x\n" } );
is( $exit,                       0,     'written, dir made' );
is( read_file("$root/a/b.conf"), "x\n", 'contents' );
( $exit, $output ) = System::InvAndConf::Steps::apply_file_step(
	{
		name     => 'edit',
		path     => "$root/a/b.conf",
		original => "y\n",
		content  => "z\n"
	}
);
is( $exit, 1, 'edit refused when changed' );
like( $output, qr/changed since the plan was made/, 'saying why' );
( $exit, $output ) = System::InvAndConf::Steps::apply_file_step(
	{
		name     => 'edit',
		path     => "$root/a/b.conf",
		original => "x\n",
		content  => "z\n"
	}
);
is( read_file("$root/a/b.conf"), "z\n", 'edited' );
( $exit, $output ) = System::InvAndConf::Steps::apply_file_step( { name => 'delete', path => "$root/a/b.conf" } );
ok( !-e "$root/a/b.conf", 'deleted' );
like(
	System::InvAndConf::Steps::describe_step(
		{
			name     => 'edit',
			path     => '/x',
			original => "A=1\nB=2\n",
			content  => "A=1\nB=3\n"
		}
	),
	qr/\Aedit \/x\n-B=2\n\+B=3\n\z/,
	'edit described as a diff'
);

# FreeBSD, via sysrc
my $F = 'System::InvAndConf::Services::backends::FreeBSD';
is( $F->var_prefix('php-fpm'), 'php_fpm_', 'prefix' );
is_deeply(
	$F->can('parse_sysrc')->("sshd_enable=\"YES\"\nhostname='web-01'\nkld_list=\"\"\n"),
	{ sshd_enable => 'YES', hostname => 'web-01', kld_list => '' },
	'parse_sysrc'
);
my %status = (
	nginx => { exists => 1, enabled => 1, running => 1 },
	sshd  => { exists => 1, enabled => 1, running => 1 },
	gone  => { exists => 0 },
);
my @ran;
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return "nginx_enable=\"YES\"\nnginx_flags=\"-q\"\nhostname=\"web-01\"\n";
	};
	my $freebsd = sub {
		my (%opts) = @_;
		return $S->plan(
			os    => 'freebsd',
			facts => { init => 'FreeBSD', root => 1, services => \%status },
			%opts
		);
	};
	my $plan = $freebsd->(
		action   => 'set',
		services => ['nginx'],
		vars     => {
			nginx_flags  => '-c /usr/local/etc/nginx/alt.conf',
			nginx_enable => 'YES'
		},
		then   => 'restart',
		target => { jail => 'www' },
	);
	is( ( grep { /\Asysrc / } @ran )[0], 'sysrc -j www -a -e', 'vars read via sysrc -j' );
	is_deeply( $plan->{vars}{set}, { nginx_flags => '-c /usr/local/etc/nginx/alt.conf' }, 'only what differs' );
	is_deeply(
		[ map { $_->{command} } @{ $plan->{steps} } ],
		[
			[ 'sysrc',   '-j', 'www', 'nginx_flags=-c /usr/local/etc/nginx/alt.conf' ],
			[ 'service', '-j', 'www', 'nginx', 'onerestart' ],
		],
		'sysrc then restart'
	);
	is( $plan->{steps}[1]{name}, 'restart', 'restart step named' );
	is( $S->changes( $plan, undef, { nginx_flags => '-c /usr/local/etc/nginx/alt.conf' } ),
		"set nginx_flags=\"-c /usr/local/etc/nginx/alt.conf\" for nginx\nrestarted nginx\n", 'changes' );
	is(
		$S->changes( $plan, undef, { nginx_flags => '-q' } ),
		"set nginx_flags=\"-c /usr/local/etc/nginx/alt.conf\" for nginx, but it is \"-q\"\nrestarted nginx\n",
		'changes when it did not take'
	);

	my $unset = $freebsd->(
		action   => 'unset',
		services => ['nginx'],
		vars     => [ 'nginx_flags', 'nginx_nope' ]
	);
	is_deeply( $unset->{steps}[0]{command}, [ 'sysrc', '-x', 'nginx_flags' ], 'unset only what is set' );
	is(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			vars     => { nginx_enable => 'YES' }
		)->{skipped}[0]{why},
		'already set',
		'already set'
	);
	is(
		$freebsd->(
			action   => 'unset',
			services => ['nginx'],
			vars     => ['nginx_nope']
		)->{skipped}[0]{why},
		'not set',
		'not set'
	);
	is(
		$freebsd->(
			action   => 'set',
			services => ['gone'],
			vars     => { gone_enable => 'YES' }
		)->{skipped}[0]{why},
		'not found',
		'service not found'
	);

	my $error = sub {
		my $failed = '';
		if ( !eval { $freebsd->(@_); 1 } ) {
			$failed = $EVAL_ERROR;
		}
		return $failed;
	};
	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			vars     => { hostname => 'x' }
		),
		qr/does not start with nginx_, setting other vars needs any_var/,
		'prefix enforced'
	);
	is(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			vars     => { hostname => 'web-02' },
			any_var  => 1
		)->{steps}[0]{command}[1],
		'hostname=web-02',
		'any_var'
	);
	like(
		$error->(
			action   => 'set',
			services => ['sshd'],
			vars     => { sshd_flags => '-4' }
		),
		qr/needs force/,
		'sshd needs force'
	);
	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			vars     => { nginx_flags => '$(reboot)' }
		),
		qr/is not valid/,
		'bad value'
	);
	like(
		$error->(
			action   => 'set',
			services => [ 'nginx', 'sshd' ],
			vars     => { a => 1 }
		),
		qr/takes one service/,
		'one service'
	);
	like( $error->( action => 'set', services => ['nginx'], vars => [] ), qr/needs a hash ref/, 'set needs a hash' );
	like(
		$error->( action => 'unset', services => ['nginx'], vars => {} ),
		qr/needs an array ref/,
		'unset needs an array'
	);
	like(
		$error->( action => 'start', services => ['nginx'], then => 'restart' ),
		qr/only for set and unset/,
		'then only for vars'
	);
	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			vars     => { nginx_flags => 'x' },
			then     => 'stop'
		),
		qr/restart or reload/,
		'then values'
	);

	my $dry = $freebsd->(
		action   => 'set',
		services => ['nginx'],
		vars     => { nginx_flags => '-v' },
		dry_run  => 1
	);
	is_deeply( $dry->{steps}, [], 'dry run runs nothing' );
	is( $S->changes($dry), "would have set nginx_flags=\"-v\" for nginx\n", 'dry run changes' );

	my $vars = $S->vars( os => 'freebsd', service => 'nginx' );
	is_deeply( $vars, { nginx_enable => 'YES', nginx_flags => '-q' }, 'vars of the service' );
	is( $S->vars( os => 'freebsd', service => 'nginx', any_var => 1 )->{hostname}, 'web-01', 'vars, all' );

	# appending and removing words
	my $append = $freebsd->(
		action   => 'set',
		services => ['nginx'],
		append   => { nginx_flags => '-g  x -q' }
	);
	is_deeply( $append->{vars}{set},         { nginx_flags => '-q -g x' },     'new words added at the end' );
	is_deeply( $append->{vars}{appended},    { nginx_flags => [ '-g', 'x' ] }, 'only those not there' );
	is_deeply( $append->{steps}[0]{command}, [ 'sysrc', 'nginx_flags=-q -g x' ], 'written whole via sysrc' );
	is(
		$S->changes( $append, undef, { nginx_flags => '-q -g x' } ),
		"appended -g x to nginx_flags for nginx, now \"-q -g x\"\n",
		'append changes'
	);
	is(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			append   => { nginx_flags => '-q' }
		)->{skipped}[0]{why},
		'already set',
		'appending what is there'
	);
	is_deeply(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			append   => { nginx_extra => 'a b' }
		)->{vars}{set},
		{ nginx_extra => 'a b' },
		'appending to a var not set sets it'
	);

	my $remove = $freebsd->(
		action   => 'set',
		services => ['nginx'],
		remove   => { nginx_flags => '-q' }
	);
	is_deeply( $remove->{vars}{set}, { nginx_flags => '' }, 'emptied, left set' );
	is( $S->changes($remove), "removed -q from nginx_flags for nginx, now \"\"\n", 'remove changes' );
	is(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			remove   => { nginx_flags => '-z' }
		)->{skipped}[0]{why},
		'already set',
		'removing what is not there'
	);
	is(
		$freebsd->(
			action   => 'set',
			services => ['nginx'],
			remove   => { nginx_extra => '-z' }
		)->{skipped}[0]{why},
		'already set',
		'removing from a var not set'
	);

	my $mixed = $freebsd->(
		action   => 'set',
		services => ['nginx'],
		vars     => { nginx_enable => 'NO' },
		append   => { nginx_flags  => '-g' }
	);
	is_deeply( $mixed->{steps}[0]{command}, [ 'sysrc', 'nginx_enable=NO', 'nginx_flags=-q -g' ], 'mixed in one sysrc' );

	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			vars     => { nginx_flags => 'x' },
			append   => { nginx_flags => 'y' }
		),
		qr/only be set, appended to, or removed from once/,
		'one way per var'
	);
	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			append   => { nginx_flags => ' ' }
		),
		qr/there must be some/,
		'words needed'
	);
	like(
		$error->(
			action   => 'set',
			services => ['nginx'],
			append   => { kld_list => 'if_bridge' }
		),
		qr/needs any_var/,
		'prefix for append'
	);
	like(
		$error->(
			action   => 'unset',
			services => ['nginx'],
			vars     => ['nginx_flags'],
			remove   => { nginx_flags => '-q' }
		),
		qr/only for set/,
		'not with unset'
	);
	like(
		$error->( action => 'set', services => ['nginx'] ),
		qr/needs vars to set, append to, remove from, or unset/,
		'nothing given'
	);
}

# OpenRC, /etc/conf.d
{
	local $System::InvAndConf::Services::Vars::ROOT = $root;
	make_path("$root/etc/conf.d");
	write_file( "$root/etc/conf.d/nginx", "# nginx\nNGINX_OPTS=\"-q\"\n" );
	my $openrc = sub {
		return $S->plan(
			os    => 'linux',
			init  => 'openrc',
			facts => { init => 'OpenRC', root => 1, services => \%status },
			@_
		);
	};
	my $plan = $openrc->(
		action   => 'set',
		services => ['nginx'],
		vars     => { NGINX_OPTS => '-g x' },
		then     => 'reload'
	);
	is_deeply( [ map { $_->{name} } @{ $plan->{steps} } ],  [ 'edit',  'reload' ], 'edit then reload' );
	is_deeply( [ map { $_->{group} } @{ $plan->{steps} } ], [ 'nginx', 'nginx' ],  'set grouped by service' );
	is( $plan->{steps}[0]{content}, "# nginx\nNGINX_OPTS=\"-g x\"\n", 'conf.d edited' );
	ok( !exists( $plan->{steps}[0]{env} ), 'file steps carry no env' );
	my $result = $S->apply( { %{$plan}, steps => [ $plan->{steps}[0] ] } );
	ok( $result->{ok}, 'applied' );
	is( read_file("$root/etc/conf.d/nginx"), "# nginx\nNGINX_OPTS=\"-g x\"\n", 'written' );
	my $both = $openrc->(
		action   => 'set',
		services => ['nginx'],
		vars     => { NGINX_PORT => '81' },
		unset    => ['NGINX_OPTS']
	);
	is_deeply( [ map { $_->{name} } @{ $both->{steps} } ], ['edit'], 'set and unset in one edit' );
	is( $both->{steps}[0]{content}, "# nginx\nNGINX_PORT=\"81\"\n",                                  'both done' );
	is( $S->changes($both),         "set NGINX_PORT=\"81\" for nginx\nunset NGINX_OPTS for nginx\n", 'both reported' );
	like(
		$error_of->(
			sub {
				$openrc->(
					action   => 'set',
					services => ['nginx'],
					vars     => { A => 1 },
					unset    => ['A']
				);
			}
		),
		qr/only be set, appended to, removed from, or unset once/,
		'not both for one var'
	);
	is( $result->{steps}[0]{path}, "$root/etc/conf.d/nginx", 'file step result' );

	my %stopped   = ( nginx => { exists => 1, running => 0 } );
	my $no_reload = $S->plan(
		os       => 'linux',
		init     => 'openrc',
		facts    => { init => 'OpenRC', root => 1, services => \%stopped },
		action   => 'set',
		services => ['nginx'],
		vars     => { NGINX_OPTS => '-v' },
		then     => 'reload'
	);
	is_deeply( [ map { $_->{name} } @{ $no_reload->{steps} } ], ['edit'], 'no reload of a stopped service' );

	my $new = $openrc->(
		action   => 'set',
		services => ['sshd'],
		vars     => { SSHD_OPTS => '-4' },
		force    => 1
	);
	is( $new->{steps}[0]{name}, 'write', 'conf.d written when not there' );

	write_file( "$root/etc/conf.d/nginx", "changed\n" );
	$result = $S->apply(
		{
			%{$plan},
			steps =>
				[ $plan->{steps}[0], { name => 'reload', service => 'nginx', group => 'nginx', command => ['true'] } ]
		}
	);
	ok( !$result->{ok}, 'edit refused when changed' );
	like( $result->{steps}[1]{output}, qr/not done, as an earlier step of nginx failed/, 'and the reload not run' );
}

# systemd, env file or drop-in
{
	local $System::InvAndConf::Services::Vars::ROOT = $root;
	my %show = (
		'cron.service' => "/etc/default/cron (ignore_errors=yes)\n",
		'web.service'  => ''
	);
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub { return $show{ $_[-1] } };
	my $systemd = sub {
		return $S->plan(
			os    => 'linux',
			init  => 'systemd',
			facts => { init => 'systemd', root => 1, services => \%status },
			@_
		);
	};
	%status = (
		%status,
		cron => { exists => 1, running => 1 },
		web  => { exists => 1, running => 1 }
	);
	my $cron = $systemd->(
		action   => 'set',
		services => ['cron'],
		vars     => { EXTRA_OPTS => '-L 15' }
	);
	is( $cron->{steps}[0]{path}, "$root/etc/default/cron", 'the EnvironmentFile under /etc/default' );
	is( $cron->{steps}[0]{name}, 'write',                  'written as it is not there' );

	my $web = $systemd->(
		action   => 'set',
		services => ['web'],
		vars     => { PORT => '8080' }
	);
	is_deeply( [ map { $_->{name} } @{ $web->{steps} } ], [ 'write', 'set' ], 'drop-in, then daemon-reload' );
	is( $web->{steps}[0]{path}, "$root/etc/systemd/system/web.service.d/dangernoodle-vars.conf", 'drop-in path' );
	is_deeply( $web->{steps}[1]{command}, [ 'systemctl', 'daemon-reload' ], 'daemon-reload' );
	ok( $S->apply( { %{$web}, steps => [ $web->{steps}[0] ] } )->{ok}, 'drop-in written' );

	my $unset = $systemd->( action => 'unset', services => ['web'], vars => ['PORT'] );
	is( $unset->{steps}[0]{name}, 'delete', 'empty drop-in deleted' );
	like(
		$error_of->(
			sub {
				$systemd->(
					action   => 'set',
					services => ['web'],
					vars     => { A       => 1 },
					target   => { machine => 'm' }
				);
			}
		),
		qr/can not be set in machine targets/,
		'no machine targets'
	);
}

# vars_all, FreeBSD, one sysrc for every service
is_deeply( $V->can('read_shell_vars')->("$root/nope"), {}, 'read_shell_vars of a file not there' );
{
	my @ran;
	my $sysrc_output
		= "nginx_enable=\"YES\"\nnginx_flags=\"-q\"\nsshd_enable=\"YES\"\nhostname=\"web-01\"\nmysql_enable=\"YES\"\n"
		. "zfs_enable=\"YES\"\nclear_tmp_enable=\"YES\"\nfirewall_type=\"open\"\ndumpdev=\"AUTO\"\ndumpdir=\"/crash\"\n";
	# service NAME rcvar for each, mysql-server's vars being named after mysql
	my $rcvar_output = "## nginx\n# nginx\n#\nnginx_enable=\"YES\"\n## sshd\n# sshd : Secure Shell Daemon\n#\n"
		. "sshd_enable=\"YES\"\n## ntpd\n# ntpd\n#\nntpd_enable=\"NO\"\n## mysql-server\n# mysql\n#\nmysql_enable=\"YES\"\n";
	# zvol shares zfs_enable with zfs, cleartmp hides its rcvar, ipfw's is firewall_enable
	$rcvar_output
		.= "## zfs\n# zfs\n#\nzfs_enable=\"YES\"\n## zvol\n# zvol\n#\nzfs_enable=\"YES\"\n"
		. "## cleartmp\n# cleartmp : Purge /tmp directory\n#\n#= name=\"cleartmp\"\n#= rcvar1=\"clear_tmp_enable\"\n"
		. "## ipfw\n# ipfw : Firewall\n#\nfirewall_enable=\"YES\"\n";
	# savecore and dumpon both read dumpdev, only savecore dumpdir, and nginx and dumpon hostname
	$rcvar_output
		.= "## savecore\n# savecore\n#\nsavecore_enable=\"NO\"\n#> dumpdev\n#> dumpdir\n#> pidfile\n"
		. "## dumpon\n# dumpon\n#\ndumpon_enable=\"YES\"\n#> dumpdev\n#> hostname\n";
	$rcvar_output =~ s/(## sshd)/#> hostname\n$1/;
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $rcvar_output                     if grep { $_ eq '/bin/sh' } @_;
		return "hostname=\"\"\ndumpdev=\"NO\"\n" if grep { $_ eq '-D' } @_;
		return $sysrc_output;
	};
	my $all = $S->vars_all(
		os       => 'freebsd',
		services =>
			[ 'nginx', 'sshd', 'ntpd', 'mysql-server', 'zfs', 'zvol', 'cleartmp', 'ipfw', 'savecore', 'dumpon' ],
		target => { jail => 'www' }
	);
	is_deeply(
		[ grep { /\Asysrc / } @ran ],
		[ 'sysrc -j www -a -e', 'sysrc -j www -a -e', 'sysrc -j www -D -A -e' ],
		'sysrc with -j, for the vars and which are real rc.conf vars'
	);
	is(
		scalar(
			grep {
				/\Ajexec www \/bin\/sh -c .* nginx sshd ntpd mysql-server zfs zvol cleartmp ipfw savecore dumpon\z/
			} @ran
		),
		1,
		'one rcvar run for all, in the jail'
	);
	is_deeply(
		$all,
		{
			nginx          => { nginx_enable => 'YES', nginx_flags => '-q' },
			sshd           => { sshd_enable  => 'YES' },
			ntpd           => {},
			'mysql-server' => { mysql_enable => 'YES' },
			zfs            => { zfs_enable   => 'YES' },
			zvol           => {},
			cleartmp       => { clear_tmp_enable => 'YES' },
			ipfw           => { firewall_type    => 'open' },
			savecore       => { dumpdir          => '/crash' },
			dumpon         => {},
		},
		'each service gets its own, a shared var going to the most specific match, a var two only read to neither'
	);
	is( $S->vars_all( os => 'freebsd', services => ['nginx'], any_var => 1 )->{nginx}{hostname}, 'web-01', 'any_var' );
	@ran = ();
	is_deeply( $S->vars_all( os => 'freebsd', services => [] ), {}, 'no services' );
	is_deeply( \@ran,                                           [], 'nothing read for none' );
	$sysrc_output = undef;
	is_deeply(
		$S->vars_all( os => 'freebsd', services => [ 'nginx', 'sshd' ] ),
		{ nginx => undef, sshd => undef },
		'sysrc failing leaves every service undef'
	);
	like( $error_of->( sub { $S->vars_all( os => 'freebsd', services => ['-x'] ) } ), qr/not valid/, 'bad name' );
	is_deeply(
		$S->vars_all( os => 'linux', init => undef, services => ['nginx'] ),
		{ nginx => undef },
		'unknown init has none'
	);
}

# vars_all, OpenRC
{
	my $vars_root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Services::Vars::ROOT = $vars_root;
	make_path("$vars_root/etc/conf.d");
	write_file( "$vars_root/etc/conf.d/nginx",  "# nginx\nNGINX_OPTS=\"-q\"\nexport NGINX_PORT='81'\n" );
	write_file( "$vars_root/etc/conf.d/locked", "LOCKED=1\n" );
	chmod( 0, "$vars_root/etc/conf.d/locked" );
	my $all = $S->vars_all(
		os       => 'linux',
		init     => 'openrc',
		services => [ 'nginx', 'sshd', 'locked' ]
	);
	chmod( oct('0644'), "$vars_root/etc/conf.d/locked" );
	is_deeply( $all->{nginx}, { NGINX_OPTS => '-q', NGINX_PORT => '81' }, 'conf.d read' );
	is_deeply( $all->{sshd},  {},                                         'no conf.d file is no vars' );
SKIP: {
		skip( 'root can read anything', 1 ) if $EUID == 0;
		is( $all->{locked}, undef, 'a conf.d file that can not be read' );
	}
}

# vars_all, systemd
{
	my $D = 'System::InvAndConf::Services::backends::Linux::systemd';
	is_deeply(
		$D->can('parse_show_all')->(
				  "Id=a.service\nEnvironmentFiles=/etc/default/a (ignore_errors=yes)\n"
				. "EnvironmentFiles=/etc/sysconfig/a (ignore_errors=no)\n\nId=b.service\n"
		),
		[
			{
				Id               => 'a.service',
				EnvironmentFiles => "/etc/default/a (ignore_errors=yes)\n" . "/etc/sysconfig/a (ignore_errors=no)"
			},
			{ Id => 'b.service' }
		],
		'parse_show_all'
	);
	is_deeply(
		$D->can('env_files')->(
			"/etc/default/a (ignore_errors=yes)\n/run/a.env (ignore_errors=no)\n/etc/sysconfig/a (ignore_errors=no)\n"),
		[ '/etc/default/a', '/etc/sysconfig/a' ],
		'env_files keeps those under /etc/default and /etc/sysconfig'
	);

	my $vars_root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Services::Vars::ROOT = $vars_root;
	make_path("$vars_root/etc/default");
	make_path("$vars_root/etc/sysconfig");
	write_file( "$vars_root/etc/default/cron",   "EXTRA_OPTS=\"-L 15\"\nSHARED=\"default\"\n" );
	write_file( "$vars_root/etc/sysconfig/cron", "SHARED=\"sysconfig\"\nCRON_VALIDATE=1\n" );
	write_file( "$vars_root/etc/default/ssh",    "SSHD_OPTS=\"-4\"\n" );
	write_file( "$vars_root/etc/default/locked", "LOCKED=1\n" );
	chmod( 0, "$vars_root/etc/default/locked" );
	# the drop-in var_steps writes, below the env files
	make_path( map { "$vars_root/etc/systemd/system/$_.service.d" } qw(cron web) );
	write_file(
		"$vars_root/etc/systemd/system/cron.service.d/dangernoodle-vars.conf",
		"[Service]\nEnvironment=\"SHARED=dropin\"\nEnvironment=\"DROPPED=1\"\n"
	);
	write_file( "$vars_root/etc/systemd/system/web.service.d/dangernoodle-vars.conf",
		"[Service]\nEnvironment=\"WEB_OPTS=-x\"\n" );
	my @ran;
	my $show_output = join( "\n",
		'Id=cron.service',
		'EnvironmentFiles=/etc/default/cron (ignore_errors=yes)',
		'EnvironmentFiles=/etc/sysconfig/cron (ignore_errors=no)',
		'',
		'Id=web.service',
		'',
		'Id=gone.service',
		'EnvironmentFiles=/etc/default/gone (ignore_errors=yes)',
		'',
		'Id=locked.service',
		'EnvironmentFiles=/etc/default/locked (ignore_errors=no)',
		'',
		'Id=ssh.service',
		'EnvironmentFiles=/etc/default/ssh (ignore_errors=yes)',
	) . "\n";
	my $answer = sub { return $show_output };
	no warnings 'redefine';
	local *System::InvAndConf::Util::run_command = sub {
		push( @ran, join( ' ', @_ ) );
		return $answer->(@_);
	};
	my $systemd_all = sub {
		return $S->vars_all( os => 'linux', init => 'systemd', @_ );
	};
	my $all = $systemd_all->( services => [ 'cron.service', 'web', 'gone.service', 'locked.service', 'sshd' ] );
	chmod( oct('0644'), "$vars_root/etc/default/locked" );
	is_deeply(
		\@ran,
		[
			'systemctl --no-pager show -p Id -p EnvironmentFiles -- cron.service web.service gone.service locked.service sshd.service'
		],
		'one systemctl show, bare names as .service'
	);
	is_deeply(
		$all->{'cron.service'},
		{ EXTRA_OPTS => '-L 15', SHARED => 'sysconfig', CRON_VALIDATE => '1', DROPPED => '1' },
		'two env files, the later winning, over the drop-in'
	);
	is_deeply( $all->{web},            { WEB_OPTS => '-x' }, 'no env files, the vars of the drop-in' );
	is_deeply( $all->{'gone.service'}, {},                   'an env file not there is passed over' );
SKIP: {
		skip( 'root can read anything', 1 ) if $EUID == 0;
		is( $all->{'locked.service'}, undef, 'an env file that can not be read' );
	}
	is_deeply( $all->{sshd}, { SSHD_OPTS => '-4' }, 'an alias is matched by its place' );

	# vars set in the last env file, the one that wins
	$show_output = "/etc/default/cron (ignore_errors=yes)\n/etc/sysconfig/cron (ignore_errors=no)\n";
	is( $D->var_facts( {}, 'cron' )->{path}, "$vars_root/etc/sysconfig/cron", 'the last env file edited' );
	$show_output = join( "\n",
		'Id=cron.service',
		'EnvironmentFiles=/etc/default/cron (ignore_errors=yes)',
		'EnvironmentFiles=/etc/sysconfig/cron (ignore_errors=no)',
	) . "\n";

	# a drop-in there but not readable
SKIP: {
		skip( 'root can read anything', 1 ) if $EUID == 0;
		my $locked_dropin = "$vars_root/etc/systemd/system/web.service.d/dangernoodle-vars.conf";
		chmod( 0, $locked_dropin );
		$show_output = "Id=web.service\n";
		my $unread = $systemd_all->( services => ['web'] );
		chmod( oct('0644'), $locked_dropin );
		is_deeply( $unread, { web => undef }, 'a drop-in that can not be read' );
	}

	# fewer blocks than units asked, so they are matched by Id
	$show_output = "Id=web.service\n";
	is_deeply(
		$systemd_all->( services => [ 'cron', 'web' ] ),
		{ cron => undef, web => { WEB_OPTS => '-x' } },
		'blocks matched by Id when the count is off'
	);
	$show_output = undef;
	is_deeply( $systemd_all->( services => ['cron'] ), { cron => undef }, 'systemctl failing leaves every unit undef' );
	@ran = ();
	is_deeply(
		$systemd_all->( services => ['cron'], target => { machine => 'web' } ),
		{ cron => undef },
		'vars in a machine can not be read'
	);
	is_deeply( \@ran, [], 'and nothing is run for one' );
	is( $S->vars( os => 'linux', init => 'systemd', service => 'cron', target => { machine => 'web' } ),
		undef, 'vars of one service in a machine can not be read' );
	is_deeply( \@ran, [], 'and nothing is run for it' );

	# many units are asked about in batches
	$answer = sub {
		my @command = @_;
		my @units;
		my $after_dashes = 0;
		foreach my $arg (@command) {
			push( @units, $arg ) if $after_dashes;
			$after_dashes = 1    if $arg eq '--';
		}
		return join( "\n\n", map { 'Id=' . $_ } @units ) . "\n";
	}; ## end $answer = sub
	local $System::InvAndConf::Services::backends::Linux::systemd::SHOW_BATCH = 2;
	@ran = ();
	$all = $systemd_all->( services => [ 'a', 'b', 'c' ] );
	is( scalar(@ran), 2, 'two batches' );
	like( $ran[1], qr/ -- c\.service\z/, 'the last with what was left' );
	is_deeply( $all, { a => {}, b => {}, c => {} }, 'every unit answered' );
}

done_testing;
