package System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                          qw(-no_match_vars);
use System::InvAndConf::Area                         qw();
use System::InvAndConf::Util                         qw();
use System::InvAndConf::Sysctl                       qw();
use System::InvAndConf::Storage::Inventory::GEOM     qw();
use System::InvAndConf::Storage::Inventory::ZFSPools qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::StoragePools::backends::FreeBSD - FreeBSD storage pools

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- zfs :: C<zpool>, if ZFS is loaded, by C<vfs.zfs.version.spa>, see
L<System::InvAndConf::Storage::Inventory::ZFSPools>.

- gmirror, gconcat, gstripe, graid :: C<gmirror list>, C<gconcat list>,
C<gstripe list>, and C<graid list>, each if its class is loaded, by
C<kern.geom.mirror.debug>, C<kern.geom.concat.debug>,
C<kern.geom.stripe.debug>, and C<kern.geom.raid.debug>. A graid array
is the pool, its RAID volumes being in
L<System::InvAndConf::Storage::Inventory::Volumes>.

None is run otherwise, as that can load the module.

=head1 METHODS

=head2 collect

Returns a hash ref of C<pools>, the storage pool items, C<pools_unread>,
the kinds that are loaded but failed, such as C<gmirror>, and
C<pools_unread_errors>, those kinds to why, see
L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	my @sources = (
		[
			zfs => sub {
				return [] if !defined( System::InvAndConf::Sysctl::sysctl('vfs.zfs.version.spa') );
				return System::InvAndConf::Storage::Inventory::ZFSPools::pools();
			}
		]
	);

	# the GEOM classes that make pools, by the name of their sysctl node
	my %classes = ( gmirror => 'mirror', gconcat => 'concat', gstripe => 'stripe', graid => 'raid' );
	foreach my $class ( sort( keys(%classes) ) ) {
		push(
			@sources,
			[
				$class => sub {
					return []
						if !defined( System::InvAndConf::Sysctl::sysctl( 'kern.geom.' . $classes{$class} . '.debug' ) );
					my $output = System::InvAndConf::Util::run_command( $class, 'list' );
					die( $class . ' list failed' . "\n" ) if !defined($output);
					return geom_pools( $class, System::InvAndConf::Storage::Inventory::GEOM::parse_list($output) );
				} ## end sub
			]
		);
	} ## end foreach my $class ( sort( keys(%classes) ) )

	return System::InvAndConf::Area::read_sources( 'pools', \@sources );
} ## end sub collect

=head2 geom_pools

Turns the geoms of C<gmirror list>, C<gconcat list>, C<gstripe list>, or
C<graid list>, as from L<System::InvAndConf::Storage::Inventory::GEOM/parse_list>,
into storage pool items, with the C<ID> as the UUID, which only gmirror
has. C<level> is C<mirror>, C<concat>, or C<stripe>, and undef for a
graid array, whose volumes each have their own. A graid array's C<size>
is that of its disks added up, as it has no one provider. C<raw> has
gmirror's C<balance>, gstripe's C<stripesize>, and graid's C<metadata>,
the format, such as C<Intel> or C<DDF>.

- class :: C<gmirror>, C<gconcat>, C<gstripe>, or C<graid>.

- geoms :: The parsed geoms.

    my $pools = geom_pools( 'gmirror', System::InvAndConf::Storage::Inventory::GEOM::parse_list($text) );
    # [ { name => 'gm0', kind => 'gmirror', uuid => '1234567890', level => 'mirror', size => 500107861504,
    #     members => 'ada0,ada1', raw => { balance => 'load' } } ]

=cut

sub geom_pools {
	my ( $class, $geoms ) = @_;

	my %levels = ( gmirror => 'mirror', gconcat => 'concat', gstripe => 'stripe' );
	# the field of the geom each class keeps in raw, as raw key and geom field
	my %raw_fields = (
		gmirror => [ 'balance',    'Balance' ],
		gstripe => [ 'stripesize', 'Stripesize' ],
		graid   => [ 'metadata',   'Metadata' ],
	);

	my @pools;
	foreach my $geom ( @{$geoms} ) {
		# Mediasize looks like "1000204885504 (932G)". A graid array has a
		# provider per volume, so its size is that of its disks.
		my @sized = $class eq 'graid' ? @{ $geom->{consumers} } : ( $geom->{providers}[0] // {} );
		my $size;
		foreach my $sized (@sized) {
			next if ( $sized->{Mediasize} // '' ) !~ /\A([0-9]+)/;
			$size = ( $size // 0 ) + $1;
		}
		my @member_names;
		foreach my $consumer ( @{ $geom->{consumers} } ) {
			push( @member_names, $consumer->{Name} );
		}
		@member_names = sort(@member_names);
		my %raw;
		if ( defined( $raw_fields{$class} ) ) {
			my ( $raw_key, $geom_field ) = @{ $raw_fields{$class} };
			$raw{$raw_key} = $geom->{fields}{$geom_field};
		}
		push(
			@pools,
			{
				name    => $geom->{name},
				kind    => $class,
				uuid    => $geom->{fields}{ID},
				level   => $levels{$class},
				size    => $size,
				members => join( ',', @member_names ),
				raw     => \%raw,
			}
		);
	} ## end foreach my $geom ( @{$geoms} )

	return \@pools;
} ## end sub geom_pools

1;
