package System::InvAndConf::Network::Config::rcconf;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Network::Config qw();
use System::InvAndConf::Network::IP     qw();
use System::InvAndConf::Steps           qw();
use System::InvAndConf::Util            qw();

=head1 NAME

System::InvAndConf::Network::Config::rcconf - setting FreeBSD's network up through rc.conf

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the vars go.
our $RC_CONF = '/etc/rc.conf';

# The capability flags ifconfig sets, with a - to clear, so they are told
# from other words, and the ethtool feature names that mean each.
our %CAPABILITY_FLAGS = map { $_ => 1 }
	qw(rxcsum txcsum rxcsum6 txcsum6 tso tso4 tso6 lro vlanmtu vlanhwtag vlanhwfilter vlanhwtso vlanhwcsum
	wol wol_ucast wol_mcast wol_magic polling txtls mextpg hwstats stickyarp);
our %FEATURE_FLAGS = (
	'rx-checksumming'          => ['rxcsum'],
	'tx-checksumming'          => ['txcsum'],
	'tcp-segmentation-offload' => ['tso'],
	'large-receive-offload'    => ['lro'],
	'rx-vlan-offload'          => ['vlanhwtag'],
	'tx-vlan-offload'          => ['vlanhwtag'],
	'rx-vlan-filter'           => ['vlanhwfilter'],
);

# The prefix of the static route names this module owns.
our $ROUTE_PREFIX = 'dn_';

# A rc.conf setting, its name, its value double quoted, single quoted, or
# bare, and any comment after it with the space before it.
our $RC_SETTING = qr/\A\s*([A-Za-z_][A-Za-z0-9_]*)=(?:"([^"]*)"|'([^']*)'|([^\s#]*))(\s*#.*?)?\s*\z/;

=head1 DESCRIPTION

The FreeBSD backend of L<System::InvAndConf::Network::Config>. For each interface
in the config it sets the rc.conf vars below, removing the ones it owns
for an interface that is absent, and leaves every other line of
C</etc/rc.conf> as it is. Then C<service netif cloneup> if a cloned
interface is to be made, C<service netif restart> for each interface
whose vars changed, members first, and C<route> commands for the
gateways and static routes that changed. C<service routing restart> is
not used, as it flushes every route, a default one DHCP set included. A
default router taken out of rc.conf is left in place until the next
boot.

- physical :: C<ifconfig_NAME> with C<inet ADDRESS> and C<mtu>, or
C<DHCP>, C<ifconfig_NAME_aliasN> for more IPv4 addresses,
C<ifconfig_NAME_ipv6> and C<ifconfig_NAME_ipv6_aliasN> for IPv6 ones.
A member with no entry of its own gets C<up>. A C<description>, C<-arp>,
and the link settings as C<media>, C<mediaopt>, and the capability
flags go in the same var, see L</parse_ifconfig_words>.

Words in a var this module does not set, such as media or a flag not
in the config, are carried through as they are, and a var that means
the same in another form, C<netmask 255.255.252.0> for C</22>, say, is
left alone, so a hand written rc.conf is not rewritten and its
interfaces not restarted for nothing.

- bond :: A lagg, in C<cloned_interfaces>, with C<laggproto> and its
C<laggport>s first in C<ifconfig_laggN>, then its addresses as above.
Must be named C<laggN>. Modes lagg has no equal of fail.

- vlan :: C<vlans_PARENT> listing its ID and C<ifconfig_PARENT_ID> for
its addresses. Must be named C<PARENT.ID>.

- bridge :: In C<cloned_interfaces>, with C<addm> for each member, and
C<stp> for each when wanted, in C<ifconfig_bridgeN>. Must be named
C<bridgeN>.

- gateways :: C<defaultrouter> and C<ipv6_defaultrouter>.

- routes :: Named C<dn_N> in C<static_routes> or C<ipv6_static_routes>,
other names there kept, each as C<route_dn_N> or C<ipv6_route_dn_N>.

=head1 METHODS

=head2 plan

Adds the steps for the config to the planning state, see
L<System::InvAndConf::Network::Config/plan>.

=cut

