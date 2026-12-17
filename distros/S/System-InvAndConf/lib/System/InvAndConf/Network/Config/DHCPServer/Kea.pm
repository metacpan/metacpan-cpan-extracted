package System::InvAndConf::Network::Config::DHCPServer::Kea;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                 qw(-no_match_vars);
use Digest::MD5                                             qw(md5);
use JSON                                                    qw();
use System::InvAndConf::Util                                qw();
use System::InvAndConf::Steps                               qw();
use System::InvAndConf::Network::IP                         qw();
use System::InvAndConf::Shares::Config                      qw();
use System::InvAndConf::Network::Inventory::DHCPServer::Kea qw();

=head1 NAME

System::InvAndConf::Network::Config::DHCPServer::Kea - setting Kea's subnets and reservations up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Per family, the plan kind, Kea's binary, main config, its top key, the
# subnet key, and the file of the tool's own, named NAME-ours with NAME
# from System::InvAndConf::Util::tool_name.
our %FAMILY = (
	inet => {
		kind    => 'kea4',
		binary  => 'kea-dhcp4',
		file    => 'kea-dhcp4.conf',
		top     => 'Dhcp4',
		subnets => 'subnet4',
		ours    => 'subnet4.json',
	},
	inet6 => {
		kind    => 'kea6',
		binary  => 'kea-dhcp6',
		file    => 'kea-dhcp6.conf',
		top     => 'Dhcp6',
		subnets => 'subnet6',
		ours    => 'subnet6.json',
	},
);

