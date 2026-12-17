#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use utf8;
use Test::More;
use File::Temp   qw(tempdir);
use File::Path   qw(make_path remove_tree);
use File::Slurp  qw(write_file);
use Digest::SHA  qw(sha256_hex);
use MIME::Base64 qw(decode_base64);
use Encode       qw(encode);
use JSON         ();
use Monitoring::Sneck::DangerNoodle::ManagedFiles;
use Monitoring::Sneck::DangerNoodle::Schema;

my $M = 'Monitoring::Sneck::DangerNoodle::ManagedFiles';

# paths and names
ok( $M->can('valid_path')->('/etc/motd'), 'absolute path' );
ok( !$M->can('valid_path')->($_),         'bad path: ' . $_ )
	foreach ( 'etc/motd', '/etc/', '/etc//motd', '/etc/../x', '/./x', "/a\nb", '/' );
ok( $M->can('valid_source_name')->('nginx/nginx.conf.tt'), 'source name' );
ok( !$M->can('valid_source_name')->($_),                   'bad source name: ' . $_ )
	foreach ( '.hidden', 'a/.b', 'a//b', '/a', 'a/', 'a b', '../a' );

# validating the files var
my $V = $M->can('validate_files');
is_deeply(
	[
		$V->(
			{
				'/etc/motd'             => { source => 'motd' },
				'/etc/nginx/nginx.conf' => {
					template => 'nginx/nginx.conf.tt',
					owner    => 'root',
					group    => 0,
					mode     => '0644',
					notify   => { nginx => 'reload' },
					check    => 'nginx -t -c %s'
				},
				'/etc/old' => { state => 'absent' },
			}
		)
	],
	[],
	'valid files var'
);
foreach my $bad (
	[ [], qr/not a hash/ ],
	[ { 'etc/motd'  => { source => 'motd' } },                                qr/is not absolute/ ],
	[ { '/etc/motd' => 'motd' },                                              qr/is not a hash/ ],
	[ { '/etc/motd' => { source => 'motd', size => 1 } },                     qr/unknown key "size"/ ],
	[ { '/etc/motd' => { source => 'motd', template => 'x.tt' } },            qr/exactly one of source or template/ ],
	[ { '/etc/motd' => {} },                                                  qr/exactly one of source or template/ ],
	[ { '/etc/motd' => { state => 'absent', source => 'motd' } },             qr/may not have a source/ ],
	[ { '/etc/motd' => { state => 'gone' } },                                 qr/present or absent/ ],
	[ { '/etc/motd' => { source => '../x' } },                                qr/source is not a valid name/ ],
	[ { '/etc/motd' => { source => 'motd', owner => 'a b' } },                qr/owner must be a name or a number/ ],
	[ { '/etc/motd' => { source => 'motd', mode => 'rw-r--r--' } },           qr/mode must be octal/ ],
	[ { '/etc/motd' => { source => 'motd', mode => '0999' } },                qr/mode must be octal/ ],
	[ { '/etc/motd' => { source => 'motd', notify => ['nginx'] } },           qr/notify must be a hash/ ],
	[ { '/etc/motd' => { source => 'motd', notify => { nginx => 'stop' } } }, qr/restart or reload/ ],
	[ { '/etc/motd' => { source => 'motd', check => 'true' } },               qr/check must be a command with %s/ ],
	)
{
	like( join( '; ', $V->( $bad->[0] ) ), $bad->[1], 'invalid files var: ' . $bad->[1] );
} ## end foreach my $bad ( [ [], qr/not a hash/ ], [ { 'etc/motd'...}])

