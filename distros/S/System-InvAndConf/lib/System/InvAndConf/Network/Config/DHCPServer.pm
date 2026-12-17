package System::InvAndConf::Network::Config::DHCPServer;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                  qw(-no_match_vars);
use Socket                                                   qw(inet_pton AF_INET AF_INET6);
use System::InvAndConf::Util                                 qw();
use System::InvAndConf::Steps                                qw();
use System::InvAndConf::Network::IP                          qw();
use System::InvAndConf::Shares::Config                       qw();
use System::InvAndConf::Network::Config::DHCPServer::Kea     qw();
use System::InvAndConf::Network::Config::DHCPServer::Dnsmasq qw();

=head1 NAME

System::InvAndConf::Network::Config::DHCPServer - setting the scopes and reservations of Kea or dnsmasq up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The daemons that may be set up, to their modules.
our %DAEMONS = (
	kea     => 'System::InvAndConf::Network::Config::DHCPServer::Kea',
	dnsmasq => 'System::InvAndConf::Network::Config::DHCPServer::Dnsmasq',
);

# How many scopes and reservations a config may have.
our $MAX_SCOPES       = 1024;
our $MAX_RESERVATIONS = 20000;

# How many routers or DNS servers a scope may hand out.
our $MAX_SERVERS = 8;

# Lease times may be from two minutes, dnsmasq's least, to a year.
our $MIN_LEASE_TIME = 120;
our $MAX_LEASE_TIME = 31536000;

