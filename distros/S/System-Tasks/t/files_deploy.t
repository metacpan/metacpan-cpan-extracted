#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Path   qw(make_path remove_tree);
use File::Slurp  qw(read_file write_file);
use Digest::SHA  qw(sha256_hex);
use MIME::Base64 qw(encode_base64);
use System::InvAndConf::Services;
use System::InvAndConf::Services::backends::Linux::systemd;
use System::Tasks::Type::files_deploy;
use System::InvAndConf::Util;
use System::Tasks;

my $F    = 'System::Tasks::Type::files_deploy';
my $root = tempdir( CLEANUP => 1 );
$System::Tasks::Type::files_deploy::ROOT = $root;

my ( $uid, $gid ) = ( $EUID, ( split( ' ', $EGID ) )[0] );
my $user  = getpwuid($uid);
my $group = getgrgid($gid);

# BSDs give new files and dirs the group of their parent dir, and tempdir is
# under /tmp, often group wheel. Giving the root our group means everything
# made under it has the group the tests expect.
chown( $uid, $gid, $root ) or die( "could not chown $root: $OS_ERROR" );
make_path( "$root/etc/nginx", "$root/etc/other", "$root/real" );
write_file( "$root/etc/nginx/nginx.conf", "worker_processes 1;\n" );
chmod( 0640, "$root/etc/nginx/nginx.conf" );
write_file( "$root/etc/nginx/old.conf", "x\n" );
write_file( "$root/etc/other/x",        "y\n" );
symlink( "$root/real", "$root/etc/nginx/link" );

