package System::InvAndConf::Storage::Inventory::Filesystems;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Storage::Inventory::Encryption qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Filesystems - mounted filesystems

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Filesystem types that are not storage, left out.
our %PSEUDO_FILESYSTEMS;
foreach my $pseudo_type (
	qw(
		autofs binfmt_misc bpf cgroup cgroup2 configfs debugfs devfs devpts devtmpfs efivarfs fdescfs fusectl
		fuse.gvfsd-fuse fuse.lxcfs fuse.portal fuse.snapfuse fuse.xdg-document-portal hugetlbfs linprocfs linsysfs
		mqueue mqueuefs nsfs nullfs overlay proc procfs pstore ramfs rpc_pipefs securityfs selinuxfs squashfs sysfs
		tmpfs tracefs
	)
	)
{
	$PSEUDO_FILESYSTEMS{$pseudo_type} = 1;
} ## end foreach my $pseudo_type ( qw(...))

# Filesystem types whose size from df moves with what else is in the
# pool, so it would look like a change every time.
our %POOLED_FILESYSTEMS;
$POOLED_FILESYSTEMS{zfs} = 1;

# Local filesystem types TRIM can be sent through, others getting an
# undef trim, as for an NFS mount it is up to the server.
our %TRIM_FILESYSTEMS = map { $_ => 1 } qw(btrfs exfat ext2 ext3 ext4 f2fs jfs nilfs2 ufs vfat xfs zfs);

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Filesystems;

    my $filesystems = System::InvAndConf::Storage::Inventory::Filesystems->collect;

=head1 DESCRIPTION

Collects an array ref of mounted filesystems, as hash refs, leaving out
pseudo ones such as proc, devfs, and tmpfs, as listed in
C<%PSEUDO_FILESYSTEMS>.

- mountpoint :: Where it is mounted.

- source :: What is mounted, such as C</dev/ada0p2> or C<zroot/usr/home>.

- fstype :: Such as C<ufs>, C<ext4>, C<zfs>, or C<nfs>.

- size :: In bytes, from C<df>. Undef for ZFS, as a dataset's size moves
with the rest of its pool, and for remote filesystems.

- read_only :: 1 or 0.

- options :: The mount options, comma separated.

- encrypted :: 1 if anything in the stack under its source is
encrypted, a dm-crypt mapper directly or through LVM, a GELI provider,
or a ZFS dataset or pool with encryption, 0 if not, or undef for a
remote filesystem and when it could not be told, see
L<System::InvAndConf::Storage::Inventory::Encryption>.

- encryption :: What encrypts it, C<luks1>, C<luks2>, C<luks>,
C<dm-crypt>, C<geli>, or C<zfs>, or undef when C<encrypted> is not 1.

- trim :: 1 if TRIM is sent for it, 0 if nothing was found that does, or
undef for types it does not apply to, such as NFS, and when it could not
be told. Whether the disks under it take TRIM is C<trim> of
L<System::InvAndConf::Storage::Inventory::BlockDevices>.

- trim_by :: What sends it, comma separated, or undef if nothing...

=over 4

- mount :: The C<discard> mount option, as btrfs has by default.

- fstrim :: A fstrim timer or cron job, on Linux, for all but ZFS.

- ufs :: The UFS trim flag, set with C<tunefs -t enable>.

- autotrim :: The pool's C<autotrim>, for ZFS.

=back

A C<zpool trim> run now and then by hand or cron is not seen.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head1 FUNCTIONS

Shared by the backends.

=head2 items

Turns a list of mounts into filesystem items, leaving out pseudo
filesystems.

- mounts :: Array ref of hash refs with C<source>, C<mountpoint>,
C<fstype>, and C<options>, the last comma separated.

- sizes :: Optional hash ref of mountpoints to sizes in bytes, as from
L</parse_df>.

    my $items = items(
        [ { source => '/dev/ada0p2', mountpoint => '/', fstype => 'ufs', options => 'rw' } ],
        { '/' => 20971520000 }
    );
    # [ { mountpoint => '/', source => '/dev/ada0p2', fstype => 'ufs', size => 20971520000,
    #     read_only => 0, options => 'rw' } ]

=cut

