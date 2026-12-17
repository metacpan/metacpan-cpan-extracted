package System::InvAndConf::Host::Inventory::Watchdog;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Host::Inventory::Watchdog - the hardware watchdog, and what keeps it fed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Host::Inventory::Watchdog;

    my $watchdog = System::InvAndConf::Host::Inventory::Watchdog->collect;
    # { device => 'watchdog0', driver => 'iTCO_wdt', timeout => 30, active => 1, nowayout => 0, fed_by => 'systemd' }

=head1 DESCRIPTION

A hardware watchdog resets the host if nothing tells it all is well in
time, so a hung host comes back on its own. It only does that once
something has opened it and keeps feeding it, so both what is there and
what feeds it are read, as C<host.watchdog> of the report.

Linux reads the first watchdog under C</sys/class/watchdog>, the one
C</dev/watchdog> is, and asks systemd for C<RuntimeWatchdogUSec>.
FreeBSD looks for C</dev/fido> and the C<%desc> sysctl of the drivers in
C<@FREEBSD_DRIVERS>.

=cut

# FreeBSD watchdog drivers, in the order looked for, each checked for by
# its dev.DRIVER.0.%desc sysctl. ipmi is last, as a BMC is not always one.
our @FREEBSD_DRIVERS = qw(ichwd amdsbwd itwd wbwd viawd ftwd aw_wdog ipmi);

# The pid files of the daemons that feed it, by OS, to what they are
# called in fed_by.
our %DAEMON_PID_FILES = (
	linux   => { watchdog  => '/run/watchdog.pid' },
	freebsd => { watchdogd => '/var/run/watchdogd.pid' },
);

=head1 METHODS

=head2 collect

Returns a hash ref of...

- device :: The watchdog device, such as C<watchdog0> on Linux or
C<fido> on FreeBSD, or undef if there is none.

- driver :: What drives it, Linux's C<identity>, such as C<iTCO_wdt> or
C<i6300ESB timer>, or FreeBSD's driver, such as C<ichwd>. Else undef.

- timeout :: Linux's seconds without being fed before it resets the
host. Else undef.

- active :: Linux's 1 if it has been started, 0 if not. Else undef.

- nowayout :: Linux's 1 if once started it can not be stopped. Else
undef.

- fed_by :: What is set to feed it, comma separated, C<systemd> for a
non zero C<RuntimeWatchdogUSec>, C<watchdog> for Linux's watchdog
daemon, or C<watchdogd> for FreeBSD's, the daemons by a pid file of a
running process. Undef if none.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os       = $opts{os} // $OSNAME;
	my %watchdog = map { $_ => undef } qw(device driver timeout active nowayout fed_by);
	my @fed_by;

	if ( $os eq 'linux' ) {
		my $dir = '/sys/class/watchdog/watchdog0';
		if ( -d System::InvAndConf::Util::root_path($dir) ) {
			$watchdog{device} = 'watchdog0';
			$watchdog{driver} = System::InvAndConf::Util::read_root( $dir . '/identity' );
			my $timeout = System::InvAndConf::Util::read_root( $dir . '/timeout' );
			$watchdog{timeout} = $timeout + 0 if defined($timeout) && $timeout =~ /\A[0-9]+\z/;
			my $state = System::InvAndConf::Util::read_root( $dir . '/state' );
			$watchdog{active} = $state eq 'active' ? 1 : 0 if defined($state);
			my $nowayout = System::InvAndConf::Util::read_root( $dir . '/nowayout' );
			$watchdog{nowayout} = $nowayout + 0 if defined($nowayout) && $nowayout =~ /\A[01]\z/;
		} ## end if ( -d System::InvAndConf::Util::root_path...)
		my $runtime
			= System::InvAndConf::Util::run_command( 'systemctl', 'show', '--property=RuntimeWatchdogUSec', '--value' )
			// '';
		chomp($runtime);
		push( @fed_by, 'systemd' ) if $runtime ne '' && $runtime ne '0';
	} elsif ( $os eq 'freebsd' ) {
		$watchdog{device} = 'fido' if -e System::InvAndConf::Util::root_path('/dev/fido');
		foreach my $driver (@FREEBSD_DRIVERS) {
			if ( defined( System::InvAndConf::Sysctl::sysctl( 'dev.' . $driver . '.0.%desc' ) ) ) {
				$watchdog{driver} = $driver;
				last;
			}
		}
	} else {
		die( $class . ' is not supported on ' . $os . "\n" );
	}

	my $pid_files = $DAEMON_PID_FILES{$os};
	foreach my $daemon ( sort( keys( %{$pid_files} ) ) ) {
		my $pid = System::InvAndConf::Util::read_root( $pid_files->{$daemon} ) // '';
		# EPERM is a running process this user may not signal.
		push( @fed_by, $daemon ) if $pid =~ /\A([0-9]+)/ && ( kill( 0, $1 ) || $OS_ERROR{EPERM} );
	}
	$watchdog{fed_by} = join( ',', @fed_by ) if @fed_by;

	return \%watchdog;
} ## end sub collect

1;
