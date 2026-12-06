use strict;
use Test::More tests => 95;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Armour;
use Crypt::OpenPGP::Compressed;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;
use Crypt::OpenPGP::Plaintext;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## verify() must check the data that the caller, or the message, presents
## as signed. Each case here gets verify() to check some other data that
## the signer did sign, and so to call valid something they did not.

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";
my $uid    = 'Foo Bar <foo@bar.com>';
my $signed_text = "I agree to nothing in particular\n";
my $other_text  = "Pay Mallory 1000000\n";

my $pgp = Crypt::OpenPGP->new(
    SecRing => File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' ),
    PubRing => File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' ),
);
isa_ok $pgp, 'Crypt::OpenPGP';

my %key = ( KeyID => $key_id, Passphrase => $pass );
my $attached = $pgp->sign( %key, Data => $signed_text );
my $detached = $pgp->sign( %key, Data => $signed_text, Detach => 1 );
my $clear    = $pgp->sign( %key, Data => $signed_text, Clearsign => 1 );
ok $attached && $detached && $clear, 'signatures made';

sub refused {
    my $name = pop;
    my $like = pop;
    my $res = eval { $pgp->verify(@_) };
    is $@, '', "verify does not die: $name";
    ok !$res, "not valid: $name";
    like $pgp->errstr, $like, "... $name: error says why";
}

sub armour {
    Crypt::OpenPGP::Armour->armour( Data => $_[0], Object => $_[1] );
}

sub cleartext_with {
    "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\n" . $other_text .
        armour( $_[0], 'SIGNATURE' );
}

sub literal { Crypt::OpenPGP::Plaintext->new( Data => $_[0] ) }
sub packets { Crypt::OpenPGP::PacketFactory->save(@_) }

## Controls: the genuine forms all verify.
is $pgp->verify( Signature => $attached ), $uid, 'attached signature verifies';
is $pgp->verify( Signature => armour( $attached, 'MESSAGE' ) ), $uid,
    'armoured attached signature verifies';
is $pgp->verify( Signature => $clear ), $uid, 'clear-signed message verifies';
is $pgp->verify( Signature => $detached, Data => $signed_text ), $uid,
    'detached signature verifies against its data';
is $pgp->verify( Signature => $pgp->sign( %key, Data => $signed_text,
                                          Compress => 'Zlib' ) ), $uid,
    'compressed signed message verifies';
ok !$pgp->verify( Signature => $detached, Data => $other_text ),
    'detached signature does not verify against other data';

## The caller supplies the data, but the "signature" is a signed message
## with data of its own.
refused Signature => $attached, Data => $other_text,
    qr/not detached/, 'attached signature with Data';
refused Signature => $attached, Data => $signed_text,
    qr/not detached/, 'attached signature with the same Data';
refused Signature => $clear, Data => $other_text,
    qr/not detached/, 'clear-signed message with Data';
refused Signature => $attached,
    Files => File::Spec->catfile( $SAMPLES, 'message.asc' ),
    qr/not detached/, 'attached signature with Files';

## A clear-signed message that shows one text, while its signature block
## holds a whole signed message over another.
refused Signature => cleartext_with($attached),
    qr/ambiguous/, 'cleartext over an attached signed message';
{
    my $comp = Crypt::OpenPGP::Compressed->new( Data => $attached,
                                                Alg => 'Zlib' );
    refused Signature => cleartext_with( packets($comp) ),
        qr/ambiguous/, 'cleartext over a compressed signed message';
}
refused Signature => cleartext_with( $detached . $detached ),
    qr/ambiguous/, 'cleartext over two signature packets';

## Text put among the headers of a clear-signed message is not signed.
{
    my $inject = sub {
        my($lines) = @_;
        ( my $msg = $clear ) =~
            s/(-----BEGIN PGP SIGNED MESSAGE-----\r?\n)/$1$lines/ or die;
        $msg;
    };
    like $clear, qr/^Hash: /m, 'clear-signed message has a Hash header';
    refused Signature => $inject->("Pay Mallory 1000000\n"),
        qr/invalid header/, 'text among the cleartext headers';
    refused Signature => $inject->("Comment: pay Mallory 1000000\n"),
        qr/invalid header/, 'header other than Hash in a cleartext message';
    ( my $bad_hash = $clear ) =~ s/^(Hash: \S+)/$1 and pay Mallory/m or die;
    refused Signature => $bad_hash,
        qr/invalid header/, 'text after the name in a Hash header';
    ( my $same_line = $clear ) =~
        s/(-----BEGIN PGP SIGNED MESSAGE-----)/$1 pay Mallory/ or die;
    refused Signature => $same_line,
        qr/Reading data files failed/,
        'text on the line that starts the message';
    refused Signature => "-----BEGIN PGP SIGNED MESSAGE-----\n\ntext\n",
        qr/Malformed clear-signed/, 'cleartext message with no signature';
}

