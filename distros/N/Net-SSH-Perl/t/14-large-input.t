#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Handle;
use IO::Select;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Constants qw( :msg2 );
use Net::SSH::Perl::Packet;
use Net::SSH::Perl::SSH2;

=head1 NAME

14-large-input.t - check commands with a lot of input or output

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/3>

In SSH2, the server says how much data it's ready to take. That's the
window. The client can send until it has used up the window, and then it
has to wait for the server to make the window larger.

This module used to wait after two packets. The server still had room, so
it had nothing to say, and both sides waited forever. It often worked
anyway if STDIN was at the end of the file, because that kept the loop
going.

This test doesn't need a server. It replaces the method that sends a
packet, and gives each packet to a small imitation of a server, which
keeps track of its window and sends its replies through a socket. STDIN
never has anything to read, like a terminal where nobody is typing. If
the client waits when the server has nothing to say, the test dies
instead of waiting forever.

The server does one of these things when the window is used up:

=over 4

=item * reads the data, and makes the window larger

=item * does that, and also sends all of the data back

=item * waits for a whole message of 100,000 bytes, then sends it back,
like SFTP

=item * asks a question, and ends the command when it has the answer

=item * closes the channel, like a command that doesn't read all of its
input. The client can't send anything else on that channel, since a real
server ends the connection if it does.

=item * closes the connection

=back

=head2 Input from STDIN

If C<cmd> has no input of its own, the command gets what's on STDIN. The
module didn't tell the server when STDIN ended, so a command that reads
all of its input, such as C<cat>, never finished.

The end of STDIN isn't the end of the input for C<open2>, or if there's a
handler for the output, since the handler can answer a question.

=head2 Output on STDERR

The client has a window too, and what the command sends to STDOUT and
STDERR both use it up. This module used to make the window larger only
for STDOUT, so after 32 KB on STDERR the server waited forever. One
subtest has the server send all of the data back on STDERR. The server
also checks that the client never makes the window larger than it was at
the start.

=cut

use constant WINDOW => 200_000;

{
    package Local::Select;
    our @ISA = 'IO::Select';
    sub select {
        my($class, $read, $write) = @_;
        my @ready = IO::Select::select( $read, $write, undef, 2 );
        die "The client is waiting, but the server has nothing to say\n" unless @ready;
        @ready;
        }
    }

my($client, $server, $idle, $idle_too, %server);
{
    no warnings 'redefine';
    *Net::SSH::Perl::Packet::send = sub { receive( $_[0]->{data}->bytes ); 1 };
    *Net::SSH::Perl::SSH2::select_class = sub { 'Local::Select' };
    *Net::SSH::Perl::SSH2::_dup = sub { $idle };    # nothing to read, always ready to write
    }

my %size = (
    'several packets'      => 150_000,
    'more than the window' => 1_000_000,
    );

