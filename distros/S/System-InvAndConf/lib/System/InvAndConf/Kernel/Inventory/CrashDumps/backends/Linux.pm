package System::InvAndConf::Kernel::Inventory::CrashDumps::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util                          qw();
use System::InvAndConf::Kernel::Inventory::CrashDumps qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::CrashDumps::backends::Linux - Linux kernel crash dump settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Whether a crash kernel is loaded and what is set aside for it, from
C</sys/kernel>, C<crashkernel=> of C</proc/cmdline>, where the dump goes
from C</etc/kdump.conf>, else C</etc/default/kdump-tools>, and what
systemd-coredump does with cores when C<core_pattern> hands them to it.

=cut

# What is read.
our $CMDLINE_FILE = '/proc/cmdline';
our $LOADED_FILE  = '/sys/kernel/kexec_crash_loaded';
our $SIZE_FILE    = '/sys/kernel/kexec_crash_size';
our $KDUMP_CONF   = '/etc/kdump.conf';
our $KDUMP_TOOLS  = '/etc/default/kdump-tools';
our $CORE_PATTERN = '/proc/sys/kernel/core_pattern';

=head1 METHODS

=head2 collect

Returns a hash ref of the settings, each undef where it can not be told.
C<device> is always undef.
See L<System::InvAndConf::Kernel::Inventory::CrashDumps> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %crash_dumps = map { $_ => undef } qw(enabled requested reserved device target collector coredump_storage);

	my $loaded = System::InvAndConf::Util::read_root($LOADED_FILE);
	$crash_dumps{enabled} = $loaded + 0 if defined($loaded) && $loaded =~ /\A[01]\z/;
	my $size = System::InvAndConf::Util::read_root($SIZE_FILE);
	$crash_dumps{reserved} = $size + 0 if defined($size) && $size =~ /\A[0-9]+\z/;
	my $cmdline = System::InvAndConf::Util::read_root($CMDLINE_FILE) // '';
	$crash_dumps{requested} = $1 if $cmdline =~ /(?:\A|\s)crashkernel=(\S+)/;

	my $kdump_conf  = System::InvAndConf::Util::read_root($KDUMP_CONF);
	my $kdump_tools = System::InvAndConf::Util::read_root($KDUMP_TOOLS);
	if ( defined($kdump_conf) ) {
		@crash_dumps{qw(target collector)}
			= System::InvAndConf::Kernel::Inventory::CrashDumps::parse_kdump_conf($kdump_conf);
	} elsif ( defined($kdump_tools) ) {
		@crash_dumps{qw(target collector)}
			= System::InvAndConf::Kernel::Inventory::CrashDumps::parse_kdump_tools($kdump_tools);
	}

	my $core_pattern = System::InvAndConf::Util::read_root($CORE_PATTERN) // '';
	if ( $core_pattern =~ /\A\|\S*systemd-coredump/ ) {
		$crash_dumps{coredump_storage} = System::InvAndConf::Kernel::Inventory::CrashDumps::coredump_storage();
	}

	return \%crash_dumps;
} ## end sub collect

1;
