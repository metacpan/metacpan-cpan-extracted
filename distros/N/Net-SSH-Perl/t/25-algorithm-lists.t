#!/usr/bin/perl

use strict;
use warnings;

use Test::More;

use Net::SSH::Perl::Config;
use Net::SSH::Perl::Constants qw( :kex );

=head1 NAME

25-algorithm-lists.t - check options that add or remove several algorithms

=head1 DESCRIPTION

Some options start with C<+> to add to the default algorithms, or C<-> to
remove some of them. The rest is a list of names separated by commas, and
the names can have wildcards.

The module took the whole list as one name, which didn't match anything.
Options such as C<Ciphers +aes256-cbc,3des-cbc> did nothing, and nothing
said so. That's worse for C<->, because the algorithms were still on.

This test checks that these options have the same result as they do with
C<ssh>: the new names are at the end, in the order that the option has
them, and there's only one of each.

=cut

my %setting = (
    Ciphers           => [ 'ciphers',             KEX_DEFAULT_ENCRYPT ],
    MACs              => [ 'macs',                KEX_DEFAULT_MAC ],
    KexAlgorithms     => [ 'kex_algorithms',      KEX_DEFAULT_KEX ],
    HostKeyAlgorithms => [ 'host_key_algorithms', KEX_DEFAULT_PK_ALG ],
    );

my @add = (
    [ 'Ciphers +aes256-cbc',                  'aes256-cbc' ],
    [ 'Ciphers +aes256-cbc,3des-cbc',         'aes256-cbc,3des-cbc' ],
    [ 'Ciphers +3des-cbc,aes256-cbc',         '3des-cbc,aes256-cbc' ],
    [ 'Ciphers +arcfour,aes*-cbc',            'arcfour,aes256-cbc,aes192-cbc,aes128-cbc' ],
    [ 'Ciphers +aes???-cbc',                  'aes256-cbc,aes192-cbc,aes128-cbc' ],
    [ 'Ciphers +aes256-cbc,aes*-cbc',         'aes256-cbc,aes192-cbc,aes128-cbc' ],
    [ 'Ciphers +aes256-ctr,aes256-cbc',       'aes256-cbc' ],
    [ 'Ciphers +aes256-cbc,unknown',          'aes256-cbc' ],
    [ 'Ciphers +aes256-cbc,3des-cbc ',        'aes256-cbc,3des-cbc' ],
    [ 'MACs +hmac-sha1,hmac-md5',             'hmac-sha1,hmac-md5' ],
    [ 'KexAlgorithms +diffie-hellman-group1-sha1,diffie-hellman-group-exchange-sha1',
        'diffie-hellman-group1-sha1,diffie-hellman-group-exchange-sha1' ],
    [ 'HostKeyAlgorithms +ssh-rsa,ssh-dss',   'ssh-dss' ],
    );
for my $add (@add) {
    my($option, $added) = @$add;
    my($value, $default) = setting($option);
    is $value, "$default,$added", $option;
    }

my @remove = (
    [ 'Ciphers -aes128-ctr',                  qr/^aes128-ctr$/ ],
    [ 'Ciphers -aes128-ctr,aes192-ctr',       qr/^aes(?:128|192)-ctr$/ ],
    [ 'Ciphers -chacha20*,aes1*',             qr/^(?:chacha20|aes1)/ ],
    [ 'Ciphers -unknown,aes128-ctr',          qr/^aes128-ctr$/ ],
    [ 'MACs -*-etm@openssh.com,hmac-sha2-256', qr/-etm\@|^hmac-sha2-256$/ ],
    [ 'KexAlgorithms -*-sha1,curve25519*',    qr/-sha1$|^curve25519/ ],
    [ 'HostKeyAlgorithms -ssh-rsa,ecdsa*',    qr/^ssh-rsa$|^ecdsa/ ],
    );
for my $remove (@remove) {
    my($option, $removed) = @$remove;
    my($value, $default) = setting($option);
    my $expected = join ',', grep { !/$removed/ } split /,/, $default;
    isnt $expected, $default, "$option, there is something to remove";
    is $value, $expected, $option;
    }

done_testing;

sub setting {
    my($option) = @_;
    my($name) = split / /, $option;
    my($key, $default) = @{ $setting{$name} };
    my $cfg = Net::SSH::Perl::Config->new('dummy');
    $cfg->merge_directive($option);
    ( $cfg->get($key), $default );
    }
