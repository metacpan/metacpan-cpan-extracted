package System::InvAndConf::Network::Inventory::DHCPServer::ISC;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                         qw(-no_match_vars);
use Time::Local                     qw(timegm);
use System::InvAndConf::Util        qw();
use System::InvAndConf::Network::IP qw();

=head1 NAME

System::InvAndConf::Network::Inventory::DHCPServer::ISC - ISC dhcpd's scopes, reservations, and leases

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the config and leases are looked for, the first found used, for
# IPv4 and IPv6, as Debian, RHEL, and FreeBSD's port keep them.
our %CONF_FILES = (
	inet  => [ '/etc/dhcp/dhcpd.conf',  '/etc/dhcpd.conf',  '/usr/local/etc/dhcpd.conf' ],
	inet6 => [ '/etc/dhcp/dhcpd6.conf', '/etc/dhcpd6.conf', '/usr/local/etc/dhcpd6.conf' ],
);
our %LEASE_FILES = (
	inet => [
		'/var/lib/dhcp/dhcpd.leases', '/var/lib/dhcpd/dhcpd.leases',
		'/var/db/dhcpd/dhcpd.leases', '/var/db/dhcpd.leases'
	],
	inet6 => [
		'/var/lib/dhcp/dhcpd6.leases', '/var/lib/dhcpd/dhcpd6.leases',
		'/var/db/dhcpd/dhcpd6.leases', '/var/db/dhcpd6.leases'
	],
);

# How deep includes may nest, so a loop of them ends.
our $MAX_INCLUDE_DEPTH = 10;

