#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Socket;
use Test::More;
use Time::HiRes qw( time );

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 );

=head1 NAME

34-server-alive.t - check that ServerAliveInterval finds a server that
stopped answering

=head1 DESCRIPTION

With I<ServerAliveInterval>, I<ssh> asks the server to answer when it
hasn't heard from it for that many seconds. It sends a
C<keepalive@openssh.com> request, which any server answers, even if only
to say that it doesn't know it. If I<ServerAliveCountMax> requests in a
row go unanswered, it gives up. That finds a connection that went away
without closing, and it keeps a firewall from dropping an idle one.

This test has a fake server at the other end of a pair of sockets, as in
F<t/31-no-real-handles.t>, and a command that doesn't finish on its own.
It checks that:

=over 4

=item * With a server that doesn't answer, I<cmd> sends
I<ServerAliveCountMax> requests, one each interval, and then dies.

=item * With a server that answers, I<cmd> keeps going, and the count
starts over each time.

=item * A wait that ends a little early, as it can on Windows, isn't an
error.

=item * Without I<ServerAliveInterval>, I<cmd> sends nothing.

=item * I<ServerAliveCountMax> is 3 unless it's set.

=back

=cut

my($client, $server, $ssh);

subtest 'a server that does not answer' => sub {
    connection( 'ServerAliveInterval 1', 'ServerAliveCountMax 2' );
    my $started = time;
    my( undef, $error ) = run_cmd(10);
    my $took = time - $started;
    like $error, qr/\ATimeout, server dummy not responding/, 'cmd dies';
    cmp_ok $took, '>=', 2.5, 'after the interval has gone by three times';
    cmp_ok $took, '<', 6, 'not much later';
    is_deeply [ keepalives() ], [ ( 'keepalive@openssh.com 1' ) x 2 ],
        'it asks the server to answer, ServerAliveCountMax times';
    };

subtest 'a server that answers' => sub {
    connection( 'ServerAliveInterval 1', 'ServerAliveCountMax 2' );
    my $asked = 0;
    my $started = time;
    my( $result, $error ) = do {
        no warnings 'redefine';
        my $send = \&Net::SSH::Perl::Packet::send;
        local *Net::SSH::Perl::Packet::send = sub {
            my $packet = shift;
            my @result = $send->( $packet, @_ );
            if( $packet->type == SSH2_MSG_GLOBAL_REQUEST ) {
                reply(SSH2_MSG_REQUEST_FAILURE);    # as OpenSSH answers
                finish() if ++$asked == 3;
                }
            @result;
            };
        run_cmd(10);
        };
    is $error, '', 'cmd lives';
    is $result->[2], 3, 'the command finishes';
    is $asked, 3, 'it asks more than ServerAliveCountMax times';
    cmp_ok time - $started, '>=', 2.5, 'once each interval';
    };

subtest 'a wait that ends early, as on Windows' => sub {
    connection( 'ServerAliveInterval 1', 'ServerAliveCountMax 2' );
    no warnings qw( once redefine );
    local *Net::SSH::Perl::SSH2::select_class = sub { 'EarlySelect' };
    my( undef, $error ) = run_cmd(10);
    like $error, qr/\ATimeout, server dummy not responding/, 'cmd dies from the timeout';
    is_deeply [ keepalives() ], [ ( 'keepalive@openssh.com 1' ) x 2 ],
        'after asking ServerAliveCountMax times';
    };

subtest 'without ServerAliveInterval' => sub {
    connection();
    # The command finishes after 2 quiet seconds. This doesn't use alarm,
    # since on Windows that can't stop a select that's waiting.
    no warnings qw( once redefine );
    local *Net::SSH::Perl::SSH2::select_class = sub { 'FinishingSelect' };
    local $FinishingSelect::finish_at = time + 2;
    my( $result, $error ) = run_cmd(10);
    is $error, '', 'cmd lives';
    is $result->[2], 3, 'the command finishes';
    is_deeply [ keepalives() ], [], 'it asks nothing';
    is $ssh->config->get('server_alive_count_max'), 3, 'ServerAliveCountMax is 3';
    };

done_testing;

sub connection {
    my @options = @_;
    $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        options     => \@options );
    $ssh->set_protocol(2);

    socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $ssh->{session}{sock} = $client;

    $ssh->channel_mgr->new_channel( remote_name => 'dummy' );    # login makes this one
    reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, map { ( int32 => $_ ) } 1, 0, 200_000, 32_768 );
    }

# Run a command that doesn't finish on its own. This gives what cmd gave,
# and the error if it died.
sub run_cmd {
    my $seconds = shift;
    my @result = eval {
        local $SIG{ALRM} = sub { die "cmd didn't finish\n" };
        alarm $seconds;
        my @result = $ssh->cmd( 'command', '' );
        alarm 0;
        @result;
        };
    alarm 0;
    ( \@result, $@ );
    }

# Like IO::Select, but when cmd would wait with no time limit, the command
# finishes at $finish_at
{
    package FinishingSelect;
    use parent -norequire, 'IO::Select';
    our $finish_at;

    sub select {
        my( $class, @handles ) = @_;
        return IO::Select->select(@handles) if defined $handles[3];
        while(1) {
            my @ready = IO::Select->select( @handles[ 0 .. 2 ], 0.1 );
            return @ready if @ready;
            if( Time::HiRes::time() >= $finish_at ) {
                main::finish();
                $finish_at = 9**9**9;
                }
            }
        }
    }

# Like IO::Select, but each wait with a time limit ends halfway
{
    package EarlySelect;
    use parent -norequire, 'IO::Select';

    sub select {
        my( $class, @handles ) = @_;
        $handles[3] /= 2 if defined $handles[3];
        IO::Select->select(@handles);
        }
    }

# The command ends
sub finish {
    reply( SSH2_MSG_CHANNEL_REQUEST, int32 => 1, str => 'exit-status', int8 => 0, int32 => 3 );
    reply( SSH2_MSG_CHANNEL_EOF, int32 => 1 );
    reply( SSH2_MSG_CHANNEL_CLOSE, int32 => 1 );
    }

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

# The global requests the server got, as the name and whether it wants
# an answer. Nothing is encrypted, so each packet is its length, the
# padding length, and then the type and the rest.
sub keepalives {
    shutdown $client, 1;
    my $sent = '';
    while( sysread $server, my $buffer, 65_536 ) {
        $sent .= $buffer;
        }
    my @requests;
    while( length $sent > 5 ) {
        my( $length, $padding ) = unpack 'N C', $sent;
        my $payload = substr $sent, 5, $length - $padding - 1;
        substr $sent, 0, 4 + $length, '';
        next unless ord $payload == SSH2_MSG_GLOBAL_REQUEST;
        my( $name, $want_reply ) = unpack 'x N/a* C', $payload;
        push @requests, "$name $want_reply";
        }
    @requests;
    }