# Per family, the option-data name of each scope setting.
our %OPTION_NAMES = (
	inet  => { routers     => 'routers',     dns_servers => 'domain-name-servers', domain => 'domain-name' },
	inet6 => { dns_servers => 'dns-servers', domain => 'domain-search' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Config::DHCPServer::Kea;

    my $facts = System::InvAndConf::Network::Config::DHCPServer::Kea->facts( running => { 'kea-dhcp4' => 1 } );

=head1 DESCRIPTION

The Kea part of L<System::InvAndConf::Network::Config::DHCPServer>, see
there for what it does. The config dir is the first of
C<@System::InvAndConf::Network::Inventory::DHCPServer::Kea::CONF_DIRS>
with C<kea-dhcp4.conf> or C<kea-dhcp6.conf>.

For IPv6 clients not behind a relay, Kea needs to know the interface a
subnet is on to pick it, so give C<interface>.

=head1 METHODS

=head2 facts

Returns a hash ref of C<dir>, the config dir, and C<families>, C<inet>
and C<inet6> to hash refs of C<main_path>, C<main>, its text, or undef
if not there, C<ours_path>, C<ours>, its text, or undef, C<installed>, 1
if Kea's binary for it is in the PATH, and C<running>, 1 if it runs.

- running :: Hash ref of the command names running to 1.

    my $facts = System::InvAndConf::Network::Config::DHCPServer::Kea->facts( running => {} );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my @dirs = @System::InvAndConf::Network::Inventory::DHCPServer::Kea::CONF_DIRS;
	my ($dir) = grep {
		my $candidate = $_;
		grep { -f System::InvAndConf::Util::root_path( $candidate . '/' . $_->{file} ) } values(%FAMILY)
	} @dirs;
	$dir //= $dirs[0];

	my %facts = ( dir => $dir, families => {} );
	foreach my $family ( keys(%FAMILY) ) {
		my $info      = $FAMILY{$family};
		my $ours_path = $dir . '/' . System::InvAndConf::Util::tool_name() . '-' . $info->{ours};
		$facts{families}{$family} = {
			main_path => $dir . '/' . $info->{file},
			main      => System::InvAndConf::Util::read_raw( $dir . '/' . $info->{file} ),
			ours_path => $ours_path,
			ours      => System::InvAndConf::Util::read_raw($ours_path),
			installed => ( defined( System::InvAndConf::Util::find_in_path( $info->{binary} ) ) ? 1 : 0 ),
			running   => ( $opts{running}{ $info->{binary} }                                    ? 1 : 0 ),
		};
	} ## end foreach my $family ( keys(%FAMILY) )

	return \%facts;
} ## end sub facts

=head2 plan_steps

Works out the steps for each family, for
L<System::InvAndConf::Network::Config::DHCPServer/plan>. A family with
no scopes, whose main config does not include the file of DangerNoodle's
own, is left alone.

- config :: The config, normalized.

- facts :: The facts, with these under C<kea>.

- skip :: Code ref called with the kind, name, why, and 1 if it fails the
plan, for each thing skipped.

Returns a list of steps.

    my @steps = System::InvAndConf::Network::Config::DHCPServer::Kea->plan_steps(
        config => $config, facts => $facts, skip => $skip );

=cut

sub plan_steps {
	my ( $class, %opts ) = @_;

	my ( $config, $skip ) = @opts{qw(config skip)};
	my $kea = $opts{facts}{kea};
	my @steps;
	foreach my $family (qw(inet inet6)) {
		my $info    = $FAMILY{$family};
		my $kind    = $info->{kind};
		my $found   = $kea->{families}{$family};
		my $refused = sub { $skip->( $kind, $_[0], $_[1], 1 ) };
		my @subnets = sort( grep { ( /:/ ? q{inet6} : q{inet} ) eq $family } keys( %{ $config->{scopes} } ) );
		my @names   = sort( grep { ( $config->{reservations}{$_}{ip} =~ /:/ ? q{inet6} : q{inet} ) eq $family }
				keys( %{ $config->{reservations} } ) );
		my $where = locate( $found->{main} // '', $info->{top}, $info->{subnets}, $found->{ours_path} );
		next if !@subnets && !$where->{included};

		if ( !defined( $found->{main} ) ) {
			$refused->( $info->{file}, 'is not there in ' . $kea->{dir} );
			next;
		}
		if ( !$found->{installed} ) {
			$refused->( $info->{binary}, 'is not installed, install it via System::InvAndConf::Packages::Config' );
			next;
		}

		# The main config, the file of DangerNoodle's own read as empty, so
		# what is left is what others set.
		( my $others_text = $found->{main} ) =~ s/<\?include\s+"\Q$found->{ours_path}\E"\s*\?>/[]/g;
		my $decoded = eval { System::InvAndConf::Network::Inventory::DHCPServer::Kea::decode_conf( $others_text, 0 ) };
		my $top     = ref($decoded) eq 'HASH' ? $decoded->{ $info->{top} } : undef;
		if ( ref($top) ne 'HASH' ) {
			$refused->( $found->{main_path}, 'could not be read, or has no ' . $info->{top} );
			next;
		}
		if ( defined( $top->{'config-control'} ) ) {
			$refused->( $found->{main_path}, 'uses a config-control config backend, which subnets come from' );
			next;
		}
		if ( !$where->{included} && @{ _array( $top->{ $info->{subnets} } ) } ) {
			$refused->(
				$found->{main_path},
				'lists subnets in ' . $info->{subnets} . ', move them into the config, then empty it'
			);
			next;
		}

		# The subnets and ids of shared networks, the interfaces listened on,
		# and what global reservations hold.
		my ( @shared_subnets, %ids_used );
		foreach my $shared_network ( grep { ref($_) eq 'HASH' } @{ _array( $top->{'shared-networks'} ) } ) {
			foreach my $subnet ( grep { ref($_) eq 'HASH' } @{ _array( $shared_network->{ $info->{subnets} } ) } ) {
				$ids_used{ $subnet->{id} } = 1 if defined( $subnet->{id} );
				push( @shared_subnets, [ lc( $subnet->{subnet} // '' ), $shared_network->{name} // '' ] );
			}
		}
		my %listened = map { ( split( m{/}, $_ ) )[0] => 1 }
			grep { defined($_) && !ref($_) } @{ _array( ( $top->{'interfaces-config'} // {} )->{interfaces} ) };
		my %global;
		foreach my $host ( grep { ref($_) eq 'HASH' } @{ _array( $top->{reservations} ) } ) {
			foreach my $value ( $host->{'ip-address'}, @{ _array( $host->{'ip-addresses'} ) },
				$host->{'hw-address'}, $host->{'client-id'}, $host->{duid} )
			{
				$global{ lc( System::InvAndConf::Network::IP::canonical_ip($value) // $value ) } = 1
					if defined($value) && !ref($value);
			}
		}

		my %entries;
		foreach my $subnet (@subnets) {
			my $scope = $config->{scopes}{$subnet};
			my ($shared)
				= grep { System::InvAndConf::Network::IP::subnets_overlap( $subnet, $_->[0] ) } @shared_subnets;
			if ( defined($shared) ) {
				$refused->(
					$subnet,
					'overlaps '
						. $shared->[0]
						. ' of the shared network '
						. $shared->[1] . ' in '
						. $found->{main_path}
				);
				next;
			} ## end if ( defined($shared) )
			if ( defined( $scope->{interface} ) && !$listened{'*'} && !$listened{ $scope->{interface} } ) {
				$refused->(
					$subnet,
					'is on '
						. $scope->{interface}
						. ', which interfaces-config in '
						. $found->{main_path}
						. ' does not listen on'
				);
				next;
			} ## end if ( defined( $scope->{interface} ) && !$listened...)
			my $id = subnet_id($subnet);
			if ( $ids_used{$id} ) {
				$refused->(
					$subnet,
					'gets the subnet id ' . $id . ', which another subnet in ' . $found->{main_path} . ' has'
				);
				next;
			}
			$ids_used{$id}    = 1;
			$entries{$subnet} = subnet_entry( $family, $subnet, $scope, $id );
		} ## end foreach my $subnet (@subnets)

		foreach my $name (@names) {
			my $host = $config->{reservations}{$name};
			my ($subnet) = grep { System::InvAndConf::Network::IP::in_subnet( $host->{ip}, $_ ) } @subnets;
			if ( !defined( $entries{$subnet} ) ) {
				$refused->( $name, 'is in the scope ' . $subnet . ', which was refused' );
				next;
			}
			my @clashes = grep { defined( $host->{$_} ) && $global{ lc( $host->{$_} ) } } qw(ip mac client_id);
			if (@clashes) {
				$refused->(
					$name,
					'has the same '
						. join( ' and ', @clashes )
						. ' as a global reservation in '
						. $found->{main_path}
				);
				next;
			} ## end if (@clashes)
			push( @{ $entries{$subnet}{reservations} }, reservation_entry( $family, $name, $host ) );
		} ## end foreach my $name (@names)

		my $content
			= System::InvAndConf::Util::managed_header('//') . "\n"
			. JSON->new->canonical->pretty->encode(
				[ map { $entries{$_} } grep { defined( $entries{$_} ) } @subnets ] );
		my @files = System::InvAndConf::Steps::file_step(
			path    => $found->{ours_path},
			current => $found->{ours},
			content => $content
		);
		if ( !$where->{included} ) {
			my $main = add_include( $found->{main}, $info->{top}, $info->{subnets}, $found->{ours_path} );
			if ( !defined($main) ) {
				$refused->(
					$found->{main_path},
					'has no empty '
						. $info->{subnets} . ' or '
						. $info->{top}
						. ' to put the include in, add "'
						. $info->{subnets}
						. '": <?include "'
						. $found->{ours_path}
						. '"?> by hand'
				);
				next;
			} ## end if ( !defined($main) )
			push(
				@files,
				System::InvAndConf::Steps::file_step(
					path    => $found->{main_path},
					current => $found->{main},
					content => $main
				)
			);
		} ## end if ( !$where->{included} )
		next if !@files;

		push( @steps, map { +{ %{$_}, kind => $kind, group => $kind, item => $_->{path} } } @files );
		push(
			@steps,
			{
				name    => 'check',
				kind    => $kind,
				group   => $kind,
				item    => $info->{binary},
				summary => 'check the config via ' . $info->{binary} . ' -t',
				command => [ $info->{binary}, '-t', $found->{main_path} ],
				check   => 1,
			}
		);
		if ( $found->{running} ) {
			push(
				@steps,
				{
					name    => 'reload',
					kind    => $kind,
					group   => $kind,
					item    => $info->{binary},
					summary => 'tell ' . $info->{binary} . ' to reload its config',
					command => [ 'pkill', '-HUP', '-x', $info->{binary} ],
				}
			);
		} else {
			$skip->( $kind, $info->{binary}, 'is not running, the config takes effect when it starts', 0 );
		}
	} ## end foreach my $family (qw(inet inet6))

	return @steps;
} ## end sub plan_steps

=head1 FUNCTIONS

=head2 subnet_id

Works out a subnet's Kea id from the subnet, the first 31 bits of its
MD5, so it is the same each time and does not change as other subnets
come and go. Returns the id, from 1.

    subnet_id('192.0.2.0/24');

=cut

sub subnet_id {
	my ($subnet) = @_;

	return ( unpack( 'N', md5($subnet) ) & 0x7fffffff ) || 1;
}

=head2 subnet_entry

Builds the Kea subnet of a scope, its reservations empty.

- family :: C<inet> or C<inet6>.

- subnet :: The subnet as CIDR.

- scope :: The scope's hash ref, normalized.

- id :: Its id.

    subnet_entry( 'inet', '192.0.2.0/24', { ranges => ['192.0.2.100-192.0.2.200'], lease_time => 3600 }, 7 );
    # { id => 7, subnet => '192.0.2.0/24', pools => [ { pool => '192.0.2.100 - 192.0.2.200' } ],
    #   'option-data' => [], 'valid-lifetime' => 3600, reservations => [] }

=cut

sub subnet_entry {
	my ( $family, $subnet, $scope, $id ) = @_;

	my %entry = (
		id            => $id,
		subnet        => $subnet,
		pools         => [ map { { pool => join( ' - ', split( /-/, $_ ) ) } } @{ $scope->{ranges} // [] } ],
		'option-data' => [],
		reservations  => [],
	);
	foreach my $setting (qw(routers dns_servers domain)) {
		next if !defined( $scope->{$setting} );
		my $data = ref( $scope->{$setting} ) ? join( ', ', @{ $scope->{$setting} } ) : $scope->{$setting};
		push( @{ $entry{'option-data'} }, { name => $OPTION_NAMES{$family}{$setting}, data => $data } );
	}
	$entry{'valid-lifetime'}     = $scope->{lease_time}     if defined( $scope->{lease_time} );
	$entry{'max-valid-lifetime'} = $scope->{max_lease_time} if defined( $scope->{max_lease_time} );
	$entry{interface}            = $scope->{interface}      if defined( $scope->{interface} );

	return \%entry;
} ## end sub subnet_entry

=head2 reservation_entry

Builds the Kea reservation of a host, by C<hw-address>, else
C<client-id> for IPv4 or C<duid> for IPv6.

- family :: C<inet> or C<inet6>.

- name :: The host name.

- host :: Its hash ref, normalized.

    reservation_entry( 'inet', 'printer', { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } );
    # { hostname => 'printer', 'hw-address' => '52:54:00:12:34:56', 'ip-address' => '192.0.2.5' }

=cut

sub reservation_entry {
	my ( $family, $name, $host ) = @_;

	my %entry = ( hostname => $name );
	if ( defined( $host->{mac} ) ) {
		$entry{'hw-address'} = $host->{mac};
	} elsif ( $family eq 'inet' ) {
		$entry{'client-id'} = $host->{client_id};
	} else {
		$entry{duid} = $host->{client_id};
	}
	if ( $family eq 'inet' ) {
		$entry{'ip-address'} = $host->{ip};
	} else {
		$entry{'ip-addresses'} = [ $host->{ip} ];
	}

	return \%entry;
} ## end sub reservation_entry

=head2 locate

Finds where things are in Kea's config text, skipping comments and what
is in strings, as JSON with comments can not be edited by a regex alone.
Only the top level of the C<Dhcp4> or C<Dhcp6> object is looked at, so a
C<subnet4> of a shared network is not mistaken for the one at the top.

- text :: The config.

- top :: C<Dhcp4> or C<Dhcp6>.

- subnets :: C<subnet4> or C<subnet6>.

- ours :: The path of the file of DangerNoodle's own.

Returns a hash ref of...

- top_open :: The offset just past the C<{> of the top object.

- subnets_key :: 1 if the top object has the subnets key.

- subnets :: If its value is an array, a hash ref of the C<open> and
C<close> offsets of it, the close being just past the C<]>, and
C<items>, 1 if it has anything in it, else 0.

- included :: 1 if its value is an include of C<ours>.

Each is undef if not found.

    locate( qq{{ "Dhcp4": { "subnet4": [ ] } }}, 'Dhcp4', 'subnet4', '/etc/kea/dangernoodle-subnet4.json' );
    # { top_open => 12, subnets_key => 1, subnets => { open => 24, close => 27, items => 0 }, included => undef }

=cut

sub locate {
	my ( $text, $top, $subnets, $ours ) = @_;

	my %found = ( top_open => undef, subnets_key => undef, subnets => undef, included => undef );
	# the containers open, each a hash ref of the key it is the value of
	my @open;
	my $last_string;
	my $key;
	# Whether the container now open is the top object, the root object
	# being the first.
	my $in_top = sub { @open == 2 && ( $open[1]{key} // '' ) eq $top };
	while (
		$text =~ m{\G(?:\s+|//[^\n]*|\#[^\n]*|/\*.*?\*/
			|("(?:[^"\\]|\\.)*")
			|<\?include\s+"([^"]*)"\s*\?>
			|([{\[])
			|([}\]])
			|(:)
			|([^\s"{}\[\]:/\#,]+)|.)}gcsx
		)
	{
		if ( defined($1) ) {
			$last_string = substr( $1, 1, -1 );
			$open[-1]{items} = 1 if @open;
		} elsif ( defined($5) ) {
			$key = $last_string;
			$found{subnets_key} = 1 if $in_top->() && ( $key // '' ) eq $subnets;
		} elsif ( defined($2) ) {
			$found{included} = 1 if $in_top->() && ( $key // '' ) eq $subnets && $2 eq $ours;
			$open[-1]{items} = 1 if @open;
			$key             = undef;
		} elsif ( defined($3) ) {
			$open[-1]{items} = 1 if @open;
			push( @open, { key => $key, open => $-[3], kind => $3 } );
			$found{top_open} = $+[3] if $3 eq '{' && $in_top->();
			$key = undef;
		} elsif ( defined($4) ) {
			my $closed = pop(@open);
			if ( $in_top->() && ( $closed->{key} // '' ) eq $subnets && $closed->{kind} eq '[' ) {
				$found{subnets} = { open => $closed->{open}, close => $+[4], items => $closed->{items} ? 1 : 0 };
			}
			$key = undef;
		} elsif ( defined($6) ) {
			# a number, true, false, or null
			$open[-1]{items} = 1 if @open;
		}
	} ## end while ( $text =~ m{\G(?:\s+|//[^\n]*|\#[^\n]*|/\*.*?\*/ )})

	return \%found;
} ## end sub locate

=head2 add_include

Edits Kea's config text to include the file of DangerNoodle's own as
the top object's subnets, in place of an empty array, else as the first
key of the top object. Returns the new text, or undef if it can not be
done, as for subnets that are not an empty array, or no top object.

- text :: The config.

- top :: C<Dhcp4> or C<Dhcp6>.

- subnets :: C<subnet4> or C<subnet6>.

- ours :: The path of the file of DangerNoodle's own.

    add_include( qq{{ "Dhcp4": { "subnet4": [] } }}, 'Dhcp4', 'subnet4', '/etc/kea/dangernoodle-subnet4.json' );
    # qq{{ "Dhcp4": { "subnet4": <?include "/etc/kea/dangernoodle-subnet4.json"?> } }}

=cut

sub add_include {
	my ( $text, $top, $subnets, $ours ) = @_;

	my $where   = locate( $text, $top, $subnets, $ours );
	my $include = '<?include "' . $ours . '"?>';
	if ( defined( $where->{subnets} ) ) {
		return undef if $where->{subnets}{items};
		substr( $text, $where->{subnets}{open}, $where->{subnets}{close} - $where->{subnets}{open}, $include );
		return $text;
	}
	return undef if $where->{subnets_key} || !defined( $where->{top_open} );
	substr( $text, $where->{top_open}, 0, "\n    \"" . $subnets . '": ' . $include . ',' );

	return $text;
} ## end sub add_include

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

1;