for my $name ( sort keys %size ) {
    my $data = data( $size{$name} );

    subtest "cmd, $name" => sub {
        my($out, $err, $exit) = run( read => $data );
        is $@, '', 'cmd lives';
        ok $server{data} eq $data, 'all of the data arrives';
        is $out, length $data, 'the output comes back';
        check_server();
        };

    subtest "cmd, $name, and the server sends it back" => sub {
        my($out) = run( echo => $data );
        is $@, '', 'cmd lives';
        ok defined $out && $out eq $data, 'all of the data comes back';
        check_server();
        };

    subtest "cmd, $name, and the server sends it back on STDERR" => sub {
        my($out, $err) = run( stderr => $data );
        is $@, '', 'cmd lives';
        ok defined $err && $err eq $data, 'all of the data comes back';
        is length( $out // '' ), 0, 'nothing is on STDOUT';
        check_server();
        };
    }

subtest 'cmd, the command ends early' => sub {
    my($out, $err, $exit) = run( stop => data(1_000_000) );
    is $@, '', 'cmd lives';
    is $out, 'enough', 'the output comes back';
    is $exit, 3, 'the exit status comes back';
    check_server();
    };

subtest 'cmd, the server closes the connection' => sub {
    run( disconnect => data(1_000_000) );
    like $@, qr/^Connection closed by remote host/, 'cmd dies';
    };

for my $mode (qw( read stop )) {
    subtest "open2, the server's action is $mode" => sub {
        my $data = data(1_000_000);
        my $ssh = connection($mode);
        eval {
            my($read, $write) = $ssh->open2('command');
            print {$write} $data;
            close $write;
            };
        is $@, '', 'open2 lives';
        ok $server{data} eq $data, 'all of the data arrives' if $mode eq 'read';
        check_server();
        };
    }

subtest 'open2, reading before closing' => sub {
    my $data = data(100_000);
    my $ssh = connection('whole');
    my $received = '';
    eval {
        my($read, $write) = $ssh->open2('command');
        print {$write} $data;
        while( length $received < length $data ) {
            sysread $read, my $buffer, 65_536 or last;
            $received .= $buffer;
            }
        };
    is $@, '', 'open2 lives';
    ok $received eq $data, 'all of the data comes back';
    is "@{ $server{errors} }", '', 'the client follows the rules';
    };

subtest 'cmd, the input comes from STDIN' => sub {
    my $data = data(100_000);
    my $ssh = connection('read');
    syswrite $idle_too, $data;
    close $idle_too;
    my($out) = eval { $ssh->cmd('command') };
    is $@, '', 'cmd lives';
    ok $server{data} eq $data, 'all of the data arrives';
    is $out, length $data, 'the output comes back';
    check_server();
    };

subtest 'cmd, a handler sends input after STDIN ends' => sub {
    my $ssh = connection('prompt');
    close $idle_too;
    $ssh->register_handler( stdout => sub { $_[0]->send_data('the answer') } );
    eval { $ssh->cmd('command') };
    is $@, '', 'cmd lives';
    is $server{data}, 'the answer', 'the answer arrives';
    is "@{ $server{errors} }", '', 'the client follows the rules';
    };

subtest 'open2, sending input after STDIN ends' => sub {
    my $data = data(100_000);
    my $ssh = connection('read');
    close $idle_too;
    eval {
        my($read, $write) = $ssh->open2('command');
        print {$write} $data;
        close $write;
        };
    is $@, '', 'open2 lives';
    ok $server{data} eq $data, 'all of the data arrives';
    check_server();
    };

done_testing;

sub data { substr join( '', map { "$_ " } 1 .. $_[0] / 5 ), 0, $_[0] }

sub run {
    my($mode, $data) = @_;
    my $ssh = connection($mode);
    my @result = eval { $ssh->cmd( 'command', $data ) };
    @result;
    }

sub connection {
    %server = ( mode => shift, data => '', window => WINDOW, client_window => 0, queue => '', errors => [] );

    for ( [ \$client, \$server ], [ \$idle, \$idle_too ] ) {
        socketpair ${ $_->[0] }, ${ $_->[1] }, AF_UNIX, SOCK_STREAM, PF_UNSPEC
            or die "Can't make a pair of sockets: $!";
        }
    for my $socket ( $client, $server, $idle, $idle_too ) {
        setsockopt $socket, SOL_SOCKET, $_, 262_144 for SO_SNDBUF, SO_RCVBUF;
        }

    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull );
    $ssh->set_protocol(2);
    $ssh->{session}{sock} = $client;
    $ssh->channel_mgr->new_channel( remote_name => 'dummy' );    # login makes this one
    $ssh;
    }

sub check_server {
    ok $server{eof} || $server{mode} eq 'stop', 'the server knows that it has everything';
    is "@{ $server{errors} }", '', 'the client follows the rules';
    }

# Everything from here on is the server.

