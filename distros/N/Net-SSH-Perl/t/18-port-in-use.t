#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Scalar::Util qw( dualvar );
use Socket;
use Test::More;

=head1 NAME

18-port-in-use.t - check that a local port that's in use is skipped

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/16>

With the C<privileged> or C<bind_address> options, the module tries one
local port after another until it finds a free one. To tell that a port
was in use, it looked for "Address already in use" in the error message.
That text can be in another language, and Windows has different text even
in English. The module then died instead of trying the next port.

With C<bind_address>, the first port is 10000. This test makes sure that
port is in use, and changes the text of the error to German, as some
systems would. The module should use a later port.

=cut

BEGIN {
    no warnings 'once';
    *CORE::GLOBAL::bind = sub (*$) {
        my $ok = CORE::bind( $_[0], $_[1] );
        *! = \dualvar( $!, 'Die Adresse wird bereits verwendet' ) unless $ok;
        $ok;
        };
    }

use Net::SSH::Perl;

my $first_port = 10_000;

# If this can't have the port, something else does, and that's fine too
socket my $taken, AF_INET, SOCK_STREAM, getprotobyname('tcp')
    or die "Can't create a socket: $!";
CORE::bind( $taken, sockaddr_in( $first_port, INADDR_LOOPBACK ) );
listen $taken, 1;

my $ssh = Net::SSH::Perl->new( 'dummy',
    _test       => 1,
    protocol    => 2,
    privileged  => 0,    # root starts at 1023 otherwise
    user_config => File::Spec->devnull,
    options     => [ 'BindAddress 127.0.0.1' ] );

my $sock = eval { $ssh->_create_socket };
is $@, '', 'a port in use is not an error';
cmp_ok $ssh->config->get('localport') || 0, '>', $first_port, 'it uses a later port';

done_testing;