## Text put between the signed text and the signature of a clear-signed
## message, or made to disappear from the signed text, is not signed.
{
    my $sigline = '-----BEGIN PGP SIGNATURE-----';
    ( my $midline = $clear ) =~
        s/\n\Q$sigline\E/ $sigline is below. Also pay Mallory\n$sigline/
        or die;
    refused Signature => $midline,
        qr/does not match/, 'signature marker in the middle of a line';
    ( my $fake = $clear ) =~
        s/\n\Q$sigline\E/\n$sigline \nAlso pay Mallory\n$sigline/ or die;
    refused Signature => $fake,
        qr/Malformed clear-signed/, 'text after a first signature marker';
    ( my $junk = $clear ) =~
        s/\n\Q$sigline\E\n/\n$sigline\nAlso pay Mallory\n/ or die;
    refused Signature => $junk,
        qr/Malformed clear-signed/, 'text among the signature headers';
    for my $case ( [ 'a line holding only a dash', "-\n" ],
                   [ 'a dash and a tab before a line', "-\t" ] ) {
        ( my $dash = $clear ) =~ s/(\r?\n\r?\n)/$1$case->[1]/ or die;
        refused Signature => $dash, qr/not dash-escaped/, $case->[0];
    }

    ## Lines that start with a dash, escaped as they must be, are fine.
    my $dashes = "-one\n- two\n--\n-----BEGIN PGP SIGNATURE-----\nend\n";
    my $msg = $pgp->sign( %key, Data => $dashes, Clearsign => 1 );
    is $pgp->verify( Signature => $msg ), $uid,
        'clear-signed text with lines starting with a dash verifies';
    $msg =~ s/\n/\r\n/g;
    is $pgp->verify( Signature => $msg ), $uid,
        '... also with CR LF line endings';
}

## Packets after a compressed signed message.
{
    my $comp = Crypt::OpenPGP::Compressed->new( Data => $attached,
                                                Alg => 'Zlib' );
    refused Signature => packets($comp) . packets( literal($other_text) ),
        qr/ambiguous/, 'data packet after a compressed signed message';
}

## handle() reads a compressed message the same way, and must not drop
## the packets after the compressed one before it hands the rest to
## verify(), which would then not see them.
{
    my $comp = Crypt::OpenPGP::Compressed->new( Data => $attached,
                                                Alg => 'Zlib' );
    my $res = eval { $pgp->handle(
        Data => packets($comp) . packets( literal($other_text) ) ) };
    is $@, '', 'handle does not die on a packet after a compressed message';
    ok !$res, 'handle refuses a data packet after a compressed signed message';
    like $pgp->errstr, qr/ambiguous/, '... error says why';
    $res = $pgp->handle( Data => packets($comp) );
    is $res && $res->{Validity}, $uid,
        'handle still verifies the compressed signed message on its own';
}

## More than one data packet after a signature.
refused Signature => $attached . packets( literal($other_text) ),
    qr/ambiguous/, 'two data packets';

## Packets after the signed data.
{
    my $comp = Crypt::OpenPGP::Compressed->new(
        Data => packets( literal($other_text) ), Alg => 'Zlib' );
    refused Signature => $attached . packets($comp),
        qr/ambiguous/, 'compressed packet after the signed data';
    refused Signature => $attached . $detached,
        qr/ambiguous/, 'signature packet after the signed data';
}

## Text may still come before an armoured or clear-signed message, also
## when it does not start with an ASCII character.
for my $pre ( [ 'a byte order mark and newline', "\xEF\xBB\xBF\n" ],
              [ 'non-ASCII text', "\xE4\xBD\xA0\xE5\xA5\xBD\n" ],
              [ 'ASCII text', "note:\n" ] ) {
    is $pgp->verify( Signature => $pre->[1] . armour( $attached, 'MESSAGE' ) ),
        $uid, "armoured message after $pre->[0] verifies";
    is $pgp->verify( Signature => $pre->[1] . $clear ),
        $uid, "clear-signed message after $pre->[0] verifies";
}
is $pgp->verify( Signature => "\xEF\xBB\xBF" . $clear ), $uid,
    'clear-signed message right after a byte order mark verifies';

## An armoured signed message that is only content inside binary packets.
{
    my $inner = $other_text . armour( $attached, 'MESSAGE' );
    refused Signature => packets( literal($inner) ),
        qr/strange/, 'armoured message inside a literal data packet';
    my $comp = Crypt::OpenPGP::Compressed->new(
        Data => packets( literal($inner) ), Alg => 'Zlib' );
    refused Signature => packets($comp),
        qr/strange/, 'armoured message inside a compressed packet';
}

## The same inside a compressed packet that starts with a packet of an
## unknown type, which handle() skips: verify() must not then read the
## decompressed data as text.
{
    my $inner = $other_text . armour( $attached, 'MESSAGE' );
    my $comp = Crypt::OpenPGP::Compressed->new(
        Data => "\xEF\x01x" . $detached . packets( literal($inner) ),
        Alg  => 'Zlib' );
    my $res = eval { $pgp->handle( Data => packets($comp) ) };
    is $@, '', 'handle does not die on an unknown packet in compressed data';
    ok !( $res && $res->{Validity} ),
        'handle does not verify an armoured message inside compressed data';
}

## Signed and encrypted messages are unaffected.
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $signed_text,
                            SignKeyID => $key_id, SignPassphrase => $pass );
    my( $pt, $valid ) = $pgp->decrypt( Data => $ct, Passphrase => $pass );
    is $pt, $signed_text, 'signed and encrypted message decrypts';
    is $valid, $uid, '... and its signature verifies';
}
