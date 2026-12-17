#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf::Util;
use System::InvAndConf::Packages;
use System::InvAndConf::Packages::Inventory::Interpreters;
use System::InvAndConf::Packages::Inventory::LanguageModules;
use System::InvAndConf::Packages::Inventory::Owners;

my $I = 'System::InvAndConf::Packages::Inventory::Interpreters';
my $L = 'System::InvAndConf::Packages::Inventory::LanguageModules';

# helpers
is( System::InvAndConf::Packages::Inventory::Interpreters::language_version('3.11.13'), '3.11', 'language_version' );
is( System::InvAndConf::Packages::Inventory::Interpreters::language_version(undef),     undef,  'no version' );
is( System::InvAndConf::Packages::Inventory::Interpreters::version_from_name('/usr/bin/php8.3'),
	'8.3', 'version from a name' );
is( System::InvAndConf::Packages::Inventory::Interpreters::version_from_name('/usr/bin/php'),
	undef, 'name without one' );
is( System::InvAndConf::Packages::Inventory::Interpreters::parse_version("5.40.1\n"),   '5.40.1', 'parse_version' );
is( System::InvAndConf::Packages::Inventory::Interpreters::parse_version("Python 3\n"), undef,    'not a version' );

# a root, read without running anything
my $root = tempdir( CLEANUP => 1 );
make_path( $root . '/usr/bin', $root . '/etc/alternatives' );
foreach my $file (qw(python3.12 php8.3 perl)) {
	open( my $fh, '>', $root . '/usr/bin/' . $file ) or die($OS_ERROR);
	close($fh);
}
symlink( 'python3.12',                 $root . '/usr/bin/python3' )      or die($OS_ERROR);
symlink( '/usr/bin/php8.3',            $root . '/etc/alternatives/php' ) or die($OS_ERROR);
symlink( '../../etc/alternatives/php', $root . '/usr/bin/php' )          or die($OS_ERROR);
is_deeply(
	$I->collect( target => { root => $root } ),
	[
		{
			name             => 'perl',
			path             => '/usr/bin/perl',
			target           => '/usr/bin/perl',
			version          => undef,
			language         => 'perl',
			language_version => undef,
		},
		{
			name             => 'python3',
			path             => '/usr/bin/python3',
			target           => '/usr/bin/python3.12',
			version          => undef,
			language         => 'python',
			language_version => '3.12',
		},
		{
			name             => 'php',
			path             => '/usr/bin/php',
			target           => '/usr/bin/php8.3',
			version          => undef,
			language         => 'php',
			language_version => '8.3',
		},
	],
	'root, symlinks followed within it, versions from names'
);

# a jail, via jexec
{
	no warnings qw(redefine once);
	my @ran;
	local *System::InvAndConf::Util::run_command = sub {
		my $command = join( ' ', @_ );
		push( @ran, $command );
		return "/usr/local/bin/python3\n"    if $command eq 'jexec www /usr/bin/which python3';
		return "/usr/local/bin/python3.11\n" if $command eq 'jexec www /bin/realpath /usr/local/bin/python3';
		return "3.11.13\n"                   if $command =~ m{\Ajexec www /usr/local/bin/python3\.11 -c };
		return "/usr/local/bin/python\n"     if $command eq 'jexec www /usr/bin/which python';
		return "/usr/local/bin/python2.7\n"  if $command eq 'jexec www /bin/realpath /usr/local/bin/python';
		return "2.7.18\n"                    if $command =~ m{\Ajexec www /usr/local/bin/python2\.7 -c };
		return undef;
	}; ## end *System::InvAndConf::Util::run_command = sub
	is_deeply(
		$I->collect( target => { jail => 'www' }, os => 'freebsd' ),
		[
			{
				name             => 'python3',
				path             => '/usr/local/bin/python3',
				target           => '/usr/local/bin/python3.11',
				version          => '3.11.13',
				language         => 'python',
				language_version => '3.11',
			}
		],
		'jail via jexec, python 2 left out'
	);
	is( $I->collect( target => { jail => 'www' }, os => 'linux' ), undef, 'jails only on FreeBSD' );
}

# parsers
is_deeply(
	[
		System::InvAndConf::Packages::Inventory::LanguageModules::parse_perl(
			"App::cpanminus\t1.7047\t/usr/local/lib/perl5/site_perl/App/cpanminus.pm\nFoo\t\t\n")
	],
	[
		{
			module  => 'App::cpanminus',
			version => '1.7047',
			path    => '/usr/local/lib/perl5/site_perl/App/cpanminus.pm'
		},
		{ module => 'Foo', version => undef, path => undef },
	],
	'parse_perl'
);
is_deeply(
	[
		System::InvAndConf::Packages::Inventory::LanguageModules::parse_python(
			'[["requests","2.32.3","/a/requests-2.32.3.dist-info/METADATA"],["Requests","1.0",null],[null,"1",null]]')
	],
	[ { module => 'requests', version => '2.32.3', path => '/a/requests-2.32.3.dist-info/METADATA' } ],
	'parse_python, first of each kept'
);
is_deeply( [ System::InvAndConf::Packages::Inventory::LanguageModules::parse_python('nope') ], [], 'bad JSON' );
is_deeply(
	[
		System::InvAndConf::Packages::Inventory::LanguageModules::parse_php_modules(
			"[PHP Modules]\nCore\nintl\nredis\n\n[Zend Modules]\nZend OPcache\n")
	],
	[ 'core', 'intl', 'redis', 'zend opcache' ],
	'parse_php_modules'
);

