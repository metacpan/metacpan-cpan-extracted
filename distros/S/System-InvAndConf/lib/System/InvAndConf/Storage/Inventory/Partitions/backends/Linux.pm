package System::InvAndConf::Storage::Inventory::Partitions::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                            qw(-no_match_vars);
use File::Basename                                     qw(basename);
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Sysfs                          qw();
use System::InvAndConf::Storage::Inventory::Encryption qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Partitions::backends::Linux - Linux disk partitions

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</sys/block/*/*/partition>, filled in by C<lsblk> if installed, for the
disks L<System::InvAndConf::Storage::Inventory::BlockDevices::backends::Linux> covers.
C<PARTTYPENAME> needs a newer lsblk, so it tries without it if that
fails. Whether a partition is a LUKS container is from
L<System::InvAndConf::Storage::Inventory::Encryption>.

=head1 METHODS

=head2 collect

Returns an array ref of partition items.

=cut

sub collect {
	my $lsblk = System::InvAndConf::Sysfs::lsblk(
		[ '-l', '-o', 'NAME,PTTYPE,PARTTYPE,PARTTYPENAME,PARTLABEL,PARTUUID' ],
		[ '-l', '-o', 'NAME,PTTYPE,PARTTYPE,PARTLABEL,PARTUUID' ]
	);

	my @partitions;
	foreach my $disk_dir ( sort( glob( System::InvAndConf::Util::root_path('/sys/block/*') ) ) ) {
		my $disk = basename($disk_dir);
		next if $disk =~ $System::InvAndConf::Sysfs::SKIP_DISKS;
		foreach my $dir ( sort( glob( $disk_dir . '/' . $disk . '*' ) ) ) {
			my $number = System::InvAndConf::Util::read_text( $dir . '/partition' );
			next if !defined($number);
			my $name         = basename($dir);
			my $start        = System::InvAndConf::Util::read_text( $dir . '/start' );
			my $size         = System::InvAndConf::Util::read_text( $dir . '/size' );
			my $lsblk_device = $lsblk->{$name} // {};
			my $scheme       = $lsblk_device->{pttype};
			# lsblk calls MBR dos.
			if ( defined($scheme) && $scheme eq 'dos' ) {
				$scheme = 'mbr';
			}
			my %partition = (
				name      => $name,
				disk      => $disk,
				scheme    => $scheme,
				number    => $number,
				start     => undef,
				size      => undef,
				type      => undef,
				type_name => $lsblk_device->{parttypename},
				label     => $lsblk_device->{partlabel},
				uuid      => undef,
			);

			if ( defined($start) && $start =~ /\A[0-9]+\z/ ) {
				$partition{start} = $start * 512;
			}
			if ( defined($size) && $size =~ /\A[0-9]+\z/ ) {
				$partition{size} = $size * 512;
			}
			if ( defined( $lsblk_device->{parttype} ) ) {
				$partition{type} = lc( $lsblk_device->{parttype} );
			}
			if ( defined( $lsblk_device->{partuuid} ) ) {
				$partition{uuid} = lc( $lsblk_device->{partuuid} );
			}
			my $encryption = System::InvAndConf::Storage::Inventory::Encryption::device_fields($name);
			$partition{encrypted}  = $encryption->{encrypted};
			$partition{encryption} = $encryption->{encryption};
			push( @partitions, \%partition );
		} ## end foreach my $dir ( sort( glob( $disk_dir . '/' ....)))
	} ## end foreach my $disk_dir ( sort( glob( System::InvAndConf::Util::root_path...)))

	return \@partitions;
} ## end sub collect

1;
