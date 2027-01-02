#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp;
use IO::Handle;
use Socket;
use Test::More;
use Time::HiRes qw( time );

use Net::SSH::Perl;

=head1 NAME

20-connect-timeout.t - check that ConnectTimeout limits the wait

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/32>

L<https://github.com/briandfoy/net-ssh-perl/issues/70>

The module ignored C<ConnectTimeout>, so it could wait forever for a
server that didn't answer. There are three places where that can happen:

=over 4

=item * the system can't connect

=item * the server never sends its version, perhaps because it isn't an SSH
server (L<https://github.com/briandfoy/net-ssh-perl/issues/22>)

=item * the server stops during the key exchange

=back

This test makes a server like that for each one, and checks that the
module gives up in time. Most of them use a fraction of a second, which
only the constructor's C<connect_timeout> allows, so the test is quick.

=cut

my $too_long = 5;

subtest 'the setting' => sub {
    my %seconds = ( 0 => 0, 5 => 5, '90s' => 90, '1m30s' => 90, '2H' => 7200, none => 0 );
    for my $value ( sort keys %seconds ) {
        my $ssh = Net::SSH::Perl->new( 'dummy', settings( options => [ "ConnectTimeout $value" ] ) );
        is $ssh->config->get('connect_timeout'), $seconds{$value}, "the time is $value";
        }

    my $ssh = Net::SSH::Perl->new( 'dummy', settings() );
    is $ssh->config->get('connect_timeout'), 30, 'the default';

    my $file = File::Temp->new;
    print {$file} "ConnectTimeout 0\n";
    close $file or die "Can't write the config file: $!";
    $ssh = Net::SSH::Perl->new( 'dummy', settings( user_config => $file->filename ) );
    is $ssh->config->get('connect_timeout'), 0, 'the time is 0 in a config file';

    my $warning = '';
    local $SIG{__WARN__} = sub { $warning .= shift };
    $ssh = Net::SSH::Perl->new( 'dummy', settings( options => [ 'ConnectTimeout soon' ] ) );
    is $ssh->config->get('connect_timeout'), 30, 'the default, if it is not a time';
    like $warning, qr/ConnectTimeout/, 'there is a warning about that';
    };

subtest 'connecting' => sub {
    my($server, $port) = server();
    close $server;
    gives_up( sub { connect_to( $port, $too_long * 2 ) }, qr/Can't connect/, 'a closed port' );
    unlike $@, qr/timed out/i, 'the error has the real reason';

    my($hangs, @keep) = port_that_hangs() or plan skip_all => "Can't make a port that hangs";
    gives_up( sub { connect_to( $hangs, 0.3 ) }, qr/Can't connect.*\S/, 'a port that never answers' );
    };

subtest 'no version from the server' => sub {
    my($server, $port) = server();
    gives_up( sub { Net::SSH::Perl->new( '127.0.0.1',
        settings( _test => 0, port => $port, options => [ 'ConnectTimeout 1' ] ) ) },
        qr/Timed out waiting for 127\.0\.0\.1/, 'a server that says nothing' );
    };

for my $protocol ( 1, 2 ) {
    subtest "SSH$protocol, no key exchange" => sub {
        socketpair my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
            or die "Can't make a pair of sockets: $!";
        $_->autoflush for $client, $server;
        my $ssh = eval {
            my $ssh = Net::SSH::Perl->new( 'dummy',
                settings( protocol => $protocol, connect_timeout => 0.3 ) );
            $ssh->set_protocol($protocol);
            $ssh;
            } or plan skip_all => "Can't use protocol $protocol: $@";
        $ssh->{session}{sock} = $client;
        IO::Handle::blocking( $client, 0 );
        $ssh->config->set( user => 'nobody' );
        gives_up( sub { $ssh->_login }, qr/Timed out waiting for dummy/, 'a server that stops' );
        };
    }

done_testing;

sub settings {
    return (
        _test       => 1,
        protocol    => 2,
        privileged  => 0,
        user_config => File::Spec->devnull,
        @_ );
    }

sub connect_to {
    my($port, $timeout) = @_;
    Net::SSH::Perl->new( '127.0.0.1',
        settings( _test => 0, port => $port, connect_timeout => $timeout ) );
    }

sub gives_up {
    my($code, $error, $name) = @_;
    my $start = time;
    eval {
        local $SIG{ALRM} = sub { die "It's still waiting\n" };
        alarm $too_long;
        $code->();
        alarm 0;
        };
    my $result = $@;
    alarm 0;
    like $result, $error, "$name, the error";
    cmp_ok time - $start, '<', $too_long, "$name, the time";
    $@ = $result;
    }

# The system finishes the connection, but nothing ever reads from it
sub server {
    socket my $server, AF_INET, SOCK_STREAM, getprotobyname('tcp') or die "Can't make a socket: $!";
    bind $server, sockaddr_in( 0, INADDR_LOOPBACK ) or die "Can't bind: $!";
    listen $server, 5 or die "Can't listen: $!";
    my($port) = sockaddr_in( getsockname $server );
    ( $server, $port );
    }

# Systems differ. On macOS it's a port that isn't listening yet. On Linux
# and Windows it's one with too many connections waiting.
sub port_that_hangs {
    socket my $server, AF_INET, SOCK_STREAM, getprotobyname('tcp') or return;
    bind $server, sockaddr_in( 0, INADDR_LOOPBACK ) or return;
    my $address = getsockname $server;
    my($port) = sockaddr_in($address);
    my @keep = $server;
    for my $try ( 0 .. 5 ) {
        listen $server, 0 if $try == 1;
        socket my $client, AF_INET, SOCK_STREAM, getprotobyname('tcp') or return;
        if( $^O eq 'MSWin32' ) { my $on = 1; ioctl $client, 0x8004667e, \\$on }
        else                   { IO::Handle::blocking( $client, 0 ) }
        push @keep, $client;
        next if connect $client, $address;
        vec( my $write = '', fileno $client, 1 ) = 1;
        my $failed = $write;
        return ( $port, @keep ) if select( undef, $write, $failed, 0.3 ) == 0;
        }
    return;
    }
