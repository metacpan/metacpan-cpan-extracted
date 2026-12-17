package System::InvAndConf::Boot::Inventory::Environments;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                                qw(-no_match_vars);
use System::InvAndConf::Util                                               qw();
use System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD qw();

=head1 NAME

System::InvAndConf::Boot::Inventory::Environments - FreeBSD boot environments, when booted from ZFS

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Boot::Inventory::Environments;

    my $environments = System::InvAndConf::Boot::Inventory::Environments->collect;
    # [ { name => 'default', active => 1, active_reboot => 1, temporary => 0, created => '2026-01-15 10:22' } ]

=head1 DESCRIPTION

Boot environments only exist when C</> is on ZFS, so C<mount -p>, via
libxo JSON, is checked first, and C<bectl> only run if it is. Space used
and the mountpoint are left out, as they change all the time.

FreeBSD only. Boot environments on Linux, via zectl or ZFSBootMenu, are
not read.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs, sorted by name, of C<name>,
C<active>, 1 if booted from now, C<active_reboot>, 1 if it will be
booted from next, C<temporary>, 1 if only for the next boot, and
C<created>, as bectl gives it. Returns an empty array ref if C</> is not
on ZFS, or undef if that can not be told or not on FreeBSD. Dies if
C<bectl list> fails.

Takes C<os>, as C<$OSNAME>. Default :: C<$OSNAME>

    my $environments = System::InvAndConf::Boot::Inventory::Environments->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	return undef if $os ne 'freebsd';

	my $mounted = System::InvAndConf::Util::libxo_json( 'mount', '-p' );
	return undef if !defined($mounted);
	my $root_fstype = root_fstype(
		System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p($mounted) );
	return undef if !defined($root_fstype);
	return []    if $root_fstype ne 'zfs';

	my ( $text, $exit ) = System::InvAndConf::Util::run_command_status( 'bectl', 'list', '-H' );
	if ( !defined($text) || $exit != 0 ) {
		die("bectl list failed\n");
	}

	return parse_bectl($text);
} ## end sub collect

=head1 FUNCTIONS

=head2 root_fstype

Takes the mounts, as from
L<System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD/parse_mount_p>,
and returns the filesystem type of C</>, the last mounted there, or
undef if it is not listed.

    my $root = { source => 'zroot/ROOT/default', mountpoint => '/', fstype => 'zfs', options => 'rw' };
    root_fstype( [$root] );    # 'zfs'

=cut

sub root_fstype {
	my ($mounts) = @_;

	my $fstype;
	foreach my $mount ( @{ $mounts // [] } ) {
		$fstype = $mount->{fstype} if $mount->{mountpoint} eq '/';
	}

	return $fstype;
} ## end sub root_fstype

=head2 parse_bectl

Parses C<bectl list -H>, tab separated name, active flags, mountpoint,
space, and created, into the array ref L</collect> returns.

    parse_bectl("default\tNR\t/\t2.31G\t2026-01-15 10:22\n");
    # [ { name => 'default', active => 1, active_reboot => 1, temporary => 0, created => '2026-01-15 10:22' } ]

=cut

sub parse_bectl {
	my ($text) = @_;

	my @environments;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields = split( /\t/, $line );
		next if !defined( $fields[0] ) || $fields[0] eq '';
		my $flags   = $fields[1] // '';
		my $created = $fields[4];
		$created =~ s/\s+\z// if defined($created);
		push(
			@environments,
			{
				name          => $fields[0],
				active        => ( $flags =~ /N/ ? 1 : 0 ),
				active_reboot => ( $flags =~ /R/ ? 1 : 0 ),
				temporary     => ( $flags =~ /T/ ? 1 : 0 ),
				created       => $created,
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return [ sort { $a->{name} cmp $b->{name} } @environments ];
} ## end sub parse_bectl

1;
