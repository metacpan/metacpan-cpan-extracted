package System::InvAndConf::Storage::Inventory::Multipath;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Storage::Inventory::Multipath - multipath devices, and the state of their paths

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Multipath;

    my $devices = System::InvAndConf::Storage::Inventory::Multipath->collect;
    # [ { name => 'mpatha', wwid => '3600a098038303053453f463045727a2d', device => 'dm-0',
    #     size => 107374182400, policy => 'service-time 0', state => 'degraded', paths => 'sdb,sdc',
    #     active_paths => 1, total_paths => 2, failed_paths => 'sdc' } ]

=head1 DESCRIPTION

Collects an array ref of multipath devices, dm-multipath maps on Linux
and gmultipath geoms on FreeBSD, as hash refs, sorted by name, empty without any. A SAN LUN with only one path left
shows up as C<degraded>, rather than going unnoticed.

- name :: The map name, such as C<mpatha> or its alias, or the
gmultipath geom name.

- wwid :: The WWID on Linux, the UUID gmultipath shows on FreeBSD, else
undef.

- device :: The device, such as C<dm-0> or C<multipath/disk1>.

- size :: In bytes.

- policy :: The path selector of the first path group on Linux, such as
C<service-time 0> or C<round-robin 0>, or the mode on FreeBSD, such as
C<Active/Passive>.

- state :: C<ok> if every path is usable, C<degraded> if some are not,
C<failed> if none are.

- paths :: The path devices, such as C<sdb> or C<da1>, sorted and comma
separated.

- active_paths :: How many paths are usable. A standby path, such as an
ALUA ghost path on Linux or a C<PASSIVE> one on FreeBSD, counts, as it
is there to fail over to.

- total_paths :: How many paths there are.

- failed_paths :: The paths that are not usable, sorted and comma
separated, or undef if none.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Multipath::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Multipath::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 item

Builds a multipath item, working out C<state> and the path fields from
the paths.

- device :: Hash ref of C<name>, C<wwid>, C<device>, C<size>, and
C<policy>.

- paths :: Array ref of hash refs of C<name>, the path device, and
C<usable>, 1 or 0.

    item( { name => 'mpatha', device => 'dm-0' }, [ { name => 'sdc', usable => 0 }, { name => 'sdb', usable => 1 } ] );
    # { name => 'mpatha', device => 'dm-0', state => 'degraded', paths => 'sdb,sdc',
    #   active_paths => 1, total_paths => 2, failed_paths => 'sdc', ... }

=cut

sub item {
	my ( $device, $paths ) = @_;

	my @sorted = sort { $a->{name} cmp $b->{name} } @{$paths};
	my @failed = map  { $_->{name} } grep { !$_->{usable} } @sorted;
	my $active = scalar(@sorted) - scalar(@failed);

	my $state = 'degraded';
	if ( !@failed ) {
		$state = 'ok';
	} elsif ( $active == 0 ) {
		$state = 'failed';
	}

	return {
		name         => $device->{name},
		wwid         => $device->{wwid},
		device       => $device->{device},
		size         => $device->{size},
		policy       => $device->{policy},
		state        => $state,
		paths        => join( ',', map { $_->{name} } @sorted ),
		active_paths => $active,
		total_paths  => scalar(@sorted),
		failed_paths => @failed ? join( ',', @failed ) : undef,
	};
} ## end sub item

1;
