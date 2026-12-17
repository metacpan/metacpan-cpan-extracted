package System::InvAndConf::Storage::Inventory::Volumes::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Area                        qw();
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Sysctl                      qw();
use System::InvAndConf::Storage::Inventory::GEOM    qw();
use System::InvAndConf::Storage::Inventory::Volumes qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Volumes::backends::FreeBSD - FreeBSD volumes

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- zfs :: ZFS zvols, if ZFS is loaded, by C<vfs.zfs.version.spa>, see
L<System::InvAndConf::Storage::Inventory::Volumes/zvols>.

- graid :: The RAID volumes of firmware RAID arrays, such as Intel RST,
from C<graid list>, if graid is loaded, by C<kern.geom.raid.debug>, see
L</graid_volumes>.

Neither is run otherwise, as that can load the module. gconcat and
gstripe give one device each, so are only pools, see
L<System::InvAndConf::Storage::Inventory::StoragePools>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<volumes>, the volume items sorted by pool and
name, C<volumes_unread>, the kinds that are loaded but failed, and
C<volumes_unread_errors>, those kinds to why, see
L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	my $read = System::InvAndConf::Area::read_sources(
		'volumes',
		[
			[
				zfs => sub {
					return [] if !defined( System::InvAndConf::Sysctl::sysctl('vfs.zfs.version.spa') );
					return System::InvAndConf::Storage::Inventory::Volumes::zvols();
				}
			],
			[
				graid => sub {
					return [] if !defined( System::InvAndConf::Sysctl::sysctl('kern.geom.raid.debug') );
					my $output = System::InvAndConf::Util::run_command( 'graid', 'list' );
					die( 'graid list failed' . "\n" ) if !defined($output);
					return graid_volumes( System::InvAndConf::Storage::Inventory::GEOM::parse_list($output) );
				}
			],
		]
	);
	@{ $read->{volumes} } = sort { $a->{pool} cmp $b->{pool} || $a->{name} cmp $b->{name} } @{ $read->{volumes} };

	return $read;
} ## end sub collect

=head2 graid_volumes

Turns C<graid list> geoms, as from
L<System::InvAndConf::Storage::Inventory::GEOM/parse_list>, into volume
items, one per provider, a RAID volume, in the pool C<graid/ARRAY>.
C<name> is the volume's C<Label>, else its provider name without
C<raid/>, and C<type> its C<RAIDLevel>, lower cased, such as C<raid1>.

    my $volumes = graid_volumes( System::InvAndConf::Storage::Inventory::GEOM::parse_list($text) );
    # [ { kind => 'graid', pool => 'graid/Intel-a1b2c3d4', name => 'data', device => '/dev/raid/r0', size => 1000204886016,
    #     type => 'raid1', thin => 0, origin => undef, uuid => undef } ]

=cut

sub graid_volumes {
	my ($geoms) = @_;

	my @volumes;
	foreach my $geom ( @{$geoms} ) {
		foreach my $provider ( @{ $geom->{providers} } ) {
			my $device = $provider->{Name};
			next if !defined($device);
			my $size;
			if ( ( $provider->{Mediasize} // '' ) =~ /\A([0-9]+)/ ) {
				$size = $1;
			}
			( my $name = $device ) =~ s{\Araid/}{};
			push(
				@volumes,
				{
					kind   => 'graid',
					pool   => 'graid/' . $geom->{name},
					name   => $provider->{Label} // $name,
					device => '/dev/' . $device,
					size   => $size,
					type   => defined( $provider->{RAIDLevel} ) ? lc( $provider->{RAIDLevel} ) : undef,
					thin   => 0,
					origin => undef,
					uuid   => undef,
				}
			);
		} ## end foreach my $provider ( @{ $geom->{providers} } )
	} ## end foreach my $geom ( @{$geoms} )

	return \@volumes;
} ## end sub graid_volumes

1;
