package System::InvAndConf::Network::Config::DHCPServer::Dnsmasq;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                     qw(-no_match_vars);
use File::Basename                                              qw(dirname);
use Socket                                                      qw(inet_ntop AF_INET);
use System::InvAndConf::Util                                    qw();
use System::InvAndConf::Steps                                   qw();
use System::InvAndConf::Network::IP                             qw();
use System::InvAndConf::Shares::Config                          qw();
use System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq qw();

=head1 NAME

System::InvAndConf::Network::Config::DHCPServer::Dnsmasq - setting dnsmasq's DHCP ranges and reservations up

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The suffixes of the names of the files of the tool's own, next to
# dnsmasq.conf, named dnsmasq-NAME with NAME from
# System::InvAndConf::Util::tool_name.
our $OURS  = '.conf';
our $HOSTS = '.hosts';

# Where dnsmasq writes its pid if pid-file does not say, Debian, then
# others, the first there used.
our @PID_FILES = ( '/run/dnsmasq/dnsmasq.pid', '/var/run/dnsmasq.pid' );

# Per family, the dhcp-option name of each scope setting.
our %OPTION_NAMES = (
	inet  => { routers     => 'option:router', dns_servers => 'option:dns-server', domain => 'option:domain-name' },
	inet6 => { dns_servers => 'option6:dns-server', domain => 'option6:domain-search' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Network::Config::DHCPServer::Dnsmasq;

    my $facts = System::InvAndConf::Network::Config::DHCPServer::Dnsmasq->facts( os => 'linux' );

=head1 DESCRIPTION

The dnsmasq part of L<System::InvAndConf::Network::Config::DHCPServer>,
see there for what it does. The main config is the first of
C<@System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::CONF_FILES>
there. Each scope's options are tagged with a tag of its own, C<dn_> and
the subnet, its dots, colons, and slash as C<_>, set by its ranges.

For IPv6, clients only ask for an address when a router's RAs say to,
which dnsmasq sends with C<enable-ra> in its own config.

=head1 METHODS

=head2 facts

Returns a hash ref of...

- main_path, main :: The main config and its text, or undef if not
there.

- ours_path, ours, hosts_path, hosts :: DangerNoodle's own files and
their text, or undef.

- installed :: 1 if dnsmasq is in the PATH.

- pid :: The pid of the running dnsmasq, else undef.

- others :: Hash ref of C<ranges> and C<hosts>, array refs of the values
of C<dhcp-range> and C<dhcp-host> elsewhere in its config.

- os :: As C<$OSNAME>.

    my $facts = System::InvAndConf::Network::Config::DHCPServer::Dnsmasq->facts( os => 'freebsd' );

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my @conf_files = @System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::CONF_FILES;
	my ($main_path) = grep { -f System::InvAndConf::Util::root_path($_) } @conf_files;
	$main_path //= ( $opts{os} // '' ) eq 'freebsd' ? $conf_files[-1] : $conf_files[0];
	my $dir        = dirname($main_path);
	my $ours_path  = $dir . '/dnsmasq-' . System::InvAndConf::Util::tool_name() . $OURS;
	my $hosts_path = $dir . '/dnsmasq-' . System::InvAndConf::Util::tool_name() . $HOSTS;
	my %facts      = (
		main_path  => $main_path,
		main       => System::InvAndConf::Util::read_raw($main_path),
		ours_path  => $ours_path,
		ours       => System::InvAndConf::Util::read_raw($ours_path),
		hosts_path => $hosts_path,
		hosts      => System::InvAndConf::Util::read_raw($hosts_path),
		installed  => ( defined( System::InvAndConf::Util::find_in_path('dnsmasq') ) ? 1 : 0 ),
		pid        => undef,
		others     => { ranges => [], hosts => [] },
	);
	return \%facts if !defined( $facts{main} );

	# All dnsmasq reads, less what is in the files of DangerNoodle's own.
	my $settings = System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::main_settings($main_path);
	if ( included( $facts{main}, $facts{ours_path} ) ) {
		my $ours = System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::conf_settings( $facts{ours_path}, 1 );
		foreach my $name ( keys( %{$ours} ) ) {
			foreach my $value ( @{ $ours->{$name} } ) {
				my $values = $settings->{$name} // [];
				my ($index) = grep { $values->[$_] eq $value } 0 .. $#{$values};
				splice( @{$values}, $index, 1 ) if defined($index);
			}
		}
	} ## end if ( included( $facts{main}, $facts{ours_path...}))
	$facts{others} = { ranges => $settings->{'dhcp-range'} // [], hosts => $settings->{'dhcp-host'} // [] };

	foreach my $pid_file ( @{ $settings->{'pid-file'} // [] }, @PID_FILES ) {
		my $pid = System::InvAndConf::Util::read_root($pid_file) // '';
		next             if $pid !~ /\A\s*([0-9]+)\s*\z/;
		$facts{pid} = $1 if kill( 0, $1 ) || $OS_ERROR{EPERM};
		last;
	}

	return \%facts;
} ## end sub facts

=head2 plan_steps

Works out the steps, for
L<System::InvAndConf::Network::Config::DHCPServer/plan>. A config with
no scopes or reservations, where dnsmasq's config does not include the
file of DangerNoodle's own, leaves it alone.

- config :: The config, normalized.

- facts :: The facts, with these under C<dnsmasq>, and C<init>.

- skip :: Code ref called with the kind, name, why, and 1 if it fails the
plan, for each thing skipped.

Returns a list of steps.

    my @steps = System::InvAndConf::Network::Config::DHCPServer::Dnsmasq->plan_steps(
        config => $config, facts => $facts, skip => $skip );

=cut

sub plan_steps {
	my ( $class, %opts ) = @_;

	my ( $config, $skip ) = @opts{qw(config skip)};
	my $found   = $opts{facts}{dnsmasq};
	my $refused = sub { $skip->( 'dnsmasq', $_[0], $_[1], 1 ) };
	my @subnets = sort( keys( %{ $config->{scopes} } ) );
	my @names   = sort( keys( %{ $config->{reservations} } ) );
	return () if !@subnets && !@names && !included( $found->{main}, $found->{ours_path} );

	if ( !defined( $found->{main} ) ) {
		$refused->( 'dnsmasq', $found->{main_path} . ' is not there' );
		return ();
	}
	if ( !$found->{installed} ) {
		$refused->( 'dnsmasq', 'is not installed, install it via System::InvAndConf::Packages::Config' );
		return ();
	}

	# What dnsmasq's other config hands out and reserves.
	my @other_ranges = grep { defined($_) }
		map { System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::parse_range($_) }
		@{ $found->{others}{ranges} };
	my %other_held;
	foreach my $value ( @{ $found->{others}{hosts} } ) {
		my $host = System::InvAndConf::Network::Inventory::DHCPServer::Dnsmasq::parse_host($value);
		next if !defined($host);
		$other_held{ System::InvAndConf::Network::IP::canonical_ip( $host->{ip} ) // '' } = 1 if defined( $host->{ip} );
		$other_held{ $host->{$_} } = 1 foreach grep { defined( $host->{$_} ) } qw(mac client_id);
	}

	my %scopes;
	foreach my $subnet (@subnets) {
		my $scope = $config->{scopes}{$subnet};
		if ( defined( $scope->{interface} ) ) {
			$refused->(
				$subnet,
				'gives an interface, but dnsmasq picks a scope by the subnet of the interface a request comes in on'
			);
			next;
		}
		if ( defined( $scope->{max_lease_time} ) ) {
			$refused->( $subnet, 'gives a max_lease_time, which dnsmasq does not have' );
			next;
		}
		# a range without a subnet, as for a constructor, by its first address
		my ($clash) = grep {
			defined( $_->{subnet} )
				? System::InvAndConf::Network::IP::subnets_overlap( $subnet, $_->{subnet} )
				: System::InvAndConf::Network::IP::in_subnet( ( split( /-/, $_->{range} ) )[0], $subnet )
		} @other_ranges;
		if ( defined($clash) ) {
			$refused->( $subnet, 'overlaps the dhcp-range ' . $clash->{range} . ' elsewhere in dnsmasq\'s config' );
			next;
		}
		$scopes{$subnet} = $scope;
	} ## end foreach my $subnet (@subnets)

	my @host_lines;
	foreach my $name (@names) {
		my $host = $config->{reservations}{$name};
		my ($subnet) = grep { System::InvAndConf::Network::IP::in_subnet( $host->{ip}, $_ ) } @subnets;
		if ( !defined( $scopes{$subnet} ) ) {
			$refused->( $name, 'is in the scope ' . $subnet . ', which was refused' );
			next;
		}
		my @clashes = grep { defined( $host->{$_} ) && $other_held{ $host->{$_} } } qw(ip mac client_id);
		if (@clashes) {
			$refused->(
				$name,
				'has the same ' . join( ' and ', @clashes ) . ' as a dhcp-host elsewhere in dnsmasq\'s config'
			);
			next;
		}
		push( @host_lines, host_line( $name, $host ) . "\n" );
	} ## end foreach my $name (@names)

	my %changed;
	my @files;
	foreach my $file (
		[ 'ours',  conf_text( \%scopes, $found->{hosts_path} ) ],
		[ 'hosts', System::InvAndConf::Util::managed_header('#') . "\n" . join( '', @host_lines ) ],
		[ 'main',  add_conf_file( $found->{main}, $found->{ours_path} ) ],
		)
	{
		my ( $which, $content ) = @{$file};
		my @step = System::InvAndConf::Steps::file_step(
			path    => $found->{ $which . '_path' },
			current => $found->{$which},
			content => $content,
		);
		$changed{$which} = 1 if @step;
		push( @files, @step );
	} ## end foreach my $file ( [ 'ours', conf_text( \%scopes...)])
	return () if !@files;

	my @steps = map { +{ %{$_}, item => $_->{path} } } @files;
	push(
		@steps,
		{
			name    => 'check',
			item    => 'dnsmasq',
			summary => 'check the config via dnsmasq --test',
			command => [ 'dnsmasq', '--test', '-C', $found->{main_path} ],
			check   => 1,
		}
	);
	if ( !defined( $found->{pid} ) ) {
		$skip->( 'dnsmasq', 'dnsmasq', 'is not running, the config takes effect when it starts', 0 );
	} elsif ( $changed{ours} || $changed{main} ) {
		my $restart = _restart( $opts{facts}{init} );
		push(
			@steps,
			{
				name    => 'restart',
				item    => 'dnsmasq',
				summary => 'restart dnsmasq',
				command => $restart,
				check   => 1,
				rerun   => $restart,
			}
		);
	} else {
		push(
			@steps,
			{
				name    => 'reload',
				item    => 'dnsmasq',
				summary => 'tell dnsmasq to read the reservations again',
				command => [ 'kill', '-HUP', $found->{pid} ],
			}
		);
	} ## end else [ if ( !defined( $found->{pid} ) ) ]

	return map { +{ %{$_}, kind => 'dnsmasq', group => 'dnsmasq' } } @steps;
} ## end sub plan_steps

=head1 FUNCTIONS

=head2 conf_text

Builds the text of DangerNoodle's own config file for dnsmasq, a
C<dhcp-range> per range, or a C<static> one for a scope of only
reservations, the C<dhcp-option>s of each scope tagged for it, and the
C<dhcp-hostsfile>.

- scopes :: Hash ref of subnets to scopes, normalized.

- hosts_path :: The path of the reservations file.

    conf_text( { '192.0.2.0/24' => { ranges => ['192.0.2.100-192.0.2.200'], routers => ['192.0.2.1'] } },
        '/etc/dnsmasq-dangernoodle.hosts' );
    # "# Managed by DangerNoodle, changes here are overwritten.\n"
    # . "dhcp-range=set:dn_192_0_2_0_24,192.0.2.100,192.0.2.200,255.255.255.0\n"
    # . "dhcp-option=tag:dn_192_0_2_0_24,option:router,192.0.2.1\n"
    # . "dhcp-hostsfile=/etc/dnsmasq-dangernoodle.hosts\n"

=cut

sub conf_text {
	my ( $scopes, $hosts_path ) = @_;

	my $text = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $subnet ( sort( keys( %{$scopes} ) ) ) {
		my $scope  = $scopes->{$subnet};
		my $family = $subnet =~ /:/ ? 'inet6' : 'inet';
		( my $tag = 'dn_' . $subnet ) =~ s{[.:/]}{_}g;
		my ( $network, $prefix_length ) = split( m{/}, $subnet );
		# IPv4 ranges give the netmask, IPv6 the prefix length
		my $mask = $prefix_length;
		if ( $family eq 'inet' ) {
			$mask = inet_ntop( AF_INET, pack( 'B32', ( '1' x $prefix_length ) . ( '0' x ( 32 - $prefix_length ) ) ) );
		}
		my @ranges = map { [ split( /-/, $_ ) ] } @{ $scope->{ranges} // [] };
		@ranges = ( [ $network, 'static' ] ) if !@ranges;
		foreach my $range (@ranges) {
			$text .= 'dhcp-range='
				. join( ',',
					'set:' . $tag,
					@{$range}, $mask, ( defined( $scope->{lease_time} ) ? $scope->{lease_time} : () ) ) . "\n";
		}
		foreach my $setting (qw(routers dns_servers domain)) {
			next if !defined( $scope->{$setting} );
			my @values = ref( $scope->{$setting} ) ? @{ $scope->{$setting} } : ( $scope->{$setting} );
			@values = map { '[' . $_ . ']' } @values if $setting eq 'dns_servers' && $family eq 'inet6';
			$text .= 'dhcp-option=' . join( ',', 'tag:' . $tag, $OPTION_NAMES{$family}{$setting}, @values ) . "\n";
		}
	} ## end foreach my $subnet ( sort( keys( %{$scopes} ) ))

	return $text . 'dhcp-hostsfile=' . $hosts_path . "\n";
} ## end sub conf_text

=head2 host_line

Builds the line of the reservations file for a host, as a C<dhcp-host>
takes, its MAC or C<id:> and client ID, its address, IPv6 in brackets,
and its name.

- name :: The host name.

- host :: Its hash ref, normalized.

    host_line( 'printer', { mac => '52:54:00:12:34:56', ip => '192.0.2.5' } );    # '52:54:00:12:34:56,192.0.2.5,printer'

=cut

sub host_line {
	my ( $name, $host ) = @_;

	my $identifier = defined( $host->{mac} ) ? $host->{mac}            : 'id:' . $host->{client_id};
	my $ip         = $host->{ip} =~ /:/      ? '[' . $host->{ip} . ']' : $host->{ip};

	return join( ',', $identifier, $ip, $name );
}

=head2 included

Returns 1 if dnsmasq's main config text has a C<conf-file> line for a
file, else 0.

    included( "conf-file=/etc/dnsmasq-dangernoodle.conf\n", '/etc/dnsmasq-dangernoodle.conf' );    # 1

=cut

sub included {
	my ( $text, $path ) = @_;

	return ( $text // '' ) =~ /^[ \t]*conf-file=\Q$path\E[ \t]*$/m ? 1 : 0;
}

=head2 add_conf_file

Returns dnsmasq's main config text with a C<conf-file> line for a file
added at the end, or as it is if it already has one.

    add_conf_file( "port=0\n", '/etc/dnsmasq-dangernoodle.conf' );
    # "port=0\nconf-file=/etc/dnsmasq-dangernoodle.conf\n"

=cut

sub add_conf_file {
	my ( $text, $path ) = @_;

	return $text  if included( $text, $path );
	$text .= "\n" if $text ne '' && $text !~ /\n\z/;

	return $text . 'conf-file=' . $path . "\n";
}

# _restart
#
# Gives the command restarting dnsmasq.
#
# Args...
#   - init :: 'rc', 'openrc', or 'systemd'.
#
# Returns the command as an array ref.
#
# Example...
#   _restart('rc');    # [ 'service', 'dnsmasq', 'restart' ]
sub _restart {
	my ($init) = @_;

	return [ 'service',    'dnsmasq', 'restart' ] if $init eq 'rc';
	return [ 'rc-service', 'dnsmasq', 'restart' ] if $init eq 'openrc';

	return [ 'systemctl', 'restart', 'dnsmasq' ];
}

1;
