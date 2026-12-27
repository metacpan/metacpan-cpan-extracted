package POE::Component::Server::JSONUnix::BlockingClient;

use strict;
use warnings;
use v5.10;

use Carp             qw(croak);
use Socket           qw(PF_UNIX SOCK_STREAM pack_sockaddr_un);
use Time::HiRes      qw(time);
use IO::Socket::UNIX ();
use IO::Select       ();
use File::Temp 0.2310 ();    # 0.2310 for tempfile's PERMS option
use JSON::MaybeXS ();

our $VERSION = '0.3.0';

=head1 NAME

POE::Component::Server::JSONUnix::BlockingClient - simple blocking (non-POE) client for POE::Component::Server::JSONUnix

=head1 SYNOPSIS

    use POE::Component::Server::JSONUnix::BlockingClient;

    my $client = POE::Component::Server::JSONUnix::BlockingClient->new(
        socket_path => '/tmp/app.sock',
    );

    my $auth = $client->authenticate;
    die $auth->{error} if $auth->{status} ne 'ok';

    my $response = $client->call(
        command => 'add',
        args    => { numbers => [ 1, 2, 3 ] },
    );
    die $response->{error} if $response->{status} ne 'ok';
    print "sum is $response->{result}{sum}\n";

    $client->disconnect;

=head1 DESCRIPTION

A minimal synchronous client for L<POE::Component::Server::JSONUnix>. Unlike
L<POE::Component::Server::JSONUnix::Client> it does not use POE at all: each
L</call> writes one newline-delimited JSON request to the server's Unix domain
socket and blocks until the matching response arrives (or a timeout expires).

This is the right tool for command-line utilities, cron jobs, and other
plain-procedural programs that just want to ask a running daemon a question.
To ask a number of servers the one thing at once, see L</call_many>. If you
need other concurrent requests, callbacks, or to live inside an event loop,
use the POE client instead.

It also knows how to complete the server's Unix-ownership authentication
challenge (see L</authenticate>).

=head1 CONSTRUCTOR

=head2 new

    my $client = POE::Component::Server::JSONUnix::BlockingClient->new(%args);

Creates the client and (by default) connects. Recognised arguments:

=head3 socket_path

Required. Filesystem path of the server's Unix domain socket.

=head3 auto_connect

Connect immediately from C<new>, croaking on failure. Defaults to true. When
false, call L</connect> yourself.

=head3 timeout

Default per-request timeout in seconds (fractional values are fine). A
request that receives no response in time returns
C<< {status => 'error', error => 'request timed out'} >>. No timeout by
default: L</call> blocks until the server answers or hangs up. Can be
overridden per request.

=head3 on_notice

Code reference called as C<< $cb->($client, $response) >> for any server
message that cannot be matched to the request currently being waited on: a
message with no C<id>, or one whose C<id> is not the awaited one (most
notably a response arriving I<after> its request already timed out locally).
Unmatched messages are dropped silently if this is not set.

=cut

sub new {
	my ( $class, %args ) = @_;

	my $path = delete $args{socket_path}
		or croak "new() requires a 'socket_path' argument";

	my $self = bless {
		socket_path => $path,
		timeout     => delete $args{timeout},      # seconds (optional)
		on_notice   => delete $args{on_notice},
		json        => JSON::MaybeXS->new(
			utf8         => 1,
			canonical    => 1,
			allow_nonref => 0,
		),
		next_request_id => 1,
		socket          => undef,
		read_buffer     => '',
		auth            => undef,                  # {uid, username} after a successful handshake
	}, $class;

	my $auto_connect = ( delete $args{auto_connect} ) // 1;
	$self->connect if $auto_connect;

	return $self;
} ## end sub new

=head1 METHODS

=head2 connect

    $client->connect;

Connect to the server. A no-op if already connected. Croaks if the connection
cannot be made. Returns the client object. May be called again after a
disconnect.

=cut

sub connect {
	my ($self) = @_;

	return $self if $self->{socket};

	my $socket = IO::Socket::UNIX->new(
		Type => SOCK_STREAM,
		Peer => $self->{socket_path},
	) or croak "cannot connect to '$self->{socket_path}': $!";
	$socket->autoflush(1);

	$self->{socket}      = $socket;
	$self->{read_buffer} = '';
	return $self;
} ## end sub connect

=head2 disconnect

    $client->disconnect;

