package System::InvAndConf::Kernel::Inventory::CrashDumps;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use File::Basename           qw(basename);
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Kernel::Inventory::CrashDumps - whether a kernel panic would leave a dump, and where it would go

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Kernel::Inventory::CrashDumps;

    my $crash_dumps = System::InvAndConf::Kernel::Inventory::CrashDumps->collect;
    # { enabled => 1, requested => '1G-4G:192M,4G-64G:256M', reserved => 268435456, device => undef,
    #   target => '/var/crash', collector => 'makedumpfile -l --message-level 7 -d 31',
    #   coredump_storage => 'external' }

=head1 DESCRIPTION

How the host is set up to save a dump of the kernel when it panics, as
C<kernel.crash_dumps> of the report, for finding out before a panic that
nothing would be kept. What happens to the cores of crashing programs is
in C<coredump_storage> here and the C<core_pattern> and C<coredump>
sysctls of L<System::InvAndConf::Kernel::Inventory::Sysctl>.

Linux needs memory set aside with C<crashkernel=> and a crash kernel
loaded into it by kdump. Either can quietly not happen, so both are read
from C</sys/kernel>. Where the dump goes is from C</etc/kdump.conf> on
RHEL and its kin, else C</etc/default/kdump-tools> on Debian and its
kin.

FreeBSD dumps to the device C<dumpon> set, as
C<kern.shutdown.dumpdevname> says, and C<savecore> moves it to
C<dumpdir> of rc.conf at boot.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Kernel::Inventory::CrashDumps::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Kernel::Inventory::CrashDumps::backends::Linux>

=cut

# Where systemd-coredump is set up.
our $COREDUMP_CONF = '/etc/systemd/coredump.conf';
our @COREDUMP_DIRS
	= ( '/usr/lib/systemd/coredump.conf.d', '/run/systemd/coredump.conf.d', '/etc/systemd/coredump.conf.d' );

# The kdump.conf keywords that name a dump target, other than path.
our %KDUMP_TARGETS = map { $_ => 1 } qw(raw nfs ssh ext2 ext3 ext4 xfs btrfs minix virtiofs);

=head1 METHODS

=head2 collect

Returns a hash ref of...

- enabled :: 1 if a panic would be dumped, Linux's crash kernel being
loaded, or FreeBSD having a dump device, else 0, or undef if it can not
be told.

- requested :: Linux's C<crashkernel=> from the kernel command line,
such as C<auto> or C<1G-4G:192M,4G-64G:256M>, or undef.

- reserved :: Bytes Linux set aside for the crash kernel, 0 when
C<crashkernel=> asked for more than could be had, or undef.

- device :: FreeBSD's dump device, such as C<ada0p3>, comma separated if
more than one. Else undef.

- target :: Where the dump is written. A local path, such as
C</var/crash>, or for Linux the kdump.conf target type and what it
names, then the path, such as C<nfs:nas.example.com:/export/crash>,
C<ssh:kdump@crash.example.com:/var/crash>, or
C<xfs:UUID=1234:/var/crash>. Undef without a kdump config, or for
FreeBSD if C<sysrc> fails.

- collector :: Linux's C<core_collector> of kdump.conf, else
C<MAKEDUMP_ARGS> of kdump-tools prefixed with C<makedumpfile>, undef if
neither sets one and the default is used. FreeBSD's C<minidump> or
C<full>, from C<debug.minidump>.

- coredump_storage :: When C<core_pattern> hands cores to
systemd-coredump, its C<Storage> setting, C<external>, C<journal>, or
C<none>, which throws them away. Else undef.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported.
Collected by the backend for the OS, see
L<System::InvAndConf::Type/collect>.

=cut

=head1 FUNCTIONS

=head2 parse_kdump_conf

Returns the target and collector of a C</etc/kdump.conf>, as for
C<target> and C<collector> of L</collect>. The path defaults to
C</var/crash>, and the collector to undef.

    my ( $target, $collector ) = parse_kdump_conf("nfs nas.example.com:/export\npath /crash\n");
    # ( 'nfs:nas.example.com:/export:/crash', undef )

=cut

sub parse_kdump_conf {
	my ($text) = @_;

	my %setting;
	my $target_type;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*(?:#|\z)/;
		my ( $keyword, $value ) = $line =~ /\A\s*(\S+)\s+(.*?)\s*\z/;
		next if !defined($keyword);
		$setting{$keyword} = $value;
		$target_type = $keyword if $KDUMP_TARGETS{$keyword};
	}

	my $path   = $setting{path} // '/var/crash';
	my $target = defined($target_type) ? $target_type . ':' . $setting{$target_type} . ':' . $path : $path;

	return ( $target, $setting{core_collector} );
} ## end sub parse_kdump_conf

=head2 parse_kdump_tools

Returns the target and collector of a C</etc/default/kdump-tools>, as
for C<target> and C<collector> of L</collect>. C<SSH> or C<NFS> make a
remote target, C<KDUMP_COREDIR> is the path, C</var/crash> if not set,
and C<MAKEDUMP_ARGS> the collector's args.

    my ( $target, $collector ) = parse_kdump_tools(qq{KDUMP_COREDIR="/var/crash"\nMAKEDUMP_ARGS="-c -d 31"\n});
    # ( '/var/crash', 'makedumpfile -c -d 31' )

=cut

sub parse_kdump_tools {
	my ($text) = @_;

	my %var;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# Such as KDUMP_COREDIR="/var/crash", quoted or not.
		if ( $line =~ /\A\s*([A-Z_]+)=(["']?)(.*?)\2\s*\z/ ) {
			$var{$1} = $3;
		}
	}

	my $path   = ( $var{KDUMP_COREDIR} // '' ) ne '' ? $var{KDUMP_COREDIR} : '/var/crash';
	my $target = $path;
	foreach my $remote (qw(SSH NFS)) {
		$target = lc($remote) . ':' . $var{$remote} . ':' . $path if ( $var{$remote} // '' ) ne '';
	}
	my $collector = ( $var{MAKEDUMP_ARGS} // '' ) ne '' ? 'makedumpfile ' . $var{MAKEDUMP_ARGS} : undef;

	return ( $target, $collector );
} ## end sub parse_kdump_tools

=head2 coredump_storage

Returns systemd-coredump's C<Storage> setting, from C<coredump.conf> and
its drop ins, in C<@COREDUMP_DIRS>, read in the order systemd does, by
file name, one in C</etc> replacing one of the same name in C</run> or
C</usr/lib>. The last set wins, C<external> if none is.

    my $storage = coredump_storage();    # 'external'

=cut

sub coredump_storage {
	# drop ins by name, a later dir's replacing an earlier one's
	my %drop_in;
	foreach my $dir (@COREDUMP_DIRS) {
		foreach my $file ( glob( System::InvAndConf::Util::root_path($dir) . '/*.conf' ) ) {
			$drop_in{ basename($file) } = $file;
		}
	}

	my $storage = 'external';
	foreach
		my $file ( System::InvAndConf::Util::root_path($COREDUMP_CONF), map { $drop_in{$_} } sort( keys(%drop_in) ) )
	{
		my $text = System::InvAndConf::Util::read_text($file) // '';
		foreach my $value ( $text =~ /^\s*Storage\s*=\s*(\S+)\s*$/mg ) {
			$storage = $value;
		}
	}

	return $storage;
} ## end sub coredump_storage

1;
