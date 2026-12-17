package System::InvAndConf::Storage::Inventory::ZFSPools;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use List::Util               qw(uniq);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::ZFSPools - ZFS pools

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::ZFSPools;

    my $pools = System::InvAndConf::Storage::Inventory::ZFSPools::pools();

=head1 DESCRIPTION

ZFS pools are found the same way on Linux and FreeBSD. The callers
check ZFS is loaded first, as running zpool can load it.

=head1 FUNCTIONS

=head2 pools

Returns an array ref of storage pool items for the imported pools, from
C<zpool get> and C<zpool status>, C<trim> being C<autotrim>. See L<System::InvAndConf::Storage::Inventory::StoragePools>
for the fields. Dies if either fails, so the type is skipped instead of
every pool looking removed.

    my $pools = pools();
    # [ { name => 'zroot', kind => 'zfs', uuid => '1234567890', level => 'mirror', size => 498216206336,
    #     members => 'ada0p3,ada1p3', raw => { vdevs => [ ... ] } } ]

=cut

sub pools {
	my $properties_output
		= System::InvAndConf::Util::run_command( 'zpool', 'get', '-H', '-p', '-o', 'name,property,value', 'all' );
	die( 'zpool get failed' . "\n" ) if !defined($properties_output);
	my $status = System::InvAndConf::Util::run_command( 'zpool', 'status' );
	die( 'zpool status failed' . "\n" ) if !defined($status);

	my %properties;
	foreach my $line ( split( /\n/, $properties_output ) ) {
		my @fields   = split( /\t/, $line );
		my $pool     = $fields[0];
		my $property = $fields[1];
		my $value    = $fields[2];
		next if !defined($value);
		next if $property !~ /\A(?:size|guid|autotrim)\z/;
		$properties{$pool}{$property} = $value;
	}

	# autotrim, missing on ZFS from before it, which is also why all is
	# asked for, as naming it there would fail
	my %autotrim = ( on => 1, off => 0 );
	my @pools;
	foreach my $layout ( @{ parse_status($status) } ) {
		my $pool_properties = $properties{ $layout->{name} } // {};
		push(
			@pools,
			{
				name    => $layout->{name},
				kind    => 'zfs',
				uuid    => $pool_properties->{guid},
				level   => $layout->{level},
				size    => $pool_properties->{size},
				members => join( ',', @{ $layout->{members} } ),
				trim    => $autotrim{ $pool_properties->{autotrim} // '' },
				raw     => { vdevs => $layout->{vdevs} },
			}
		);
	} ## end foreach my $layout ( @{ parse_status($status) })

	return \@pools;
} ## end sub pools

=head2 parse_status

Parses C<zpool status> output into the layout of each pool. Returns an
array ref of hash refs with C<name>, C<level>, C<members>, and
C<vdevs>.

- level :: The kinds of the data vdevs, such as C<mirror> or C<raidz2>,
C<stripe> for plain disks, joined with C<+> if mixed.

- members :: Array ref of every device in the pool, data vdevs first,
then the rest in the order C<zpool status> lists them.

- vdevs :: Array ref of hash refs with C<role>, C<data>, C<log>,
C<cache>, C<spare>, C<special>, or C<dedup>, C<type>, such as
C<mirror> or C<disk>, and C<devices>, an array ref.

Devices being replaced or swapped for a spare count as members of the
vdev they are in.

    my $layouts = parse_status($text);
    # [ { name => 'zroot', level => 'mirror', members => [ 'ada0p3', 'ada1p3' ],
    #     vdevs => [ { role => 'data', type => 'mirror', devices => [ 'ada0p3', 'ada1p3' ] } ] } ]

=cut

sub parse_status {
	my ($text) = @_;

	# The top level section names and the roles of the vdevs under them.
	my %roles = (
		logs    => 'log',
		cache   => 'cache',
		spares  => 'spare',
		special => 'special',
		dedup   => 'dedup',
	);
	# Nodes that hold devices rather than being one, such as mirror-0.
	my $container_vdev_pattern = qr/\A(?:mirror|raidz[0-9]?|draid[0-9]?|replacing|spare)(?:[-:]|\z)/;

	my @pools;
	foreach my $block ( split( /(?=^\s*pool:\s)/m, $text // '' ) ) {
		next if $block !~ /^\s*pool:\s+(\S+)/m;
		my $name = $1;
		next if $block !~ /^\s*config:\s*\n(.*?)(?=^\S|\z)/ms;
		my $config = $1;

		my $role = 'data';
		my $vdev = undef;
		my @vdevs;
		foreach my $line ( split( /\n/, $config ) ) {
			# Each level of the tree is indented two more spaces after a tab.
			next if $line !~ /\A\t( *)(\S+)/;
			my $depth = length($1) / 2;
			my $node  = $2;
			next if $node eq 'NAME';
			if ( $depth == 0 ) {
				if ( $node eq $name ) {
					$role = 'data';
				} else {
					$role = $roles{$node} // $node;
				}
				$vdev = undef;
			} elsif ( $depth == 1 ) {
				# A vdev, being a group such as mirror-0, or a plain disk.
				my $type = 'disk';
				if ( $node =~ /\A(mirror|raidz[0-9]?|draid[0-9]?)(?:[-:]|\z)/ ) {
					$type = $1;
				}
				if ( $type eq 'raidz' ) {
					$type = 'raidz1';
				}
				$vdev = { role => $role, type => $type, devices => [] };
				if ( $node !~ $container_vdev_pattern ) {
					push( @{ $vdev->{devices} }, $node );
				}
				push( @vdevs, $vdev );
			} elsif ( defined($vdev) && $node !~ $container_vdev_pattern ) {
				push( @{ $vdev->{devices} }, $node );
			}
		} ## end foreach my $line ( split( /\n/, $config ) )

		# Data vdevs first, then the rest, for the member order.
		my @data_vdevs;
		my @other_vdevs;
		foreach my $vdev_item (@vdevs) {
			if ( $vdev_item->{role} eq 'data' ) {
				push( @data_vdevs, $vdev_item );
			} else {
				push( @other_vdevs, $vdev_item );
			}
		}

		my @all_levels;
		foreach my $data_vdev (@data_vdevs) {
			my $level = $data_vdev->{type};
			if ( $level eq 'disk' ) {
				$level = 'stripe';
			}
			push( @all_levels, $level );
		}
		my @levels = uniq(@all_levels);

		my @members;
		foreach my $ordered_vdev ( @data_vdevs, @other_vdevs ) {
			push( @members, @{ $ordered_vdev->{devices} } );
		}
		my %pool = (
			name    => $name,
			level   => undef,
			members => \@members,
			vdevs   => \@vdevs,
		);
		if (@levels) {
			$pool{level} = join( '+', @levels );
		}
		push( @pools, \%pool );
	} ## end foreach my $block ( split( /(?=^\s*pool:\s)/m, ...))

	return \@pools;
} ## end sub parse_status

1;