# the host, owners deciding package or manual
my @interpreters = (
	{ name => 'perl',    language => 'perl',   language_version => '5.40', target => '/usr/bin/perl' },
	{ name => 'python3', language => 'python', language_version => '3.13', target => '/usr/bin/python3.13' },
	{ name => 'python',  language => 'python', language_version => '3.13', target => '/usr/bin/python3.13' },
	{ name => 'php',     language => 'php',    language_version => '8.3',  target => '/usr/bin/php8.3' },
);
{
	no warnings qw(redefine once);
	my %python_runs;
	local *System::InvAndConf::Util::run_command = sub {
		my ( $command, @args ) = @_;
		if ( $command eq '/usr/bin/perl' ) {
			return "App::cpanminus\t1.7047\t/usr/local/share/perl/5.40.1/App/cpanminus.pm\n";
		}
		if ( $command eq '/usr/bin/python3.13' ) {
			$python_runs{$command}++;
			return '[["requests","2.32.3","/usr/lib/python3/dist-packages/requests-2.32.3.dist-info/METADATA"],'
				. '["httpie","3.2.4","/usr/local/lib/python3.13/dist-packages/httpie-3.2.4.dist-info/METADATA"]]';
		}
		if ( $command eq '/usr/bin/php8.3' ) {
			return "[PHP Modules]\nCore\nintl\nredis\n\n[Zend Modules]\nZend OPcache\n" if $args[0] eq '-m';
			return "[PHP Modules]\nCore\n"                                              if $args[0] eq '-n';
			return "/usr/lib/php/20230831\n"                                            if $args[0] eq '-r';
		}
		return undef;
	}; ## end *System::InvAndConf::Util::run_command = sub
	my @asked;
	local *System::InvAndConf::Packages::Inventory::Owners::collect = sub {
		my ( $class, %opts ) = @_;
		push( @asked, @{ $opts{paths} } );
		return {
			'/usr/lib/python3/dist-packages/requests-2.32.3.dist-info/METADATA' => 'python3-requests',
			'/usr/lib/php/20230831/intl.so'                                     => 'php8.3-intl',
			'/usr/lib/php/20230831/opcache.so'                                  => 'php8.3-opcache',
		};
	};
	my $modules = $L->collect( interpreters => \@interpreters, os => 'linux' );
	is_deeply(
		$modules,
		[
			{
				language         => 'perl',
				language_version => '5.40',
				module           => 'App::cpanminus',
				version          => '1.7047',
				path             => '/usr/local/share/perl/5.40.1/App/cpanminus.pm',
				source           => 'manual'
			},
			{
				language         => 'python',
				language_version => '3.13',
				module           => 'httpie',
				version          => '3.2.4',
				path             => '/usr/local/lib/python3.13/dist-packages/httpie-3.2.4.dist-info/METADATA',
				source           => 'manual'
			},
			{
				language         => 'php',
				language_version => '8.3',
				module           => 'core',
				version          => undef,
				path             => undef,
				source           => 'core'
			},
			{
				language         => 'php',
				language_version => '8.3',
				module           => 'redis',
				version          => undef,
				path             => '/usr/lib/php/20230831/redis.so',
				source           => 'manual'
			},
		],
		'only what no package owns, and core'
	);
	is( $python_runs{'/usr/bin/python3.13'}, 1, 'the same python is done once' );
	ok( grep( { $_ eq '/usr/lib/php/20230831/opcache.so' } @asked ), 'Zend OPcache is opcache.so' );

	# owners not known
	local *System::InvAndConf::Packages::Inventory::Owners::collect = sub { return undef };
	my $unknown = $L->collect( interpreters => [ $interpreters[0] ], os => 'linux' );
	is( $unknown->[0]{source}, 'unknown', 'unknown when owners can not be told' );
	$unknown = $L->collect( collected => { packages => { interpreters => [ $interpreters[0] ] } }, os => 'linux' );
	is( $unknown->[0]{source}, 'unknown', 'interpreters from the report so far' );
}
is( $L->collect( target => { root => $root } ), undef, 'roots are not done' );

# Packages->collect has the interpreters in the report for language_modules
{
	no warnings qw(redefine once);
	my $given;
	local *System::InvAndConf::Packages::Inventory::Interpreters::collect    = sub { return [ $interpreters[0] ] };
	local *System::InvAndConf::Packages::Inventory::LanguageModules::collect = sub {
		my ( $class, %opts ) = @_;
		$given = System::InvAndConf::Area::found( $opts{collected}, 'packages.interpreters' );
		return [];
	};
	my $packages
		= System::InvAndConf::Packages->collect( want => [qw(packages.interpreters packages.language_modules)] );
	is_deeply( $given,                        [ $interpreters[0] ], 'language_modules sees the interpreters' );
	is_deeply( $packages->{language_modules}, [],                   'and collected' );
}

# a json.py in the cwd, as python -c puts it first in sys.path, not run
SKIP: {
	my $python = System::InvAndConf::Util::find_in_path('python3');
	skip( 'no python3', 1 ) if !defined($python);
	my $dir = tempdir( CLEANUP => 1 );
	open( my $planted, '>', $dir . '/json.py' ) or die $OS_ERROR;
	print {$planted} "raise SystemExit('planted')\n";
	close($planted);
	chdir($dir) or die $OS_ERROR;
	my $output = System::InvAndConf::Util::run_command( $python, '-c',
		$System::InvAndConf::Packages::Inventory::LanguageModules::PYTHON_CODE );
	chdir('/');
	ok( defined($output) && $output =~ /\A\[/, 'a json.py in the cwd is not imported' );
} ## end SKIP:

done_testing;