# A host name label, letters, digits, and inner dashes, up to 63 long.
our $LABEL = qr/[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?/;

=head1 SYNOPSIS

    use System::InvAndConf::Network::Config::DHCPServer;

    my $plan = System::InvAndConf::Network::Config::DHCPServer->plan(
        config => {
            daemon => 'kea',
            scopes => {
                '192.0.2.0/24' => {
                    ranges      => ['192.0.2.100-192.0.2.200'],
                    routers     => ['192.0.2.1'],
                    dns_servers => ['192.0.2.53'],
                    domain      => 'example.com',
                    lease_time  => 3600,
                },
            },
            reservations => { printer => { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } },
        },
    );
    my $result = System::InvAndConf::Network::Config::DHCPServer->apply($plan);

=head1 DESCRIPTION

Sets the scopes and reservations of Kea or dnsmasq up, in two steps, so
what will be done can be looked at or logged first. L</plan> works out
the steps and changes nothing, and L</apply> does them.

What is set up goes in files of the tool's own, NAME below being
L<System::InvAndConf::Util/tool_name>, which are all of
what it manages, so a scope or reservation left out of the config is
removed. The daemon's main config is only edited once, to pull them in.
A scope or reservation that clashes with one the main config, or a file
it pulls in, already has is refused, as is a daemon whose main config is
not there.

- kea :: C<NAME-subnet4.json> and C<NAME-subnet6.json>,
next to C<kea-dhcp4.conf> and C<kea-dhcp6.conf>, each a JSON array of
subnets, their reservations inside them. The main config gets
C<< "subnet4": <?include "..."?> >>, in place of an empty C<subnet4> or
at the top of C<Dhcp4>. A main config whose C<subnet4> lists subnets is
refused, as is one with a C<config-control> config backend. Subnets in
C<shared-networks> are left alone, but a scope overlapping one is
refused, as is a reservation whose address or identifier a global one
has. Each subnet's C<id> is worked out from its subnet, so it stays the
same as others come and go, keeping Kea's leases tied to it. A scope's
interface must be one C<interfaces-config> listens on. The config is
checked via C<kea-dhcp4 -t> or C<kea-dhcp6 -t>, then a running Kea is
told to reload it via SIGHUP. With the C<high-availability> hook, both
peers need the same config.

- dnsmasq :: C<dnsmasq-NAME.conf> next to C<dnsmasq.conf>, with
a C<dhcp-range> per range and C<dhcp-option>s tagged for its scope, and
C<dnsmasq-NAME.hosts>, the reservations, which it names as its
C<dhcp-hostsfile>. The main config gets a C<conf-file> line for it. A
scope overlapping a C<dhcp-range>, or a reservation whose address, MAC,
or client ID a C<dhcp-host> has, elsewhere in dnsmasq's config is
refused. Libvirt's dnsmasq instances are left alone. The config is
checked via C<dnsmasq --test>, then a running dnsmasq is restarted, or
for only a change of reservations, told to read them again via SIGHUP.
dnsmasq has no C<max_lease_time>, and picks a scope by the subnet of the
interface a request comes in on, so a scope giving either is refused.

If the check or restart fails, the files are put back as they were, and
for a restart, it is restarted again.

Commands are run without a shell, with C<LC_ALL=C> and a PATH including
the sbin dirs. Files are written via
L<System::InvAndConf::Steps/apply_file_step>, to a temp file renamed
into place, an edit checked to still be what the plan was made from.
Anything but a dry-run plan needs root. Paths go through
L<System::InvAndConf::Util/root_path>, for tests.

=head2 Config

A hash ref of...

- daemon :: C<kea> or C<dnsmasq>. Required.

- scopes :: Subnets as CIDR, such as C<192.0.2.0/24> or
C<2001:db8::/64>, in their usual form with the host bits 0, to hash refs
of...

=over 4

- ranges :: Array ref of the dynamic ranges, each C<first-last>, in the
subnet, not overlapping. Empty or left out for only reservations.

- routers :: Array ref of IPv4 addresses. Not for IPv6, where routers
send RAs.

- dns_servers :: Array ref of addresses of the scope's family.

- domain :: The domain name, or for IPv6 the domain searched.

- lease_time, max_lease_time :: In seconds, 120 to a year, the max at
least the lease time. Left out, the daemon's default is used.

- interface :: The interface it is served on. Kea only.

=back

- reservations :: Host names, as a single label, to hash refs of C<ip>,
in one of the scopes, and C<mac> or C<client_id>, the client ID or DUID
as hex bytes split by C<:>, one of the two. Addresses, MACs, and client
IDs may each only be reserved once.

    { "daemon": "dnsmasq",
      "scopes": { "192.0.2.0/24": { "ranges": [ "192.0.2.100-192.0.2.200" ], "routers": [ "192.0.2.1" ] } },
      "reservations": { "printer": { "mac": "52:54:00:12:34:56", "ip": "192.0.2.5" } } }

=head1 METHODS

=head2 check_config

Checks a config, see L</Config>. Returns a list of what is wrong, empty
if it is fine. What depends on the daemon's own config is checked by
L</plan>.

    my @errors = System::InvAndConf::Network::Config::DHCPServer->check_config( { daemon => 'kea', scopes => { '192.0.2.1/24' => {} } } );
    # ( 'scope "192.0.2.1/24" is not a subnet as CIDR in its usual form, with the host bits 0, perhaps 192.0.2.0/24' )

=cut

sub check_config {
	my ( $class, $config ) = @_;

	return ('it is not a hash') if ref($config) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $config, undef, qw(daemon scopes reservations) ) );
	my $daemon = $config->{daemon};
	if ( !defined($daemon) || ref($daemon) || !$DAEMONS{$daemon} ) {
		push( @errors, 'daemon is not ' . join( ' or ', sort( keys(%DAEMONS) ) ) );
	}

	my $scopes = $config->{scopes} // {};
	if ( ref($scopes) ne 'HASH' ) {
		push( @errors, 'scopes is not a hash of subnets' );
		$scopes = {};
	} elsif ( keys( %{$scopes} ) > $MAX_SCOPES ) {
		push( @errors, 'scopes has more than ' . $MAX_SCOPES );
		$scopes = {};
	}
	my @subnets;
	foreach my $subnet ( sort( keys( %{$scopes} ) ) ) {
		my @scope_errors = _check_scope( $subnet, $scopes->{$subnet} );
		push( @errors,  @scope_errors );
		push( @subnets, $subnet ) if !@scope_errors;
	}
	push( @errors, _overlaps( \@subnets ) );

	my $reservations = $config->{reservations} // {};
	if ( ref($reservations) ne 'HASH' ) {
		push( @errors, 'reservations is not a hash of host names' );
		$reservations = {};
	} elsif ( keys( %{$reservations} ) > $MAX_RESERVATIONS ) {
		push( @errors, 'reservations has more than ' . $MAX_RESERVATIONS );
		$reservations = {};
	}
	# what each address, MAC, and client ID is reserved by, to find those twice
	my %reserved_by;
	foreach my $name ( sort( keys( %{$reservations} ) ) ) {
		my @host_errors = _check_reservation( $name, $reservations->{$name} );
		push( @errors, @host_errors );
		next if @host_errors;

		my $host = $reservations->{$name};
		my $ip   = System::InvAndConf::Network::IP::canonical_ip( $host->{ip} );
		if ( !grep { System::InvAndConf::Network::IP::in_subnet( $ip, $_ ) } @subnets ) {
			push( @errors, 'reservation ' . $name . ', ' . $ip . ', is in none of the scopes' );
		}
		my $family = $ip =~ /:/ ? 'inet6' : 'inet';
		foreach my $what ( [ 'address', $ip ], [ 'MAC', $host->{mac} ], [ 'client ID', $host->{client_id} ] ) {
			my ( $label, $value ) = @{$what};
			next if !defined($value);
			my $seen = \$reserved_by{$family}{$label}{ lc($value) };
			if ( defined( ${$seen} ) ) {
				push( @errors, 'reservations ' . ${$seen} . ' and ' . $name . ' have the same ' . $label );
			} else {
				${$seen} = $name;
			}
		} ## end foreach my $what ( [ 'address', $ip ], [ 'MAC',...])
	} ## end foreach my $name ( sort( keys( %{$reservations}...)))

	return @errors;
} ## end sub check_config

