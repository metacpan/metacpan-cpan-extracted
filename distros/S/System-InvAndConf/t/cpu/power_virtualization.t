#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf::CPU::Inventory::CPUs;
use System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD;
use System::InvAndConf::CPU::Inventory::Power;
use System::InvAndConf::CPU::Inventory::Virtualization;

my $C = 'System::InvAndConf::CPU::Inventory::CPUs';
my $P = 'System::InvAndConf::CPU::Inventory::Power';
my $V = 'System::InvAndConf::CPU::Inventory::Virtualization';

my $put_in = sub {
	my ( $root, $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};

open( my $dmesg_fh, '<', 't/data/dmesg-boot-cpu.txt' ) or die($OS_ERROR);
my $dmesg = do { local $INPUT_RECORD_SEPARATOR; <$dmesg_fh> };
close($dmesg_fh);

# flags
is( $C->can('flags_text')->('vmx sse4_2 VMX SSE4.1'), 'sse4_1,sse4_2,vmx', 'flags lower cased, sorted, unique' );
is( $C->can('flags_text')->(''),                      undef,               'no flags' );
my $dmesg_flags = System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::dmesg_flags($dmesg);
my %dmesg_flag  = map { $_ => 1 } split( /,/, $dmesg_flags );
ok( $dmesg_flag{vmx} && $dmesg_flag{sse4_2} && $dmesg_flag{avx2} && $dmesg_flag{xsaves} && $dmesg_flag{lm},
	'dmesg flags from every feature list, SSE4.2 as sse4_2' );
ok( !$dmesg_flag{ept} && !$dmesg_flag{'origin="genuineintel"'}, 'VT-x and Origin lines left out' );
is(
	System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::dmesg_flags(
			  "CPU  0: ARM Cortex-A72 r0p3 affinity:  0\n"
			. " Instruction Set Attributes 0 = <CRC32,SHA2,SHA1,AES+PMULL>\n"
			. "   Processor Features 0 = <AdvSIMD,FP,EL3 32,EL2 32>\n"
	),
	'advsimd,aes+pmull,crc32,el2_32,el3_32,fp,sha1,sha2',
	'ARM dmesg flags, spaces as _'
);
is( System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::dmesg_flags('nothing'), undef, 'no CPU block' );
is(
	System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::dmesg_flags(
			  "CPU: Intel(R) Xeon(R) CPU (2400.00-MHz K8-class CPU)\n"
			. "  Features2=0x7ffafbbf<SSE3,VMX>\n"
			. "  VT-x: Basic Features=0xda0400<SMM,INS/OUTS,TRUE>\n"
			. "        Pin-Based Controls=0xff<ExtINT,NMI>\n"
			. "        Exit Controls=0xda0400<PAT,EFER>\n"
			. "        EPT Features=0x6334141<XO,PW4,UC>\n"
			. "  TSC: P-state invariant, performance statistics\n"
			. "  XSAVE Features=0x1<XSAVEOPT>\n"
	),
	'sse3,vmx,xsaveopt',
	'a verbose boot\'s VT-x lines left out, and what follows them read'
);

# Linux power and virtualization
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	my $cpu = '/sys/devices/system/cpu';
	foreach my $number ( 0, 1 ) {
		$put_in->( $root, "$cpu/cpu$number/cpufreq/scaling_governor", "powersave\n" );
		$put_in->(
			$root,
			"$cpu/cpu$number/cpufreq/energy_performance_preference",
			$number ? "performance\n" : "balance_performance\n"
		);
	}
	$put_in->( $root, "$cpu/cpu0/cpufreq/scaling_driver",   "intel_pstate\n" );
	$put_in->( $root, "$cpu/cpu0/cpufreq/scaling_min_freq", "800000\n" );
	$put_in->( $root, "$cpu/cpu0/cpufreq/scaling_max_freq", "4600000\n" );
	$put_in->( $root, "$cpu/intel_pstate/no_turbo",         "0\n" );
	$put_in->( $root, "$cpu/cpuidle/current_driver",        "intel_idle\n" );
	$put_in->( $root, '/proc/cmdline', "BOOT_IMAGE=/vmlinuz root=/dev/sda1 intel_idle.max_cstate=1 quiet\n" );
	is_deeply(
		$P->collect( os => 'linux' ),
		{
			governor     => 'powersave',
			driver       => 'intel_pstate',
			epp          => 'balance_performance,performance',
			turbo        => 1,
			idle_driver  => 'intel_idle',
			cstate_limit => '1',
			min_mhz      => 800,
			max_mhz      => 4600,
		},
		'linux power, epp differing between CPUs'
	);

	$put_in->(
		$root, '/proc/cpuinfo', "processor\t: 0\nvendor_id\t: GenuineIntel\nflags\t\t: fpu vme vmx sse4_2 avx2\n\n"
	);
	$put_in->( $root, '/sys/class/iommu/dmar0/devices',          '' );
	$put_in->( $root, '/sys/module/kvm_intel/parameters/nested', "Y\n" );
	is_deeply(
		$V->collect( os => 'linux' ),
		{ extensions => 'vmx', iommu => 1, nested => 1, hypervisor => 'kvm_intel' },
		'linux virtualization'
	);
	is( $C->can('host_flags')->( os => 'linux' ), 'avx2,fpu,sse4_2,vme,vmx', 'host flags from cpuinfo' );
}
{
	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is_deeply(
		$P->collect( os => 'linux' ),
		{ map { $_ => undef } qw(governor driver epp turbo idle_driver cstate_limit min_mhz max_mhz) },
		'linux power with no cpufreq, as in a VM'
	);
	is_deeply(
		$V->collect( os => 'linux' ),
		{ extensions => undef, iommu => 0, nested => undef, hypervisor => undef },
		'linux virtualization with nothing there'
	);
}
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	$put_in->( $root, '/sys/devices/system/cpu/cpufreq/boost', "0\n" );
	is( $P->collect( os => 'linux' )->{turbo}, 0, 'boost off, as with acpi-cpufreq' );
}

