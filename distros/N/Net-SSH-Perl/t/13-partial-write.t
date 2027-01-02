#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Handle;
use IO::Select;
use Socket;
use Test::More;
use Time::HiRes ();

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( SSH_CMSG_STDIN_DATA SSH2_MSG_CHANNEL_DATA );
use Net::SSH::Perl::Packet;

=head1 NAME

13-partial-write.t - check that the whole packet is sent

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/43>

C<syswrite> can send only the first part of the data, or none of it. That
happens when the socket's buffer is full, because the other end is slow,
or when a signal interrupts it. This module used to ignore that, so the
rest of the packet was lost and the other end couldn't make sense of
anything after it.

Each subtest sends a packet that is much larger than the socket's buffer
and then a small one, and checks that both of them arrive. It doesn't
need a server: the test has both ends of the connection.

=over 4

=item * With a slow server, the test reads from the other end only when
the module waits until it can write. The first time, it doesn't read
anything, which is what happens if a signal interrupts the wait.

=item * With a signal, the socket blocks, and a timer goes off while
C<syswrite> is stuck. The signal handler reads from the other end.

=back

If the other end closes the connection, the module has to say so. That
can't hide the reason for a disconnection, though, since SSH1 sends a
packet with the reason first.

=cut

my %type = ( 1 => SSH_CMSG_STDIN_DATA, 2 => SSH2_MSG_CHANNEL_DATA );
# Windows takes several packets before its socket is full
my $count = $^O eq 'MSWin32' ? 30 : 1;
my @data = ( ( join '', map { "$_ " } 1 .. 30_000 ) x $count, 'the next packet' );

my($client, $server, $received, $waits);

{
    no warnings 'redefine';
    my $can_write = \&IO::Select::can_write;
    *IO::Select::can_write = sub {
        return unless $waits++;
        my @ready;
        do { read_all() } until @ready = $can_write->( $_[0], 0.01 );
        @ready;
        };
    }

for my $protocol ( 1, 2 ) {
    subtest "SSH$protocol, slow server" => sub {
        my $ssh = connection($protocol) or return;
        non_blocking($client);
        check_packets( $ssh, $protocol );
        ok $waits, 'it had to wait';
        };

    subtest "SSH$protocol, signal" => sub {
        plan skip_all => 'Windows has no signal for this' if $^O eq 'MSWin32';
        my $ssh = connection($protocol) or return;
        my $signals = 0;
        local $SIG{ALRM} = sub { $signals++; read_all() };
        Time::HiRes::ualarm( 20_000, 20_000 );
        check_packets( $ssh, $protocol );
        ok $signals, 'there was a signal';
        };

    subtest "SSH$protocol, closed connection" => sub {
        plan skip_all => 'Windows can take a while to notice' if $^O eq 'MSWin32';
        my $ssh = connection($protocol) or return;
        close $server;
        local $SIG{PIPE} = 'IGNORE';
        eval { send_packet( $ssh, $protocol, 'data' ) };
        like $@, qr/^Write to socket failed: /, 'sending a packet dies';
        eval { $ssh->fatal_disconnect('the reason') };
        like $@, qr/^the reason/, 'fatal_disconnect still gives the reason';
        };
    }

done_testing;

sub connection {
    my $protocol = shift;
    my $ssh = eval {
        require String::CRC32 if $protocol == 1;
        my $ssh = Net::SSH::Perl->new( 'dummy',
            _test       => 1,
            protocol    => $protocol,
            user_config => File::Spec->devnull );
        $ssh->set_protocol($protocol);
        $ssh;
        } or plan skip_all => "Can't use protocol $protocol: $@";

    socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    setsockopt $client, SOL_SOCKET, SO_SNDBUF, 4096;
    non_blocking($server);
    $ssh->{session}{sock} = $client;
    $received = '';
    $waits    = 0;
    $ssh;
    }

# The same thing that Net::SSH::Perl does
sub non_blocking {
    my $socket = shift;
    if( $^O eq 'MSWin32' ) {
        my $yes = 1;
        ioctl $socket, 0x8004667e, \\$yes;
        }
    else {
        IO::Handle::blocking( $socket, 0 );
        }
    }

sub read_all {
    while( sysread $server, my $buffer, 65_536 ) { $received .= $buffer }
    }

sub send_packet {
    my($ssh, $protocol, $data) = @_;
    my $packet = $ssh->packet_start( $type{$protocol} );
    $packet->put_str($data);
    $packet->send;
    }

sub check_packets {
    my($ssh, $protocol) = @_;
    eval { send_packet( $ssh, $protocol, $_ ) for @data };
    my $error = $@;
    Time::HiRes::ualarm(0) unless $^O eq 'MSWin32';
    is $error, '', 'sends the packets';

    # wait for the last of it
    while( IO::Select->new($server)->can_read(0.1) ) {
        my $length = length $received;
        read_all();
        last if $length == length $received;
        }

    # now read them, as the other end would
    $ssh->incoming_data->append($received);
    for my $n ( 0 .. $#data ) {
        my $packet = eval { Net::SSH::Perl::Packet->read_poll($ssh) };
        ok $packet && $packet->get_str eq $data[$n], 'packet ' . ( $n + 1 ) . ' arrives';
        }
    }
