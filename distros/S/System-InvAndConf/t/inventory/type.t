#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf;
use System::InvAndConf::Host::Inventory::Host;
use System::InvAndConf::CPU::Inventory::CPUs;
use System::InvAndConf::OSRelease;

my $R = 'System::InvAndConf::OSRelease';

# families
is( $R->can('release_family')->( { ID => 'ubuntu', ID_LIKE => 'debian' } ),            'debian',  'Ubuntu is Debian' );
is( $R->can('release_family')->( { ID => 'linuxmint', ID_LIKE => 'ubuntu debian' } ),  'debian',  'Mint is Debian' );
is( $R->can('release_family')->( { ID => 'rocky', ID_LIKE => 'rhel centos fedora' } ), 'rhel',    'Rocky is RHEL' );
is( $R->can('release_family')->( { ID => 'opensuse-leap', ID_LIKE => 'suse opensuse' } ), 'suse', 'Leap is SUSE' );
is( $R->can('release_family')->( { ID => 'unknown' } ),                                   undef,  'unknown family' );
is( $R->can('release_family')->( { ID => 'openwrt', ID_LIKE => 'lede openwrt' } ), 'openwrt', 'OpenWrt' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef if $_[0] ne 'apk'; return '/usr/bin/apk' };
	is( $R->can('family')->( 'linux', { ID => 'openwrt', ID_LIKE => 'lede openwrt' } ), 'openwrt', 'OpenWrt with apk is not Alpine' );
}
is( $R->can('family')->( 'freebsd', { ID => 'freebsd' } ), undef, 'no family off Linux' );
{
	no warnings 'redefine';
	local *System::InvAndConf::Util::find_in_path = sub { return undef if $_[0] ne 'pacman'; return '/usr/bin/pacman' };
	is( $R->can('family')->( 'linux', { ID => 'something' } ), 'arch', 'family by the tools installed' );
}
is( $R->can('is_like')->( { ID => 'pop', ID_LIKE => 'ubuntu debian' }, 'Ubuntu' ), 1, 'is_like' );
is( $R->can('is_like')->( { ID => 'debian' }, 'ubuntu' ), 0, 'is not like' );

# one table of the families
my @families = @System::InvAndConf::OSRelease::FAMILIES;
is_deeply(
	[ map { $_->{family} } @families ],
	[qw(debian arch gentoo suse rhel alpine openwrt)],
	'the families, in the order their tools are looked for'
);
is_deeply(
	\%System::InvAndConf::Type::FAMILIES,
	{ map { $_->{family} => $_->{backend} } @families },
	'the backend names from it'
);
{
	no warnings 'redefine';
	my %installed;
	local *System::InvAndConf::Util::find_in_path = sub { return $installed{ $_[0] } ? '/usr/bin/' . $_[0] : undef };
	%installed = ( zypper => 1, rpm => 1 );
	is( $R->can('family')->( 'linux', { ID => 'something' } ), 'suse', 'SUSE before RHEL, as it has rpm too' );
	%installed = ( rpm => 1 );
	is( $R->can('family')->( 'linux', { ID => 'something' } ), 'rhel', 'RHEL by rpm alone' );
	%installed = ( emerge => 1 );
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is( $R->can('family')->( 'linux', { ID => 'something' } ), undef, 'Gentoo needs /var/db/pkg too' );
	make_path( $System::InvAndConf::Util::ROOT . '/var/db/pkg' );
	is( $R->can('family')->( 'linux', { ID => 'something' } ), 'gentoo', 'and is found with it' );
}

