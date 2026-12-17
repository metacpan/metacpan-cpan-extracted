package System::InvAndConf::Storage::Inventory::Multipath::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                           qw(-no_match_vars);
use System::InvAndConf::Util                          qw();
use System::InvAndConf::Sysctl                        qw();
use System::InvAndConf::Storage::Inventory::GEOM      qw();
use System::InvAndConf::Storage::Inventory::Multipath qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Multipath::backends::FreeBSD - FreeBSD gmultipath devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<gmultipath list>, see L</parse_gmultipath_list>, if the multipath
GEOM class is loaded, by C<kern.geom.multipath.debug>. It is not run
otherwise, as that can load it.

=head1 METHODS

=head2 collect

Returns an array ref of multipath items, see
L<System::InvAndConf::Storage::Inventory::Multipath>. Dies if
gmultipath fails with the class loaded.

=cut

sub collect {
	return [] if !defined( System::InvAndConf::Sysctl::sysctl('kern.geom.multipath.debug') );

	my $output = System::InvAndConf::Util::run_command( 'gmultipath', 'list' );
	die( 'gmultipath list failed' . "\n" ) if !defined($output);

	return parse_gmultipath_list($output);
}

=head2 parse_gmultipath_list

Turns C<gmultipath list> into multipath items, via
L<System::InvAndConf::Storage::Inventory::GEOM/parse_list>. The geom's
C<UUID> is the WWID and its C<Mode> the policy, the provider gives the
device and size, and each consumer is a path, usable if its C<State> is
C<ACTIVE> or C<PASSIVE>, not C<FAIL>.

    my $items = parse_gmultipath_list($text);
    # [ { name => 'disk1', wwid => '1b6c9b4c-...', device => 'multipath/disk1', size => 1000204885504,
    #     policy => 'Active/Passive', state => 'ok', paths => 'da0,da1', ... } ]

=cut

sub parse_gmultipath_list {
	my ($text) = @_;

	my @items;
	foreach my $geom ( @{ System::InvAndConf::Storage::Inventory::GEOM::parse_list($text) } ) {
		my $provider = $geom->{providers}[0] // {};
		my $size;
		$size = $1 if ( $provider->{Mediasize} // '' ) =~ /\A([0-9]+)/;
		my @paths;
		foreach my $consumer ( @{ $geom->{consumers} } ) {
			my $usable = ( $consumer->{State} // '' ) =~ /\A(?:ACTIVE|PASSIVE)\z/ ? 1 : 0;
			push( @paths, { name => $consumer->{Name}, usable => $usable } );
		}
		push(
			@items,
			System::InvAndConf::Storage::Inventory::Multipath::item(
				{
					name   => $geom->{name},
					wwid   => $geom->{fields}{UUID},
					device => $provider->{Name},
					size   => $size,
					policy => $geom->{fields}{Mode},
				},
				\@paths
			)
		);
	} ## end foreach my $geom ( @{ System::InvAndConf::Storage::Inventory::GEOM::parse_list...})

	return [ sort { $a->{name} cmp $b->{name} } @items ];
} ## end sub parse_gmultipath_list

1;
