package System::InvAndConf::CPU::Inventory::CPUs::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Util                 qw();
use System::InvAndConf::CPU::Inventory::CPUs qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUs::backends::Linux - Linux CPU packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The packages, cores, and threads come from
C</sys/devices/system/cpu/cpu*/topology>, and the rest from
C</proc/cpuinfo> for the first CPU of each package, with the max clock
from its C<cpufreq/cpuinfo_max_freq> and the microcode revision from
its C<microcode> line, and the flags from its C<flags> line, or
C<Features> on ARM.

ARM's C</proc/cpuinfo> only has the implementer and part numbers, so if
it has no C<vendor_id> or C<model name> and C<lscpu> is installed, its
names are used, such as C<ARM> and C<Cortex-A72>. The part number is
then C<model_number>, and the implementer number is kept in
C<raw.implementer>.

=head1 METHODS

=head2 collect

Returns an array ref of CPU package items.

=cut

sub collect {
	my $cpuinfo = parse_cpuinfo( System::InvAndConf::Util::read_root('/proc/cpuinfo') );

	my %packages;
	foreach my $dir ( glob( System::InvAndConf::Util::root_path('/sys/devices/system/cpu/cpu[0-9]*') ) ) {
		next if $dir !~ /cpu([0-9]+)\z/;
		my $number  = $1;
		my $package = System::InvAndConf::Util::read_text( $dir . '/topology/physical_package_id' );
		next if !defined($package);
		$package = 0 if $package < 0;
		my $core = System::InvAndConf::Util::read_text( $dir . '/topology/core_id' ) // $number;

		if ( !defined( $packages{$package} ) ) {
			$packages{$package} = { cores => {}, threads => 0, first => $number };
		}
		my $entry = $packages{$package};
		$entry->{cores}{$core} = 1;
		$entry->{threads}++;
		$entry->{first} = $number if $number < $entry->{first};
	} ## end foreach my $dir ( glob( System::InvAndConf::Util::root_path...))

	my $lscpu;
	my @cpus;
	foreach my $package ( sort { $a <=> $b } keys(%packages) ) {
		my $first = $packages{$package}{first};
		# Use the package's first processor from /proc/cpuinfo, else the
		# lowest numbered one, as all of them should describe the same CPU.
		my $info;
		my @processor_numbers = sort { $a <=> $b } keys( %{$cpuinfo} );
		if ( defined( $cpuinfo->{$first} ) ) {
			$info = $cpuinfo->{$first};
		} elsif ( defined( $processor_numbers[0] ) ) {
			$info = $cpuinfo->{ $processor_numbers[0] };
		} else {
			$info = {};
		}
		my $max = System::InvAndConf::Util::read_root(
			'/sys/devices/system/cpu/cpu' . $first . '/cpufreq/cpuinfo_max_freq' );
		my %cpu = (
			package_id   => $package + 0,
			vendor       => $info->{vendor_id},
			model        => $info->{'model name'},
			family       => $info->{'cpu family'},
			model_number => $info->{model}    // $info->{'CPU part'},
			stepping     => $info->{stepping} // $info->{'CPU revision'},
			cores        => scalar( keys( %{ $packages{$package}{cores} } ) ),
			threads      => $packages{$package}{threads},
			max_mhz      => undef,
			microcode    => System::InvAndConf::CPU::Inventory::CPUs::microcode_revision( $info->{microcode} ),
			flags        => System::InvAndConf::CPU::Inventory::CPUs::flags_text( $info->{flags} // $info->{Features} ),
			raw          => { microcode => $info->{microcode} },
		);
		# only ARM has one, and a key that comes and goes would be a change
		$cpu{raw}{implementer} = $info->{'CPU implementer'} if defined( $info->{'CPU implementer'} );
		if ( defined($max) && $max =~ /\A[0-9]+\z/ ) {
			$cpu{max_mhz} = int( $max / 1000 );
		}
		if ( !defined( $cpu{vendor} ) || !defined( $cpu{model} ) ) {
			if ( !defined($lscpu) ) {
				$lscpu = lscpu();
			}
			if ( !defined( $cpu{vendor} ) ) {
				if ( defined( $lscpu->{'Vendor ID'} ) ) {
					$cpu{vendor} = $lscpu->{'Vendor ID'};
				} else {
					$cpu{vendor} = $info->{'CPU implementer'};
				}
			}
			if ( !defined( $cpu{model} ) ) {
				if ( defined( $lscpu->{'Model name'} ) ) {
					$cpu{model} = $lscpu->{'Model name'};
				} elsif ( defined( $info->{Model} ) ) {
					$cpu{model} = $info->{Model};
				} else {
					$cpu{model} = $info->{Hardware};
				}
			}
		} ## end if ( !defined( $cpu{vendor} ) || !defined(...))
		push( @cpus, \%cpu );
	} ## end foreach my $package ( sort { $a <=> $b } keys(%packages...))

	return \@cpus;
} ## end sub collect

=head2 parse_cpuinfo

Parses C</proc/cpuinfo> into a hash ref of processor numbers to hash
refs of fields. Fields outside a processor block, such as C<Hardware> on
ARM, are added to every processor.

    parse_cpuinfo("processor\t: 0\nvendor_id\t: GenuineIntel\n");    # { 0 => { processor => 0, vendor_id => 'GenuineIntel' } }

=cut

sub parse_cpuinfo {
	my ($text) = @_;

	my %processors;
	my %global;
	foreach my $block ( split( /\n\s*\n/, $text // '' ) ) {
		my %fields;
		foreach my $line ( split( /\n/, $block ) ) {
			if ( $line =~ /\A([^:]+?)\s*:\s*(.*)\z/ ) {
				$fields{$1} = $2;
			}
		}
		if ( defined( $fields{processor} ) && $fields{processor} =~ /\A[0-9]+\z/ ) {
			$processors{ $fields{processor} } = \%fields;
		} else {
			foreach my $field_name ( keys(%fields) ) {
				$global{$field_name} = $fields{$field_name};
			}
		}
	} ## end foreach my $block ( split( /\n\s*\n/, $text // ...))
	# Global fields only fill gaps, a processor's own fields win.
	foreach my $processor ( values(%processors) ) {
		foreach my $field_name ( keys(%global) ) {
			if ( !exists( $processor->{$field_name} ) ) {
				$processor->{$field_name} = $global{$field_name};
			}
		}
	}

	return \%processors;
} ## end sub parse_cpuinfo

=head2 lscpu

Runs C<lscpu -J> and returns its fields, via L</parse_lscpu>. Empty if
lscpu is not installed, fails, or is too old for C<-J>.

    lscpu();    # { 'Vendor ID' => 'ARM', 'Model name' => 'Cortex-A72', ... }

=cut

sub lscpu {
	return parse_lscpu( System::InvAndConf::Util::run_command( 'lscpu', '-J' ) );
}

=head2 parse_lscpu

Parses C<lscpu -J> output into a hash ref of field names, without the
trailing colon, to values. Newer versions nest fields under
C<children>, which are flattened. If a field shows up more than once,
as C<Model name> does on a CPU with more than one kind of core, the
first is kept. Returns an empty hash ref if given undef or bad JSON.

    parse_lscpu('{"lscpu":[{"field":"Vendor ID:","data":"ARM"}]}');    # { 'Vendor ID' => 'ARM' }

=cut

sub parse_lscpu {
	my ($json) = @_;

	return {} if !defined($json);
	my $data = eval { JSON->new->decode($json) };
	return {} if ref($data) ne 'HASH';
	return {} if ref( $data->{lscpu} ) ne 'ARRAY';

	my %fields;
	my @todo = @{ $data->{lscpu} };
	while ( defined( my $entry = shift(@todo) ) ) {
		next if ref($entry) ne 'HASH';
		if ( defined( $entry->{field} ) && defined( $entry->{data} ) ) {
			my $name = $entry->{field};
			$name =~ s/:\z//;
			if ( !defined( $fields{$name} ) ) {
				$fields{$name} = $entry->{data};
			}
		}
		# Children go to the front, so they are read in order before the
		# next sibling.
		if ( ref( $entry->{children} ) eq 'ARRAY' ) {
			unshift( @todo, @{ $entry->{children} } );
		}
	} ## end while ( defined( my $entry = shift(@todo) ) )

	return \%fields;
} ## end sub parse_lscpu

1;