# os-release
my $os_release = $R->can('parse_os_release')
	->(qq{# comment\nNAME="Debian GNU/Linux"\nID=debian\nVERSION_ID='13'\nPRETTY_NAME="Say \\"hi\\""\n\nbogus line\n});
is_deeply(
	$os_release,
	{
		NAME        => 'Debian GNU/Linux',
		ID          => 'debian',
		VERSION_ID  => '13',
		PRETTY_NAME => 'Say "hi"'
	},
	'parse_os_release'
);
ok( !defined( $R->can('read_os_release')->('/nonexistent/os-release') ), 'read_os_release missing' );
is( $R->can('pretty_name')->( { PRETTY_NAME => '' } ), undef,    'empty PRETTY_NAME' );
is( $R->can('distro')->($os_release),                  'debian', 'distro' );
is( $R->can('distro')->( { ID => 'Rocky' } ),          'rocky',  'distro lower cased' );
is( $R->can('distro')->( { ID => '' } ),               undef,    'empty ID' );
is( $R->can('distro')->(undef),                        undef,    'distro of nothing' );
is( $R->can('distro_version')->($os_release),          '13',     'distro_version' );
is( $R->can('distro_version')->( { ID => 'arch' } ),   undef,    'no VERSION_ID on a rolling distro' );
is(
	$R->can('distro_like')->( { ID => 'rocky', ID_LIKE => 'RHEL centos fedora' } ),
	'rhel centos fedora',
	'distro_like'
);
is( $R->can('distro_like')->( { ID => 'debian' } ), undef, 'no ID_LIKE' );

# backends, most specific first, falling back to the OS
is(
	System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => 'debian' ),
	'System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian',
	'distro backend'
);
is(
	System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => 'rhel' ),
	'System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL',
	'RHEL backend'
);
is(
	System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => 'arch' ),
	'System::InvAndConf::Host::Inventory::Host::backends::Linux',
	'no distro backend falls back to the OS'
);
is(
	System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => undef ),
	'System::InvAndConf::Host::Inventory::Host::backends::Linux',
	'no family'
);
is(
	System::InvAndConf::CPU::Inventory::CPUs->backend( os => 'linux', family => 'debian' ),
	'System::InvAndConf::CPU::Inventory::CPUs::backends::Linux',
	'type without distro backends'
);
is(
	System::InvAndConf::Host::Inventory::Host->backend( os => 'freebsd', family => 'debian' ),
	'System::InvAndConf::Host::Inventory::Host::backends::FreeBSD',
	'FreeBSD'
);
ok(
	System::InvAndConf::Host::Inventory::Host::backends::Linux::Debian->isa(
		'System::InvAndConf::Host::Inventory::Host::backends::Linux'),
	'distro backend subclasses the OS one'
);

# the variant, the distro unless a type says otherwise
is( System::InvAndConf::Type->backend_variant( os => 'linux', family => 'rhel' ), 'RHEL', 'variant is the distro' );
is( System::InvAndConf::Type->backend_variant( os => 'linux', family => 'plan9' ), undef,
	'unknown distro, no variant' );
is( System::InvAndConf::Type->backend_variant( os => 'linux', family => undef ), undef, 'no family, no variant' );
require System::InvAndConf::Kernel::Inventory::Sysctl;
is(
	System::InvAndConf::Kernel::Inventory::Sysctl->backend( os => 'linux', family => 'debian' ),
	'System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux',
	'a type with no backend for the variant uses that of its OS'
);

# the family is worked out once a collect, and not kept after it
{
	require System::InvAndConf::Network::Inventory::ARP;
	require System::InvAndConf::Network::Inventory::BridgeFDB;
	my $reads = 0;
	no warnings qw(redefine once);
	local *System::InvAndConf::OSRelease::read_os_release = sub { $reads++; return { ID => 'debian' } };
	# what the backends give is not what is tested
	local *System::InvAndConf::Network::Inventory::ARP::collect = sub {
		my ( $class, %opts ) = @_;
		return [ $class->backend_variant( %opts, os => 'linux' ), $class->backend_variant( %opts, os => 'linux' ) ];
	};
	local *System::InvAndConf::Network::Inventory::BridgeFDB::collect = sub {
		my ( $class, %opts ) = @_;
		return [ $class->backend_variant( %opts, os => 'linux' ) ];
	};
	my $report = System::InvAndConf->collect( os => 'linux', want => [qw(network.arp network.bridge_fdb)] );
	is_deeply( [ $report->{network}{arp}, $report->{network}{bridge_fdb} ],
		[ [ 'Debian', 'Debian' ], ['Debian'] ], 'the variant of each type' );
	is( $reads,                                    1,     'os-release read once for them all' );
	is( $System::InvAndConf::Type::FAMILIES_FOUND, undef, 'nothing kept once collected' );

	System::InvAndConf::Type->backend_variant( os => 'linux' ) foreach 1 .. 2;
	is( $reads, 3, 'and read each time outside a collect' );
	$reads = 0;
	{
		local $System::InvAndConf::Type::FAMILIES_FOUND = {};
		System::InvAndConf::Type->backend_variant( os => 'linux' );
		local $System::InvAndConf::Util::ROOT = '/nonexistent/root';
		System::InvAndConf::Type->backend_variant( os => 'linux' );
		System::InvAndConf::Type->backend_variant( os => 'linux' );
		is( $reads, 2, 'kept by root, so another root is read for itself' );
		is( System::InvAndConf::Type->backend_variant( os => 'linux', family => 'rhel' ),
			'RHEL', 'a family given still used over what is kept' );
	}
}
{
	no warnings 'once';
	local *System::InvAndConf::Host::Inventory::Host::backend_variant = sub { return 'RHEL' };
	is(
		System::InvAndConf::Host::Inventory::Host->backend( os => 'linux', family => 'debian' ),
		'System::InvAndConf::Host::Inventory::Host::backends::Linux::RHEL',
		'an overridden variant picks the backend'
	);
}

