#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 );
use Net::SSH::Perl::Kex;
use Net::SSH::Perl::Packet;

=head1 NAME

30-unknown-messages.t - check what happens if the server sends a message
that SSH doesn't define

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/9>

Each SSH message starts with a number for its type. An AIX server sent
one with type 101, which SSH doesn't define, while the module waited for
it to open a channel. The module died:

    Protocol error: expected packet type 91, got 101

RFC 4253, section 11.4 says to answer an unknown message with
C<SSH_MSG_UNIMPLEMENTED> and the number of the packet, and then to ignore
it. This test has a client and a server at the ends of a pair of sockets,
and checks that:

=over 4

=item * The client answers unknown messages, and still gets the next one.

=item * A handler for a type that SSH doesn't define still gets its
messages.

=item * A message that SSH defines is still an error at the wrong time.

=item * An unknown message is still an error during the first key
exchange. Nothing is encrypted yet, so it could be from anyone.

=back

=cut

my($client, $server);

subtest 'unknown messages while waiting for another one' => sub {
    connect_both();
    send_types( 2, 101, 102, SSH2_MSG_CHANNEL_OPEN_CONFIRMATION );

    my $packet = eval {
        Net::SSH::Perl::Packet->read_expect( $client, SSH2_MSG_CHANNEL_OPEN_CONFIRMATION ) };
    is $@, '', 'read_expect lives';
    is $packet && $packet->type, SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, 'it returns the right message';
    is $packet && $packet->get_str, 'message 3', 'with its data';

    # packet 0 was a message to ignore
    is_deeply [ answer(), answer() ], [ 1, 2 ], 'the server gets an answer for each one';
    };

subtest 'unknown messages during a command' => sub {
    connect_both();
    my $handled = '';
    $client->channel_mgr->register_handler( 102, sub { $handled .= $_[1]->get_str } );
    send_types( 101, 102, 103 );

    sysread $client->sock, my $data, 8192;
    $client->incoming_data->append($data);
    $client->client_loop;

    is $handled, 'message 1', 'a handler gets its message';
    is_deeply [ answer(), answer() ], [ 0, 2 ], 'the server gets an answer for the others';
    };

subtest 'a known message at the wrong time' => sub {
    connect_both();
    send_types( SSH2_MSG_CHANNEL_SUCCESS, SSH2_MSG_CHANNEL_OPEN_CONFIRMATION );
    eval { Net::SSH::Perl::Packet->read_expect( $client, SSH2_MSG_CHANNEL_OPEN_CONFIRMATION ) };
    like $@, qr/expected packet type 91, got 99/, 'it is an error';
    };

subtest 'an unknown message during the first key exchange' => sub {
    connect_both();
    delete $_->{kex} for $client, $server;
    send_types( 101, SSH2_MSG_KEXINIT );
    eval { Net::SSH::Perl::Packet->read_expect( $client, SSH2_MSG_KEXINIT ) };
    like $@, qr/expected packet type 20, got 101/, 'it is an error';
    };

done_testing;

sub connect_both {
    ($client, $server) = map {
        my $ssh = Net::SSH::Perl->new( 'dummy',
            _test       => 1,
            protocol    => 2,
            user_config => File::Spec->devnull );
        $ssh->set_protocol(2);
        $ssh->{kex}      = Net::SSH::Perl::Kex->new($ssh);    # it's done, with no cipher
        $ssh->{_timeout} = 5;
        $ssh;
        } 1, 2;
    socketpair $client->{session}{sock}, $server->{session}{sock}, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    }

# Send a message of each type from the server
sub send_types {
    my $count = 0;
    for my $type (@_) {
        my $packet = $server->packet_start($type);
        $packet->put_str( 'message ' . $count++ );
        $packet->send;
        }
    }

# The packet number from the client's next answer
sub answer {
    my $packet = eval { Net::SSH::Perl::Packet->read($server) } or return "no answer: $@";
    return 'type ' . $packet->type unless $packet->type == SSH2_MSG_UNIMPLEMENTED;
    $packet->get_int32;
    }
