use strict;
use Test::More tests => 112;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Constants qw( DEFAULT_CIPHER DEFAULT_DIGEST );
use Crypt::OpenPGP::Buffer;
use Crypt::OpenPGP::Digest;
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::PacketFactory;
use Crypt::OpenPGP::Plaintext;
use Crypt::OpenPGP::Signature;
use Crypt::OpenPGP::Signature::SubPacket;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## verify() and decrypt() must return an error, rather than dying, on
## malformed input:
## - verify(): a v4 signature with no Issuer Key ID subpacket (it is
##   optional), so the signature does not identify its issuer
## - verify(): a one-pass signature packet that is not followed by a
##   signature
## - decrypt(): an encrypted message whose decrypted content has no
##   literal data packet
## - decrypt(): a message with no encrypted data packet
## - decrypt(): a session key packet for an algorithm that is not
##   supported or cannot encrypt, or that holds a value of zero
## - verify(): a signature that names as its issuer a key that cannot
##   sign, or a key of another algorithm than the signature's
## - decrypt(): a session key packet whose value has no decryption, such
##   as a multiple of the ElGamal prime
## - decrypt(): with the Key argument, a message with no session key
##   packet for that key
## - decrypt(): a passphrase session key packet with an unsupported
##   cipher, S2k specifier or S2k hash algorithm, or that yields a
##   session key too short for the cipher

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";
my $uid    = 'Foo Bar <foo@bar.com>';
my $text   = "hello world\n";

my $secring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' );
my $pubring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' );

my $pgp = Crypt::OpenPGP->new( SecRing => $secring, PubRing => $pubring );
isa_ok $pgp, 'Crypt::OpenPGP';

my $cert = Crypt::OpenPGP::KeyRing->new( Filename => $secring )
               ->find_keyblock_by_keyid( pack 'H*', $key_id )->signing_key;
$cert->unlock($pass) or die $cert->errstr;

## Build a v4 binary document signature over $text, with or without an
## Issuer Key ID subpacket. Returns the serialized signature + plaintext.
sub make_sig {
    my(%arg) = @_;
    my $pt  = Crypt::OpenPGP::Plaintext->new( Data => $text );
    my $sig = Crypt::OpenPGP::Signature->new;
    $sig->{version}  = 4;
    $sig->{type}     = 0x00;
    $sig->{hash_alg} = DEFAULT_DIGEST;
    $sig->{pk_alg}   = $cert->key->alg_id;

    my $sp = Crypt::OpenPGP::Signature::SubPacket->new;
    $sp->{type} = 2;
    $sp->{data} = time;
    push @{ $sig->{subpackets_hashed} }, $sp;

    if ($arg{KeyID}) {
        $sp = Crypt::OpenPGP::Signature::SubPacket->new;
        $sp->{type} = 16;
        $sp->{data} = $arg{KeyID};
        push @{ $sig->{subpackets_unhashed} }, $sp;
    }

    my $hash = $sig->hash_data($pt);
    $sig->{chk} = substr $hash, 0, 2;
    my $sig_data = $cert->key->sign( $hash,
        Crypt::OpenPGP::Digest->alg( $sig->{hash_alg} ) );
    $sig->{$_} = $sig_data->{$_} for $cert->key->sig_props;

    Crypt::OpenPGP::PacketFactory->save( $sig, $pt );
}

## Control: the same signature with an Issuer Key ID verifies.
{
    my $signer = $pgp->verify( Signature => make_sig( KeyID => $cert->key_id ) );
    is $signer, $uid, 'signature with an issuer key ID verifies';
}

## No Issuer Key ID subpacket at all.
{
    my $raw = make_sig();
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $res = eval { $pgp->verify( Signature => $raw ) };
    is $@, '', 'verify does not die without an issuer key ID';
    ok !$res, 'verify fails without an issuer key ID';
    like $pgp->errstr, qr/does not identify its issuer/,
        'error says the issuer is not identified';
    is scalar(@warnings), 0, 'no warnings without an issuer key ID';
}

## A one-pass signature packet (tag 4) for our key, serialized by hand:
## version 3, binary document, SHA-1, DSA, key ID, not nested.
my $onepass = do {
    my $body = pack( 'CCCC', 3, 0x00, 2, 17 ) . pack( 'H*', $key_id ) . chr(1);
    chr(0x90) . chr( length $body ) . $body;
};
my $literal = Crypt::OpenPGP::PacketFactory->save(
    Crypt::OpenPGP::Plaintext->new( Data => $text ) );

