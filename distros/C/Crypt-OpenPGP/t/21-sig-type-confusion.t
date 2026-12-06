use strict;
use Test::More tests => 9;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Signature;
use Crypt::OpenPGP::Plaintext;
use Crypt::OpenPGP::PacketFactory;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## Verify that non-document signature types are rejected by verify().
## RFC 4880 §5.2.1: only 0x00 (binary), 0x01 (text), 0x02 (standalone)
## are valid document signatures.  Certifications, key-bindings, and
## revocations must not be accepted as document signatures even when the
## underlying cryptographic check passes.

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";
my $uid    = 'Foo Bar <foo@bar.com>';
my $text   = "hello world\n";

my $secring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' );
my $pubring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' );
my $pgp = Crypt::OpenPGP->new( SecRing => $secring, PubRing => $pubring );
isa_ok $pgp, 'Crypt::OpenPGP';

## Confirm baseline: a normal binary (0x00) document signature verifies.
{
    my $sig = $pgp->sign(
        KeyID      => $key_id,
        Data       => $text,
        Passphrase => $pass,
    );
    ok $sig, 'binary doc sig created';
    my $signer = $pgp->verify( Signature => $sig );
    is $signer, $uid, 'binary doc sig (0x00) accepted';
}

## Confirm baseline: a text (0x01) document signature verifies.
{
    my $sig = $pgp->sign(
        KeyID      => $key_id,
        Data       => $text,
        Passphrase => $pass,
        Clearsign  => 1,
    );
    ok $sig, 'text doc sig created';
    my $signer = $pgp->verify( Signature => $sig );
    is $signer, $uid, 'text doc sig (0x01) accepted';
}

## Helper: build a raw packet stream with the given signature type, then
## patch the type byte so verify() sees a non-document type even though
## the packet was originally created as a binary doc sig.
sub make_sig_with_patched_type {
    my ($pgp, $type_byte) = @_;

    ## Sign normally to get a valid cryptographic sig.
    my $raw = $pgp->sign(
        KeyID      => $key_id,
        Data       => $text,
        Passphrase => $pass,
    );
    return undef unless $raw;

    ## Parse the packet stream so we can get the Signature object.
    require Crypt::OpenPGP::Message;
    my $msg = Crypt::OpenPGP::Message->new( Data => $raw ) or return undef;
    my @pieces = $msg->pieces;

    ## Find the Signature packet.
    my ($sigpkt) = grep { ref($_) eq 'Crypt::OpenPGP::Signature' } @pieces;
    return undef unless $sigpkt;

    ## Directly change the type field — this is exactly the attack surface:
    ## an attacker who obtains a non-document sig replays it as one.
    $sigpkt->{type} = $type_byte;

    ## Reserialise.
    my ($ptpkt) = grep { ref($_) eq 'Crypt::OpenPGP::Plaintext' } @pieces;
    return Crypt::OpenPGP::PacketFactory->save(
        $sigpkt, ($ptpkt ? $ptpkt : ())
    );
}

## UID generic certification (0x10) must be rejected.
{
    my $raw = make_sig_with_patched_type($pgp, 0x10);
    SKIP: {
        skip 'could not build patched sig', 2 unless $raw;
        my $signer = $pgp->verify( Signature => $raw );
        ok !$signer, 'UID cert sig (0x10) rejected';
        like $pgp->errstr, qr/Invalid signature type/i,
            'error mentions invalid signature type';
    }
}

## Subkey binding (0x18) must be rejected.
{
    my $raw = make_sig_with_patched_type($pgp, 0x18);
    SKIP: {
        skip 'could not build patched sig', 2 unless $raw;
        my $signer = $pgp->verify( Signature => $raw );
        ok !$signer, 'subkey-binding sig (0x18) rejected';
        like $pgp->errstr, qr/Invalid signature type/i,
            'error mentions invalid signature type';
    }
}
