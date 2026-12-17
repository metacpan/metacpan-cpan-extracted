package System::InvAndConf::CPU::Inventory::NUMA::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Basename                           qw(basename);
use System::InvAndConf::Util                 qw();
use System::InvAndConf::CPU::Inventory::NUMA qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::NUMA::backends::Linux - Linux NUMA nodes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/devices/system/node/node*>, the C<cpulist> of each and the
C<MemTotal> of its C<meminfo>.

=head1 METHODS

=head2 collect

Returns an array ref of nodes, sorted by node, empty without any.
See L<System::InvAndConf::CPU::Inventory::NUMA> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @nodes;

	foreach my $dir ( glob( System::InvAndConf::Util::root_path('/sys/devices/system/node/node*') ) ) {
		next if basename($dir) !~ /\Anode([0-9]+)\z/;
		my $node    = $1 + 0;
		my $cpulist = System::InvAndConf::Util::read_text( $dir . '/cpulist' ) // '';
		my @cpus    = System::InvAndConf::CPU::Inventory::NUMA::cpu_list($cpulist);
		my $memory;
		my $meminfo = System::InvAndConf::Util::read_text( $dir . '/meminfo' ) // '';
		if ( $meminfo =~ /^Node\s+[0-9]+\s+MemTotal:\s+([0-9]+)\s+kB/m ) {
			my $memory_kb = $1;
			$memory = $memory_kb * 1024;
		}
		push(
			@nodes,
			{
				node      => $node,
				cpus      => System::InvAndConf::CPU::Inventory::NUMA::cpu_ranges(@cpus),
				cpu_count => scalar(@cpus),
				memory    => $memory
			}
		);
	} ## end foreach my $dir ( glob( System::InvAndConf::Util::root_path...))

	return [ sort { $a->{node} <=> $b->{node} } @nodes ];
} ## end sub collect

1;
