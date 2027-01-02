#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :kex );
use Net::SSH::Perl::Kex;

=head1 NAME

15-no-match.t - check the errors when the client and server have no
algorithm in common

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/54>

Old servers might offer only algorithms that this module supports but
turns off, such as the CBC ciphers. The error listed what each side
offers, so it looked as if the module couldn't use those ciphers at all.
For the key exchange, it didn't even have the lists.

Now the error has an option for each algorithm that would work. This
test takes those options from the error and uses them, to check that the
advice is right. The error shouldn't have any advice if nothing that the
server offers would work.

=cut

my @cases = (
    {
        name    => 'cipher',
        option  => 'Ciphers',
        key     => 'ciphers',
        method  => 'choose_ciph',
        args    => [ 0 ],
        default => KEX_DEFAULT_ENCRYPT,
        # the server in the issue
        server  => 'aes128-cbc,3des-cbc,blowfish-cbc,cast128-cbc,arcfour,aes192-cbc,aes256-cbc,rijndael-cbc@lysator.liu.se',
        works   => [ qw( 3des-cbc aes128-cbc aes192-cbc aes256-cbc arcfour blowfish-cbc ) ],
        },
    {
        name    => 'mac',
        option  => 'MACs',
        key     => 'macs',
        method  => 'choose_mac',
        args    => [ 0 ],
        default => KEX_DEFAULT_MAC,
        server  => 'hmac-md5,hmac-sha1,hmac-ripemd160',
        works   => [ qw( hmac-md5 hmac-sha1 ) ],
        },
    {
        name    => 'kex algorithm',
        option  => 'KexAlgorithms',
        key     => 'kex_algorithms',
        method  => 'choose_kex',
        args    => [],
        default => KEX_DEFAULT_KEX,
        server  => 'diffie-hellman-group-exchange-sha1,diffie-hellman-group1-sha1,ecdh-sha2-nistp256',
        works   => [ qw( diffie-hellman-group-exchange-sha1 diffie-hellman-group1-sha1 ) ],
        },
    );

for my $case (@cases) {
    my($option, $default, $server) = @$case{qw( option default server )};

    subtest "$case->{name}, the server has some that are off" => sub {
        my $error = choose( $case, $default, $server );
        like $error, qr/^No matching $case->{name} found: client \Q$default\E server \Q$server\E/,
            'the error has both lists';

        my @options = $error =~ /"($option \+[^"]+)"/g;
        is_deeply [ sort @options ], [ map { "$option +$_" } @{ $case->{works} } ],
            'the error has an option for each one that would work';

        for my $advice (@options) {
            my $client = connection($advice)->config->get( $case->{key} );
            is choose( $case, $client, $server ), '', "$advice works";
            }
        };

    subtest "$case->{name}, the server has nothing that would work" => sub {
        my $error = choose( $case, $default, 'unknown,another' );
        like $error, qr/^No matching $case->{name} found: client \Q$default\E server unknown,another/,
            'the error has both lists';
        unlike $error, qr/\Q$option/, 'the error has no advice';
        };
    }

done_testing;

sub connection {
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        user_config => File::Spec->devnull,
        options     => [ @_ ] );
    $ssh->set_protocol(2);
    $ssh->{datafellows} = 0;
    $ssh;
    }

sub choose {
    my($case, $client, $server) = @_;
    my $method = $case->{method};
    my $ssh = connection();
    eval { Net::SSH::Perl::Kex->new($ssh)->$method( @{ $case->{args} }, $client, $server ) };
    $@;
    }
