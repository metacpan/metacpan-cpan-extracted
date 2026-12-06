use strict;
use Test::More tests => 34;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## An encrypted data packet without an MDC (tag 9) is not integrity
## protected: changes to the ciphertext go undetected. encrypt() must
## produce MDC packets by default, and decrypt() must refuse a packet
## without one unless RequireMDC => 0 is passed.

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";
my $text   = "Pay Alice 0100 dollars. " x 4;

my $secring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' );
my $pubring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' );
my $pgp = Crypt::OpenPGP->new( SecRing => $secring, PubRing => $pubring );
isa_ok $pgp, 'Crypt::OpenPGP';

## The encrypted data packet of a message, and whether it has an MDC.
sub enc_packet {
    my($ct) = @_;
    my($enc) = grep { ref($_) eq 'Crypt::OpenPGP::Ciphertext' }
               Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
    $enc;
}

## encrypt() defaults to MDC, for public-key and passphrase encryption.
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text );
    ok $ct, 'public-key ciphertext is defined';
    ok enc_packet($ct)->{is_mdc}, 'encrypt uses an MDC packet by default';
    is $pgp->decrypt( Data => $ct, Passphrase => $pass ), $text,
        'default output decrypts by default';

    $ct = $pgp->encrypt( Passphrase => $pass, Data => $text );
    ok $ct, 'passphrase ciphertext is defined';
    ok enc_packet($ct)->{is_mdc},
        'passphrase encryption uses an MDC packet by default';
    is $pgp->decrypt( Data => $ct, Passphrase => $pass ), $text,
        'default passphrase output decrypts by default';
}

## A message without an MDC is refused unless RequireMDC => 0.
for my $how ( [ 'public-key', Recipients => $key_id ],
              [ 'passphrase', Passphrase => $pass ] ) {
    my( $name, @arg ) = @$how;
    my $ct = $pgp->encrypt( @arg, Data => $text, MDC => 0 );
    ok $ct, "$name: non-MDC ciphertext is defined";
    ok !enc_packet($ct)->{is_mdc}, "$name: MDC => 0 turns the MDC off";

    my $pt = $pgp->decrypt( Data => $ct, Passphrase => $pass );
    ok !defined $pt, "$name: decrypt refuses a message with no MDC";
    like $pgp->errstr, qr/not integrity protected.*RequireMDC => 0/,
        "$name: error names the problem and the override";

    $pt = $pgp->decrypt( Data => $ct, Passphrase => $pass, RequireMDC => 1 );
    ok !defined $pt, "$name: decrypt refuses with RequireMDC => 1";

    $pt = $pgp->decrypt( Data => $ct, Passphrase => $pass, RequireMDC => 0 );
    is $pt, $text, "$name: decrypt accepts it with RequireMDC => 0";
}

## The reason for the default: a changed non-MDC message decrypts to
## changed plaintext with no error, while a changed MDC message fails.
{
    my $flip = sub {
        my( $ct, $from_end ) = @_;
        my @p = Crypt::OpenPGP::Message->new( Data => $ct )->pieces;
        substr( $p[-1]{ciphertext},
                length( $p[-1]{ciphertext} ) - $from_end, 1 ) ^= chr(0x08);
        Crypt::OpenPGP::PacketFactory->save(@p);
    };

    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text, MDC => 0 );
    my $pt = $pgp->decrypt( Data => $flip->( $ct, 12 ), Passphrase => $pass,
                            RequireMDC => 0 );
    ok defined $pt, 'changed non-MDC message still decrypts when allowed';
    isnt $pt, $text, '... to different plaintext';
    like $pt, qr/Pay Alice 0180 d/, '... with the amount changed';

    $ct = $pgp->encrypt( Recipients => $key_id, Data => $text );
    $pt = $pgp->decrypt( Data => $flip->( $ct, 12 + 22 ), Passphrase => $pass );
    ok !defined $pt, 'changed MDC message is rejected';
    like $pgp->errstr, qr/does not match MDC/, '... by the MDC check';
}

## handle() passes RequireMDC through to decrypt().
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text, MDC => 0 );
    my $cb = sub { $pass };
    my $res = $pgp->handle( Data => $ct, PassphraseCallback => $cb );
    ok !$res, 'handle refuses a message with no MDC';
    like $pgp->errstr, qr/not integrity protected/,
        'handle reports that the message is not integrity protected';
    $res = $pgp->handle( Data => $ct, PassphraseCallback => $cb,
                         RequireMDC => 0 );
    is $res->{Plaintext}, $text, 'handle accepts it with RequireMDC => 0';
}

## The PGP5 compatibility mode exists for software without MDC support:
## it neither produces nor requires an MDC, but can be overridden.
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text,
                            Compat => 'PGP5' );
    ok $ct, 'PGP5 compat ciphertext is defined';
    ok !enc_packet($ct)->{is_mdc}, 'PGP5 compat does not use an MDC';
    is $pgp->decrypt( Data => $ct, Passphrase => $pass, Compat => 'PGP5' ),
        $text, 'PGP5 compat decrypts a message with no MDC';
    ok !defined $pgp->decrypt( Data => $ct, Passphrase => $pass,
                               Compat => 'PGP5', RequireMDC => 1 ),
        'PGP5 compat refuses it with RequireMDC => 1';
    ok enc_packet( $pgp->encrypt( Recipients => $key_id, Data => $text,
                                  Compat => 'GnuPG' ) )->{is_mdc},
        'GnuPG compat uses an MDC';
}

## Only a defined false value turns the check off.
{
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => $text, MDC => 0 );
    ok !defined $pgp->decrypt( Data => $ct, Passphrase => $pass,
                               RequireMDC => undef ),
        'decrypt refuses a message with no MDC with RequireMDC => undef';
    like $pgp->errstr, qr/not integrity protected/,
        '... and says that the message is not integrity protected';
}
