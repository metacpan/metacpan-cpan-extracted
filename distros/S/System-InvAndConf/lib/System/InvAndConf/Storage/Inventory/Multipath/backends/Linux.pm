package System::InvAndConf::Storage::Inventory::Multipath::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                           qw(-no_match_vars);
use File::Basename                                    qw(basename);
use File::Glob                                        qw(bsd_glob);
use JSON                                              qw();
use System::InvAndConf::Util                          qw();
use System::InvAndConf::Storage::Inventory::Multipath qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Multipath::backends::Linux - Linux dm-multipath devices

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The maps are found in sysfs, the dm devices whose C<dm/uuid> starts with
C<mpath->, which also gives their size and path devices, see
L</sysfs_maps>. Without any, nothing is run, so a host without
multipath gives an empty list.

The paths and their states are from C<multipathd show maps json>, see
L</parse_multipathd_json>, else, as when multipathd is not running,
from C<dmsetup status> and C<dmsetup table>, see L</parse_dmsetup>. A
path is usable if the kernel has it active, so an ALUA ghost path counts.

=head1 METHODS

=head2 collect

Returns an array ref of multipath items, see
L<System::InvAndConf::Storage::Inventory::Multipath>. Dies if there are
multipath maps but neither multipathd nor dmsetup can be read.

=cut

sub collect {
	my $maps = sysfs_maps();
	return [] if !%{$maps};

	my $json = System::InvAndConf::Util::run_command( 'multipathd', 'show', 'maps', 'json' );
	my $items;
	$items = parse_multipathd_json( $json, $maps ) if defined($json);
	return $items                                  if defined($items);

	my $status = System::InvAndConf::Util::run_command( 'dmsetup', 'status', '--target', 'multipath' );
	my $table  = System::InvAndConf::Util::run_command( 'dmsetup', 'table',  '--target', 'multipath' );
	die( 'multipath maps found but neither multipathd nor dmsetup could be read' . "\n" )
		if !defined($status) || !defined($table);

	return parse_dmsetup( $status, $table, $maps );
} ## end sub collect

=head2 sysfs_maps

Returns a hash ref of the multipath maps in sysfs by map name, each a
hash ref of...

- device :: Such as C<dm-0>.

- wwid :: C<dm/uuid> without the C<mpath-> in front.

- size :: In bytes, from C<size> in 512 byte sectors.

- paths :: Hash ref of the C<dev> of each device in C<slaves>, such as
C<8:16>, to its name, such as C<sdb>.

    my $maps = sysfs_maps();
    # { mpatha => { device => 'dm-0', wwid => '3600a0980...', size => 107374182400,
    #               paths => { '8:16' => 'sdb', '8:32' => 'sdc' } } }

=cut

sub sysfs_maps {
	my %maps;
	foreach my $dir ( bsd_glob( System::InvAndConf::Util::root_path('/sys/block/dm-*') ) ) {
		my $device = basename($dir);
		my $uuid   = System::InvAndConf::Util::read_text( $dir . '/dm/uuid' ) // '';
		next if $uuid !~ /\Ampath-(\S+)/;
		my $wwid = $1;
		my $name = System::InvAndConf::Util::read_text( $dir . '/dm/name' ) // $device;
		$name =~ s/\s+\z//;
		my $sectors = System::InvAndConf::Util::read_text( $dir . '/size' ) // '';

		my %paths;
		foreach my $slave_dir ( bsd_glob( $dir . '/slaves/*' ) ) {
			my $slave = basename($slave_dir);
			my $dev   = System::InvAndConf::Util::read_text( $slave_dir . '/dev' )
				// System::InvAndConf::Util::read_root( '/sys/block/' . $slave . '/dev' ) // '';
			$dev =~ s/\s+\z//;
			$paths{$dev} = $slave if $dev ne '';
		}

		$maps{$name} = {
			device => $device,
			wwid   => $wwid,
			size   => $sectors =~ /\A([0-9]+)/ ? $1 * 512 : undef,
			paths  => \%paths,
		};
	} ## end foreach my $dir ( bsd_glob( System::InvAndConf::Util::root_path...))

	return \%maps;
} ## end sub sysfs_maps

=head2 parse_multipathd_json

Turns C<multipathd show maps json> into multipath items. Each map's
C<path_groups> hold its paths, each with C<dev> and C<dm_st>, a path
being usable if C<dm_st> is C<active>. The policy is the C<selector> of
the first group, the size and device from sysfs.

- json :: The output.

- maps :: The maps from L</sysfs_maps>.

Returns undef if it is not JSON with a C<maps> array.

    my $items = parse_multipathd_json( $json, sysfs_maps() );

=cut

