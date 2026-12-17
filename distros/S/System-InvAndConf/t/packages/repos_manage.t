#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp  qw(tempdir);
use File::Path  qw(make_path);
use File::Slurp ();
use System::InvAndConf::Packages::Inventory::Repos;
use System::InvAndConf::Packages::Config::Repos;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Debian;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::RHEL;
use System::InvAndConf::Packages::Inventory::Repos::backends::Linux::Alpine;
use System::InvAndConf::Packages::Config::Repos::backends::FreeBSD;
use System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian;

my $M   = 'System::InvAndConf::Packages::Config::Repos';
my $PGP = "-----BEGIN PGP PUBLIC KEY BLOCK-----\n\nmQINBGQ1\nabcd\n=WXYZ\n-----END PGP PUBLIC KEY BLOCK-----\n";
my $PEM
	= "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEA\nqwerty==\n-----END PUBLIC KEY-----\n";

my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
my $read = sub { return File::Slurp::read_file( $root . $_[0], err_mode => 'quiet' ) };

# Plans for a family against the repos under the temp root, as root.
my $plan = sub {
	my ( $family, %opts ) = @_;
	my $class = 'System::InvAndConf::Packages::Inventory::Repos::backends::Linux::'
		. { debian => 'Debian', rhel => 'RHEL', alpine => 'Alpine' }->{$family};
	my $facts = {
		family      => $family,
		root        => 1,
		fs_root     => $root,
		repos       => $class->collect( target => { root => $root } ) // [],
		repos_known => 1,
	};
	return $M->plan( os => 'linux', family => $family, facts => $facts, %opts );
}; ## end $plan = sub
my $error = sub {
	my (@args) = @_;
	eval { $plan->(@args) };
	return $EVAL_ERROR;
};

# functions
is( System::InvAndConf::Packages::Config::Repos::valid_repo_name('epel'),       1, 'valid name' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_name('v3.20/main'), 1, 'valid with /' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_name('../x'),       0, 'no ..' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_name('-x'),         0, 'no leading -' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_url('https://x.example.com/el$releasever'),
	1, 'url with variable' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_url('pkg+https://pkg.example.com/${ABI}'), 1, 'pkg+https' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_url('https://x/ y'), 0,              'whitespace' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_url('https://x/"y'), 0,              'quote' );
is( System::InvAndConf::Packages::Config::Repos::valid_repo_url('gopher://x'),   0,              'scheme' );
is( System::InvAndConf::Packages::Config::Repos::key_kind($PGP),                 'pgp',          'pgp key' );
is( System::InvAndConf::Packages::Config::Repos::key_kind($PEM),                 'pem',          'pem key' );
is( System::InvAndConf::Packages::Config::Repos::key_kind( "x\n" . $PGP ),       undef,          'junk before' );
is( System::InvAndConf::Packages::Config::Repos::key_kind( $PGP . $PGP ),        undef,          'two keys' );
is( System::InvAndConf::Steps::line_diff( "a\nb\nc\n", "a\nx\nc\nd\n" ),         "-b\n+x\n+d\n", 'line_diff' );

# Debian add
my $docker = $plan->(
	'debian',
	action     => 'add',
	name       => 'docker',
	url        => 'https://download.docker.com/linux/debian',
	suites     => ['trixie'],
	components => ['stable'],
	key        => $PGP,
);
is_deeply(
	[ map { $_->{group} } @{ $docker->{steps} } ],
	[ ('repos') x @{ $docker->{steps} } ],
	'all in the repos group'
);
is_deeply(
	[ map { $_->{name} . ' ' . substr( $_->{path}, length($root) ) } @{ $docker->{steps} } ],
	[
		'write /etc/apt/keyrings/dangernoodle-docker.asc',
		'write /etc/apt/sources.list.d/dangernoodle-docker.sources'
	],
	'Debian add steps, the old key not there to delete'
);
is(
	$docker->{steps}[1]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\nTypes: deb\nURIs: https://download.docker.com/linux/debian\n"
		. "Suites: trixie\nComponents: stable\nSigned-By: /etc/apt/keyrings/dangernoodle-docker.asc\n",
	'deb822 written'
);
is( $docker->{updated}, 0, 'new' );
ok( $M->apply($docker)->{ok}, 'applied' );
is( $read->('/etc/apt/keyrings/dangernoodle-docker.asc'), $PGP, 'key written' );

