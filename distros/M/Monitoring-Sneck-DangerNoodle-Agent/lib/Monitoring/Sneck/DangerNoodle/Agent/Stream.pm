package Monitoring::Sneck::DangerNoodle::Agent::Stream;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

# See System::Tasks for why.
BEGIN { $ENV{MOJO_REACTOR} = 'Mojo::Reactor::Poll' }
use File::Spec;
use JSON;
use MIME::Base64 qw(encode_base64);
use Mojo::IOLoop;
use Mojo::WebSocket qw(WS_PING);
use Time::HiRes     qw(time);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Stream - streams task output to the endpoint over a WebSocket

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Stream;

    my $stream = Monitoring::Sneck::DangerNoodle::Agent::Stream->new(
        ua         => $ua,
        url        => 'wss://dn.example.org:5443/api/v1/task/4/stream',
        headers    => { 'X-DangerNoodle-Name' => 'www:web:web-01', 'X-DangerNoodle-API-Key' => $key },
        output_dir => '/var/db/dangernoodle_agent/outbox/4.partial',
    );
    $stream->start;

    # the runner keeps the Mojo::IOLoop singleton running while the task runs
    $runner->run(...);

    $stream->stop;

=head1 DESCRIPTION

Sends what is written to C<stdout>, C<stderr>, and C<combined> in the
output dir to the endpoint as it is written. It is best effort. If it
can not connect or the connection drops, it tries again every few
seconds, and the upload when the task finishes is what counts.

It works off the files, not the runner, so resuming after a reconnect
is just reading from where the endpoint says it is.

=head1 PROTOCOL

All messages are JSON text frames.

- {"have":{"stdout":N,"stderr":N,"combined":N}} :: From the endpoint, on
connect and whenever it gets something it did not expect. How many
bytes of each it has. Nothing is sent until this arrives.

- {"stream":"stdout","offset":N,"data":"..."} :: From the agent. Base64
of up to 64 KiB of a stream, starting at the byte offset N.

- {"stop":"reason"} :: From the endpoint. Stop streaming this task, such
as when C<max_upload> is reached. It does not try again.

=head1 METHODS

=head2 new

- ua :: The L<Mojo::UserAgent> to connect with. Non-blocking, so it uses
the L<Mojo::IOLoop> singleton.

- url :: The ws or wss URL of the stream route for the task.

- headers :: Hash ref of headers for the handshake.

- api_keys :: Optional array ref of API keys to try in order, each sent
as C<X-DangerNoodle-API-Key>. If the endpoint refuses one with a 401,
the next is tried right away, such as the old key while a new one is
not yet taken. It gives up once none is left. The one that works is
kept for reconnects.

- output_dir :: Dir the runner writes the output files to.

- interval :: Seconds between checks for new output. Default :: 0.25

- retry :: Seconds to wait before reconnecting. Default :: 5

=cut

our @STREAMS = qw(stdout stderr combined);

# The most raw bytes sent per message.
my $CHUNK = 65536;

# Seconds of nothing to send before a ping, so idle connections are not
# timed out while a task is quiet.
my $KEEPALIVE = 60;

sub new {
	my ( $class, %opts ) = @_;

	foreach my $required (qw(ua url output_dir)) {
		if ( !defined( $opts{$required} ) ) {
			die( '"' . $required . '" not specified' );
		}
	}

	my $self = {
		ua         => $opts{ua},
		url        => $opts{url},
		headers    => $opts{headers}  // {},
		api_keys   => $opts{api_keys} // [],
		key_index  => 0,
		connecting => 0,
		output_dir => $opts{output_dir},
		interval   => $opts{interval} // 0.25,
		retry      => $opts{retry}    // 5,
		tx         => undef,
		have       => undef,
		sending    => 0,
		stopped    => 0,
		gave_up    => undef,
		sent       => 0,
		last_send  => time,
		json       => JSON->new->utf8->canonical(1),
	};
	bless $self;

	return $self;
} ## end sub new

=head2 start

Connects and starts sending. Returns right away. The work happens while
the L<Mojo::IOLoop> singleton is running.

=cut

sub start {
	my ($self) = @_;

	$self->{timer} = Mojo::IOLoop->recurring( $self->{interval} => sub { $self->_send_more } );
	$self->_connect;

	return;
}

=head2 stop

