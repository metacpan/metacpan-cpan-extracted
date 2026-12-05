package Games::TF2::Server::Rcon;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

our $VERSION = '0.02';

use Object::Pad 0.800;

class Games::TF2::Server::Rcon {
	use Encode qw(decode encode);
	use Feature::Compat::Try;
	use IO::Select;
	use IO::Socket::IP;
	use Readonly;
	use Scalar::Util qw(blessed looks_like_number weaken);
	use Socket qw(MSG_PEEK);
	use Time::HiRes qw(sleep time);

	use Games::TF2::Demo::Error;
	use Games::TF2::Server::Rcon::Log;
	use Games::TF2::Server::Rcon::Status;

	no if $] >= 5.034, warnings => qw(experimental::try);

	# The packet types of the Source RCON protocol; two pairs share a value.
	Readonly my $SERVERDATA_AUTH           => 3;
	Readonly my $SERVERDATA_AUTH_RESPONSE  => 2;
	Readonly my $SERVERDATA_EXECCOMMAND    => 2;
	Readonly my $SERVERDATA_RESPONSE_VALUE => 0;

	# The id of the auth response to a wrong password.
	Readonly my $AUTH_REFUSED_ID => -1;
	Readonly my $MAX_REQUEST_ID  => 0x7fff_ffff;

	# The size field counts id, type, body and the two closing NUL bytes.
	Readonly my $MIN_PACKET_SIZE => 10;
	Readonly my $MAX_PACKET_SIZE => 1 << 20;
	Readonly my $MAX_BODY_BYTES  => 4096;

	Readonly my $DEFAULT_HOST    => '127.0.0.1';
	Readonly my $DEFAULT_PORT    => 27015;
	Readonly my $DEFAULT_TIMEOUT => 15;
	Readonly my $MAX_PORT        => 65_535;

	# How long wait_for_server pauses between two attempts.
	Readonly my $RETRY_SECONDS => 1;

	field $host     :param :reader = $DEFAULT_HOST;
	field $port     :param :reader = $DEFAULT_PORT;
	field $timeout  :param :reader = $DEFAULT_TIMEOUT;
	field $password :param = undef;

	# The connection; undef while there is none.
	field $socket;
	field $readable;
	field $next_id = 1;

	# The log listeners of listen_log, held weakly: they register again
	# after a reconnect.
	field @logs;

	ADJUST :params (%unknown) {
		_argument_error( 'new does not take ' . join( ', ', sort keys %unknown ) . ' (known: host, port, password, timeout)' ) if %unknown;
		_argument_error('host must be a host name or address') unless _is_text($host);
		_argument_error("port must be a port number from 1 to $MAX_PORT") unless _is_port($port);
		_argument_error('new needs the password, the server\'s rcon_password') unless defined $password && !ref $password;
		_argument_error('timeout must be seconds above 0') unless _is_seconds($timeout);
		_body_bytes( $password, 'the RCON password' );
		$self->_connect;
	}

	# Connects within the given seconds: retries while the server cannot be
	# reached or does not answer, as while srcds is still starting. A refused
	# password or a wrong argument ends the wait at once.
	method wait_for_server :common (%params) {
		my $seconds = delete $params{seconds};
		_argument_error('wait_for_server needs seconds above 0') unless _is_seconds($seconds);
		my $give_up = time + $seconds;
		while (1) {
			my $rcon;
			try {
				$rcon = $class->new(%params);
			}
			catch ($error) {
				die $error unless _is_unreachable($error) && time < $give_up;
			}
			return $rcon if $rcon;
			sleep $RETRY_SECONDS;
		}
	}

	# Runs a command and returns what the server printed for it, also when
	# the answer spans several packets. An empty command sent after it marks
	# the end of the answer: the server answers in order.
	method run ( $command, %options ) {
		my @unknown = grep { $_ ne 'deadline' } sort keys %options;
		_argument_error( 'run does not take ' . join( ', ', @unknown ) . ' (known: deadline)' ) if @unknown;
		my $deadline_seconds = $options{deadline};
		_argument_error('deadline must be seconds above 0') if defined $deadline_seconds && !_is_seconds($deadline_seconds);
		my $command_bytes = _body_bytes( $command, 'an RCON command' );

		$self->_ensure_connected;
		my $deadline   = defined $deadline_seconds ? time + $deadline_seconds : undef;
		my $command_id = $self->_send( $SERVERDATA_EXECCOMMAND, $command_bytes );
		my $marker_id  = $self->_send( $SERVERDATA_EXECCOMMAND, '' );
		my $output     = '';
		while (1) {
			my $packet = $self->_receive($deadline);
			return decode( 'UTF-8', $output ) if $packet->{id} == $marker_id;
			$output .= $packet->{body} if $packet->{id} == $command_id && $packet->{type} == $SERVERDATA_RESPONSE_VALUE;
		}
	}

	# The value of a cvar, as the server prints it for its name.
	method cvar ($name) {
		_argument_error('cvar needs a cvar name without spaces, quotes or semicolons') unless _is_cvar_name($name);
		my $reply = $self->run($name);
		my ($value) = $reply =~ /^"\Q$name\E" = "([^"]*)"/mi;
		_argument_error("$host:$port has no cvar $name: $reply") unless defined $value;
		return $value;
	}

	# Sets cvars and returns their values before, which set_cvars takes back.
	method set_cvars (%values) {
		foreach my $name ( sort keys %values ) {
			_argument_error("set_cvars needs cvar names without spaces, quotes or semicolons, not '$name'") unless _is_cvar_name($name);
			_argument_error("the value of $name must be a string without quotes or line breaks") unless _is_cvar_value( $values{$name} );
		}
		my %before = map { $_ => $self->cvar($_) } keys %values;
		$self->run(qq{$_ "$values{$_}"}) foreach sort keys %values;
		return %before;
	}

	method status () {
		return Games::TF2::Server::Rcon::Status->parse( $self->run('status') );
	}

	# A UDP listener the server sends its log to; registered at once and
	# again after every reconnect.
	method listen_log (%options) {
		$self->_ensure_connected;
		my $log = Games::TF2::Server::Rcon::Log->new( %options, rcon => $self );
		push @logs, $log;
		weaken $logs[-1];
		return $log;
	}

	method local_address () {
		_fail( State => "not connected to $host:$port" ) unless $socket;
		return $socket->sockhost;
	}

	method disconnect () {
		return $self unless $socket;
		$socket->close;
		$socket   = undef;
		$readable = undef;
		return $self;
	}

	# Connects again when the idle connection is gone: the server restarted,
	# closed it, or disconnect was called. Listeners register again.
	method _ensure_connected () {
		return if $socket && !$self->_is_closed_by_server;
		$self->disconnect;
		$self->_connect;
		@logs = grep { defined } @logs;
		weaken $_ foreach @logs;
		$_->_register foreach @logs;
		return;
	}

	method _connect () {
		my $connected = IO::Socket::IP->new( PeerHost => $host, PeerPort => $port, Timeout => $timeout );
		_fail( Network => "cannot connect to $host:$port: $@" ) unless $connected;
		$socket   = $connected;
		$readable = IO::Select->new($socket);
		try {
			$self->_log_in;
		}
		catch ($error) {
			$self->disconnect;
			die $error;
		}
		return;
	}

	# The server answers the auth packet with an empty response before the
	# auth response.
	method _log_in () {
		my $auth_id = $self->_send( $SERVERDATA_AUTH, _body_bytes( $password, 'the RCON password' ) );
		while (1) {
			my $packet = $self->_receive(undef);
			next unless $packet->{type} == $SERVERDATA_AUTH_RESPONSE;
			_fail( Rejected => "$host:$port refused the RCON password" ) if $packet->{id} == $AUTH_REFUSED_ID;
			return if $packet->{id} == $auth_id;
		}
	}

	# Whether the server closed the idle connection: it is readable, but
	# holds no byte.
	method _is_closed_by_server () {
		return 0 unless $readable->can_read(0);
		return 1 unless defined $socket->recv( my $byte, 1, MSG_PEEK );
		return length($byte) == 0;
	}

	method _take_id () {
		my $id = $next_id;
		$next_id = $next_id >= $MAX_REQUEST_ID ? 1 : $next_id + 1;
		return $id;
	}

	method _send ( $type, $body_bytes ) {
		my $id      = $self->_take_id;
		my $payload = pack( 'l< l<', $id, $type ) . $body_bytes . "\0\0";
		my $bytes   = pack( 'l<',    length $payload ) . $payload;
		local $SIG{PIPE} = 'IGNORE';
		my $offset = 0;
		while ( $offset < length $bytes ) {
			my $written = $socket->syswrite( $bytes, length($bytes) - $offset, $offset );
			$self->_drop( Network => "cannot send to $host:$port: $!" ) unless defined $written;
			$offset += $written;
		}
		return $id;
	}

	# One packet as { id, type, body }, the body as bytes.
	method _receive ($deadline) {
		my $size = unpack( 'l<', $self->_read( 4, $deadline ) );
		$self->_drop( Malformed => "$host:$port sent an RCON packet of impossible size $size" ) if $size < $MIN_PACKET_SIZE || $size > $MAX_PACKET_SIZE;
		my ( $id, $type, $body ) = unpack( 'l< l< a*', $self->_read( $size, $deadline ) );
		$body =~ s/\0+\z//;
		return { id => $id, type => $type, body => $body };
	}

	# Reads that many bytes. Fails when the server stays silent for timeout
	# seconds or the deadline (a time, or undef) passes.
	method _read ( $count, $deadline ) {
		my $data = '';
		while ( length $data < $count ) {
			my $is_deadline_nearer = defined $deadline && $deadline - time < $timeout;
			my $wait               = $is_deadline_nearer ? $deadline - time : $timeout;
			unless ( $wait > 0 && $readable->can_read($wait) ) {
				$self->_drop( Timeout => "the answer of $host:$port did not end before the deadline" ) if $is_deadline_nearer;
				$self->_drop( Timeout => "no answer from $host:$port within $timeout seconds" );
			}
			my $read = $socket->sysread( $data, $count - length $data, length $data );
			$self->_drop( Network => "cannot read from $host:$port: $!" ) unless defined $read;
			$self->_drop( Network => "$host:$port closed the connection" ) if $read == 0;
		}
		return $data;
	}

	# Closes the connection, whose later packets could no longer be matched
	# to their commands, and throws. The next run connects again.
	method _drop ( $kind, $message ) {
		$self->disconnect;
		_fail( $kind, $message );
	}

	# The UTF-8 bytes of a command or password; refuses what the server
	# cannot take.
	sub _body_bytes ( $text, $what ) {
		_argument_error("$what must be a string") unless defined $text && !ref $text;
		my $bytes = encode( 'UTF-8', $text );
		_argument_error("$what must not contain a NUL byte") if $bytes =~ /\0/;
		_argument_error("$what must be at most $MAX_BODY_BYTES bytes") if length $bytes > $MAX_BODY_BYTES;
		return $bytes;
	}

	sub _is_unreachable ($error) {
		return blessed($error) && ( $error->isa('Games::TF2::Demo::Error::Network') || $error->isa('Games::TF2::Demo::Error::Timeout') );
	}

	sub _is_text ($value) {
		return defined $value && !ref $value && length $value;
	}

	sub _is_port ($value) {
		return _is_text($value) && $value =~ /\A[0-9]+\z/ && $value >= 1 && $value <= $MAX_PORT;
	}

	sub _is_seconds ($value) {
		return defined $value && !ref $value && looks_like_number($value) && $value > 0 && $value < 9**9**9;
	}

	sub _is_cvar_name ($value) {
		return _is_text($value) && $value =~ /\A[^\s";]+\z/;
	}

	sub _is_cvar_value ($value) {
		return defined $value && !ref $value && $value !~ /["\r\n]/;
	}

	sub _argument_error ($message) {
		_fail( Argument => $message );
	}

	sub _fail ( $kind, $message ) {
		die "Games::TF2::Demo::Error::$kind"->new( message => $message );
	}
}

1;

__END__

=head1 NAME

Games::TF2::Server::Rcon - Run console commands on a Team Fortress 2 server over RCON

=head1 SYNOPSIS

	use Games::TF2::Server::Rcon;

	my $rcon = Games::TF2::Server::Rcon->new(
		host     => '192.168.1.10',
		port     => 27015,
		password => 'secret',    # the server's rcon_password
	);
	print $rcon->run('sm exts list');

	# In CI, while srcds is still starting:
	$rcon = Games::TF2::Server::Rcon->wait_for_server( port => 27015, password => 'secret', seconds => 120 );

	my %before = $rcon->set_cvars( sv_cheats => 1, mp_tournament => 1 );
	say $rcon->cvar('sv_cheats');
	$rcon->set_cvars(%before);

	my $status = $rcon->status;
	say $status->map, ': ', join ', ', map { $_->name } grep { !$_->bot } $status->players;

	my $log = $rcon->listen_log;
	$rcon->run('say hello');
	while ( my $line = $log->next_line(5) ) {
		say $line->text;
	}

=head1 DESCRIPTION

A blocking client of the Source RCON protocol over TCP, for tests and
tools that drive a server: it runs console commands and returns their
output, reads and sets cvars, parses C<status>, and listens to the server's
live log over UDP (L<Games::TF2::Server::Rcon::Log>). It needs no
compiled code and does not load the XS of L<Games::TF2::Demo>.

C<new> connects and logs in at once and dies when the server cannot be
reached or refuses the password. Commands run one at a time. The output of
a command may span several packets, so the client sends an empty command
after each one and reads until the server answers it: the server answers in
order. Commands go out and answers come back as UTF-8. The output is
decoded once it is whole, so a character cut between two packets stays
intact.

When the server closed the idle connection (a restart, a map change that
dropped it, or L</disconnect>), the next L</run> connects and logs in
again, and the log listeners of L</listen_log> register again. A command
that fails partway is not repeated, since it may already have run.

Net::RCON does not work with srcds: the server answers a login with an
empty response packet before the auth response, answers can span packets
and exceed 4096 bytes, empty answers are normal, and there is no end
marker.

=head1 CONSTRUCTOR

=head2 new

	my $rcon = Games::TF2::Server::Rcon->new( password => 'secret', port => 27015 );

=over

=item password

The server's C<rcon_password>. Required.

=item host

The server's host name or address; default C<127.0.0.1>.

=item port

The server's TCP port (its C<-port>); default 27015.

=item timeout

Seconds, fractions allowed, the client waits for the connection and for
each part of an answer; default 15. An answer that keeps arriving never
times out; see the C<deadline> of L</run> for a limit on the whole command.

=back

=head2 wait_for_server

	my $rcon = Games::TF2::Server::Rcon->wait_for_server( %arguments_of_new, seconds => 120 );

Calls L</new> until it succeeds, pausing a second between the attempts, for
up to C<seconds>. It retries while the server cannot be reached or does not
answer (a Network or Timeout error) and rethrows the last error once the
seconds have passed; a refused password or a wrong argument ends the wait
at once. An attempt that has started may run up to C<timeout> seconds past
the end.

=head1 METHODS

=head2 run

	my $output = $rcon->run('sm plugins list');
	my $output = $rcon->run( 'changelevel cp_process_final', deadline => 30 );

Runs a command and returns everything the server printed for it, also when
the answer spans several packets; an empty string for a command that prints
nothing. Several commands can be joined with C<;> as on the console.

The command must not contain a NUL byte and may be at most 4096 bytes as
UTF-8. srcds bans the sender's IP for a command packet larger than
C<sv_rcon_maxpacketsize> (1024 bytes by default, the command plus 10) while
C<sv_rcon_maxpacketbans> is 1.

C<deadline> is the seconds the whole answer may take from sending the
command. When the deadline passes, or the server stays silent for
C<timeout> seconds, run throws a Timeout error and closes the connection,
since the answers after it could no longer be matched to their commands.
The next run connects again.

=head2 cvar

	my $value = $rcon->cvar('mp_timelimit');

The value of a cvar. Throws an Argument error when the server knows no cvar
of that name.

=head2 set_cvars

	my %before = $rcon->set_cvars( mp_timelimit => 30, sv_cheats => 1 );
	...
	$rcon->set_cvars(%before);

Sets cvars, one command each in the order of their names, and returns their
values before, so the same call takes them back. Names must be free of
whitespace, quotes and semicolons, values of quotes and line breaks.

=head2 status

	my $status = $rcon->status;

The output of the console command C<status> as a
L<Games::TF2::Server::Rcon::Status>.

=head2 listen_log

	my $log = $rcon->listen_log;
	my $log = $rcon->listen_log( port => 27500, address => '172.17.0.1' );

A L<Games::TF2::Server::Rcon::Log> that receives the server's log over UDP.
It turns the log on (C<log on>) and adds its address (C<logaddress_add>),
and again after every reconnect of this client.

=head2 disconnect

Closes the connection. A later L</run> connects again. Returns the client.

=head2 local_address

This end's IP address of the connection: where the server can reach this
machine, unless there is NAT in between. A State error when not connected.

=head2 host, port, timeout

The arguments of L</new>.

=head1 ERRORS

The client throws the error objects of L<Games::TF2::Demo::Error>:

	Argument    a wrong argument, a command the server cannot take, an unknown cvar
	Network     cannot connect, send or read; the server closed the connection
	Timeout     no answer within timeout seconds, or after the deadline of run
	Rejected    the server refused the password (or a log address)
	Malformed   a packet no server sends, a status that is no status
	State       local_address without a connection, a closed log listener

=head1 SEE ALSO

L<Games::TF2::Server::Rcon::Log>, L<Games::TF2::Server::Rcon::Status>,
L<Games::TF2::Server> (following a server live as a SourceTV spectator or
player), L<https://developer.valvesoftware.com/wiki/Source_RCON_Protocol>.

=head1 AUTHOR

davenonymous E<lt>perl@davenonymous.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright 2026 davenonymous

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
