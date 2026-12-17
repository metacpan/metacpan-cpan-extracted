package System::InvAndConf::CPU::Inventory::Power::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::Power::backends::FreeBSD - FreeBSD CPU frequency and idle settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Whether powerd or powerdxx runs, by its PID file, and the
C<dev.cpufreq.0.freq_driver>, C<dev.hwpstate_intel.0.epp>, and
C<hw.acpi.cpu.cx_lowest> sysctls.

=head1 METHODS

=head2 collect

Returns a hash ref of the settings, each undef where it is not there.
C<turbo>, C<idle_driver>, C<min_mhz>, and C<max_mhz> are always undef.
See L<System::InvAndConf::CPU::Inventory::Power> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %power = map { $_ => undef } qw(governor driver epp turbo idle_driver cstate_limit min_mhz max_mhz);

	foreach my $daemon (qw(powerd powerdxx)) {
		my $pid = System::InvAndConf::Util::read_root( '/var/run/' . $daemon . '.pid' ) // '';
		# EPERM is a running process this user may not signal.
		if ( $pid =~ /\A([0-9]+)/ && ( kill( 0, $1 ) || $OS_ERROR{EPERM} ) ) {
			$power{governor} = $daemon;
			last;
		}
	}
	# Such as hwpstate_intel0, the unit number left off.
	my $freq_driver = System::InvAndConf::Sysctl::sysctl('dev.cpufreq.0.freq_driver');
	if ( defined($freq_driver) && $freq_driver =~ /\A([a-z_]+?)[0-9]*\z/ ) {
		$power{driver} = $1;
	}
	$power{epp}          = System::InvAndConf::Sysctl::sysctl('dev.hwpstate_intel.0.epp');
	$power{cstate_limit} = System::InvAndConf::Sysctl::sysctl('hw.acpi.cpu.cx_lowest');

	return \%power;
} ## end sub collect

1;
