#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Buffer;
use Net::SSH::Perl::Constants qw(
    SSH_CMSG_REQUEST_PTY
    SSH_SMSG_SUCCESS
    SSH2_MSG_CHANNEL_OPEN_CONFIRMATION
    SSH2_MSG_CHANNEL_REQUEST );
use Net::SSH::Perl::Packet;
use Net::SSH::Perl::SSH2;

=head1 NAME

12-pty-size.t - check the terminal type and size in a request for a pty

=head1 DESCRIPTION

This test doesn't need a server or a terminal. It replaces
C<GetTerminalSize> so that the size is always the same, and the method
that sends a packet so that it can look at what's inside.

=head2 The size

L<https://github.com/briandfoy/net-ssh-perl/issues/42>

When the client asks for a pty, it sends the size of its terminal as four
numbers. The two protocols put the first two in a different order:

=over 4

=item * SSH2 has the width, then the height (RFC 4254, section 6.2).

=item * SSH1 has the height, then the width
(F<draft-ylonen-ssh-protocol-00.txt>, under C<SSH_CMSG_REQUEST_PTY>).

=back

Both have the width and then the height in pixels after that.

C<cmd> in SSH2 used to send the height first, and SSH1 used to send the
width first. The server can't tell, so it made a terminal that was the
wrong shape. The four numbers in this test are all different, so any two
in the wrong order make it fail.

=head2 The type

L<https://github.com/briandfoy/net-ssh-perl/issues/29>

The request also has the value of C<TERM>. C<cmd> in SSH2 used to stop at
the first character that wasn't a letter, a digit or an underscore, so
C<xterm-color> turned into C<xterm>, which is a different terminal.

The client now sends C<TERM> as it is, whatever is in it. If it isn't
set, the client sends an empty string.

=cut

my %size = ( width => 161, height => 48, xpix => 1610, ypix => 960 );
my @ssh1_order = qw( height width xpix ypix );
my @ssh2_order = qw( width height xpix ypix );

my(@sent, @warnings);
$SIG{__WARN__} = sub { push @warnings, @_ };
{
    no warnings qw( redefine once );
    $INC{'Term/ReadKey.pm'} ||= __FILE__;
    *Term::ReadKey::GetTerminalSize = sub { @size{qw( width height xpix ypix )} };
    *Net::SSH::Perl::Packet::send = sub { push @sent, $_[0]->{data}->bytes; 1 };

    # the SSH1 server says yes to everything
    *Net::SSH::Perl::Packet::read = sub {
        Net::SSH::Perl::Packet->new( $_[1], type => SSH_SMSG_SUCCESS );
        };

    # the SSH2 server opens the channel, and that's all
    *Net::SSH::Perl::SSH2::client_loop = sub {
        my($channel) = @{ $_[0]->channel_mgr->{channels} };
        $channel->{remote_id} = 0;
        $channel->{handlers}{ SSH2_MSG_CHANNEL_OPEN_CONFIRMATION() }{code}->($channel);
        };
    }

for my $type ( 'xterm-color', 'two words', undef ) {
    local $ENV{TERM};
    defined $type ? $ENV{TERM} = $type : delete $ENV{TERM};
    my $name = defined $type ? "TERM is '$type'" : 'TERM is not set';
    my $expected = defined $type ? $type : '';

    for my $method (qw( cmd shell )) {
        subtest "SSH2 $method, $name" => sub {
            my $ssh = connection(2);
            $ssh->$method('true');
            check_request( \&ssh2_pty, $expected, @ssh2_order );
            };
        }

    subtest "SSH1, $name" => sub {
        my $ssh = eval { connection(1) }
            or plan skip_all => "Can't use protocol 1: $@";
        no warnings qw( redefine once );
        local *Net::SSH::Perl::SSH1::_connect = sub { 1 };
        local *Net::SSH::Perl::SSH1::_login   = sub { 1 };
        $ssh->_setup_connection;
        check_request( \&ssh1_pty, $expected, @ssh1_order );
        };
    }

done_testing;

sub connection {
    my $protocol = shift;
    @sent = @warnings = ();
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => $protocol,
        use_pty     => 1,
        user_config => File::Spec->devnull );
    $ssh->set_protocol($protocol);
    $ssh;
    }

sub check_request {
    my($parser, $type, @order) = @_;
    my @requests = grep { defined } map { $parser->($_) } @sent;
    is scalar @requests, 1, 'asks for one pty';
    my($term, @numbers) = @{ $requests[0] };
    is $term, $type, 'sends the right type';
    is_deeply \@numbers, [ @size{@order} ], "sends @order";
    is "@warnings", '', 'no warnings';
    }

# These return nothing if the packet isn't a request for a pty
sub ssh2_pty {
    my $packet = buffer( 'SSH2', shift );
    return unless $packet->get_int8 == SSH2_MSG_CHANNEL_REQUEST;
    $packet->get_int32;                # channel
    return unless $packet->get_str eq 'pty-req';
    $packet->get_int8;                 # want reply
    type_and_size($packet);
    }

sub ssh1_pty {
    my $packet = buffer( 'SSH1', shift );
    return unless $packet->get_int8 == SSH_CMSG_REQUEST_PTY;
    type_and_size($packet);
    }

sub type_and_size {
    my $packet = shift;
    [ $packet->get_str, map { $packet->get_int32 } 1 .. 4 ];
    }

sub buffer {
    my($protocol, $bytes) = @_;
    my $buffer = Net::SSH::Perl::Buffer->new( MP => $protocol );
    $buffer->append($bytes);
    $buffer;
    }
