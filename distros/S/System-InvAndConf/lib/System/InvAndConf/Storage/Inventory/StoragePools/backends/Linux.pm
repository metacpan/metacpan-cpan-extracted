package System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                          qw(-no_match_vars);
use System::InvAndConf::Area                         qw();
use System::InvAndConf::Util                         qw();
use System::InvAndConf::Storage::Inventory::ZFSPools qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::StoragePools::backends::Linux - Linux storage pools

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- zfs :: C<zpool>, if the zfs module is loaded, see
L<System::InvAndConf::Storage::Inventory::ZFSPools>.

- mdraid :: C</proc/mdstat>, with UUIDs from C<mdadm --detail> if
installed.

- lvm :: C<vgs> and C<pvs>, if installed. The logical volumes are in
L<System::InvAndConf::Storage::Inventory::Volumes>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<pools>, the storage pool items, C<pools_unread>,
the kinds whose tool is there but failed, such as C<lvm> when not root,
and C<pools_unread_errors>, those kinds to why, see
L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	return System::InvAndConf::Area::read_sources(
		'pools',
		[
			[
				zfs => sub {
					return [] if !-d System::InvAndConf::Util::root_path('/sys/module/zfs');
					return System::InvAndConf::Storage::Inventory::ZFSPools::pools();
				}
			],
			[
				mdraid => sub {
					my $mdstat = System::InvAndConf::Util::read_root('/proc/mdstat');
					return [] if !defined($mdstat);
					my $mdadm  = System::InvAndConf::Util::find_in_path('mdadm');
					my $arrays = parse_mdstat($mdstat);
					foreach my $array ( @{$arrays} ) {
						next if !defined($mdadm);
						my $detail = System::InvAndConf::Util::run_command( $mdadm, '--detail', '--export',
							'/dev/' . $array->{name} );
						if ( defined($detail) && $detail =~ /^MD_UUID=(\S+)/m ) {
							$array->{uuid} = $1;
						}
					}
					return $arrays;
				} ## end sub
			],
			[
				lvm => sub {
					return [] if !defined( System::InvAndConf::Util::find_in_path('vgs') );
					my @common = ( '--noheadings', '--separator', '|' );
					my @bytes  = ( '--units',      'b',           '--nosuffix' );
					my %output;
					foreach my $command (
						[ 'vgs', @common, @bytes, '-o', 'vg_name,vg_uuid,vg_size' ],
						[ 'pvs', @common, '-o',   'pv_name,vg_name' ],
						)
					{
						$output{ $command->[0] } = System::InvAndConf::Util::run_command( @{$command} );
						die( $command->[0] . ' failed' . "\n" ) if !defined( $output{ $command->[0] } );
					}
					return lvm_pools( $output{vgs}, $output{pvs} );
				} ## end sub
			],
		]
	);
} ## end sub collect

=head2 parse_mdstat

Parses C</proc/mdstat> into storage pool items for mdraid arrays, with
the members in role order. Spare and failed marks are dropped, as that
is health, not layout.

    parse_mdstat("md0 : active raid1 sdb1[1] sda1[0]\n      976630464 blocks super 1.2 [2/2] [UU]\n");
    # [ { name => 'md0', kind => 'mdraid', level => 'raid1', size => 1000069595136, members => 'sda1,sdb1', uuid => undef,
    #     raw => {} } ]

=cut

