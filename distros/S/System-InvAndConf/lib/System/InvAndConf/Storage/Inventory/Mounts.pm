package System::InvAndConf::Storage::Inventory::Mounts;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Util           qw();
use System::InvAndConf::Target         qw();
use System::InvAndConf::Storage::Fstab qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::Mounts - fstab entries, what is mounted, and swap, for the host or a FreeBSD jail

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Storage::Inventory::Mounts;

    my $host = System::InvAndConf::Storage::Inventory::Mounts->collect;
    my $www  = System::InvAndConf::Storage::Inventory::Mounts->collect( target => { jail => 'www' } );

=head1 DESCRIPTION

Reads an fstab and what is mounted and swapped on now.

- FreeBSD :: The host's C</etc/fstab>, or for a running jail, the file
its C<mount.fstab> names, which the host mounts when the jail starts,
its mount points being under the jail's path. Mounts via C<mount -p>,
and swap via C<swapctl -l>.

- Linux :: C</etc/fstab>, mounts via C</proc/self/mounts>, and swap via
C</proc/swaps>. With systemd, the C<.mount> and C<.swap> units not
generated from fstab are found too, so a mount point one of them owns is
not also put in fstab.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Storage::Inventory::Mounts::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Storage::Inventory::Mounts::backends::Linux>

=head1 METHODS

=head2 collect

Takes C<target>, see L<System::InvAndConf::Target>, nothing for the host
or a C<jail>, and C<os>, as C<$OSNAME>, defaulting to this system's. Returns a hash ref of...

- fstab_path :: The fstab.

- fstab :: Its contents, undef if it is not there.

- entries :: Array ref of its entries, as from
L<System::InvAndConf::Storage::Fstab/parse>.

- root :: Where the target's mount points are, C<''> for the host, else
the jail's path.

- mounted :: Array ref of hash refs of C<source>, C<mountpoint>,
C<fstype>, and C<options>, for everything the host has mounted, its
jails' included, as seen from the host. Undef if it could not be read.

- swap :: Array ref of the devices swapped on now. Undef if it
could not be read.

- systemd :: 1 if systemd is running, else 0.

- units :: Hash ref of keys, see L<System::InvAndConf::Storage::Fstab/key>, to the
unit files of the C<.mount> and C<.swap> units not from fstab. Empty
without systemd.

- error :: Why the target can not be read, such as a jail that is not
running or has no C<mount.fstab>, else undef. The rest is empty then.

- items :: The entries as rows of an inventory, see L</items>. Empty for
a jail without an fstab of its own, as it then has none. Undef if they
can not be told, as for a jail that can not be read otherwise, or a
host whose fstab is not there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $backend   = $class->backend(%opts);
	my $target    = System::InvAndConf::Target::normalize( $opts{target}, 'jail' );
	my %collected = (
		fstab_path => undef,
		fstab      => undef,
		entries    => [],
		root       => '',
		mounted    => [],
		swap       => [],
		systemd    => 0,
		units      => {},
		error      => undef,
		items      => undef,
	);

	if ( defined( $target->{jail} ) ) {
		my $jail = eval { $backend->jail( $target->{jail} ) };
		if ( !defined($jail) ) {
			my $error = $EVAL_ERROR;
			if ( !$error ) {
				$error = 'unknown error';
			}
			$error =~ s/\s+\z//;
			$collected{error} = $error;
			$collected{items} = [] if $error =~ /no mount\.fstab/;
			return \%collected;
		} ## end if ( !defined($jail) )
		$collected{root}       = $jail->{root};
		$collected{fstab_path} = $jail->{fstab};
	} else {
		$collected{fstab_path} = '/etc/fstab';
		$collected{systemd}    = $backend->systemd;
		$collected{units}      = $backend->units if $collected{systemd};
	}
	$collected{fstab}   = System::InvAndConf::Util::read_raw( $collected{fstab_path} );
	$collected{entries} = [ System::InvAndConf::Storage::Fstab::parse( $collected{fstab} ) ];
	# undef if not read, as nothing mounted and not knowing are not the same
	$collected{mounted} = $backend->mounted;
	$collected{swap}    = $backend->swap;
	if ( defined( $collected{fstab} ) ) {
		$collected{items} = items( \%collected );
	} elsif ( defined( $target->{jail} ) ) {
		$collected{items} = [];
	}

	return \%collected;
} ## end sub collect