=head2 facts

Finds what L</plan> needs. Returns a hash ref of C<os>, C<root>, true if
running as root, C<init>, C<rc>, C<systemd>, or C<openrc>, C<daemon>, as
in the config, and under the daemon's name, what its module finds, see
L<System::InvAndConf::Network::Config::DHCPServer::Kea/facts> and
L<System::InvAndConf::Network::Config::DHCPServer::Dnsmasq/facts>.

- config :: The config, for its daemon.

- os :: As C<$OSNAME>. Default :: this system's

- processes :: Array ref of the command names running, for tests.
Default :: from C<ps>

    my $facts = System::InvAndConf::Network::Config::DHCPServer->facts( config => { daemon => 'kea' } );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os     = lc( $opts{os} // $OSNAME );
	my $config = ref( $opts{config} ) eq 'HASH' ? $opts{config} : {};
	my $daemon = $config->{daemon} // '';
	my %facts  = ( os => $os, root => ( $EUID == 0 ? 1 : 0 ), daemon => $daemon, init => 'rc' );
	if ( $os ne 'freebsd' ) {
		$facts{init} = defined( System::InvAndConf::Util::find_in_path('systemctl') ) ? 'systemd' : 'openrc';
	}
	return \%facts if !$DAEMONS{$daemon};

	my %running = map { $_ => 1 } @{ $opts{processes} // System::InvAndConf::Util::process_names() };
	$facts{$daemon} = $DAEMONS{$daemon}->facts( os => $os, running => \%running );

	return \%facts;
} ## end sub facts

=head2 plan

Works out how to set the daemon up as a config says. Nothing is changed.
Dies saying why if it can not be done at all, such as a config that is
not valid.

- config :: See L</Config>. Required.

- dry_run :: Only say what would be done. The steps are put in
C<not_run>. Dry runs do not need root.

- facts :: The hash ref from L</facts>, found if not given.

- the options of L</facts> :: Used to find the facts when C<facts> is not
given.

Returns a hash ref of C<dry_run>, C<skipped>, C<steps>, and
C<not_run>, see L<System::InvAndConf::Steps/DESCRIPTION>. The C<kind> of
each skipped item and step is C<kea4>, C<kea6>, or C<dnsmasq>, and its
C<group> the same, so a failure in one leaves the others be.

    my $plan = System::InvAndConf::Network::Config::DHCPServer->plan( config => $config, dry_run => 1 );
    # { dry_run => 1, skipped => [], steps => [],
    #   not_run => [ { name => 'write', kind => 'kea4', group => 'kea4', path => '/etc/kea/dangernoodle-subnet4.json', ... },
    #                { name => 'edit', kind => 'kea4', group => 'kea4', path => '/etc/kea/kea-dhcp4.conf', ... },
    #                { name => 'check', kind => 'kea4', group => 'kea4', command => [ 'kea-dhcp4', '-t', ... ], check => 1, ... },
    #                { name => 'reload', kind => 'kea4', group => 'kea4', command => [ 'pkill', '-HUP', '-x', 'kea-dhcp4' ], ... } ] }

=cut

sub plan {
	my ( $class, %opts ) = @_;

	my ( $plan, $facts ) = System::InvAndConf::Steps::start_plan( $class, 'DHCP server', %opts );
	my $config = normalize( $opts{config} );
	my @steps  = $DAEMONS{ $config->{daemon} }->plan_steps(
		config => $config,
		facts  => $facts,
		skip   => sub { System::InvAndConf::Steps::skip( $plan, @_ ) },
	);

	System::InvAndConf::Steps::add_steps( $plan, @steps );

	return $plan;
} ## end sub plan

=head2 apply

Does the steps of a plan via L<System::InvAndConf::Steps/apply>, taking
the same options and returning the same. C<kea4>, C<kea6>, and
C<dnsmasq> are each a group, so a failure in one leaves the others be,
and a C<check> step failing puts the files of its group back.

    my $result = System::InvAndConf::Network::Config::DHCPServer->apply( $plan, timeout => 300 );

=cut

sub apply {
	my ( $class, $plan, %opts ) = @_;

	return System::InvAndConf::Steps::apply( $plan, %opts );
}

=head1 FUNCTIONS

=head2 normalize

Gives a valid config in one form, addresses as from
L<System::InvAndConf::Network::IP/canonical_ip>, MACs and client IDs
lower cased, ranges sorted, numbers as numbers, and empty settings left
out, so two configs meaning the same are the same.

    normalize( { daemon => 'kea', reservations => { pc => { mac => '52:54:00:AB:CD:EF', ip => '192.0.2.9' } } } );
    # { daemon => 'kea', scopes => {}, reservations => { pc => { mac => '52:54:00:ab:cd:ef', ip => '192.0.2.9' } } }

=cut

sub normalize {
	my ($config) = @_;

	my $canonical_list = sub {
		my ($list) = @_;
		return [ map { System::InvAndConf::Network::IP::canonical_ip($_) } @{ $list // [] } ];
	};

	my %scopes;
	foreach my $subnet ( keys( %{ $config->{scopes} // {} } ) ) {
		my $scope = $config->{scopes}{$subnet} // {};
		my %normal;
		# each range as its first and last address, sorted by the first
		my @ranges = sort { _packed( $a->[0] ) cmp _packed( $b->[0] ) }
			map {
				[ map { System::InvAndConf::Network::IP::canonical_ip($_) } split( /-/, $_ ) ]
			} @{ $scope->{ranges} // [] };
		$normal{ranges}      = [ map { join( '-', @{$_} ) } @ranges ]     if @ranges;
		$normal{routers}     = $canonical_list->( $scope->{routers} )     if @{ $scope->{routers}     // [] };
		$normal{dns_servers} = $canonical_list->( $scope->{dns_servers} ) if @{ $scope->{dns_servers} // [] };
		$normal{domain}      = lc( $scope->{domain} ) if defined( $scope->{domain} ) && $scope->{domain} ne '';
		$normal{interface}   = $scope->{interface}    if defined( $scope->{interface} );

		foreach my $time (qw(lease_time max_lease_time)) {
			$normal{$time} = $scope->{$time} + 0 if defined( $scope->{$time} );
		}
		$scopes{$subnet} = \%normal;
	} ## end foreach my $subnet ( keys( %{ $config->{scopes}...}))

	my %reservations;
	foreach my $name ( keys( %{ $config->{reservations} // {} } ) ) {
		my $host = $config->{reservations}{$name};
		$reservations{$name}            = { ip => System::InvAndConf::Network::IP::canonical_ip( $host->{ip} ) };
		$reservations{$name}{mac}       = lc( $host->{mac} )       if defined( $host->{mac} );
		$reservations{$name}{client_id} = lc( $host->{client_id} ) if defined( $host->{client_id} );
	}

	return { daemon => $config->{daemon}, scopes => \%scopes, reservations => \%reservations };
} ## end sub normalize

=head2 valid_domain

Returns 1 if a string is a domain name, labels of letters, digits, and
inner dashes split by dots, up to 253 long, else 0.

    valid_domain('example.com');    # 1

=cut

sub valid_domain {
	my ($domain) = @_;

	return 0 if !defined($domain) || ref($domain) || length($domain) > 253;
	return $domain =~ /\A$LABEL(?:\.$LABEL)*\z/ ? 1 : 0;
}

# _check_scope
#
# Checks one entry of a config's scopes, for check_config.
#
# Args...
#   - subnet :: The subnet as CIDR.
#   - scope :: Its hash ref.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_scope( '192.0.2.0/24', { ranges => ['192.0.2.10-192.0.2.20'] } );    # ()
sub _check_scope {
	my ( $subnet, $scope ) = @_;

	my ( $network, $prefix_length ) = split( m{/}, $subnet, 2 );
	my $usual
		= defined($prefix_length)
		&& $prefix_length =~ /\A[0-9]{1,3}\z/
		? System::InvAndConf::Network::IP::network_of( $network, $prefix_length )
		: undef;
	my $family = System::InvAndConf::Network::IP::cidr_family($subnet) // '';
	if ( !defined($usual) || $usual ne $subnet || ( $family eq 'inet' && $prefix_length > 30 ) ) {
		return (  'scope "'
				. $subnet
				. '" is not a subnet as CIDR in its usual form, with the host bits 0'
				. ( defined($usual) && $usual ne $subnet ? ', perhaps ' . $usual : ', such as 192.0.2.0/24' ) );
	}
	return ( 'scope ' . $subnet . ' is not a hash' ) if ref($scope) ne 'HASH';

	my @errors;
	push(
		@errors,
		System::InvAndConf::Util::unknown_keys(
			$scope,
			'scope ' . $subnet,
			qw(ranges routers dns_servers domain lease_time max_lease_time interface)
		)
	);

	my $ranges = $scope->{ranges} // [];
	if ( ref($ranges) ne 'ARRAY' ) {
		push( @errors, 'scope ' . $subnet . ' ranges is not an array' );
		$ranges = [];
	}
	# each range's first and last address, packed, to find overlaps
	my @packed_ranges;
	foreach my $range ( @{$ranges} ) {
		my ( $first, $last ) = split( /-/, ( defined($range) && !ref($range) ) ? $range : '', 2 );
		my @ends = map { _packed($_) } grep { defined } $first, $last;
		if (
			@ends != 2
			|| grep {
					   !defined($_)
					|| ( System::InvAndConf::Network::IP::address_family($_) // '' ) ne $family
					|| !System::InvAndConf::Network::IP::in_subnet( $_, $subnet )
			} $first,
			$last
			)
		{
			push( @errors,
				'scope ' . $subnet . ' range "' . ( $range // '' ) . '" is not first-last, both in the subnet' );
			next;
		} ## end if ( @ends != 2 || grep { !defined($_) || ...})
		if ( $ends[0] gt $ends[1] ) {
			push( @errors, 'scope ' . $subnet . ' range ' . $range . ' ends before it starts' );
			next;
		}
		push( @packed_ranges, [ @ends, $range ] );
	} ## end foreach my $range ( @{$ranges} )
	@packed_ranges = sort { $a->[0] cmp $b->[0] } @packed_ranges;
	foreach my $index ( 1 .. $#packed_ranges ) {
		next if $packed_ranges[$index][0] gt $packed_ranges[ $index - 1 ][1];
		push( @errors,
				  'scope '
				. $subnet
				. ' ranges '
				. $packed_ranges[ $index - 1 ][2] . ' and '
				. $packed_ranges[$index][2]
				. ' overlap' );
	} ## end foreach my $index ( 1 .. $#packed_ranges )

	if ( defined( $scope->{routers} ) && $family eq 'inet6' ) {
		push( @errors, 'scope ' . $subnet . ' is IPv6, where routers send RAs, so routers can not be handed out' );
	}
	foreach my $list (qw(routers dns_servers)) {
		my $servers = $scope->{$list} // [];
		if ( ref($servers) ne 'ARRAY' || @{$servers} > $MAX_SERVERS ) {
			push( @errors, 'scope ' . $subnet . ' ' . $list . ' is not an array of up to ' . $MAX_SERVERS );
			next;
		}
		foreach my $server ( @{$servers} ) {
			my $usual_server = System::InvAndConf::Network::IP::canonical_ip($server);
			next if defined($usual_server) && System::InvAndConf::Network::IP::address_family($usual_server) eq $family;
			push( @errors,
				'scope ' . $subnet . ' ' . $list . ' "' . ( $server // '' ) . '" is not an address of its family' );
		}
	} ## end foreach my $list (qw(routers dns_servers))

	if ( defined( $scope->{domain} ) && !valid_domain( $scope->{domain} ) ) {
		push( @errors, 'scope ' . $subnet . ' domain "' . $scope->{domain} . '" is not a domain name' );
	}
	foreach my $time (qw(lease_time max_lease_time)) {
		my $value = $scope->{$time};
		next if !defined($value);
		next
			if !ref($value)
			&& $value =~ /\A[0-9]{1,9}\z/
			&& $value >= $MIN_LEASE_TIME
			&& $value <= $MAX_LEASE_TIME;
		push( @errors,
				  'scope '
				. $subnet . ' '
				. $time
				. ' is not seconds from '
				. $MIN_LEASE_TIME . ' to '
				. $MAX_LEASE_TIME );
	} ## end foreach my $time (qw(lease_time max_lease_time))
	if (   defined( $scope->{lease_time} )
		&& defined( $scope->{max_lease_time} )
		&& !ref( $scope->{lease_time} )
		&& !ref( $scope->{max_lease_time} )
		&& $scope->{max_lease_time} =~ /\A[0-9]+\z/
		&& $scope->{lease_time}     =~ /\A[0-9]+\z/
		&& $scope->{max_lease_time} < $scope->{lease_time} )
	{
		push( @errors, 'scope ' . $subnet . ' max_lease_time is less than its lease_time' );
	} ## end if ( defined( $scope->{lease_time} ) && defined...)
	if ( defined( $scope->{interface} )
		&& ( ref( $scope->{interface} ) || $scope->{interface} !~ /\A[A-Za-z0-9][A-Za-z0-9_.\-]{0,14}\z/ ) )
	{
		push( @errors, 'scope ' . $subnet . ' interface is not an interface name' );
	}

	return @errors;
} ## end sub _check_scope

# _check_reservation
#
# Checks one entry of a config's reservations, for check_config. That its
# address is in a scope, and is not reserved twice, is checked there.
#
# Args...
#   - name :: The host name.
#   - host :: Its hash ref, of ip and mac or client_id.
#
# Returns a list of what is wrong.
#
# Example...
#   _check_reservation( 'printer', { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } );    # ()
sub _check_reservation {
	my ( $name, $host ) = @_;

	return ( 'reservation "' . $name . '" is not a host name, a single label' )     if $name !~ /\A$LABEL\z/;
	return ( 'reservation ' . $name . ' is not a hash of ip and mac or client_id' ) if ref($host) ne 'HASH';

	my @errors;
	push( @errors, System::InvAndConf::Util::unknown_keys( $host, 'reservation ' . $name, qw(ip mac client_id) ) );
	if ( !defined( System::InvAndConf::Network::IP::canonical_ip( $host->{ip} ) ) ) {
		push( @errors, 'reservation ' . $name . ' needs an ip, an IPv4 or IPv6 address' );
	}
	if ( defined( $host->{mac} ) == defined( $host->{client_id} ) ) {
		push( @errors, 'reservation ' . $name . ' needs one of mac or client_id' );
	}
	if ( defined( $host->{mac} ) && ( ref( $host->{mac} ) || $host->{mac} !~ /\A[0-9a-f]{2}(?::[0-9a-f]{2}){5}\z/i ) ) {
		push( @errors, 'reservation ' . $name . ' mac is not a MAC, such as 52:54:00:12:34:56' );
	}
	if ( defined( $host->{client_id} )
		&& ( ref( $host->{client_id} ) || $host->{client_id} !~ /\A[0-9a-f]{2}(?::[0-9a-f]{2}){1,127}\z/i ) )
	{
		push( @errors,
			'reservation ' . $name . ' client_id is not hex bytes split by :, such as 01:52:54:00:12:34:56' );
	}

	return @errors;
} ## end sub _check_reservation

# _overlaps
#
# Finds overlapping subnets among those of a config. Sorted by family and
# network, a subnet overlapping any other overlaps the one after it, so
# only neighbours are compared.
#
# Args...
#   - subnets :: Array ref of valid subnets as CIDR.
#
# Returns a list of errors, one per overlap found.
#
# Example...
#   _overlaps( [ '192.0.2.0/24', '192.0.2.0/25' ] );    # ( 'scopes 192.0.2.0/24 and 192.0.2.0/25 overlap' )
sub _overlaps {
	my ($subnets) = @_;

	my @sorted = map { $_->[3] } sort { $a->[0] cmp $b->[0] || $a->[1] cmp $b->[1] || $a->[2] <=> $b->[2] } map {
		my ( $network, $prefix_length ) = split( m{/}, $_ );
		[ System::InvAndConf::Network::IP::cidr_family($_), _packed($network), $prefix_length, $_ ]
	} @{$subnets};

	my @errors;
	foreach my $index ( 1 .. $#sorted ) {
		next if !System::InvAndConf::Network::IP::subnets_overlap( $sorted[ $index - 1 ], $sorted[$index] );
		push( @errors, 'scopes ' . $sorted[ $index - 1 ] . ' and ' . $sorted[$index] . ' overlap' );
	}

	return @errors;
} ## end sub _overlaps

# _packed
#
# Packs an address, for comparing two of a family in order.
#
# Args...
#   - address :: An IPv4 or IPv6 address.
#
# Returns the packed address, or undef if it is not valid.
#
# Example...
#   _packed('192.0.2.1') lt _packed('192.0.2.10');    # 1
sub _packed {
	my ($address) = @_;

	return undef if !defined($address);
	return inet_pton( ( $address =~ /:/ ? AF_INET6 : AF_INET ), $address );
}

1;
