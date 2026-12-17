package System::InvAndConf::CPU::Inventory::Power;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::CPU::Inventory::Power - CPU frequency and idle settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::Power;

    my $power = System::InvAndConf::CPU::Inventory::Power->collect;
    # { governor => 'powersave', driver => 'intel_pstate', epp => 'balance_performance', turbo => 1,
    #   idle_driver => 'intel_idle', cstate_limit => undef, min_mhz => 800, max_mhz => 4600 }

=head1 DESCRIPTION

How the CPUs are set to trade speed for power, as C<cpu.power> of the
report, for telling why one host of a kind is slower than the rest.

Linux reads cpufreq and cpuidle under C</sys/devices/system/cpu>, and
C</proc/cmdline> for C-state limits. FreeBSD reads sysctls and whether
powerd runs. A VM usually has none of it, so gets undef for the lot.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::CPU::Inventory::Power::backends::FreeBSD>

- Linux :: L<System::InvAndConf::CPU::Inventory::Power::backends::Linux>

=head1 METHODS

=head2 collect

Returns a hash ref of...

- governor :: Linux's cpufreq governor, such as C<powersave>,
C<performance>, or C<schedutil>, comma separated if the CPUs differ.
FreeBSD's C<powerd> or C<powerdxx> if running. Else undef.

- driver :: What sets the frequency, Linux's cpufreq driver, such as
C<intel_pstate>, C<amd-pstate-epp>, or C<acpi-cpufreq>, or FreeBSD's,
such as C<hwpstate_intel>, C<hwpstate>, or C<est>. Else undef.

- epp :: The energy performance preference, Linux's as a name, such as
C<balance_performance>, comma separated if the CPUs differ, FreeBSD's
C<hwpstate_intel> one as a number, 0 for performance to 100 for power.
Else undef.

- turbo :: 1 if turbo or boost is allowed, 0 if not, or undef if not
known. Linux only, from C<intel_pstate/no_turbo>, else C<cpufreq/boost>.

- idle_driver :: Linux's cpuidle driver, such as C<intel_idle>,
C<acpi_idle>, or C<haltpoll>. Else undef.

- cstate_limit :: The deepest C-state allowed, Linux's
C<intel_idle.max_cstate> or C<processor.max_cstate> from the kernel
command line, such as C<1>, undef if neither is set, or FreeBSD's
C<hw.acpi.cpu.cx_lowest>, such as C<C1> or C<Cmax>.

- min_mhz, max_mhz :: Linux's frequency limits for CPU 0 now, its
C<scaling_min_freq> and C<scaling_max_freq>, in MHz. Else undef. The
CPU's own top speed is C<max_mhz> of C<cpu.packages>.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported.
Collected by the backend for the OS, see
L<System::InvAndConf::Type/collect>.

=cut

1;
