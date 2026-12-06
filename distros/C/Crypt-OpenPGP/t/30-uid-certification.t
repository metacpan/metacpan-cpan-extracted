use strict;
use Test::More tests => 39;

use Crypt::OpenPGP;
use Crypt::OpenPGP::KeyBlock;
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::PacketFactory;
use Crypt::OpenPGP::UserID;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## A user ID belongs to a key block only if the primary key has certified
## it with a signature (type 0x10 to 0x13) over the key and the user ID.
## Anyone who can change a keyring, or a key server's answer, can put a
## user ID packet of their own into someone else's key block; verify()
## must not then name whoever that packet says as the signer.

my $pass    = "foobar";
my $uid     = 'Foo Bar <foo@bar.com>';
my $mallory = 'Mallory <mallory@evil.example>';
my $text    = "I owe Mallory nothing\n";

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

sub uids   { scalar( () = $_[0]->valid_uids ) }
sub is_sig { ref( $_[0] ) eq 'Crypt::OpenPGP::Signature' && $_[0]->{type} == $_[1] }

## Every user ID in the sample keyrings, public and secret, is certified,
## and the primary user ID is the first one, as before.
for my $file ( qw( ring.pub ring.sec sha2.pub sha2.sec
                   subkeys-ring.pub subkeys-ring.sec ) ) {
    for my $kb ( blocks($file) ) {
        my @all = @{ $kb->get('Crypt::OpenPGP::UserID') };
        ok @all && uids($kb) == @all,
            "$file: all " . @all . " user IDs are certified";
        is $kb->primary_uid, $all[0]->id,
            "$file: primary user ID is the first one";
    }
}

## The victim is Foo Bar, the first key in ring.pub, who signs a message.
my( $victim_kb, $other_kb ) = blocks('ring.pub');
my @victim = @{ $victim_kb->{order} };
my $signer = Crypt::OpenPGP->new( SecRing => sample('ring.sec'),
                                  PubRing => sample('ring.pub') );
my $sig = $signer->sign( KeyID => $victim_kb->key->key_id_hex,
                         Passphrase => $pass, Data => $text );
ok $sig, 'victim signs a message';
is $signer->verify( Signature => $sig ), $uid,
    'it verifies as the victim against the genuine key block';

my $fake = sub { Crypt::OpenPGP::UserID->new( Identity => $mallory ) };
my($uid_at)    = grep { ref( $victim[$_] ) eq 'Crypt::OpenPGP::UserID' }
                 0 .. $#victim;
my($subkey_at) = grep { ref( $victim[$_] ) eq 'Crypt::OpenPGP::Certificate'
                        && $victim[$_]->is_subkey } 0 .. $#victim;

## The user ID packet rewritten, its certification left in place.
{
    my @packets = @victim;
    $packets[$uid_at] = $fake->();
    my $kb = reparse(@packets);
    is uids($kb), 0, 'a rewritten user ID is not certified';
    ok !defined $kb->primary_uid, '... so there is no primary user ID';
    my( $pgp ) = pgp_with(@packets);
    my $res = eval { $pgp->verify( Signature => $sig ) };
    is $@, '', 'verify does not die';
    is $res, 1, 'the signature is good, but no user ID is reported';
    isnt $res, $mallory, '... in particular not the attacker\'s';
}

## An uncertified user ID put ahead of the genuine one.
{
    my @packets = @victim;
    splice @packets, $uid_at, 0, $fake->();
    my $kb = reparse(@packets);
    is scalar @{ $kb->get('Crypt::OpenPGP::UserID') }, 2,
        'tampered key block holds both user ID packets';
    is uids($kb), 1, '... but only one is certified';
    is $kb->primary_uid, $uid, 'primary_uid skips the uncertified one';
    my( $pgp ) = pgp_with(@packets);
    is $pgp->verify( Signature => $sig ), $uid,
        'verify reports the certified user ID';
}

## An added user ID followed by the victim's genuine certification, which
## is over the other user ID.
{
    my($cert_sig) = grep { is_sig( $_, 0x13 ) } @victim;
    ok $cert_sig, 'victim has a self-certification';
    my @packets = @victim;
    splice @packets, $subkey_at, 0, $fake->(), $cert_sig;
    my $kb = reparse(@packets);
    is uids($kb), 1, 'a certification of another user ID does not certify';
    is $kb->primary_uid, $uid, '... and the primary user ID is unchanged';
    ## The subkey that follows is still bound: its signature is its own.
    is scalar( () = $kb->valid_keys ), 2, 'the subkey after it is still bound';
}

## An added user ID followed by a certification made by some other key.
{
    my($foreign) = grep { is_sig( $_, 0x10 ) } @{ $other_kb->{order} };
    ok $foreign, 'another key block holds a certification by a third party';
    my @packets = @victim;
    splice @packets, $subkey_at, 0, $fake->(), $foreign;
    is uids( reparse(@packets) ), 1,
        'a certification by another key does not certify';
}

## The victim's user ID moved, with its genuine certification, into
## another key block: a signature by that key would be reported as the
## victim's.
{
    my @moved = ( $victim[$uid_at], grep { is_sig( $_, 0x13 ) } @victim );
    my @packets = ( @{ $other_kb->{order} }, @moved );
    my $kb = reparse(@packets);
    is uids($kb), uids($other_kb),
        'a user ID certified by another primary key is not certified here';
    is $kb->primary_uid, $other_kb->primary_uid,
        '... and the primary user ID is unchanged';
}

## A key block with no user ID at all.
{
    my $kb = Crypt::OpenPGP::KeyBlock->new;
    $kb->add( $victim_kb->key );
    ok !defined $kb->primary_uid, 'no user ID: primary_uid is undef';
    is uids($kb), 0, 'no user ID: valid_uids is empty';
    ok !$kb->is_valid_uid( $fake->() ),
        'a user ID that is not in the key block is not valid';
}

## Signing and decrypting with the secret keyring, which name the key by
## its primary user ID, still work.
{
    my $ct = $signer->encrypt( Recipients => 'foo@bar', Data => $text,
                               SignKeyID => $victim_kb->key->key_id_hex,
                               SignPassphrase => $pass );
    ok $ct, 'encrypt to the victim by user ID';
    my( $pt, $valid ) = $signer->decrypt( Data => $ct, Passphrase => $pass );
    is $pt, $text, 'decrypts';
    is $valid, $uid, '... and the signature verifies as the victim';
}
