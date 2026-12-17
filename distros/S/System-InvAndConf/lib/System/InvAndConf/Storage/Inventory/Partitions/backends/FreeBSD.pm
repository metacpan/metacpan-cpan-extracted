package System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                            qw(-no_match_vars);
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Storage::Inventory::GEOM       qw();
use System::InvAndConf::Storage::Inventory::Encryption qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Partitions::backends::FreeBSD - FreeBSD disk partitions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<gpart list>, with whether a partition is a GELI container from
L<System::InvAndConf::Storage::Inventory::Encryption>.

=head1 METHODS

=head2 collect

Returns an array ref of partition items, or undef if gpart fails.

=cut

sub collect {
	my $output = System::InvAndConf::Util::run_command( 'gpart', 'list' );
	return undef if !defined($output);

	my $partitions = gpart_partitions( System::InvAndConf::Storage::Inventory::GEOM::parse_list($output) );
	foreach my $partition ( @{$partitions} ) {
		my $encryption = System::InvAndConf::Storage::Inventory::Encryption::device_fields( $partition->{name} );
		$partition->{encrypted}  = $encryption->{encrypted};
		$partition->{encryption} = $encryption->{encryption};
	}

	return $partitions;
} ## end sub collect

=head2 gpart_partitions

Turns C<gpart list> geoms, as from L<System::InvAndConf::Storage::Inventory::GEOM/parse_list>,
into partition items.

    my $partitions = gpart_partitions( System::InvAndConf::Storage::Inventory::GEOM::parse_list($text) );
    # [ { name => 'ada0p1', disk => 'ada0', scheme => 'gpt', number => 1, start => 20480, size => 524288,
    #     type => '83bd6b9d-7f41-11dc-be0b-001560b84f0f', type_name => 'freebsd-boot', label => 'gptboot0',
    #     uuid => '...' } ]

=cut

sub gpart_partitions {
	my ($geoms) = @_;

	my @partitions;
	foreach my $geom ( @{$geoms} ) {
		my $scheme = _gpart_value( $geom->{fields}{scheme} );
		foreach my $provider ( @{ $geom->{providers} } ) {
			# Mediasize looks like "524288 (512K)".
			my $size;
			my $media_size = $provider->{Mediasize} // '';
			if ( $media_size =~ /\A([0-9]+)/ ) {
				$size = $1;
			}
			my $type      = _gpart_value( $provider->{rawtype} );
			my $uuid      = _gpart_value( $provider->{rawuuid} );
			my %partition = (
				name      => $provider->{Name},
				disk      => $geom->{name},
				scheme    => undef,
				number    => _gpart_value( $provider->{index} ),
				start     => _gpart_value( $provider->{offset} ),
				size      => $size,
				type      => undef,
				type_name => _gpart_value( $provider->{type} ),
				label     => _gpart_value( $provider->{label} ),
				uuid      => undef,
			);
			if ( defined($scheme) ) {
				$partition{scheme} = lc($scheme);
			}
			if ( defined($type) ) {
				$partition{type} = lc($type);
			}
			if ( defined($uuid) ) {
				$partition{uuid} = lc($uuid);
			}
			push( @partitions, \%partition );
		} ## end foreach my $provider ( @{ $geom->{providers} } )
	} ## end foreach my $geom ( @{$geoms} )

	return \@partitions;
} ## end sub gpart_partitions

# _gpart_value
#
# Cleans up a value from gpart list, where a missing one may show up as
# empty or as '(null)'.
#
# Args...
#   - raw :: The value as gpart printed it, or undef.
#
# Returns the value, or undef if it is undef, empty, or '(null)'.
#
# Example...
#   _gpart_value('(null)');    # undef
#   _gpart_value('gptboot0');  # 'gptboot0'
sub _gpart_value {
	my ($raw) = @_;

	return undef if !defined($raw);
	return undef if $raw eq '';
	return undef if $raw eq '(null)';

	return $raw;
}

1;