# dir entries, paths ending in /
is_deeply(
	[
		$V->(
			{
				'/srv/site/' => {
					source   => 'site/',
					dir_mode => '0750',
					purge    => JSON::true(),
					owner    => 'www',
					notify   => { nginx => 'reload' }
				},
				'/etc/conf.d/' => { template => 'conf.d/', purge => 0 },
			}
		)
	],
	[],
	'valid dir entries'
);
foreach my $bad (
	[ { '/srv/site/' => { source   => 'site' } },  qr/must be a dir name ending in \// ],
	[ { '/srv/site/' => { template => '../x/' } }, qr/must be a dir name ending in \// ],
	[ { '/srv/site'  => { source   => 'site/' } }, qr/source is not a valid name/ ],
	[
		{ '/srv/site' => { source => 'site', purge => 1 } },
		qr/not a dir, its path not ending in \/, so may not have purge/
	],
	[ { '/srv/site'   => { source => 'site', dir_mode => '0755' } },  qr/may not have dir_mode/ ],
	[ { '/srv/site/'  => { state => 'absent' } },                     qr/is a dir, so may not be absent/ ],
	[ { '/srv/site/'  => { source => 'site/', check => 'x %s' } },    qr/is a dir, so may not have a check/ ],
	[ { '/srv/site/'  => { source => 'site/', purge => 'yes' } },     qr/purge must be true or false/ ],
	[ { '/srv/site/'  => { source => 'site/', dir_mode => '755x' } }, qr/dir_mode must be octal/ ],
	[ { '/srv/site/'  => { source => 'site/' }, '/srv/site' => { source => 'x' } }, qr/both a file and a dir/ ],
	[ { '/srv//site/' => { source => 'site/' } },                                   qr/is not absolute/ ],
	)
{
	like( join( '; ', $V->( $bad->[0] ) ), $bad->[1], 'invalid dir entry: ' . $bad->[1] );
} ## end foreach my $bad ( [ { '/srv/site/' => { source ...}}])

# rendering, locked down
my %templates = (
	'motd.tt'     => "hello [% dn.instance %] in [% ROLE %]\n[% INCLUDE 'part.tt' %]",
	'part.tt'     => "ports [% PORTS.join(',') %] ü\n",
	'perl.tt'     => '[% PERL %]print "x"[% END %]',
	'plugin.tt'   => '[% USE File("/etc/passwd") %]',
	'abs.tt'      => "[% INSERT '/etc/passwd' %]",
	'rel.tt'      => "[% INSERT '../etc/passwd' %]",
	'stdout.tt'   => '[% FILTER stdout %]x[% END %]',
	'redirect.tt' => "[% FILTER redirect('x') %]x[% END %]",
	'missing.tt'  => "[% INCLUDE 'nope.tt' %]",
	'undef.tt'    => '[[% NOPE %]][% IF NOPE.defined %]d[% END %]',
);
my $render = $M->_renderer( \%templates );
is(
	$render->( 'motd.tt', { ROLE => 'web', PORTS => [ 80, 443 ] }, { instance => 'web-01' } ),
	encode( 'UTF-8', "hello web-01 in web\nports 80,443 ü\n" ),
	'rendered with vars, dn, and includes, as UTF-8'
);
is( $render->( 'undef.tt', {}, {} ), '[]', 'undefined vars render empty' );
foreach my $refused (
	[ 'perl.tt',     qr/EVAL_PERL not set|perl/i ],
	[ 'plugin.tt',   qr/plugin File is not allowed/ ],
	[ 'abs.tt',      qr/absolute paths are not allowed|not found/ ],
	[ 'rel.tt',      qr/relative paths are not allowed|not found/ ],
	[ 'stdout.tt',   qr/stdout filter is not allowed/ ],
	[ 'redirect.tt', qr/redirect filter is not allowed/ ],
	[ 'missing.tt',  qr/not found/ ],
	[ 'nope.tt',     qr/is not synced/ ],
	)
{
	ok( !eval { $render->( $refused->[0], {}, {} ); 1 }, 'refused: ' . $refused->[0] );
	like( $EVAL_ERROR, $refused->[1], 'saying why: ' . $refused->[0] );
} ## end foreach my $refused ( [ 'perl.tt', qr/EVAL_PERL not set|perl/i...])

# a stub schema holding the synced sources
{

	package Stub::Source;
	sub new        { my ( $class, %values ) = @_; return bless {%values}, $class }
	sub kind       { return $_[0]{kind} }
	sub path       { return $_[0]{path} }
	sub content    { return $_[0]{content} }
	sub sha256     { return $_[0]{sha256} }
	sub size       { return $_[0]{size} }
	sub get_column { return $_[0]{ $_[1] } }
	sub update     { my ( $self, $values ) = @_; %{$self} = ( %{$self}, %{$values} ); return }
	sub delete     { $_[0]{deleted} = 1; return }

	package Stub::Sources;
	sub new { return bless { rows => [] }, $_[0] }

	sub all {
		return grep { !$_->{deleted} } @{ $_[0]{rows} };
	}

	sub search {
		my ( $self, $where ) = @_;
		my @rows = grep { !defined( $where->{kind} ) || $_->{kind} eq $where->{kind} } $self->all;
		return bless { rows => \@rows }, ref($self);
	}

	sub find {
		my ( $self, $where ) = @_;
		my ($row) = grep { $_->{kind} eq $where->{kind} && $_->{path} eq $where->{path} } $self->all;
		return $row;
	}
	sub create { push( @{ $_[0]{rows} }, Stub::Source->new( %{ $_[1] }, mtime => 'now' ) ); return }

	package Stub::Schema;
	use English qw(-no_match_vars);
	sub new            { return bless { sources => Stub::Sources->new }, $_[0] }
	sub resultset      { return $_[0]{sources} }
	sub set_changed_by { return }
	# The real ones, so the rollback runs on top of this txn_do.
	*txn_by      = \&Monitoring::Sneck::DangerNoodle::Schema::txn_by;
	*txn_dry_run = \&Monitoring::Sneck::DangerNoodle::Schema::txn_dry_run;

	sub txn_do {
		my ( $self, $code ) = @_;
		my @before = map { Stub::Source->new( %{$_} ) } @{ $self->{sources}{rows} };
		my $done   = eval { $code->(); 1 };
		if ( !$done ) {
			$self->{sources}{rows} = \@before;
			die($EVAL_ERROR);
		}
		return;
	} ## end sub txn_do
}

my $dir = tempdir( CLEANUP => 1 );
make_path( "$dir/files/ssh", "$dir/templates/nginx", "$dir/files/.git" );
write_file( "$dir/files/motd",                    "welcome\n" );
write_file( "$dir/files/ssh/sshd_config",         "PermitRootLogin no\n" );
write_file( "$dir/files/.git/config",             "x\n" );
write_file( "$dir/files/bad name",                "x\n" );
write_file( "$dir/templates/nginx/nginx.conf.tt", "worker_processes [% WORKERS %];\n" );
write_file( "$dir/templates/broken.tt",           "[% IF %]\n" );
write_file( "$dir/templates/latin1.tt",           { binmode => ':raw' }, "caf\xe9\n" );
symlink( "$dir/files/motd", "$dir/files/link" );

my $schema = Stub::Schema->new;
my $files  = $M->new( schema => $schema, config => { files_dir => $dir } );
my $dry    = $files->sync( dry_run => 1 );
is_deeply(
	$dry->{added},
	[ 'files/motd', 'files/ssh/sshd_config', 'templates/nginx/nginx.conf.tt' ],
	'dry run says what would be added'
);
is( scalar( $schema->{sources}->all ), 0, 'dry run changes nothing' );

my $report = $files->sync;
is_deeply(
	$report->{added},
	[ 'files/motd', 'files/ssh/sshd_config', 'templates/nginx/nginx.conf.tt' ],
	'sync adds, skipping dot dirs'
);
is_deeply(
	{ map { $_->{name} => $_->{error} } @{ $report->{errors} } },
	{
		'files/bad name'      => 'the name is not valid',
		'files/link'          => 'symlinks are not allowed',
		'templates/broken.tt' => $report->{errors}[2]{error},
		'templates/latin1.tt' => 'it is not UTF-8',
	},
	'sync reports what can not be synced'
);
like( $report->{errors}[2]{error}, qr/does not compile/, 'templates must compile' );
is_deeply(
	[ map { [ $_->{name}, $_->{kind}, $_->{path}, $_->{sha256}, $_->{size} ] } @{ $files->list } ],
	[
		[ 'files/motd',            'file', 'motd',            sha256_hex("welcome\n"),            8 ],
		[ 'files/ssh/sshd_config', 'file', 'ssh/sshd_config', sha256_hex("PermitRootLogin no\n"), 19 ],
		[
			'templates/nginx/nginx.conf.tt',
			'template', 'nginx/nginx.conf.tt', sha256_hex("worker_processes [% WORKERS %];\n"), 32
		],
	],
	'list'
);
is( $files->source( 'file', 'motd' ), "welcome\n", 'source' );
is( $files->source( 'file', 'nope' ), undef,       'no such source' );

write_file( "$dir/files/motd", "welcome back\n" );
unlink("$dir/files/ssh/sshd_config");
$report = $files->sync;
is_deeply( [ @{$report}{qw(added changed removed)} ], [ [], ['files/motd'], ['files/ssh/sshd_config'] ], 'resync' );
write_file( "$dir/templates/nginx/nginx.conf.tt", "[% IF %]\n" );
$report = $files->sync;
is_deeply( $report->{removed}, [], 'a source that turned bad is not removed' );
is( $files->source( 'template', 'nginx/nginx.conf.tt' ), "worker_processes [% WORKERS %];\n", 'and is left as it was' );
write_file( "$dir/templates/nginx/nginx.conf.tt", "worker_processes [% WORKERS %];\n" );

ok( !eval { $M->new( schema => $schema, config => {} )->sync;                            1 }, 'sync needs files_dir' );
ok( !eval { $M->new( schema => $schema, config => { files_dir => "$dir/files" } )->sync; 1 },
	'and files or templates under it' );
like( $EVAL_ERROR, qr/none of a files, templates, jobs, or crons dir/, 'saying why' );

# building what a instance gets
my $vars = {
	WORKERS => 4,
	files   => {
		'/etc/motd'             => { source   => 'motd',                mode   => '0644' },
		'/etc/nginx/nginx.conf' => { template => 'nginx/nginx.conf.tt', notify => { nginx => 'reload' } },
		'/etc/old'              => { state    => 'absent' },
	}
};
my $deploy = $files->build_deploy( vars => $vars, instance => { instance => 'web-01' } );
ok( !exists( $deploy->{version} ), 'no version, as System::Tasks takes it' );
is_deeply(
	[ map { [ $_->{path}, $_->{state}, $_->{from} ] } @{ $deploy->{files} } ],
	[
		[ '/etc/motd',             'present', 'files/motd' ],
		[ '/etc/nginx/nginx.conf', 'present', 'templates/nginx/nginx.conf.tt' ],
		[ '/etc/old',              'absent',  undef ],
	],
	'deploy, sorted by path'
);
is( decode_base64( $deploy->{files}[1]{content} ), "worker_processes 4;\n",             'template rendered' );
is( $deploy->{files}[1]{sha256},                   sha256_hex("worker_processes 4;\n"), 'with its hash' );
is_deeply( $deploy->{files}[1]{notify}, { nginx => 'reload' }, 'notify kept' );
is( $deploy->{files}[0]{mode}, '0644', 'mode kept' );
ok( !exists( $deploy->{files}[2]{content} ), 'absent has no content' );

foreach my $bad (
	[ { '/etc/x' => { source   => 'nope' } },         qr/the file nope is not synced/ ],
	[ { '/etc/x' => { template => 'nope.tt' } },      qr/the template nope.tt is not synced/ ],
	[ { '/etc/x' => { source   => 'motd', x => 1 } }, qr/files var is not valid/ ],
	)
{
	ok( !eval { $files->build_deploy( vars => { files => $bad->[0] }, instance => {} ); 1 }, 'deploy refused' );
	like( $EVAL_ERROR, $bad->[1], 'saying why: ' . $bad->[1] );
}

# dirs expanded into their files, templates ending in .tt rendered
make_path( "$dir/files/site/sub", "$dir/templates/conf.d", "$dir/templates/clash" );
write_file( "$dir/files/site/index.html",      "index\n" );
write_file( "$dir/files/site/sub/a.html",      "a\n" );
write_file( "$dir/templates/conf.d/a.conf.tt", "workers [% WORKERS %]\n" );
write_file( "$dir/templates/conf.d/raw.txt",   "[% WORKERS %] as is\n" );
write_file( "$dir/templates/clash/x.tt",       "x\n" );
write_file( "$dir/templates/clash/x",          "x\n" );
$files->sync;
my $dir_deploy = $files->build_deploy(
	vars => {
		WORKERS => 2,
		files   => {
			'/srv/site/' => {
				source   => 'site/',
				dir_mode => '0750',
				mode     => '0640',
				purge    => JSON::true(),
				notify   => { nginx => 'reload' }
			},
			'/srv/site/index.html' => { source   => 'motd' },
			'/etc/conf.d/'         => { template => 'conf.d/' },
		}
	},
	instance => {}
);
is_deeply(
	[ map { [ $_->{path}, $_->{from}, $_->{mode} ] } @{ $dir_deploy->{files} } ],
	[
		[ '/etc/conf.d/a.conf',   'templates/conf.d/a.conf.tt', undef ],
		[ '/etc/conf.d/raw.txt',  'templates/conf.d/raw.txt',   undef ],
		[ '/srv/site/index.html', 'files/motd',                 undef ],
		[ '/srv/site/sub/a.html', 'files/site/sub/a.html',      '0640' ],
	],
	'dirs expanded, a file declared on its own winning'
);
is( decode_base64( $dir_deploy->{files}[0]{content} ), "workers 2\n",           '.tt rendered and stripped' );
is( decode_base64( $dir_deploy->{files}[1]{content} ), "[% WORKERS %] as is\n", 'other templates copied as they are' );
is_deeply( $dir_deploy->{files}[3]{notify}, { nginx => 'reload' }, 'files get the dir entry\'s notify' );
is_deeply(
	$dir_deploy->{dirs},
	[
		{ path => '/etc/conf.d',   purge => 0, notify => {} },
		{ path => '/srv/site',     purge => 1, notify => { nginx => 'reload' }, mode => '0750' },
		{ path => '/srv/site/sub', purge => 0, notify => {},                    mode => '0750' },
	],
	'dirs, with subdirs, purge only on the declared one'
);

foreach my $bad (
	[ { '/srv/x/' => { source   => 'nope/' } },  qr/nothing is synced under files\/nope\// ],
	[ { '/srv/x/' => { template => 'clash/' } }, qr/\/srv\/x\/x comes from both/ ],
	[
		{ '/srv/x/' => { source => 'site/' }, '/srv/x/sub' => { source => 'motd' } },
		qr/\/srv\/x\/sub is both a file and a dir/
	],
	)
{
	ok( !eval { $files->build_deploy( vars => { files => $bad->[0] }, instance => {} ); 1 }, 'dir deploy refused' );
	like( $EVAL_ERROR, $bad->[1], 'saying why: ' . $bad->[1] );
} ## end foreach my $bad ( [ { '/srv/x/' => { source => ...}}])

# confirm, on files and dirs, given to the files and the dir entry
is_deeply(
	[
		$V->(
			{
				'/etc/pf.conf' => { source => 'motd',  confirm => 60 },
				'/srv/site/'   => { source => 'site/', confirm => 3600 }
			}
		)
	],
	[],
	'confirm on a file and a dir'
);
foreach my $bad_confirm ( 0, 3601, '1.5', 'soon', [60] ) {
	like(
		join( '; ', $V->( { '/etc/pf.conf' => { source => 'motd', confirm => $bad_confirm } } ) ),
		qr/\/etc\/pf.conf confirm must be a whole number of seconds, 1 to 3600/,
		'bad confirm refused'
	);
}
my $confirm_deploy = $files->build_deploy(
	vars => {
		files => {
			'/etc/pf.conf' => { source => 'motd', confirm => '60' },
			'/etc/motd'    => { source => 'motd' },
			'/srv/site/'   => { source => 'site/', purge => JSON::true(), confirm => 120 },
		}
	},
	instance => {}
);
is_deeply(
	{ map { $_->{path} => $_->{confirm} } @{ $confirm_deploy->{files} } },
	{ '/etc/motd' => undef, '/etc/pf.conf' => 60, '/srv/site/index.html' => 120, '/srv/site/sub/a.html' => 120 },
	'confirm on files, a number, and expanded from the dir'
);
ok( !exists( $confirm_deploy->{files}[0]{confirm} ), 'not there when not given' );
is_deeply(
	{ map { $_->{path} => $_->{confirm} } @{ $confirm_deploy->{dirs} } },
	{ '/srv/site' => 120, '/srv/site/sub' => undef },
	'confirm on the dir entry, so purged files are covered'
);
is_deeply(
	[
		map { [ $_->{path}, $_->{status}, $_->{why} ] } @{
			$M->can('file_drift')->(
				files => $dir_deploy->{files},
				dirs  => $dir_deploy->{dirs},
				have  => [
					{ path => '/srv/site/sub/a.html', sha256 => $dir_deploy->{files}[3]{sha256}, mode => '0640' },
					{ path => '/srv/site/stray',      sha256 => 'x' },
					{ path => '/etc/conf.d/stray',    sha256 => 'x' },
				],
				known => 1
			)
		}
	],
	[
		[ '/etc/conf.d/a.conf',   'drift', "missing, or not in the agent's file_paths" ],
		[ '/etc/conf.d/raw.txt',  'drift', "missing, or not in the agent's file_paths" ],
		[ '/srv/site/index.html', 'drift', "missing, or not in the agent's file_paths" ],
		[ '/srv/site/stray',      'drift', 'not declared, so purged from /srv/site/' ],
		[ '/srv/site/sub/a.html', 'ok',    undef ],
	],
	'drift lists what a purge would delete, only under purged dirs'
);
remove_tree( "$dir/files/site", "$dir/templates/conf.d", "$dir/templates/clash" );
$files->sync;

# drift against the inventory
my $have = [
	{
		path        => '/etc/motd',
		sha256      => sha256_hex("welcome back\n"),
		mode        => '0600',
		owner       => 'root',
		owner_group => 'wheel'
	},
	{
		path        => '/etc/nginx/nginx.conf',
		sha256      => sha256_hex("worker_processes 4;\n"),
		mode        => '0644',
		owner       => 'root',
		owner_group => 'wheel'
	},
	{ path => '/etc/old', sha256 => 'x', mode => '0644', owner => 'root', owner_group => 'wheel' },
];
is_deeply(
	{
		map { $_->{path} => [ $_->{status}, $_->{why} ] }
			@{ $M->can('file_drift')->( files => $deploy->{files}, have => $have, known => 1 ) }
	},
	{
		'/etc/motd'             => [ 'drift', 'mode is 0600' ],
		'/etc/nginx/nginx.conf' => [ 'ok',    undef ],
		'/etc/old'              => [ 'drift', 'present' ],
	},
	'drift'
);
my $grouped = [ { path => '/etc/motd', state => 'present', sha256 => 'y', owner => 'www', group => 'www' } ];
is(
	$M->can('file_drift')->( files => $grouped, have => $have, known => 1 )->[0]{why},
	'contents differ, owner is root, group is wheel',
	'drift says each difference'
);
is(
	$M->can('file_drift')
		->( files => [ { path => '/x', state => 'present', sha256 => 'y' } ], have => [], known => 1 )->[0]{why},
	"missing, or not in the agent's file_paths",
	'missing'
);
is( $M->can('file_drift')->( files => $grouped, have => [], known => 0 )->[0]{status},
	'unknown', 'no inventory is unknown' );

# the agent's file_paths
is_deeply(
	{
		map { $_->{path} => [ $_->{status}, $_->{why} ] } @{
			$M->can('file_drift')->(
				files      => $deploy->{files},
				have       => $have,
				known      => 1,
				file_paths => [ '/etc/motd', '/etc/nginx/**' ]
			)
		}
	},
	{
		'/etc/motd'             => [ 'drift',   'mode is 0600' ],
		'/etc/nginx/nginx.conf' => [ 'ok',      undef ],
		'/etc/old'              => [ 'unknown', "not in the agent's file_paths, so it neither reports nor deploys it" ],
	},
	'one outside the agent\'s file_paths is unknown'
);
my $regex = $M->can('file_paths_regex')->( [ '/usr/local/etc/nginx/**', '/etc/*.conf', '/etc/motd?' ] );
ok( '/usr/local/etc/nginx/sites/a.conf' =~ $regex, '** across parts' );
ok( '/etc/a.conf' =~ $regex,                       '* within a part' );
ok( '/etc/x/a.conf' !~ $regex,                     '* not across parts' );
ok( '/etc/motd1' =~ $regex,                         '? one character' );
is( $M->can('file_paths_regex')->( [] ), undef, 'no globs' );
is_deeply(
	[
		$M->can('outside_file_paths')
			->( [ { path => '/etc/motd' }, { path => '/etc/ssh/sshd_config' }, { path => '/etc/motd' } ], ['/etc/motd'] )
	],
	['/etc/ssh/sshd_config'],
	'outside'
);
is_deeply( [ $M->can('outside_file_paths')->( [ { path => '/etc/motd' } ], [] ) ], ['/etc/motd'], 'none covers nothing' );

done_testing;