sub plan {
	my ( $class, $state ) = @_;

	my $config = $state->{config};
	my $facts  = $state->{facts};
	my $plan   = $state->{plan};
	my %live   = map { $_->{name} => $_ } @{ $facts->{network}{interfaces} // [] };

	my $original = System::InvAndConf::Util::read_raw($RC_CONF);
	my $vars     = parse_rc_conf( $original // '' );
	my %set;
	my %unset;
	my @restart;
	my @cloned = grep { $_ ne '' } split( /\s+/, $vars->{cloned_interfaces} // '' );
	my %cloned = map  { $_ => 1 } @cloned;
	my %vlans_of;
	my $routing_changed = 0;

	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		my $entry = $config->{interfaces}{$name};
		my $kind  = $entry->{kind};
		my $var   = _ifconfig_var($name);

		my @owned = grep { /\A\Q$var\E(?:_alias[0-9]+|_ipv6(?:_alias[0-9]+)?)?\z/ } keys( %{$vars} );
		if ( $entry->{state} eq 'absent' ) {
			$unset{$_} = 1 foreach @owned;
			delete( $cloned{$name} );
			if ( $kind eq 'vlan' && $name =~ /\A(.+)\.([0-9]+)\z/ ) {
				$vlans_of{$1} //= { map { $_ => 1 } split( /\s+/, $vars->{ 'vlans_' . _var_name($1) } // '' ) };
				delete( $vlans_of{$1}{$2} );
			}
			if ( defined( $live{$name} ) && $kind ne 'physical' ) {
				_add( $state, $name, 'destroy ' . $name, [ 'ifconfig', $name, 'destroy' ] );
			} elsif ( defined( $live{$name} ) ) {
				push( @restart, $name );
			}
			push( @{ $plan->{touches} }, $name );
			next;
		} ## end if ( $entry->{state} eq 'absent' )

		my @words;
		if ( $kind eq 'bond' ) {
			if ( $name !~ /\Alagg[0-9]+\z/ ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'interface', $name,
					'a bond must be named laggN on FreeBSD', 1 );
				next;
			}
			my $proto = $System::InvAndConf::Network::Config::LAGG_PROTOS{ $entry->{mode} };
			if ( !defined($proto) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'interface', $name,
					'lagg has no equal of the ' . $entry->{mode} . ' mode', 1 );
				next;
			}
			$cloned{$name} = 1;
			push( @words, 'laggproto', $proto, map { ( 'laggport', $_ ) } @{ $entry->{members} } );
			foreach my $member ( @{ $entry->{members} } ) {
				my $member_var = _ifconfig_var($member);
				$set{$member_var} = 'up'
					if !defined( $config->{interfaces}{$member} ) && !defined( $vars->{$member_var} );
			}
		} elsif ( $kind eq 'bridge' ) {
			if ( $name !~ /\Abridge[0-9]+\z/ ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'interface', $name,
					'a bridge must be named bridgeN on FreeBSD', 1 );
				next;
			}
			$cloned{$name} = 1;
			foreach my $member ( @{ $entry->{members} } ) {
				push( @words, 'addm', $member );
				push( @words, 'stp',  $member ) if $entry->{stp};
				my $member_var = _ifconfig_var($member);
				$set{$member_var} = 'up'
					if !defined( $config->{interfaces}{$member} ) && !defined( $vars->{$member_var} );
			}
		} elsif ( $kind eq 'vlan' ) {
			if ( $name ne $entry->{parent} . '.' . $entry->{vlan_id} ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'interface', $name,
					'a vlan must be named PARENT.ID on FreeBSD, ' . $entry->{parent} . '.' . $entry->{vlan_id}, 1 );
				next;
			}
			my $parent = $entry->{parent};
			$vlans_of{$parent} //=
				{ map { $_ => 1 } grep { $_ ne '' } split( /\s+/, $vars->{ 'vlans_' . _var_name($parent) } // '' ) };
			$vlans_of{$parent}{ $entry->{vlan_id} } = 1;
		} ## end elsif ( $kind eq 'vlan' )

		my @inet  = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet' } @{ $entry->{addresses} };
		my @inet6 = grep { System::InvAndConf::Network::IP::cidr_family($_) eq 'inet6' } @{ $entry->{addresses} };
		# What is there now, so what this module does not set is kept.
		my $have   = parse_ifconfig_words( $vars->{$var} );
		my %parsed = (
			managed     => [@words],
			extras      => [ @{ $have->{extras} } ],
			dhcp        => $entry->{dhcp},
			addresses   => [ $entry->{dhcp} ? () : ( defined( $inet[0] ) ? ( shift(@inet) ) : () ) ],
			mtu         => $entry->{mtu},
			description => $entry->{description},
			arp         => $entry->{arp},
			media       => $have->{media},
			mediaopt    => $have->{mediaopt},
			flags       => { %{ $have->{flags} } },
		);
		$parsed{description} //= $have->{description};
		$parsed{arp}         //= $have->{arp};
		_link_words( $state, $name, $entry->{link}, \%parsed );
		if ( $kind eq 'bridge' && !defined( $parsed{addresses}[0] ) && !$parsed{dhcp} ) {
			push( @{ $parsed{extras} }, 'up' );
		}
		$set{$var} = render_ifconfig_words( \%parsed );
		my $alias = 0;
		foreach my $address (@inet) {
			$set{ $var . '_alias' . $alias++ } = 'inet ' . $address;
		}
		if ( defined( $inet6[0] ) ) {
			$set{ $var . '_ipv6' } = 'inet6 ' . shift(@inet6);
			$alias = 0;
			foreach my $address (@inet6) {
				$set{ $var . '_ipv6_alias' . $alias++ } = 'inet6 ' . $address;
			}
		}
		foreach my $owned (@owned) {
			$unset{$owned} = 1 if !defined( $set{$owned} );
		}
		if ( defined( $entry->{gateway} ) ) {
			$set{defaultrouter} = $entry->{gateway};
		}
		if ( defined( $entry->{gateway6} ) ) {
			$set{ipv6_defaultrouter} = $entry->{gateway6};
		}
	} ## end foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces...)

	foreach my $parent ( sort( keys(%vlans_of) ) ) {
		# IDs in order, then any names rc.conf has, such as vlan0, in order
		my @ids = (
			( sort { $a <=> $b } grep { /\A[0-9]+\z/ } keys( %{ $vlans_of{$parent} } ) ),
			( sort( grep { !/\A[0-9]+\z/ } keys( %{ $vlans_of{$parent} } ) ) )
		);
		if (@ids) {
			$set{ 'vlans_' . _var_name($parent) } = join( ' ', @ids );
		} else {
			$unset{ 'vlans_' . _var_name($parent) } = 1;
		}
	} ## end foreach my $parent ( sort( keys(%vlans_of) ) )
	my @cloned_now = sort( keys(%cloned) );
	if ( join( ' ', @cloned_now ) ne join( ' ', sort(@cloned) ) ) {
		if (@cloned_now) {
			$set{cloned_interfaces} = join( ' ', @cloned_now );
		} else {
			$unset{cloned_interfaces} = 1;
		}
	}

	# Static routes, the names this module owns replaced, the rest kept.
	foreach my $family (qw(inet inet6)) {
		my $list_var  = $family eq 'inet' ? 'static_routes' : 'ipv6_static_routes';
		my $route_var = $family eq 'inet' ? 'route_'        : 'ipv6_route_';
		my @kept      = grep { $_ ne '' && $_ !~ /\A\Q$ROUTE_PREFIX\E/ } split( /\s+/, $vars->{$list_var} // '' );
		my @routes
			= grep { System::InvAndConf::Network::IP::cidr_family( $_->{destination} ) eq $family }
			@{ $config->{routes} };
		foreach my $owned ( grep { /\A\Q$route_var$ROUTE_PREFIX\E/ } keys( %{$vars} ) ) {
			$unset{$owned} = 1;
		}
		my $number = 0;
		my @names;
		foreach my $route (@routes) {
			my $route_name = $ROUTE_PREFIX . $number++;
			push( @names, $route_name );
			my $value = '-net ' . $route->{destination} . ' ' . $route->{gateway};
			$value = '-inet6 ' . $value if $family eq 'inet6';
			$set{ $route_var . $route_name } = $value;
			delete( $unset{ $route_var . $route_name } );
		}
		my @all = ( @kept, @names );
		if (@all) {
			$set{$list_var} = join( ' ', @all )
				if join( ' ', @all ) ne join( ' ', grep { $_ ne '' } split( /\s+/, $vars->{$list_var} // '' ) );
		} elsif ( defined( $vars->{$list_var} ) ) {
			$unset{$list_var} = 1;
		}
	} ## end foreach my $family (qw(inet inet6))

	# What actually changes, so an interface is only restarted for a reason.
	my %changed;
	foreach my $var_name ( keys(%set) ) {
		next if !defined( $vars->{$var_name} );
		if ( $var_name =~ /\Aifconfig_/ ) {
			delete( $set{$var_name} ) if same_words( $vars->{$var_name}, $set{$var_name} );
		} elsif ( $vars->{$var_name} eq $set{$var_name} ) {
			delete( $set{$var_name} );
		}
	}
	foreach my $var_name ( keys(%unset) ) {
		delete( $unset{$var_name} ) if !defined( $vars->{$var_name} ) || exists( $set{$var_name} );
	}
	foreach my $var_name ( keys(%set), keys(%unset) ) {
		if ( $var_name =~ /\A(?:defaultrouter|ipv6_defaultrouter|static_routes|ipv6_static_routes|route_|ipv6_route_)/ )
		{
			$routing_changed = 1;
		} elsif ( $var_name =~ /\Aifconfig_(.+?)(?:_alias[0-9]+|_ipv6(?:_alias[0-9]+)?)?\z/ ) {
			$changed{ _interface_of($1) } = 1;
		} elsif ( $var_name =~ /\Avlans_(.+)\z/ ) {
			$changed{ _interface_of($1) } = 1;
		}
	} ## end foreach my $var_name ( keys(%set), keys(%unset))
	# Members with no entry of their own first, then the config in its order.
	foreach my $name ( sort( keys(%changed) ) ) {
		push( @restart,              $name ) if !defined( $config->{interfaces}{$name} );
		push( @{ $plan->{touches} }, $name );
	}
	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		my $entry = $config->{interfaces}{$name};
		next                    if $entry->{state} ne 'present';
		push( @restart, $name ) if $changed{$name} || grep { $changed{$_} } @{ $entry->{members} };
	}

	if ( !%set && !%unset ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'interface', 'rc.conf', 'already so', 0 )
			if !grep { defined( $_->{command} ) } @{ $state->{steps} };
		return;
	}
	my $content = set_rc_conf( $original // '', \%set, \%unset );
	unshift(
		@{ $state->{steps} },
		map { +{ %{$_}, kind => 'rc.conf', item => $RC_CONF, summary => 'set the network vars in ' . $RC_CONF } }
			System::InvAndConf::Steps::file_step( path => $RC_CONF, current => $original, content => $content )
	);
	push( @{ $plan->{rollback_paths} }, $RC_CONF );

	my %seen;
	my @restart_now = grep { !$seen{$_}++ } @restart;
	if ( grep { $cloned{$_} && !defined( $live{$_} ) } @restart_now ) {
		_add( $state, 'netif', 'create the cloned interfaces', [ 'service', 'netif', 'cloneup' ] );
	}
	foreach my $name (@restart_now) {
		_add( $state, $name, 'restart ' . $name, [ 'service', 'netif', 'restart', $name ] );
	}
	push( @{ $plan->{reapply} }, map { $_->{command} } grep { defined( $_->{command} ) } @{ $state->{steps} } );
	if ($routing_changed) {
		my %new_vars = %{$vars};
		delete( @new_vars{ keys(%unset) } );
		@new_vars{ keys(%set) } = values(%set);
		my %have_default
			= map { $_->{family} => 1 } grep { $_->{kind} eq 'default' } @{ $facts->{network}{routes} // [] };
		foreach my $command ( _route_commands( $vars, \%new_vars, \%have_default ) ) {
			_add( $state, 'routing', join( ' ', @{$command} ), $command );
		}
		# after a rollback, back from the new to the old, a default there now
		push( @{ $plan->{reapply} }, _route_commands( \%new_vars, $vars, { inet => 1, inet6 => 1 } ) );
		if (   ( $vars->{defaultrouter} // '' ) ne ( $new_vars{defaultrouter} // '' )
			|| ( $vars->{ipv6_defaultrouter} // '' ) ne ( $new_vars{ipv6_defaultrouter} // '' ) )
		{
			push( @{ $plan->{touches} }, $facts->{management_interface} ) if defined( $facts->{management_interface} );
		}
	} ## end if ($routing_changed)

	return;
} ## end sub plan

=head1 FUNCTIONS

=head2 parse_ifconfig_words

Parses the value of an C<ifconfig_> var into a hash ref of what this
module sets and the rest. Addresses in C<netmask> form, dotted or hex,
or with C<prefixlen>, come out as CIDR, so forms that mean the same
compare the same.

- dhcp :: 1 for C<DHCP> or C<SYNCDHCP>, else 0.

- addresses :: Array ref of the C<inet> and C<inet6> addresses as CIDR.

- mtu :: The MTU, or undef.

- description :: The description, or undef.

- arp :: 0 for C<-arp>, 1 for C<arp>, undef if neither.

- media, mediaopt :: The media words, or undef.

- flags :: Hash ref of the capability flags set, such as C<tso> or
C<rxcsum>, to C<on> or C<off> for a C<-> prefix.

- managed :: Array ref of the lagg and bridge words and their operands,
C<laggproto>, C<laggport>, C<lagghash>, C<addm>, C<deletem>, and
C<stp>, which this module sets from the config.

- extras :: Array ref of the other words in order, anything this module
does not know, which it carries through unchanged.

    parse_ifconfig_words('inet 192.168.15.2 netmask 255.255.252.0 mtu 9000 -tso description "uplink"');
    # { dhcp => 0, addresses => ['192.168.15.2/22'], mtu => 9000, description => 'uplink', arp => undef, media => undef,
    #   mediaopt => undef, flags => { tso => 'off' }, managed => [], extras => [] }

=cut

sub parse_ifconfig_words {
	my ($value) = @_;

	my @words;
	my $rest = $value // '';
	# Words, a quoted description staying one, double quoted or single, as
	# rc.d evals the value, and single quotes nest in the double of rc.conf.
	while ( $rest =~ s/\A\s*(?:"([^"]*)"|'([^']*)'|(\S+))// ) {
		push( @words, $1 // $2 // $3 );
	}
	my %parsed = (
		dhcp        => 0,
		addresses   => [],
		mtu         => undef,
		description => undef,
		arp         => undef,
		media       => undef,
		mediaopt    => undef,
		flags       => {},
		managed     => [],
		extras      => [],
	);
	while ( defined( my $word = shift(@words) ) ) {
		if ( $word =~ /\A(?:SYNC)?DHCP\z/i ) {
			$parsed{dhcp} = 1;
		} elsif ( $word eq 'inet' || $word eq 'inet6' ) {
			my $address = shift(@words) // '';
			my $prefix;
			if ( $address =~ s{/([0-9]+)\z}{} ) {
				$prefix = $1;
			}
			# A "--> peer" after a point to point address.
			if ( defined( $words[0] ) && $words[0] eq '-->' ) {
				splice( @words, 0, 2 );
			}
			while ( defined( $words[0] ) && $words[0] =~ /\A(?:netmask|prefixlen|broadcast)\z/ ) {
				my $keyword = shift(@words);
				my $operand = shift(@words) // '';
				if ( $keyword eq 'netmask' ) {
					$prefix = netmask_prefix($operand);
				} elsif ( $keyword eq 'prefixlen' ) {
					$prefix = $operand;
				}
			}
			$prefix //= $word eq 'inet' ? 32 : 128;
			push( @{ $parsed{addresses} }, lc($address) . '/' . $prefix );
		} elsif ( $word eq 'mtu' ) {
			$parsed{mtu} = shift(@words);
		} elsif ( $word eq 'description' || $word eq 'descr' ) {
			$parsed{description} = shift(@words);
		} elsif ( $word eq '-description' || $word eq '-descr' ) {
			$parsed{description} = '';
		} elsif ( $word eq 'arp' || $word eq '-arp' ) {
			$parsed{arp} = $word eq 'arp' ? 1 : 0;
		} elsif ( $word eq 'media' ) {
			$parsed{media} = shift(@words);
		} elsif ( $word eq 'mediaopt' ) {
			$parsed{mediaopt} = shift(@words);
		} elsif ( $word =~ /\A(-?)([a-z0-9]+)\z/ && $CAPABILITY_FLAGS{$2} ) {
			$parsed{flags}{$2} = $1 ? 'off' : 'on';
		} elsif ( $word =~ /\A(?:laggproto|laggport|lagghash|addm|deletem|stp|-stp)\z/ ) {
			# Set by this module from the config, so not carried through.
			push( @{ $parsed{managed} }, $word, shift(@words) // () );
		} elsif ( $word eq 'up' ) {
			# Added by this module where nothing else is, so not an extra.
		} else {
			push( @{ $parsed{extras} }, $word );
		}
	} ## end while ( defined( my $word = shift(@words) ) )

	return \%parsed;
} ## end sub parse_ifconfig_words

=head2 render_ifconfig_words

Renders a parsed C<ifconfig_> value, as L</parse_ifconfig_words> gives
it, back into one, the managed words, the extras, then C<DHCP> or the
first address,
the MTU, the description, single quoted, ARP, media, and the flags, or
C<up> for nothing at all. Addresses after the first are for the alias vars, see
L</plan>.

    render_ifconfig_words( { managed => [ 'laggproto', 'lacp' ], addresses => ['192.0.2.10/24'], mtu => 9000 } );
    # 'laggproto lacp inet 192.0.2.10/24 mtu 9000'

=cut

sub render_ifconfig_words {
	my ($parsed) = @_;

	my @words = ( @{ $parsed->{managed} // [] }, @{ $parsed->{extras} // [] } );
	my ($first) = @{ $parsed->{addresses} // [] };
	if ( $parsed->{dhcp} ) {
		push( @words, 'DHCP' );
	} elsif ( defined($first) ) {
		push( @words, System::InvAndConf::Network::IP::cidr_family($first) // 'inet', $first );
	}
	push( @words, 'mtu', $parsed->{mtu} ) if defined( $parsed->{mtu} );
	if ( defined( $parsed->{description} ) ) {
		push( @words,
			$parsed->{description} eq '' ? '-description' : ( 'description', "'" . $parsed->{description} . "'" ) );
	}
	push( @words, $parsed->{arp} ? 'arp' : '-arp' ) if defined( $parsed->{arp} );
	push( @words, 'media',    $parsed->{media} )    if defined( $parsed->{media} );
	push( @words, 'mediaopt', $parsed->{mediaopt} ) if defined( $parsed->{mediaopt} );
	foreach my $flag ( sort( keys( %{ $parsed->{flags} // {} } ) ) ) {
		push( @words, ( $parsed->{flags}{$flag} eq 'on' ? '' : '-' ) . $flag );
	}
	push( @words, 'up' ) if !defined( $words[0] );

	return join( ' ', @words );
} ## end sub render_ifconfig_words

=head2 netmask_prefix

Turns a netmask, dotted or hex, into a prefix length.

    netmask_prefix('255.255.252.0');    # 22
    netmask_prefix('0xffffffff');       # 32

=cut

sub netmask_prefix {
	my ($netmask) = @_;

	my $bits;
	if ( $netmask =~ /\A0x([0-9a-f]{1,8})\z/i ) {
		$bits = unpack( 'B32', pack( 'N', hex($1) ) );
	} elsif ( $netmask =~ /\A[0-9]+(?:\.[0-9]+){3}\z/ ) {
		$bits = join( '', map { unpack( 'B8', pack( 'C', $_ ) ) } split( /\./, $netmask ) );
	} else {
		return undef;
	}
	$bits =~ /\A(1*)/;

	return length($1);
} ## end sub netmask_prefix

=head2 same_words

Returns 1 if two C<ifconfig_> values mean the same, by
L</parse_ifconfig_words>, else 0.

    same_words( 'inet 192.168.15.2 netmask 255.255.252.0', 'inet 192.168.15.2/22' );    # 1

=cut

sub same_words {
	my ( $first, $second ) = @_;

	my $json = JSON->new->canonical(1);
	return $json->encode( parse_ifconfig_words($first) ) eq $json->encode( parse_ifconfig_words($second) ) ? 1 : 0;
}

=head2 parse_rc_conf

Parses rc.conf text into a hash ref of var names to values, quotes and
any comment after removed. The last setting of a var wins. Lines that
are not plain settings are ignored.

    parse_rc_conf(qq{hostname="nas"\nifconfig_igb0="DHCP"\n});
    # { hostname => 'nas', ifconfig_igb0 => 'DHCP' }

=cut

sub parse_rc_conf {
	my ($text) = @_;

	my %vars;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ $RC_SETTING;
		$vars{$1} = $2 // $3 // $4;
	}

	return \%vars;
} ## end sub parse_rc_conf

=head2 set_rc_conf

Returns rc.conf text with vars set and others removed, each set var
replacing its line where it has one, in place, or going on the end,
and a removed var's lines dropped. Everything else is kept as it is.

    set_rc_conf( $text, { ifconfig_igb0 => 'DHCP' }, { ifconfig_igb1 => 1 } );

=cut

sub set_rc_conf {
	my ( $text, $set, $unset ) = @_;

	my %left = %{$set};
	my @lines;
	foreach my $line ( split( /\n/, $text // '', -1 ) ) {
		if ( $line =~ /\A\s*([A-Za-z_][A-Za-z0-9_]*)=/ ) {
			my $name = $1;
			next if $unset->{$name};
			if ( exists( $left{$name} ) ) {
				# a comment after it kept
				my $comment = $line =~ $RC_SETTING ? $5 // '' : '';
				push( @lines, $name . '="' . delete( $left{$name} ) . '"' . $comment );
				next;
			}
			if ( exists( $set->{$name} ) ) {
				# A later setting of a var already replaced above, dropped so only one is left.
				next;
			}
		} ## end if ( $line =~ /\A\s*([A-Za-z_][A-Za-z0-9_]*)=/)
		push( @lines, $line );
	} ## end foreach my $line ( split( /\n/, $text // '', -1...))
	pop(@lines) while @lines && $lines[-1] eq '';
	foreach my $name ( sort( keys(%left) ) ) {
		push( @lines, $name . '="' . $left{$name} . '"' );
	}

	return join( "\n", @lines ) . "\n";
} ## end sub set_rc_conf

# _link_words
#
# Puts an interface's link settings into its parsed ifconfig words: the
# media from the speed, duplex, and autoneg, and the flags from the
# offloads, by ethtool name or FreeBSD's own, and wake-on as wol_magic,
# on if it has g, else off. Rings, channels, coalescing, and pause are
# not settable through rc.conf, and are noted as skipped without failing
# the plan.
#
# Args...
#   - state :: The planning state.
#   - name :: The interface.
#   - link :: Its normalized link settings, may be empty.
#   - parsed :: The parsed words hash ref to add to.
#
# Returns nothing.
#
# Example...
#   _link_words( $state, 'igb0', { speed => 1000, duplex => 'full', offloads => { tso => 'off' } }, \%parsed );
#   # $parsed{media} is now '1000baseT', $parsed{mediaopt} 'full-duplex', $parsed{flags}{tso} 'off'
sub _link_words {
	my ( $state, $name, $link, $parsed ) = @_;

	return if !defined($link) || !%{$link};
	if ( ( $link->{autoneg} // '' ) eq 'on' ) {
		$parsed->{media}    = 'autoselect';
		$parsed->{mediaopt} = undef;
	} elsif ( defined( $link->{speed} ) ) {
		my %media = (
			10    => '10baseT/UTP',
			100   => '100baseTX',
			1000  => '1000baseT',
			2500  => '2500Base-T',
			5000  => '5000Base-T',
			10000 => '10Gbase-T',
			25000 => '25GBase-T',
			40000 => '40Gbase-T'
		);
		$parsed->{media}    = $media{ $link->{speed} } // $link->{speed} . 'baseT';
		$parsed->{mediaopt} = $link->{duplex} . '-duplex' if defined( $link->{duplex} );
	} elsif ( defined( $link->{duplex} ) ) {
		$parsed->{mediaopt} = $link->{duplex} . '-duplex';
	}
	my @unknown;
	foreach my $feature ( sort( keys( %{ $link->{offloads} // {} } ) ) ) {
		my @flags = $CAPABILITY_FLAGS{$feature} ? ($feature) : @{ $FEATURE_FLAGS{$feature} // [] };
		if ( !defined( $flags[0] ) ) {
			push( @unknown, $feature );
			next;
		}
		$parsed->{flags}{$_} = $link->{offloads}{$feature} foreach @flags;
	}
	if ( defined( $link->{wol} ) ) {
		$parsed->{flags}{wol_magic} = $link->{wol} =~ /g/ ? 'on' : 'off';
	}
	my @not_here = grep { defined( $link->{$_} ) && %{ $link->{$_} } } qw(rings channels coalesce pause);
	push( @not_here, 'offloads ' . join( ', ', @unknown ) ) if defined( $unknown[0] );
	if ( defined( $not_here[0] ) ) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'link', $name,
			join( ', ', @not_here ) . ' can not be set through rc.conf', 0 );
	}

	return;
} ## end sub _link_words

# _ifconfig_var
#
# The ifconfig_ var of an interface, dots in its name becoming
# underscores, as rc.conf has it.
#
# Args...
#   - name :: The interface, such as 'lagg0.100'.
#
# Returns the var name, such as 'ifconfig_lagg0_100'.
#
# Example...
#   _ifconfig_var('lagg0.100');    # 'ifconfig_lagg0_100'
sub _ifconfig_var {
	my ($name) = @_;

	return 'ifconfig_' . _var_name($name);
}

# _var_name
#
# An interface name as it appears in a var name.
#
# Args...
#   - name :: The interface.
#
# Returns it with dots as underscores.
#
# Example...
#   _var_name('lagg0.100');    # 'lagg0_100'
sub _var_name {
	my ($name) = @_;

	( my $var = $name ) =~ s/\./_/g;
	return $var;
}

# _interface_of
#
# An interface name from how it appears in a var name, the one
# underscore of a vlan name becoming a dot again.
#
# Args...
#   - var_name :: Such as 'lagg0_100'.
#
# Returns the interface, such as 'lagg0.100'.
#
# Example...
#   _interface_of('lagg0_100');    # 'lagg0.100'
sub _interface_of {
	my ($var_name) = @_;

	return $1 . '.' . $2 if $var_name =~ /\A([a-z]+[0-9]+)_([0-9]+)\z/;
	return $var_name;
}

# _route_commands
#
# Works out the route commands that take the live routes from what one
# set of rc.conf vars says to what another does, in place of a
# 'service routing restart' that would flush them all. Static routes
# that went or changed are deleted, then those new or changed added. A
# default router set is changed if there is a default route of its
# family, else added. One taken out is left, as removing it could cut
# the host off, and the next boot drops it.
#
# Args...
#   - from :: Hash ref of the rc.conf vars, names to values, as now.
#   - to :: Hash ref of them as wanted.
#   - have_default :: Hash ref of 'inet' and 'inet6' to true if
#     there is a default route of that family now.
#
# Returns a list of commands, each an array ref.
#
# Example...
#   _route_commands( { route_dn_0 => '-net 10.0.0.0/8 192.0.2.1' },
#       { defaultrouter => '192.0.2.1' }, { inet => 1 } );
#   # ( [ 'route', 'delete', '-net', '10.0.0.0/8', '192.0.2.1' ], [ 'route', 'change', 'default', '192.0.2.1' ] )
sub _route_commands {
	my ( $from, $to, $have_default ) = @_;

	my @commands;
	my @route_vars = sort( grep { /\A(?:ipv6_)?route_/ } keys( %{ { %{$from}, %{$to} } } ) );
	foreach my $var_name (@route_vars) {
		my $old = $from->{$var_name};
		next if !defined($old) || ( $to->{$var_name} // '' ) eq $old;
		push( @commands, [ 'route', 'delete', split( /\s+/, $old ) ] );
	}
	foreach my $var_name (@route_vars) {
		my $new = $to->{$var_name};
		next if !defined($new) || ( $from->{$var_name} // '' ) eq $new;
		push( @commands, [ 'route', 'add', split( /\s+/, $new ) ] );
	}
	foreach my $pair ( [ defaultrouter => 'inet' ], [ ipv6_defaultrouter => 'inet6' ] ) {
		my ( $var_name, $family ) = @{$pair};
		my $new = $to->{$var_name};
		next if !defined($new) || ( $from->{$var_name} // '' ) eq $new;
		push(
			@commands,
			[
				'route',
				$have_default->{$family} ? 'change' : 'add',
				( $family eq 'inet6' ? '-inet6' : () ),
				'default', $new
			]
		);
	} ## end foreach my $pair ( [ defaultrouter => 'inet' ],...)

	return @commands;
} ## end sub _route_commands

# _add
#
# Adds a command step to the planning state.
#
# Args...
#   - state :: The planning state.
#   - item :: What it is for, an interface or 'routing'.
#   - summary :: What it does.
#   - command :: Array ref of the command.
#
# Returns nothing.
#
# Example...
#   _add( $state, 'lagg0', 'restart lagg0', [ 'service', 'netif', 'restart', 'lagg0' ] );
sub _add {
	my ( $state, $item, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'network', item => $item, summary => $summary, command => $command }
	);
	return;
}

1;
