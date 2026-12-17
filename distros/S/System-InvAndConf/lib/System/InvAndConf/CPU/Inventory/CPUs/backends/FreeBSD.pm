package System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                   qw(-no_match_vars);
use System::InvAndConf::Util                  qw();
use System::InvAndConf::DMIDecode             qw();
use System::InvAndConf::CPU::Inventory::CPUID qw();
use System::InvAndConf::Sysctl                qw();
use System::InvAndConf::CPU::Inventory::CPUs  qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD - FreeBSD CPU packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The first of these that works is used:

- dmidecode :: C<dmidecode -t 4>, if installed.

- cpuctl :: CPUID via C<cpucontrol>, if the cpuctl module is already
loaded, see L<System::InvAndConf::CPU::Inventory::CPUID>. The vendor, family, model, and
stepping come from leaves 0 and 1, and the packages, cores, and threads
from each CPU's x2APIC ID in leaf 0xB.

- sysctl :: A single package with C<kern.smp.cores> and C<hw.ncpu>, as
nothing else there says how many packages there are. The vendor,
family, model, and stepping are undef.

dmesg is not used, as the boot messages can be gone by the time it is
read, and FreeBSD has no sysctl for package IDs.

C<max_mhz> is the top of C<dev.cpu.0.freq_levels>, else from dmidecode,
or C<hw.clockrate> without either, and C<microcode> is from cpuctl, see
L</microcode>, either way. Without dmidecode, C<model> is C<hw.model>.

C<flags> come from C</var/run/dmesg.boot> either way, see
L</dmesg_flags>, as that is written at boot and stays.
=head1 METHODS

=head2 collect

Returns an array ref of CPU package items.

=cut

sub collect {
	my ($class) = @_;

	my $flags      = dmesg_flags( System::InvAndConf::Util::read_root('/var/run/dmesg.boot') );
	my $structures = System::InvAndConf::DMIDecode::run(4);
	if ( defined($structures) ) {
		my $cpus = System::InvAndConf::DMIDecode::processors($structures);
		if ( defined( $cpus->[0] ) ) {
			# DMI's max speed is often the board's, so cpufreq's wins, and it
			# has no microcode, which cpuctl does
			my $freq_max  = max_mhz( System::InvAndConf::Sysctl::sysctl('dev.cpu.0.freq_levels') );
			my $microcode = $class->microcode;
			foreach my $cpu ( @{$cpus} ) {
				$cpu->{flags}     = $flags;
				$cpu->{max_mhz}   = $freq_max if defined($freq_max);
				$cpu->{microcode} = $microcode;
			}
			return $cpus;
		} ## end if ( defined( $cpus->[0] ) )
	} ## end if ( defined($structures) )

	my $cpus;
	if ( System::InvAndConf::CPU::Inventory::CPUID::available() ) {
		$cpus = $class->cpuid_packages;
	}
	$cpus //= [
		{
			package_id => 0,
			cores      => System::InvAndConf::Sysctl::sysctl('kern.smp.cores'),
			threads    => System::InvAndConf::Sysctl::sysctl('hw.ncpu'),
		}
	];

	my $model   = System::InvAndConf::Sysctl::sysctl('hw.model');
	my $max_mhz = max_mhz( System::InvAndConf::Sysctl::sysctl('dev.cpu.0.freq_levels') )
		// System::InvAndConf::Sysctl::sysctl('hw.clockrate');
	my $microcode = $class->microcode;
	foreach my $cpu ( @{$cpus} ) {
		$cpu->{model}     = $model;
		$cpu->{max_mhz}   = $max_mhz;
		$cpu->{microcode} = $microcode;
		$cpu->{flags}     = $flags;
		# Make sure these keys exist, even if CPUID gave nothing for them.
		foreach my $field (qw(vendor family model_number stepping)) {
			if ( !exists( $cpu->{$field} ) ) {
				$cpu->{$field} = undef;
			}
		}
		$cpu->{raw} //= {};
	} ## end foreach my $cpu ( @{$cpus} )

	return $cpus;
} ## end sub collect

=head2 dmesg_flags

