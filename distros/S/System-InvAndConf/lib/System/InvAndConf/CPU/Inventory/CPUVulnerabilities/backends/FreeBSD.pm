package System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Sysctl qw();
use System::InvAndConf::Util   qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::FreeBSD - FreeBSD CPU vulnerabilities

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Names under machdep.mitigations to the Linux names.
our %NAMES = (
	pti      => 'meltdown',
	ibrs     => 'spectre_v2',
	ssb      => 'spec_store_bypass',
	mds      => 'mds',
	taa      => 'tsx_async_abort',
	rngds    => 'srbds',
	rfds     => 'reg_file_data_sampling',
	zenbleed => 'zenbleed',
);

# The flaws, by their Linux names, only Intel CPUs have. FreeBSD says
# inactive for these on any other CPU, as there is nothing to turn on.
our %INTEL_ONLY = map { $_ => 1 } qw(mds tsx_async_abort srbds reg_file_data_sampling);

# The sysctls of a FreeBSD without the machdep.mitigations tree, and
# the Linux names.
our @OLD_SYSCTLS = (
	[ 'vm.pmap.pti'                         => 'meltdown' ],
	[ 'hw.ibrs_active'                      => 'spectre_v2' ],
	[ 'hw.spec_store_bypass_disable_active' => 'spec_store_bypass' ],
	[ 'hw.mds_disable_state'                => 'mds' ],
);

=head1 DESCRIPTION

The C<machdep.mitigations> sysctl tree, an item per C<.state> leaf, or
C<.active> leaf for those without one, such as C<ssb> and C<ibrs>,
named as in C<%NAMES> or by its FreeBSD name, such as
C<machdep.mitigations.pti.state> being C<meltdown>. On a FreeBSD without
that tree, the older sysctls in C<@OLD_SYSCTLS>.

A vulnerable flaw in C<%INTEL_ONLY> is not_affected when the CPU is not
Intel's, going by the C<Origin> in C</var/run/dmesg.boot>.

=head1 METHODS

=head2 collect

Returns an array ref of vulnerability items, see
L<System::InvAndConf::CPU::Inventory::CPUVulnerabilities>, or undef if neither the tree
nor any of the old sysctls is there.

=cut

sub collect {
	my $items = tree_items( System::InvAndConf::Sysctl::sysctl_tree('machdep.mitigations') );
	if ( !@{$items} ) {
		$items = old_sysctl_items();
	}
	return undef if !@{$items};

	my $vendor;
	if ( ( System::InvAndConf::Util::read_root('/var/run/dmesg.boot') // '' ) =~ /^\s*Origin\s*=\s*"([^"]+)"/m ) {
		$vendor = $1;
	}
	foreach my $item ( @{$items} ) {
		next if !$INTEL_ONLY{ $item->{name} } || $item->{state} ne 'vulnerable';
		next if !defined($vendor) || $vendor eq 'GenuineIntel';
		$item->{state} = 'not_affected';
	}

	return $items;
}

=head2 tree_items

Turns the C<machdep.mitigations> tree, as from
L<System::InvAndConf::Sysctl/sysctl_tree>, into items, one per
mitigation, sorted by name. Its C<.state> leaf is used, or its
C<.active> leaf, C<1> or C<0>, if it has no C<.state>, as with C<ssb>
and C<ibrs>. Empty for undef.

    tree_items( { 'machdep.mitigations.pti.state' => 'active', 'machdep.mitigations.ssb.active' => '0' } );
    # [ { name => 'meltdown', state => 'mitigated', status => 'active' },
    #   { name => 'spec_store_bypass', state => 'vulnerable', status => '0' } ]

=cut

sub tree_items {
	my ($tree) = @_;

	# The .state and .active leaves of each mitigation.
	my %leaves_of;
	foreach my $sysctl ( keys( %{ $tree // {} } ) ) {
		next if $sysctl !~ /\Amachdep\.mitigations\.([a-z0-9_]+)\.(state|active)\z/;
		$leaves_of{$1}{$2} = $tree->{$sysctl};
	}

	my @items;
	foreach my $mitigation ( keys(%leaves_of) ) {
		my $value = $leaves_of{$mitigation}{state} // $leaves_of{$mitigation}{active};
		push(
			@items,
			{
				name   => $NAMES{$mitigation} // $mitigation,
				state  => vulnerability_state($value),
				status => $value
			}
		);
	}

	return [ sort { $a->{name} cmp $b->{name} } @items ];
} ## end sub tree_items

=head2 old_sysctl_items

Reads the sysctls in C<@OLD_SYSCTLS> and returns items for those that
are there, sorted by name.

    my $items = old_sysctl_items();
    # [ { name => 'meltdown', state => 'mitigated', status => '1' }, ... ]

=cut

sub old_sysctl_items {
	my @items;
	foreach my $old_sysctl (@OLD_SYSCTLS) {
		my ( $sysctl, $name ) = @{$old_sysctl};
		my $value = System::InvAndConf::Sysctl::sysctl($sysctl);
		next if !defined($value);
		push( @items, { name => $name, state => vulnerability_state($value), status => $value } );
	}

	return [ sort { $a->{name} cmp $b->{name} } @items ];
} ## end sub old_sysctl_items

=head2 vulnerability_state

Works out the state from a C<.state> value or an old sysctl's value.
C<active>, C<enabled>, and C<1> are C<mitigated>, as are the states
that name the mitigation in use, C<VERW>, C<TSX disabled>, and
C<software ...>. C<inactive>, C<disabled>, and C<0> are C<vulnerable>.
C<not vulnerable>, C<not applicable>, C<not affected>, and
C<TSX not present> are C<not_affected>. Anything else is C<unknown>.

    vulnerability_state('active');             # 'mitigated'
    vulnerability_state('inactive');           # 'vulnerable'
    vulnerability_state('not vulnerable');     # 'not_affected'
    vulnerability_state('TSX not present');    # 'not_affected'

=cut

sub vulnerability_state {
	my ($value) = @_;

	my $text = lc( $value // '' );
	$text =~ s/\A\s+|\s+\z//g;
	return 'not_affected' if $text =~ /\A(?:not (?:vulnerable|applicable|affected)\b|tsx not present\z)/;
	return 'mitigated'    if $text =~ /\A(?:active|enabled|1)\z/;
	return 'vulnerable'   if $text =~ /\A(?:inactive|disabled|0)\z/;
	return 'mitigated'    if $text =~ /\A(?:verw\b|tsx disabled\b|software\s)/;

	return 'unknown';
} ## end sub vulnerability_state

1;
