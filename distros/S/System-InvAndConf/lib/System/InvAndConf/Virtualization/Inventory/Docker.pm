package System::InvAndConf::Virtualization::Inventory::Docker;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use List::Util                      qw(first);
use System::InvAndConf::Util        qw();
use System::InvAndConf::Network::IP qw();
use System::InvAndConf::OSRelease   qw();

=head1 NAME

System::InvAndConf::Virtualization::Inventory::Docker - Docker and Podman containers

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Virtualization::Inventory::Docker;

    my $oslvms = System::InvAndConf::Virtualization::Inventory::Docker::oslvms('podman');

=head1 DESCRIPTION

Docker and Podman are found the same way on Linux and FreeBSD, where
Podman runs too, for L<System::InvAndConf::Virtualization::Inventory::OSLVMs>.

Only root's Podman containers are seen, not rootless ones of other
users.

=head1 FUNCTIONS

=head2 oslvms

Returns an array ref of OSLVM items for Docker or Podman containers,
running or not, via C<ps -a> then C<inspect>, with image digests from
C<image inspect>. Empty if it is not installed, or for Docker, if its
socket is not there. Dies if it is there but fails.

- kind :: C<docker> or C<podman>.

    my $oslvms = oslvms('docker');

=cut

sub oslvms {
	my ($kind) = @_;

	return [] if !defined( System::InvAndConf::Util::find_in_path($kind) );
	if ( $kind eq 'docker' ) {
		my @docker_sockets = ( '/var/run/docker.sock', '/run/docker.sock' );
		my $socket_found   = first { -S System::InvAndConf::Util::root_path($_) } @docker_sockets;
		return [] if !defined($socket_found);
	}

	my $ps_output = System::InvAndConf::Util::run_command( $kind, 'ps', '-a', '-q', '--no-trunc' );
	die( $kind . ' ps failed' . "\n" ) if !defined($ps_output);
	my @container_ids = grep { $_ ne '' } split( /\s+/, $ps_output );
	return [] if !@container_ids;

	my $inspect = System::InvAndConf::Util::run_command( $kind, 'inspect', '--type', 'container', @container_ids );
	die( $kind . ' inspect failed' . "\n" ) if !defined($inspect);
	my $containers = JSON->new->decode($inspect);
	die( $kind . ' inspect did not return an array' . "\n" ) if ref($containers) ne 'ARRAY';

	# The repo digest is what people look up, not the local image ID. A
	# image built locally has none.
	my %image_ids;
	foreach my $container ( @{$containers} ) {
		next if ref($container) ne 'HASH';
		next if !defined( $container->{Image} );
		$image_ids{ $container->{Image} } = 1;
	}
	my %digests;
	if (%image_ids) {
		my $images = System::InvAndConf::Util::run_command( $kind, 'image', 'inspect', sort( keys(%image_ids) ) );
		my $decoded;
		if ( defined($images) ) {
			$decoded = eval { JSON->new->decode($images) };
		}
		my @decoded_images;
		if ( ref($decoded) eq 'ARRAY' ) {
			@decoded_images = @{$decoded};
		}
		foreach my $image (@decoded_images) {
			next if ref($image) ne 'HASH';
			next if !defined( $image->{Id} );
			next if ref( $image->{RepoDigests} ) ne 'ARRAY';
			# A repo digest looks like "nginx@sha256:9f8e...".
			my $repo_digest = $image->{RepoDigests}[0] // '';
			if ( $repo_digest =~ /\@(\S+)\z/ ) {
				my $digest = $1;
				$digests{ $image->{Id} } = $digest;
			}
		} ## end foreach my $image (@decoded_images)
	} ## end if (%image_ids)

	return inspect_oslvms( $kind, $containers, \%digests );
} ## end sub oslvms

=head2 inspect_oslvms

Turns C<docker inspect> or C<podman inspect> output into OSLVM items.
The OS release of a running container is read from its root via
C</proc/$pid/root>.

- kind :: C<docker> or C<podman>.

- containers :: The decoded array ref from inspect.

- digests :: Optional hash ref of image IDs to repo digests, such as
C<sha256:...>. Podman's own C<ImageDigest> wins.

C<managed_by> is C<compose:$project> for containers from Docker Compose
or podman-compose.

    my $oslvms = inspect_oslvms( 'docker', $containers, { 'sha256:1a2b...' => 'sha256:9f8e...' } );
    # [ { name => 'web', kind => 'docker', runtime_id => '4f1c...', image => 'nginx:1.27', running => 1, ... } ]

=cut

sub inspect_oslvms {
	my ( $kind, $containers, $digests ) = @_;

	$digests //= {};
	my @oslvms;
	foreach my $container ( @{$containers} ) {
		next if ref($container) ne 'HASH';
		my $config = {};
		if ( ref( $container->{Config} ) eq 'HASH' ) {
			$config = $container->{Config};
		}
		my $state = {};
		if ( ref( $container->{State} ) eq 'HASH' ) {
			$state = $container->{State};
		}
		my $network = {};
		if ( ref( $container->{NetworkSettings} ) eq 'HASH' ) {
			$network = $container->{NetworkSettings};
		}
		my $labels = {};
		if ( ref( $config->{Labels} ) eq 'HASH' ) {
			$labels = $config->{Labels};
		}
		my @networks = ($network);
		if ( ref( $network->{Networks} ) eq 'HASH' ) {
			push( @networks, values( %{ $network->{Networks} } ) );
		}

		my %addresses;
		foreach my $settings (@networks) {
			next if ref($settings) ne 'HASH';
			foreach my $address ( $settings->{IPAddress}, $settings->{GlobalIPv6Address} ) {
				my $item = System::InvAndConf::Network::IP::address_item( undef, $address );
				$addresses{ $item->{address} } = 1 if defined($item);
			}
		}

		my $project = $labels->{'com.docker.compose.project'} // $labels->{'io.podman.compose.project'};
		my $name    = $container->{Name}                      // '';
		$name =~ s/\A\///;
		my $running = 0;
		if ( $state->{Running} ) {
			$running = 1;
		}
		my $merged;
		if (   ref( $container->{GraphDriver} ) eq 'HASH'
			&& ref( $container->{GraphDriver}{Data} ) eq 'HASH' )
		{
			$merged = $container->{GraphDriver}{Data}{MergedDir};
		}
		# Podman gives the digest itself, Docker needs it looked up by image ID.
		my $image_digest;
		if ( defined( $container->{ImageDigest} ) ) {
			$image_digest = $container->{ImageDigest};
		} else {
			my $image_id = $container->{Image} // '';
			$image_digest = $digests->{$image_id};
		}
		my %oslvm = (
			name         => $name,
			kind         => $kind,
			runtime_id   => $container->{Id},
			hostname     => $config->{Hostname},
			path         => $merged,
			os_release   => undef,
			image        => $config->{Image} // $container->{ImageName},
			image_digest => $image_digest,
			ip_addresses => join( ',', sort( keys(%addresses) ) ),
			managed_by   => undef,
			running      => $running,
			raw          => { image_id => $container->{Image} },
		);
		if ($running) {
			$oslvm{os_release} = System::InvAndConf::OSRelease::pid_os_release( $state->{Pid} );
		}
		if ( defined($project) ) {
			$oslvm{managed_by} = 'compose:' . $project;
		}
		push( @oslvms, \%oslvm );
	} ## end foreach my $container ( @{$containers} )

	return \@oslvms;
} ## end sub inspect_oslvms

1;
