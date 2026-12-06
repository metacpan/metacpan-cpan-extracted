use strict;
use Test::More tests => 24;

use Crypt::OpenPGP;
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;
use Crypt::OpenPGP::Plaintext;
use Crypt::OpenPGP::Signature;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## A signature covers trailing whitespace like any other data. The one
## exception is the cleartext signature framework, where whitespace at
## the end of a line is left out of the hash. verify() used to try the
## hash both ways for every text signature, and took the mode of the
## literal data packet--which is not signed--as the sign that the data
## is text, so whitespace could be added to signed data.

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";

my $pgp = Crypt::OpenPGP->new(
    SecRing => File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' ),
    PubRing => File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' ),
);
isa_ok $pgp, 'Crypt::OpenPGP';

my $ring = Crypt::OpenPGP::KeyRing->new(
    Filename => File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' ) );
my $cert = $ring->find_keyblock_by_keyid( pack 'H*', $key_id )->signing_key;
$cert->unlock($pass);

## Change the literal data packet of a signed message.
sub tamper {
    my( $msg, $cb ) = @_;
    my @pieces = Crypt::OpenPGP::Message->new( Data => $msg )->pieces;
    $cb->($_) for grep { ref($_) eq 'Crypt::OpenPGP::Plaintext' } @pieces;
    Crypt::OpenPGP::PacketFactory->save(@pieces);
}

sub is_valid   { my $name = pop; ok  $pgp->verify(@_), $name }
sub isnt_valid { my $name = pop; ok !$pgp->verify(@_), $name }

## A binary signature (type 0x00). The mode of the literal data packet
## is not covered by the signature.
{
    my $signed = $pgp->sign( KeyID => $key_id, Passphrase => $pass,
                             Data => 'Pay 100', Compress => 0 );
    ok $signed, 'binary signature made';
    is_valid Signature => $signed, 'binary signature verifies';
    is_valid Signature => tamper( $signed, sub { $_[0]{mode} = 't' } ),
        '... also with the mode of the literal packet set to text';
    isnt_valid Signature => tamper( $signed, sub {
                    $_[0]{mode} = 't'; $_[0]{data} .= '   ' } ),
        '... but not with trailing whitespace added as well';
    isnt_valid Signature => tamper( $signed, sub {
                    $_[0]{mode} = 't'; $_[0]{data} .= "\r\n" } ),
        '... nor with a line ending added';
}

## A text signature (type 0x01) outside the cleartext framework, attached
## and detached: line endings are normalized, whitespace is signed.
{
    my $text = "hello\nworld\n";
    my $pt = Crypt::OpenPGP::Plaintext->new( Data => $text, Mode => 't' );
    my $sig = do {
        local $Crypt::OpenPGP::Globals::Trim_trailing_ws = 0;
        Crypt::OpenPGP::Signature->new( Data => $pt, Key => $cert,
                                        Type => 0x01 );
    };
    my $signed   = Crypt::OpenPGP::PacketFactory->save( $sig, $pt );
    my $detached = Crypt::OpenPGP::PacketFactory->save($sig);

    is_valid Signature => $signed, 'attached text signature verifies';
    is_valid Signature => tamper( $signed, sub {
                    $_[0]{data} =~ s/\n/\r\n/g } ),
        '... also with CR LF line endings';
    isnt_valid Signature => tamper( $signed, sub {
                    $_[0]{data} =~ s/hello/hello  / } ),
        '... but not with trailing spaces added to a line';
    isnt_valid Signature => tamper( $signed, sub {
                    $_[0]{data} =~ s/world/world\t/ } ),
        '... nor with a trailing tab added';
    isnt_valid Signature => tamper( $signed, sub {
                    $_[0]{mode} = 'b'; $_[0]{data} =~ s/hello/hello  / } ),
        '... whatever the mode of the literal packet';

    is_valid Signature => $detached, Data => $text,
        'detached text signature verifies';
    is_valid Signature => $detached, Data => "hello\r\nworld\r\n",
        '... also with CR LF line endings';
    isnt_valid Signature => $detached, Data => "hello  \nworld\n",
        '... but not with trailing spaces added to a line';
    isnt_valid Signature => $detached, Data => "hello\nworld\t\n",
        '... nor with a trailing tab added';
    isnt_valid Signature => $detached, Data => "hello\nworld!\n",
        '... nor with the text changed';
}

## A cleartext signature: whitespace at the end of a line is not part
## of the signed text, as the cleartext framework defines it.
{
    my $text = "hello  \nworld\t\n- dashed\n";
    my $signed = $pgp->sign( KeyID => $key_id, Passphrase => $pass,
                             Data => $text, Clearsign => 1 );
    like $signed, qr/^-----BEGIN PGP SIGNED MESSAGE-----/,
        'cleartext signature made';
    is_valid Signature => $signed, 'cleartext signature verifies';
    ( my $stripped = $signed ) =~ s/hello  \n/hello\n/;
    isnt $stripped, $signed, 'trailing whitespace removed from a line';
    is_valid Signature => $stripped, '... and it still verifies';
    ( my $padded = $signed ) =~ s/world\t\n/world \t \n/;
    is_valid Signature => $padded, 'more trailing whitespace still verifies';
    ( my $changed = $signed ) =~ s/world/w orld/;
    isnt_valid Signature => $changed, 'whitespace inside a line does not';
    ( $changed = $signed ) =~ s/hello/hallo/;
    isnt_valid Signature => $changed, 'changed text does not';
}

## The sample cleartext message made by GnuPG still verifies.
{
    my $gpg = Crypt::OpenPGP->new(
        PubRing => File::Spec->catfile( $SAMPLES, 'gpg', 'sha2.pub' ) );
    ok $gpg->verify( SigFile => File::Spec->catfile( $SAMPLES, 'sha2.asc' ) ),
        'sample cleartext message made by GnuPG verifies';
}