Stops sending and closes the connection, waiting up to a second for the
close to finish. A connection still being made is waited on for up to a
second too, so it is closed rather than left open. Returns a hash ref
with the keys below.

- sent :: Bytes of output sent, counting any sent again after a
reconnect.

- gave_up :: Why it stopped early, or undef.

=cut

sub stop {
	my ($self) = @_;

	$self->{stopped} = 1;
	Mojo::IOLoop->remove( $self->{timer} )       if defined( $self->{timer} );
	Mojo::IOLoop->remove( $self->{retry_timer} ) if defined( $self->{retry_timer} );
	delete( $self->{timer} );
	delete( $self->{retry_timer} );

	# A handshake still going would open a connection nothing closes, so it
	# is given up to a second to finish, the callback handing it over as tx.
	if ( $self->{connecting} && !Mojo::IOLoop->is_running ) {
		$self->{stop_waiting} = 1;
		my $timeout = Mojo::IOLoop->timer( 1 => sub { Mojo::IOLoop->stop } );
		my $check   = Mojo::IOLoop->recurring(
			0.05 => sub {
				Mojo::IOLoop->stop if !$self->{connecting};
			}
		);
		Mojo::IOLoop->start;
		Mojo::IOLoop->remove($timeout);
		Mojo::IOLoop->remove($check);
		$self->{stop_waiting} = 0;
	} ## end if ( $self->{connecting} && !Mojo::IOLoop->...)

	my $transaction = $self->{tx};
	if ( defined($transaction) && !$transaction->is_finished && !Mojo::IOLoop->is_running ) {
		my $timeout = Mojo::IOLoop->timer( 1 => sub { Mojo::IOLoop->stop } );
		$transaction->on( finish => sub { Mojo::IOLoop->stop } );
		$transaction->finish(1000);
		Mojo::IOLoop->start;
		Mojo::IOLoop->remove($timeout);
	} elsif ( defined($transaction) && !$transaction->is_finished ) {
		$transaction->finish(1000);
	}
	$self->{tx} = undef;

	return { sent => $self->{sent}, gave_up => $self->{gave_up} };
} ## end sub stop

# _connect
#
# Opens the WebSocket, unless stopped or already connected. On failure or
# a dropped connection, schedules another try after retry seconds. A 401
# moves on to the next of api_keys right away, if there is one. One that
# opens after stop is closed, or handed to stop if it is waiting on it.
#
# Args...
#   None.
#
# Returns nothing.
#
# Example...
#   $self->_connect;
sub _connect {
	my ($self) = @_;

	return if $self->{stopped};
	return if defined( $self->{gave_up} );
	return if defined( $self->{tx} );
	return if $self->{connecting};

	my %headers = %{ $self->{headers} };
	my $key     = $self->{api_keys}[ $self->{key_index} ];
	if ( defined($key) ) {
		$headers{'X-DangerNoodle-API-Key'} = $key;
	}

	$self->{connecting} = 1;
	$self->{ua}->websocket(
		$self->{url},
		\%headers,
		sub {
			my ( $user_agent, $transaction ) = @_;
			$self->{connecting} = 0;
			if ( $self->{stopped} ) {
				if ( $transaction->is_websocket ) {
					if ( $self->{stop_waiting} ) {
						$self->{tx} = $transaction;
					} else {
						$transaction->finish(1000);
					}
				}
				return;
			} ## end if ( $self->{stopped} )

			if ( !$transaction->is_websocket ) {
				my $code = $transaction->res->code;
				# That key not taken, such as the old one once the new one was.
				my $last_key = scalar( @{ $self->{api_keys} } ) - 1;
				if ( defined($code) && $code == 401 && $self->{key_index} < $last_key ) {
					$self->{key_index}++;
					$self->_connect;
					return;
				}
				# Refused outright, such as the job not wanting streaming.
				if ( defined($code) && $code >= 400 && $code < 500 ) {
					$self->{gave_up} = 'refused with ' . $code;
				} else {
					$self->_retry;
				}
				return;
			} ## end if ( !$transaction->is_websocket )

			$self->{tx}      = $transaction;
			$self->{have}    = undef;
			$self->{sending} = 0;
			$transaction->on(
				json => sub {
					my ( $json_transaction, $message ) = @_;
					$self->_message($message);
				}
			);
			$transaction->on(
				finish => sub {
					$self->{tx}   = undef;
					$self->{have} = undef;
					$self->_retry;
				}
			);
		}
	);

	return;
} ## end sub _connect

