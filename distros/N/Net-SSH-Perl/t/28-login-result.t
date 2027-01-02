#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( SSH2_MSG_CHANNEL_OPEN_CONFIRMATION );
use Net::SSH::Perl::Packet;

=head1 NAME

28-login-result.t - check that login returns true or dies

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/21>

C<login> dies if the server refuses it. If it worked, it returned whatever
its last statement did. That was usually false, so this died after a good
login:

    $ssh->login( $user, $pass ) or die;

With SSH1, it could be the password. Now C<login> returns 1 if it doesn't
die. Other modules depend on it dying, so this test checks that too.

=cut

my($allowed, @keep);
{
    no warnings 'redefine';
    require Net::SSH::Perl::SSH2;
    *Net::SSH::Perl::SSH2::_login = sub { $allowed };
    }

my @arguments = (
    [ 'a user',                  'nobody' ],
    [ 'a password',              'nobody', 'secret' ],
    [ 'a password that is 0',    'nobody', 0 ],
    [ 'no shell',                'nobody', 'secret', 'no shell' ],
    [ 'no arguments' ],
    );

for my $protocol ( 1, 2 ) {
    subtest "SSH$protocol" => sub {
        plan skip_all => 'SSH1 needs more modules'
            if $protocol == 1 && !eval { require Net::SSH::Perl::SSH1 };
        $allowed = 1;
        for my $arguments (@arguments) {
            my($name, @args) = @$arguments;
            is eval { connection($protocol)->login(@args) }, 1, "$name, it returns 1" or diag $@;
            is_deeply [ eval { connection($protocol)->login(@args) } ], [1], "$name, it returns 1 in a list";
            }
        };
    }

subtest 'the server refuses it' => sub {
    $allowed = 0;
    my $result = eval { connection(2)->login( 'nobody', 'wrong' ); 'it returned' };
    is $result, undef, 'it does not return';
    like $@, qr/^Permission denied at /, 'the error has the reason';
    };

done_testing;

sub connection {
    my $protocol = shift;
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => $protocol,
        user_config => File::Spec->devnull );
    $ssh->set_protocol($protocol);
    return $ssh if $protocol == 1;    # it doesn't use the connection yet

    socketpair my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    @keep = $server;

    # The server has already allowed the channel that login opens
    $ssh->{session}{sock} = $server;
    my $packet = $ssh->packet_start(SSH2_MSG_CHANNEL_OPEN_CONFIRMATION);
    $packet->put_int32($_) for 0, 0, 200_000, 32_768;
    $packet->send;
    $ssh->{session}{sock} = $client;
    $ssh;
    }
