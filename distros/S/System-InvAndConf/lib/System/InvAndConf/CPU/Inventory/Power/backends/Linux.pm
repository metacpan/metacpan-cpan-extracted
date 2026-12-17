package System::InvAndConf::CPU::Inventory::Power::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::Power::backends::Linux - Linux CPU frequency and idle settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

cpufreq and cpuidle under C</sys/devices/system/cpu>, and
C</proc/cmdline> for the C-state limit.

=head1 METHODS

=head2 collect

Returns a hash ref of the settings, each undef where it is not there, as in a VM.
See L<System::InvAndConf::CPU::Inventory::Power> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %power = map { $_ => undef } qw(governor driver epp turbo idle_driver cstate_limit min_mhz max_mhz);

	my $cpu_dir = '/sys/devices/system/cpu';
	# Distinct values of a cpufreq file across the CPUs, comma separated,
	# or undef if no CPU has it.
	my $distinct = sub {
		my ($file) = @_;
		my %values;
		foreach
			my $path ( glob( System::InvAndConf::Util::root_path( $cpu_dir . '/cpu[0-9]*/cpufreq/' . $file ) ) )
		{
			my $value = System::InvAndConf::Util::read_text($path);
			$values{$value} = 1 if defined($value) && $value ne '';
		}
		return %values ? join( ',', sort( keys(%values) ) ) : undef;
	}; ## end $distinct = sub
	$power{governor} = $distinct->('scaling_governor');
	$power{epp}      = $distinct->('energy_performance_preference');
	$power{driver}   = System::InvAndConf::Util::read_root( $cpu_dir . '/cpu0/cpufreq/scaling_driver' );

	my $no_turbo = System::InvAndConf::Util::read_root( $cpu_dir . '/intel_pstate/no_turbo' );
	my $boost    = System::InvAndConf::Util::read_root( $cpu_dir . '/cpufreq/boost' )
		// System::InvAndConf::Util::read_root( $cpu_dir . '/cpufreq/policy0/boost' );
	if ( defined($no_turbo) && $no_turbo =~ /\A[01]\z/ ) {
		$power{turbo} = $no_turbo ? 0 : 1;
	} elsif ( defined($boost) && $boost =~ /\A[01]\z/ ) {
		$power{turbo} = $boost + 0;
	}

	$power{idle_driver} = System::InvAndConf::Util::read_root( $cpu_dir . '/cpuidle/current_driver' );
	my $cmdline = System::InvAndConf::Util::read_root('/proc/cmdline') // '';
	if ( $cmdline =~ /(?:\A|\s)intel_idle\.max_cstate=(\S+)/ ) {
		$power{cstate_limit} = $1;
	} elsif ( $cmdline =~ /(?:\A|\s)processor\.max_cstate=(\S+)/ ) {
		$power{cstate_limit} = $1;
	}

	foreach my $limit (qw(min max)) {
		my $khz = System::InvAndConf::Util::read_root( $cpu_dir . '/cpu0/cpufreq/scaling_' . $limit . '_freq' );
		$power{ $limit . '_mhz' } = int( $khz / 1000 ) if defined($khz) && $khz =~ /\A[0-9]+\z/;
	}

	return \%power;
} ## end sub collect

1;
