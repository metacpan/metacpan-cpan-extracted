#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Handle;
use Socket;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :msg2 );

=head1 NAME

17-perl-l.t - check that perl's -l switch doesn't change what we send

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/12>

The client starts by sending a line with its version, and the first
packet comes right after it. The C<-l> switch sets C<$\>, which C<print>
adds to everything. The module used C<print> for the version, so the
server got an extra newline. It took that as the start of the packet's
length, and disconnected with "Bad packet length 167772160", which is
0x0a000000.

This test sets C<$\> and C<$,>, then has the module send its version and
a packet to a socket. There shouldn't be anything extra in between.

=cut

socketpair my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
    or die "Can't make a pair of sockets: $!";
$client->autoflush;    # as the module does when it connects
syswrite $server, "SSH-2.0-test\n";

my $ssh = Net::SSH::Perl->new( 'dummy',
    _test       => 1,
    protocol    => 2,
    user_config => File::Spec->devnull );
$ssh->{session}{sock} = $client;

{
    local $\ = "\n";
    local $, = ',';
    $ssh->_exchange_identification;
    my $packet = $ssh->packet_start(SSH2_MSG_IGNORE);
    $packet->put_str('some data');
    $packet->send;
    }

sysread $server, my $sent, 65_536;
my($version, $packet) = split /(?<=\n)/, $sent, 2;

is $version, $ssh->client_version_string . "\n", 'the version is first';
is unpack( 'N', $packet ), length($packet) - 4, 'the packet is right after it, with the right length';

done_testing;
