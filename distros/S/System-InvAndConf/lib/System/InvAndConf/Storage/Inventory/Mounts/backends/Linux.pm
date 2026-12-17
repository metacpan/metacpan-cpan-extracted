package System::InvAndConf::Storage::Inventory::Mounts::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Config::Tiny;
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Storage::Fstab             qw();
use System::InvAndConf::Storage::Inventory::Mounts qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Mounts::backends::Linux - mounts, swap, and systemd mount units on Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where unit files not generated from fstab are, most local first.
our @UNIT_DIRS = qw(/etc/systemd/system /usr/local/lib/systemd/system /usr/lib/systemd/system /lib/systemd/system);

=head1 SYNOPSIS

    my $mounts = System::InvAndConf::Storage::Inventory::Mounts->collect( os => 'linux' );

=head1 DESCRIPTION

Reads C</proc/self/mounts> and C</proc/swaps>. With systemd running,
reads the C<.mount> and C<.swap> units in C<@UNIT_DIRS>, those
generated from fstab being under C</run>, so not among them.

=head1 METHODS

=head2 mounted

Returns an array ref of what is mounted, see
L<System::InvAndConf::Storage::Inventory::Mounts/collect>, or undef if it can not be read.

=cut

sub mounted {
	my $mounts = System::InvAndConf::Util::read_root('/proc/self/mounts');
	return undef if !defined($mounts);

	require System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux;
	return System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux::parse_mounts($mounts);
}

=head2 swap

Returns an array ref of the devices swapped on, or undef if it can not
be read.

=cut

sub swap {
	my $swaps = read_file_raw('/proc/swaps');
	return undef if !defined($swaps);

	return System::InvAndConf::Storage::Inventory::Mounts::parse_swap_list($swaps);
}

=head2 systemd

Returns 1 if systemd is running, else 0.

=cut

sub systemd {
	return 1 if -d System::InvAndConf::Util::root_path('/run/systemd/system');
	return 0;
}

=head2 units

Returns a hash ref of keys, see L<System::InvAndConf::Storage::Fstab/key>, to the
unit files of the C<.mount> and C<.swap> units in C<@UNIT_DIRS>,
leaving out those masked, a link to C</dev/null>. Where one is in more
than one dir, the first wins.

=cut

sub units {
	my %units;
	foreach my $dir (@UNIT_DIRS) {
		my $path = System::InvAndConf::Util::root_path($dir);
		my $unit_dir_fh;
		if ( !opendir( $unit_dir_fh, $path ) ) {
			next;
		}
		my @files = sort( grep { /\.(?:mount|swap)\z/ } readdir($unit_dir_fh) );
		closedir($unit_dir_fh);
		foreach my $file (@files) {
			my $unit = $path . '/' . $file;
			# masked, a link to /dev/null
			if ( -l $unit ) {
				my $link_target = readlink($unit) // '';
				next if $link_target eq '/dev/null';
			}
			my $key = unit_key( read_file_raw( $dir . '/' . $file ), $file );
			next if !defined($key);
			# the first dir a unit is found in wins
			next if defined( $units{$key} );
			$units{$key} = $dir . '/' . $file;
		} ## end foreach my $file (@files)
	} ## end foreach my $dir (@UNIT_DIRS)

	return \%units;
} ## end sub units

=head2 jail

Dies, as jails are FreeBSD only.

=cut

sub jail {
	die("jails are only on FreeBSD\n");
}

=head1 FUNCTIONS

=head2 unit_key

Returns the key, see L<System::InvAndConf::Storage::Fstab/key>, of a unit file's
contents, from C<Where=> for a C<.mount> or C<What=> for a C<.swap>, or
undef if it has neither. Takes the contents and the file name.

    unit_key( "[Mount]\nWhat=nas:/x\nWhere=/srv/nfs\n", 'srv-nfs.mount' );    # 'mount:/srv/nfs'

=cut

sub unit_key {
	my ( $content, $file ) = @_;

	my $unit = Config::Tiny->read_string( $content // '' );
	return undef if !defined($unit);
	if ( $file =~ /\.swap\z/ ) {
		my $swap_section = $unit->{Swap} // {};
		my $swap_device  = $swap_section->{What};
		return undef if !defined($swap_device);
		return undef if $swap_device eq '';
		return 'swap:' . $swap_device;
	}
	my $mount_section = $unit->{Mount} // {};
	my $where         = $mount_section->{Where};
	return undef if !defined($where);
	return undef if $where eq '';

	return 'mount:' . $where;
} ## end sub unit_key

=head2 read_file_raw

Reads a file under C<$System::InvAndConf::Util::ROOT>, returning its
contents or undef.

=cut

sub read_file_raw {
	my ($path) = @_;

	require File::Slurp;
	# A scalar, as read_file gives lines in list context.
	my $content = System::InvAndConf::Util::read_raw($path);

	return $content;
}

1;