=head2 oslvm_options

Returns the options to collect inside an OSLVM with, see
L<System::InvAndConf/OSLVMs>, C<target> for a running jail, or undef for
any other, as only jails have an fstab the host mounts for them.

    System::InvAndConf::Storage::Inventory::Mounts->oslvm_options( { kind => 'jail', name => 'www', running => 1 } );
    # { target => { jail => 'www' } }

=cut

sub oslvm_options {
	my ( $class, $oslvm ) = @_;

	return undef if !$oslvm->{running} || ( $oslvm->{kind} // '' ) ne 'jail';
	return { target => { jail => $oslvm->{name} } };
}

=head1 FUNCTIONS

=head2 items

Turns what L</collect> found into the rows of an inventory, one for each
fstab entry, a hash ref of...

- kind :: C<mount> or C<swap>.

- mountpoint :: For a jail, as seen inside it. Undef for swap, which has
none.

- device, fstype, options, dump, pass :: As in the fstab.

- mounted :: 1 if it is mounted or swapped on now, else 0, or undef if
what is mounted or swapped on could not be read.

- mounted_from :: What is mounted there, undef for swap or if nothing
is.

    my $items = items( { root => '', entries => \@entries, mounted => \@mounted, swap => ['/dev/ada0p3'] } );
    # [ { kind => 'mount', mountpoint => '/srv', device => '/dev/ada1p1', fstype => 'ufs', options => 'rw',
    #     dump => 2, pass => 2, mounted => 1, mounted_from => '/dev/ada1p1' } ]

=cut

sub items {
	my ($collected) = @_;

	my $root       = $collected->{root} // '';
	my %mounted_at = map { $_->{mountpoint} => $_->{source} } @{ $collected->{mounted} // [] };
	my %swapped_on = map { $_               => 1 } @{ $collected->{swap}               // [] };
	# mounted for an entry not seen mounted or swapped on: 0, or undef if
	# what is could not be read
	my $not_mounted = defined( $collected->{mounted} ) ? 0 : undef;
	my $not_swapped = defined( $collected->{swap} )    ? 0 : undef;

	my @items;
	foreach my $entry ( @{ $collected->{entries} // [] } ) {
		my %item = (
			kind         => 'mount',
			mountpoint   => $entry->{mountpoint},
			device       => $entry->{device},
			fstype       => $entry->{fstype},
			options      => $entry->{options},
			dump         => $entry->{dump},
			pass         => $entry->{pass},
			mounted      => $not_mounted,
			mounted_from => undef,
		);
		if ( $entry->{fstype} eq 'swap' ) {
			$item{mounted}    = $not_swapped;
			$item{kind}       = 'swap';
			$item{mountpoint} = undef;
			$item{mounted}    = 1 if $swapped_on{ $entry->{device} };
			push( @items, \%item );
			next;
		}
		if ( defined( $mounted_at{ $entry->{mountpoint} } ) ) {
			$item{mounted}      = 1;
			$item{mounted_from} = $mounted_at{ $entry->{mountpoint} };
		}
		# as seen inside the jail
		if ( $root ne '' && index( $entry->{mountpoint}, $root . '/' ) == 0 ) {
			$item{mountpoint} = substr( $entry->{mountpoint}, length($root) );
		}
		push( @items, \%item );
	} ## end foreach my $entry ( @{ $collected->{entries} //...})

	return \@items;
} ## end sub items

=head2 parse_swap_list

Parses a list of swap devices, C</proc/swaps> or C<swapctl -l>, the
first field of each line after the header. Returns an array ref of the
devices, with escapes undone.

    parse_swap_list("Filename Type Size Used Priority\n/dev/sda3 partition 2097148 0 -2\n");    # [ '/dev/sda3' ]

=cut

sub parse_swap_list {
	my ($text) = @_;

	my @devices;
	my @lines = split( /\n/, $text // '' );
	shift(@lines);
	foreach my $line (@lines) {
		my @fields = split( ' ', $line );
		my $device = $fields[0];
		next if !defined($device);
		next if $device !~ m{\A/};
		push( @devices, System::InvAndConf::Storage::Fstab::unescape($device) );
	}

	return \@devices;
} ## end sub parse_swap_list

1;
