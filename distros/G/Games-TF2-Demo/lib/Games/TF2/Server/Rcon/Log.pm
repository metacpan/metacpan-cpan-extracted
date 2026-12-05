package Games::TF2::Server::Rcon::Log;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Rcon::Log {
	use Feature::Compat::Try;
	use IO::Select;
	use IO::Socket::IP;
	use Readonly;
	use Scalar::Util qw(looks_like_number);
	use Time::HiRes qw(time);

	use Games::TF2::Demo::Error;
	use Games::TF2::Server::Rcon::LogLine;

	no if $] >= 5.034, warnings => qw(experimental::try);

	# The largest datagram; srcds sends far smaller ones.
	Readonly my $MAX_DATAGRAM_BYTES => 65_535;
	Readonly my $MAX_PORT           => 65_535;

	# A documentation address (RFC 5737). Connecting a UDP socket to it sends
	# nothing but shows the address this machine uses towards other hosts.
	Readonly my $PROBE_ADDRESS => '192.0.2.1';

	# The Games::TF2::Server::Rcon of listen_log.
	field $rcon :param;

	field $port    :param :reader = 0;
	field $address :param :reader = undef;

	# The UDP socket; undef once closed.
	field $socket;
	field $readable;

	ADJUST :params (%unknown) {
		_fail( Argument => 'listen_log does not take ' . join( ', ', sort keys %unknown ) . ' (known: port, address)' ) if %unknown;
		_fail( Argument => "port must be a port number from 0 (any free port) to $MAX_PORT" ) unless defined $port && $port =~ /\A[0-9]+\z/ && $port <= $MAX_PORT;
		_fail( Argument => 'address must be an IPv4 address the server can send to' ) if defined $address && ( ref $address || $address !~ /\A[0-9]+(?:\.[0-9]+){3}\z/ );
		$address //= _log_address_for( $rcon->local_address );
		$socket = IO::Socket::IP->new( LocalHost => '0.0.0.0', LocalPort => $port, Proto => 'udp' );
		_fail( Network => "cannot listen for the log on UDP port $port: $@" ) unless $socket;
		$port     = $socket->sockport;
		$readable = IO::Select->new($socket);
		$self->_register;
	}

	# The next log line, or undef when none arrives within the seconds.
	method next_line ($seconds) {
		_fail( Argument => 'next_line needs seconds from 0' ) unless defined $seconds && !ref $seconds && looks_like_number($seconds) && $seconds >= 0;
		$self->_check_open('next_line');
		my $give_up = time + $seconds;
		while (1) {
			my $left = $give_up - time;
			return undef unless $readable->can_read( $left > 0 ? $left : 0 );
			my $line = $self->_receive_line;
			return $line if $line;
		}
	}

	# The log lines that arrived and were not read yet, without waiting.
	method lines () {
		$self->_check_open('lines');
		my @lines;
		while ( $readable->can_read(0) ) {
			my $line = $self->_receive_line;
			push @lines, $line if $line;
		}
		return @lines;
	}

	# Removes the address from the server (best effort: the server may be
	# gone) and stops listening.
	method close () {
		return $self unless $socket;
		my $closing = $socket;
		$socket   = undef;
		$readable = undef;
		try {
			$rcon->run("logaddress_del $address:$port");
		}
		catch ($error) {

			# The server is gone or refused; it no longer sends to the address either way.
		}
		$closing->close;
		return $self;
	}

	method DESTROY {
		return if ${^GLOBAL_PHASE} eq 'DESTRUCT';
		$self->close;
		return;
	}

	# Turns the server's log on and adds the address; called again by the
	# client after it reconnected.
	method _register () {
		return unless $socket;
		$rcon->run('log on');
		my $reply = $rcon->run("logaddress_add $address:$port");
		_fail( Rejected => "the server did not add the log address $address:$port: $reply" ) unless $reply =~ /^logaddress_add:\s+\Q$address:$port\E(?: is already in the list)?\s*$/m;
		return;
	}

	method _receive_line () {
		_fail( Network => "cannot read the log on UDP port $port: $!" ) unless defined $socket->recv( my $datagram, $MAX_DATAGRAM_BYTES );
		return Games::TF2::Server::Rcon::LogLine->parse($datagram);
	}

	method _check_open ($method) {
		_fail( State => "$method on a closed log listener" ) unless $socket;
		return;
	}

	# The address the server should send the log to, given this end's
	# address of the RCON connection. srcds sends no log to a loopback
	# address, so a local server gets this machine's address towards other
	# hosts instead.
	sub _log_address_for ($local_address) {
		$local_address =~ s/\A::ffff://i;
		return $local_address unless _is_loopback($local_address);
		my $probe = IO::Socket::IP->new( PeerHost => $PROBE_ADDRESS, PeerPort => 9, Proto => 'udp' );
		_fail( Network => "cannot find an address of this machine but loopback: $@" ) unless $probe;
		my $address = $probe->sockhost;
		_fail( Network => 'this machine has no address but loopback, and srcds sends no log to loopback' ) if _is_loopback($address);
		return $address;
	}

	sub _is_loopback ($address) {
		return $address =~ /\A127\./ || $address eq '::1';
	}

	sub _fail ( $kind, $message ) {
		die "Games::TF2::Demo::Error::$kind"->new( message => $message );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Rcon::Log - Receive a server's live log over UDP

=head1 SYNOPSIS

	my $log = $rcon->listen_log;
	$rcon->run('mp_restartgame 1');
	while ( my $line = $log->next_line(10) ) {
		last if $line->text =~ /World triggered "Round_Start"/;
	}
	my @rest = $log->lines;
	$log->close;

=head1 DESCRIPTION

A UDP socket the server sends its log lines to (C<logaddress_add>), made by
L<Games::TF2::Server::Rcon/listen_log>. It turns the server's log on,
adds its address and checks that the server took it; after a reconnect of
its client it does so again. Datagrams that are no log lines are skipped.
Each line is a L<Games::TF2::Server::Rcon::LogLine>.

=head1 ARGUMENTS

The arguments of L<Games::TF2::Server::Rcon/listen_log>:

=over

=item port

The UDP port to listen on; default 0, any free port.

=item address

The IPv4 address the server sends to. By default the client's
L<Games::TF2::Server::Rcon/local_address>. srcds sends no log to a
loopback address, so for a server on this machine it is the address this
machine uses towards other hosts. A server in a container or behind NAT
may need the address it reaches this machine at, e.g. the docker bridge's.

=back

=head1 METHODS

=head2 next_line

	my $line = $log->next_line($seconds);

The next log line, or undef when none arrives within the seconds (0 does
not wait).

=head2 lines

The log lines that have arrived and were not read yet, without waiting.

=head2 close

Removes the address from the server (C<logaddress_del>; best effort, since
the server may be gone) and stops listening. A listener that goes away
closes itself. Returns the listener.

=head2 port, address

The UDP port and the address the server sends to.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