sub receive {
    my $packet = Net::SSH::Perl::Buffer->new( MP => 'SSH2' );
    $packet->append(shift);
    my $type = $packet->get_int8;
    push @{ $server{errors} }, "sent type $type after the close" if $server{closed};

    if( $type == SSH2_MSG_CHANNEL_OPEN ) {
        $packet->get_str;
        $server{id} = $packet->get_int32;
        $server{client_window} = $server{client_start} = $packet->get_int32;
        reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, 'N4', $server{id}, 0, WINDOW, 32_768 );
        return;
        }

    $packet->get_int32;    # channel
    if( $type == SSH2_MSG_CHANNEL_REQUEST ) {
        $packet->get_str;
        reply( SSH2_MSG_CHANNEL_SUCCESS, 'N', $server{id} ) if $packet->get_int8;
        $server{queue} = 'question?' if $server{mode} eq 'prompt';
        send_queue();
        }
    elsif( $type == SSH2_MSG_CHANNEL_DATA ) {
        my $data = $packet->get_str;
        push @{ $server{errors} }, 'sent no data' unless length $data;
        push @{ $server{errors} }, 'sent data after EOF' if $server{eof};
        $server{data}   .= $data;
        $server{queue}  .= $data if sends_back();
        $server{queue}   = $server{data} if $server{mode} eq 'whole' and length $server{data} == 100_000;
        $server{window} -= length $data;
        push @{ $server{errors} }, 'sent more than the window' if $server{window} < 0;
        finish(0) if $server{mode} eq 'prompt';
        send_queue();
        window_used_up() if $server{window} <= 0;
        }
    elsif( $type == SSH2_MSG_CHANNEL_WINDOW_ADJUST ) {
        $server{client_window} += $packet->get_int32;
        push @{ $server{errors} }, 'made its window too large'
            if $server{client_window} > $server{client_start};
        send_queue();
        }
    elsif( $type == SSH2_MSG_CHANNEL_EOF ) {
        $server{eof}   = 1;
        $server{queue} = length $server{data} unless sends_back();
        send_queue();
        }
    elsif( $type == SSH2_MSG_CHANNEL_CLOSE ) {
        $server{closed} = 1;
        }
    }

sub sends_back { $server{mode} =~ /^(?:echo|stderr)$/ }

sub window_used_up {
    if( $server{mode} eq 'stop' ) {
        $server{queue} = 'enough';
        $server{eof_sent} or finish(3);
        }
    elsif( $server{mode} eq 'disconnect' ) {
        close $server;
        }
    else {
        $server{window} = WINDOW;
        reply( SSH2_MSG_CHANNEL_WINDOW_ADJUST, 'NN', $server{id}, WINDOW );
        }
    }

sub send_queue {
    my $data = substr $server{queue}, 0, $server{client_window}, '';
    $server{client_window} -= length $data;
    if( length $data ) {
        $server{mode} eq 'stderr'
            ? reply( SSH2_MSG_CHANNEL_EXTENDED_DATA, 'N2N/a*', $server{id}, 1, $data )
            : reply( SSH2_MSG_CHANNEL_DATA, 'NN/a*', $server{id}, $data );
        }
    finish(0) if $server{eof} and !length $server{queue} and !$server{eof_sent};
    }

sub finish {
    my $exit = shift;
    $server{eof_sent} = 1;
    send_queue();
    reply( SSH2_MSG_CHANNEL_REQUEST, 'NN/a*CN', $server{id}, 'exit-status', 0, $exit );
    reply( SSH2_MSG_CHANNEL_EOF, 'N', $server{id} );
    reply( SSH2_MSG_CHANNEL_CLOSE, 'N', $server{id} );
    }

# Send a packet without encryption
sub reply {
    my($type, $format, @fields) = @_;
    my $payload = pack "C$format", $type, @fields;
    my $padding = 8 - ( 5 + length $payload ) % 8;
    $padding += 8 if $padding < 4;
    my $packet = pack 'NCa*x' . $padding, 1 + $padding + length $payload, $padding, $payload;
    my $length = syswrite $server, $packet;
    die "The test can't send a reply" unless $length and $length == length $packet;
    }