my $again = $plan->(
	'debian',
	action     => 'add',
	name       => 'docker',
	url        => 'https://download.docker.com/linux/debian',
	suites     => ['trixie'],
	components => ['stable'],
	key        => $PGP,
);
is_deeply( $again->{steps},   [],                                               'adding again changes nothing' );
is_deeply( $again->{skipped}, [ { name => 'docker', why => 'already added' } ], 'already added' );
is( $M->changes( undef, undef, $again ), "skipped docker, already added\n", 'changes for skipped' );

my $unsigned = $plan->(
	'debian',
	action         => 'add',
	name           => 'docker',
	url            => 'https://download.docker.com/linux/debian',
	suites         => ['trixie'],
	components     => ['stable'],
	allow_unsigned => 1,
);
is( $unsigned->{updated}, 1, 'update of a managed repo' );
is_deeply( [ map { $_->{name} } @{ $unsigned->{steps} } ], [ 'write', 'delete' ], 'rewrite, old key deleted' );
like( $unsigned->{steps}[0]{content}, qr/^Trusted: yes$/m, 'unsigned is Trusted' );

like(
	$error->( 'debian', action => 'add', name => 'x', url => 'https://x', suites => ['trixie'] ),
	qr/need components/,
	'components needed'
);
like(
	$error->(
		'debian',
		action     => 'add',
		name       => 'x',
		url        => 'https://x',
		suites     => ['./'],
		components => ['main']
	),
	qr/path can not have components/,
	'path suite without components'
);
like(
	$error->(
		'debian',
		action     => 'add',
		name       => 'x',
		url        => 'https://x',
		suites     => ['a'],
		components => ['b'],
		priority   => 5
	),
	qr/no priority/,
	'no priority for apt'
);
like(
	$error->(
		'debian',
		action     => 'add',
		name       => 'x',
		url        => 'https://x',
		suites     => ['a'],
		components => ['b'],
		key        => $PEM
	),
	qr/not an ASCII armored OpenPGP/,
	'wrong key kind'
);
like(
	$error->(
		'debian',
		action         => 'add',
		name           => 'x',
		url            => 'https://x',
		suites         => ['a'],
		components     => ['b'],
		key            => $PGP,
		allow_unsigned => 1
	),
	qr/can not be given with allow_unsigned/,
	'key and unsigned'
);
like(
	$error->( 'debian', action => 'add', name => 'x/y', url => 'https://x', suites => ['a'], components => ['b'] ),
	qr/can not be added/,
	'no / to add'
);
like(
	$error->( 'debian', action => 'add', name => 'x', url => 'https://x', suites => ['a;b'], components => ['b'] ),
	qr/suite "a;b" is not valid/,
	'bad suite'
);
like( $error->( 'debian', action => 'nuke', name => 'x' ), qr/is not add, remove/, 'bad action' );

# Debian enable, disable, remove
$write->(
	'/etc/apt/sources.list.d/vendor.list',
	"# vendor\ndeb https://vendor.example.com/apt stable main\n# deb https://old.example.com x y\n"
);
like(
	$error->(
		'debian',
		action     => 'add',
		name       => 'vendor',
		url        => 'https://x',
		suites     => ['a'],
		components => ['b']
	),
	qr/not added by dangernoodle/,
	'adding over an unmanaged repo'
);
like(
	$error->( 'debian', action => 'remove', name => 'vendor' ),
	qr/only those can be removed/,
	'unmanaged not removed'
);
my $disable = $plan->( 'debian', action => 'disable', name => 'vendor' );
is(
	$disable->{steps}[0]{content},
	"# vendor\n#dangernoodle-disabled# deb https://vendor.example.com/apt stable main\n# deb https://old.example.com x y\n",
	'one line disabled with marker'
);
like(
	System::InvAndConf::Steps::describe_step( $disable->{steps}[0] ),
	qr/\A edit\ .*vendor\.list\n -deb\ .*\n \+\#dangernoodle-disabled\#\ deb /x,
	'described as a diff'
);
ok( $M->apply($disable)->{ok}, 'applied' );
is_deeply(
	$plan->( 'debian', action => 'disable', name => 'vendor' )->{skipped},
	[ { name => 'vendor', why => 'already disabled' } ],
	'already disabled'
);
my $enable = $plan->( 'debian', action => 'enable', name => 'vendor' );
is(
	$enable->{steps}[0]{content},
	"# vendor\ndeb https://vendor.example.com/apt stable main\n# deb https://old.example.com x y\n",
	'only marked lines enabled'
);
$write->( '/etc/apt/sources.list.d/vendor.list', "changed\n" );
my $result = $M->apply($enable);
is( $result->{ok}, 0, 'edit refused if changed since planned' );
like( $result->{steps}[0]{output}, qr/changed since the plan was made/, 'and says so' );

