#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::CPU::Inventory::CPUVulnerabilities;
use System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::Linux;
use System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::FreeBSD;
use System::InvAndConf::Sysctl;

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

# Linux
my $L = 'System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::Linux';
is( $L->can('vulnerability_state')->('Mitigation: PTI'),               'mitigated',    'mitigation' );
is( $L->can('vulnerability_state')->('Vulnerable'),                    'vulnerable',   'vulnerable' );
is( $L->can('vulnerability_state')->('Vulnerable; SMT vulnerable'),    'vulnerable',   'vulnerable with more' );
is( $L->can('vulnerability_state')->('Not affected'),                  'not_affected', 'not affected' );
is( $L->can('vulnerability_state')->('KVM: Vulnerable'),               'vulnerable',   'itlb_multihit form' );
is( $L->can('vulnerability_state')->('KVM: Mitigation: VMX disabled'), 'mitigated',    'itlb_multihit mitigated' );
is( $L->can('vulnerability_state')->('Unknown: No mitigations'),       'unknown',      'unknown' );
is( $L->can('vulnerability_state')->('Processor vulnerable'),          'unknown',      'unrecognized text' );
is( $L->can('vulnerability_state')->(undef),                           'unknown',      'nothing' );
{
	my $root = tempdir( CLEANUP => 1 );
	my $dir  = '/sys/devices/system/cpu/vulnerabilities/';
	$put_in->( $root, $dir . 'meltdown',   "Mitigation: PTI\n" );
	$put_in->( $root, $dir . 'spectre_v2', "Vulnerable; IBPB: disabled; STIBP: disabled; PBRSB-eIBRS: Not affected\n" );
	$put_in->( $root, $dir . 'retbleed',   "Not affected\n" );
	$put_in->( $root, $dir . 'mmio_stale_data', "Unknown: No mitigations\n" );
	$put_in->( $root, $dir . 'itlb_multihit',   "KVM: Vulnerable\n" );
	$put_in->( $root, $dir . 'l1tf',            "Mitigation: PTE Inversion; VMX: vulnerable\n" );
	local $System::InvAndConf::Util::ROOT = $root;
	my $items = $L->collect;
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{state} } @{$items} ],
		[
			'itlb_multihit vulnerable',
			'l1tf mitigated',
			'meltdown mitigated',
			'mmio_stale_data unknown',
			'retbleed not_affected',
			'spectre_v2 vulnerable',
		],
		'Linux vulnerabilities, sorted'
	);
	is( $items->[2]{status}, 'Mitigation: PTI', 'status is the file as is' );
	is(
		System::InvAndConf::CPU::Inventory::CPUVulnerabilities->collect( os => 'linux', family => undef )
			->[0]{name},
		'itlb_multihit',
		'through the type'
	);
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is( $L->collect, undef, 'no dir, nothing to say' );
}