sub parse_multipathd_json {
	my ( $json, $maps ) = @_;

	my $data = eval { JSON->new->decode($json) };
	return undef if ref($data) ne 'HASH' || ref( $data->{maps} ) ne 'ARRAY';

	my @items;
	foreach my $map ( @{ $data->{maps} } ) {
		next if ref($map) ne 'HASH' || !defined( $map->{name} );
		my $groups = ref( $map->{path_groups} ) eq 'ARRAY' ? $map->{path_groups} : [];
		my @paths;
		foreach my $group ( @{$groups} ) {
			foreach my $path ( @{ $group->{paths} // [] } ) {
				next if !defined( $path->{dev} );
				push( @paths, { name => $path->{dev}, usable => ( $path->{dm_st} // '' ) eq 'active' ? 1 : 0 } );
			}
		}
		my $sysfs = $maps->{ $map->{name} } // {};
		push(
			@items,
			System::InvAndConf::Storage::Inventory::Multipath::item(
				{
					name   => $map->{name},
					wwid   => $map->{uuid}     // $sysfs->{wwid},
					device => $sysfs->{device} // $map->{sysfs},
					size   => $sysfs->{size},
					policy => defined( $groups->[0] ) ? $groups->[0]{selector} : undef,
				},
				\@paths
			)
		);
	} ## end foreach my $map ( @{ $data->{maps} } )

	return [ sort { $a->{name} cmp $b->{name} } @items ];
} ## end sub parse_multipathd_json

=head2 parse_dmsetup

Turns C<dmsetup status --target multipath> and C<dmsetup table --target
multipath> into multipath items, for when multipathd can not be asked.
Lines start with the map name and a colon, then the start, length, and
target type.

The status has, in order...

- The feature args, then the hardware handler args, each a count and
that many args.

- The path group count and the next group.

- For each group, its state, a count and that many selector args, its
path count, and the selector arg count per path.

- For each path, its C<MAJOR:MINOR>, C<A> or C<F>, its fail count, and
those selector args.

Paths are named via the map's C<paths> from sysfs.

The table has the same feature and handler args, the group count and
first group, then each group's selector, a count and that many args,
which is the policy, such as C<service-time 0>.

- status, table :: The outputs.

- maps :: The maps from L</sysfs_maps>.

    my $items = parse_dmsetup( "mpatha: 0 209715200 multipath 2 0 0 0 1 1 A 0 2 0 8:16 A 0 8:32 F 1\n",
        "mpatha: 0 209715200 multipath 0 0 1 1 service-time 0 2 1 8:16 1 8:32 1\n", sysfs_maps() );
    # [ { name => 'mpatha', state => 'degraded', paths => 'sdb,sdc', failed_paths => 'sdc', ... } ]

=cut

sub parse_dmsetup {
	my ( $status, $table, $maps ) = @_;

	# The words after "multipath" on each map's first line, by map name.
	my $words_by_map = sub {
		my ($text) = @_;
		my %words;
		foreach my $line ( split( /\n/, $text // '' ) ) {
			next if $line !~ /\A(\S+):\s+[0-9]+\s+[0-9]+\s+multipath\s+(.*)\z/;
			$words{$1} //= [ split( /\s+/, $2 ) ];
		}
		return \%words;
	};
	# Drops a count and that many args from the front of an array ref.
	my $skip_counted = sub {
		my ($words) = @_;
		my $count = shift( @{$words} ) // 0;
		splice( @{$words}, 0, $count );
	};
	my $statuses = $words_by_map->($status);
	my $tables   = $words_by_map->($table);

	my @items;
	foreach my $name ( sort( keys( %{$statuses} ) ) ) {
		my @words = @{ $statuses->{$name} };
		my $sysfs = $maps->{$name} // { paths => {} };

		# feature and hardware handler args, then the group count and next group
		$skip_counted->( \@words ) for qw(features handler);
		my $group_count = shift(@words) // 0;
		shift(@words);    # next group
		my @paths;
		foreach ( 1 .. $group_count ) {
			shift(@words);                 # group state
			$skip_counted->( \@words );    # group selector args
			my $path_count = shift(@words) // 0;
			my $path_args  = shift(@words) // 0;
			foreach ( 1 .. $path_count ) {
				my ( $dev, $state ) = splice( @words, 0, 3 );
				splice( @words, 0, $path_args );
				next if !defined($dev);
				push( @paths, { name => $sysfs->{paths}{$dev} // $dev, usable => ( $state // '' ) eq 'A' ? 1 : 0 } );
			}
		} ## end foreach ( 1 .. $group_count )

		my $policy;
		my @table_words = @{ $tables->{$name} // [] };
		if (@table_words) {
			$skip_counted->( \@table_words ) for qw(features handler);
			splice( @table_words, 0, 2 );    # group count and first group
			my ( $selector, $selector_args ) = @table_words;
			$policy = $selector . ' ' . $selector_args if defined($selector_args);
		}

		push(
			@items,
			System::InvAndConf::Storage::Inventory::Multipath::item(
				{
					name   => $name,
					wwid   => $sysfs->{wwid},
					device => $sysfs->{device},
					size   => $sysfs->{size},
					policy => $policy,
				},
				\@paths
			)
		);
	} ## end foreach my $name ( sort( keys( %{$statuses} ) ))

	return \@items;
} ## end sub parse_dmsetup

1;