is(
	System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian::set_enabled(
		"Types: deb\nURIs: https://a\n\n# c\nTypes: deb\nEnabled: yes\nURIs: https://b\n",
		0, 1
	),
	"Enabled: no\nTypes: deb\nURIs: https://a\n\n# c\nTypes: deb\nEnabled: no\nURIs: https://b\n",
	'deb822 disabled, added or changed'
);
is(
	System::InvAndConf::Packages::Config::Repos::backends::Linux::Debian::set_enabled(
		"Types: deb\nURIs: https://a\n",
		1, 1
	),
	"Types: deb\nURIs: https://a\n",
	'deb822 enabled without Enabled is left'
);

is_deeply(
	$plan->( 'debian', action => 'enable', name => 'nope' )->{skipped},
	[ { name => 'nope', why => 'not present' } ],
	'not present'
);

my $remove = $plan->( 'debian', action => 'remove', name => 'docker' );
is_deeply(
	[ map { $_->{name} . ' ' . substr( $_->{path}, length($root) ) } @{ $remove->{steps} } ],
	[
		'delete /etc/apt/sources.list.d/dangernoodle-docker.sources',
		'delete /etc/apt/keyrings/dangernoodle-docker.asc'
	],
	'remove'
);
ok( $M->apply($remove)->{ok},                                          'removed' );
ok( !-e $root . '/etc/apt/sources.list.d/dangernoodle-docker.sources', 'file gone' );
my $before = [ { name => 'docker', url => 'https://x', enabled => 1 } ];
is( $M->changes( $before, [],      $remove ), "removed docker\n",     'changes for remove' );
is( $M->changes( $before, $before, $remove ), "not removed docker\n", 'changes when it did not take' );

# dry run, refresh, and root
$write->( '/etc/apt/sources.list', "deb http://deb.debian.org/debian trixie main\n" );
my $dry = $plan->( 'debian', action => 'disable', name => 'sources.list', dry_run => 1, refresh => 1 );
is_deeply( $dry->{steps},                               [],                    'dry run has no steps' );
is_deeply( [ map { $_->{name} } @{ $dry->{not_run} } ], [ 'edit', 'refresh' ], 'all in not_run, with refresh' );
like(
	$error->(
		'debian',
		action => 'disable',
		name   => 'sources.list',
		facts  => { root => 0, repos_known => 1, fs_root => '', repos => [] }
	),
	qr/need to run as root/,
	'root needed'
);
like(
	$error->( 'debian', action => 'disable', name => 'x', target => { root => '/x' } ),
	qr/a root can not be managed/,
	'no root targets'
);
like(
	$error->( 'debian', action => 'disable', name => 'x', target => { jail => 'www' } ),
	qr/only managed on FreeBSD/,
	'no jails on Linux'
);
eval {
	$M->plan(
		os     => 'linux',
		family => 'arch',
		action => 'disable',
		name   => 'core',
		facts  => { family => 'arch', root => 1 }
	);
};
like( $EVAL_ERROR, qr/not supported for arch/, 'Arch refused' );

# RHEL
$write->(
	'/etc/yum.repos.d/epel.repo', "[epel]\nname=EPEL\nmetalink=https://x\ngpgcheck=1\n\n[epel-testing]\nenabled=0\n"
);
my $rhel = $plan->( 'rhel', action => 'disable', name => 'epel' );
is(
	$rhel->{steps}[0]{content},
	"[epel]\nenabled=0\nname=EPEL\nmetalink=https://x\ngpgcheck=1\n\n[epel-testing]\nenabled=0\n",
	'enabled added to the section'
);
$rhel = $plan->( 'rhel', action => 'enable', name => 'epel-testing' );
is(
	$rhel->{steps}[0]{content},
	"[epel]\nname=EPEL\nmetalink=https://x\ngpgcheck=1\n\n[epel-testing]\nenabled=1\n",
	'enabled changed'
);
my $vendor = $plan->(
	'rhel',
	action   => 'add',
	name     => 'vendor',
	url      => 'https://vendor.example.com/el/$releasever',
	url_type => 'mirrorlist',
	key      => $PGP,
	priority => 10
);
is(
	$vendor->{steps}[1]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\n[vendor]\nname=vendor\nmirrorlist=https://vendor.example.com/el/\$releasever\n"
		. "enabled=1\ngpgcheck=1\ngpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-dangernoodle-vendor\npriority=10\n",
	'RHEL repo file'
);
like( $error->( 'rhel', action => 'add', name => 'v', url => 'https://x', priority => 100 ),
	qr/1 to 99/, 'priority range' );