# FreeBSD
my $F = 'System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::FreeBSD';
is( $F->can('vulnerability_state')->('active'),                    'mitigated',    'active' );
is( $F->can('vulnerability_state')->('enabled'),                   'mitigated',    'enabled' );
is( $F->can('vulnerability_state')->('1'),                         'mitigated',    'old sysctl 1' );
is( $F->can('vulnerability_state')->('VERW'),                      'mitigated',    'VERW' );
is( $F->can('vulnerability_state')->('software Intel Silvermont'), 'mitigated',    'software mitigation' );
is( $F->can('vulnerability_state')->('inactive'),                  'vulnerable',   'inactive' );
is( $F->can('vulnerability_state')->('disabled'),                  'vulnerable',   'disabled' );
is( $F->can('vulnerability_state')->('0'),                         'vulnerable',   'old sysctl 0' );
is( $F->can('vulnerability_state')->('not vulnerable'),            'not_affected', 'not vulnerable' );
is( $F->can('vulnerability_state')->('not applicable'),            'not_affected', 'not applicable' );
is( $F->can('vulnerability_state')->('TSX not present'),           'not_affected', 'TSX not present' );
is( $F->can('vulnerability_state')->('something else'),            'unknown',      'unknown' );
is_deeply(
	System::InvAndConf::Sysctl::parse_sysctl_tree("a.b=1\na.c=two\n lines\nkern.x=\n"),
	{ 'a.b' => '1', 'a.c' => "two\n lines", 'kern.x' => '' },
	'sysctl -e parsed, with a continued value'
);
is_deeply( System::InvAndConf::Sysctl::parse_sysctl_tree(undef), {}, 'sysctl -e of nothing' );
{
	no warnings 'redefine';
	my $tree = <<'EOF_TREE';
machdep.mitigations.rngds.state=not vulnerable
machdep.mitigations.rngds.enable=0
machdep.mitigations.taa.state=VERW
machdep.mitigations.taa.enable=1
machdep.mitigations.mds.state=inactive
machdep.mitigations.mds.disable=0
machdep.mitigations.ssb.state=active
machdep.mitigations.ssb.disable=0
machdep.mitigations.ibrs.state=inactive
machdep.mitigations.ibrs.disable=0
machdep.mitigations.pti.state=active
machdep.mitigations.pti.disable=0
machdep.mitigations.zenbleed.state=not applicable
machdep.mitigations.flush_rsb_ctxsw=1
EOF_TREE
	my %sysctls;
	local *System::InvAndConf::Sysctl::sysctl    = sub { return $sysctls{ $_[0] } };
	local *System::InvAndConf::Util::run_command = sub {
		return $tree if join( ' ', @_ ) eq 'sysctl -e machdep.mitigations';
		return undef;
	};
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	$put_in->( $root, '/var/run/dmesg.boot', qq{CPU: Intel(R) Xeon(R)\n  Origin="GenuineIntel"  Id=0x50654\n} );
	my $items = $F->collect;
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{state} } @{$items} ],
		[
			'mds vulnerable',
			'meltdown mitigated',
			'spec_store_bypass mitigated',
			'spectre_v2 vulnerable',
			'srbds not_affected',
			'tsx_async_abort mitigated',
			'zenbleed not_affected',
		],
		'machdep.mitigations tree, mapped to the Linux names'
	);
	is( $items->[5]{status}, 'VERW', 'status is the sysctl value as is' );

	# FreeBSD 15 on AMD, ssb and ibrs having only .active
	$tree = <<'EOF_TREE';
machdep.mitigations.zenbleed.state=Not applicable
machdep.mitigations.rngds.state=Not applicable
machdep.mitigations.taa.state=TSX not present
machdep.mitigations.mds.disable=0
machdep.mitigations.mds.state=inactive
machdep.mitigations.ssb.disable=0
machdep.mitigations.ssb.active=0
machdep.mitigations.ibrs.disable=1
machdep.mitigations.ibrs.active=1
EOF_TREE
	$put_in->( $root, '/var/run/dmesg.boot', qq{CPU: AMD Ryzen 9\n  Origin="AuthenticAMD"  Id=0xa60f12\n} );
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{state} . ' ' . $_->{status} } @{ $F->collect } ],
		[
			'mds not_affected inactive',
			'spec_store_bypass vulnerable 0',
			'spectre_v2 mitigated 1',
			'srbds not_affected Not applicable',
			'tsx_async_abort not_affected TSX not present',
			'zenbleed not_affected Not applicable',
		],
		'.active leaves, and Intel only flaws on AMD'
	);
	unlink( $root . '/var/run/dmesg.boot' );
	is( $F->collect->[0]{state}, 'vulnerable', 'inactive mds left vulnerable, the vendor not known' );

	# an older FreeBSD without the tree
	$tree    = undef;
	%sysctls = (
		'vm.pmap.pti'          => '1',
		'hw.ibrs_active'       => '0',
		'hw.mds_disable_state' => 'VERW',
	);
	is_deeply(
		[ map { $_->{name} . ' ' . $_->{state} . ' ' . $_->{status} } @{ $F->collect } ],
		[ 'mds mitigated VERW', 'meltdown mitigated 1', 'spectre_v2 vulnerable 0' ],
		'old sysctls, missing ones left out'
	);
	%sysctls = ();
	is( $F->collect, undef, 'nothing there' );
}

done_testing;