sub parse_mdstat {
	my ($text) = @_;

	my @arrays;
	foreach my $block ( split( /(?=^md)/m, $text // '' ) ) {
		next if $block !~ /\A(md\S*)\s*:\s*(.*)$/m;
		# Such as "md0 : active (auto-read-only) raid1 sdb1[1] sda1[0]".
		my $name        = $1;
		my $description = $2;
		my @words       = split( /\s+/, $description );
		if ( defined( $words[0] ) && $words[0] =~ /\A(?:active|inactive)\z/ ) {
			shift(@words);
		}
		if ( defined( $words[0] ) && $words[0] =~ /\A\(.*read-only\)\z/ ) {
			shift(@words);
		}
		my $level;
		if ( defined( $words[0] ) && $words[0] =~ /\A(?:raid[0-9]+|linear|multipath|faulty)\z/ ) {
			$level = shift(@words);
		}

		# What is left is the members, such as sda1[0] with its role number.
		my %members;
		foreach my $word (@words) {
			if ( $word =~ /\A(\S+?)\[([0-9]+)\]/ ) {
				my $device = $1;
				my $slot   = $2;
				$members{$device} = $slot;
			}
		}
		my $blocks;
		if ( $block =~ /^\s+([0-9]+) blocks/m ) {
			$blocks = $1;
		}
		my @ordered_members = sort { $members{$a} <=> $members{$b} || $a cmp $b } keys(%members);
		my %array           = (
			name    => $name,
			kind    => 'mdraid',
			uuid    => undef,
			level   => $level,
			size    => undef,
			members => join( ',', @ordered_members ),
			raw     => {},
		);
		if ( defined($blocks) ) {
			$array{size} = $blocks * 1024;
		}
		push( @arrays, \%array );
	} ## end foreach my $block ( split( /(?=^md)/m, $text //...))

	return \@arrays;
} ## end sub parse_mdstat

=head2 lvm_pools

Builds storage pool items for LVM volume groups from the output of
C<vgs> and C<pvs>, run with C<--noheadings --separator '|'>, and sizes
in bytes. C<level> is undef, as each logical volume has its own, see
L<System::InvAndConf::Storage::Inventory::Volumes>.

    lvm_pools( "  vg0|AbCd-1234|500103643136\n", "  /dev/sda2|vg0\n" );
    # [ { name => 'vg0', kind => 'lvm', uuid => 'AbCd-1234', level => undef, size => 500103643136,
    #     members => 'sda2', raw => {} } ]

=cut

sub lvm_pools {
	my ( $vgs, $pvs ) = @_;

	my %members;
	foreach my $row ( _trimmed_rows($pvs) ) {
		my @fields = split( /\|/, $row );
		my $pv     = $fields[0];
		my $vg     = $fields[1];
		next if !defined($vg);
		next if $vg eq '';
		my $device = $pv;
		$device =~ s{\A/dev/}{};
		push( @{ $members{$vg} }, $device );
	} ## end foreach my $row ( _trimmed_rows($pvs) )

	my @pools;
	foreach my $row ( _trimmed_rows($vgs) ) {
		my @fields = split( /\|/, $row );
		my $name   = $fields[0];
		my $uuid   = $fields[1];
		my $size   = $fields[2];
		next if !defined($name);
		next if $name eq '';
		my @sorted_members = sort( @{ $members{$name} // [] } );
		# a volume group has no one level, its volumes each have their own
		push(
			@pools,
			{
				name    => $name,
				kind    => 'lvm',
				uuid    => $uuid,
				level   => undef,
				size    => $size,
				members => join( ',', @sorted_members ),
				raw     => {},
			}
		);
	} ## end foreach my $row ( _trimmed_rows($vgs) )

	return \@pools;
} ## end sub lvm_pools

# _trimmed_rows
#
# Splits LVM tool output into rows, with blank lines left out and the
# leading and trailing whitespace removed from each.
#
# Args...
#   - text :: The output of vgs or pvs, or undef.
#
# Returns a list of the rows, empty if given undef.
#
# Example...
#   _trimmed_rows("  vg0|AbCd-1234|500103643136\n\n");    # ( 'vg0|AbCd-1234|500103643136' )
sub _trimmed_rows {
	my ($text) = @_;

	my @rows;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\S/;
		my $row = $line;
		$row =~ s/\A\s+|\s+\z//g;
		push( @rows, $row );
	}

	return @rows;
} ## end sub _trimmed_rows

1;
