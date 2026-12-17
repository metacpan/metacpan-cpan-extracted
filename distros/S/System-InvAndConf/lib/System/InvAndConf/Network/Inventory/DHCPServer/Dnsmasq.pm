package System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                         qw(-no_match_vars);
use File::Basename                  qw(basename);
use JSON                            qw();
use System::InvAndConf::Util        qw();
use System::InvAndConf::Network::IP qw();

=head1 NAME

System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq - dnsmasq's DHCP scopes, reservations, and leases, libvirt's networks included

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The main config, the first found used, Linux, then FreeBSD's port.
our @CONF_FILES = ( '/etc/dnsmasq.conf', '/usr/local/etc/dnsmasq.conf' );

# Where the leases go if dhcp-leasefile does not say, Debian, RHEL, and
# FreeBSD, the first found used.
our @LEASE_FILES = ( '/var/lib/misc/dnsmasq.leases', '/var/lib/dnsmasq/dnsmasq.leases', '/var/db/dnsmasq.leases' );

# libvirt's dnsmasq dir, a NAME.conf per network and an INTERFACE.status
# of its leases.
our $LIBVIRT_DIR = '/var/lib/libvirt/dnsmasq';

# Debian passes dnsmasq the conf-dir set as CONFIG_DIR here via -7, so it
# is not in dnsmasq.conf.
our $DEBIAN_DEFAULTS = '/etc/default/dnsmasq';

# How deep conf-file and conf-dir may nest, so a loop of them ends.
our $MAX_INCLUDE_DEPTH = 10;

# The dhcp-option numbers and names kept, per family, to the scope field.
our %OPTION_FIELDS = (
	inet => {
		'3'                  => 'routers',
		'option:router'      => 'routers',
		'6'                  => 'dns_servers',
		'option:dns-server'  => 'dns_servers',
		'15'                 => 'domain',
		'option:domain-name' => 'domain',
	},
	inet6 => {
		'option6:23'            => 'dns_servers',
		'option6:dns-server'    => 'dns_servers',
		'option6:24'            => 'domain',
		'option6:domain-search' => 'domain',
	},
);

# Lease times as dnsmasq writes them, a number with a unit, to seconds.
our %TIME_UNITS = ( '' => 1, s => 1, m => 60, h => 3600, d => 86400, w => 604800 );

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq;

    my $found = System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq->collect;

=head1 DESCRIPTION

Reads dnsmasq's DHCP setup, the first config found in C<@CONF_FILES>
and each libvirt network's in C<$LIBVIRT_DIR>, following C<conf-file>,
C<conf-dir>, C<dhcp-hostsfile>, and C<dhcp-hostsdir>. For the main
config, the C<CONFIG_DIR> of Debian's C</etc/default/dnsmasq> is read
as a C<conf-dir> too, as Debian passes it to dnsmasq on the command
line. Each C<dhcp-range> is a scope, with the untagged C<dhcp-option>s
applied to it, and C<domain> too if an IPv4 range, and each C<dhcp-host>
with an address, MAC, or client ID a reservation. An option tagged with
the one tag a range sets is applied to that range too. Other tagged
options are left out, as which hosts get them depends on what tags they
match.

The main config's leases are in its C<dhcp-leasefile>, else the first
found of C<@LEASE_FILES>. A libvirt network's are in its bridge's
C<.status> file. A main config with no C<dhcp-range> or C<dhcp-host> is
only doing DNS, so gives nothing.

=head1 METHODS

=head2 collect