# _retry
#
# Schedules a reconnect after retry seconds, unless stopped or given up.
#
# Args...
#   None.
#
# Returns nothing.
#
# Example...
#   $self->_retry;
sub _retry {
	my ($self) = @_;

	return if $self->{stopped};
	return if defined( $self->{gave_up} );
	return if defined( $self->{retry_timer} );

	$self->{retry_timer} = Mojo::IOLoop->timer(
		$self->{retry} => sub {
			delete( $self->{retry_timer} );
			$self->_connect;
		}
	);

	return;
} ## end sub _retry

# _message
#
# Handles a decoded message from the endpoint.
#
# Args...
#   - message :: The decoded JSON, a hash ref with have or stop.
#
# Returns nothing.
#
# Example...
#   $self->_message( { have => { stdout => 120, stderr => 0, combined => 120 } } );
sub _message {
	my ( $self, $message ) = @_;

	return if ref($message) ne 'HASH';

	if ( defined( $message->{stop} ) ) {
		$self->{gave_up} = 'endpoint said stop: ' . $message->{stop};
		$self->{tx}->finish(1000) if defined( $self->{tx} );
		return;
	}

	if ( ref( $message->{have} ) eq 'HASH' ) {
		my %have;
		foreach my $stream (@STREAMS) {
			my $offset = $message->{have}{$stream} // 0;
			$have{$stream} = 0;
			if ( $offset =~ /\A[0-9]+\z/ ) {
				$have{$stream} = $offset;
			}
		}
		$self->{have}    = \%have;
		$self->{sending} = 0;
		$self->_send_more;
	} ## end if ( ref( $message->{have} ) eq 'HASH' )

	return;
} ## end sub _message

# _send_more
#
# Sends the next chunk of whichever stream is furthest behind its file,
# if connected, synced, and nothing is still being written. Sends a ping
# instead if there has been nothing to send for a while. Called on a
# timer and each time a send drains, so it keeps up while there is a
# backlog without queuing more than one message.
#
# Args...
#   None.
#
# Returns nothing.
#
# Example...
#   $self->_send_more;
sub _send_more {
	my ($self) = @_;

	my $transaction = $self->{tx};
	return if !defined($transaction);
	return if !defined( $self->{have} );
	return if $self->{sending};
	return if $self->{stopped};

	my $behind_stream = undef;
	my $behind_by     = 0;
	foreach my $stream (@STREAMS) {
		my $stream_path = File::Spec->catfile( $self->{output_dir}, $stream );
		my $size        = -s $stream_path;
		if ( !defined($size) ) {
			$size = 0;
		}
		if ( $size - $self->{have}{$stream} > $behind_by ) {
			$behind_stream = $stream;
			$behind_by     = $size - $self->{have}{$stream};
		}
	} ## end foreach my $stream (@STREAMS)
	if ( !defined($behind_stream) ) {
		if ( time - $self->{last_send} >= $KEEPALIVE ) {
			$self->{last_send} = time;
			# A raw WebSocket frame: FIN set, no RSV bits, opcode ping, payload 'keepalive'.
			my $ping_frame = [ 1, 0, 0, 0, WS_PING, 'keepalive' ];
			$transaction->send($ping_frame);
		}
		return;
	}

	my $have        = $self->{have}{$behind_stream};
	my $behind_path = File::Spec->catfile( $self->{output_dir}, $behind_stream );
	my $fh;
	if ( !open( $fh, '<:raw', $behind_path ) ) {
		return;
	}
	seek( $fh, $have, 0 );
	my $data;
	my $read = read( $fh, $data, $CHUNK );
	close($fh);
	return if !$read;

	$self->{last_send} = time;
	$self->{sending}   = 1;
	$self->{have}{$behind_stream} += $read;
	$self->{sent} += $read;
	my $frame_json = $self->{json}->encode(
		{
			stream => $behind_stream,
			offset => $have,
			data   => encode_base64( $data, '' ),
		}
	);
	$transaction->send(
		{ text => $frame_json },
		sub {
			$self->{sending} = 0;
			$self->_send_more;
		}
	);

	return;
} ## end sub _send_more

1;