Close the connection. A no-op if not connected. Authentication state lives on
the connection, so it is cleared here; after a reconnect the handshake must be
performed again.

=cut

sub disconnect {
	my ($self) = @_;
	close delete $self->{socket} if $self->{socket};
	$self->{read_buffer} = '';
	$self->{auth}        = undef;
	return;
}

=head2 call

    my $response = $client->call(
        command => 'add',
        args    => { numbers => [ 1, 2, 3 ] },
    );

Send a request and block until its response arrives. Returns the full decoded
response envelope, e.g. C<< {id => 7, status => 'ok', result => {...}} >>.

Failures are reported in-band, as C<< {status => 'error', error => ...} >>
envelopes just as server-side errors are -- a timeout, a connection that is
(or comes) down mid-request, or an unserialisable request all produce one, so
checking C<< $response->{status} >> covers everything. Note that a timeout is
a local judgement only: the server may still be working on the request, and
its late response is routed to C<on_notice> (or dropped) when it eventually
arrives during a later C<call>.

Croaks only on usage errors (a missing C<command>).

Arguments:

=head3 command

Required. The command name. C<cmd> is accepted as an alias.

=head3 args

Arbitrary payload for the command's handler.

=head3 timeout

Per-request timeout in seconds, overriding the constructor's C<timeout>.

=cut

sub call {
	my ( $self, %req ) = @_;

	my $command = delete $req{command} // delete $req{cmd};
	croak "call() requires a 'command' argument"
		unless defined $command;

	my $args    = delete $req{args};
	my $timeout = ( delete $req{timeout} ) // $self->{timeout};

	my $request_id = $self->{next_request_id}++;

	unless ( $self->{socket} ) {
		return { status => 'error', error => 'not connected', id => $request_id };
	}

	my $json = eval {
		$self->{json}->encode(
			{
				command => $command,
				id      => $request_id,
				( defined $args ? ( args => $args ) : () ),
			}
		);
	};
	unless ( defined $json ) {
		return {
			status => 'error',
			error  => 'request could not be serialised as JSON',
			id     => $request_id,
		};
	}

	unless ( print { $self->{socket} } $json, "\n" ) {
		my $error = "could not send request: $!";
		$self->disconnect;
		return { status => 'error', error => $error, id => $request_id };
	}

	my $deadline = defined $timeout ? time() + $timeout : undef;

	while (1) {
		my $line = $self->_read_line($deadline);
		unless ( defined $line ) {
			my $error = delete $self->{read_error};
			if ( $error eq 'timeout' ) {
				return { status => 'error', error => 'request timed out', id => $request_id };
			}
			$self->disconnect;
			return { status => 'error', error => $error, id => $request_id };
		}

		next unless $line =~ /\S/;

		my $response;
		unless ( eval { $response = $self->{json}->decode($line); 1 }
			&& ref $response eq 'HASH' )
		{
			# Unparsable server output cannot be correlated to anything;
			# treat it like an id-less message.
			next;
		}

		return $response
			if defined $response->{id} && $response->{id} eq $request_id;

		# No id, or an id we are not waiting on (e.g. a response that arrived
		# after its request already timed out).
		$self->{on_notice}->( $self, $response ) if $self->{on_notice};
	} ## end while (1)
} ## end sub call

=head2 call_many

    my $responses = POE::Component::Server::JSONUnix::BlockingClient->call_many(
        socket_paths => {
            web  => '/var/run/app/web.sock',
            mail => '/var/run/app/mail.sock',
        },
        command => 'status',
        timeout => 5,
    );
    foreach my $name ( sort keys %{$responses} ) {
        my $response = $responses->{$name};
        print $name . ': '
            . ( $response->{status} eq 'ok' ? 'up' : $response->{error} ) . "\n";
    }

Send the same request to a number of servers at once and block until all of
them have answered. It takes as long as the slowest of them, not all of them
added up, and one that fails or never answers does not hold up or disturb the
others.

This is a class method. It makes a connection of its own to each server and
closes it after, so there is no client to create first. There is no
authentication step, so it is for servers that do not require one.

Returns a hash ref of response envelopes as L</call> returns them, by the names
used in C<socket_paths>. Every name is in it. Failures are reported in-band the
same way, a server that can not be connected to included, and one with a status
other than C<ok> always has an C<error>.

Croaks only on usage errors.

