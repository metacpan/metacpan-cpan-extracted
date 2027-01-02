#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Select;
use POSIX qw( :sys_wait_h );
use Socket;
use Test::More;
use Time::HiRes qw( sleep time );

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg :msg2 );

=head1 NAME

32-shell-raw-mode.t - check that shell sends each key as it's typed

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/65>

In I<ssh>, keys such as Ctrl-A, Ctrl-E and Tab work at the remote shell's
prompt, but they didn't in I<shell>. The remote shell handles those keys
itself, as each one arrives. But the local terminal was in its usual
mode, so it held each line until Enter, and it stopped the program at
Ctrl-C. I<ssh> puts the terminal in raw mode, so it sends each key as
it's typed.

Now I<shell> puts the terminal in raw mode if STDIN is a terminal and
L<Term::ReadKey> is installed, and it puts the terminal back afterward.

This test runs I<shell> in a pseudo-terminal, with a fake server at the
other end of a pair of sockets. It types a key with no Enter after it,
and then Ctrl-C. The server should get both, and I<shell> should still be
running. Then the server ends the session, and the terminal's settings
should be the same as before.

=cut

plan skip_all => "This test needs IO::Pty and Term::ReadKey"
    unless eval { require IO::Pty; require Term::ReadKey; 1 };

# The fake server shouldn't die if the client is already gone
$SIG{PIPE} = 'IGNORE';

my($client, $server, $ssh);

for my $protocol ( 2, 1 ) {
    subtest "SSH$protocol" => sub {
        connection($protocol) or return;
        my $pty = IO::Pty->new;
        my $slave = $pty->slave;
        my $canonical = sub {
            my $termios = POSIX::Termios->new;
            $termios->getattr( fileno $slave );
            $termios->getlflag & POSIX::ICANON();
            };
        my $before = $canonical->();

        my $pid = fork;
        die "Can't fork: $!" unless defined $pid;
        run_shell( $pty, $before ) unless $pid;

        close $client;
        my $started = time;
        sleep 0.05 while $canonical->() && time - $started < 3;
        ok !$canonical->(), 'shell puts the terminal in raw mode';

        my $sent = '';
        for my $key ( 'q', "\cC" ) {
            my $name = $key eq 'q' ? 'a key' : 'Ctrl-C';
            syswrite $pty, $key;
            ok wait_for( $pty, \$sent, pack( 'N/a*', $key ), 3 ), "the server gets $name without Enter";
            }
        wait_for( $pty, \$sent, undef, 0.5 );    # time for a signal to arrive
        is waitpid( $pid, WNOHANG ), 0, 'shell still runs after Ctrl-C';

        eval { finish($protocol) };    # the client might be gone
        $started = time;
        my $done;
        wait_for( $pty, \$sent, undef, 0.05 )
            until ( $done = waitpid $pid, WNOHANG ) || time - $started > 5;
        kill 'KILL', $pid unless $done;
        waitpid $pid, 0 unless $done;
        is $?, 0, 'shell ends, and the terminal is back as it was';
        };
    }

done_testing;

# In the child, with the pseudo-terminal as STDIN and STDOUT. It exits with
# 0 if the terminal is as it was before, and with 1 if shell died.
sub run_shell {
    my($pty, $before) = @_;
    $pty->make_slave_controlling_terminal;
    my $slave = $pty->slave;
    close $pty;
    close $server;
    open STDIN,  '<&', $slave or POSIX::_exit(4);
    open STDOUT, '>&', $slave or POSIX::_exit(4);

    my $ok = eval { $ssh->shell; 1 };
    print STDERR "shell died: $@" unless $ok;
    my $termios = POSIX::Termios->new;
    $termios->getattr(0);
    my $after = $termios->getlflag & POSIX::ICANON();
    POSIX::_exit( !$ok ? 1 : $after == $before ? 0 : 2 );
    }

# Read what the client sends, until it has this or the time is up. Also
# read what's on the screen, since a program can't exit while its terminal
# has output that nobody has read.
sub wait_for {
    my($pty, $sent, $want, $seconds) = @_;
    my $select = IO::Select->new( $server, $pty );
    my $started = time;
    while( time - $started < $seconds ) {
        last if defined $want && index( $$sent, $want ) >= 0;
        for my $fh ( $select->can_read(0.05) ) {
            my $read = sysread $fh, my $buffer, 8192;
            $select->remove($fh) unless $read;
            $$sent .= $buffer if $read && $fh == $server;
            }
        }
    defined $want && index( $$sent, $want ) >= 0;
    }

sub connection {
    my $protocol = shift;
    $ssh = eval {
        require String::CRC32 if $protocol == 1;
        my $ssh = Net::SSH::Perl->new( 'dummy',
            _test       => 1,
            protocol    => $protocol,
            use_pty     => 0,
            user_config => File::Spec->devnull );
        $ssh->set_protocol($protocol);
        no warnings 'redefine';
        *Net::SSH::Perl::SSH1::_login = sub { 1 } if $protocol == 1;
        $ssh;
        } or plan skip_all => "Can't use protocol $protocol: $@";

    socketpair $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $ssh->{session}{sock} = $client;

    if( $protocol == 2 ) {
        $ssh->channel_mgr->new_channel( remote_name => 'dummy' );    # login makes this one
        reply( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION, map { ( int32 => $_ ) } 1, 0, 200_000, 32_768 );
        }
    $ssh;
    }

# The server ends the session
sub finish {
    my $protocol = shift;
    if( $protocol == 1 ) {
        reply( SSH_SMSG_EXITSTATUS, int32 => 0 );
        }
    else {
        reply( SSH2_MSG_CHANNEL_REQUEST, int32 => 1, str => 'exit-status', int8 => 0, int32 => 0 );
        reply( SSH2_MSG_CHANNEL_EOF, int32 => 1 );
        reply( SSH2_MSG_CHANNEL_CLOSE, int32 => 1 );
        }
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
