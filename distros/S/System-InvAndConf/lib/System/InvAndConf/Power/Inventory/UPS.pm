package System::InvAndConf::Power::Inventory::UPS;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                      qw(-no_match_vars);
use System::InvAndConf::Services qw();
use System::InvAndConf::Util     qw();

=head1 NAME

System::InvAndConf::Power::Inventory::UPS - the UPSes NUT or apcupsd watch

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where NUT's config may be, the first with nut.conf or upsmon.conf used.
our @NUT_DIRS = qw(/etc/nut /etc/ups /usr/local/etc/nut);

# Where upsmon and apcupsd keep their pid files.
our @NUT_PID_FILES     = qw(/run/nut/upsmon.pid /var/run/nut/upsmon.pid /var/db/nut/upsmon.pid);
our @APCUPSD_PID_FILES = qw(/run/apcupsd.pid /var/run/apcupsd.pid);

# Where apcupsd's config may be.
our @APCUPSD_CONFS = qw(/etc/apcupsd/apcupsd.conf /usr/local/etc/apcupsd/apcupsd.conf);

=head1 SYNOPSIS

    use System::InvAndConf::Power::Inventory::UPS;

    my $upses = System::InvAndConf::Power::Inventory::UPS->collect;
    # [ { software => 'nut', name => 'rack1', mode => 'netclient', server => 'ups1.example.org',
    #     driver => undef, port => undef, description => undef, role => 'secondary', shutdown => 1, running => 1 } ]

=head1 DESCRIPTION

Reads how NUT and apcupsd are set up, for telling which hosts shut down
cleanly when the power goes. Battery charge, load, and the like are left
to monitoring.

- nut :: C<nut.conf>, C<ups.conf>, and C<upsmon.conf> in C</etc/nut>,
C</etc/ups>, or C</usr/local/etc/nut>. Not set up if C<MODE> of
C<nut.conf> is C<none> or not set.

- apcupsd :: C</etc/apcupsd/apcupsd.conf> or
C</usr/local/etc/apcupsd/apcupsd.conf>. Not set up if
C</etc/default/apcupsd> has C<ISCONFIGURED=no>, as Debian ships it,
or if it is neither running nor started at boot, as its conf comes with
the package. Under C<$ROOT> of L<System::InvAndConf::Util> only the
conf is checked.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs, empty if neither is set up, of...

- software :: C<nut> or C<apcupsd>.

- name :: The UPS's name, for apcupsd its C<UPSNAME>, else C<apcupsd>.

- mode :: C<standalone>, C<netserver>, or C<netclient>. For NUT its
C<MODE>, for apcupsd C<netclient> if C<UPSTYPE> is C<net>, C<netserver>
if C<NETSERVER> is on, else C<standalone>.

- server :: The host it is watched through, or undef if local.

- driver :: NUT's driver from C<ups.conf>, or apcupsd's C<UPSTYPE>.

- port :: NUT's port from C<ups.conf>, or apcupsd's C<DEVICE> when not
over the network.

- description :: NUT's C<desc>, or undef.

- role :: For NUT, C<primary> if C<upsmon> watches it as C<primary> or
C<master>, C<secondary> if as C<secondary> or C<slave>, else undef.

- shutdown :: 1 if it shuts the host down when the power runs out, else
0. For NUT, if C<upsmon> watches it with a power value above 0, and a
UPS only in C<ups.conf> is 0. For apcupsd, unless C<BATTERYLEVEL> and
C<MINUTES> are -1 and C<TIMEOUT> is 0.

- running :: 1 if C<upsmon> or C<apcupsd> is running, by its pid file,
else 0.

    my $upses = System::InvAndConf::Power::Inventory::UPS->collect;

=cut

sub collect {
	my ($class) = @_;

	return [ @{ _nut() }, @{ _apcupsd() } ];
}