Arguments:

=head3 socket_paths

Required. Hash ref of the server sockets, the filesystem path of each by a name
of your choosing. If empty, so is what is returned.

=head3 command

Required. The command name. C<cmd> is accepted as an alias.

=head3 args

Arbitrary payload for the command's handler, the same for each server.

=head3 timeout

Seconds for the whole of it, connecting included (fractional values are fine).
Any server that has not answered by then has an error of C<request timed out>.
No timeout by default.

=cut

sub call_many {
	my ( $class, %req ) = @_;

	my $socket_paths = delete $req{socket_paths};
	croak "call_many() requires a 'socket_paths' argument that is a hash ref"
		unless ref $socket_paths eq 'HASH';
	my $command = delete $req{command} // delete $req{cmd};
	croak "call_many() requires a 'command' argument"
		unless defined $command;
	my $args     = delete $req{args};
	my $timeout  = delete $req{timeout};
	my $deadline = defined $timeout ? time() + $timeout : undef;

	# Each server has a connection of its own, so they can all use the one id.
	my $request_id = 1;
	my $json       = JSON::MaybeXS->new(
		utf8         => 1,
		canonical    => 1,
		allow_nonref => 0,
	);
	my $request = eval {
		$json->encode(
			{
				command => $command,
				id      => $request_id,
				( defined $args ? ( args => $args ) : () ),
			}
		) . "\n";
	};

	# Writing to a server that has gone away is to be an error for that server,
	# not the end of the program.
	local $SIG{PIPE} = 'IGNORE';

	# What is being waited on. A connection starts in %connecting, moves to
	# $writers until the request is sent, and then to $readers until its response
	# arrives. %open has the ones in either of the latter, by socket.
	my %responses;
	my %connecting;
	my %open;
	my $writers = IO::Select->new;
	my $readers = IO::Select->new;

	# Takes a connection out of all of those and records how it went.
	my $finish = sub {
		my ( $connection, $response ) = @_;
		my $socket = $connection->{socket};
		delete $connecting{ $connection->{name} };
		delete $open{$socket};
		$writers->remove($socket);
		$readers->remove($socket);
		close $socket;
		$responses{ $connection->{name} } = $response;
		return;
	};
	my $fail = sub {
		my ( $connection, $error ) = @_;
		$finish->( $connection, { status => 'error', error => $error, id => $request_id } );
		return;
	};

	foreach my $name ( sort keys %{$socket_paths} ) {
		if ( !defined $request ) {
			$responses{$name} = {
				status => 'error',
				error  => 'request could not be serialised as JSON',
				id     => $request_id,
			};
			next;
		}

		my $path = $socket_paths->{$name} // '';
		my $socket;
		my $address = eval { pack_sockaddr_un($path) };
		unless ( length $path
			&& defined $address
			&& socket( $socket, PF_UNIX, SOCK_STREAM, 0 )
			&& defined $socket->blocking(0) )
		{
			$responses{$name} = {
				status => 'error',
				error  => "cannot connect to '$path': " . ( length $path && defined $address ? $! : 'not a usable path' ),
				id     => $request_id,
			};
			next;
		} ## end unless ( length $path && defined...)

		$connecting{$name} = {
			name    => $name,
			path    => $path,
			address => $address,
			socket  => $socket,
			sent    => 0,
			buffer  => '',
		};
	} ## end foreach my $name ( sort keys...)

	while ( %connecting || %open ) {
		foreach my $name ( sort keys %connecting ) {
			my $connection = $connecting{$name};
			if (   CORE::connect( $connection->{socket}, $connection->{address} )
				|| $!{EINPROGRESS}
				|| $!{EISCONN} )
			{
				delete $connecting{$name};
				$open{ $connection->{socket} } = $connection;
				$writers->add( $connection->{socket} );
			} elsif ( !$!{EAGAIN} && !$!{EWOULDBLOCK} && !$!{EINTR} && !$!{EALREADY} ) {
				$fail->( $connection, "cannot connect to '$connection->{path}': $!" );
			}
		} ## end foreach my $name ( sort keys...)

		# On some systems a server with a full queue of connections waiting to be
		# accepted has connect fail with EAGAIN, and there is nothing to select on
		# for when there is room. So those left in %connecting are tried again
		# every so often.
		my $wait = %connecting ? 0.05 : undef;
		if ( defined $deadline ) {
			my $remaining = $deadline - time();
			last if $remaining <= 0;
			$wait = $remaining if !defined $wait || $remaining < $wait;
		}
		last if !%connecting && !%open;

		my ( $readable, $writable ) = IO::Select->select( $readers, $writers, undef, $wait );

		foreach my $socket ( @{ $writable // [] } ) {
			my $connection = $open{$socket};
			my $wrote = syswrite( $socket, $request, length($request) - $connection->{sent}, $connection->{sent} );
			if ( !defined $wrote ) {
				next if $!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR};
				$fail->( $connection, "could not send request: $!" );
				next;
			}
			$connection->{sent} += $wrote;
			if ( $connection->{sent} >= length $request ) {
				$writers->remove($socket);
				$readers->add($socket);
			}
		} ## end foreach my $socket ( @{ $writable...})

		foreach my $socket ( @{ $readable // [] } ) {
			my $connection = $open{$socket};
			my $read       = sysread( $socket, my $chunk, 65536 );
			if ( !defined $read ) {
				next if $!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR};
				$fail->( $connection, "read error: $!" );
				next;
			}
			if ( !$read ) {
				$fail->( $connection, 'server closed connection' );
				next;
			}
			$connection->{buffer} .= $chunk;

			while ( $connection->{buffer} =~ s/\A(.*?)\n// ) {
				my $line = $1;
				next unless $line =~ /\S/;

				my $response = eval { $json->decode($line) };
				if ( ref $response ne 'HASH' ) {
					# The one request is all this connection is for, so there is
					# nothing to gain by waiting to see if something better comes.
					$fail->( $connection, 'undecodable or non-object response' );
					last;
				}

				# Something the server sent on its own, as with call().
				next unless defined $response->{id} && $response->{id} eq $request_id;

				if ( ( $response->{status} // '' ) ne 'ok' ) {
					$response->{status} = 'error';
					$response->{error} //= 'unknown error';
				}
				$finish->( $connection, $response );
				last;
			} ## end while ( $connection->{buffer...})
		} ## end foreach my $socket ( @{ $readable...})
	} ## end while ( %connecting || %open)

	foreach my $connection ( values %connecting, values %open ) {
		$fail->( $connection, 'request timed out' );
	}

	return \%responses;
} ## end sub call_many

# Return the next newline-terminated line from the socket (without its
# newline), or undef with $self->{read_error} set to 'timeout', 'server
# closed connection', or a read error description.
sub _read_line {
	my ( $self, $deadline ) = @_;

	while (1) {
		return $1 if $self->{read_buffer} =~ s/\A(.*?)\n//;

		if ( defined $deadline ) {
			my $remaining = $deadline - time();
			if ( $remaining <= 0
				|| !IO::Select->new( $self->{socket} )->can_read($remaining) )
			{
				$self->{read_error} = 'timeout';
				return undef;
			}
		}

		my $read = sysread( $self->{socket}, my $chunk, 65536 );
		unless ($read) {
			$self->{read_error} =
				defined $read
				? 'server closed connection'
				: "read error: $!";
			return undef;
		}
		$self->{read_buffer} .= $chunk;
	} ## end while (1)
} ## end sub _read_line

=head2 authenticate

    my $response = $client->authenticate;
    die $response->{error} if $response->{status} ne 'ok';

Authenticate to the server. If the server advertises kernel peer-credential
authentication (C<< peercred => 1 >> in its C<auth_start> reply), this calls
C<auth_verify> with no arguments -- no file is created, the OS proves the UID.
Otherwise it performs the Unix-ownership challenge: call C<auth_start>, write
the returned cookie to a fresh file in the server's C<temp_dir> (the OS stamps
the file with this process's effective UID, which is the proof the server
checks), then call C<auth_verify> and clean the file up. See
L<POE::Component::Server::JSONUnix/"KERNEL PEER-CREDENTIAL AUTHENTICATION">.