# Builds the config of the files given, with their content as base64.
my $deploy = sub {
	my (@files) = @_;
	foreach my $file (@files) {
		next if ( $file->{state} // 'present' ) eq 'absent';
		$file->{state}   = 'present';
		$file->{sha256}  = sha256_hex( $file->{content} );
		$file->{content} = encode_base64( $file->{content}, '' );
	}
	return { files => \@files };
}; ## end $deploy = sub
my $paths = [ '/etc/nginx/**', '/etc/motd' ];

# What a call died with, or '' if it did not.
my $error_of = sub {
	my ($code) = @_;
	my $error = '';
	if ( !eval { $code->(); 1 } ) {
		$error = $EVAL_ERROR;
	}
	return $error;
};

# globs and paths
my $regex = $F->can('paths_regex')->( [ '/etc/nginx/*.conf', '/srv/**', '/etc/a?' ] );
ok( '/etc/nginx/a.conf'     =~ $regex, '* within a part' );
ok( '/etc/nginx/sub/a.conf' !~ $regex, 'but not across' );
ok( '/srv/a/b/c'            =~ $regex, '** across parts' );
ok( '/etc/ab'               =~ $regex && '/etc/abc' !~ $regex, '? one character' );
is( $F->can('paths_regex')->( [] ), undef, 'no globs' );
ok( eval { $F->can('check_file_paths')->( [ '/etc/nginx/**', '/etc/motd' ] ) }, 'good file_paths' );
ok( !eval { $F->can('check_file_paths')->( ['etc/motd'] ); 1 },                 'relative glob' );
ok( !eval { $F->can('check_file_paths')->( ['/etc/../root'] ); 1 },             '.. in glob' );
ok( !$F->can('valid_path')->('/etc//motd'),                                     'doubled slash' );

# reading
is( $F->can('plan')->( details => {} )->{missing}, 1, 'no config' );
my $bad = $deploy->( { path => '/etc/motd', content => "x\n" } );
$bad->{files}[0]{sha256} = 'nope';
like(
	$error_of->(
		sub {
			$F->can('plan')->( details => { config => $bad } );
		}
	),
	qr/does not match its sha256/,
	'content checked against its hash'
);

# planning
my $files = $deploy->(
	{
		path    => '/etc/nginx/nginx.conf',
		content => "worker_processes 4;\n",
		mode    => '0644',
		notify  => { nginx => 'reload' }
	},
	{ path => '/etc/nginx/new.conf',  content => "new\n", owner => $user, group => $group },
	{ path => '/etc/nginx/old.conf',  state   => 'absent' },
	{ path => '/etc/nginx/same.conf', content => "x\n" },
	{ path => '/etc/other/x',         content => "z\n" },
	{ path => '/etc/nginx/link/a',    content => "a\n" },
	{ path => '/etc/nginx/nodir/a',   content => "a\n" },
	{ path => '/etc/nginx/checked',   content => "c\n", check => 'true %s' },
	{ path => '/etc/nginx/who',       content => "w\n", owner => 'no-such-user-here' },
);
write_file( "$root/etc/nginx/same.conf", "x\n" );
chmod( 0644, "$root/etc/nginx/same.conf" );
my $plan = $F->can('plan')->( details => { config => $files }, file_paths => $paths );
my %by   = map { $_->{path} => $_ } @{ $plan->{files} };
is( $by{'/etc/nginx/nginx.conf'}{action}, 'write',  'changed contents written' );
is( $by{'/etc/nginx/nginx.conf'}{mode},   0644,     'mode given' );
is( $by{'/etc/nginx/new.conf'}{action},   'write',  'new file written' );
is( $by{'/etc/nginx/old.conf'}{action},   'delete', 'absent deleted' );
is( $by{'/etc/nginx/same.conf'}{action},  'none',   'same left alone' );
like( $by{'/etc/other/x'}{error},       qr/not in file_paths/,          'outside file_paths refused' );
like( $by{'/etc/nginx/link/a'}{error},  qr/is a symlink/,               'symlinked dir refused' );
like( $by{'/etc/nginx/nodir/a'}{error}, qr/is not there/,               'dirs are not made' );
like( $by{'/etc/nginx/checked'}{error}, qr/not allowed by file_checks/, 'checks need file_checks' );
like( $by{'/etc/nginx/who'}{error},     qr/is not known here/,          'unknown owner' );
like( $F->can('plan')->( details => { config => $files } )->{files}[0]{error},
	qr/file_paths/, 'no file_paths, nothing allowed' );

my $dry
	= $F->can('report')->( $F->can('plan')->( details => { config => $files, dry_run => 1 }, file_paths => $paths ) );
like( $dry, qr/^would write \/etc\/nginx\/nginx.conf, mode 0644/m, 'dry run write' );
like( $dry, qr/^-worker_processes 1;\n\+worker_processes 4;$/m,    'with a diff' );
like( $dry, qr/^would delete \/etc\/nginx\/old.conf$/m,            'dry run delete' );

# through the runner, with a fake systemctl for the reload
my $bin = tempdir( CLEANUP => 1 );
write_file( "$bin/systemctl",   "#!/bin/sh\necho \"systemctl \$*\"\nexit 0\n" );
write_file( "$bin/false-check", "#!/bin/sh\nexit 3\n" );
chmod( 0755, "$bin/systemctl", "$bin/false-check" );
my $tmp = tempdir( CLEANUP => 1 );
{
	no warnings qw(redefine once);
	local $System::InvAndConf::Steps::PATH = $bin;
	local *System::InvAndConf::Services::backend
		= sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
	local *System::InvAndConf::Services::facts = sub {
		return {
			init     => 'systemd',
			root     => 1,
			services => { nginx => { exists => 1, running => 1, masked => 0 } }
		};
	};
	my $runner = System::Tasks->new(
		tmp_dir     => "$tmp/tmp",
		file_paths  => $paths,
		file_checks => 1
	);
	my $run_files = $deploy->(
		{
			path    => '/etc/nginx/nginx.conf',
			content => "worker_processes 4;\n",
			mode    => '0644',
			notify  => { nginx => 'reload' }
		},
		{ path => '/etc/nginx/old.conf', state => 'absent' },
		{
			path    => '/etc/nginx/bad.conf',
			content => "bad\n",
			owner   => $user,
			group   => $group,
			check   => "$bin/false-check %s"
		},
	);
	my $result = $runner->run(
		task =>
			{ id => 12, job_type => 'files_deploy', job_details => { config => $run_files }, run_timeout => 60 },
		output_dir => "$tmp/out",
	);
	is( $result->{state},                                  'failed',                'a failed check fails the task' );
	is( read_file("$root/etc/nginx/nginx.conf"),           "worker_processes 4;\n", 'written' );
	is( ( stat("$root/etc/nginx/nginx.conf") )[2] & 07777, 0644,                    'with its mode' );
	ok( !-e "$root/etc/nginx/old.conf", 'deleted' );
	ok( !-e "$root/etc/nginx/bad.conf", 'not put in place when its check fails' );
	my @left = glob("$root/etc/nginx/.system-tasks-*");
	is( scalar(@left), 0, 'no temp files left' );
	my $stdout = read_file("$tmp/out/stdout");
	like( $stdout, qr/^systemctl --no-ask-password reload -- nginx$/m,      'notified service reloaded' );
	like( $stdout, qr/^wrote \/etc\/nginx\/nginx.conf$/m,                   'reported' );
	like( $stdout, qr/^\/etc\/nginx\/bad.conf: its check failed, exit 3$/m, 'check failure reported' );

	# a check that can not be run fails its file, and the rest go on
	$result = $runner->run(
		task => {
			id          => 13,
			job_type    => 'files_deploy',
			job_details => {
				config => $deploy->(
					{
						path    => '/etc/nginx/unrun.conf',
						content => "u\n",
						owner   => $user,
						group   => $group,
						check   => "$bin/no-such-check %s"
					},
					{ path => '/etc/nginx/after.conf', content => "a\n", owner => $user, group => $group },
				)
			},
			run_timeout => 60
		},
		output_dir => "$tmp/out-unrun",
	);
	is( $result->{state}, 'failed', 'a check that can not be run fails the task' );
	is( $result->{exit},  1,        'with exit 1' );
	ok( !-e "$root/etc/nginx/unrun.conf", 'its file not put in place' );
	is( read_file("$root/etc/nginx/after.conf"),                            "a\n", 'the files after it still done' );
	is( scalar( my @unrun_left = glob("$root/etc/nginx/.system-tasks-*") ), 0,     'no temp file left' );
	like( read_file("$tmp/out-unrun/stdout"), qr/^\/etc\/nginx\/unrun.conf: its check could not be run$/m,
		'saying so' );
	unlink("$root/etc/nginx/after.conf");

	# a check that times out stops the rest, and nothing is notified
	write_file( "$bin/slow-check",
		"#!/bin/sh\nexec " . ( -x "/bin/sleep" ? "/bin/sleep" : "/usr/bin/sleep" ) . " 30\n" );
	chmod( 0755, "$bin/slow-check" );
	$result = $runner->run(
		task => {
			id          => 14,
			job_type    => 'files_deploy',
			job_details => {
				config => $deploy->(
					{
						path    => '/etc/nginx/first.conf',
						content => "f\n",
						owner   => $user,
						group   => $group,
						notify  => { nginx => 'reload' }
					},
					{
						path    => '/etc/nginx/slow.conf',
						content => "s\n",
						owner   => $user,
						group   => $group,
						check   => "$bin/slow-check %s"
					},
					{ path => '/etc/nginx/later.conf', content => "l\n", owner => $user, group => $group },
				)
			},
			run_timeout => 2
		},
		output_dir => "$tmp/out-slow",
	);
	is( $result->{state},                        'run_timed_out', 'a check timing out times the task out' );
	is( read_file("$root/etc/nginx/first.conf"), "f\n",           'what was done before it is kept' );
	ok( !-e "$root/etc/nginx/slow.conf" && !-e "$root/etc/nginx/later.conf", 'it and those after not done' );
	is( scalar( my @slow_left = glob("$root/etc/nginx/.system-tasks-*") ), 0, 'no temp file left' );
	$stdout = read_file("$tmp/out-slow/stdout");
	like( $stdout, qr/^\/etc\/nginx\/slow.conf: its check did not finish$/m,            'saying so' );
	like( $stdout, qr/^\/etc\/nginx\/later.conf: not done, as the rest were stopped$/m, 'and why the rest were not' );
	unlike( $stdout, qr/^systemctl /m, 'nothing notified' );
	like(
		read_file("$tmp/out-slow/stderr"),
		qr/^no services restarted or reloaded, as the rest were stopped$/m,
		'saying so'
	);
	unlink("$root/etc/nginx/first.conf");
}

# an absent file's notify is checked, as a delete notifies too
like(
	join( ', ',
		$F->can('check_deploy')->( { files => [ { path => '/etc/motd', state => 'absent', notify => 'nginx' } ] } )
	),
	qr/\/etc\/motd notify is not a hash/,
	'absent notify not a hash'
);
like(
	join( ', ',
		$F->can('check_deploy')
			->( { files => [ { path => '/etc/motd', state => 'absent', notify => { nginx => 'stop' } } ] } ) ),
	qr/\/etc\/motd notify of nginx is not valid/,
	'absent notify of stop'
);

# setuid, setgid, and sticky bits are kept without a mode, and may be given
write_file( "$root/etc/nginx/suid", "old\n" );
chmod( 04755, "$root/etc/nginx/suid" );
SKIP: {
	skip( 'setuid bit could not be set here', 3 ) if ( ( stat("$root/etc/nginx/suid") )[2] & 07777 ) != 04755;
	my $suid_plan = $F->can('plan')->(
		details => {
			config =>
				$deploy->( { path => '/etc/nginx/suid', content => "new\n", owner => $user, group => $group } )
		},
		file_paths => $paths
	);
	is( $suid_plan->{files}[0]{mode}, 04755, 'existing setuid bit kept without a mode' );
	$suid_plan = $F->can('plan')->(
		details => {
			config => $deploy->(
				{ path => '/etc/nginx/suid', content => "old\n", mode => '4755', owner => $user, group => $group }
			)
		},
		file_paths => $paths
	);
	is( $suid_plan->{files}[0]{action}, 'none', 'and a 4 digit mode matching it is nothing to do' );
	$suid_plan = $F->can('plan')->(
		details => {
			config => $deploy->(
				{ path => '/etc/nginx/suid', content => "old\n", mode => '0755', owner => $user, group => $group }
			)
		},
		file_paths => $paths
	);
	is( $suid_plan->{files}[0]{action}, 'attrs', 'one without the bit clears it' );
} ## end SKIP:
unlink("$root/etc/nginx/suid");

# dirs, made parents first, then filled, and purged of what is not declared
make_path("$root/srv/www");
symlink( "$root/real", "$root/srv/www/linked" );
my $dir_paths = ['/srv/www/**'];
my $with_dirs = sub {
	my ( $dirs, @files ) = @_;
	my $built = $deploy->(
		map {
			{ %{$_} }
		} @files
	);
	$built->{dirs} = $dirs;
	return $built;
}; ## end $with_dirs = sub
my @site_dirs = (
	{
		path   => '/srv/www/site',
		mode   => '0750',
		owner  => $user,
		group  => $group,
		purge  => 1,
		notify => { nginx => 'reload' }
	},
	{ path => '/srv/www/site/sub', mode => '0750', owner => $user, group => $group, purge => 0, notify => {} },
);
my @site_files = (
	{ path => '/srv/www/site/index.html', content => "hi\n",  owner => $user, group => $group },
	{ path => '/srv/www/site/sub/a.html', content => "sub\n", owner => $user, group => $group },
);
my $site_plan
	= $F->can('plan')->( details => { config => $with_dirs->( \@site_dirs, @site_files ) }, file_paths => $dir_paths );
is_deeply( [ map { $_->{action} } @{ $site_plan->{dirs} } ], [ 'mkdir', 'mkdir' ], 'missing dirs made' );
is_deeply(
	[ map { $_->{action} } @{ $site_plan->{files} } ],
	[ 'write', 'write' ],
	'files in dirs about to be made are fine'
);
my $site_dry
	= $F->can('report')
	->( $F->can('plan')
		->( details => { config => $with_dirs->( \@site_dirs, @site_files ), dry_run => 1 }, file_paths => $dir_paths )
	);
like( $site_dry, qr{^would make dir /srv/www/site/, mode 0750}m, 'dry run says which dirs are made' );
ok( !-e "$root/srv/www/site", 'and makes none' );

like(
	$F->can('plan')
		->( details => { config => $with_dirs->( [ { path => '/srv/www/linked' } ] ) }, file_paths => $dir_paths )
		->{dirs}[0]{error},
	qr/it is a symlink/,
	'symlinked dir refused'
);
like(
	$F->can('plan')
		->( details => { config => $with_dirs->( [ { path => '/srv/www/linked/x' } ] ) }, file_paths => $dir_paths )
		->{dirs}[0]{error},
	qr/the dir \/srv\/www\/linked is a symlink/,
	'dir under a symlink refused'
);
like(
	$F->can('plan')
		->( details => { config => $with_dirs->( [ { path => '/srv/other' } ] ) }, file_paths => $dir_paths )
		->{dirs}[0]{error},
	qr/not in file_paths/,
	'dir outside file_paths refused'
);
like(
	$error_of->(
		sub { $F->can('plan')->( details => { config => $with_dirs->( [ { path => '/srv/www/x/' } ] ) } ) }
	),
	qr/a dir path is not valid/,
	'dir paths checked'
);
# the flag error is System::InvAndConf::Util's, so its wording can change
my ($force_error) = System::InvAndConf::Util::flag_errors( { force => 'yes' }, 'force' );
like(
	$error_of->( sub { $F->can('plan')->( details => { config => { files => [], force => 'yes' } } ) } ),
	qr/\Q$force_error\E/,
	'force checked'
);

{
	no warnings qw(redefine once);
	local $System::InvAndConf::Steps::PATH = $bin;
	local *System::InvAndConf::Services::backend
		= sub { return 'System::InvAndConf::Services::backends::Linux::systemd' };
	local *System::InvAndConf::Services::facts = sub {
		return {
			init     => 'systemd',
			root     => 1,
			services => { nginx => { exists => 1, running => 1, masked => 0 } }
		};
	};
	my $runner = System::Tasks->new( tmp_dir => "$tmp/tmp", file_paths => $dir_paths );
	my $result = $runner->run(
		task => {
			id          => 13,
			job_type    => 'files_deploy',
			job_details => { config => $with_dirs->( \@site_dirs, @site_files ) },
			run_timeout => 60
		},
		output_dir => "$tmp/out13",
	);
	is( $result->{state},                              'ok',    'dirs made and filled' );
	is( ( stat("$root/srv/www/site/sub") )[2] & 07777, 0750,    'with their mode' );
	is( read_file("$root/srv/www/site/sub/a.html"),    "sub\n", 'files written in them' );
	like( read_file("$tmp/out13/stdout"), qr{^made dir /srv/www/site/$}m, 'reported' );

	write_file( "$root/srv/www/site/old.html",     "old\n" );
	write_file( "$root/srv/www/site/sub/old.html", "old\n" );
	symlink( "$root/real", "$root/srv/www/site/link" );
	my $purge_plan = $F->can('plan')
		->( details => { config => $with_dirs->( \@site_dirs, @site_files ), dry_run => 1 }, file_paths => $dir_paths );
	like( $F->can('report')->($purge_plan), qr{^would delete /srv/www/site/old.html, not declared$}m, 'dry run purge' );
	$result = $runner->run(
		task => {
			id          => 14,
			job_type    => 'files_deploy',
			job_details => { config => $with_dirs->( \@site_dirs, @site_files ) },
			run_timeout => 60
		},
		output_dir => "$tmp/out14",
	);
	is( $result->{state}, 'ok', 'purge run' );
	ok( !-e "$root/srv/www/site/old.html" && !-e "$root/srv/www/site/sub/old.html", 'files not declared purged' );
	ok( -l "$root/srv/www/site/link",                                               'symlinks left alone' );
	ok( -e "$root/srv/www/site/index.html",                                         'declared files kept' );
	my $stdout = read_file("$tmp/out14/stdout");
	like( $stdout, qr{^deleted /srv/www/site/sub/old.html, not declared$}m, 'purge reported' );
	like( $stdout, qr/^systemctl --no-ask-password reload -- nginx$/m,      'purging notifies the dir\'s services' );

	# a notified service that can not be found fails the task
	my @gone_files = ( { %{ $site_files[0] }, content => "gone\n", notify => { gone => 'reload' } } );
	$result = $runner->run(
		task => {
			id          => 16,
			job_type    => 'files_deploy',
			job_details => { config => $with_dirs->( [], @gone_files ) },
			run_timeout => 60
		},
		output_dir => "$tmp/out16",
	);
	is( $result->{state},                           'failed', 'a notified service not found fails the task' );
	is( $result->{exit},                            1,        'with exit 1' );
	is( read_file("$root/srv/www/site/index.html"), "gone\n", 'the file still written' );
	like( read_file("$tmp/out16/stdout"), qr/^skipped gone, /m, 'saying so' );

	# a file under nested purged dirs is deleted once, notifying both
	write_file( "$root/srv/www/site/sub/stray.html", "old\n" );
	my @nested_dirs = (
		$site_dirs[0],
		{ %{ $site_dirs[1] }, purge => 1, notify => { nginx => 'restart', php => 'reload' }, confirm => 30 },
	);
	my $nested_plan
		= $F->can('plan')
		->( details => { config => $with_dirs->( \@nested_dirs, @site_files ) }, file_paths => $dir_paths );
	my @stray_items = grep { $_->{path} eq '/srv/www/site/sub/stray.html' } @{ $nested_plan->{files} };
	is( scalar(@stray_items), 1, 'a file under nested purged dirs is listed once' );
	is_deeply( $stray_items[0]{notify}, { nginx => 'restart', php => 'reload' }, 'notifying both, a restart winning' );
	is( $stray_items[0]{confirm}, 30, 'with the longest confirm' );
	is_deeply( $nested_plan->{dirs}[0]{notify}, { nginx => 'reload' }, 'the dir\'s own notify left alone' );
	unlink("$root/srv/www/site/sub/stray.html");

	# a dir's mode set under a confirm window is put back by a rollback
	my $rollback_dir   = tempdir( CLEANUP => 1 );
	my $confirm_runner = System::Tasks->new(
		tmp_dir          => "$tmp/tmp",
		file_paths       => $dir_paths,
		rollback_dir     => $rollback_dir,
		confirm_interval => 0.2
	);
	my @tightened = ( { %{ $site_dirs[1] }, mode => '0700', confirm => 1 } );
	$result = $confirm_runner->run(
		task => {
			id          => 15,
			job_type    => 'files_deploy',
			job_details => { config => $with_dirs->( \@tightened ) },
			run_timeout => 60
		},
		output_dir => "$tmp/out15",
		confirm    => sub { return 0 },
	);
	is( $result->{rolled_back},                        1,    'not confirmed, so rolled back' );
	is( ( stat("$root/srv/www/site/sub") )[2] & 07777, 0750, 'the dir\'s mode put back' );
	like( read_file("$tmp/out15/stdout"), qr{^put back the mode and owner of dir /srv/www/site/sub/$}m, 'saying so' );
}

# a dir made whose owner can not be set is removed, not left at 0700
SKIP: {
	skip( 'root can set any owner', 2 ) if $EUID == 0;
	make_path("$root/srv/www");
	my $make_error = $F->can('make_dir')
		->( { path => '/srv/www/not-mine', action => 'mkdir', uid => 0, gid => 0, mode => oct('0755') } );
	like( $make_error, qr/could not set the owner or mode/, 'a dir that can not be given its owner fails' );
	ok( !-e "$root/srv/www/not-mine", 'and is removed' );
}

# temp files are never written through a symlink, nor attrs set through one
{
	make_path("$root/srv/www");
	write_file( "$root/srv/www/target", "kept\n" );
	chmod( 0600, "$root/srv/www/target" );
	symlink( "$root/srv/www/target", "$root/srv/www/planted" );
	my $write_error = $F->can('write_new_file')->( "$root/srv/www/planted", "evil\n", $uid, $gid, oct('0644') );
	like( $write_error, qr/could not write/, 'a symlink in the way of a temp file fails' );
	is( read_file("$root/srv/www/target"), "kept\n", 'and what it points to is not written' );
	my $attrs_error
		= $F->can('finish')
		->( { path => '/srv/www/planted', action => 'attrs', uid => $uid, gid => $gid, mode => oct('0644') } );
	like( $attrs_error, qr/could not open/, 'attrs on a symlink fail' );
	is( ( stat("$root/srv/www/target") )[2] & 07777, 0600, 'and what it points to keeps its mode' );
	is( $F->can('write_new_file')->( "$root/srv/www/fresh", "new\n", $uid, $gid, oct('0640') ),
		undef, 'a new file is written' );
	is( ( stat("$root/srv/www/fresh") )[2] & 07777, 0640, 'with its mode' );
}
remove_tree("$root/srv");

done_testing;