sub items {
	my ( $mounts, $sizes ) = @_;

	$sizes //= {};
	my @items;
	foreach my $mount ( @{$mounts} ) {
		my $fstype = $mount->{fstype} // '';
		next if $fstype eq '';
		next if $PSEUDO_FILESYSTEMS{$fstype};
		my %options;
		foreach my $option ( split( /,/, $mount->{options} // '' ) ) {
			$options{$option} = 1;
		}
		my %item = (
			mountpoint => $mount->{mountpoint},
			source     => $mount->{source},
			fstype     => $fstype,
			size       => undef,
			read_only  => 0,
			options    => $mount->{options},
		);
		if ( !$POOLED_FILESYSTEMS{$fstype} ) {
			$item{size} = $sizes->{ $mount->{mountpoint} };
		}
		if ( $options{ro} ) {
			$item{read_only} = 1;
		}
		push( @items, \%item );
	} ## end foreach my $mount ( @{$mounts} )

	return \@items;
} ## end sub items

=head2 add_encryption

Adds C<encrypted> and C<encryption> to filesystem items, from
L<System::InvAndConf::Storage::Inventory::Encryption/filesystem_fields>. Returns the items.

    my $items = add_encryption( items( $mounts, $sizes ) );

=cut

sub add_encryption {
	my ($items) = @_;

	foreach my $item ( @{$items} ) {
		my $fields
			= System::InvAndConf::Storage::Inventory::Encryption::filesystem_fields( $item->{source}, $item->{fstype} );
		$item->{encrypted}  = $fields->{encrypted};
		$item->{encryption} = $fields->{encryption};
	}

	return $items;
} ## end sub add_encryption

=head2 add_trim

Adds C<trim> and C<trim_by> to filesystem items. Returns the items.

The mount option and ZFS's C<autotrim> are read here, the latter with
C<zpool get> if there is a ZFS filesystem, as ZFS is loaded then. What
else sends TRIM differs by OS, so is found by the backend and given...

- fstrim :: 1 if a fstrim timer or cron job is set up, on Linux.

- ufs :: Hash ref of UFS sources to 1 or 0 for their trim flag, undef
where it could not be read, on FreeBSD.

    my $items = add_trim( items( $mounts, $sizes ), fstrim => 1 );
    # [ { mountpoint => '/', fstype => 'ext4', trim => 1, trim_by => 'fstrim', ... } ]

=cut

sub add_trim {
	my ( $items, %opts ) = @_;

	# pool to 1 or 0, empty if zpool get fails, so ZFS trim is unknown
	my %autotrim;
	if ( grep { $_->{fstype} eq 'zfs' } @{$items} ) {
		my $output = System::InvAndConf::Util::run_command( 'zpool', 'get', '-H', '-o', 'name,value', 'autotrim' );
		foreach my $line ( split( /\n/, $output // '' ) ) {
			my ( $pool, $value ) = split( /\t/, $line );
			next if !defined($value);
			$autotrim{$pool} = $value eq 'on' ? 1 : 0;
		}
	}

	foreach my $item ( @{$items} ) {
		$item->{trim}    = undef;
		$item->{trim_by} = undef;
		next if !$TRIM_FILESYSTEMS{ $item->{fstype} };

		my @by;
		my $unknown = 0;
		# discard or discard=async, not nodiscard
		push( @by, 'mount' )  if ( $item->{options} // '' ) =~ /(?:\A|,)discard(?:=[^,]*)?(?:,|\z)/;
		push( @by, 'fstrim' ) if $opts{fstrim} && $item->{fstype} ne 'zfs';
		if ( $item->{fstype} eq 'ufs' ) {
			my $flag = ( $opts{ufs} // {} )->{ $item->{source} };
			push( @by, 'ufs' ) if $flag;
			$unknown = 1       if !defined($flag);
		}
		if ( $item->{fstype} eq 'zfs' ) {
			my ($pool) = split( /\//, $item->{source} // '' );
			my $flag = $autotrim{$pool};
			push( @by, 'autotrim' ) if $flag;
			$unknown = 1            if !defined($flag);
		}

		if (@by) {
			$item->{trim}    = 1;
			$item->{trim_by} = join( ',', @by );
		} elsif ( !$unknown ) {
			$item->{trim} = 0;
		}
	} ## end foreach my $item ( @{$items} )

	return $items;
} ## end sub add_trim

=head2 local_sizes

Runs C<df -P -k -l> and returns its sizes, via L</parse_df>. Empty if df
fails. Used on Linux, FreeBSD reading C<df>'s libxo JSON instead.

=cut

sub local_sizes {
	return parse_df( System::InvAndConf::Util::run_command( 'df', '-P', '-k', '-l' ) );
}

=head2 parse_df

Parses C<df -P -k> output into a hash ref of mountpoints to sizes in
bytes. Mountpoints with spaces in them are kept whole.

    my $sizes = parse_df($text);
    # { '/' => 20971520000, '/var' => 10485760000 }

=cut

sub parse_df {
	my ($text) = @_;

	my %sizes;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\S+\s+([0-9]+)\s+[0-9]+\s+-?[0-9]+\s+\S+\s+(\/.*?)\s*\z/;
		$sizes{$2} = $1 * 1024;
	}

	return \%sizes;
} ## end sub parse_df

1;
