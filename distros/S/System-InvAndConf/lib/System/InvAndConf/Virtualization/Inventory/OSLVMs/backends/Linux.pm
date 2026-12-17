package System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                               qw(-no_match_vars);
use System::InvAndConf::Area                              qw();
use System::InvAndConf::Util                              qw();
use System::InvAndConf::Network::IP                       qw();
use System::InvAndConf::OSRelease                         qw();
use System::InvAndConf::Virtualization::Inventory::Docker qw();
use System::InvAndConf::Virtualization::Inventory::Incus  qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::OSLVMs::backends::Linux - Linux containers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

- docker, podman :: See L<System::InvAndConf::Virtualization::Inventory::Docker>.

- lxc :: C<lxc-ls -1> and C<lxc-info>.

- incus, lxd :: The containers from C<incus list --format json> or
C<lxc list --format json>, see L<System::InvAndConf::Virtualization::Inventory::Incus>, the OS
release from the image's metadata. Their VMs are left to
L<System::InvAndConf::Virtualization::Inventory::VirtualMachines>.

- nspawn :: C<machinectl list>, for running machines whose service is
systemd-nspawn.

=head1 METHODS

=head2 collect

Returns a hash ref of C<oslvms>, the OSLVM items, C<oslvms_unread>, the
kinds whose tool is there but failed, and C<oslvms_unread_errors>, those
kinds to why, see L<System::InvAndConf::Area/read_sources>.

=cut

sub collect {
	my ($class) = @_;

	return System::InvAndConf::Area::read_sources(
		'oslvms',
		[
			[ docker => sub { System::InvAndConf::Virtualization::Inventory::Docker::oslvms('docker') } ],
			[ podman => sub { System::InvAndConf::Virtualization::Inventory::Docker::oslvms('podman') } ],
			[ lxc    => sub { $class->lxc } ],
			[ incus  => sub { $class->incus('incus') } ],
			[ lxd    => sub { $class->incus('lxd') } ],
			[ nspawn => sub { $class->nspawn } ],
		]
	);
} ## end sub collect

=head2 lxc

Returns an array ref of OSLVM items for LXC containers, via C<lxc-ls -1>
and C<lxc-info>, with the root under C<lxc-config lxc.lxcpath>. Empty if
C<lxc-ls> is not installed.

=cut