## One-pass signature packet + data, but no signature packet; and a
## one-pass signature packet with nothing after it at all.
for my $case ( [ 'one-pass sig and data, no signature', $onepass . $literal ],
               [ 'one-pass sig alone',                  $onepass ] ) {
    my( $name, $raw ) = @$case;
    my $res = eval { $pgp->verify( Signature => $raw ) };
    is $@, '', "verify does not die: $name";
    ok !$res, "verify fails: $name";
    like $pgp->errstr, qr/No signature packet found/,
        "error says there is no signature: $name";
}

## handle() reaches verify() for the same input.
{
    my $res = eval { $pgp->handle( Data => $onepass . $literal ) };
    is $@, '', 'handle does not die on one-pass sig with no signature';
    ok !$res, 'handle fails on one-pass sig with no signature';
    like $pgp->errstr, qr/No signature packet found/,
        'handle reports that there is no signature';
}

## Encrypted messages whose decrypted content has no literal data packet.
## Building one needs only the recipient's public key.
{
    require Crypt::OpenPGP::Ciphertext;
    require Crypt::OpenPGP::Message;
    require Crypt::OpenPGP::SessionKey;
    require Crypt::OpenPGP::Util;
    my $recipient = Crypt::OpenPGP::KeyRing->new( Filename => $pubring )
        ->find_keyblock_by_keyid( pack 'H*', $key_id )->encrypting_key;

    my $encrypt_raw = sub {
        my($inner) = @_;
        my $key = Crypt::OpenPGP::Util::get_random_bytes(32);
        my $sk  = Crypt::OpenPGP::SessionKey->new(
                      Key => $recipient, SymKey => $key, Cipher => DEFAULT_CIPHER,
                  ) or die Crypt::OpenPGP::SessionKey->errstr;
        my $enc = Crypt::OpenPGP::Ciphertext->new(
                      MDC => 1, SymKey => $key, Data => $inner,
                      Cipher => DEFAULT_CIPHER,
                  );
        Crypt::OpenPGP::PacketFactory->save( $sk, $enc );
    };

    ## Control: a literal data packet decrypts.
    is $pgp->decrypt( Data => $encrypt_raw->($literal), Passphrase => $pass ),
        $text, 'encrypted literal data packet decrypts';

    my($sigpkt) = grep { ref($_) eq 'Crypt::OpenPGP::Signature' }
        Crypt::OpenPGP::Message->new(
            Data => make_sig( KeyID => $cert->key_id ) )->pieces;

    for my $case (
        [ 'signature packet only', Crypt::OpenPGP::PacketFactory->save($sigpkt) ],
        [ 'marker packet only',    chr(0xa8) . chr(3) . 'PGP' ],
        [ 'no packets',            "\x00\x00\x00" ],
    ) {
        my( $name, $inner ) = @$case;
        my $ct = $encrypt_raw->($inner);
        my $res = eval { $pgp->decrypt( Data => $ct, Passphrase => $pass ) };
        is $@, '', "decrypt does not die: $name";
        ok !defined $res, "decrypt fails: $name";
        like $pgp->errstr, qr/No data packet found/,
            "error says there is no data packet: $name";
        my @res = eval { $pgp->decrypt( Data => $ct, Passphrase => $pass ) };
        is $@, '', "decrypt does not die in list context: $name";
    }

    ## handle() reaches decrypt() for the same input.
    my $ct  = $encrypt_raw->( chr(0xa8) . chr(3) . 'PGP' );
    my $res = eval { $pgp->handle( Data => $ct,
                                   PassphraseCallback => sub { $pass } ) };
    is $@, '', 'handle does not die on a message with no data packet';
    ok !$res, 'handle fails on a message with no data packet';
}

## Messages with no encrypted data packet where decrypt() expects one.
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text )
        or die $pgp->errstr;
    my($sk) = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
    isa_ok $sk, 'Crypt::OpenPGP::SessionKey';
    my $session = Crypt::OpenPGP::PacketFactory->save($sk);

    for my $case (
        [ 'literal data packet only',         $literal ],
        [ 'session key, then literal packet', $session . $literal ],
        [ 'session key, then nothing',        $session ],
    ) {
        my( $name, $raw ) = @$case;
        my $res = eval { $pgp->decrypt( Data => $raw, Passphrase => $pass ) };
        is $@, '', "decrypt does not die: $name";
        ok !defined $res, "decrypt fails: $name";
        like $pgp->errstr, qr/No encrypted data packet found/,
            "error says there is no encrypted data: $name";

        $res = eval { $pgp->handle( Data => $raw,
                                    PassphraseCallback => sub { $pass } ) };
        is $@, '', "handle does not die: $name";
        ok !$res, "handle fails: $name";
    }

    ## Control: the unmodified message still decrypts.
    is $pgp->decrypt( Data => $ct, Passphrase => $pass ), $text,
        'complete encrypted message decrypts';
    is $pgp->handle( Data => $ct, PassphraseCallback => sub { $pass } )
           ->{Plaintext}, $text, 'complete encrypted message is handled';
}

