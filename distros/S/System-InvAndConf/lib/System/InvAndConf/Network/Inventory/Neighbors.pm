package System::InvAndConf::Network::Inventory::Neighbors;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use JSON                     qw();
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Network::Inventory::Neighbors - what is on the other end of each interface, from LLDP and CDP

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The sources, tried in order.
our @SOURCES = qw(lldpd networkd NetworkManager);

# LLDP chassis ID subtypes to the words used here.
our %CHASSIS_ID_TYPES
	= ( 1 => 'chassis', 2 => 'ifalias', 3 => 'port', 4 => 'mac', 5 => 'ip', 6 => 'ifname', 7 => 'local' );

# LLDP port ID subtypes to the words used here.
our %PORT_ID_TYPES
	= ( 1 => 'ifalias', 2 => 'port', 3 => 'mac', 4 => 'ip', 5 => 'ifname', 6 => 'circuit', 7 => 'local' );

# The LLDP capability bits, low to high, as words.
our @CAPABILITY_BITS = qw(other repeater bridge wlan router tel docsis station cvlan svlan tpmr);

# Other names sources give capabilities to the words used here.
our %CAPABILITY_NAMES = (
	'mac-bridge'          => 'bridge',
	'wlan-access-point'   => 'wlan',
	'telephone'           => 'tel',
	'docsis-cable-device' => 'docsis',
	'station-only'        => 'station',
	'c-vlan'              => 'cvlan',
	's-vlan'              => 'svlan',
	'two-port-mac-relay'  => 'tpmr',
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::Neighbors;

    my $neighbors = System::InvAndConf::Network::Inventory::Neighbors->collect;
    # [ { interface => 'eth0', protocol => 'lldp', source => 'lldpd', chassis_id => '00:11:22:33:44:55',
    #     chassis_id_type => 'mac', system_name => 'core-sw1', port_id => 'Gi1/0/12', port_id_type => 'ifname',
    #     port_description => 'web-01 eth0', vlan_id => 100, management_addresses => '192.0.2.2',
    #     capabilities => 'bridge,router', ... } ]

=head1 DESCRIPTION

Lists the neighbors heard on each interface, by LLDP, and CDP and the
like where lldpd hears them, so which switch port a host is on, and
which hosts are on a switch, can be told. The first source that works
is used...

- lldpd :: C<lldpcli -f json0 show neighbors details>, on Linux and
FreeBSD. The C<json0> form is used as it keeps every list a list, where
plain C<json> turns a list of one into its item. Needs lldpd running,
and root or its group to reach its socket.

- networkd :: C<networkctl lldp --json=short>, where systemd-networkd
runs and has LLDP on for the link.

- NetworkManager :: C<nmcli -t -m multiline -f all device lldp list>,
where NetworkManager runs and the connection has LLDP on. Terse output
escapes colons in values, which are unescaped.

A source that is not installed, or whose daemon can not be reached, is
passed over. Neighbors' ages and TTLs are left out, as they change each
read.

Intel C<i40e> and C<ice> NICs run an LLDP agent in their firmware that
takes the frames before the OS sees them, so no source hears anything
on them until it is turned off, with the C<disable-fw-lldp> or
C<fw-lldp-agent> private flag of C<ethtool --set-priv-flags>.

=head1 METHODS

=head2 collect

Returns an array ref of neighbors, sorted by interface, chassis ID, and
port ID, empty if none are heard, or undef if no source can be read, so
a caller can tell none from not knowing.

- interface :: The local interface it was heard on.

- protocol :: C<lldp>, C<cdp>, C<edp>, C<fdp>, or C<sonmp>.

- source :: Which of the sources above said so.

- chassis_id, chassis_id_type :: What the neighbor is, as it says,
and what kind of ID that is, C<mac>, C<ip>, C<ifname>, C<ifalias>,
C<local>, C<chassis>, or C<port>. MACs are lower cased.

- system_name, system_description :: Its name, often its hostname, and
what it is, such as its model and OS.

- port_id, port_id_type, port_description :: Its port, and what kind
of ID that is, as for the chassis plus C<circuit>.

- vlan_id :: The port's own VLAN, its PVID, if it says.

- management_addresses :: The addresses it is managed on, comma
separated.

- capabilities :: What it has turned on, comma separated, of C<bridge>,
C<router>, C<wlan>, C<station>, C<repeater>, C<tel>, C<docsis>,
C<other>, C<cvlan>, C<svlan>, and C<tpmr>.

- raw :: Hash ref of C<vlans>, all the VLAN IDs it says the port has,
comma separated.

Takes C<sources>, an array ref of the sources to try, for tests.
Default :: C<@SOURCES>

    my $neighbors = System::InvAndConf::Network::Inventory::Neighbors->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %collector = ( lldpd => \&lldpd, networkd => \&networkd, NetworkManager => \&network_manager );
	foreach my $source ( @{ $opts{sources} // \@SOURCES } ) {
		next if !defined( $collector{$source} );
		my $found = $collector{$source}->();
		next if !defined($found);
		return [
			sort {
					   ( $a->{interface} // '' ) cmp( $b->{interface} // '' )
					|| ( $a->{chassis_id} // '' ) cmp( $b->{chassis_id} // '' )
					|| ( $a->{port_id}    // '' ) cmp( $b->{port_id}    // '' )
			} @{$found}
		];
	} ## end foreach my $source ( @{ $opts{sources} // \@SOURCES...})

	return undef;
} ## end sub collect

=head1 FUNCTIONS

=head2 lldpd

Runs C<lldpcli -f json0 show neighbors details> and returns
L</parse_lldpcli> of it, or undef if lldpcli is not installed, exits
non-zero, as when lldpd is not running, or gives no JSON.

=cut

sub lldpd {
	return undef if !defined( System::InvAndConf::Util::find_in_path('lldpcli') );
	my ( $output, $exit )
		= System::InvAndConf::Util::run_command_status( 'lldpcli', qw(-f json0 show neighbors details) );
	return undef if !defined($output) || $exit != 0;

	return parse_lldpcli($output);
}

=head2 networkd

Runs C<networkctl lldp --json=short>, where systemd-networkd runs, as
C</run/systemd/netif> says, and returns L</parse_networkctl> of it, or
undef if not, or it fails, as on systemd too old for C<--json>.

=cut

sub networkd {
	return undef if !-d System::InvAndConf::Util::root_path('/run/systemd/netif');
	return undef if !defined( System::InvAndConf::Util::find_in_path('networkctl') );
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'networkctl', qw(lldp --json=short) );
	return undef if !defined($output) || $exit != 0;

	return parse_networkctl($output);
}

=head2 network_manager

Runs C<nmcli -t -m multiline -f all device lldp list>, where
NetworkManager runs, as C</run/NetworkManager> says, and returns
L</parse_nmcli> of it, or undef if not, or it fails.

=cut

sub network_manager {
	return undef if !-d System::InvAndConf::Util::root_path('/run/NetworkManager');
	return undef if !defined( System::InvAndConf::Util::find_in_path('nmcli') );
	my ( $output, $exit )
		= System::InvAndConf::Util::run_command_status( 'nmcli', qw(-t -m multiline -f all device lldp list) );
	return undef if !defined($output) || $exit != 0;

	return parse_nmcli($output);
}

=head2 parse_lldpcli

Parses C<lldpcli -f json0 show neighbors details>, a C<lldp> list of
C<interface> lists, each with C<name>, C<via>, the protocol, C<chassis>,
of C<id>, C<name>, C<descr>, C<mgmt-ip>, and C<capability>, C<port>, of
C<id> and C<descr>, and C<vlan>, of C<vlan-id> and C<pvid>, every value
a list of hash refs of C<value>, and for IDs, C<type>. Returns an array
ref of neighbors, or undef if it is not JSON.

    my $neighbors = parse_lldpcli($json);

=cut

sub parse_lldpcli {
	my ($text) = @_;

	my $decoded = eval { JSON->new->decode( $text // '' ) };
	return undef if ref($decoded) ne 'HASH';
	my @neighbors;
	foreach my $lldp ( @{ _list( $decoded->{lldp} ) } ) {
		foreach my $interface ( @{ _list( ( _hash($lldp) )->{interface} ) } ) {
			$interface = _hash($interface);
			my $chassis    = _hash( _list( $interface->{chassis} )->[0] );
			my $port       = _hash( _list( $interface->{port} )->[0] );
			my $chassis_id = _hash( _list( $chassis->{id} )->[0] );
			my $port_id    = _hash( _list( $port->{id} )->[0] );
			my ( $pvid, @vlans );
			foreach my $vlan ( map { _hash($_) } @{ _list( $interface->{vlan} ) } ) {
				my $id = $vlan->{'vlan-id'};
				next if !defined($id) || $id !~ /\A[0-9]+\z/;
				push( @vlans, $id + 0 );
				$pvid //= $id + 0 if _true( $vlan->{pvid} );
			}
			my @capabilities
				= map { lc( $_->{type} // '' ) }
				grep { _true( $_->{enabled} ) } map { _hash($_) } @{ _list( $chassis->{capability} ) };
			push(
				@neighbors,
				neighbor_item(
					interface            => _value( $interface->{name} ),
					protocol             => _value( $interface->{via} ),
					source               => 'lldpd',
					chassis_id           => $chassis_id->{value},
					chassis_id_type      => $chassis_id->{type},
					system_name          => _value( $chassis->{name} ),
					system_description   => _value( $chassis->{descr} ),
					port_id              => $port_id->{value},
					port_id_type         => $port_id->{type},
					port_description     => _value( $port->{descr} ),
					vlan_id              => $pvid,
					vlans                => \@vlans,
					management_addresses => [ map { _hash($_)->{value} } @{ _list( $chassis->{'mgmt-ip'} ) } ],
					capabilities         => \@capabilities,
				)
			);
		} ## end foreach my $interface ( @{ _list( ( _hash($lldp...)))})
	} ## end foreach my $lldp ( @{ _list( $decoded->{lldp} )...})

	return \@neighbors;
} ## end sub parse_lldpcli

=head2 parse_networkctl

Parses C<networkctl lldp --json=short>, a C<Neighbors> list of
interfaces, each with C<InterfaceName> and its own C<Neighbors> list,
each with C<ChassisID>, C<RawChassisID>, whose first byte is the ID's
subtype, C<PortID>, C<RawPortID>, C<PortDescription>, C<SystemName>,
C<SystemDescription>, C<EnabledCapabilities>, a bit mask, C<PortVLANID>,
and C<ManagementAddresses>, where it has them. Returns an array ref of
neighbors, or undef if it is not JSON.

    my $neighbors = parse_networkctl($json);

=cut

sub parse_networkctl {
	my ($text) = @_;

	my $decoded = eval { JSON->new->decode( $text // '' ) };
	return undef if ref($decoded) ne 'HASH';
	my @neighbors;
	foreach my $interface ( map { _hash($_) } @{ _list( $decoded->{Neighbors} ) } ) {
		foreach my $neighbor ( map { _hash($_) } @{ _list( $interface->{Neighbors} ) } ) {
			my $mask = $neighbor->{EnabledCapabilities};
			my @capabilities;
			if ( defined($mask) && $mask =~ /\A[0-9]+\z/ ) {
				@capabilities = map { $CAPABILITY_BITS[$_] } grep { $mask & ( 1 << $_ ) } 0 .. $#CAPABILITY_BITS;
			}
			my $vlan = $neighbor->{PortVLANID} // $neighbor->{VlanID};
			push(
				@neighbors,
				neighbor_item(
					interface            => $interface->{InterfaceName},
					protocol             => 'lldp',
					source               => 'networkd',
					chassis_id           => $neighbor->{ChassisID},
					chassis_id_type      => $CHASSIS_ID_TYPES{ _list( $neighbor->{RawChassisID} )->[0] // '' },
					system_name          => $neighbor->{SystemName},
					system_description   => $neighbor->{SystemDescription},
					port_id              => $neighbor->{PortID},
					port_id_type         => $PORT_ID_TYPES{ _list( $neighbor->{RawPortID} )->[0] // '' },
					port_description     => $neighbor->{PortDescription},
					vlan_id              => ( defined($vlan) && $vlan =~ /\A[0-9]+\z/ ? $vlan + 0     : undef ),
					vlans                => ( defined($vlan) && $vlan =~ /\A[0-9]+\z/ ? [ $vlan + 0 ] : [] ),
					management_addresses => [ grep { !ref($_) } @{ _list( $neighbor->{ManagementAddresses} ) } ],
					capabilities         => \@capabilities,
				)
			);
		} ## end foreach my $neighbor ( map { _hash($_) } @{ _list...})
	} ## end foreach my $interface ( map { _hash($_) } @{ _list...})

	return \@neighbors;
} ## end sub parse_networkctl

=head2 parse_nmcli

Parses C<nmcli -t -m multiline -f all device lldp list>, lines such as
C<NEIGHBOR[0].DEVICE:eth0>, of C<DEVICE>, C<CHASSIS-ID>,
C<CHASSIS-ID-TYPE>, C<PORT-ID>, C<PORT-ID-TYPE>, C<PORT-DESCRIPTION>,
C<SYSTEM-NAME>, C<SYSTEM-DESCRIPTION>, C<SYSTEM-CAPABILITIES>, such as
C<20 (mac-bridge,router)>, C<IEEE-802-1-PVID>, C<IEEE-802-1-VID>, and
C<MANAGEMENT-ADDRESSES>, where it has them, a C<--> value meaning none.
Colons and backslashes in values are escaped with a backslash. Returns
an array ref of neighbors.

    my $neighbors = parse_nmcli($text);

=cut

sub parse_nmcli {
	my ($text) = @_;

	my %by_index;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\ANEIGHBOR\[([0-9]+)\]\.([A-Z0-9-]+):(.*)\z/;
		my ( $index, $field, $value ) = ( $1, $2, $3 );
		$value =~ s/\\(.)/$1/g;
		$value =~ s/\A\s+|\s+\z//g;
		next if $value eq '' || $value eq '--';
		$by_index{$index}{$field} = $value;
	}

	my @neighbors;
	foreach my $index ( sort { $a <=> $b } keys(%by_index) ) {
		my $fields       = $by_index{$index};
		my ($names)      = ( $fields->{'SYSTEM-CAPABILITIES'} // '' ) =~ /\((.*?)\)/;
		my @capabilities = map { $CAPABILITY_NAMES{$_} // $_ } grep { $_ ne '' } split( /\s*,\s*/, $names // '' );
		my $pvid         = $fields->{'IEEE-802-1-PVID'};
		my @vlans        = grep { /\A[0-9]+\z/ } split( /\s*,\s*/, $fields->{'IEEE-802-1-VID'} // '' );
		push(
			@neighbors,
			neighbor_item(
				interface            => $fields->{DEVICE},
				protocol             => 'lldp',
				source               => 'NetworkManager',
				chassis_id           => $fields->{'CHASSIS-ID'},
				chassis_id_type      => _id_type( $fields->{'CHASSIS-ID-TYPE'}, \%CHASSIS_ID_TYPES ),
				system_name          => $fields->{'SYSTEM-NAME'},
				system_description   => $fields->{'SYSTEM-DESCRIPTION'},
				port_id              => $fields->{'PORT-ID'},
				port_id_type         => _id_type( $fields->{'PORT-ID-TYPE'}, \%PORT_ID_TYPES ),
				port_description     => $fields->{'PORT-DESCRIPTION'},
				vlan_id              => ( defined($pvid) && $pvid =~ /\A[0-9]+\z/ ? $pvid + 0 : undef ),
				vlans                => [ map { $_ + 0 } @vlans ],
				management_addresses => [ split( /\s*,\s*/, $fields->{'MANAGEMENT-ADDRESSES'} // '' ) ],
				capabilities         => \@capabilities,
			)
		);
	} ## end foreach my $index ( sort { $a <=> $b } keys(%by_index...))

	return \@neighbors;
} ## end sub parse_nmcli

=head2 neighbor_item

Makes a neighbor item from what a source found, as named in
L</collect>, C<vlans>, C<management_addresses>, and C<capabilities>
being array refs. Lower cases the protocol, turning C<CDPv1> and
C<CDPv2> into C<cdp>, the ID types, and a MAC chassis or port ID, and
sorts and dedups the lists.

    neighbor_item( interface => 'eth0', protocol => 'LLDP', chassis_id => '00:11:22:AA:BB:CC', chassis_id_type => 'mac', ... );

=cut

sub neighbor_item {
	my (%found) = @_;

	my $protocol = lc( $found{protocol} // 'lldp' );
	$protocol =~ s/\Acdpv[0-9]+\z/cdp/;
	my %item = (
		interface => $found{interface},
		protocol  => $protocol,
		source    => $found{source},
		(
			map { $_ => _text( $found{$_} ) }
				qw(chassis_id system_name system_description port_id port_description)
		),
		chassis_id_type      => ( defined( $found{chassis_id_type} ) ? lc( $found{chassis_id_type} ) : undef ),
		port_id_type         => ( defined( $found{port_id_type} )    ? lc( $found{port_id_type} )    : undef ),
		vlan_id              => $found{vlan_id},
		management_addresses => _join( $found{management_addresses} ),
		capabilities         => _join( [ map { lc($_) } @{ $found{capabilities} // [] } ] ),
		raw                  => { vlans => _join( [ sort { $a <=> $b } @{ $found{vlans} // [] } ] ) },
	);
	foreach my $id (qw(chassis_id port_id)) {
		( my $kind = $id ) =~ s/_id\z/_id_type/;
		$item{$id} = lc( $item{$id} ) if defined( $item{$id} ) && ( $item{$kind} // '' ) eq 'mac';
	}

	return \%item;
} ## end sub neighbor_item

# _id_type
#
# Turns an ID type as nmcli gives it, a subtype number, possibly with its
# name after it, or a name, into the words used here.
#
# Args...
#   - type :: Such as '4', '4 (mac-address)', or 'mac-address'.
#   - types :: Hash ref of subtype numbers to words.
#
# Returns the word, or undef.
#
# Example...
#   _id_type( '4 (mac-address)', \%CHASSIS_ID_TYPES );    # 'mac'
sub _id_type {
	my ( $type, $types ) = @_;

	return undef        if !defined($type);
	return $types->{$1} if $type =~ /\A\s*([0-9]+)/;
	return 'mac'        if $type =~ /mac/i;
	return 'ifname'     if $type =~ /interface.?name|ifname/i;
	return 'ifalias'    if $type =~ /alias/i;
	return 'ip'         if $type =~ /network.?address|\bip\b/i;
	return 'local'      if $type =~ /local/i;

	return lc($type);
} ## end sub _id_type

# _join
#
# Sorts, dedups, and comma joins a list, leaving out empty values.
#
# Args...
#   - list :: Array ref, may be undef.
#
# Returns the joined string, or undef if there is nothing in it.
#
# Example...
#   _join( [ 'router', 'bridge', 'bridge' ] );    # 'bridge,router'
sub _join {
	my ($list) = @_;

	my %seen;
	my @values = grep { defined($_) && $_ ne '' && !$seen{$_}++ } map { _text($_) } @{ $list // [] };
	return undef if !@values;
	@values = sort { $a =~ /\A[0-9]+\z/ && $b =~ /\A[0-9]+\z/ ? $a <=> $b : $a cmp $b } @values;

	return join( ',', @values );
} ## end sub _join

# _value
#
# Returns the value of a lldpcli json0 field, an array ref of hash refs of
# value, or the string itself.
#
# Args...
#   - field :: Such as [ { value => 'eth0' } ] or 'LLDP'.
#
# Returns the first value, or undef.
#
# Example...
#   _value( [ { value => 'core-sw1' } ] );    # 'core-sw1'
sub _value {
	my ($field) = @_;

	return $field if !ref($field);
	return _hash( _list($field)->[0] )->{value};
}

# _list
#
# Returns a value as an array ref, so decoded JSON can be walked without
# checking each step. A hash or plain value is made a list of one.
#
# Args...
#   - value :: Anything.
#
# Returns the value if an array ref, else an array ref of it, empty for
# undef or a ref that is neither an array nor a hash.
#
# Example...
#   _list( { value => 1 } );    # [ { value => 1 } ]
sub _list {
	my ($value) = @_;

	return $value   if ref($value) eq 'ARRAY';
	return [$value] if ref($value) eq 'HASH' || ( defined($value) && !ref($value) );
	return [];
}

# _hash
#
# Returns a value as a hash ref, so decoded JSON can be walked without
# checking each step.
#
# Args...
#   - value :: Anything.
#
# Returns the value if a hash ref, else an empty hash ref.
#
# Example...
#   _hash( { chassis => {} } );    # { chassis => {} }
#   _hash( [] );                   # {}
sub _hash {

	my ($value) = @_;

	return ref($value) eq 'HASH' ? $value : {};
}

# _true
#
# Returns 1 if a JSON value is true, as a JSON boolean, 1, or 'true'.
#
# Args...
#   - value :: Anything.
#
# Returns 1 or 0.
#
# Example...
#   _true('true');    # 1
sub _true {
	my ($value) = @_;

	return 0              if !defined($value);
	return $value ? 1 : 0 if JSON::is_bool($value);

	return $value =~ /\A\s*(?:1|true|yes)\s*\z/i ? 1 : 0;
}

# _text
#
# Trims a string, returning undef for nothing.
#
# Args...
#   - value :: A string or undef.
#
# Returns the trimmed string or undef.
#
# Example...
#   _text(' core-sw1 ');    # 'core-sw1'
sub _text {
	my ($value) = @_;

	return undef if !defined($value) || ref($value);
	$value =~ s/\A\s+|\s+\z//g;

	return $value eq '' ? undef : $value;
}

1;