sub lxc {
	return [] if !defined( System::InvAndConf::Util::find_in_path('lxc-ls') );

	my $names = System::InvAndConf::Util::run_command( 'lxc-ls', '-1' );
	die( 'lxc-ls failed' . "\n" ) if !defined($names);
	my $lxc_path = System::InvAndConf::Util::run_command( 'lxc-config', 'lxc.lxcpath' ) // '';
	$lxc_path =~ s/\s+\z//;

	my @oslvms;
	foreach my $name ( grep { $_ ne '' } split( /\s+/, $names ) ) {
		my $info    = parse_lxc_info( System::InvAndConf::Util::run_command( 'lxc-info', '-n', $name ) );
		my $running = 0;
		if ( ( $info->{state} // '' ) eq 'RUNNING' ) {
			$running = 1;
		}
		my %oslvm = (
			name         => $name,
			kind         => 'lxc',
			hostname     => $name,
			path         => undef,
			os_release   => undef,
			ip_addresses => join( ',', @{ $info->{ip_addresses} } ),
			running      => $running,
			pid          => undef,
		);
		if ( $lxc_path ne '' ) {
			$oslvm{path} = $lxc_path . '/' . $name . '/rootfs';
		}
		if ($running) {
			$oslvm{os_release} = System::InvAndConf::OSRelease::pid_os_release( $info->{pid} );
			$oslvm{pid}        = $info->{pid};
		}
		push( @oslvms, \%oslvm );
	} ## end foreach my $name ( grep { $_ ne '' } split( /\s+/...))

	return \@oslvms;
} ## end sub lxc

=head2 parse_lxc_info

Parses C<lxc-info -n $name> output into a hash ref with C<state>, such
as C<RUNNING>, C<pid>, and C<ip_addresses>, a sorted array ref.

    parse_lxc_info("Name: web\nState: RUNNING\nPID: 1234\nIP: 10.0.3.5\n");
    # { state => 'RUNNING', pid => 1234, ip_addresses => ['10.0.3.5'] }

=cut

sub parse_lxc_info {
	my ($text) = @_;

	my %info = ( ip_addresses => [] );
	my %addresses;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A([A-Za-z ]+):\s*(\S.*?)\s*\z/;
		my $key   = lc($1);
		my $value = $2;
		$info{state} = $value if $key eq 'state';
		if ( $key eq 'pid' && $value =~ /\A[0-9]+\z/ ) {
			$info{pid} = $value;
		}
		if ( $key eq 'ip' ) {
			my $item = System::InvAndConf::Network::IP::address_item( undef, $value );
			$addresses{ $item->{address} } = 1 if defined($item);
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )
	$info{ip_addresses} = [ sort( keys(%addresses) ) ];

	return \%info;
} ## end sub parse_lxc_info

=head2 incus

Returns an array ref of OSLVM items for the containers of Incus or LXD,
taking C<incus> or C<lxd>, via L<System::InvAndConf::Virtualization::Inventory::Incus/list> and
L</parse_incus_containers>. Empty if it is not installed or its socket
is not there.

=cut

sub incus {
	my ( $class, $kind ) = @_;

	my $instances = System::InvAndConf::Virtualization::Inventory::Incus::list($kind);
	return [] if !defined($instances);

	return parse_incus_containers( $kind, $instances );
}

=head2 parse_incus_containers

Turns the instances from Incus or LXD, as from
L<System::InvAndConf::Virtualization::Inventory::Incus/list>, into OSLVM items, for those of
C<type> C<container> only. Those without a type are containers too, as
LXD before 4.0 had no VMs and gave none. VMs, and any other type, are
left out.

The OS release comes from the image's C<image.os> and C<image.release>,
so it does not change when the container is stopped.

    my $oslvms = parse_incus_containers( 'incus', $instances );
    # [ { name => 'web', kind => 'incus', os_release => 'Debian bookworm', running => 1, ... } ]

=cut

sub parse_incus_containers {
	my ( $kind, $instances ) = @_;

	my @oslvms;
	foreach my $instance ( @{$instances} ) {
		next if ref($instance) ne 'HASH';
		next if !defined( $instance->{name} );
		# LXD before 4.0 gave no type, as it only had containers.
		my $type = $instance->{type} // '';
		if ( $type ne 'container' && $type ne '' ) {
			next;
		}
		my $config = $instance->{config};
		if ( ref( $instance->{expanded_config} ) eq 'HASH' ) {
			$config = $instance->{expanded_config};
		}
		my $state = {};
		if ( ref( $instance->{state} ) eq 'HASH' ) {
			$state = $instance->{state};
		}
		my $running = 0;
		if ( ( $instance->{status} // '' ) eq 'Running' ) {
			$running = 1;
		}
		$config = {} if ref($config) ne 'HASH';
		my %addresses;
		my $networks = {};
		if ( ref( $state->{network} ) eq 'HASH' ) {
			$networks = $state->{network};
		}

		foreach my $interface ( sort( keys( %{$networks} ) ) ) {
			next if $interface eq 'lo';
			next if ref( $networks->{$interface}{addresses} ) ne 'ARRAY';
			foreach my $address ( @{ $networks->{$interface}{addresses} } ) {
				next if ref($address) ne 'HASH';
				my $scope = $address->{scope} // 'global';
				next if $scope ne 'global';
				my $item = System::InvAndConf::Network::IP::address_item( $interface, $address->{address} );
				$addresses{ $item->{address} } = 1 if defined($item);
			}
		} ## end foreach my $interface ( sort( keys( %{$networks...})))

		my @release     = grep { defined($_) && $_ ne '' } ( $config->{'image.os'}, $config->{'image.release'} );
		my $fingerprint = $config->{'volatile.base_image'};
		my %oslvm       = (
			name         => $instance->{name},
			kind         => $kind,
			hostname     => $instance->{name},
			os_release   => undef,
			image        => $config->{'image.description'},
			image_digest => undef,
			ip_addresses => join( ',', sort( keys(%addresses) ) ),
			running      => $running,
			pid          => undef,
		);
		if (@release) {
			$oslvm{os_release} = join( ' ', @release );
		}
		if ( defined($fingerprint) ) {
			$oslvm{image_digest} = 'sha256:' . $fingerprint;
		}
		if ($running) {
			$oslvm{pid} = $state->{pid};
		}
		push( @oslvms, \%oslvm );
	} ## end foreach my $instance ( @{$instances} )

	return \@oslvms;
} ## end sub parse_incus_containers

=head2 nspawn

Returns an array ref of OSLVM items for running systemd-nspawn machines,
via C<machinectl list> and the root of each machine's leader process.
Empty if machinectl is not installed or systemd-machined is not
running.

=cut

sub nspawn {
	return [] if !defined( System::InvAndConf::Util::find_in_path('machinectl') );
	return [] if !-d System::InvAndConf::Util::root_path('/run/systemd/machines');

	my $output = System::InvAndConf::Util::run_command( 'machinectl', 'list', '--no-legend', '--no-pager' );
	die( 'machinectl list failed' . "\n" ) if !defined($output);

	my @oslvms;
	foreach my $machine ( @{ parse_machinectl_list($output) } ) {
		next if $machine->{class} ne 'container';
		next if $machine->{service} ne 'systemd-nspawn';
		my $leader
			= System::InvAndConf::Util::run_command( 'machinectl', 'show', $machine->{name}, '-p', 'Leader',
				'--value' );
		$leader =~ s/\s+\z// if defined($leader);
		my $path  = '/var/lib/machines/' . $machine->{name};
		my %oslvm = (
			name       => $machine->{name},
			kind       => 'nspawn',
			hostname   => $machine->{name},
			path       => undef,
			os_release => System::InvAndConf::OSRelease::pid_os_release($leader),
			running    => 1,
			pid        => $leader,
		);
		if ( -d System::InvAndConf::Util::root_path($path) ) {
			$oslvm{path} = $path;
		}
		push( @oslvms, \%oslvm );
	} ## end foreach my $machine ( @{ parse_machinectl_list(...)})

	return \@oslvms;
} ## end sub nspawn

=head2 parse_machinectl_list

Parses C<machinectl list --no-legend> output into an array ref of hash
refs with C<name>, C<class>, and C<service>.

    parse_machinectl_list("web container systemd-nspawn debian 12 10.0.0.5\n");
    # [ { name => 'web', class => 'container', service => 'systemd-nspawn' } ]

=cut

sub parse_machinectl_list {
	my ($text) = @_;

	my @machines;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		# Fields are machine, class, service, os, version, addresses.
		my @fields  = split( ' ', $line );
		my $name    = $fields[0];
		my $class   = $fields[1];
		my $service = $fields[2];
		next if !defined($service);
		push( @machines, { name => $name, class => $class, service => $service } );
	}

	return \@machines;
} ## end sub parse_machinectl_list

1;
