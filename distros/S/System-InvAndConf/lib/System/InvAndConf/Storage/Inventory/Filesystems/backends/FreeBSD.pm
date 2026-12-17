package System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                             qw(-no_match_vars);
use System::InvAndConf::Util                            qw();
use System::InvAndConf::Storage::Inventory::Filesystems qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD - FreeBSD mounted filesystems

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<mount -p> and C<df -k -l>, both via libxo JSON, with what is encrypted from
L<System::InvAndConf::Storage::Inventory::Encryption>, and TRIM from the
UFS trim flag, see L</ufs_trim>, and ZFS's C<autotrim>.

=head1 METHODS

=head2 collect

Returns an array ref of filesystem items, or undef if mount fails.

=cut

sub collect {
	my $mounted = System::InvAndConf::Util::libxo_json( 'mount', '-p' );
	return undef if !defined($mounted);

	# With -k the blocks are 1024 bytes, whatever BLOCKSIZE is.
	my $df = System::InvAndConf::Util::libxo_json( 'df', '-k', '-l' );
	my $filesystems
		= ref( $df->{'storage-system-information'} ) eq 'HASH' ? $df->{'storage-system-information'}{filesystem} : [];
	my %sizes;
	foreach my $filesystem ( ref($filesystems) eq 'ARRAY' ? @{$filesystems} : () ) {
		next if ref($filesystem) ne 'HASH' || ( $filesystem->{'total-blocks'} // '' ) !~ /\A[0-9]+\z/;
		$sizes{ $filesystem->{'mounted-on'} } = $filesystem->{'total-blocks'} * 1024;
	}

	my $items = System::InvAndConf::Storage::Inventory::Filesystems::items( parse_mount_p($mounted), \%sizes );
	my %ufs;
	foreach my $item ( grep { $_->{fstype} eq 'ufs' } @{$items} ) {
		$ufs{ $item->{source} } = ufs_trim( $item->{source} );
	}
	System::InvAndConf::Storage::Inventory::Filesystems::add_trim( $items, ufs => \%ufs );
	return System::InvAndConf::Storage::Inventory::Filesystems::add_encryption($items);
} ## end sub collect

=head2 ufs_trim

Returns 1 if a UFS filesystem has its trim flag set, 0 if not, or undef
if C<tunefs -p> could not read it, as when not root. tunefs prints to
stderr, so is run through C<sh>.

- device :: The device, such as C</dev/ada0p2>.

    ufs_trim('/dev/ada0p2');    # 1

=cut

sub ufs_trim {
	my ($device) = @_;

	my $output = System::InvAndConf::Util::run_command( 'sh', '-c', 'exec tunefs -p "$1" 2>&1', 'sh', $device );
	return undef if !defined($output) || $output !~ /trim: \(-t\)\s+(enabled|disabled)/;

	return $1 eq 'enabled' ? 1 : 0;
}

=head2 parse_mount_p

Takes the decoded C<mount --libxo json -p> and returns an array ref of
hash refs with C<source>, C<mountpoint>, C<fstype>, and C<options>.
Paths with spaces come whole, which the text form does not escape.

    parse_mount_p(
        { mount => { fstab => [ { device => 'zroot/ROOT/default', mntpoint => '/', fstype => 'zfs', opts => 'rw' } ] } }
    );
    # [ { source => 'zroot/ROOT/default', mountpoint => '/', fstype => 'zfs', options => 'rw' } ]

=cut

sub parse_mount_p {
	my ($data) = @_;

	my $listed = ref($data) eq 'HASH' && ref( $data->{mount} ) eq 'HASH' ? $data->{mount}{fstab} : undef;
	my @mounts;
	foreach my $mount ( ref($listed) eq 'ARRAY' ? @{$listed} : () ) {
		next if ref($mount) ne 'HASH' || !defined( $mount->{mntpoint} ) || !defined( $mount->{fstype} );
		push(
			@mounts,
			{
				source     => $mount->{device},
				mountpoint => $mount->{mntpoint},
				fstype     => $mount->{fstype},
				options    => $mount->{opts}
			}
		);
	}

	return \@mounts;
} ## end sub parse_mount_p

1;
