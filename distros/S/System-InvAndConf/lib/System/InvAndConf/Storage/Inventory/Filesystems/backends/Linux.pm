package System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                             qw(-no_match_vars);
use System::InvAndConf::Util                            qw();
use System::InvAndConf::Storage::Inventory::Filesystems qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Filesystems::backends::Linux - Linux mounted filesystems

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C</proc/self/mounts> and C<df -P -k -l>, with what is encrypted from
L<System::InvAndConf::Storage::Inventory::Encryption>, and TRIM from the
mount options, a fstrim timer or cron job, see L</fstrim_scheduled>, and
ZFS's C<autotrim>.

=head1 METHODS

=head2 collect

Returns an array ref of filesystem items, or undef if the mounts can not
be read.

=cut

sub collect {
	my $mounts = System::InvAndConf::Util::read_root('/proc/self/mounts');
	return undef if !defined($mounts);

	my $items = System::InvAndConf::Storage::Inventory::Filesystems::items( parse_mounts($mounts),
		System::InvAndConf::Storage::Inventory::Filesystems::local_sizes() );
	System::InvAndConf::Storage::Inventory::Filesystems::add_trim( $items, fstrim => fstrim_scheduled() );
	return System::InvAndConf::Storage::Inventory::Filesystems::add_encryption($items);
}

=head2 fstrim_scheduled

Returns 1 if fstrim is run on a schedule, by C<fstrim.timer> being
enabled, or a C<fstrim> script in C</etc/cron.daily>, C<cron.weekly>,
or C<cron.monthly>, or Alpine's C</etc/periodic/weekly>, else 0.

    fstrim_scheduled();    # 1

=cut

sub fstrim_scheduled {
	my $timer = System::InvAndConf::Util::run_command( 'systemctl', 'is-enabled', 'fstrim.timer' ) // '';
	return 1 if $timer =~ /\Aenabled/;
	foreach my $dir (qw(/etc/cron.daily /etc/cron.weekly /etc/cron.monthly /etc/periodic/weekly)) {
		return 1 if -e System::InvAndConf::Util::root_path( $dir . '/fstrim' );
	}

	return 0;
}

=head2 parse_mounts

Parses C</proc/self/mounts> into an array ref of hash refs with
C<source>, C<mountpoint>, C<fstype>, and C<options>, with octal escapes,
such as C<\040> for a space, turned back into characters.

    parse_mounts("/dev/sda2 / ext4 rw,relatime 0 0\n");
    # [ { source => '/dev/sda2', mountpoint => '/', fstype => 'ext4', options => 'rw,relatime' } ]

=cut

sub parse_mounts {
	my ($text) = @_;

	my @mounts;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields = split( /\s+/, $line );
		next if !defined( $fields[3] );
		# Turn octal escapes, such as \040 for a space, back into characters.
		foreach my $field (@fields) {
			$field =~ s/\\([0-7]{3})/chr(oct($1))/ge;
		}
		push( @mounts,
			{ source => $fields[0], mountpoint => $fields[1], fstype => $fields[2], options => $fields[3] } );
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@mounts;
} ## end sub parse_mounts

1;