Returns a hash ref of C<scopes>, C<reservations>, and C<leases>, as in
L<System::InvAndConf::Network::Inventory::DHCPServer/collect>, each
empty if dnsmasq is not handing out addresses. Takes C<now>, as there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $now   = $opts{now} // time;
	my %found = ( scopes => [], reservations => [], leases => [] );

	# the main config, then each libvirt network
	my @instances;
	my ($main_file) = grep { -f System::InvAndConf::Util::root_path($_) } @CONF_FILES;
	push( @instances, { file => $main_file, managed_by => undef, name => undef } ) if defined($main_file);
	foreach my $file ( sort( glob( System::InvAndConf::Util::root_path($LIBVIRT_DIR) . '/*.conf' ) ) ) {
		( my $name = basename($file) ) =~ s/\.conf\z//;
		push( @instances, { file => $LIBVIRT_DIR . '/' . basename($file), managed_by => 'libvirt', name => $name } );
	}

	foreach my $instance (@instances) {
		my $settings
			= defined( $instance->{managed_by} )
			? conf_settings( $instance->{file}, 0 )
			: main_settings( $instance->{file} );
		next if !@{ $settings->{'dhcp-range'} // [] } && !@{ $settings->{'dhcp-host'} // [] };
		my $parsed = parse_settings( $settings, $instance->{file} );
		foreach my $scope ( @{ $parsed->{scopes} } ) {
			$scope->{managed_by} = $instance->{managed_by};
			$scope->{name}       = $instance->{name};
		}
		push( @{ $found{scopes} },       @{ $parsed->{scopes} } );
		push( @{ $found{reservations} }, @{ $parsed->{reservations} } );

		if ( defined( $instance->{managed_by} ) ) {
			my ($interface) = @{ $settings->{interface} // [] };
			next if !defined($interface);
			my $status = System::InvAndConf::Util::read_root( $LIBVIRT_DIR . '/' . $interface . '.status' );
			push( @{ $found{leases} }, @{ parse_libvirt_status( $status, $now ) } );
		} else {
			my ($lease_file) = @{ $settings->{'dhcp-leasefile'} // [] };
			if ( !defined($lease_file) ) {
				($lease_file) = grep { -f System::InvAndConf::Util::root_path($_) } @LEASE_FILES;
			}
			next if !defined($lease_file);
			push( @{ $found{leases} }, @{ parse_leases( System::InvAndConf::Util::read_root($lease_file), $now ) } );
		}
	} ## end foreach my $instance (@instances)

	return \%found;
} ## end sub collect

=head1 FUNCTIONS

=head2 conf_settings

Reads a dnsmasq config, and those it pulls in, into a hash ref of each
option name to an array ref of its values, in the order found. Bare
options, such as C<dhcp-authoritative>, have a value of C<''>.
C<conf-file> and C<conf-dir> are followed, C<conf-dir>'s C<*.ext> picks
and C<.ext> exclusions honoured, and the lines of C<dhcp-hostsfile>
files and C<dhcp-hostsdir> dirs added to C<dhcp-host>. Files are read
under C<$System::InvAndConf::Util::ROOT>.

- file :: The config's path.

- depth :: How many includes deep this is, 0 for the top.

    my $settings = conf_settings( '/etc/dnsmasq.conf', 0 );
    # { 'dhcp-range' => [ '192.0.2.100,192.0.2.200,12h' ], interface => [ 'eth1' ], ... }

=cut

sub conf_settings {
	my ( $file, $depth ) = @_;

	my %settings;
	my $text = System::InvAndConf::Util::read_root($file) // '';
	foreach my $line ( split( /\n/, $text ) ) {
		$line                        =~ s/\A\s+//;
		$line                        =~ s/\s+\z//;
		next if $line eq '' || $line =~ /\A#/;
		my ( $name, $value ) = split( /=/, $line, 2 );
		$value //= '';

		if ( $name eq 'conf-file' || $name eq 'conf-dir' ) {
			next if $depth >= $MAX_INCLUDE_DEPTH;
			my @included = $name eq 'conf-file' ? ($value) : _dir_files( split( /,/, $value ) );
			foreach my $included_file (@included) {
				my $included_settings = conf_settings( $included_file, $depth + 1 );
				foreach my $included_name ( keys( %{$included_settings} ) ) {
					push( @{ $settings{$included_name} }, @{ $included_settings->{$included_name} } );
				}
			}
		} elsif ( $name eq 'dhcp-hostsfile' || $name eq 'dhcp-hostsdir' ) {
			# each line is the value of a dhcp-host
			my @host_files = $name eq 'dhcp-hostsfile' ? ($value) : _dir_files($value);
			foreach my $host_file (@host_files) {
				foreach my $host_line ( split( /\n/, System::InvAndConf::Util::read_root($host_file) // '' ) ) {
					$host_line                                                                        =~ s/\A\s+//;
					$host_line                                                                        =~ s/\s+\z//;
					push( @{ $settings{'dhcp-host'} }, $host_line ) if $host_line ne '' && $host_line !~ /\A#/;
				}
			}
		} else {
			push( @{ $settings{$name} }, $value );
		}
	} ## end foreach my $line ( split( /\n/, $text ) )

	return \%settings;
} ## end sub conf_settings

=head2 main_settings

As L</conf_settings>, for the main config, adding the files of the
C<CONFIG_DIR> set in C<$DEBIAN_DEFAULTS>, as Debian passes that to
dnsmasq as a C<conf-dir>.

- file :: The main config's path.

    my $settings = main_settings('/etc/dnsmasq.conf');

=cut

sub main_settings {
	my ($file) = @_;

	my $settings = conf_settings( $file, 0 );
	my $defaults = System::InvAndConf::Util::read_root($DEBIAN_DEFAULTS) // '';
	return $settings if $defaults !~ /^[ \t]*CONFIG_DIR=["']?([^"'\s]+)/m;

	foreach my $dir_file ( _dir_files( split( /,/, $1 ) ) ) {
		my $dir_settings = conf_settings( $dir_file, 1 );
		foreach my $name ( keys( %{$dir_settings} ) ) {
			push( @{ $settings->{$name} }, @{ $dir_settings->{$name} } );
		}
	}

	return $settings;
} ## end sub main_settings

=head2 parse_settings

Builds the scopes and reservations from what L</conf_settings> gives.

- settings :: As from L</conf_settings>.

- source :: The config's path, for C<source>.

    my $parsed = parse_settings( $settings, '/etc/dnsmasq.conf' );
    # { scopes => [ ... ], reservations => [ ... ] }

=cut

sub parse_settings {
	my ( $settings, $source ) = @_;

	# the untagged options and domain, per family, and those tagged with a
	# single tag, per tag and family
	my %options = ( inet => {}, inet6 => {} );
	my %tagged;
	foreach my $option ( @{ $settings->{'dhcp-option'} // [] }, @{ $settings->{'dhcp-option-force'} // [] } ) {
		my @parts = split( /,/, $option );
		my @tags  = map { /\Atag:(.*)\z/ ? $1 : () } @parts;
		next if @tags > 1 || ( @tags && $tags[0] =~ /\A!/ );
		@parts = grep { !/\Atag:/ } @parts;
		my $into = @tags ? ( $tagged{ $tags[0] } //= { inet => {}, inet6 => {} } ) : \%options;
		@parts = grep { !/\A(?:set|encap|vi-encap|vendor):/ } @parts;
		my $code = shift(@parts) // '';
		foreach my $family (qw(inet inet6)) {
			my $field = $OPTION_FIELDS{$family}{$code};
			next if !defined($field) || !@parts;
			# IPv6 addresses are in brackets
			$into->{$family}{$field} = join( ',', map { ( my $part = $_ ) =~ s/\A\[|\]\z//g; $part } @parts );
		}
	} ## end foreach my $option ( @{ $settings->{'dhcp-option'...}})
	my ($domain) = split( /,/, ( @{ $settings->{domain} // [] } )[0] // '' );
	$options{inet}{domain} //= $domain if defined($domain) && $domain ne '';
	my @interfaces = map { split( /,/, $_ ) } @{ $settings->{interface} // [] };

	my %found = ( scopes => [], reservations => [] );
	foreach my $range ( @{ $settings->{'dhcp-range'} // [] } ) {
		my $scope = parse_range($range);
		next if !defined($scope);
		# the untagged options, then those for the tag the range sets
		my %family_options = %{ $options{ $scope->{family} } };
		my $tag_options    = defined( $scope->{tag} ) ? $tagged{ $scope->{tag} } : undef;
		%family_options = ( %family_options, %{ $tag_options->{ $scope->{family} } } ) if defined($tag_options);
		push(
			@{ $found{scopes} },
			{
				daemon         => 'dnsmasq',
				family         => $scope->{family},
				subnet         => $scope->{subnet},
				interface      => $scope->{interface} // ( @interfaces ? join( ',', @interfaces ) : undef ),
				ranges         => $scope->{range},
				routers        => $family_options{routers},
				dns_servers    => $family_options{dns_servers},
				domain         => $family_options{domain},
				lease_time     => $scope->{lease_time},
				max_lease_time => undef,
				failover       => undef,
				name           => undef,
				source         => $source,
				managed_by     => undef,
			}
		);
	} ## end foreach my $range ( @{ $settings->{'dhcp-range'...}})
	foreach my $host ( @{ $settings->{'dhcp-host'} // [] } ) {
		my $reservation = parse_host($host);
		next if !defined($reservation);
		push( @{ $found{reservations} }, { %{$reservation}, daemon => 'dnsmasq', scope => undef, source => $source } );
	}

	return \%found;
} ## end sub parse_settings

=head2 parse_range

Parses the value of a C<dhcp-range> into a hash ref of C<family>,
C<range>, as C<first-last>, or the first alone for a C<static> one,
C<subnet>, from an IPv4 netmask or IPv6 prefix length, else undef,
C<interface>, from C<constructor:>, else undef, C<tag>, the first tag it
sets via C<set:>, else undef, and C<lease_time> in seconds, undef if not
given or C<infinite>. Returns undef if it has no first address.

    parse_range('set:lan,192.0.2.100,192.0.2.200,255.255.255.0,12h');
    # { family => 'inet', range => '192.0.2.100-192.0.2.200', subnet => '192.0.2.0/24',
    #   interface => undef, tag => 'lan', lease_time => 43200 }

=cut

sub parse_range {
	my ($value) = @_;

	my %scope
		= ( family => undef, range => undef, subnet => undef, interface => undef, tag => undef, lease_time => undef );
	my ( @addresses, $netmask, $prefix_length );
	foreach my $part ( split( /,/, $value // '' ) ) {
		if ( $part =~ /\Aset:(.+)\z/ ) {
			$scope{tag} //= $1;
		} elsif ( $part =~ /\A(?:tag|interface|net):/ ) {
			next;
		} elsif ( $part =~ /\Aconstructor:(.+)\z/ ) {
			$scope{interface} = $1;
		} elsif ( $part =~ /\A[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\z/ ) {
			# after the range, an IPv4 address is its netmask, then broadcast
			if ( @addresses < 2 && !( @addresses == 1 && $part =~ /\A255\./ ) ) {
				push( @addresses, $part );
			} else {
				$netmask //= $part;
			}
		} elsif ( $part =~ /:/ && $part !~ /\A[a-z-]+:/ ) {
			push( @addresses, lc($part) ) if @addresses < 2;
		} elsif ( $part =~ /\A[0-9]+\z/ && @addresses && $addresses[0] =~ /:/ && !defined($prefix_length) ) {
			$prefix_length = $part;
		} elsif ( $part =~ /\A([0-9]+)([smhdw]?)\z/ ) {
			$scope{lease_time} = $1 * $TIME_UNITS{$2};
		}
	} ## end foreach my $part ( split( /,/, $value // '' ) )
	return undef if !@addresses;

	$scope{family} = $addresses[0] =~ /:/ ? 'inet6' : 'inet';
	$scope{range}  = join( '-', @addresses );
	# a constructor's addresses are only the host part, so no subnet
	if ( !defined( $scope{interface} ) ) {
		$scope{subnet}
			= System::InvAndConf::Network::IP::network_of( $addresses[0], $netmask // $prefix_length );
	}

	return \%scope;
} ## end sub parse_range

=head2 parse_host

Parses the value of a C<dhcp-host>, or a line of a hosts file, into a
hash ref of C<family>, C<name>, C<mac>, the first if several,
C<client_id>, from C<id:>, and C<ip>, an IPv6 one without its brackets,
each undef if not given, or returns undef if it has no address, MAC, or
client ID.

    parse_host('52:54:00:12:34:56,printer,192.0.2.5,infinite');
    # { family => 'inet', name => 'printer', mac => '52:54:00:12:34:56', client_id => undef, ip => '192.0.2.5' }

=cut

sub parse_host {
	my ($value) = @_;

	my %host = ( family => 'inet', name => undef, mac => undef, client_id => undef, ip => undef );
	foreach my $part ( split( /,/, $value // '' ) ) {
		if ( $part =~ /\A(?:[0-9a-f*]{1,2}[:-]){5}[0-9a-f*]{1,2}\z/i ) {
			$host{mac} //= lc($part);
		} elsif ( $part =~ /\Aid:(.+)\z/ ) {
			$host{client_id} = lc($1) if $1 ne '*';
		} elsif ( $part =~ /\A[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\z/ ) {
			$host{ip} = $part;
		} elsif ( $part =~ /\A\[([0-9a-f:.]+)\]\z/i ) {
			$host{ip}     = lc($1);
			$host{family} = 'inet6';
		} elsif ( $part =~ /\A(?:set|tag):/ || $part =~ /\A(?:[0-9]+[smhdw]?|infinite|ignore)\z/ ) {
			next;
		} else {
			$host{name} //= $part;
		}
	} ## end foreach my $part ( split( /,/, $value // '' ) )
	return undef if !defined( $host{ip} ) && !defined( $host{mac} ) && !defined( $host{client_id} );

	return \%host;
} ## end sub parse_host

=head2 parse_leases

Parses a dnsmasq lease file into lease items for those active at a time,
those not expired, 0 being never. Lines after the C<duid> line are
IPv6, with the IAID where IPv4 has the MAC.

- text :: The lease file.

- now :: The time, in seconds since the epoch.

    my $leases = parse_leases( "1793829600 52:54:00:12:34:56 192.0.2.50 printer 01:52:54:00:12:34:56\n", time );

=cut

sub parse_leases {
	my ( $text, $now ) = @_;

	my @leases;
	my $family = 'inet';
	foreach my $line ( split( /\n/, $text // '' ) ) {
		my @fields = split( ' ', $line );
		if ( ( $fields[0] // '' ) eq 'duid' ) {
			$family = 'inet6';
			next;
		}
		next if @fields < 4 || $fields[0] !~ /\A[0-9]+\z/;
		my ( $expiry, $mac_or_iaid, $ip, $hostname, $client_id ) = @fields;
		next if $expiry != 0 && $expiry <= $now;
		push(
			@leases,
			{
				daemon    => 'dnsmasq',
				family    => $family,
				ip        => lc($ip),
				mac       => $family eq 'inet'                        ? lc($mac_or_iaid) : undef,
				client_id => defined($client_id) && $client_id ne '*' ? lc($client_id)   : undef,
				hostname  => $hostname ne '*'                         ? $hostname        : undef,
				scope     => undef,
			}
		);
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@leases;
} ## end sub parse_leases

=head2 parse_libvirt_status

Parses a libvirt network's C<.status> file, a JSON array of leases, into
lease items for those active at a time. Bad JSON gives none.

- text :: The status file.

- now :: The time, in seconds since the epoch.

    my $leases = parse_libvirt_status( $json, time );

=cut

sub parse_libvirt_status {
	my ( $text, $now ) = @_;

	my $status = eval { JSON->new->decode( $text // '[]' ) };
	return [] if ref($status) ne 'ARRAY';

	my @leases;
	foreach my $entry ( grep { ref($_) eq 'HASH' && defined( $_->{'ip-address'} ) } @{$status} ) {
		my $expiry = $entry->{'expiry-time'} // 0;
		next if $expiry && $expiry <= $now;
		my $ip = lc( $entry->{'ip-address'} );
		push(
			@leases,
			{
				daemon    => 'dnsmasq',
				family    => $ip =~ /:/ ? 'inet6' : 'inet',
				ip        => $ip,
				mac       => defined( $entry->{'mac-address'} ) ? lc( $entry->{'mac-address'} ) : undef,
				client_id => defined( $entry->{'client-id'} )   ? lc( $entry->{'client-id'} )   : undef,
				hostname  => $entry->{hostname},
				scope     => undef,
			}
		);
	} ## end foreach my $entry ( grep { ref($_) eq 'HASH' &&...})

	return \@leases;
} ## end sub parse_libvirt_status

# _dir_files
#
# The files of a conf-dir or dhcp-hostsdir dir, as dnsmasq picks them,
# sorted. Those starting with a dot or ending in ~ are skipped.
#
# Args...
#   - dir :: The dir, as on a live host.
#   - filters :: Optional, *.ext to only take files ending in .ext, or
#     .ext to leave those out, as after conf-dir's commas.
#
# Returns the files' paths, as on a live host.
#
# Example...
#   _dir_files( '/etc/dnsmasq.d', '*.conf' );    # ( '/etc/dnsmasq.d/lan.conf' )
sub _dir_files {
	my ( $dir, @filters ) = @_;

	return () if !defined($dir) || $dir eq '';
	$dir =~ s{/+\z}{};
	my @wanted   = map  { substr( $_, 1 ) } grep { /\A\*/ } @filters;
	my @excluded = grep { !/\A\*/ } @filters;

	my @files;
	foreach my $path ( sort( glob( System::InvAndConf::Util::root_path($dir) . '/*' ) ) ) {
		my $name = basename($path);
		next if !-f $path || $name =~ /\A\.|~\z/;
		next if @wanted && !grep { substr( $name, -length($_) ) eq $_ } @wanted;
		next if grep             { substr( $name, -length($_) ) eq $_ } @excluded;
		push( @files, $dir . '/' . $name );
	}

	return @files;
} ## end sub _dir_files

1;