# _nut
#
# Reads NUT's config into UPS items, one per UPS upsmon watches, and one
# per UPS of ups.conf it does not.
#
# Takes nothing, the files being read via System::InvAndConf::Util::read_root.
#
# Returns an array ref of UPS items, as described for collect, empty if
# NUT is not set up.
#
# Example...
#   my $upses = _nut();
#   # [ { software => 'nut', name => 'rack1', mode => 'standalone', server => undef, driver => 'usbhid-ups', ... } ]
sub _nut {
	my $dir;
	foreach my $nut_dir (@NUT_DIRS) {
		if (   -e System::InvAndConf::Util::root_path( $nut_dir . '/nut.conf' )
			|| -e System::InvAndConf::Util::root_path( $nut_dir . '/upsmon.conf' ) )
		{
			$dir = $nut_dir;
			last;
		}
	}
	return [] if !defined($dir);

	my $mode;
	foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root( $dir . '/nut.conf' ) // '' ) ) {
		if ( $line =~ /\A\s*MODE\s*=\s*["']?([A-Za-z]+)/ ) {
			$mode = lc($1);
		}
	}
	return [] if !defined($mode) || $mode eq 'none';

	# ups.conf, sections of the UPSes this host drives, such as
	# [rack1] driver = usbhid-ups port = auto desc = "Rack 1"
	my %local;
	my @local_names;
	my $section;
	foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root( $dir . '/ups.conf' ) // '' ) ) {
		next if $line =~ /\A\s*#/;
		if ( $line =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
			$section = $1;
			push( @local_names, $section );
			$local{$section} = {};
			next;
		}
		next if !defined($section);
		next if $line !~ /\A\s*(driver|port|desc)\s*=\s*(.*?)\s*\z/;
		my $key   = $1;
		my $value = $2;
		$value =~ s/\A(["'])(.*)\1\z/$2/;
		$local{$section}{$key} = $value;
	} ## end foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root...))

	my $running = _running(@NUT_PID_FILES);
	# Makes a UPS item, with what ups.conf says if it is local.
	my $item = sub {
		my ( $name, $server, $monitor_role, $shutdown ) = @_;
		my $driven = {};
		if ( !defined($server) ) {
			$driven = $local{$name} // {};
		}
		return {
			software    => 'nut',
			name        => $name,
			mode        => $mode,
			server      => $server,
			driver      => $driven->{driver},
			port        => $driven->{port},
			description => $driven->{desc},
			role        => $monitor_role,
			shutdown    => $shutdown,
			running     => $running,
		};
	}; ## end $item = sub

	# upsmon.conf, such as MONITOR rack1@ups1.example.org:3493 1 monuser secret secondary
	my @upses;
	my %watched;
	foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root( $dir . '/upsmon.conf' ) // '' ) ) {
		next if $line !~ /\A\s*MONITOR\s+([^\s@]+)(?:@(\S+))?\s+([0-9]+)\s+\S+\s+\S+\s+(\S+)/;
		my ( $name, $host, $power_value, $role ) = ( $1, $2, $3, lc($4) );
		my $server;
		if ( defined($host) ) {
			$host =~ s/:[0-9]+\z//;
			$host =~ s/\A\[(.*)\]\z/$1/;
			if ( $host !~ /\A(?:localhost|127\.0\.0\.1|::1)\z/i ) {
				$server = $host;
			}
		}
		my $monitor_role;
		if ( $role eq 'primary' || $role eq 'master' ) {
			$monitor_role = 'primary';
		} elsif ( $role eq 'secondary' || $role eq 'slave' ) {
			$monitor_role = 'secondary';
		}
		my $shutdown = 0;
		if ( $power_value > 0 ) {
			$shutdown = 1;
		}
		push( @upses, $item->( $name, $server, $monitor_role, $shutdown ) );
		$watched{$name} = 1 if !defined($server);
	} ## end foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root...))

	foreach my $name (@local_names) {
		next if $watched{$name};
		push( @upses, $item->( $name, undef, undef, 0 ) );
	}

	return \@upses;
} ## end sub _nut

# _apcupsd
#
# Reads apcupsd's config into a UPS item.
#
# Takes nothing, the files being read via System::InvAndConf::Util::read_root.
#
# Returns an array ref of one UPS item, as described for collect, or
# empty if apcupsd is not set up.
#
# Example...
#   my $upses = _apcupsd();
#   # [ { software => 'apcupsd', name => 'apcupsd', mode => 'standalone', driver => 'usb', ... } ]
sub _apcupsd {
	my $default = System::InvAndConf::Util::read_root('/etc/default/apcupsd') // '';
	return [] if $default =~ /^\s*ISCONFIGURED\s*=\s*["']?no\b/mi;

	my $text;
	foreach my $conf (@APCUPSD_CONFS) {
		$text = System::InvAndConf::Util::read_root($conf);
		last if defined($text);
	}
	return [] if !defined($text);

	# Its conf comes with the package, so it only counts if running or
	# started at boot. Under a root, the host's services say nothing of
	# it, so there, or if they can not be listed, the conf is enough.
	my $running = _running(@APCUPSD_PID_FILES);
	if ( !$running && $System::InvAndConf::Util::ROOT eq '' ) {
		my $enabled = eval { System::InvAndConf::Services->enabled };
		return [] if defined($enabled) && !grep { /\Aapcupsd(?:\.service)?\z/ } @{$enabled};
	}

	# Lines of a directive and its value, such as UPSTYPE usb.
	my %conf;
	foreach my $line ( split( /\n/, $text ) ) {
		next if $line !~ /\A\s*([A-Z]+)\s+(.*?)\s*\z/;
		$conf{$1} = $2;
	}

	my $type = $conf{UPSTYPE};
	my $mode = 'standalone';
	my $server;
	my $port = $conf{DEVICE};
	if ( defined($type) && lc($type) eq 'net' ) {
		$mode   = 'netclient';
		$server = $conf{DEVICE};
		$port   = undef;
		if ( defined($server) ) {
			$server =~ s/:[0-9]+\z//;
		}
	} elsif ( lc( $conf{NETSERVER} // '' ) eq 'on' ) {
		$mode = 'netserver';
	}

	my $shutdown = 1;
	if (   ( $conf{BATTERYLEVEL} // 5 ) == -1
		&& ( $conf{MINUTES} // 3 ) == -1
		&& ( $conf{TIMEOUT} // 0 ) == 0 )
	{
		$shutdown = 0;
	}

	return [
		{
			software    => 'apcupsd',
			name        => $conf{UPSNAME} // 'apcupsd',
			mode        => $mode,
			server      => $server,
			driver      => $type,
			port        => $port,
			description => undef,
			role        => undef,
			shutdown    => $shutdown,
			running     => $running,
		}
	];
} ## end sub _apcupsd

# _running
#
# Checks if a daemon is running, by the first of its pid files there and
# whether that pid can be signalled.
#
# Args...
#   - pid_files :: The pid files to look at, in order, such as
#     /run/apcupsd.pid.
#
# Returns 1 if the pid in the first pid file found is running, else 0.
#
# Example...
#   _running('/run/apcupsd.pid', '/var/run/apcupsd.pid');    # 1
sub _running {
	my @pid_files = @_;

	foreach my $pid_file (@pid_files) {
		my $pid = System::InvAndConf::Util::read_root($pid_file);
		next     if !defined($pid);
		return 0 if $pid !~ /\A([0-9]+)/;
		return 1 if kill( 0, $1 );
		# there, but run by another user
		return $OS_ERROR{EPERM} ? 1 : 0;
	}

	return 0;
} ## end sub _running

1;
