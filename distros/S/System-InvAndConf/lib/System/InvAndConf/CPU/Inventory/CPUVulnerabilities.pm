package System::InvAndConf::CPU::Inventory::CPUVulnerabilities;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUVulnerabilities - CPU vulnerabilities and whether each is mitigated

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::CPUVulnerabilities;

    my $vulnerabilities = System::InvAndConf::CPU::Inventory::CPUVulnerabilities->collect;
    foreach my $vulnerability ( @{$vulnerabilities} ) {
        print $vulnerability->{name}, ' ', $vulnerability->{state}, "\n";
    }

=head1 DESCRIPTION

Collects an array ref of the CPU vulnerabilities the kernel knows of,
sorted by name, as hash refs.

- name :: The Linux name, such as C<meltdown>, C<spectre_v1>,
C<spectre_v2>, C<spec_store_bypass>, C<l1tf>, C<mds>,
C<tsx_async_abort>, C<itlb_multihit>, C<srbds>, C<mmio_stale_data>,
C<retbleed>, C<gather_data_sampling>, C<spec_rstack_overflow>, or
C<reg_file_data_sampling>. FreeBSD's are mapped to those where there is
one, and keep their own name otherwise.

- state :: C<mitigated>, C<vulnerable>, C<not_affected>, or C<unknown>.

- status :: The kernel's own text, such as C<Mitigation: PTI> on Linux
or C<active> on FreeBSD.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::FreeBSD>

- Linux :: L<System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>. Returns undef where the kernel
has nothing to say, so the type is skipped.

=cut

1;