## Session key packets that name algorithms which are not supported, or
## that hold values no session key encryption produces.
{
    my $fails = sub {
        my( $name, $raw, $re ) = @_;
        my $res = eval { $pgp->decrypt( Data => $raw, Passphrase => $pass ) };
        is $@, '', "decrypt does not die: $name";
        ok !defined $res, "decrypt fails: $name";
        like $pgp->errstr, $re, "error is as expected: $name";

        $res = eval { $pgp->handle( Data => $raw,
                                    PassphraseCallback => sub { $pass } ) };
        is $@, '', "handle does not die: $name";
        ok !$res, "handle fails: $name";
    };
    my $save = sub { Crypt::OpenPGP::PacketFactory->save(@_) };

    ## Public-key encrypted session key packets.
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text )
        or die $pgp->errstr;
    my $pk_msg = sub {
        my($change) = @_;
        my( $sk, $enc ) = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
        $change->($sk);
        $save->( $sk, $enc );
    };
    $fails->( 'session key for an unknown public key algorithm',
              $pk_msg->( sub { $_[0]->{pk_alg} = 99 } ),
              qr/not encrypted with the algorithm of the secret key/ );
    $fails->( 'session key for an algorithm that cannot encrypt',
              $pk_msg->( sub { $_[0]->{pk_alg} = 17 } ),
              qr/not encrypted with the algorithm of the secret key/ );
    {
        ## Replace the first value in the packet, which follows the
        ## version, key ID and algorithm, by a zero.
        my( $sk, $enc ) = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
        my $body  = $sk->save;
        my $bytes = int( ( unpack( 'n', substr $body, 10, 2 ) + 7 ) / 8 );
        substr( $body, 10, 2 + $bytes ) = "\0\0";
        my $len = length $body;
        my $hdr = chr(0xc1) . ( $len < 192 ? chr $len :
                  chr( ( ( $len - 192 ) >> 8 ) + 192 ) .
                  chr( ( $len - 192 ) & 0xff ) );
        $fails->( 'session key holding a value of zero',
                  $hdr . $body . $save->($enc),
                  qr/Invalid encrypted session key/ );
    }

    ## A session key packet for another key and an unknown algorithm does
    ## not get in the way of the one that can be used.
    {
        my $other = $pk_msg->( sub { $_[0]->{pk_alg} = 99;
                                     $_[0]->{key_id} = "\x01" x 8 } );
        my($sk) = Crypt::OpenPGP::Message->new( Data => $other )->pieces;
        my $raw = $save->($sk) . $ct;
        is eval { $pgp->decrypt( Data => $raw, Passphrase => $pass ) }, $text,
            'message with a session key for an unknown algorithm decrypts';
        is eval { $pgp->handle( Data => $raw,
                                PassphraseCallback => sub { $pass } )
                      ->{Plaintext} }, $text,
            '... and is handled';
    }

    ## Passphrase encrypted session key packets.
    my @s2k_warnings;
    local $SIG{__WARN__} = sub { push @s2k_warnings, @_ };
    my $sym = $pgp->encrypt( Passphrase => $pass, Data => $text )
        or die $pgp->errstr;
    my( $skesk, $enc ) = Crypt::OpenPGP::Message->new( Data => $sym )->pieces;
    isa_ok $skesk, 'Crypt::OpenPGP::SKSessionKey';
    ## The packet body is: version, cipher, S2k type, S2k hash, ...
    my $sym_msg = sub {
        my( $offset, $value, $extra ) = @_;
        my $body = $skesk->save;
        substr( $body, $offset, 1 ) = chr $value if defined $offset;
        $body .= $extra if defined $extra;
        chr(0xc3) . chr( length $body ) . $body . $save->($enc);
    };
    is eval { $pgp->decrypt( Data => $sym_msg->(), Passphrase => $pass ) },
        $text, 'rebuilt passphrase encrypted message decrypts';
    $fails->( 'passphrase session key with an unknown cipher',
              $sym_msg->( 1, 99 ), qr/Unsupported cipher algorithm/ );
    $fails->( 'passphrase session key with an unknown S2k specifier',
              $sym_msg->( 2, 9 ), qr/Unsupported S2k specifier/ );
    $fails->( 'passphrase session key with an unknown S2k hash',
              $sym_msg->( 3, 99 ), qr/Unsupported S2k hash algorithm/ );
    ## The trailing byte is read as a one-byte encrypted session key; it
    ## CFB-decrypts to one pseudo-random byte that is taken as the cipher
    ## algorithm, so which rejection fires depends on the random S2k salt.
    $fails->( 'passphrase session key packet with a trailing byte',
              $sym_msg->( undef, undef, 'x' ),
              qr/Session key is too short|Unsupported cipher algorithm|Bad checksum/ );
    is scalar(@s2k_warnings), 0,
        'no warnings from malformed passphrase session key packets'
        or diag @s2k_warnings;
}

