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
use System::InvAndConf::Packages::Inventory::Proxy;

my $P = 'System::InvAndConf::Packages::Inventory::Proxy';

my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

{
	local $System::InvAndConf::Util::ROOT = $root;
	is_deeply( $P->collect, [], 'none set' );
	is( $P->collect( target => { jail => 'www' } ), undef, 'host only' );

	$write->( '/etc/dnf/dnf.conf', "[main]\ngpgcheck=1\nproxy=http://builder:se\@cret\@proxy.example.org:3128\n" );
	$write->(
		'/etc/yum.repos.d/extra.repo',
		"[extra]\nbaseurl=https://mirror.example.org/\nproxy=_none_\n[epel]\nproxy=https://proxy2.example.org:8443\n"
	);
	$write->(
		'/etc/sysconfig/proxy',
		qq{# comment\nPROXY_ENABLED="yes"\nHTTP_PROXY="http://proxy.example.org:3128"\nHTTPS_PROXY=""\nNO_PROXY="localhost, 127.0.0.1"\n}
	);
	$write->(
		'/usr/local/etc/pkg.conf',
		qq{ABI = "FreeBSD:14:amd64";\nPKG_ENV {\n    HTTP_PROXY: "http://proxy.example.org:3128",\n    no_proxy = "example.org,localhost"\n}\n}
	);
	$write->(
		'/etc/environment',
		qq{PATH="/usr/bin"\nexport https_proxy=http://proxy.example.org:3128\nno_proxy=localhost,.example.org\n}
	);

	is_deeply(
		$P->collect,
		[
			{
				tool       => 'dnf',
				scheme     => 'http',
				applies_to => undef,
				proxy      => 'http://proxy.example.org:3128',
				file       => '/etc/dnf/dnf.conf'
			},
			{
				tool       => 'dnf',
				scheme     => 'https',
				applies_to => 'epel',
				proxy      => 'https://proxy2.example.org:8443',
				file       => '/etc/yum.repos.d/extra.repo'
			},
			{
				tool       => 'environment',
				scheme     => 'https',
				applies_to => undef,
				proxy      => 'http://proxy.example.org:3128',
				file       => '/etc/environment'
			},
			{
				tool       => 'environment',
				scheme     => 'no',
				applies_to => undef,
				proxy      => 'localhost,.example.org',
				file       => '/etc/environment'
			},
			{
				tool       => 'pkg',
				scheme     => 'http',
				applies_to => undef,
				proxy      => 'http://proxy.example.org:3128',
				file       => '/usr/local/etc/pkg.conf'
			},
			{
				tool       => 'pkg',
				scheme     => 'no',
				applies_to => undef,
				proxy      => 'example.org,localhost',
				file       => '/usr/local/etc/pkg.conf'
			},
			{
				tool       => 'zypper',
				scheme     => 'http',
				applies_to => undef,
				proxy      => 'http://proxy.example.org:3128',
				file       => '/etc/sysconfig/proxy'
			},
			{
				tool       => 'zypper',
				scheme     => 'no',
				applies_to => undef,
				proxy      => 'localhost, 127.0.0.1',
				file       => '/etc/sysconfig/proxy'
			},
		],
		'every source, credentials stripped, _none_ and empty ones left out'
	);

	$write->( '/etc/sysconfig/proxy', qq{PROXY_ENABLED="no"\nHTTP_PROXY="http://proxy.example.org:3128"\n} );
	ok( !grep( { $_->{tool} eq 'zypper' } @{ $P->collect } ), 'zypper off when PROXY_ENABLED is no' );

	$write->( '/etc/environment', qq{http_proxy=builder:se\@cret\@proxy.example.org:3128\nno_proxy=a\@b\n} );
	is_deeply(
		[ map { $_->{proxy} } grep { $_->{tool} eq 'environment' } @{ $P->collect } ],
		[ 'proxy.example.org:3128', 'a@b' ],
		'credentials stripped from a proxy without a scheme, a no list left as is'
	);
}

# apt, from apt-config dump, only run without a root
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::find_in_path
		= sub { return $_[0] eq 'apt-config' ? '/usr/bin/apt-config' : undef };
	local *System::InvAndConf::Util::run_command = sub {
		return qq{APT "";\nAcquire::http::Proxy "http://ops:pw\@proxy.example.org:3142/";\n}
			. qq{Acquire::http::Proxy::deb.example.org "DIRECT";\nAcquire::https::Proxy "false";\n};
	};
	local $System::InvAndConf::Util::ROOT = '';
	my @apt = grep { $_->{tool} eq 'apt' } @{ $P->collect };
	is_deeply(
		\@apt,
		[
			{
				tool       => 'apt',
				scheme     => 'http',
				applies_to => undef,
				proxy      => 'http://proxy.example.org:3142/',
				file       => undef
			},
			{ tool => 'apt', scheme => 'https', applies_to => undef,             proxy => 'false',  file => undef },
			{ tool => 'apt', scheme => 'http',  applies_to => 'deb.example.org', proxy => 'DIRECT', file => undef },
		],
		'apt, by host and scheme'
	);
}

done_testing;