ok( !eval { System::InvAndConf::Host::Inventory::Host->backend( os => 'MSWin32' ); 1 }, 'unsupported OS dies' );
like( $EVAL_ERROR, qr/not supported on MSWin32/, 'unsupported OS error' );
ok( !eval { System::InvAndConf->collect( os => 'MSWin32' ); 1 }, 'collect on an unsupported OS dies' );

# a type with a backend for only one OS
{
	require System::InvAndConf::Network::Inventory::Wireless;
	my $one_os = 'System::InvAndConf::Network::Inventory::Wireless';
	ok( !eval { $one_os->backend( os => 'freebsd' ); 1 }, 'no backend for the OS dies' );
	like( $EVAL_ERROR, qr/has no backend for FreeBSD/, 'saying so' );
	is( $one_os->backend( os => 'freebsd', missing_ok => 1 ), undef, 'or is undef if that is fine' );
	is( $one_os->collect( os => 'freebsd' ),                  undef, 'as it is to collect, so it is skipped' );
	ok( !eval { $one_os->backend( os => 'MSWin32', missing_ok => 1 ); 1 }, 'an unsupported OS still dies' );
	my $report = System::InvAndConf->collect( os => 'freebsd', family => undef, want => ['network.wireless'] );
	is_deeply( $report->{skipped}, ['network.wireless'], 'skipped in a report' );
	is_deeply( $report->{errors},  {},                   'without an error' );
}

# types picking by target, with a backend for only Linux, skipped
# elsewhere as any type is
{
	require System::InvAndConf::Packages::Type;
	require System::InvAndConf::Users::Type;
	require System::InvAndConf::Packages::Inventory::Updates;
	require System::InvAndConf::Packages::Inventory::AutoUpdates;
	require System::InvAndConf::Packages::Inventory::Owners;
	require System::InvAndConf::Packages::Inventory::Security;

	package Fake::PackagesType;
	use parent -norequire, 'System::InvAndConf::Packages::Type';

	package Fake::PackagesType::backends::Linux;
	sub collect { my ( $class, %opts ) = @_; return { target => $opts{target} } }

	package Fake::UsersType;
	use parent -norequire, 'System::InvAndConf::Users::Type';

	package Fake::UsersType::backends::Linux;
	sub collect { my ( $class, %opts ) = @_; return { target => $opts{target} } }

	# the types here, under names without backends
	package Fake::Updates;
	use parent -norequire, 'System::InvAndConf::Packages::Inventory::Updates';

	package Fake::AutoUpdates;
	use parent -norequire, 'System::InvAndConf::Packages::Inventory::AutoUpdates';

	package Fake::Owners;
	use parent -norequire, 'System::InvAndConf::Packages::Inventory::Owners';

	package Fake::Security;
	use parent -norequire, 'System::InvAndConf::Packages::Inventory::Security';

	package main;
	local @INC{qw(Fake/PackagesType/backends/Linux.pm Fake/UsersType/backends/Linux.pm)} = ( 1, 1 );

	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, @_ ) };

	foreach my $type (qw(Fake::PackagesType Fake::UsersType)) {
		is_deeply(
			$type->collect( os => 'linux', family => 'debian', target => { jail => 'www' } ),
			{ target => { jail => 'www' } },
			$type . ' collects via its OS backend, the target normalized'
		);
		is( $type->collect( os => 'freebsd', family => undef ), undef, $type . ' is undef without a backend' );
		ok( !eval { $type->backend( os => 'freebsd', family => undef ); 1 }, $type . ' backend still dies' );
		ok( !eval { $type->collect( os => 'MSWin32' ); 1 }, $type . ' on an unsupported OS still dies' );
	} ## end foreach my $type (qw(Fake::PackagesType Fake::UsersType))
	is( Fake::Updates->collect( os => 'freebsd', family => undef ), undef, 'updates of the host without a backend' );
	is( Fake::Updates->collect( os => 'freebsd', family => undef, target => { jail => 'www' } ),
		undef, 'updates of a jail without a backend' );
	is( Fake::AutoUpdates->collect( os => 'linux', family => 'debian' ), undef, 'auto updates without a backend' );
	is( Fake::Owners->collect( os => 'linux', family => 'debian', paths => ['/usr/bin/perl'] ),
		undef, 'owners without a backend' );
	is( Fake::Security->collect( os => 'linux', family => 'debian', installed => [] ),
		undef, 'security without a backend or scanners' );
	is_deeply( \@warnings, [], 'none of them warning' );
}