## A signature names its issuer, and so chooses the key it is checked
## with. That key may be one that cannot sign, or one of another
## algorithm than the signature was made with.
{
    my $ring = Crypt::OpenPGP::KeyRing->new( Filename => $pubring );
    my $enc_key = $ring->find_keyblock_by_keyid( pack 'H*', $key_id )
                       ->encrypting_key;
    ok !$enc_key->key->can_sign, 'the encryption subkey cannot sign';
    my $rsa_id = pack 'H*', 'B7A9E538D7398C2F';
    my $rsa_kb = $ring->find_keyblock_by_keyid($rsa_id);
    is $rsa_kb->key_by_id($rsa_id)->key->alg, 'RSA', 'the ring has an RSA key';

    for my $case (
        [ 'signature naming a key that cannot sign', $enc_key->key_id ],
        [ 'DSA signature naming an RSA key',         $rsa_id ],
    ) {
        my( $name, $issuer ) = @$case;
        my $raw = make_sig( KeyID => $issuer );
        my $res = eval { $pgp->verify( Signature => $raw ) };
        is $@, '', "verify does not die: $name";
        ok !$res, "verify fails: $name";
        like $pgp->errstr, qr/not made with the algorithm of the key/,
            "error is as expected: $name";
        $res = eval { $pgp->handle( Data => $raw ) };
        is $@, '', "handle does not die: $name";
        ok !$res, "handle fails: $name";
    }

    ## A session key packet for the ElGamal subkey whose first value is
    ## the prime itself: decryption has no result for it.
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text )
        or die $pgp->errstr;
    my( $sk, $enc ) = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
    SKIP: {
        skip 'encryption key is not ElGamal', 5
            unless $enc_key->key->alg eq 'ElGamal';
        my $buf = Crypt::OpenPGP::Buffer->new;
        $buf->put_int8(3);
        $buf->put_bytes( $enc_key->key_id, 8 );
        $buf->put_int8( $enc_key->key->alg_id );
        $buf->put_mp_int( $enc_key->key->p );
        $buf->put_mp_int(5);
        my $body = $buf->bytes;
        my $raw = chr(0xc1) . chr(255) . pack( 'N', length $body ) . $body .
                  Crypt::OpenPGP::PacketFactory->save($enc);
        my $res = eval { $pgp->decrypt( Data => $raw, Passphrase => $pass ) };
        is $@, '', 'decrypt does not die on a session key equal to the prime';
        ok !defined $res, '... and fails';
        like $pgp->errstr, qr/Invalid encrypted session key/,
            '... with the expected error';
        $res = eval { $pgp->handle( Data => $raw,
                                    PassphraseCallback => sub { $pass } ) };
        is $@, '', 'handle does not die on it either';
        ok !$res, '... and fails';
    }

    ## decrypt() given a Key, and a message with no session key packet
    ## for it.
    my $sec = Crypt::OpenPGP::KeyRing->new( Filename => $secring )
                  ->find_keyblock_by_keyid( pack 'H*', $key_id )
                  ->encrypting_key;
    $sec->unlock($pass) or die $sec->errstr;
    is $pgp->decrypt( Data => $ct, Key => $sec ), $text,
        'decrypt with a Key decrypts a message for that key';
    $sk->{key_id} = "\x01" x 8;
    for my $case (
        [ 'session key for another key only',
          Crypt::OpenPGP::PacketFactory->save($sk) ],
        [ 'session key for another key, then encrypted data',
          Crypt::OpenPGP::PacketFactory->save( $sk, $enc ) ],
    ) {
        my( $name, $raw ) = @$case;
        my $res = eval { $pgp->decrypt( Data => $raw, Key => $sec ) };
        is $@, '', "decrypt with a Key does not die: $name";
        ok !defined $res, "decrypt with a Key fails: $name";
        like $pgp->errstr, qr/Can't find a secret key/,
            "error is as expected: $name";
    }
}