Gets the CPU flags from boot messages, as C</var/run/dmesg.boot> has
them, from the C<< NAME=0xHEX<A,B,C> >> lines under the first CPU, such
as C<Features>, C<Features2>, C<AMD Features>,
C<Structured Extended Features>, and C<XSAVE Features>, and on ARM the
C<< NAME = <A,B> >> ones. C<VT-x> and C<SVM> lines are left out, with
the lines a verbose boot indents under them, as they list what the
virtualization extension can do, not CPU flags. Returns them as
L<System::InvAndConf::CPU::Inventory::CPUs/flags_text> does, or undef if
there are none.

    dmesg_flags("CPU: ...\n  Features2=0x7ffafbbf<SSE3,VMX,SSE4.2>\n");    # 'sse3,sse4_2,vmx'

=cut

sub dmesg_flags {
	my ($text) = @_;

	return undef if !defined($text);
	# The first CPU's block, the indented lines after "CPU: " on x86 or
	# "CPU  0: " on ARM.
	return undef if $text !~ /^CPU(?:\s+0)?:[^\n]*\n((?:[ \t]+[^\n]*\n)*)/m;
	my $block = $1;
	# VT-x and SVM lines dropped, with the lines indented deeper under them
	# that a verbose boot adds, such as "Exit Controls=0x...<...>"
	$block =~ s/^([ \t]+)(?:VT-x|SVM):[^\n]*\n(?:\1[ \t]+[^\n]*\n)*//mg;
	my @names;
	while ( $block =~ /^[ \t]+[A-Za-z][A-Za-z0-9 ]*?\s*=\s*(?:0x[0-9a-fA-F]+)?<([^>]*)>/mg ) {
		foreach my $name ( split( /,/, $1 ) ) {
			# ARM names may have spaces, such as "EL3 64"
			$name =~ s/\s+/_/g;
			push( @names, $name );
		}
	}

	return System::InvAndConf::CPU::Inventory::CPUs::flags_text( join( ',', @names ) );
} ## end sub dmesg_flags

=head2 microcode

Returns the microcode revision of CPU 0, from MSR C<0x8b> via
C<cpucontrol -m 0x8b /dev/cpuctl0>, as
L<System::InvAndConf::CPU::Inventory::CPUs/microcode_revision> gives it, or undef if
cpuctl is not there or it fails. Every package gets it, as only cpuctl0
is asked. Intel keeps the revision in the high half of the MSR and AMD
in the low, so whichever is not zero is taken, high first.

    System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD->microcode;    # 'f4'

=cut

sub microcode {
	return undef if !System::InvAndConf::CPU::Inventory::CPUID::available();

	return parse_cpucontrol_msr(
		System::InvAndConf::Util::run_command(
			'cpucontrol', '-m', '0x8b', System::InvAndConf::Util::root_path('/dev/cpuctl0')
		)
	);
}

=head2 parse_cpucontrol_msr

Parses C<cpucontrol -m> output, C<MSR 0x8b: 0x000000f4 0x00000000>, the
high and low halves of the MSR, into the microcode revision, being the
half that is not zero, high first. Returns undef if given undef, it does
not parse, or both halves are zero.

    parse_cpucontrol_msr("MSR 0x8b: 0x000000f4 0x00000000\n");    # 'f4'

=cut

sub parse_cpucontrol_msr {
	my ($text) = @_;

	return undef if !defined($text);
	return undef if $text !~ /MSR\s+0x[0-9a-f]+:\s+0x([0-9a-f]+)\s+0x([0-9a-f]+)/i;
	foreach my $half ( $1, $2 ) {
		my $revision = System::InvAndConf::CPU::Inventory::CPUs::microcode_revision($half);
		return $revision if defined($revision) && $revision ne '0';
	}

	return undef;
} ## end sub parse_cpucontrol_msr

=head2 cpuid_packages

Builds the CPU package items from CPUID, without C<model> and
C<max_mhz>. Returns undef if CPU 0 can not be read. If leaf 0xB is not
supported, it is one package with C<kern.smp.cores> and C<hw.ncpu>.

=cut

