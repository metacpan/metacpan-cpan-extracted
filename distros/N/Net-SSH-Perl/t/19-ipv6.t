#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use File::Temp;
use Socket qw( :DEFAULT getaddrinfo getnameinfo AI_NUMERICHOST NI_NUMERICHOST );
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Key;
use Net::SSH::Perl::Util::Hosts;

=head1 NAME

19-ipv6.t - check that the module can connect with IPv6

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/49>

The module used to look up a host with C<inet_aton>, which knows only
IPv4. For an IPv6 address, it died with "Bad host name".

Now it gets every address for the host, and uses the first one that
works. This test has servers that only listen, so it also replaces the
part that gets the server's version. No real name is sure to have both
types of address, so the test makes one up, C<both>, with the IPv6
address first.

On Windows, the L<Socket> that comes with perl doesn't support IPv6, but
one installed from CPAN does.

It also checks that an IPv6 address can go into F<known_hosts> and come
out again.

=cut

my $real_lookup = \&Socket::getaddrinfo;

{
    no warnings qw( redefine once );
    *Net::SSH::Perl::_exchange_identification = sub { 1 };
    *Net::SSH::Perl::getaddrinfo = sub {
        my($host, @rest) = @_;
        return $real_lookup->(@_) unless $host eq 'both';
        my @found;
        for my $ip ( '::1', '127.0.0.1' ) {
            my($err, @addresses) = $real_lookup->( $ip, @rest );
            push @found, @addresses;
            }
        ( '', @found );
        };
    }

my($server6, $port6) = listen_on('::1');

# Nothing should answer on IPv6 at the IPv4 server's port. Systems pick
# higher ports than these, so nothing else gets the same one by chance.
my($server4, $port4);
for my $port ( 9500 .. 9999 ) {
    # Get this one first, so another copy of this test can't be using the port
    ( $server4, $port4 ) = listen_on( '127.0.0.1', $port ) or next;
    last if !$server6 or listen_on( '::1', $port );
    undef $server4;
    }
die "Can't find a port to use\n" unless $server4;

subtest 'IPv4 still works' => sub {
    is peer( '127.0.0.1', $port4 ), '127.0.0.1', 'an address';
    is peer( 'both', $port4 ), '127.0.0.1', 'a name, when nothing answers on IPv6';

    no warnings 'redefine';
    my $create = \&Net::SSH::Perl::_create_socket;
    local *Net::SSH::Perl::_create_socket = sub {
        die "No IPv6\n" if ( $_[1] || 0 ) == AF_INET6;
        $create->(@_);
        };
    is peer( 'both', $port4 ), '127.0.0.1', 'a name, when the system has no IPv6';
    };

subtest 'IPv6' => sub {
    plan skip_all => "This perl or system can't use IPv6" unless $server6;
    is peer( '::1', $port6 ), '::1', 'an address';
    is peer( 'both', $port6 ), '::1', 'a name with both types of address';
    is peer( '::1', $port6, 'BindAddress ::1' ), '::1', 'with a BindAddress';
    };

subtest 'BindAddress decides which type to use' => sub {
    is peer( 'both', $port4, 'BindAddress 127.0.0.1' ), '127.0.0.1', 'IPv4';
    like peer( '127.0.0.1', $port4, 'BindAddress ::1' ), qr/BindAddress ::1/,
        'the error says when none of the addresses can use it';
    };

subtest 'known_hosts' => sub {
    my $key  = Net::SSH::Perl::Key->keygen('Ed25519');
    my $host = '2001:db8::1';
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };

    for my $port ( 22, 2022 ) {
        my $dir  = File::Temp->newdir;
        my @args = ( $host, $port, File::Spec->catfile( $dir, 'known_hosts' ) );
        my $count = sub { scalar @{ [ Net::SSH::Perl::Util::Hosts::_all_keys_for_host(@args) ] } };
        eval {
            Net::SSH::Perl::Util::Hosts::_add_host_to_hostfile( @args, $key );
            is $count->(), 1, "port $port, the key is saved";
            Net::SSH::Perl::Util::Hosts::_remove_host_from_hostfile( @args, $key );
            is $count->(), 0, "port $port, the key is removed";
            };
        is $@, '', "port $port, no errors";
        }
    is "@warnings", '', 'no warnings';
    };

done_testing;

# The address at the other end of the connection, or the error
sub peer {
    my($host, $port, @options) = @_;
    my $ssh = eval {
        Net::SSH::Perl->new( $host,
            port        => $port,
            protocol    => 2,
            privileged  => 0,
            user_config => File::Spec->devnull,
            options     => \@options );
        } or return $@;
    my($err, $ip) = getnameinfo( getpeername $ssh->sock, NI_NUMERICHOST );
    $err || $ip;
    }

sub listen_on {
    my($ip, $port) = @_;
    my($err, $address) = getaddrinfo( $ip, $port || 0,
        { socktype => SOCK_STREAM, flags => AI_NUMERICHOST } );
    return if $err;
    socket my $server, $address->{family}, SOCK_STREAM, getprotobyname('tcp') or return;
    bind $server, $address->{addr} or return;
    listen $server, 5 or return;
    ( undef, undef, $port ) = getnameinfo( getsockname $server, NI_NUMERICHOST );
    ( $server, $port );
    }
