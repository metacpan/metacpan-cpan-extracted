package System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUVulnerabilities::backends::Linux - Linux CPU vulnerabilities

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The files under C</sys/devices/system/cpu/vulnerabilities/>, one per
vulnerability, named as it, holding one line of status.

=head1 METHODS

=head2 collect

Returns an array ref of vulnerability items, see
L<System::InvAndConf::CPU::Inventory::CPUVulnerabilities>, or undef if the dir is not
there, as on a kernel too old to have it.

=cut

sub collect {
	my $dir = System::InvAndConf::Util::root_path('/sys/devices/system/cpu/vulnerabilities');
	return undef if !-d $dir;

	my @items;
	foreach my $file ( sort( glob( $dir . '/*' ) ) ) {
		my $status = System::InvAndConf::Util::read_text($file);
		next if !defined($status);
		push( @items, { name => basename($file), state => vulnerability_state($status), status => $status } );
	}

	return \@items;
} ## end sub collect

=head2 vulnerability_state

Works out the state from a vulnerability file's text, by how it starts.
C<Mitigation:> is C<mitigated>, C<Vulnerable> is C<vulnerable>, C<Not
affected> is C<not_affected>, and anything else, such as C<Unknown: No
mitigations>, is C<unknown>. A C<KVM:> before it, as C<itlb_multihit>
has, is skipped over.

    vulnerability_state('Mitigation: PTI');          # 'mitigated'
    vulnerability_state('KVM: Vulnerable');          # 'vulnerable'
    vulnerability_state('Vulnerable; SMT vulnerable');    # 'vulnerable'

=cut

sub vulnerability_state {
	my ($status) = @_;

	my $text = $status // '';
	$text =~ s/\AKVM:\s*//;
	return 'mitigated'    if $text =~ /\AMitigation:/;
	return 'vulnerable'   if $text =~ /\AVulnerable\b/;
	return 'not_affected' if $text =~ /\ANot affected\b/;

	return 'unknown';
} ## end sub vulnerability_state

1;
