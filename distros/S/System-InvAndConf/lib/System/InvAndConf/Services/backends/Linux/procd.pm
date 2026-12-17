package System::InvAndConf::Services::backends::Linux::procd;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Services::backends::Linux';
use JSON;
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Services::backends::Linux::procd - services under OpenWrt's procd

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the init scripts are.
our $INIT_DIR = '/etc/init.d';

# Where the start links of enabled init scripts are.
our $RC_DIR = '/etc/rc.d';

=head1 DESCRIPTION

OpenWrt's procd. The services are the init scripts in C</etc/init.d>.
One is enabled if it has a start link in C</etc/rc.d>, such as
C<S19dnsmasq>, which is what C</etc/init.d/NAME enabled> checks. One is
running if C<ubus call service list> has a running instance of it.
Scripts procd does not supervise, such as C<boot> or C<sysctl>, which
run once and exit, are never running.

Services can be listed but not yet changed, so
L<System::InvAndConf::Services::backends::Linux/can_manage> is 0.
There are no targets but the host.

See L<System::InvAndConf::Services::backends::Linux> for what each method is for.

=head1 METHODS

=head2 list

Lists the scripts in C</etc/init.d>, with enabled from C</etc/rc.d> and
running and C<pid> from C<ubus call service list>, the pid being that
of the first running instance. Returns undef if C</etc/init.d> can not
be read.

=cut

sub list {
	my ( $class, $target ) = @_;

	my $names = script_names($INIT_DIR);
	return undef if !defined($names);
	my $enabled   = enabled_names($RC_DIR);
	my $instances = parse_service_list( System::InvAndConf::Util::run_command( 'ubus', 'call', 'service', 'list' ) );

	my @services;
	foreach my $name ( @{$names} ) {
		my %service = (
			name            => $name,
			enabled         => 0,
			default_enabled => undef,
			running         => undef,
			description     => undef,
			pid             => undef,
			rcvar           => undef,
		);
		if ( $enabled->{$name} ) {
			$service{enabled} = 1;
		}
		if ( defined($instances) ) {
			$service{running} = 0;
			if ( defined( $instances->{$name} ) ) {
				$service{running} = 1;
				$service{pid}     = $instances->{$name};
			}
		}
		push( @services, \%service );
	} ## end foreach my $name ( @{$names} )

	return \@services;
} ## end sub list

=head2 enabled

The scripts with a start link in C</etc/rc.d>, sorted.

=cut

sub enabled {
	my $enabled = enabled_names($RC_DIR);

	return [ sort( keys( %{$enabled} ) ) ];
}

=head2 running

The services with a running instance in C<ubus call service list>,
sorted, or undef if ubus fails.

=cut

sub running {
	my $instances = parse_service_list( System::InvAndConf::Util::run_command( 'ubus', 'call', 'service', 'list' ) );
	return undef if !defined($instances);

	return [ sort( keys( %{$instances} ) ) ];
}

=head2 status

Checks each name against C</etc/init.d>, C</etc/rc.d>, and
C<ubus call service list>. Each is undef if ubus fails.

=cut

sub status {
	my ( $class, $target, $names ) = @_;

	my $enabled   = enabled_names($RC_DIR);
	my $instances = parse_service_list( System::InvAndConf::Util::run_command( 'ubus', 'call', 'service', 'list' ) );

	my %status;
	foreach my $name ( @{$names} ) {
		if ( !defined($instances) ) {
			$status{$name} = undef;
			next;
		}
		my %service_status = (
			exists  => 0,
			enabled => 0,
			running => 0,
			masked  => 0,
		);
		if ( -f $INIT_DIR . '/' . $name ) {
			$service_status{exists} = 1;
		}
		if ( $enabled->{$name} ) {
			$service_status{enabled} = 1;
		}
		if ( defined( $instances->{$name} ) ) {
			$service_status{running} = 1;
		}
		$status{$name} = \%service_status;
	} ## end foreach my $name ( @{$names} )

	return \%status;
} ## end sub status

=head1 FUNCTIONS

=head2 script_names

Returns an array ref of the names of the files in a dir, sorted, leaving
out those starting with C<.>, or undef if it can not be read.

    script_names('/etc/init.d');    # [ 'boot', 'cron', 'dnsmasq', ... ]

=cut

sub script_names {
	my ($dir) = @_;

	my $dir_handle;
	return undef if !opendir( $dir_handle, $dir );
	my @names;
	foreach my $entry ( readdir($dir_handle) ) {
		next if $entry =~ /\A\./;
		next if !-f $dir . '/' . $entry;
		push( @names, $entry );
	}
	closedir($dir_handle);

	return [ sort(@names) ];
} ## end sub script_names

=head2 enabled_names

Returns a hash ref of the names of the scripts with a start link in a
dir, such as C<S19dnsmasq>, to 1. Empty if it can not be read.

    enabled_names('/etc/rc.d');    # { dnsmasq => 1, dropbear => 1, ... }

=cut

sub enabled_names {
	my ($dir) = @_;

	my %enabled;
	my $dir_handle;
	return \%enabled if !opendir( $dir_handle, $dir );
	foreach my $entry ( readdir($dir_handle) ) {
		next if $entry !~ /\AS[0-9]+(.+)\z/;
		$enabled{$1} = 1;
	}
	closedir($dir_handle);

	return \%enabled;
} ## end sub enabled_names

=head2 parse_service_list

Parses the JSON from C<ubus call service list>, a hash of service names
to their C<instances>. Returns a hash ref of the names with a running
instance to the pid of the first, by instance name, or undef if given
undef or it is not a JSON object.

    parse_service_list('{"dnsmasq":{"instances":{"cfg01411c":{"running":true,"pid":2962}}},"log":{"instances":{}}}');
    # { dnsmasq => 2962 }

=cut

sub parse_service_list {
	my ($output) = @_;

	return undef if !defined($output);
	my $services = eval { JSON->new->decode($output) };
	return undef if ref($services) ne 'HASH';

	my %running;
	foreach my $name ( sort( keys( %{$services} ) ) ) {
		my $instances = $services->{$name}{instances};
		next if ref($instances) ne 'HASH';
		foreach my $instance_name ( sort( keys( %{$instances} ) ) ) {
			my $instance = $instances->{$instance_name};
			next if ref($instance) ne 'HASH';
			next if !$instance->{running};
			$running{$name} = $instance->{pid};
			last;
		}
	} ## end foreach my $name ( sort( keys( %{$services} ) ) )

	return \%running;
} ## end sub parse_service_list

1;