# FreeBSD
{
	my $root = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $root;
	$put_in->( $root, '/var/run/dmesg.boot', $dmesg );
	$put_in->( $root, '/var/run/powerd.pid', "$PROCESS_ID\n" );
	my %sysctls = (
		'dev.cpufreq.0.freq_driver' => 'hwpstate_intel0',
		'dev.hwpstate_intel.0.epp'  => '50',
		'hw.acpi.cpu.cx_lowest'     => 'C1',
		'hw.vmm.iommu.initialized'  => '1',
	);
	no warnings 'redefine';
	local *System::InvAndConf::Sysctl::sysctl = sub { return $sysctls{ $_[0] } };
	is_deeply(
		$P->collect( os => 'freebsd' ),
		{
			governor     => 'powerd',
			driver       => 'hwpstate_intel',
			epp          => '50',
			turbo        => undef,
			idle_driver  => undef,
			cstate_limit => 'C1',
			min_mhz      => undef,
			max_mhz      => undef,
		},
		'freebsd power'
	);
	# init, running as root, so only signalable as root, which must still count
	$put_in->( $root, '/var/run/powerd.pid', "1\n" );
	is( $P->collect( os => 'freebsd' )->{governor}, 'powerd', 'powerd run by another user still found' );
	is_deeply(
		$V->collect( os => 'freebsd' ),
		{ extensions => 'vmx', iommu => 1, nested => undef, hypervisor => 'vmm' },
		'freebsd virtualization with vmm'
	);
	delete( $sysctls{'hw.vmm.iommu.initialized'} );
	is_deeply(
		$V->collect( os => 'freebsd' ),
		{ extensions => 'vmx', iommu => undef, nested => undef, hypervisor => undef },
		'freebsd without vmm, IOMMU not known'
	);
}

ok( !eval { $P->collect( os => 'plan9' ); 1 }, 'power dies on an unsupported OS' );
ok( !eval { $V->collect( os => 'plan9' ); 1 }, 'virtualization dies on an unsupported OS' );

done_testing;
