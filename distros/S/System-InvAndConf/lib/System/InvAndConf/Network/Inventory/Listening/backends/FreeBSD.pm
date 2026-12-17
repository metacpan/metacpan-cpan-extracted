package System::InvAndConf::Network::Inventory::Listening::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();
use System::InvAndConf::Network::Inventory::Listening;

=head1 NAME

System::InvAndConf::Network::Inventory::Listening::backends::FreeBSD - FreeBSD listening sockets

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The IP version part of a sockstat protocol to what a wildcard address is.
our %WILDCARD_FOR = ( 4 => '0.0.0.0', 6 => '::', 46 => '*' );

=head1 DESCRIPTION

Uses C<sockstat --libxo json -4 -6 -l>, with C<-j> for a jail. For the
host, the sockets of jailed processes are left out, going by the jail ID
L<System::InvAndConf::Util/freebsd_processes> gives each process.

=head1 METHODS

=head2 collect

Returns an array ref of listening items, see
L<System::InvAndConf::Network::Inventory::Listening>. Dies if sockstat or ps fails or is
missing.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @args = ( '-4', '-6', '-l' );
	push( @args, '-j', $opts{jail} ) if defined( $opts{jail} );
	my $data = System::InvAndConf::Util::libxo_json( 'sockstat', @args );
	die( 'sockstat failed' . "\n" ) if !defined($data);
	my $sockets = parse_sockstat($data);

	if ( !defined( $opts{jail} ) ) {
		my $processes = System::InvAndConf::Util::freebsd_processes(qw(pid jid));
		die( 'ps failed' . "\n" ) if !defined($processes);
		# The jail ID of each pid, 0 for the host.
		my %jail_of_pid = map { $_->{pid} => $_->{jid} } @{$processes};

		# Leave out sockets held by processes in jails.
		my @host_sockets;
		foreach my $socket ( @{$sockets} ) {
			if ( !defined( $socket->{pid} ) || !$jail_of_pid{ $socket->{pid} } ) {
				push( @host_sockets, $socket );
			}
		}
		$sockets = \@host_sockets;
	} ## end if ( !defined( $opts{jail} ) )

	return System::InvAndConf::Network::Inventory::Listening->merge( $sockets, ephemeral_range() );
} ## end sub collect

=head2 parse_sockstat

Parses the decoded C<sockstat --libxo json -4 -6 -l> output into an array
ref of the sockets L<System::InvAndConf::Network::Inventory::Listening/merge>
takes, plus C<pid>. An owner sockstat does not know, such as for a kernel
socket, has no C<user>, C<command>, or C<pid>, or shows C<??>, and is
undef. A wildcard address, C<*>, becomes C<0.0.0.0> for C<tcp4> and the
like, C<::> for C<tcp6>, and stays C<*> for C<tcp46>. A C<local> that is a
list, as for an SCTP socket with several addresses, gives a socket for
each. Other protocols, such as divert, are skipped.

    my $sockets = parse_sockstat(
        {
            sockstat => {
                socket => [
                    {
                        user    => 'root',
                        command => 'sshd',
                        pid     => 812,
                        proto   => 'tcp46',
                        local   => { address => '*', port => 22 }
                    }
                ]
            }
        }
    );
    # [ { protocol => 'tcp', address => '*', port => 22, command => 'sshd', user => 'root', pid => 812 } ]

=cut

sub parse_sockstat {
	my ($data) = @_;

	my $listed = ref( $data->{sockstat} ) eq 'HASH' ? $data->{sockstat}{socket} : undef;
	return [] if ref($listed) ne 'ARRAY';

	my @sockets;
	foreach my $socket ( grep { ref($_) eq 'HASH' } @{$listed} ) {
		next if ( $socket->{proto} // '' ) !~ /\A(tcp|udp|sctp)(46|4|6)\z/;
		my ( $protocol, $version ) = ( $1, $2 );

		# Unknown owners are left out, or ?? on some versions.
		my %owner;
		foreach my $field (qw(user command pid)) {
			my $value = $socket->{$field};
			$owner{$field} = defined($value) && $value !~ /\A\?*\z/ ? $value : undef;
		}
		$owner{pid} = undef if defined( $owner{pid} ) && $owner{pid} !~ /\A[0-9]+\z/;

		my $locals = ref( $socket->{local} ) eq 'ARRAY' ? $socket->{local} : [ $socket->{local} ];
		foreach my $local ( grep { ref($_) eq 'HASH' } @{$locals} ) {
			my ( $address, $port ) = ( $local->{address}, $local->{port} );
			next if !defined($address) || !defined($port) || $port !~ /\A[0-9]+\z/;
			$address = $address eq '*' ? $WILDCARD_FOR{$version} : lc($address);
			push(
				@sockets,
				{
					protocol => $protocol,
					address  => $address,
					port     => $port + 0,
					command  => $owner{command},
					user     => $owner{user},
					pid      => $owner{pid},
				}
			);
		} ## end foreach my $local ( grep { ref($_) eq 'HASH' } @{$locals} )
	} ## end foreach my $socket ( grep { ref($_) eq 'HASH' } @{$listed} )

	return \@sockets;
} ## end sub parse_sockstat

=head2 ephemeral_range

Returns an array ref of C<net.inet.ip.portrange.first> and C<last>, or
undef if either can not be read.

    my $range = ephemeral_range();    # [ 10000, 65535 ]

=cut

sub ephemeral_range {
	my $first = System::InvAndConf::Sysctl::sysctl('net.inet.ip.portrange.first');
	my $last  = System::InvAndConf::Sysctl::sysctl('net.inet.ip.portrange.last');
	return undef if !defined($first);
	return undef if !defined($last);
	return undef if $first !~ /\A[0-9]+\z/;
	return undef if $last  !~ /\A[0-9]+\z/;

	# Put them in order, in case they were set backwards.
	if ( $first <= $last ) {
		return [ $first, $last ];
	}

	return [ $last, $first ];
} ## end sub ephemeral_range

1;