sub cpuid_packages {
	my $leaf0 = System::InvAndConf::CPU::Inventory::CPUID::cpuid( 0, 0 );
	return undef if !defined($leaf0);
	my $leaf1 = System::InvAndConf::CPU::Inventory::CPUID::cpuid( 0, 1 );
	my %common;
	$common{vendor} = System::InvAndConf::CPU::Inventory::CPUID::vendor($leaf0);
	if ( defined($leaf1) ) {
		my $signature = System::InvAndConf::CPU::Inventory::CPUID::signature( $leaf1->[0] );
		foreach my $signature_key ( keys( %{$signature} ) ) {
			$common{$signature_key} = $signature->{$signature_key};
		}
	}

	my $shifts;
	if ( $leaf0->[0] >= 0xb ) {
		my $read_leaf_b = sub {
			my ($subleaf) = @_;
			return System::InvAndConf::CPU::Inventory::CPUID::cpuid( 0, 0xb, $subleaf );
		};
		$shifts = System::InvAndConf::CPU::Inventory::CPUID::topology_shifts($read_leaf_b);
	}
	my $ncpu = System::InvAndConf::Sysctl::sysctl('hw.ncpu') // 0;
	my @ids;
	if ( defined($shifts) && $ncpu =~ /\A[1-9][0-9]*\z/ ) {
		foreach my $cpu ( 0 .. $ncpu - 1 ) {
			my $id = System::InvAndConf::CPU::Inventory::CPUID::x2apic_id($cpu);
			if ( !defined($id) ) {
				@ids = ();
				last;
			}
			push( @ids, $id );
		}
	} ## end if ( defined($shifts) && $ncpu =~ /\A[1-9][0-9]*\z/)
	if ( !@ids ) {
		my %package = %common;
		$package{package_id} = 0;
		$package{cores}      = System::InvAndConf::Sysctl::sysctl('kern.smp.cores');
		$package{threads}    = System::InvAndConf::Sysctl::sysctl('hw.ncpu');
		return [ \%package ];
	}

	my $packages = packages_from_x2apic( $shifts, @ids );

	# Each package gets the common fields, with its own fields winning.
	my @cpus;
	foreach my $package ( @{$packages} ) {
		my %cpu = %common;
		foreach my $package_key ( keys( %{$package} ) ) {
			$cpu{$package_key} = $package->{$package_key};
		}
		push( @cpus, \%cpu );
	}

	return \@cpus;
} ## end sub cpuid_packages

=head2 packages_from_x2apic

Groups x2APIC IDs into packages. Takes the hash ref from
L<System::InvAndConf::CPU::Inventory::CPUID/topology_shifts> and the ID of every CPU.
Returns an array ref of hash refs with C<package_id>, numbered from 0 in
order of the hardware package IDs, C<cores>, and C<threads>.

    packages_from_x2apic( { thread_shift => 1, package_shift => 4 }, 0, 1, 2, 3, 16, 17, 18, 19 );
    # [ { package_id => 0, cores => 2, threads => 4 }, { package_id => 1, cores => 2, threads => 4 } ]

=cut

sub packages_from_x2apic {
	my ( $shifts, @ids ) = @_;

	my %packages;
	foreach my $id (@ids) {
		my $package_id = $id >> $shifts->{package_shift};
		my $core_id    = $id >> $shifts->{thread_shift};
		if ( !defined( $packages{$package_id} ) ) {
			$packages{$package_id} = { cores => {}, threads => 0 };
		}
		my $package = $packages{$package_id};
		$package->{cores}{$core_id} = 1;
		$package->{threads}++;
	} ## end foreach my $id (@ids)

	# Renumber from 0, in order of the hardware package IDs.
	my @result;
	my $index = 0;
	foreach my $package_id ( sort { $a <=> $b } keys(%packages) ) {
		my $package = $packages{$package_id};
		push(
			@result,
			{
				package_id => $index,
				cores      => scalar( keys( %{ $package->{cores} } ) ),
				threads    => $package->{threads},
			}
		);
		$index++;
	} ## end foreach my $package_id ( sort { $a <=> $b } keys...)

	return \@result;
} ## end sub packages_from_x2apic

=head2 max_mhz

Returns the top clock from a C<dev.cpu.N.freq_levels> value, pairs of
MHz and milliwatts, or undef if given undef or nothing parses.

    max_mhz('3201/45000 3200/45000 2400/30000');    # 3201

=cut

sub max_mhz {
	my ($levels) = @_;

	return undef if !defined($levels);

	# Each level is MHz/milliwatts, so take the number before each slash.
	my $top_mhz;
	while ( $levels =~ /(?:\A|\s)([0-9]+)\//g ) {
		my $mhz = $1;
		if ( !defined($top_mhz) || $mhz > $top_mhz ) {
			$top_mhz = $mhz;
		}
	}

	return $top_mhz;
} ## end sub max_mhz

1;
