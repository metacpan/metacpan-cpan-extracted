package System::InvAndConf::Network::Inventory::Listening;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::Network::Inventory::Listening - listening TCP, UDP, and SCTP sockets

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Addresses meaning any address.
our %WILDCARDS;
foreach my $wildcard ( '0.0.0.0', '::', '*' ) {
	$WILDCARDS{$wildcard} = 1;
}

=head1 SYNOPSIS

    use System::InvAndConf::Network::Inventory::Listening;

    my $listening = System::InvAndConf::Network::Inventory::Listening->collect;
    foreach my $socket ( @{$listening} ) {
        print $socket->{protocol}, ' ', $socket->{address}, ':', $socket->{port}, ' ', $socket->{commands}, "\n";
    }

    # inside a FreeBSD jail
    my $jail = System::InvAndConf::Network::Inventory::Listening->collect( jail => 'www' );

    # inside the network namespace of a Linux container's process
    my $container = System::InvAndConf::Network::Inventory::Listening->collect( pid => 4242 );

=head1 DESCRIPTION

Collects an array ref of what is listening, as hash refs, sorted by
protocol, port, and address.

A process with a socket open more than once, or several processes
sharing one, such as forked workers, is still one item, as each is the
same protocol, address, and port. The commands and users of all of
them are merged into it.

UDP has no listening state, so every bound socket that is not connected
is counted, which includes client sockets on random ports that change
each time their program starts. To keep those out, UDP on a wildcard
address with a port in the OS's ephemeral range is left out. That range
is C<net.ipv4.ip_local_port_range> on Linux, 32768 to 60999 by default,
and C<net.inet.ip.portrange.first> to C<last> on FreeBSD, 10000 to 65535
by default, so a server on a wildcard address with a port in it, such as
WireGuard on 51820, is missed.

- protocol :: C<tcp>, C<udp>, or C<sctp>.

- address :: The local address, lower cased, without brackets.
C<0.0.0.0> is any IPv4 address, C<::> any IPv6 one, and C<*> both. A
socket bound to an interface has it after a C<%>, such as
C<127.0.0.53%lo>.

- port :: The port.

- commands :: The commands with it open, sorted and comma separated, or
undef if none are known, such as for a socket held by the kernel.

- users :: The users owning it, the same way. These are the host's
names, so within a container, a user the host lacks is a UID.

- pids :: Array ref of the pids of the processes with it open, sorted,
empty if none are known. These are the host's pids, even for a jail or
container.

- packages :: Added by L<System::InvAndConf::Packages/running>, an array
ref of the packages the processes holding it use, or undef if none of
them could be looked up.

=head2 Options

- jail :: FreeBSD only, the name or ID of a jail to list for, instead of
the host.

- pid :: Linux only, a process whose network namespace to list for,
instead of the host's, such as one inside a container. If it shares the
host's, an empty array ref is returned, as its sockets are the host's.

Without either, the host's are listed. On FreeBSD, that leaves out the
sockets of jailed processes, which jails without VNET share with the
host.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Network::Inventory::Listening::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Network::Inventory::Listening::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>, and L</Options>.

=head2 oslvm_options

Returns the options to collect inside an OSLVM with, see
L<System::InvAndConf/OSLVMs>, C<jail> for a running jail, C<pid> for a
running container whose pid is known, or undef for any other.

    System::InvAndConf::Network::Inventory::Listening->oslvm_options( { kind => 'jail', name => 'www', running => 1 } );
    # { jail => 'www' }

=cut

