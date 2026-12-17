package System::InvAndConf::Kernel::Inventory::CrashDumps::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::CrashDumps::backends::FreeBSD - FreeBSD kernel crash dump settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

The dump device from C<kern.shutdown.dumpdevname>, empty meaning there
is none, minidump or full from C<debug.minidump>, and C<dumpdir> of
rc.conf via C<sysrc>.

=head1 METHODS

=head2 collect

Returns a hash ref of the settings, each undef where it can not be told.
C<requested>, C<reserved>, and C<coredump_storage> are always undef.
See L<System::InvAndConf::Kernel::Inventory::CrashDumps> for the fields.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %crash_dumps = map { $_ => undef } qw(enabled requested reserved device target collector coredump_storage);

	# Read directly, as Sysctl::sysctl gives undef for empty, which here is
	# no dump device, not unknown.
	my $device = System::InvAndConf::Util::run_command( 'sysctl', '-n', 'kern.shutdown.dumpdevname' );
	$device =~ s/\s+\z// if defined($device);
	if ( defined($device) && $device ne '' ) {
		$crash_dumps{device}  = $device;
		$crash_dumps{enabled} = 1;
	} elsif ( defined($device) ) {
		$crash_dumps{enabled} = 0;
	}
	my $minidump = System::InvAndConf::Sysctl::sysctl('debug.minidump');
	if ( defined($minidump) && $minidump =~ /\A[01]\z/ ) {
		$crash_dumps{collector} = $minidump ? 'minidump' : 'full';
	}
	my $dumpdir = System::InvAndConf::Util::run_command( 'sysrc', '-n', 'dumpdir' );
	if ( defined($dumpdir) ) {
		chomp($dumpdir);
		$crash_dumps{target} = $dumpdir if $dumpdir ne '';
	}

	return \%crash_dumps;
} ## end sub collect

1;