# The option statements kept, by option name, to the scope field.
our %OPTION_FIELDS = (
	'routers'             => 'routers',
	'domain-name-servers' => 'dns_servers',
	'domain-name'         => 'domain',
	'dhcp6.name-servers'  => 'dns_servers',
	'dhcp6.domain-search' => 'domain',
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::DHCPServer::ISC;

    my $found = System::InvAndConf::Network::Inventory::DHCPServer::ISC->collect;
    # { scopes => [ ... ], reservations => [ ... ], leases => [ ... ] }

=head1 DESCRIPTION

Reads ISC dhcpd, the first config found in C<%CONF_FILES> for each of
IPv4 and IPv6, following C<include>, and the first lease file found in
C<%LEASE_FILES>. Settings are inherited from the global scope through
C<shared-network> and C<group> into each C<subnet> or C<subnet6>, and a
subnet's ranges include those of its C<pool>s. C<key> blocks, which
hold DDNS secrets, are skipped. ISC dhcpd has no client ID in the form
the others give, so C<client_id> is undef, save for an IPv6
C<host-identifier>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<scopes>, C<reservations>, and C<leases>, as in
L<System::InvAndConf::Network::Inventory::DHCPServer/collect>, each
empty if dhcpd is not set up. Takes C<now>, as there.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %found = ( scopes => [], reservations => [], leases => [] );
	foreach my $family (qw(inet inet6)) {
		my ($conf_file) = grep { -f System::InvAndConf::Util::root_path($_) } @{ $CONF_FILES{$family} };
		if ( defined($conf_file) ) {
			my $parsed = parse_conf( System::InvAndConf::Util::read_root($conf_file), $conf_file );
			push( @{ $found{scopes} },       @{ $parsed->{scopes} } );
			push( @{ $found{reservations} }, @{ $parsed->{reservations} } );
		}
		my ($lease_file) = grep { -f System::InvAndConf::Util::root_path($_) } @{ $LEASE_FILES{$family} };
		if ( defined($lease_file) ) {
			push(
				@{ $found{leases} },
				@{ parse_leases( System::InvAndConf::Util::read_root($lease_file), $opts{now} // time ) }
			);
		}
	} ## end foreach my $family (qw(inet inet6))

	return \%found;
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_conf

Parses a dhcpd.conf into a hash ref of C<scopes> and C<reservations>.
C<include>d files are read under C<$System::InvAndConf::Util::ROOT>.

- text :: The config.

- source :: Its path, for C<source>.

    my $parsed = parse_conf( $text, '/etc/dhcp/dhcpd.conf' );

=cut

sub parse_conf {
	my ( $text, $source ) = @_;

	my $statements = parse_statements( $text, 0 );
	my %found      = ( scopes => [], reservations => [] );

	# failover peers are named by pools, their peer address set globally
	my %peer_address;
	foreach my $statement ( @{$statements} ) {
		my @words = @{ $statement->{words} };
		next if !( @words >= 3 && $words[0] eq 'failover' && $words[1] eq 'peer' && $statement->{block} );
		foreach my $inner ( @{ $statement->{block} } ) {
			my @inner_words = @{ $inner->{words} };
			if ( @inner_words >= 3 && $inner_words[0] eq 'peer' && $inner_words[1] eq 'address' ) {
				$peer_address{ $words[2] } = $inner_words[2];
			}
		}
	} ## end foreach my $statement ( @{$statements} )

	_walk( $statements, {}, { source => $source, peer_address => \%peer_address, found => \%found } );

	return \%found;
} ## end sub parse_conf

=head2 parse_leases

Parses a dhcpd.leases, IPv4 or IPv6, into lease items for those active
at a time, the last entry of each address being the one in effect, as
dhcpd appends to the file.

- text :: The lease file.

- now :: The time, in seconds since the epoch.

    my $leases = parse_leases( $text, time );
    # [ { daemon => 'isc-dhcpd', family => 'inet', ip => '192.0.2.50', mac => '52:54:00:12:34:56',
    #     client_id => undef, hostname => 'printer', scope => undef } ]

=cut

sub parse_leases {
	my ( $text, $now ) = @_;

	my %lease_of;
	foreach my $statement ( @{ parse_statements( $text, $MAX_INCLUDE_DEPTH ) } ) {
		my @words = @{ $statement->{words} };
		next if !$statement->{block} || @words < 2;
		if ( $words[0] eq 'lease' ) {
			$lease_of{ $words[1] } = _lease( 'inet', $words[1], $statement->{block}, $now );
		} elsif ( $words[0] =~ /\Aia-(?:na|ta)\z/ ) {
			foreach my $inner ( @{ $statement->{block} } ) {
				my @inner_words = @{ $inner->{words} };
				next if !( $inner->{block} && @inner_words >= 2 && $inner_words[0] eq 'iaaddr' );
				$lease_of{ $inner_words[1] } = _lease( 'inet6', $inner_words[1], $inner->{block}, $now );
			}
		}
	} ## end foreach my $statement ( @{ parse_statements( $text...)})

	return [ grep { defined($_) } map { $lease_of{$_} } sort( keys(%lease_of) ) ];
} ## end sub parse_leases

=head2 parse_statements

Parses dhcpd's config syntax, which its lease files share, into an array
ref of statements, each a hash ref of C<words>, the words before its
C<;> or C<{>, quotes and commas removed, and C<block>, an array ref of
the statements inside its braces, or undef. C<include> statements are
replaced by what is in the file, read under
C<$System::InvAndConf::Util::ROOT>, unless C<depth> has reached
C<$MAX_INCLUDE_DEPTH>.

- text :: The config.

- depth :: How many includes deep this is, 0 for the top.

    parse_statements( qq{option routers 192.0.2.1;\nsubnet 192.0.2.0 netmask 255.255.255.0 { }\n}, 0 );
    # [ { words => [ 'option', 'routers', '192.0.2.1' ], block => undef },
    #   { words => [ 'subnet', '192.0.2.0', 'netmask', '255.255.255.0' ], block => [] } ]

=cut

sub parse_statements {
	my ( $text, $depth ) = @_;

	# Tokens, a quoted string with its escapes, a { } or ;, or a run of
	# anything else, comments and commas dropped.
	my @tokens;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		while ( $line =~ /\G\s*(?:"((?:[^"\\]|\\.)*)"|([{};])|(#.*)|,|([^\s{};,"#]+))/gc ) {
			if ( defined($1) ) {
				push( @tokens, [ 'word', $1 ] );
			} elsif ( defined($2) ) {
				push( @tokens, [ $2, $2 ] );
			} elsif ( defined($4) ) {
				push( @tokens, [ 'word', $4 ] );
			}
		}
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	my @stack = ( [] );
	my @words;
	foreach my $token (@tokens) {
		my ( $kind, $value ) = @{$token};
		if ( $kind eq 'word' ) {
			push( @words, $value );
		} elsif ( $kind eq ';' ) {
			if ( @words >= 2 && $words[0] eq 'include' && $depth < $MAX_INCLUDE_DEPTH ) {
				my $included = System::InvAndConf::Util::read_root( $words[1] );
				push( @{ $stack[-1] }, @{ parse_statements( $included, $depth + 1 ) } );
			} elsif (@words) {
				push( @{ $stack[-1] }, { words => [@words], block => undef } );
			}
			@words = ();
		} elsif ( $kind eq '{' ) {
			my $statement = { words => [@words], block => [] };
			push( @{ $stack[-1] }, $statement );
			push( @stack,          $statement->{block} );
			@words = ();
		} elsif ( $kind eq '}' && @stack > 1 ) {
			pop(@stack);
			@words = ();
		}
	} ## end foreach my $token (@tokens)

	return $stack[0];
} ## end sub parse_statements

# _walk
#
# Goes through a block of config statements, the settings in it first, as
# dhcpd applies them regardless of order, then its subnets, groups, shared
# networks, and hosts, adding scopes and reservations as found.
#
# Args...
#   - statements :: The block, as from parse_statements.
#   - inherited :: Hash ref of the scope fields set by the blocks around it.
#   - context :: Hash ref of source, peer_address, the failover peers' addresses
#     by name, found, the hash ref of scopes and reservations added to, and,
#     inside one, subnet and shared_network.
#
# Returns nothing.
#
# Example...
#   _walk( $statements, {}, { source => $file, peer_address => {}, found => \%found } );
sub _walk {
	my ( $statements, $inherited, $context ) = @_;

	my %settings = ( %{$inherited}, _settings($statements) );

	foreach my $statement ( grep { $_->{block} } @{$statements} ) {
		my @words = @{ $statement->{words} };
		next if !@words;
		if ( $words[0] eq 'shared-network' ) {
			_walk( $statement->{block}, \%settings, { %{$context}, shared_network => $words[1] } );
		} elsif ( $words[0] eq 'group' ) {
			_walk( $statement->{block}, \%settings, $context );
		} elsif ( $words[0] eq 'subnet' || $words[0] eq 'subnet6' ) {
			my $family = $words[0] eq 'subnet' ? 'inet' : 'inet6';
			my $subnet
				= $family eq 'inet'
				? System::InvAndConf::Network::IP::network_of( $words[1], $words[3] )
				: $words[1];
			my %scope_settings = ( %settings, _settings( $statement->{block} ) );
			# its ranges, and those and any failover peer of its pools
			my @ranges = _ranges( $statement->{block} );
			foreach
				my $pool ( grep { $_->{block} && ( $_->{words}[0] // '' ) =~ /\Apool6?\z/ } @{ $statement->{block} } )
			{
				push( @ranges, _ranges( $pool->{block} ) );
				my %pool_settings = _settings( $pool->{block} );
				$scope_settings{failover} //= $pool_settings{failover};
			}
			my $failover = $scope_settings{failover};
			push(
				@{ $context->{found}{scopes} },
				{
					daemon         => 'isc-dhcpd',
					family         => $family,
					subnet         => $subnet,
					interface      => undef,
					ranges         => @ranges ? join( ',', @ranges ) : undef,
					routers        => $scope_settings{routers},
					dns_servers    => $scope_settings{dns_servers},
					domain         => $scope_settings{domain},
					lease_time     => $scope_settings{lease_time},
					max_lease_time => $scope_settings{max_lease_time},
					failover       => defined($failover) ? $context->{peer_address}{$failover} // $failover : undef,
					name           => $context->{shared_network},
					source         => $context->{source},
					managed_by     => undef,
				}
			);
			_walk( $statement->{block}, \%settings, { %{$context}, subnet => $subnet } );
		} elsif ( $words[0] eq 'host' ) {
			push( @{ $context->{found}{reservations} }, _host( $words[1], $statement->{block}, $context ) );
		}
	} ## end foreach my $statement ( grep { $_->{block} } @{...})

	return;
} ## end sub _walk

# _settings
#
# The scope fields set by the plain statements of a block, those without a
# block of their own.
#
# Args...
#   - statements :: The block, as from parse_statements.
#
# Returns a hash, of routers, dns_servers, domain, lease_time,
# max_lease_time, and failover, the peer's name, only those set.
#
# Example...
#   my %settings = _settings( $statements );    # ( routers => '192.0.2.1', lease_time => 600 )
sub _settings {
	my ($statements) = @_;

	my %settings;
	foreach my $statement ( grep { !$_->{block} } @{$statements} ) {
		my @words = @{ $statement->{words} };
		next if @words < 2;
		if ( $words[0] eq 'option' && @words >= 3 && $OPTION_FIELDS{ $words[1] } ) {
			$settings{ $OPTION_FIELDS{ $words[1] } } = join( ',', @words[ 2 .. $#words ] );
		} elsif ( $words[0] eq 'default-lease-time' && $words[1] =~ /\A[0-9]+\z/ ) {
			$settings{lease_time} = $words[1] + 0;
		} elsif ( $words[0] eq 'max-lease-time' && $words[1] =~ /\A[0-9]+\z/ ) {
			$settings{max_lease_time} = $words[1] + 0;
		} elsif ( $words[0] eq 'failover' && @words >= 3 && $words[1] eq 'peer' ) {
			$settings{failover} = $words[2];
		}
	} ## end foreach my $statement ( grep { !$_->{block} } @...)

	return %settings;
} ## end sub _settings

# _ranges
#
# The range and range6 statements of a block, as first-last.
#
# Args...
#   - statements :: The block, as from parse_statements.
#
# Returns a list of ranges, such as '192.0.2.100-192.0.2.200', a single
# address range as just it, and a range6 of a prefix as the prefix.
#
# Example...
#   my @ranges = _ranges( $statements );    # ( '192.0.2.100-192.0.2.200' )
sub _ranges {
	my ($statements) = @_;

	my @ranges;
	foreach my $statement ( grep { !$_->{block} } @{$statements} ) {
		my @words = grep { $_ ne 'dynamic-bootp' && $_ ne 'temporary' } @{ $statement->{words} };
		next if @words < 2 || $words[0] !~ /\Arange6?\z/;
		push( @ranges, @words >= 3 ? $words[1] . '-' . $words[2] : $words[1] );
	}

	return @ranges;
} ## end sub _ranges

# _host
#
# Builds a reservation from a host block.
#
# Args...
#   - name :: The host block's name.
#   - statements :: Its block, as from parse_statements.
#   - context :: As for _walk, its subnet and source used.
#
# Returns a reservation hash ref, as in DHCPServer's collect.
#
# Example...
#   my $reservation = _host( 'printer', $block, { subnet => '192.0.2.0/24', source => $file } );
sub _host {
	my ( $name, $statements, $context ) = @_;

	my %reservation = (
		daemon    => 'isc-dhcpd',
		family    => 'inet',
		name      => $name,
		mac       => undef,
		client_id => undef,
		ip        => undef,
		scope     => $context->{subnet},
		source    => $context->{source},
	);
	foreach my $statement ( grep { !$_->{block} } @{$statements} ) {
		my @words = @{ $statement->{words} };
		next if @words < 2;
		if ( $words[0] eq 'hardware' && @words >= 3 ) {
			$reservation{mac} = lc( $words[2] );
		} elsif ( $words[0] eq 'fixed-address' ) {
			# a name works too, but only an address is a reservation of one
			my ($address) = grep { /\A[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\z/ } @words[ 1 .. $#words ];
			$reservation{ip} = $address;
		} elsif ( $words[0] eq 'fixed-address6' ) {
			$reservation{ip}     = lc( $words[1] );
			$reservation{family} = 'inet6';
		} elsif ( $words[0] eq 'host-identifier' && @words >= 4 ) {
			$reservation{client_id} = lc( $words[3] );
			$reservation{family}    = 'inet6';
		}
	} ## end foreach my $statement ( grep { !$_->{block} } @...)

	return \%reservation;
} ## end sub _host

# _lease
#
# Builds a lease item from a lease or iaaddr block, if it is active.
#
# Args...
#   - family :: inet or inet6.
#   - ip :: The address.
#   - statements :: The block, as from parse_statements.
#   - now :: The time in seconds since the epoch.
#
# Returns a lease hash ref, as in DHCPServer's collect, or undef if it is
# not in the active binding state or has ended.
#
# Example...
#   my $lease = _lease( 'inet', '192.0.2.50', $block, time );
sub _lease {
	my ( $family, $ip, $statements, $now ) = @_;

	my %lease = (
		daemon    => 'isc-dhcpd',
		family    => $family,
		ip        => lc($ip),
		mac       => undef,
		client_id => undef,
		hostname  => undef,
		scope     => undef,
	);
	my $state = '';
	my $ends;
	foreach my $statement ( grep { !$_->{block} } @{$statements} ) {
		my @words = @{ $statement->{words} };
		next if @words < 2;
		if ( $words[0] eq 'binding' && @words >= 3 ) {
			$state = $words[2];
		} elsif ( $words[0] eq 'hardware' && @words >= 3 ) {
			$lease{mac} = lc( $words[2] );
		} elsif ( $words[0] eq 'client-hostname' ) {
			$lease{hostname} = $words[1];
		} elsif ( $words[0] eq 'ends' ) {
			$ends = _lease_time( @words[ 1 .. $#words ] );
		}
	} ## end foreach my $statement ( grep { !$_->{block} } @...)
	return undef if $state ne 'active';
	return undef if defined($ends) && $ends ne 'never' && $ends <= $now;

	return \%lease;
} ## end sub _lease

# _lease_time
#
# Turns the words of a lease file time into seconds since the epoch.
#
# Args...
#   - words :: After the keyword, such as ( '3', '2026/11/04', '22:00:00' ),
#     in UTC, ( 'epoch', '1730000000' ), or ( 'never' ).
#
# Returns the seconds, 'never', or undef if it can not be read.
#
# Example...
#   _lease_time( '3', '2026/11/04', '22:00:00' );    # 1793829600
sub _lease_time {
	my (@words) = @_;

	return 'never'       if ( $words[0] // '' ) eq 'never';
	return $words[1] + 0 if ( $words[0] // '' ) eq 'epoch' && ( $words[1] // '' ) =~ /\A[0-9]+\z/;
	my ( $date, $time ) = @words[ 1, 2 ];
	return undef if !defined($time);
	my ( $year, $month,  $day )    = $date =~ m{\A([0-9]{4})/([0-9]{1,2})/([0-9]{1,2})\z};
	my ( $hour, $minute, $second ) = $time =~ /\A([0-9]{1,2}):([0-9]{2}):([0-9]{2})\z/;
	return undef if !defined($year) || !defined($hour);

	return timegm( $second, $minute, $hour, $day, $month - 1, $year );
} ## end sub _lease_time

1;
