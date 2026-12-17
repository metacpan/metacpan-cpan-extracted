package System::InvAndConf::CPU::Inventory::Virtualization;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                  qw(-no_match_vars);
use System::InvAndConf::Util                 qw();
use System::InvAndConf::Sysctl               qw();
use System::InvAndConf::CPU::Inventory::CPUs qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::Virtualization - whether the host can run VMs, and pass devices to them

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::Virtualization;

    my $virtualization = System::InvAndConf::CPU::Inventory::Virtualization->collect;
    # { extensions => 'vmx', iommu => 1, nested => 0, hypervisor => 'kvm_intel' }

=head1 DESCRIPTION

Whether the host can be a VM host, as C<cpu.virtualization> of the
report: the CPU's virtualization extension, whether an IOMMU is on for
passing devices through, and the hypervisor module loaded. What VMs it
has is in L<System::InvAndConf::Virtualization>, and what it runs under
itself in C<host.system>.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- extensions :: C<vmx> for Intel VT-x or C<svm> for AMD-V if the CPU
flags have it, see L<System::InvAndConf::CPU::Inventory::CPUs/host_flags>,
else undef. A VM only has it if nested virtualization is passed to it.

- iommu :: 1 if an IOMMU is on, 0 if not, or undef if not known. Linux
goes by C</sys/class/iommu> having entries. On FreeBSD only bhyve's vmm
sets the IOMMU up, so it is C<hw.vmm.iommu.initialized> with vmm
loaded, and undef without it.

- nested :: Linux only, 1 if KVM lets its guests run VMs, 0 if not, from
the C<nested> parameter of C<kvm_intel> or C<kvm_amd>, or undef if
neither is loaded.

- hypervisor :: The hypervisor module loaded, C<kvm_intel> or
C<kvm_amd> on Linux, C<vmm> on FreeBSD, else undef.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os             = $opts{os} // $OSNAME;
	my %virtualization = ( extensions => undef, iommu => undef, nested => undef, hypervisor => undef );

	my %flags = map { $_ => 1 } split( /,/, System::InvAndConf::CPU::Inventory::CPUs::host_flags( os => $os ) // '' );
	foreach my $extension (qw(vmx svm)) {
		$virtualization{extensions} = $extension if $flags{$extension};
	}

	if ( $os eq 'linux' ) {
		my @iommus = glob( System::InvAndConf::Util::root_path('/sys/class/iommu/*') );
		$virtualization{iommu} = @iommus ? 1 : 0;
		foreach my $module (qw(kvm_intel kvm_amd)) {
			next if !-d System::InvAndConf::Util::root_path( '/sys/module/' . $module );
			$virtualization{hypervisor} = $module;
			my $nested = System::InvAndConf::Util::read_root( '/sys/module/' . $module . '/parameters/nested' ) // '';
			if ( $nested =~ /\A(?:Y|1)\z/ ) {
				$virtualization{nested} = 1;
			} elsif ( $nested =~ /\A(?:N|0)\z/ ) {
				$virtualization{nested} = 0;
			}
			last;
		} ## end foreach my $module (qw(kvm_intel kvm_amd))
	} elsif ( $os eq 'freebsd' ) {
		my $iommu = System::InvAndConf::Sysctl::sysctl('hw.vmm.iommu.initialized');
		if ( defined($iommu) || -e System::InvAndConf::Util::root_path('/dev/vmm') ) {
			$virtualization{hypervisor} = 'vmm';
			$virtualization{iommu}      = $iommu ? 1 : 0 if defined($iommu);
		}
	} else {
		die( $class . ' is not supported on ' . $os . "\n" );
	}

	return \%virtualization;
} ## end sub collect

1;
