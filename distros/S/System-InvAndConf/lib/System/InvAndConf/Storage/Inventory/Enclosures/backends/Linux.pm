package System::InvAndConf::Storage::Inventory::Enclosures::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                            qw(-no_match_vars);
use File::Basename                                     qw(basename);
use File::Glob                                         qw(bsd_glob);
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Storage::Inventory::Enclosures qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Enclosures::backends::Linux - Linux disk enclosure slots

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The component types that hold disks.
our %DISK_TYPES = ( 'array device' => 1, 'device' => 1 );

=head1 DESCRIPTION

The C<enclosure> class in sysfs, which the ses driver fills, so neither
sg_ses nor root is needed. Each C</sys/class/enclosure/*> is an
enclosure, its C<id> the logical ID, and C<device/vendor> and
C<device/model> its name. Each component dir under it is a slot, named
after its description, with C<slot>, C<status>, C<fault>, C<locate>,
and C<type>, and a C<device> link to the disk's SCSI device when one is
in it.

=head1 METHODS

=head2 collect

Returns an array ref of slot items, see L<System::InvAndConf::Storage::Inventory::Enclosures>.

=cut

sub collect {
	my @slots;
	foreach my $enclosure_dir ( sort( bsd_glob( System::InvAndConf::Util::root_path('/sys/class/enclosure/*') ) ) ) {
		my $enclosure = System::InvAndConf::Storage::Inventory::Enclosures::enclosure_id(
			System::InvAndConf::Util::read_text( $enclosure_dir . '/id' ) ) // basename($enclosure_dir);
		my @name_parts = grep { defined($_) }
			map { System::InvAndConf::Util::read_text( $enclosure_dir . '/device/' . $_ ) } qw(vendor model);
		my $enclosure_name = @name_parts ? join( ' ', @name_parts ) : undef;

		my $place = 0;
		foreach my $component_dir ( sort { _component_order( $a, $b ) } bsd_glob( $enclosure_dir . '/*' ) ) {
			next if !-d $component_dir || -l $component_dir;
			next if !-e $component_dir . '/status';
			my $read = sub { return System::InvAndConf::Util::read_text( $component_dir . '/' . $_[0] ) };
			my $type = lc( $read->('type') // 'array device' );
			next if !$DISK_TYPES{$type};

			my $device;
			my @blocks = bsd_glob( $component_dir . '/device/block/*' );
			$device = basename( $blocks[0] ) if defined( $blocks[0] );
			my $description = basename($component_dir);
			push(
				@slots,
				{
					enclosure      => $enclosure,
					enclosure_name => $enclosure_name,
					slot           => System::InvAndConf::Storage::Inventory::Enclosures::slot_number(
						$read->('slot'), $description, $place
					),
					description => $description,
					device      => $device,
					status      => ( defined( $read->('status') ) ? lc( $read->('status') ) : undef ),
					fault       => ( ( $read->('fault') // '0' ) =~ /\A[1-9]/ ? 1 : 0 ),
					locate      => ( ( $read->('locate') // '0' ) =~ /\A[1-9]/ ? 1 : 0 ),
				}
			);
			$place++;
		} ## end foreach my $component_dir ( sort { _component_order...})
	} ## end foreach my $enclosure_dir ( sort( bsd_glob( System::InvAndConf::Util::root_path...)))

	return System::InvAndConf::Storage::Inventory::Enclosures::sort_slots( \@slots );
} ## end sub collect

# _component_order
#
# Sort order for component dirs, by the number at the end of the name,
# so 'Slot 2' comes before 'Slot 10', and then by name.
#
# Args...
#   - first, second :: Component dir paths.
#
# Returns -1, 0, or 1, as for sort.
#
# Example...
#   sort { _component_order( $a, $b ) } @dirs;
sub _component_order {
	my ( $first, $second ) = @_;

	my $first_number  = ( basename($first)  =~ /([0-9]+)\s*\z/ ) ? $1 : -1;
	my $second_number = ( basename($second) =~ /([0-9]+)\s*\z/ ) ? $1 : -1;

	return $first_number <=> $second_number || $first cmp $second;
}

1;
