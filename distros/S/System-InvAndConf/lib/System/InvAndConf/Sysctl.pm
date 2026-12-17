package System::InvAndConf::Sysctl;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Sysctl - FreeBSD sysctl and dev. tree lookups

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Sysctl;

    my $ncpu   = System::InvAndConf::Sysctl::sysctl('hw.ncpu');
    my $device = System::InvAndConf::Sysctl::pci_device('ahcich0');
    # { name => 'ahci0', driver => 'ahci', unit => 0, pci_address => '0000:00:17.0' }

=head1 DESCRIPTION

The FreeBSD backends find most things via sysctl, including which PCI
device a driver instance is on, via its C<dev.$driver.$unit> tree.

=head1 FUNCTIONS

=head2 sysctl

Returns the value of a sysctl with trailing whitespace removed, or
undef if it does not exist or is empty.

    sysctl('hw.ncpu');    # 8

=cut

sub sysctl {
	my ($name) = @_;

	my $value = System::InvAndConf::Util::run_command( 'sysctl', '-n', $name );
	return undef if !defined($value);
	$value =~ s/\s+\z//;

	return undef if $value eq '';
	return $value;
} ## end sub sysctl

=head2 sysctl_tree

Returns a hash ref of every sysctl under a prefix to its value, from
C<sysctl -e PREFIX> via L</parse_sysctl_tree>, or undef if there is no
such tree.

    sysctl_tree('machdep.mitigations');
    # { 'machdep.mitigations.pti.state' => 'active', 'machdep.mitigations.pti.disable' => '0', ... }

=cut

sub sysctl_tree {
	my ($prefix) = @_;

	my $output = System::InvAndConf::Util::run_command( 'sysctl', '-e', $prefix );
	return undef if !defined($output);

	return parse_sysctl_tree($output);
}

=head2 parse_sysctl_tree

Parses C<sysctl -e> output, lines of C<name=value>, into a hash ref. A
line that does not start a sysctl continues the value of the one before
it, as a multi line value does. Trailing whitespace is removed.

    parse_sysctl_tree("machdep.mitigations.pti.state=active\n");
    # { 'machdep.mitigations.pti.state' => 'active' }

=cut

sub parse_sysctl_tree {
	my ($text) = @_;

	my %sysctls;
	my $current;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\A([a-zA-Z0-9_.%\-]+)=(.*)\z/ ) {
			$current = $1;
			$sysctls{$current} = $2;
			next;
		}
		next if !defined($current);
		$sysctls{$current} .= "\n" . $line;
	}
	foreach my $name ( keys(%sysctls) ) {
		$sysctls{$name} =~ s/\s+\z//;
	}

	return \%sysctls;
} ## end sub parse_sysctl_tree

=head2 jailed

Returns 1 if running in a jail, going by C<security.jail.jailed>, else
0.

    jailed();    # 1

=cut

sub jailed {
	my $jailed = sysctl('security.jail.jailed');

	return 1 if defined($jailed) && $jailed eq '1';
	return 0;
}

=head2 jail_hidden

Takes the exit code of a command reading devices, as from
L<System::InvAndConf::Util/run_command_status>, and returns 1 if it ran
but failed in a jail, else 0. A jail may have devices forwarded to it,
such as C</dev/pci>, so failing there means none were, which leaves
nothing to see rather than an error. -1, not run at all, is never.

    my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'pciconf', '-lv' );
    return [] if jail_hidden($exit);

=cut

sub jail_hidden {
	my ($exit) = @_;

	return 0 if !defined($exit) || $exit < 1;
	return jailed();
}

=head2 pci_address

Formats a PCI domain, bus, slot, and function as C<DDDD:BB:SS.F>, the
form Linux uses.

    pci_address( 0, 3, 0, 0 );    # '0000:03:00.0'

=cut

sub pci_address {
	my ( $domain, $bus, $slot, $function ) = @_;

	return sprintf( '%04x:%02x:%02x.%x', $domain, $bus, $slot, $function );
}

=head2 location_pci_address

Gets the PCI address from a C<%location> sysctl value, or undef if it
has none.

    location_pci_address('slot=0 function=0 dbsf=pci0:1:0:0 handle=\_SB_.PCI0.BR1A');    # '0000:01:00.0'

=cut

sub location_pci_address {
	my ($location) = @_;

	return undef if !defined($location);
	if ( $location =~ /dbsf=pci([0-9]+):([0-9]+):([0-9]+):([0-9]+)/ ) {
		my $domain   = $1;
		my $bus      = $2;
		my $slot     = $3;
		my $function = $4;
		return pci_address( $domain, $bus, $slot, $function );
	}

	return undef;
} ## end sub location_pci_address

=head2 pci_device

Follows a device up its C<%parent> sysctls to the first one with a PCI
C<%location>, so an AHCI channel such as C<ahcich0> resolves to C<ahci0>.
Returns undef if none is found within a few steps or it reaches a bus
such as USB, else a hash ref with C<name>, C<driver>, C<unit>, and
C<pci_address>.

    pci_device('ahcich0');
    # { name => 'ahci0', driver => 'ahci', unit => 0, pci_address => '0000:00:17.0' }

=cut

sub pci_device {
	my ($name) = @_;

	# Walk up at most four parents, with $name becoming each parent in turn.
	foreach my $depth ( 1 .. 4 ) {
		# Such as ahcich0, being driver ahcich and unit 0.
		return undef if $name !~ /\A(.*?)([0-9]+)\z/;
		my $driver      = $1;
		my $unit        = $2;
		my $pci_address = location_pci_address( sysctl( 'dev.' . $driver . '.' . $unit . '.%location' ) );
		if ( defined($pci_address) ) {
			return { name => $name, driver => $driver, unit => $unit, pci_address => $pci_address };
		}
		my $parent = sysctl( 'dev.' . $driver . '.' . $unit . '.%parent' );
		return undef if !defined($parent);
		# Stop at buses, as anything past them is not the device's controller.
		return undef if $parent =~ /\A(?:pci|usbus|uhub|nexus|acpi)[0-9]*\z/;
		$name = $parent;
	} ## end foreach my $depth ( 1 .. 4 )

	return undef;
} ## end sub pci_device

1;