like(
	$error->( 'rhel', action => 'add', name => 'v', url => 'https://x', url_type => 'mirror' ),
	qr/is not baseurl, or mirrorlist, or metalink/,
	'url type'
);
like(
	$error->( 'rhel', action => 'add', name => 'v', url => 'https://x', suites => ['a'] ),
	qr/only for apt/,
	'no suites'
);

# Alpine
$write->(
	'/etc/apk/repositories',
	"https://dl-cdn.alpinelinux.org/alpine/v3.20/main\n#https://dl-cdn.alpinelinux.org/alpine/v3.20/community\n"
);
my $community = $plan->( 'alpine', action => 'enable', name => 'v3.20/community' );
is(
	$community->{steps}[0]{content},
	"https://dl-cdn.alpinelinux.org/alpine/v3.20/main\nhttps://dl-cdn.alpinelinux.org/alpine/v3.20/community\n",
	'Alpine enable'
);
like(
	$error->( 'alpine', action => 'add', name => 'local', url => 'https://x', key => $PEM ),
	qr/needs key_name/,
	'key needs key_name'
);
like(
	$error->( 'alpine', action => 'add', name => 'local', url => 'https://x', allow_unsigned => 1 ),
	qr/always checks/,
	'never unsigned'
);
my $local = $plan->(
	'alpine',
	action   => 'add',
	name     => 'local',
	url      => 'https://pkg.example.com/alpine/main',
	key      => $PEM,
	key_name => 'local-5f8a.rsa.pub'
);
is_deeply( [ map { $_->{name} } @{ $local->{steps} } ], [ 'write', 'edit' ], 'Alpine add steps' );
ok( $M->apply($local)->{ok}, 'applied' );
is(
	$read->('/etc/apk/repositories'),
	"https://dl-cdn.alpinelinux.org/alpine/v3.20/main\n#https://dl-cdn.alpinelinux.org/alpine/v3.20/community\n"
		. "# dangernoodle local key=local-5f8a.rsa.pub\nhttps://pkg.example.com/alpine/main\n",
	'appended with marker'
);
my $disable_local = $plan->( 'alpine', action => 'disable', name => 'local' );
like(
	$disable_local->{steps}[0]{content},
	qr/\n# dangernoodle local key=local-5f8a.rsa.pub\n#https:\/\/pkg.example.com\/alpine\/main\n\z/,
	'managed disabled'
);
$write->( '/etc/apk/keys/other.rsa.pub', "x\n" );
like(
	$error->(
		'alpine',
		action   => 'add',
		name     => 'other',
		url      => 'https://x',
		key      => $PEM,
		key_name => 'other.rsa.pub'
	),
	qr/already exists with other contents/,
	'foreign key file kept'
);
my $remove_local = $plan->( 'alpine', action => 'remove', name => 'local' );
ok( $M->apply($remove_local)->{ok}, 'removed' );
is(
	$read->('/etc/apk/repositories'),
	"https://dl-cdn.alpinelinux.org/alpine/v3.20/main\n#https://dl-cdn.alpinelinux.org/alpine/v3.20/community\n",
	'block removed'
);
ok( !-e $root . '/etc/apk/keys/local-5f8a.rsa.pub', 'its key deleted' );
# a repo of a one part path, named by it, and so toggled
{
	my $repositories = $read->('/etc/apk/repositories');
	$write->( '/etc/apk/repositories', $repositories . "/packages\n" );
	my $disable_packages = $plan->( 'alpine', action => 'disable', name => 'packages' );
	like( $disable_packages->{steps}[0]{content}, qr/\n#\/packages\n\z/, 'a one part path disabled by its name' );
	$write->( '/etc/apk/repositories', $repositories );
}
# a line spaced out by hand
{
	my $repositories = $read->('/etc/apk/repositories');
	$write->(
		'/etc/apk/repositories', $repositories . "\@testing   https://dl-cdn.alpinelinux.org/alpine/edge/testing\n"
	);
	my $disable_testing = $plan->( 'alpine', action => 'disable', name => 'testing' );
	like(
		$disable_testing->{steps}[0]{content},
		qr/\n#\@testing https:\/\/dl-cdn\.alpinelinux\.org\/alpine\/edge\/testing\n\z/,
		'a line with more than one space disabled'
	);
	$write->(
		'/etc/apk/repositories',
		$repositories . "#  \@testing\thttps://dl-cdn.alpinelinux.org/alpine/edge/testing\n"
	);
	my $enable_testing = $plan->( 'alpine', action => 'enable', name => 'testing' );
	like(
		$enable_testing->{steps}[0]{content},
		qr/\n\@testing https:\/\/dl-cdn\.alpinelinux\.org\/alpine\/edge\/testing\n\z/,
		'and enabled'
	);
	$write->( '/etc/apk/repositories', $repositories );
}

# FreeBSD
my $F       = 'System::InvAndConf::Packages::Config::Repos::backends::FreeBSD';
my %freebsd = ( fs_root => $root, facts => {} );
is(
	$M->_check_add( $F, url => 'pkg+https://pkg.example.com/${ABI}' )->{url},
	'pkg+https://pkg.example.com/${ABI}',
	'pkg+ taken for pkg'
);
foreach my $family (qw(debian rhel alpine)) {
	like(
		$error->(
			$family,
			action     => 'add',
			name       => 'x',
			url        => 'pkg+https://pkg.example.com/x',
			suites     => ['trixie'],
			components => ['main']
		),
		qr/is pkg\+, which is only for pkg/,
		'pkg+ refused on ' . $family
	);
} ## end foreach my $family (qw(debian rhel alpine))
is_deeply(
	[ $F->toggle_steps( %freebsd, name => 'FreeBSD', repo => { managed => 0 }, enable => 0 ) ],
	[
		{
			name    => 'write',
			path    => $root . '/usr/local/etc/pkg/repos/FreeBSD.conf',
			content => "FreeBSD: { enabled: no }\n",
			mode    => oct('0644')
		}
	],
	'FreeBSD override written'
);
$write->( '/usr/local/etc/pkg/repos/FreeBSD.conf', "FreeBSD: { enabled: no }\n" );
is(
	( $F->toggle_steps( %freebsd, name => 'FreeBSD', repo => { managed => 0 }, enable => 1 ) )[0]{content},
	"FreeBSD: { enabled: yes }\n",
	'override changed'
);
$write->( '/usr/local/etc/pkg/repos/local.conf', "local: {\n  url: \"file:///x\",\n}\n" );
is(
	( $F->toggle_steps( %freebsd, name => 'local', repo => { managed => 0 }, enable => 0 ) )[0]{content},
	"local: { enabled: no,\n  url: \"file:///x\",\n}\n",
	'enabled added'
);
$write->( '/usr/local/etc/pkg/repos/both.conf', "both: { url: \"x\" }\nother: { url: \"y\" }\n" );
eval { $F->toggle_steps( %freebsd, name => 'both', repo => { managed => 0 }, enable => 0 ) };
like( $EVAL_ERROR, qr/sets up both, other/, 'refused when it sets up others' );
my @add = $F->add_steps(
	%freebsd,
	name     => 'mine',
	url      => 'pkg+https://pkg.example.com/${ABI}',
	key      => $PEM,
	priority => 5
);
is(
	$add[1]{content},
	"# Managed by DangerNoodle, changes here are overwritten.\nmine: {\n  url: \"pkg+https://pkg.example.com/\${ABI}\",\n  mirror_type: \"srv\",\n"
		. "  signature_type: \"pubkey\",\n  pubkey: \"/usr/local/etc/pkg/keys/dangernoodle-mine.pub\",\n  enabled: yes,\n  priority: 5\n}\n",
	'FreeBSD repo config'
);
like(
	( $F->add_steps( %freebsd, name => 'mine', url => 'https://x' ) )[0]{content},
	qr/fingerprints: "\/usr\/share\/keys\/pkg"/,
	'system keys without one'
);

# a repo dir that is a symlink inside the target, as a jail could make
{
	my $jail_root = tempdir( CLEANUP => 1 );
	my $outside   = tempdir( CLEANUP => 1 );
	make_path( $jail_root . '/etc/apt' );
	symlink( $outside, $jail_root . '/etc/apt/sources.list.d' ) or die($OS_ERROR);
	my $facts = { family => 'debian', root => 1, fs_root => $jail_root, repos => [], repos_known => 1 };
	eval {
		$M->plan(
			os         => 'linux',
			family     => 'debian',
			facts      => $facts,
			action     => 'add',
			name       => 'x',
			url        => 'https://x',
			suites     => ['trixie'],
			components => ['main']
		);
	};
	like( $EVAL_ERROR, qr/is reached through a symlink inside the jail/, 'a symlink in the target refused' );
}

{
	my $A = 'System::InvAndConf::Packages::Config::Repos::backends::Linux::Alpine';
	ok(
		eval {
			$A->check_add( { key => $PEM, key_name => 'alpine-devel@lists.alpinelinux.org-6165ee59.rsa.pub' } );
			1;
		},
		'an apk key name with @ taken'
	);
	ok( !eval { $A->check_add( { key => $PEM, key_name => '../x.pub' } ); 1 }, 'but not a path' );
}

done_testing;