sub oslvm_options {
	my ( $class, $oslvm ) = @_;

	return undef if !$oslvm->{running};
	return { jail => $oslvm->{name} } if ( $oslvm->{kind} // '' ) eq 'jail';
	return { pid  => $oslvm->{pid} }  if defined( $oslvm->{pid} );
	return undef;
}

=head2 merge

Merges sockets into listening items, one per protocol, address, and
port, dropping ephemeral UDP as described above. Used by the backends.

- sockets :: Array ref of hash refs of C<protocol>, C<address>,
C<port>, C<command>, and C<user>, the last two undef if not known, and
optionally C<pid>.

- ephemeral :: Array ref of the first and last port of the ephemeral
range, or undef to keep all UDP.

    my $listening = System::InvAndConf::Network::Inventory::Listening->merge(
        [
            { protocol => 'udp', address => '192.0.2.42', port => 3478, command => 'turnserver', user => '_turnserver' },
            { protocol => 'udp', address => '192.0.2.42', port => 3478, command => 'turnserver', user => '_turnserver' },
            { protocol => 'udp', address => '0.0.0.0',    port => 46762, command => 'avahi-daemon', user => 'avahi' },
        ],
        [ 32768, 60999 ]
    );
    # [ { protocol => 'udp', address => '192.0.2.42', port => 3478, commands => 'turnserver', users => '_turnserver',
    #     pids => [] } ]

=cut

sub merge {
	my ( $class, $sockets, $ephemeral ) = @_;

	my %items;
	foreach my $socket ( @{$sockets} ) {
		next if _is_ephemeral_udp( $socket, $ephemeral );

		my $key = join( ' ', $socket->{protocol}, $socket->{address}, $socket->{port} );
		if ( !defined( $items{$key} ) ) {
			$items{$key} = {
				protocol => $socket->{protocol},
				address  => $socket->{address},
				port     => $socket->{port},
				commands => {},
				users    => {},
				pids     => {},
			};
		} ## end if ( !defined( $items{$key} ) )
		my $item = $items{$key};
		if ( defined( $socket->{command} ) ) {
			$item->{commands}{ $socket->{command} } = 1;
		}
		if ( defined( $socket->{user} ) ) {
			$item->{users}{ $socket->{user} } = 1;
		}
		if ( defined( $socket->{pid} ) ) {
			$item->{pids}{ $socket->{pid} } = 1;
		}
	} ## end foreach my $socket ( @{$sockets} )

	foreach my $item ( values(%items) ) {
		foreach my $field ( 'commands', 'users' ) {
			my @names = sort( keys( %{ $item->{$field} } ) );
			$item->{$field} = undef;
			if (@names) {
				$item->{$field} = join( ',', @names );
			}
		}
		$item->{pids} = [ map { $_ + 0 } sort { $a <=> $b } keys( %{ $item->{pids} } ) ];
	} ## end foreach my $item ( values(%items) )

	my @sorted_items = sort _by_protocol_port_address values(%items);

	return \@sorted_items;
} ## end sub merge

# _is_ephemeral_udp
#
# Checks if a socket is a UDP socket on a wildcard address in the
# ephemeral port range, such as a resolver's outgoing query socket, which
# is not really listening.
#
# Args...
#   - socket :: Hash ref with protocol, address, and port.
#   - ephemeral :: Array ref of the low and high ephemeral port, or undef
#     if the range is not known.
#
# Returns 1 if it is, else 0.
#
# Example...
#   _is_ephemeral_udp( { protocol => 'udp', address => '0.0.0.0', port => 46762 }, [ 32768, 60999 ] );
#   # 1
sub _is_ephemeral_udp {
	my ( $socket, $ephemeral ) = @_;

	return 0 if $socket->{protocol} ne 'udp';
	return 0 if !defined($ephemeral);
	return 0 if !$WILDCARDS{ $socket->{address} };

	my $low_port  = $ephemeral->[0];
	my $high_port = $ephemeral->[1];
	if ( $socket->{port} >= $low_port && $socket->{port} <= $high_port ) {
		return 1;
	}

	return 0;
} ## end sub _is_ephemeral_udp

# _by_protocol_port_address
#
# Sort comparison for merged listening items, by protocol, then port,
# then address.
#
# Args...
#   Uses $a and $b, as sort sets them, each an item hash ref.
#
# Returns -1, 0, or 1, as for cmp.
#
# Example...
#   my @sorted_items = sort _by_protocol_port_address values(%items);
sub _by_protocol_port_address {
	my $compared = $a->{protocol} cmp $b->{protocol};
	return $compared if $compared;

	$compared = $a->{port} <=> $b->{port};
	return $compared if $compared;

	return $a->{address} cmp $b->{address};
}

=head2 split_address

Splits a local address as tools print it, such as C<192.0.2.1:22>,
C<[::]:22>, C<*:22>, or C<fe80::1%em0:123>, into the address and port.
The address is lower cased with any brackets removed. Returns an empty
list if there is no numeric port.

    my ( $address, $port ) = System::InvAndConf::Network::Inventory::Listening->split_address('[FE80::1]%em0:546');
    # ( 'fe80::1%em0', 546 )

=cut

sub split_address {
	my ( $class, $local ) = @_;

	return () if !defined($local);
	if ( $local =~ /\A(.+):([0-9]+)\z/ ) {
		my $address = lc($1);
		my $port    = $2 + 0;
		# Remove the brackets from addresses such as [::1].
		$address =~ s/\A\[([^\]]*)\]/$1/;
		return ( $address, $port );
	}

	return ();
} ## end sub split_address

1;