# skipped and errors
{
	require System::InvAndConf::CPU::Inventory::CPUs::backends::Linux;
	require System::InvAndConf::Memory::Inventory::Memory;
	require System::InvAndConf::Memory::Inventory::Arrays;
	no warnings qw(redefine once);
	local *System::InvAndConf::CPU::Inventory::CPUs::backends::Linux::collect      = sub { die("boom\n") };
	local *System::InvAndConf::Memory::Inventory::Memory::collect = sub { return undef };
	# dmidecode there or not, as root or not, the arrays are found
	local *System::InvAndConf::Memory::Inventory::Arrays::collect = sub { return [] };
	my $report = System::InvAndConf->collect(
		os     => 'linux',
		family => undef,
		want   => [qw(cpu.packages memory)]
	);
	is_deeply( $report->{skipped}, [qw(cpu.packages memory.modules)], 'failed and empty parts skipped' );
	is_deeply( $report->{errors},  { 'cpu.packages' => 'boom' },      'error kept for the failed one only' );
	ok( !exists( $report->{host} ), 'only the areas asked for' );
	is_deeply( $report->{cpu}, {}, 'an area with its parts skipped is there, empty' );
}

# CPU totals
is_deeply(
	System::InvAndConf::CPU::Inventory::CPUs->totals(
		[ { package_id => 0, cores => 8, threads => 16 }, { package_id => 1, cores => 8, threads => 16 } ]
	),
	{ packages => 2, cores => 16, threads => 32 },
	'CPU totals'
);
is_deeply(
	System::InvAndConf::CPU::Inventory::CPUs->totals( [] ),
	{ packages => undef, cores => undef, threads => undef },
	'CPU totals of nothing'
);

# live collection on the OS running the tests
SKIP: {
	skip( 'inventory only supported on Linux and FreeBSD', 7 )
		if $OSNAME ne 'linux' && $OSNAME ne 'freebsd';
	my $report = System::InvAndConf->collect;
	is( $report->{host}{system}{os}, $OSNAME, 'live host os' );
	ok( defined( $report->{memory}{totals}{memory} ), 'live memory' );
	SKIP: {
		# pciconf -lvc needs /dev/pci opened read-write on FreeBSD
		skip( 'live pci needs root', 1 ) if $EUID != 0;
		ok( ref( $report->{pci}{devices} ) eq 'ARRAY', 'live pci' );
	}
	ok( ref( $report->{storage}{filesystems} ) eq 'ARRAY',  'live filesystems' );
	ok( ref( $report->{network}{interfaces} ) eq 'ARRAY',   'live network' );
	ok( ref( $report->{skipped} ) eq 'ARRAY',               'live skipped' );
	is( System::InvAndConf->identity->{os}, $OSNAME, 'live identity' );
} ## end SKIP:

done_testing;
