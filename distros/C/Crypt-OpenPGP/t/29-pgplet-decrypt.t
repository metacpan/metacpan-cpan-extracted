use strict;
use Test::More;

use Crypt::OpenPGP;
use Crypt::OpenPGP::Ciphertext;
use Crypt::OpenPGP::Constants qw( DEFAULT_CIPHER );
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::Message;
use Crypt::OpenPGP::PacketFactory;
use Crypt::OpenPGP::SessionKey;
use Crypt::OpenPGP::Util;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;
use File::Temp qw( tempdir );
use IPC::Open3;
use Math::BigInt;
use Symbol qw( gensym );

## pgplet --decrypt prints the text of a signed and encrypted message.
## When the signature on it is bad, or cannot be checked, it must say so
## and exit with a failure status: it used to print the text, say
## nothing and exit successfully.

eval { require Term::ReadKey; 1 }
    or plan skip_all => 'pgplet needs Term::ReadKey';
plan tests => 24;

my $key_id = '39F560A90D7F1559';
my $pass   = "foobar";
my $uid    = 'Foo Bar <foo@bar.com>';
my $text   = "signed text\n";

my $secring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' );
my $pubring = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' );
my $pgplet  = File::Spec->catfile( 'bin', 'pgplet' );

my $pgp = Crypt::OpenPGP->new( SecRing => $secring, PubRing => $pubring );
my $enc_key = Crypt::OpenPGP::KeyRing->new( Filename => $pubring )
                  ->find_keyblock_by_keyid( pack 'H*', $key_id )
                  ->encrypting_key;

## Encrypt packets to the sample key, with an MDC.
sub encrypted {
    my($inner) = @_;
    my $ks  = Crypt::OpenPGP::Cipher->new(DEFAULT_CIPHER)->keysize;
    my $key = Crypt::OpenPGP::Util::get_random_bytes($ks);
    my $sk = Crypt::OpenPGP::SessionKey->new(
        Key => $enc_key, SymKey => $key, Cipher => DEFAULT_CIPHER )
        or die Crypt::OpenPGP::SessionKey->errstr;
    my $enc = Crypt::OpenPGP::Ciphertext->new(
        MDC => 1, SymKey => $key, Data => $inner, Cipher => DEFAULT_CIPHER );
    Crypt::OpenPGP::PacketFactory->save( $sk, $enc );
}

my $dir = tempdir( CLEANUP => 1 );
sub pgplet_run {
    my($name, $data, @args) = @_;
    my $file = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $file or die "$file: $!";
    binmode $fh;
    print $fh $data;
    close $fh;

    my( $in, $out, $err ) = ( undef, undef, gensym );
    my $pid = open3( $in, $out, $err, $^X, '-Ilib', $pgplet,
                     '--keyring', $pubring, '--secret-keyring', $secring,
                     @args, $file );
    print $in "$pass\n";
    close $in;
    my $stdout = do { local $/; <$out> };
    my $stderr = do { local $/; <$err> };
    waitpid $pid, 0;
    ( $stdout, $stderr, $? >> 8 );
}
sub pgplet_decrypt { pgplet_run( @_, '--decrypt' ) }

my $signed = $pgp->sign( KeyID => $key_id, Passphrase => $pass,
                         Data => $text ) or die $pgp->errstr;

## A good signature.
{
    my( $out, $err, $status ) = pgplet_decrypt( 'good.pgp',
                                                encrypted($signed) );
    is $out, $text, 'good signature: the text is printed';
    like $err, qr/Good signature from "\Q$uid\E"/,
        'good signature: reported as good';
    is $status, 0, 'good signature: exit status is 0';
}

## The signed text altered: the signature cannot be verified.
{
    ( my $forged = $signed ) =~ s/signed text/FORGED text/ or die;
    my( $out, $err, $status ) = pgplet_decrypt( 'forged.pgp',
                                                encrypted($forged) );
    like $out, qr/FORGED text/, 'altered text: the text is printed';
    like $err, qr/Signature verification failed/,
        'altered text: the failure is reported';
    unlike $err, qr/Good signature/, 'altered text: not reported as good';
    isnt $status, 0, 'altered text: exit status is not 0';
}

## The signature itself altered: it is a bad signature.
{
    my( $sig, $pt ) = Crypt::OpenPGP::Message->new( Data => $signed )->pieces;
    isa_ok $sig, 'Crypt::OpenPGP::Signature';
    my($prop) = grep { defined $sig->{$_} } qw( r c );
    ok $prop, 'signature value found';
    $sig->{$prop} = Math::BigInt->new("$sig->{$prop}")->badd(1);
    my( $out, $err, $status ) = pgplet_decrypt( 'bad.pgp',
        encrypted( Crypt::OpenPGP::PacketFactory->save( $sig, $pt ) ) );
    is $out, $text, 'bad signature: the text is printed';
    like $err, qr/Bad signature/, 'bad signature: reported as bad';
    unlike $err, qr/Good signature/, 'bad signature: not reported as good';
    isnt $status, 0, 'bad signature: exit status is not 0';
}

## A message that is not signed at all.
{
    my $literal = Crypt::OpenPGP::PacketFactory->save(
        Crypt::OpenPGP::Plaintext->new( Data => $text ) );
    my( $out, $err, $status ) = pgplet_decrypt( 'unsigned.pgp',
                                                encrypted($literal) );
    is $out, $text, 'unsigned message: the text is printed';
    unlike $err, qr/signature/i, 'unsigned message: no signature report';
    is $status, 0, 'unsigned message: exit status is 0';
    unlike $err, qr/uninitialized/, 'unsigned message: no warnings';
}

## Without a command, pgplet verifies a signed message. A bad signature
## must be a failure there too: it used to print "Bad signature." and
## exit with status 0, the same as a good one.
{
    my( $out, $err, $status ) = pgplet_run( 'good.sig', $signed );
    like $err, qr/Good signature from "\Q$uid\E"/,
        'no command, good signature: reported as good';
    is $status, 0, 'no command, good signature: exit status is 0';

    my( $sig, $pt ) = Crypt::OpenPGP::Message->new( Data => $signed )->pieces;
    my($prop) = grep { defined $sig->{$_} } qw( r c );
    $sig->{$prop} = Math::BigInt->new("$sig->{$prop}")->badd(1);
    ( $out, $err, $status ) = pgplet_run( 'bad.sig',
        Crypt::OpenPGP::PacketFactory->save( $sig, $pt ) );
    like $err, qr/Bad signature/, 'no command, bad signature: reported as bad';
    unlike $err, qr/Good signature/,
        'no command, bad signature: not reported as good';
    isnt $status, 0, 'no command, bad signature: exit status is not 0';

    ( my $forged = $signed ) =~ s/signed text/FORGED text/ or die;
    ( $out, $err, $status ) = pgplet_run( 'forged.sig', $forged );
    like $err, qr/verif/i, 'no command, altered text: the failure is reported';
    isnt $status, 0, 'no command, altered text: exit status is not 0';
}
