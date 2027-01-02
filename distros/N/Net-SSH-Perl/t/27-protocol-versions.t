#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use IO::Handle;
use Socket;
use Test::More;

use Net::SSH::Perl;

=head1 NAME

27-protocol-versions.t - check that we and the server agree on a protocol

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/60>

The server says which version of the protocol it has, and the module
chooses one that it can use too. If there isn't one, it has to stop.

The module did that only when it wanted SSH2 and the server had SSH1. If
it wanted SSH1 and the server had SSH2, it gave warnings about undefined
values and went on with SSH1. The server then hung up, so the error was
about a closed connection.

For each pair of versions, this test sends the server's version to the
module. If they can't agree, it checks for the right error, that there
are no warnings, and that the module doesn't send anything.

=cut

my @differ = (
    # protocol, the server's version, the versions in the error
    [ '1',   '2.0',  '1 vs. 2' ],
    [ '2',   '1.5',  '2 vs. 1' ],
    [ '1',   '3.0',  '1 vs. 3' ],
    [ '2',   '3.0',  '2 vs. 3' ],
    [ '1,2', '37.0', '2 vs. 37' ],
    );
for my $differ (@differ) {
    my($protocol, $version, $versions) = @$differ;
    subtest "protocol $protocol, the server has $version" => sub {
        my($error, $sent, $warnings) = exchange( $protocol, $version );
        like $error, qr/^Protocol major versions differ: \Q$versions\E at /, 'the error has the versions';
        is $sent, '', 'nothing goes to the server';
        is_deeply $warnings, [], 'there are no warnings';
        };
    }

my @agree = (
    # protocol, the server's version, the one to use
    [ '2',   '2.0',  '2.0' ],
    [ '2',   '1.99', '2.0' ],
    [ '2,1', '1.99', '2.0' ],
    [ '1,2', '2.0',  '2.0' ],
    [ '1',   '1.5',  '1.5' ],
    [ '1',   '1.99', '1.5' ],
    [ '1,2', '1.99', '1.5' ],
    );
for my $agree (@agree) {
    my($protocol, $version, $use) = @$agree;
    subtest "protocol $protocol, the server has $version" => sub {
        plan skip_all => 'SSH1 needs more modules'
            if $use eq '1.5' && !eval { require Net::SSH::Perl::SSH1 };
        my($error, $sent, $warnings) = exchange( $protocol, $version );
        is $error, '', 'there is no error';
        like $sent, qr/^SSH-\Q$use\E-/, "we use $use";
        is_deeply $warnings, [], 'there are no warnings';
        };
    }

done_testing;

sub exchange {
    my($protocol, $version) = @_;
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    socketpair my $client, my $server, AF_UNIX, SOCK_STREAM, PF_UNSPEC
        or die "Can't make a pair of sockets: $!";
    $_->autoflush for $client, $server;
    print {$server} "SSH-$version-test\r\n";

    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test           => 1,
        protocol        => $protocol,
        privileged      => 0,
        connect_timeout => 5,
        user_config     => File::Spec->devnull );
    $ssh->{session}{sock} = $client;
    my $error = eval { $ssh->_exchange_identification; 1 } ? '' : $@;

    shutdown $client, 1;
    my $sent = do { local $/; <$server> };
    ( $error, defined $sent ? $sent : '', \@warnings );
    }
