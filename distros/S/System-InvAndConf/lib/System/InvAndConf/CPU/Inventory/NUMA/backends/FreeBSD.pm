package System::InvAndConf::CPU::Inventory::NUMA::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Sysctl               qw();
use System::InvAndConf::CPU::Inventory::NUMA qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::NUMA::backends::FreeBSD - FreeBSD NUMA domains

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<vm.ndomains>, the C<dev.cpu.N.%domain> sysctls, and
C<vm.domain.N.stats.page_count> times C<hw.pagesize>. A kernel without
NUMA has one domain and no C<%domain> sysctls, so every CPU is put in
domain 0.

=head1 METHODS

=head2 collect

Returns an array ref of nodes, sorted by node, empty without C<vm.ndomains>.
See L<System::InvAndConf::CPU::Inventory::NUMA> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @nodes;

	my $domain_count = System::InvAndConf::Sysctl::sysctl('vm.ndomains');
	return [] if !defined($domain_count) || $domain_count !~ /\A[0-9]+\z/ || $domain_count < 1;

	# CPU number to its domain, all in domain 0 without the sysctls
	my %cpu_domains;
	my $cpu_tree = System::InvAndConf::Sysctl::sysctl_tree('dev.cpu') // {};
	foreach my $name ( keys( %{$cpu_tree} ) ) {
		next if $name !~ /\Adev\.cpu\.([0-9]+)\.%domain\z/;
		$cpu_domains{$1} = $cpu_tree->{$name};
	}
	if ( !%cpu_domains ) {
		my $cpu_total = System::InvAndConf::Sysctl::sysctl('hw.ncpu') // 0;
		foreach my $cpu ( 0 .. $cpu_total - 1 ) {
			$cpu_domains{$cpu} = 0;
		}
	}
	my $page_size = System::InvAndConf::Sysctl::sysctl('hw.pagesize');
	foreach my $node ( 0 .. $domain_count - 1 ) {
		my @cpus = sort { $a <=> $b } grep { $cpu_domains{$_} == $node } keys(%cpu_domains);
		my $memory;
		my $pages = System::InvAndConf::Sysctl::sysctl( 'vm.domain.' . $node . '.stats.page_count' );
		if ( defined($pages) && defined($page_size) ) {
			$memory = $pages * $page_size;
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
	} ## end foreach my $node ( 0 .. $domain_count - 1 )

	return [ sort { $a->{node} <=> $b->{node} } @nodes ];
} ## end sub collect

1;
