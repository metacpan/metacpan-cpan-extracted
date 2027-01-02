#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Handle;
use IO::Select;
use Socket;
use Test::More;
use Time::HiRes;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 );
use Net::SSH::Perl::Packet;
use Net::SSH::Perl::SSH2;

=head1 NAME

21-one-session.t - check commands on a server that allows one session

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/41>

In SSH2, C<login> opens a channel with a shell on it, and keeps it. Each
command then needs another channel. Some servers allow only one session at
a time, such as an OpenSSH server with C<MaxSessions 1>, so they refuse
the second one. Then C<cmd> returned nothing, and didn't say why.

Now, when the server refuses, the module closes the channel from C<login>
and asks again. It might have to ask a few times because that shell has to
exit first.

This test has a small SSH2 server in the same process, at the other end of
a pair of sockets. It answers each time the module waits for it. There's no
encryption because the test skips the key exchange and the authentication.

=cut

my($ssh, $peer, %server);

{
    no warnings 'redefine';
    *Net::SSH::Perl::SSH2::_login = sub { 1 };

    my $wait = \&Net::SSH::Perl::_wait_for_server;
    *Net::SSH::Perl::_wait_for_server = sub {
        serve();
        $wait->(@_);
        };

    my $select = \&IO::Select::select;
    *IO::Select::select = sub {
        my($class, $read, $write) = @_;
        serve();
        my @ready = $select->( $class, $read, $write, undef, 5 );
        @ready ? @ready : die "The module waits, but the server is done\n";
        };

    # Don't really wait for a shell that isn't there
    *Time::HiRes::sleep = sub (;@) { $server{slept}++ };
    }

subtest 'many sessions' => sub {
    connection( sessions => 10 );
    is_deeply run('one'), [ 'ran one', 3 ], 'the first command runs';
    is_deeply run('two'), [ 'ran two', 3 ], 'the second command runs';
    is $server{refused}, 0, 'the server refuses nothing';
    is $server{closed}, 0, 'the channel from login stays open';
    };

subtest 'one session' => sub {
    connection( sessions => 1 );
    is_deeply run('one'), [ 'ran one', 3 ], 'the first command runs';
    is_deeply run('two'), [ 'ran two', 3 ], 'the second command runs';
    is $server{refused}, 1, 'the server refuses only the first try';
    };

subtest 'one session, and the shell is slow to exit' => sub {
    connection( sessions => 1, slow => 3 );
    is_deeply run('one'), [ 'ran one', 3 ], 'the first command runs';
    is $server{refused}, 4, 'the module keeps asking';
    is $server{slept}, 3, 'it waits before it asks again';
    };

subtest 'the server always refuses' => sub {
    connection( sessions => 1, slow => 1_000 );
    is_deeply run('one'), [], 'the command does not run';
    like $@, qr/refused.*too many sessions/, 'the error has the reason';
    };

subtest 'the shell from login exits' => sub {
    connection( sessions => 10, shell_exits => 1 );
    is_deeply run('one'), [ 'ran one', 3 ], 'the first command runs';
    is_deeply run('two'), [ 'ran two', 3 ], 'the second command runs';
    };

done_testing;

sub run {
    my($out, undef, $exit) = eval { $ssh->cmd( $_[0], '' ) } or return [];
    [ $out, $exit ];
    }

sub connection {
    %server = ( slow => 0, refused => 0, closed => 0, slept => 0, id => 100, open => {}, @_ );
    socketpair my $client, my $other_end, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    ( $ssh, $peer ) = map {
        my $end = Net::SSH::Perl->new( 'dummy',
            _test       => 1,
            protocol    => 2,
            user_config => File::Spec->devnull );
        $end->set_protocol(2);
        $_->autoflush;
        $end->{session}{sock} = $_;
        $end;
        } $client, $other_end;
    $ssh->login('nobody');
    }

# Answer everything that the module has sent
sub serve {
    vec( my $ready = '', fileno $peer->sock, 1 ) = 1;
    while ( select my $read = $ready, undef, undef, 0 ) {
        sysread $peer->sock, my $data, 65_536 or last;
        $peer->incoming_data->append($data);
        }
    while ( my $packet = Net::SSH::Perl::Packet->read_poll($peer) ) {
        my $type = $packet->type;
        if   ( $type == SSH2_MSG_CHANNEL_OPEN )    { answer_open($packet) }
        elsif( $type == SSH2_MSG_CHANNEL_REQUEST ) { answer_request($packet) }
        elsif( $type == SSH2_MSG_CHANNEL_CLOSE )   { answer_close($packet) }
        }
    }

sub answer_open {
    my $packet = shift;
    $packet->get_str;
    my $channel = $packet->get_int32;
    my $busy = keys %{ $server{open} } >= $server{sessions};
    if( $busy or $server{closed} && $server{slow}-- > 0 ) {
        $server{refused}++;
        return reply( SSH2_MSG_CHANNEL_OPEN_FAILURE,
            int32 => $channel, int32 => 1, str => 'too many sessions', str => '' );
        }
    my $id = $server{id}++;
    $server{open}{$id} = $channel;
    reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION,
        map { ( int32 => $_ ) } $channel, $id, 200_000, 32_768 );
    }

sub answer_request {
    my $packet = shift;
    my $id = $packet->get_int32;
    my $kind = $packet->get_str;
    my $channel = $server{open}{$id};
    if( $kind eq 'exec' ) {
        $packet->get_int8;
        reply( SSH2_MSG_CHANNEL_DATA, int32 => $channel, str => 'ran ' . $packet->get_str );
        reply( SSH2_MSG_CHANNEL_REQUEST,
            int32 => $channel, str => 'exit-status', int8 => 0, int32 => 3 );
        }
    elsif( !$server{shell_exits} ) { return }
    delete $server{open}{$id};
    reply( SSH2_MSG_CHANNEL_EOF, int32 => $channel );
    reply( SSH2_MSG_CHANNEL_CLOSE, int32 => $channel );
    }

# The module also closes the ones that the server closed first
sub answer_close {
    my $channel = delete $server{open}{ $_[0]->get_int32 };
    return unless defined $channel;
    $server{closed}++;
    reply( SSH2_MSG_CHANNEL_CLOSE, int32 => $channel );
    }

sub reply {
    my($type, @fields) = @_;
    my $packet = $peer->packet_start($type);
    while( my($kind, $value) = splice @fields, 0, 2 ) {
        my $method = "put_$kind";
        $packet->$method($value);
        }
    $packet->send;
    }
