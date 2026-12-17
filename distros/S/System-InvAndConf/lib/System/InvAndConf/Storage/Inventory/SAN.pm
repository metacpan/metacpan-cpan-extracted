package System::InvAndConf::Storage::Inventory::SAN;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::SAN - iSCSI sessions, iSCSI targets served, and Fibre Channel ports

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::SAN;

    my $san = System::InvAndConf::Storage::Inventory::SAN->collect;
    # { iscsi => { sessions => [ ... ], targets => [ ... ], luns => [ ... ], target_sessions => [ ... ] },
    #   fc    => { ports => [ ... ] } }

=head1 DESCRIPTION

Collects the SAN storage the host reaches, and the iSCSI targets it
serves via ctld on FreeBSD or LIO on Linux, as a hash ref of C<iscsi>
and C<fc>, each a hash ref of array refs of hash refs. Each is empty on
a host with none. The three target side
ones are undef if what they come from is there but can not be read,
such as C<ctladm> failing, so a caller can tell none from not knowing.
CHAP secrets are never read.

=head2 iscsi.sessions

One per iSCSI session the host has logged in.

- target :: The target's IQN.

- portal :: The portal it is reached over, as C<address:port>.

- initiator :: The initiator IQN used.

- state :: The session state as the OS words it, lower cased with
spaces as underscores, such as C<logged_in> on Linux or C<connected> on
FreeBSD.

- devices :: The disks it gives, such as C<sdb,sdc> or C<da3>, sorted
and comma separated.

- raw :: Hash ref with C<session>, the OS's session number.

=head2 fc.ports

One per Fibre Channel port, the host's own, C<local>, and on Linux the
ones the fabric shows them, C<remote>, such as the array's target
ports.

- kind :: C<local> or C<remote>.

- host :: The HBA port it is on, such as C<host3> on Linux or C<isp0>
on FreeBSD.

- wwpn, wwnn :: The port and node WWNs, 16 lower case hex digits.

- port_id :: The 24 bit FC address, such as C<0x010200>. Linux only.

- roles :: For a remote port, what it is, lower cased and comma
separated, such as C<fcp target>. Linux only.

- state :: Such as C<online> or C<linkdown>, lower cased. Linux only.

- speed :: For a local port, such as C<16 Gbit>.

- fabric :: For a local port, the fabric's WWN. Linux only.

FreeBSD has no general way to list the remote ports, so only its local
ones, from the C<dev.isp> and C<dev.ocs_fc> sysctls, are given.

=head2 iscsi.targets

One per iSCSI target the host serves.

- target :: The target's IQN.

- kind :: C<ctld> or C<lio>.

- portals :: The addresses it listens on, as C<address:port>, sorted
and comma separated.

- auth :: C<none>, C<chap>, C<mutual>, or C<deny>, for no access.

- initiators :: The initiator IQNs and networks allowed in, sorted and
comma separated, C<*> for any.

- enabled :: 1 if it takes logins, else 0.

- persisted :: 1 if it is in the saved config, C</etc/ctl.conf> or
targetcli's C<saveconfig.json>, so comes back after a reboot, else 0, or
undef on FreeBSD if C</etc/ctl.conf> can not be read or parsed.

- raw :: Hash ref of extras, such as C<portal_groups> or C<tpgs>.

=head2 iscsi.luns

One per LUN of each target.

- target :: The target's IQN.

- lun :: The LUN number the initiators see.

- backend :: Such as C<block>, C<ramdisk>, or on Linux C<fileio>,
C<pscsi>, or C<user>.

- path :: The zvol, device, or file behind it.

- size :: In bytes.

- serial :: The serial the initiators see.

- name :: The OS's name for the backing store, such as C<tank-vol0> for
LIO or C<lun0> for a named ctld LUN.

=head2 iscsi.target_sessions

One per initiator logged into a target.

- target :: The target's IQN.

- initiator :: The initiator's IQN.

- address :: Where it connects from, undef where the OS does not say,
as for LIO's dynamic sessions.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::SAN::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::SAN::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 wwn

Turns a hex WWN, with or without C<0x>, into 16 lower case hex digits.
Returns undef for undef, all zeros, all Fs, which Linux uses for not
known, or anything else.

    wwn('0x21000024FF123456');    # '21000024ff123456'

=cut

sub wwn {
	my ($value) = @_;

	return undef if !defined($value);
	return undef if $value !~ /\A\s*(?:0x)?([0-9a-f]{1,16})\s*\z/i;
	my $digits = lc($1);
	my $hex    = ( '0' x ( 16 - length($digits) ) ) . $digits;
	return undef if $hex =~ /\A(?:0+|f+)\z/;

	return $hex;
} ## end sub wwn

=head2 sort_target_items

Sorts the target side lists of an C<iscsi> hash ref in place, the
C<targets> by IQN, the C<luns> by target and LUN, and the
C<target_sessions> by target, initiator, and address. Lists that are
undef are left alone. Returns the hash ref.

    sort_target_items( $san->{iscsi} );

=cut

sub sort_target_items {
	my ($iscsi) = @_;

	if ( ref( $iscsi->{targets} ) eq 'ARRAY' ) {
		@{ $iscsi->{targets} } = sort { $a->{target} cmp $b->{target} } @{ $iscsi->{targets} };
	}
	if ( ref( $iscsi->{luns} ) eq 'ARRAY' ) {
		@{ $iscsi->{luns} }
			= sort { $a->{target} cmp $b->{target} || $a->{lun} <=> $b->{lun} } @{ $iscsi->{luns} };
	}
	if ( ref( $iscsi->{target_sessions} ) eq 'ARRAY' ) {
		@{ $iscsi->{target_sessions} } = sort {
				   $a->{target} cmp $b->{target}
				|| $a->{initiator} cmp $b->{initiator}
				|| ( $a->{address} // '' ) cmp( $b->{address} // '' )
		} @{ $iscsi->{target_sessions} };
	}

	return $iscsi;
} ## end sub sort_target_items

=head2 state_word

Lower cases a state and turns runs of spaces into underscores. Returns
undef for undef or empty.

    state_word('LOGGED_IN');    # 'logged_in'
    state_word('Link Down');    # 'link_down'

=cut

sub state_word {
	my ($state) = @_;

	return undef if !defined($state);
	$state =~ s/\A\s+//;
	$state =~ s/\s+\z//;
	return undef if $state eq '';
	$state = lc($state);
	$state =~ s/\s+/_/g;

	return $state;
} ## end sub state_word

1;
