#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp;
use IO::Handle;
use IO::Select;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg :msg2 );

=head1 NAME

16-stdin-ends.t - check that the module rests after STDIN ends

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/62>

While a command runs, the module waits for something from the server or
from STDIN. At the end of a file, there's nothing more to read, but the
system says that STDIN is ready every time. F</dev/null> is like that
from the start, and that's what STDIN is under cron. This module kept
trying to read it, and used a whole CPU until the command ended.

This test doesn't need a server. It replaces the part that waits, so it
knows when the module has nothing to do. Only then does the command end.
If STDIN is ready too many times first, the test dies.

L<https://github.com/briandfoy/net-ssh-perl/issues/19>

On Windows, the system can wait only for sockets. SSH1 waited for STDIN
too, so it never noticed anything from the server, and hung. The test
with an empty file checks for that.

=cut

my($client, $server, $ssh, $stdin_ready, $finish);

{
    no warnings qw( redefine once );
    my $select = \&IO::Select::select;
    my $wait = sub {
        my($read, $write) = @_;
        while(1) {
            my @ready = $select->( 'IO::Select', $read, $write, undef, 0.1 );
            if( !@ready ) {
                die "The command ended, but the module is still waiting\n" unless $finish;
                $finish->();
                undef $finish;
                next;
                }
            $stdin_ready++ if grep { $_ != $client } @{ $ready[0] };
            die "STDIN is still ready\n" if $stdin_ready > 5;
            return @ready;
            }
        };
    *IO::Select::select   = sub { $wait->( @_[ 1, 2 ] ) };
    *IO::Select::can_read = sub { @{ ( $wait->( $_[0] ) )[0] } };
    }

for my $protocol ( 1, 2 ) {
    for my $input ( '', 'some input' ) {
        my $name = length $input ? 'a short file' : 'an empty file';
        subtest "SSH$protocol, STDIN is $name" => sub {
            plan skip_all => "Windows can't use STDIN for this"
                if $^O eq 'MSWin32' and length $input;
            connection($protocol) or return;

            open my $old, '<&', \*STDIN or die "Can't save STDIN: $!";
            my $file = File::Temp->new;
            print {$file} $input;
            close $file;
            open STDIN, '<', $file->filename or die "Can't change STDIN: $!";
            my($out, $err, $exit) = eval { $ssh->cmd('command') };
            my $error = $@;
            open STDIN, '<&', $old or die "Can't restore STDIN: $!";

            is $error, '', 'cmd lives';
            is $exit, 3, 'the exit status comes back';
            shutdown $client, 1;
            sysread $server, my $sent, 65_536;
            like $sent, qr/\Q$input/, 'the input arrives';
            };
        }
    }

done_testing;

sub connection {
    my $protocol = shift;
    $ssh = eval {
        require String::CRC32 if $protocol == 1;
        my $ssh = Net::SSH::Perl->new( 'dummy',
            _test       => 1,
            protocol    => $protocol,
            user_config => File::Spec->devnull );
        $ssh->set_protocol($protocol);
        no warnings 'redefine';
        *Net::SSH::Perl::SSH1::_login = sub { 1 } if $protocol == 1;
        $ssh;
        } or plan skip_all => "Can't use protocol $protocol: $@";

    socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $ssh->{session}{sock} = $client;
    $stdin_ready = 0;

    if( $protocol == 1 ) {
        $finish = sub { reply( SSH_SMSG_EXITSTATUS, int32 => 3 ) };
        }
    else {
        $ssh->channel_mgr->new_channel( remote_name => 'dummy' );    # login makes this one
        reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, map { ( int32 => $_ ) } 1, 0, 200_000, 32_768 );
        $finish = sub {
            reply( SSH2_MSG_CHANNEL_REQUEST, int32 => 1, str => 'exit-status', int8 => 0, int32 => 3 );
            reply( SSH2_MSG_CHANNEL_EOF, int32 => 1 );
            reply( SSH2_MSG_CHANNEL_CLOSE, int32 => 1 );
            };
        }
    $ssh;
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
