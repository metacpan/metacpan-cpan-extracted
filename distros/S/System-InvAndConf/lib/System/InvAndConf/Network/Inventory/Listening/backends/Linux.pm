package System::InvAndConf::Network::Inventory::Listening::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Util qw();
use System::InvAndConf::Network::Inventory::Listening;

=head1 NAME

System::InvAndConf::Network::Inventory::Listening::backends::Linux - Linux listening sockets

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<ss -H -l -n -p -e -t -u>, adding C<-S> for SCTP only if
C</proc/net/sctp> exists, as asking for SCTP can load its module. For a
C<pid>, it is run via C<nsenter -t $pid -n>.

The user is the UID ss gives for the socket, as a name if the host has
one. ss leaves it out for root.

=head1 METHODS

=head2 collect

Returns an array ref of listening items, see
L<System::InvAndConf::Network::Inventory::Listening>. Dies if ss or
nsenter fails or is missing, if C<pid> is not a number, or if the
network namespace of C<pid> can not be read.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @command = ( 'ss', '-H', '-l', '-n', '-p', '-e', '-t', '-u' );
	push( @command, '-S' ) if -e System::InvAndConf::Util::root_path('/proc/net/sctp');
	if ( defined( $opts{pid} ) ) {
		die( 'pid must be a number' . "\n" ) if $opts{pid} !~ /\A[0-9]+\z/;
		return []                            if shares_host_network( $opts{pid} );
		@command = ( 'nsenter', '-t', $opts{pid}, '-n', '--', @command );
	}

	my $output = System::InvAndConf::Util::run_command(@command);
	die( $command[0] . ' failed' . "\n" ) if !defined($output);

	return System::InvAndConf::Network::Inventory::Listening->merge( parse_ss($output), ephemeral_range() );
} ## end sub collect

=head2 parse_ss

Parses the output of C<ss -H -l -n -p -e> into an array ref of the
sockets L<System::InvAndConf::Network::Inventory::Listening/merge> takes, one per process
holding each. SCTP's extra address lines are skipped.

    my $sockets = parse_ss(qq{tcp LISTEN 0 128 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=812,fd=3)) ino:1 sk:2 <->\n});
    # [ { protocol => 'tcp', address => '0.0.0.0', port => 22, command => 'sshd', user => 'root', pid => 812 } ]

=cut

sub parse_ss {
	my ($output) = @_;

	my @sockets;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		# Fields are netid, state, recv-q, send-q, local address, peer address.
		my @fields   = split( ' ', $line );
		my $protocol = $fields[0];
		my $local    = $fields[4];
		next if !defined($local);
		next if $line !~ /\A(?:tcp|udp|sctp)\s/;
		my @address_and_port = System::InvAndConf::Network::Inventory::Listening->split_address($local);
		my $address          = $address_and_port[0];
		my $port             = $address_and_port[1];
		next if !defined($port);

		my $uid = 0;
		if ( $line =~ /\buid:([0-9]+)/ ) {
			$uid = $1;
		}
		my $user = getpwuid($uid) // $uid;
		# The process list looks like users:(("nginx",pid=812,fd=6),("nginx",pid=813,fd=6)),
		# one command and pid per process holding the socket.
		my @processes;
		if ( $line =~ /\busers:\((.*?)\)\)/ ) {
			my $users_field = $1;
			while ( $users_field =~ /\("((?:[^"\\]|\\.)*)",pid=([0-9]+)/g ) {
				push( @processes, { command => $1, pid => $2 + 0 } );
			}
		}

		if ( !@processes ) {
			# No process info, as when not run as root, so one socket with no command.
			push( @processes, { command => undef, pid => undef } );
		}
		foreach my $process (@processes) {
			push(
				@sockets,
				{
					protocol => $protocol,
					address  => $address,
					port     => $port,
					command  => $process->{command},
					user     => $user,
					pid      => $process->{pid},
				}
			);
		} ## end foreach my $process (@processes)
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@sockets;
} ## end sub parse_ss

=head2 ephemeral_range

Returns an array ref of the first and last port of
C<net.ipv4.ip_local_port_range>, or undef if it can not be read.

    my $range = ephemeral_range();    # [ 32768, 60999 ]

=cut

sub ephemeral_range {
	my $range = System::InvAndConf::Util::read_root('/proc/sys/net/ipv4/ip_local_port_range');
	return undef if !defined($range);

	if ( $range =~ /\A([0-9]+)\s+([0-9]+)\z/ ) {
		my $first_port = $1;
		my $last_port  = $2;
		return [ $first_port, $last_port ];
	}

	return undef;
} ## end sub ephemeral_range

=head2 shares_host_network

Returns 1 if a process is in the same network namespace as this one, as
going by C</proc/$pid/ns/net>, or 0 if not. Dies if it can not be read,
such as when it has exited.

    shares_host_network(4242);    # 0

=cut

sub shares_host_network {
	my ($pid) = @_;

	my $theirs = readlink( System::InvAndConf::Util::root_path( '/proc/' . $pid . '/ns/net' ) );
	die( 'can not read the network namespace of ' . $pid . "\n" ) if !defined($theirs);
	my $ours = readlink( System::InvAndConf::Util::root_path('/proc/self/ns/net') ) // '';

	return 1 if $theirs eq $ours;
	return 0;
} ## end sub shares_host_network

1;
