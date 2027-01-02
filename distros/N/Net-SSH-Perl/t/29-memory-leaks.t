#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Scalar::Util qw( weaken );
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::AuthMgr;
use Net::SSH::Perl::Constants qw( :msg :msg2 );
use Net::SSH::Perl::Packet;

=head1 NAME

29-memory-leaks.t - check that a connection doesn't leave anything behind

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/5>

Perl frees an object when nothing refers to it. If two objects refer to
each other, or an object has a function that refers to the object, that
never happens. A program that made many connections used more and more
memory:

=over 4

=item * With SSH2, each login left the objects that did the authentication.

=item * With SSH1, each C<cmd> or C<open2> left the whole connection.

=back

This test does each of those with a server that has already answered, and
checks that perl frees the objects.

=cut

my %freed;
{
    require Net::SSH::Perl::Auth::Password;
    no warnings 'once';
    *Net::SSH::Perl::AuthMgr::DESTROY        = sub { $freed{AuthMgr}++ };
    *Net::SSH::Perl::Auth::Password::DESTROY = sub { $freed{Auth}++ };
    }

my $server;

subtest 'SSH2, the login works' => sub {
    is login(SSH2_MSG_USERAUTH_SUCCESS), 1, 'the server allows it';
    is_deeply \%freed, { AuthMgr => 1, Auth => 1 }, 'both objects are gone';
    };

subtest 'SSH2, the server refuses the login' => sub {
    is login( SSH2_MSG_USERAUTH_FAILURE, str => 'other', int8 => 0 ), 0, 'the server refuses it';
    is_deeply \%freed, { AuthMgr => 1, Auth => 1 }, 'both objects are gone';
    };

subtest 'SSH1' => sub {
    plan skip_all => 'SSH1 needs more modules'
        unless eval { require String::CRC32; require Net::SSH::Perl::SSH1 };
    no warnings 'redefine';
    local *Net::SSH::Perl::SSH1::_login = sub { 1 };

    my $ssh = ssh1();
    my($out, $err, $exit) = $ssh->cmd( 'command', '' );
    is_deeply [ $out, $err, $exit ], [ 'output', 'error', 3 ], 'cmd returns everything';
    weaken $ssh;
    is $ssh, undef, 'the connection is gone after cmd';

    $ssh = ssh1();
    my $handled = '';
    $ssh->register_handler( 'stdout', sub { $handled .= $_[1]->get_str } );
    $ssh->cmd( 'command', '' );
    is $handled, 'output', 'a handler gets the output';
    weaken $ssh;
    is $ssh, undef, 'the connection is gone after cmd with a handler';

    $ssh = ssh1();
    my($read, $write) = $ssh->open2('command');
    read $read, my $data, 100;
    is $data, 'output', 'open2 reads the output';
    is read( $read, $data, 100 ), 0, 'there is nothing else to read';
    ok eof $read, 'that is the end';
    undef $_ for $read, $write;
    weaken $ssh;
    is $ssh, undef, 'the connection is gone after open2';
    };

done_testing;

sub connection {
    my $protocol = shift;
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test           => 1,
        protocol        => $protocol,
        identities_only => 1,
        user_config     => File::Spec->devnull );
    $ssh->set_protocol($protocol);
    socketpair my $client, $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $ssh->{session}{sock} = $client;
    $ssh;
    }

sub login {
    my @result = @_;
    %freed = ();
    my $ssh = connection(2);
    $ssh->config->set( user => 'nobody' );
    $ssh->config->set( pass => 'secret' );
    $ssh->config->set( auth_password => 1 );
    reply( $ssh, SSH2_MSG_SERVICE_ACCEPT, str => 'ssh-userauth' );
    reply( $ssh, SSH2_MSG_USERAUTH_FAILURE, str => 'password', int8 => 0 );
    reply( $ssh, @result );
    Net::SSH::Perl::AuthMgr->new($ssh)->authenticate;
    }

sub ssh1 {
    my $ssh = connection(1);
    reply( $ssh, SSH_SMSG_STDOUT_DATA, str => 'output' );
    reply( $ssh, SSH_SMSG_STDERR_DATA, str => 'error' );
    reply( $ssh, SSH_SMSG_EXITSTATUS, int32 => 3 );
    $ssh;
    }

# Send a packet from the server's end
sub reply {
    my($ssh, $type, @fields) = @_;
    local $ssh->{session}{sock} = $server;
    my $packet = $ssh->packet_start($type);
    while( my($kind, $value) = splice @fields, 0, 2 ) {
        my $method = "put_$kind";
        $packet->$method($value);
        }
    $packet->send;
    }
