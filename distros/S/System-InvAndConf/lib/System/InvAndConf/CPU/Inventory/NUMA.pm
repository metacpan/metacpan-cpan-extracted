package System::InvAndConf::CPU::Inventory::NUMA;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::CPU::Inventory::NUMA - NUMA nodes, with their CPUs and memory

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::NUMA;

    my $nodes = System::InvAndConf::CPU::Inventory::NUMA->collect;
    # [ { node => 0, cpus => '0-7,16-23', cpu_count => 16, memory => 68719476736 }, ... ]

=head1 DESCRIPTION

The NUMA nodes, as C<cpu.numa> of the report, for telling how CPUs and
memory are split, such as a node with no memory, or one with far less
than the rest.

Linux reads C</sys/devices/system/node/node*>, its C<cpulist> and the
C<MemTotal> of its C<meminfo>. FreeBSD calls them domains, and reads
C<vm.ndomains>, the C<dev.cpu.N.%domain> sysctls, and
C<vm.domain.N.stats.page_count> times C<hw.pagesize>. A FreeBSD kernel
without NUMA has one domain and no C<%domain> sysctls, so every CPU is
put in domain 0.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::CPU::Inventory::NUMA::backends::FreeBSD>

- Linux :: L<System::InvAndConf::CPU::Inventory::NUMA::backends::Linux>

=head1 METHODS

=head2 collect

Returns an array ref of nodes, sorted by node, each a hash ref of...

- node :: The node number.

- cpus :: Its CPUs as a list of ranges, such as C<0-7,16-23>, or C<''>
for a node with none, as one of only memory.

- cpu_count :: How many CPUs.

- memory :: Its memory in bytes, or undef if it can not be read.

Empty if the OS says nothing of nodes. Takes C<os>, as C<$OSNAME>, to
read as another OS, for tests. Dies if the OS is not supported.
Collected by the backend for the OS, see
L<System::InvAndConf::Type/collect>.

    my $nodes = System::InvAndConf::CPU::Inventory::NUMA->collect( os => 'freebsd' );

=cut

=head1 FUNCTIONS

=head2 cpu_list

Turns a CPU list, such as C<0-3,8>, into the CPU numbers, sorted, with
duplicates dropped. Parts that are not a number or range are skipped.

    cpu_list('0-3,8');    # ( 0, 1, 2, 3, 8 )
    cpu_list('');         # ()

=cut

sub cpu_list {
	my ($list) = @_;

	my %cpus;
	foreach my $part ( split( /,/, $list // '' ) ) {
		$part =~ s/\s+//g;
		if ( $part =~ /\A([0-9]+)-([0-9]+)\z/ ) {
			my $first = $1;
			my $last  = $2;
			foreach my $cpu ( $first .. $last ) {
				$cpus{$cpu} = 1;
			}
		} elsif ( $part =~ /\A([0-9]+)\z/ ) {
			$cpus{ $1 + 0 } = 1;
		}
	} ## end foreach my $part ( split( /,/, $list // '' ) )

	return sort { $a <=> $b } keys(%cpus);
} ## end sub cpu_list

=head2 cpu_ranges

Turns sorted CPU numbers into a list of ranges, the form Linux gives,
runs of two or more as C<first-last>, so the same CPUs are always the
same string whatever the OS.

    cpu_ranges( 0, 1, 2, 3, 8, 9 );    # '0-3,8-9'
    cpu_ranges(5);                     # '5'
    cpu_ranges();                      # ''

=cut

sub cpu_ranges {
	my (@cpus) = @_;

	my @ranges;
	foreach my $cpu (@cpus) {
		if ( @ranges && $ranges[-1][1] + 1 == $cpu ) {
			$ranges[-1][1] = $cpu;
		} else {
			push( @ranges, [ $cpu, $cpu ] );
		}
	}

	return join( ',', map { $_->[0] == $_->[1] ? $_->[0] : $_->[0] . '-' . $_->[1] } @ranges );
} ## end sub cpu_ranges

1;
