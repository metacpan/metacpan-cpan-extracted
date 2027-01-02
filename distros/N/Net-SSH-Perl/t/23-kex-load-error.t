#!/usr/bin/perl

use strict;
use warnings;

use File::Spec;
use Test::More;

use Net::SSH::Perl;
use Net::SSH::Perl::Constants qw( :kex );
use Net::SSH::Perl::Kex;

=head1 NAME

23-kex-load-error.t - check the error when a key exchange can't load

=head1 DESCRIPTION

L<https://github.com/briandfoy/net-ssh-perl/issues/71>

The module loads the class for the key exchange after it agrees on an
algorithm with the server. It didn't check that this worked. When
L<Crypt::Curve25519> was missing or broken, the error was C<Can't locate
object method "exchange">, which says nothing about the real problem.

This test replaces L<Crypt::Curve25519> with a version that's too old,
and checks that the error has the algorithm and the reason. Versions
before 0.07 don't compile on newer Linux systems. The other algorithms
should still work.

=cut

unshift @INC, sub {
    return unless $_[1] eq 'Crypt/Curve25519.pm';
    open my $old, '<', \ 'package Crypt::Curve25519; our $VERSION = "0.06"; 1;'
        or die "Can't make the old version: $!";
    $old;
    };

for my $name ( split /,/, KEX_ALL_KEX ) {
    # It has the same class as the other curve25519, and perl gives a
    # different error the second time that a file doesn't load
    next if $name eq KEX_CURVE25519_SHA256_ALIAS;
    my $ssh = connection();    # $kex has only a weak reference to it
    my $kex = Net::SSH::Perl::Kex->new($ssh);
    my $lived = eval { $kex->choose_kex( $name, $name ); 1 };
    if( $name =~ /^curve25519/ ) {
        ok !$lived, "$name can't load";
        like $@, qr/^Can't use \Q$name\E for key exchange: Crypt::Curve25519 version 0\.07 required--this is only version 0\.06/,
            'the error has the algorithm and the reason';
        }
    else {
        ok $lived, "$name loads" or diag $@;
        isnt $kex->{class_name}->can('exchange'), Net::SSH::Perl::Kex->can('exchange'),
            'it has its own key exchange';
        }
    }

done_testing;

sub connection {
    my $ssh = Net::SSH::Perl->new( 'dummy',
        _test       => 1,
        protocol    => 2,
        privileged  => 0,
        user_config => File::Spec->devnull );
    $ssh->set_protocol(2);
    $ssh;
    }
