package System::InvAndConf::Network::Inventory::DHCPServer::Kea;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Network::Inventory::DHCPServer::Kea - Kea's scopes, reservations, and leases

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The config dirs, Linux, then FreeBSD's port.
our @CONF_DIRS = ( '/etc/kea', '/usr/local/etc/kea' );

# Per family, the config file name, its top key, the subnet key, and
# where memfile leases go if the config does not say, Linux, then FreeBSD.
our %FAMILY = (
	inet => {
		file        => 'kea-dhcp4.conf',
		top         => 'Dhcp4',
		subnets     => 'subnet4',
		lease_files => [ '/var/lib/kea/kea-leases4.csv', '/var/db/kea/kea-leases4.csv' ],
	},
	inet6 => {
		file        => 'kea-dhcp6.conf',
		top         => 'Dhcp6',
		subnets     => 'subnet6',
		lease_files => [ '/var/lib/kea/kea-leases6.csv', '/var/db/kea/kea-leases6.csv' ],
	},
);

# The option-data names kept, to the scope field.
our %OPTION_FIELDS = (
	'routers'             => 'routers',
	'domain-name-servers' => 'dns_servers',
	'domain-name'         => 'domain',
	'dns-servers'         => 'dns_servers',
	'domain-search'       => 'domain',
);

# How deep <?include?> may nest, so a loop of them ends.
our $MAX_INCLUDE_DEPTH = 10;

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::DHCPServer::Kea;

    my $found = System::InvAndConf::Network::Inventory::DHCPServer::Kea->collect;

=head1 DESCRIPTION

Reads C<kea-dhcp4.conf> and C<kea-dhcp6.conf> from the first of
C<@CONF_DIRS> that has them, JSON with C<//>, C<#>, and C</* */>
comments and C<< <?include "file"?> >>. C<valid-lifetime>,
C<max-valid-lifetime>, and C<option-data> are inherited from the global
level through C<shared-networks> into each subnet. The failover peers are
the other servers of the C<high-availability> hook's C<peers>, by URL.
Only those fields are kept, so the database passwords and control agent
auth Kea's config may hold go no further.

Leases are read from a memfile C<lease-database>, its C<name>, else the
default in C<%FAMILY>, along with the C<.completed>, C<.1>, and C<.2>
files its lease file cleanup leaves, older first so the newest entry of
each address wins. Leases in MySQL or PostgreSQL are not read. An IPv6
lease is only kept for an address, not a delegated prefix.

=head1 METHODS

=head2 collect