Accepts an optional C<timeout>, applied to each of the two requests. Returns
the C<auth_verify> response envelope on success, or a synthesised
C<< {status => 'error', ...} >> envelope if any step fails. After success,
L</authenticated>, L</uid> and L</username> reflect the verified identity.

=cut

sub authenticate {
	my ( $self, %opt ) = @_;

	my $timeout = delete $opt{timeout};

	my $challenge = $self->call(
		command => 'auth_start',
		( defined $timeout ? ( timeout => $timeout ) : () ),
	);
	unless ( ( $challenge->{status} // '' ) eq 'ok' ) {
		return {
			status => 'error',
			error  => 'auth_start failed: ' . ( $challenge->{error} // 'unknown error' ),
		};
	}

	# When the server advertises kernel peer-credential auth, skip the file
	# entirely: the uid is proven by the OS, so auth_verify needs no path.
	if ( $challenge->{result}{peercred} ) {
		my $verdict = $self->call(
			command => 'auth_verify',
			( defined $timeout ? ( timeout => $timeout ) : () ),
		);
		if ( ( $verdict->{status} // '' ) eq 'ok' ) {
			$self->{auth} = {
				uid      => $verdict->{result}{uid},
				username => $verdict->{result}{username},
				groups   => $verdict->{result}{groups} // [],
			};
		}
		return $verdict;
	} ## end if ( $challenge->{result}...)

	my $cookie   = $challenge->{result}{cookie}   // '';
	my $temp_dir = $challenge->{result}{temp_dir} // '';
	unless ( length $cookie && length $temp_dir && -d $temp_dir ) {
		return {
			status => 'error',
			error  => 'auth_start returned an unusable cookie or temp_dir',
		};
	}

	# PERMS creates the file as 0644 from the start rather than File::Temp's
	# 0600 default: the server may run as another unprivileged user and must
	# be able to read it. The proof is the file's ownership, not its secrecy
	# -- the cookie is single-use and the file is unlinked on verify -- so
	# world-readable is acceptable and there is no window where the file
	# exists with the wrong mode.
	my ( $fh, $cookie_path ) = eval {
		File::Temp::tempfile(
			'jsonunix_auth_XXXXXX',
			DIR    => $temp_dir,
			UNLINK => 0,
			PERMS  => 0644,
		);
	};
	unless ($fh) {
		return {
			status => 'error',
			error  => "could not create cookie file in $temp_dir: " . ( $@ || $! ),
		};
	}
	print {$fh} $cookie;
	close $fh;

	my $verdict = $self->call(
		command => 'auth_verify',
		args    => { path => $cookie_path },
		( defined $timeout ? ( timeout => $timeout ) : () ),
	);
	unlink $cookie_path;    # server unlinks it; clean up if it did not

	if ( ( $verdict->{status} // '' ) eq 'ok' ) {
		$self->{auth} = {
			uid      => $verdict->{result}{uid},
			username => $verdict->{result}{username},
			groups   => $verdict->{result}{groups} // [],
		};
	}
	return $verdict;
} ## end sub authenticate

=head2 connected

True while a connection to the server is up.

=head2 authenticated

True after a successful L</authenticate> on the current connection.

=head2 uid

=head2 username

The verified identity, or C<undef> before authentication. Cleared on
disconnect.

=head2 groups

Array reference of the verified user's group names, or C<undef> before
authentication. Empty unless the server has a permission policy configured
(only then does its C<auth_verify> report groups). Cleared on disconnect.

=cut

sub connected     { return defined $_[0]{socket} }
sub authenticated { return defined $_[0]{auth} }
sub uid           { return $_[0]{auth} ? $_[0]{auth}{uid} : undef }
sub username      { return $_[0]{auth} ? $_[0]{auth}{username} : undef }
sub groups        { return $_[0]{auth} ? $_[0]{auth}{groups} : undef }

sub DESTROY {
	my ($self) = @_;
	close delete $self->{socket} if $self->{socket};
	return;
}

1;

__END__

=pod

=head1 CAVEATS

A client has one request on the wire at a time; there is no pipelining and no
out-of-order correlation beyond skipping messages that do not match the
awaited C<id>. Unsolicited messages pushed by server-side handlers are only
noticed (and handed to C<on_notice>) while a C<call> is waiting for its
response -- a blocking client has no way to listen between calls.

=head1 SEE ALSO

L<POE::Component::Server::JSONUnix>,
L<POE::Component::Server::JSONUnix::Client>, L<IO::Socket::UNIX>,
L<JSON::MaybeXS>.

=head1 AUTHOR

Zane C. Bowers-Hadley, C<< <vvelox at vvelox.net> >>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Zane C. Bowers-Hadley.

This is free software, licensed under:

  The GNU Lesser General Public License, Version 2.1, February 1999

=cut
