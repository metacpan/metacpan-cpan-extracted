#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 :channels );

=head1 NAME

35-client-alive.t - check that the client answers the server's keepalive
requests

=head1 DESCRIPTION

With I<ClientAliveInterval> in F<sshd_config>, I<sshd> checks on a quiet
client. It sends a C<keepalive@openssh.com> request on the first open
channel, and drops the connection after I<ClientAliveCountMax> requests
go unanswered. The client doesn't need to know the request. It only has
to say that it doesn't, with C<SSH2_MSG_CHANNEL_FAILURE>, as RFC 4254
says it should for any request it doesn't support.

This module didn't answer at all on the channel that I<login> opens,
which is the first one, so I<sshd> dropped it while a command ran. On the
channel for I<cmd>, it tried to answer, but that died, because it called
a method that doesn't exist.

This test has a fake server at the other end of a pair of sockets, as in
F<t/31-no-real-handles.t>. While I<cmd> runs, the server sends the
request on both channels, and then the command finishes. The client
should answer each one with a failure for that channel, and I<cmd>
should finish.

=cut

my( $client, $server );

my $ssh = Net::SSH::Perl->new( 'dummy',
    _test       => 1,
    protocol    => 2,
    user_config => File::Spec->devnull );
$ssh->set_protocol(2);

socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
    or die "Can't make a pair of sockets: $!";
$ssh->{session}{sock} = $client;

# The one from login, which the server knows as 5
my $login = $ssh->channel_mgr->new_channel( remote_name => 'dummy' );
$login->{type} = SSH_CHANNEL_OPEN;
$login->{remote_id} = 5;

# The one for cmd, which the server knows as 6
reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, map { ( int32 => $_ ) } 1, 6, 200_000, 32_768 );
for my $channel ( 0, 1 ) {
    reply( SSH2_MSG_CHANNEL_REQUEST, int32 => $channel, str => 'keepalive@openssh.com', int8 => 1 );
    }
reply( SSH2_MSG_CHANNEL_REQUEST, int32 => 1, str => 'exit-status', int8 => 0, int32 => 3 );
reply( SSH2_MSG_CHANNEL_EOF, int32 => 1 );
reply( SSH2_MSG_CHANNEL_CLOSE, int32 => 1 );

my( $out, $err, $exit ) = eval {
    local $SIG{ALRM} = sub { die "cmd didn't finish\n" };
    alarm 5;
    my @result = $ssh->cmd( 'command', '' );
    alarm 0;
    @result;
    };
my $error = $@;
alarm 0;

is $error, '', 'cmd lives';
is $exit, 3, 'the command finishes';
is_deeply [ answers() ], [ 'failure for 5', 'failure for 6' ],
    'the client says that it does not know the request, on each channel';

done_testing;

# Send a packet from the server's end
sub reply {
    my($type, @fields) = @_;
    local $ssh->{session}{sock} = $server;
    my $packet = $ssh->packet_start($type);
    while( my($kind, $value) = splice @fields, 0, 2 ) {
        my $method = "put_$kind";
        $packet->$method($value);
        }
    $packet->send;
    }

# The answers to channel requests that the server got. Nothing is
# encrypted, so each packet is its length, the padding length, and then
# the type and the rest.
sub answers {
    shutdown $client, 1;
    my $sent = '';
    while( sysread $server, my $buffer, 65_536 ) {
        $sent .= $buffer;
        }
    my %name = ( SSH2_MSG_CHANNEL_SUCCESS() => 'success', SSH2_MSG_CHANNEL_FAILURE() => 'failure' );
    my @answers;
    while( length $sent > 5 ) {
        my( $length, $padding ) = unpack 'N C', $sent;
        my $payload = substr $sent, 5, $length - $padding - 1;
        substr $sent, 0, 4 + $length, '';
        my( $type, $channel ) = unpack 'C N', $payload;
        push @answers, "$name{$type} for $channel" if $name{$type};
        }
    @answers;
    }