Returns a hash ref of C<scopes>, C<reservations>, and C<leases>, as in
L<System::InvAndConf::Network::Inventory::DHCPServer/collect>, each
empty if Kea is not set up. Takes C<now>, as there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %found = ( scopes => [], reservations => [], leases => [] );
	foreach my $family (qw(inet inet6)) {
		my ($conf_file) = grep { -f System::InvAndConf::Util::root_path($_) }
			map { $_ . '/' . $FAMILY{$family}{file} } @CONF_DIRS;
		next if !defined($conf_file);

		my $config = eval { decode_conf( System::InvAndConf::Util::read_root($conf_file), 0 ) };
		my $top    = ref($config) eq 'HASH' ? $config->{ $FAMILY{$family}{top} } : undef;
		next if ref($top) ne 'HASH';
		my $parsed = parse_config( $family, $top, $conf_file );
		push( @{ $found{scopes} },       @{ $parsed->{scopes} } );
		push( @{ $found{reservations} }, @{ $parsed->{reservations} } );

		my $database = ref( $top->{'lease-database'} ) eq 'HASH' ? $top->{'lease-database'} : {};
		next if ( $database->{type} // 'memfile' ) ne 'memfile';
		my $lease_file = $database->{name};
		if ( !defined($lease_file) ) {
			($lease_file) = grep { -f System::InvAndConf::Util::root_path($_) } @{ $FAMILY{$family}{lease_files} };
		}
		next if !defined($lease_file);
		my $text = join( '',
			map { System::InvAndConf::Util::read_root($_) // '' }
			map { $lease_file . $_ } ( '.completed', '.2', '.1', '' ) );
		push( @{ $found{leases} }, @{ parse_leases( $family, $text, $opts{now} // time ) } );
	} ## end foreach my $family (qw(inet inet6))

	return \%found;
} ## end sub collect

=head1 FUNCTIONS

=head2 decode_conf

Decodes Kea's config, its comments removed and includes filled in, read
under C<$System::InvAndConf::Util::ROOT>, unless C<depth> has reached
C<$MAX_INCLUDE_DEPTH>. Dies if it is not valid JSON.

- text :: The config.

- depth :: How many includes deep this is, 0 for the top.

    my $config = decode_conf( $text, 0 );    # { Dhcp4 => { ... } }

=cut

sub decode_conf {
	my ( $text, $depth ) = @_;

	return JSON->new->relaxed->decode( _uncomment( $text, $depth ) );
}

=head2 parse_config

Builds the scopes and reservations of a decoded C<Dhcp4> or C<Dhcp6>.

- family :: C<inet> or C<inet6>.

- top :: The hash ref under C<Dhcp4> or C<Dhcp6>.

- source :: The config's path, for C<source>.

    my $parsed = parse_config( 'inet', $config->{Dhcp4}, '/etc/kea/kea-dhcp4.conf' );
    # { scopes => [ ... ], reservations => [ ... ] }

=cut

sub parse_config {
	my ( $family, $top, $source ) = @_;

	my %found  = ( scopes => [], reservations => [] );
	my $global = _settings( $top, {} );
	my @interfaces
		= grep { defined($_) && !ref($_) } @{ _array( ( $top->{'interfaces-config'} // {} )->{interfaces} ) };
	$global->{interface} = @interfaces ? join( ',', @interfaces ) : undef;
	$global->{failover}  = _ha_peers( $top->{'hooks-libraries'} );

	# subnets at the top, then those of each shared network, with its name
	my @subnets = map { [ $_, $global, undef ] } @{ _array( $top->{ $FAMILY{$family}{subnets} } ) };
	foreach my $shared_network ( @{ _array( $top->{'shared-networks'} ) } ) {
		next if ref($shared_network) ne 'HASH';
		my $shared_settings = _settings( $shared_network, $global );
		$shared_settings->{interface} = $shared_network->{interface} // $global->{interface};
		push( @subnets,
			map { [ $_, $shared_settings, $shared_network->{name} ] }
				@{ _array( $shared_network->{ $FAMILY{$family}{subnets} } ) } );
	}

	foreach my $entry (@subnets) {
		my ( $subnet, $inherited, $shared_name ) = @{$entry};
		next if ref($subnet) ne 'HASH';
		my $settings = _settings( $subnet, $inherited );
		my @ranges   = map {
			( my $range = $_->{pool} // '' ) =~ s/\s*-\s*/-/;
			$range ne '' ? $range : ()
		} grep { ref($_) eq 'HASH' } @{ _array( $subnet->{pools} ) };
		push(
			@{ $found{scopes} },
			{
				daemon         => 'kea',
				family         => $family,
				subnet         => lc( $subnet->{subnet} // '' ) || undef,
				interface      => $subnet->{interface} // $inherited->{interface},
				ranges         => @ranges ? join( ',', @ranges ) : undef,
				routers        => $settings->{routers},
				dns_servers    => $settings->{dns_servers},
				domain         => $settings->{domain},
				lease_time     => $settings->{lease_time},
				max_lease_time => $settings->{max_lease_time},
				failover       => $global->{failover},
				name           => $shared_name,
				source         => $source,
				managed_by     => undef,
			}
		);
		foreach my $host ( @{ _array( $subnet->{reservations} ) } ) {
			push( @{ $found{reservations} }, _reservation( $family, $host, $subnet->{subnet}, $source ) );
		}
	} ## end foreach my $entry (@subnets)

	# global reservations, the scope worked out from the address later
	foreach my $host ( @{ _array( $top->{reservations} ) } ) {
		push( @{ $found{reservations} }, _reservation( $family, $host, undef, $source ) );
	}

	return \%found;
} ## end sub parse_config

=head2 parse_leases

Parses memfile CSV leases, by their header, the last line of each
address winning, into lease items for those active at a time, state 0
and not expired. Several files may be joined, each starting with its
header.

- family :: C<inet> or C<inet6>.

- text :: The CSV.

- now :: The time, in seconds since the epoch.

    my $leases = parse_leases( 'inet', $csv, time );

=cut

sub parse_leases {
	my ( $family, $text, $now ) = @_;

	my %lease_of;
	my @header;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*\z/;
		my @values = split( /,/, $line, -1 );
		if ( $values[0] eq 'address' ) {
			@header = @values;
			next;
		}
		next if !@header;
		my %row;
		# Kea writes a comma in a field as &#x2c.
		@row{@header} = map { ( my $value = $_ ) =~ s/&#x2c/,/g; $value } @values;
		next if !defined( $row{address} ) || $row{address} eq '';
		# a delegated prefix, not an address
		next if $family eq 'inet6' && ( $row{lease_type} // '0' ) ne '0';
		my $active = ( $row{state} // '0' ) eq '0' && ( $row{expire} // 0 ) =~ /\A[0-9]+\z/ && $row{expire} > $now;
		# a later line of an address no longer active ends its lease
		if ( !$active ) {
			$lease_of{ lc( $row{address} ) } = undef;
			next;
		}
		$lease_of{ lc( $row{address} ) } = {
			daemon    => 'kea',
			family    => $family,
			ip        => lc( $row{address} ),
			mac       => _or_undef( lc( $row{hwaddr}    // '' ) ),
			client_id => _or_undef( lc( $row{client_id} // $row{duid} // '' ) ),
			hostname  => _or_undef( $row{hostname} ),
			scope     => undef,
		};
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return [ grep { defined($_) } map { $lease_of{$_} } sort( keys(%lease_of) ) ];
} ## end sub parse_leases

# _uncomment
#
# Removes Kea's comments and fills in its includes, leaving strings alone.
#
# Args...
#   - text :: The config.
#   - depth :: How many includes deep this is.
#
# Returns the JSON text.
#
# Example...
#   _uncomment( qq{{ "a": 1 // why\n}}, 0 );    # qq{{ "a": 1 \n}}
sub _uncomment {
	my ( $text, $depth ) = @_;

	my $json = '';
	# A string, kept as is, an include, a comment, or anything else.
	while ( ( $text // '' )
		=~ m{\G(?:("(?:[^"\\]|\\.)*")|<\?include\s+"([^"]*)"\s*\?>|//[^\n]*|\#[^\n]*|/\*.*?\*/|(.))}gcs )
	{
		if ( defined($1) ) {
			$json .= $1;
		} elsif ( defined($2) ) {
			$json .= _uncomment( System::InvAndConf::Util::read_root($2), $depth + 1 ) if $depth < $MAX_INCLUDE_DEPTH;
		} elsif ( defined($3) ) {
			$json .= $3;
		}
	} ## end while ( ( $text // '' ) =~ ...)

	return $json;
} ## end sub _uncomment

# _settings
#
# The scope fields set at one level, over those inherited.
#
# Args...
#   - level :: The hash ref of the global level, a shared network, or a subnet.
#   - inherited :: Hash ref of those fields from the levels above.
#
# Returns a hash ref of routers, dns_servers, domain, lease_time,
# max_lease_time, plus whatever else was inherited.
#
# Example...
#   my $settings = _settings( $subnet, $global );
sub _settings {
	my ( $level, $inherited ) = @_;

	my %settings = %{$inherited};
	$settings{lease_time}     = $level->{'valid-lifetime'}     if defined( $level->{'valid-lifetime'} );
	$settings{max_lease_time} = $level->{'max-valid-lifetime'} if defined( $level->{'max-valid-lifetime'} );
	foreach my $option ( grep { ref($_) eq 'HASH' } @{ _array( $level->{'option-data'} ) } ) {
		my $field = $OPTION_FIELDS{ $option->{name} // '' };
		next if !defined($field) || !defined( $option->{data} );
		( $settings{$field} = $option->{data} ) =~ s/\s*,\s*/,/g;
	}

	return \%settings;
} ## end sub _settings

# _ha_peers
#
# The high availability peers other than this server, from the HA hook's
# parameters.
#
# Args...
#   - hooks :: The hooks-libraries array ref.
#
# Returns their URLs, comma separated, else their names, or undef if
# there are none.
#
# Example...
#   _ha_peers( $top->{'hooks-libraries'} );    # 'http://192.0.2.2:8000/'
sub _ha_peers {
	my ($hooks) = @_;

	my @peers;
	foreach my $hook ( grep { ref($_) eq 'HASH' && ref( $_->{parameters} ) eq 'HASH' } @{ _array($hooks) } ) {
		foreach my $relationship ( grep { ref($_) eq 'HASH' } @{ _array( $hook->{parameters}{'high-availability'} ) } )
		{
			my $this = $relationship->{'this-server-name'} // '';
			foreach my $peer ( grep { ref($_) eq 'HASH' } @{ _array( $relationship->{peers} ) } ) {
				next if ( $peer->{name} // '' ) eq $this;
				push( @peers, $peer->{url} // $peer->{name} // () );
			}
		}
	} ## end foreach my $hook ( grep { ref($_) eq 'HASH' && ...})

	return @peers ? join( ',', @peers ) : undef;
} ## end sub _ha_peers

# _reservation
#
# Builds a reservation from a Kea reservation.
#
# Args...
#   - family :: inet or inet6.
#   - host :: The reservation's hash ref.
#   - subnet :: The subnet it is in, or undef for a global one.
#   - source :: The config's path.
#
# Returns a reservation hash ref, as in DHCPServer's collect, or an empty
# list if the host is not a hash ref.
#
# Example...
#   _reservation( 'inet', { 'hw-address' => '52:54:00:12:34:56', 'ip-address' => '192.0.2.5' }, '192.0.2.0/24', $file );
sub _reservation {
	my ( $family, $host, $subnet, $source ) = @_;

	return () if ref($host) ne 'HASH';
	my $ip = $host->{'ip-address'} // _array( $host->{'ip-addresses'} )->[0];

	return {
		daemon    => 'kea',
		family    => $family,
		name      => $host->{hostname},
		mac       => _or_undef( lc( $host->{'hw-address'} // '' ) ),
		client_id => _or_undef( lc( $host->{'client-id'}  // $host->{duid} // '' ) ),
		ip        => defined($ip)     ? lc($ip)     : undef,
		scope     => defined($subnet) ? lc($subnet) : undef,
		source    => $source,
	};
} ## end sub _reservation

# _array
#
# Returns an array ref as is, else an empty one, for config that may be
# missing or the wrong type.
#
# Example...
#   _array( $top->{'subnet4'} );    # [ ... ] or []
sub _array {
	my ($value) = @_;

	return ref($value) eq 'ARRAY' ? $value : [];
}

# _or_undef
#
# Returns a string, or undef if it is empty or undef, as Kea leaves fields
# empty.
#
# Example...
#   _or_undef('');    # undef
sub _or_undef {
	my ($value) = @_;

	return defined($value) && $value ne '' ? $value : undef;
}

1;
