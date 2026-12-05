package FakeRcon;

use v5.26;
use warnings;
use feature 'signatures';
no warnings 'experimental::signatures';

use Object::Pad 0.800;

# An RCON server on a free port of 127.0.0.1, in a forked child, that
# answers like srcds: an empty response and the auth response to a login,
# the output of a command in packets of at most packet_size bytes (so UTF-8
# characters can be cut), cvars, and log addresses it sends log lines to.
# A few commands steer it:
#   close        closes the connection without an answer
#   close_after  answers "bye", then closes the connection once idle
#   sleep N      answers after N seconds
#   connections  the number of connections so far
#   commands     the commands so far, one per line
#   emit TEXT    sends the log line TEXT to every log address
class FakeRcon {
	use Encode qw(decode encode);
	use IO::Select;
	use IO::Socket::INET;
	use Time::HiRes qw(sleep);

	field $password    :param = 'secret';
	field $packet_size :param = 4096;

	# Command => output.
	field $answers :param = {};

	# Cvar => value.
	field $cvars :param = {};

	field $port :reader;
	field $pid;
	field %close_when_idle;

	ADJUST {
		my $listener = IO::Socket::INET->new( LocalAddr => '127.0.0.1', LocalPort => 0, Listen => 5, ReuseAddr => 1 ) or die "FakeRcon: cannot listen: $!\n";
		$port = $listener->sockport;
		$pid  = fork // die "FakeRcon: cannot fork: $!\n";
		$self->_serve($listener) unless $pid;
	}

	method stop () {
		return unless $pid;
		kill 'KILL', $pid;
		waitpid $pid, 0;
		$pid = undef;
		return;
	}

	method DESTROY {
		$self->stop;
		return;
	}

	# Serves every connection at once; their commands share one state.
	method _serve ($listener) {
		local $SIG{PIPE} = 'IGNORE';
		my %state    = ( connections => 0, commands => [], log_addresses => {} );
		my $readable = IO::Select->new($listener);
		my %buffer_of;
		while (1) {
			foreach my $handle ( $readable->can_read ) {
				if ( $handle == $listener ) {
					my $client = $listener->accept // next;
					$state{connections}++;
					$readable->add($client);
					$buffer_of{$client} = '';
					next;
				}
				my $read = sysread( $handle, $buffer_of{$handle}, 65_536, length $buffer_of{$handle} );
				my $keep = $read && $self->_answer_packets( $handle, \$buffer_of{$handle}, \%state );
				next if $keep;
				$readable->remove($handle);
				delete $buffer_of{$handle};
				$handle->close;
			}
		}
	}

	# Answers the complete packets in the buffer; false when the connection
	# is to be closed.
	method _answer_packets ( $client, $buffer, $state ) {
		while ( length $$buffer >= 4 ) {
			my $size = unpack( 'l<', $$buffer );
			return 1 if length $$buffer < 4 + $size;
			my ( $id, $type, $body ) = unpack( 'l< l< a*', substr( $$buffer, 4, $size ) );
			substr( $$buffer, 0, 4 + $size, '' );
			$body =~ s/\0+\z//;
			return 0 unless $self->_answer( $client, $id, $type, decode( 'UTF-8', $body ), $state );
		}
		return 1;
	}

	# Answers one packet; false when the connection is to be closed.
	method _answer ( $client, $id, $type, $body, $state ) {
		if ( $type == 3 ) {
			_write_packet( $client, $id,                           0, '' );
			_write_packet( $client, $body eq $password ? $id : -1, 2, '' );
			return 1;
		}
		if ( $body eq '' ) {
			_write_packet( $client, $id, 0, '' );
			return !$close_when_idle{$client};
		}
		push $state->{commands}->@*, $body;
		return 0 if $body eq 'close';
		$close_when_idle{$client} = 1 if $body eq 'close_after';
		my $bytes = encode( 'UTF-8', $self->_output_of( $body, $state ) );
		my @parts = length $bytes ? ( $bytes =~ /(.{1,$packet_size})/gs ) : ('');
		_write_packet( $client, $id, 0, $_ ) foreach @parts;
		return 1;
	}

	method _output_of ( $command, $state ) {
		return "bye\n" if $command eq 'close_after';
		return $state->{connections} . "\n" if $command eq 'connections';
		return join( "\n", $state->{commands}->@* ) . "\n" if $command eq 'commands';
		return '' if $command eq 'log on';
		return sleep($1) && "slept\n" if $command =~ /\Asleep ([0-9.]+)\z/;
		return _emit( $1, $state ) if $command =~ /\Aemit (.*)\z/s;
		if ( $command =~ /\Alogaddress_(add|del) ([0-9.]+:[0-9]+)\z/ ) {
			$1 eq 'add' ? ( $state->{log_addresses}{$2} = 1 ) : delete $state->{log_addresses}{$2};
			return "logaddress_$1:  $2\n";
		}
		return qq{"$command" = "$cvars->{$command}" ( def. "" )\n} if exists $cvars->{$command};
		if ( $command =~ /\A(\S+) "(.*)"\z/ && exists $cvars->{$1} ) {
			$cvars->{$1} = $2;
			return '';
		}
		return $answers->{$command} // qq{Unknown command "$command"\n};
	}

	sub _emit ( $text, $state ) {
		my $datagram = "\xFF\xFF\xFF\xFFRL 12/04/2026 - 10:11:12: " . encode( 'UTF-8', $text ) . "\n\0";
		foreach my $address ( sort keys $state->{log_addresses}->%* ) {
			my $socket = IO::Socket::INET->new( PeerAddr => $address, Proto => 'udp' ) or die "FakeRcon: cannot send to $address: $!\n";
			$socket->send($datagram);
		}
		return '';
	}

	sub _write_packet ( $client, $id, $type, $body_bytes ) {
		my $payload = pack( 'l< l<', $id, $type ) . $body_bytes . "\0\0";
		syswrite( $client, pack( 'l<', length $payload ) . $payload );
		return;
	}
}

1;
