package System::InvAndConf::CPU::Inventory::CPUID;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUID - x86 CPUID via FreeBSD's cpucontrol

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::CPUID;

    if ( System::InvAndConf::CPU::Inventory::CPUID::available() ) {
        my $leaf1 = System::InvAndConf::CPU::Inventory::CPUID::cpuid( 0, 1 );
        my $signature = System::InvAndConf::CPU::Inventory::CPUID::signature( $leaf1->[0] );
        # { family => 6, model_number => 158, stepping => 10 }
    }

=head1 DESCRIPTION

Reads CPUID with C<cpucontrol -i>, via C</dev/cpuctl$N>, which is only
there when the cpuctl module is loaded. It is never loaded from here,
as changing what is loaded in the kernel is not something an inventory
should do. It needs root, and only works on x86.

Leaf 0 gives the vendor, leaf 1 the family, model, and stepping, and
leaf 0xB the x2APIC ID of each CPU and how it splits into package, core,
and thread, which is the only way to count packages without dmidecode
or dmesg.

=head1 FUNCTIONS

=head2 available

Returns 1 if C</dev/cpuctl0> exists and C<cpucontrol> is installed,
else 0.

    available();    # 1 on FreeBSD with cpuctl loaded

=cut

sub available {
	return 0 if !-e System::InvAndConf::Util::root_path('/dev/cpuctl0');
	return 1 if defined( System::InvAndConf::Util::find_in_path('cpucontrol') );
	return 0;
}

=head2 cpuid

Runs C<cpucontrol -i $leaf[,$subleaf] /dev/cpuctl$cpu> and returns an
array ref of EAX, EBX, ECX, and EDX as numbers, or undef if it fails.

- cpu :: The CPU number.

- leaf :: The leaf.

- subleaf :: Optional subleaf, for leaves such as 0xB.

    my $registers = cpuid( 0, 0xb, 1 );    # [ 4, 12, 513, 0 ]

=cut

sub cpuid {
	my ( $cpu, $leaf, $subleaf ) = @_;

	my $level = sprintf( '0x%x', $leaf );
	if ( defined($subleaf) ) {
		$level .= sprintf( ',0x%x', $subleaf );
	}

	return parse_cpucontrol(
		System::InvAndConf::Util::run_command(
			'cpucontrol', '-i', $level, System::InvAndConf::Util::root_path( '/dev/cpuctl' . $cpu )
		)
	);
} ## end sub cpuid

=head2 parse_cpucontrol

Parses the output of C<cpucontrol -i> into an array ref of EAX, EBX,
ECX, and EDX as numbers. Returns undef if given undef or it is not
recognized.

    parse_cpucontrol("cpuid level 0x1: 0x000906ea 0x00100800 0x7ffafbff 0xbfebfbff\n");
    # [ 0x906ea, 0x100800, 0x7ffafbff, 0xbfebfbff ]

=cut

sub parse_cpucontrol {
	my ($text) = @_;

	return undef if !defined($text);
	return undef
		if $text !~ /cpuid level 0x[0-9a-f]+(?:,\s*level_type 0x[0-9a-f]+)?:\s*((?:0x[0-9a-f]+\s*){4})/i;

	return [ map { hex($_) } split( /\s+/, $1 ) ];
}

=head2 vendor

Turns the registers of leaf 0 into the vendor string, such as
C<GenuineIntel> or C<AuthenticAMD>. Returns undef if given undef.

    vendor( [ 0x16, 0x756e6547, 0x6c65746e, 0x49656e69 ] );    # 'GenuineIntel'

=cut

sub vendor {
	my ($registers) = @_;

	return undef if !defined($registers);
	my $vendor = pack( 'V3', $registers->[1], $registers->[3], $registers->[2] );
	$vendor =~ s/\0+\z//;

	return undef if $vendor eq '';
	return $vendor;
} ## end sub vendor

=head2 signature

Turns EAX of leaf 1 into a hash ref of C<family>, C<model_number>, and
C<stepping>, with the extended family and model folded in as the
vendors document, so they match what Linux and dmidecode show.

    signature(0x906ea);    # { family => 6, model_number => 158, stepping => 10 }

=cut

sub signature {
	my ($eax) = @_;

	my $stepping = $eax & 0xf;
	my $model    = ( $eax >> 4 ) & 0xf;
	my $family   = ( $eax >> 8 ) & 0xf;
	# The extended model counts for families 6 and 15, and the extended
	# family only for 15.
	if ( $family == 0x6 || $family == 0xf ) {
		my $extended_model = ( $eax >> 16 ) & 0xf;
		$model += $extended_model << 4;
	}
	if ( $family == 0xf ) {
		my $extended_family = ( $eax >> 20 ) & 0xff;
		$family += $extended_family;
	}

	return { family => $family, model_number => $model, stepping => $stepping };
} ## end sub signature

=head2 topology_shifts

Works out from the leaf 0xB subleaves of one CPU how many low bits of a
x2APIC ID are the thread and the core. Returns a hash ref with
C<thread_shift>, the bits below the core, and C<package_shift>, the
bits below the package, or undef if leaf 0xB is not supported.

Takes a code ref called with a subleaf number, returning its
registers, as from L</cpuid>.

    my $shifts = topology_shifts( sub { cpuid( 0, 0xb, $_[0] ) } );
    # { thread_shift => 1, package_shift => 4 }

=cut

sub topology_shifts {
	my ($subleaf) = @_;

	my %shifts;
	foreach my $index ( 0 .. 7 ) {
		my $registers = $subleaf->($index);
		if ( !defined($registers) ) {
			return undef if $index == 0;
			last;
		}
		my $type = ( $registers->[2] >> 8 ) & 0xff;
		last if $type == 0;
		my $shift = $registers->[0] & 0x1f;
		$shifts{thread_shift}  = $shift if $type == 1;
		$shifts{package_shift} = $shift;
	} ## end foreach my $index ( 0 .. 7 )
	return undef if !defined( $shifts{package_shift} );
	$shifts{thread_shift} //= 0;

	return \%shifts;
} ## end sub topology_shifts

=head2 x2apic_id

Returns the x2APIC ID of a CPU, EDX of leaf 0xB, or undef if it can not
be read.

    my $id = x2apic_id(3);    # 6

=cut

sub x2apic_id {
	my ($cpu) = @_;

	my $registers = cpuid( $cpu, 0xb, 0 );

	return undef if !defined($registers);
	return $registers->[3];
}

1;
