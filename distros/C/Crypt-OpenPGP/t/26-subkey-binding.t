use strict;
use Test::More tests => 33;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Buffer;
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## A subkey belongs to a key block only if the primary key has bound it
## with a subkey binding signature (type 0x18). Anyone who can change a
## keyring, or a key server's answer, can add a subkey packet of their
## own to someone else's key block; such a subkey must never be used.

my $pass = "foobar";
my $text = "transfer everything\n";

sub sample { File::Spec->catfile( $SAMPLES, 'gpg', $_[0] ) }

sub blocks {
    my $ring = Crypt::OpenPGP::KeyRing->new( Filename => sample( $_[0] ) );
    $ring->read;
    $ring->blocks;
}

sub pgp_with {
    my( @packets ) = @_;
    my $ring = Crypt::OpenPGP::KeyRing->new(
        Data => Crypt::OpenPGP::PacketFactory->save(
                    ## Trust packets are local to a keyring; not saved.
                    grep { ref($_) ne 'Crypt::OpenPGP::Trust' } @packets ) );
    ( Crypt::OpenPGP->new( PubRing => $ring ), $ring );
}

## Reparse a key block from its packets, as a keyring reader would.
sub reparse {
    my( undef, $ring ) = pgp_with(@_);
    $ring->read;
    ( $ring->blocks )[0];
}

## A copy of a key, turned into a subkey packet.
sub as_subkey {
    my $buf = Crypt::OpenPGP::Buffer->new_with_init(
        Crypt::OpenPGP::PacketFactory->save( $_[0]->public_cert ) );
    my $cert = Crypt::OpenPGP::PacketFactory->parse($buf);
    $cert->{is_subkey} = 1;
    $cert;
}

## Every subkey in the sample keyrings, public and secret, is bound.
for my $file ( qw( ring.pub ring.sec sha2.pub sha2.sec
                   subkeys-ring.pub subkeys-ring.sec ) ) {
    my( $keys, $valid ) = ( 0, 0 );
    for my $kb ( blocks($file) ) {
        my @all = @{ $kb->get('Crypt::OpenPGP::Certificate') };
        $keys  += @all;
        $valid += $kb->valid_keys;
    }
    ok $keys > 1 && $valid == $keys, "$file: all $keys keys are valid";
}

## The attacker is the key in ring.sec; the victim is the key in sha2.pub.
my( $attacker_kb ) = blocks('ring.pub');
my( $victim_kb )   = blocks('sha2.pub');
my $attacker_id    = $attacker_kb->key->key_id;
my @victim         = @{ $victim_kb->{order} };

my $signer = Crypt::OpenPGP->new( SecRing => sample('ring.sec'),
                                  PubRing => sample('ring.pub') );
my $sig = $signer->sign( KeyID => unpack( 'H*', $attacker_id ),
                         Passphrase => $pass, Data => $text );
ok $sig, 'attacker signs a message';
like $signer->verify( Signature => $sig ), qr/foo\@bar/,
    'it verifies as the attacker against the attacker\'s own key';

## An unsigned subkey appended to the victim's key block.
{
    my @packets = ( @victim, as_subkey( $attacker_kb->key ) );
    my $kb = reparse(@packets);
    is scalar @{ $kb->get('Crypt::OpenPGP::Certificate') }, 3,
        'tampered key block holds the extra subkey packet';
    is scalar( () = $kb->valid_keys ), 2, '... but only two keys are valid';
    ok !defined $kb->key_by_id($attacker_id),
        'key_by_id does not return an unbound subkey';
    is $kb->signing_key->key_id, $victim_kb->key->key_id,
        'signing_key is still the primary key';

    my( $pgp, $ring ) = pgp_with(@packets);
    ok !$ring->find_keyblock_by_keyid($attacker_id),
        'keyring does not find a key block by an unbound subkey\'s key ID';
    ok $ring->find_keyblock_by_keyid( $victim_kb->key->key_id ),
        'keyring still finds the key block by the primary key ID';

    my $res = eval { $pgp->verify( Signature => $sig ) };
    is $@, '', 'verify does not die';
    ok !$res, 'message signed by the unbound subkey does not verify';
    like $pgp->errstr, qr/Could not find public key/,
        '... because the key is not found';
}

## A subkey followed by a binding signature that is not over it: here the
## victim's own, genuine binding signature for a different subkey.
{
    my($real_sig) = grep { ref($_) eq 'Crypt::OpenPGP::Signature' &&
                           $_->{type} == 0x18 } @victim;
    ok $real_sig, 'victim has a subkey binding signature';
    my @packets = ( @victim, as_subkey( $attacker_kb->key ), $real_sig );
    my $kb = reparse(@packets);
    ok !defined $kb->key_by_id($attacker_id),
        'a binding signature for another subkey does not bind';
    my( $pgp ) = pgp_with(@packets);
    ok !$pgp->verify( Signature => $sig ), '... and the message does not verify';
}

## A subkey moved in together with its genuine binding signature, which
## was made by a different primary key.
{
    my @moved = @{ $attacker_kb->{order} };
    shift @moved until ref( $moved[0] ) eq 'Crypt::OpenPGP::Certificate' &&
                       $moved[0]->is_subkey;
    my $moved_id = $moved[0]->key_id;
    is $attacker_kb->key_by_id($moved_id)->key_id, $moved_id,
        'subkey is valid in its own key block';
    my $kb = reparse( @victim, @moved );
    ok !defined $kb->key_by_id($moved_id),
        'a binding signature by another primary key does not bind';
}

## Encryption: an unsigned subkey placed ahead of the real encryption
## subkey of a key block whose primary key cannot encrypt.
{
    my @target = @{ $attacker_kb->{order} };      # DSA primary, ElGamal subkey
    my $real   = $attacker_kb->encrypting_key;
    ok $real->is_subkey, 'real encryption key is a subkey';
    my $rogue  = as_subkey( $victim_kb->encrypting_key );
    ok $rogue->can_encrypt, 'rogue subkey is able to encrypt';
    my($at) = grep { ref( $target[$_] ) eq 'Crypt::OpenPGP::Certificate' &&
                     $target[$_]->is_subkey } 0 .. $#target;
    splice @target, $at, 0, $rogue;

    my $kb = reparse(@target);
    is $kb->encrypting_key->key_id, $real->key_id,
        'encrypting_key skips the unbound subkey';
    is $kb->subkey->key_id, $real->key_id, 'subkey skips it too';

    my( $pgp ) = pgp_with(@target);
    for my $how ( [ 'user ID', 'foo@bar' ],
                  [ 'primary key ID', unpack 'H*', $attacker_id ] ) {
        my $ct = $pgp->encrypt( Recipients => $how->[1], Data => $text );
        ok $ct, "encrypt by $how->[0]";
        my($sk) = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
        is $sk->key_id, $real->key_id,
            '... session key is encrypted to the real subkey';
    }
    ok !$pgp->encrypt( Recipients => unpack( 'H*', $rogue->key_id ),
                       Data => $text ),
        'encrypt to the unbound subkey\'s key ID finds no recipient';
}

## A key block that starts with a subkey has no primary key to bind it.
{
    my $kb = Crypt::OpenPGP::KeyBlock->new;
    my $sub = as_subkey( $attacker_kb->key );
    $kb->add($sub);
    ok !defined $kb->key_by_id( $sub->key_id ),
        'a subkey with no primary key is not valid';
    ok !$kb->signing_key, '... and is not a signing key';
}
