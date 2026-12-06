use strict;
use Test::More tests => 24;

use Crypt::OpenPGP;
use Crypt::OpenPGP::KeyRing;
use Crypt::OpenPGP::KeyServer;
use HTTP::Response;

our $SAMPLES;
unshift @INC, 't/';
require 'test-common.pl';
use File::Spec;

## The keyserver must be asked for the full 64-bit key ID, and whatever
## it returns must be checked against the key ID that was requested.
## No network access: LWP::UserAgent::request is replaced below.

my $key_id   = '39F560A90D7F1559';
my $packed   = pack 'H*', $key_id;
my $pass     = "foobar";
my $uid      = 'Foo Bar <foo@bar.com>';

my $pubring  = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.pub' );
my $secring  = File::Spec->catfile( $SAMPLES, 'gpg', 'ring.sec' );
my $otherpub = File::Spec->catfile( $SAMPLES, 'gpg', 'sha2.pub' );

## Armour a keyblock the way a keyserver would serve it (the local-only
## ring trust packets in the sample rings are not exported).
sub armoured {
    my($kb) = @_;
    require Crypt::OpenPGP::Armour;
    require Crypt::OpenPGP::PacketFactory;
    Crypt::OpenPGP::Armour->armour(
        Data   => Crypt::OpenPGP::PacketFactory->save(
                      grep { ref($_) ne 'Crypt::OpenPGP::Trust' }
                      @{ $kb->{order} } ),
        Object => 'PUBLIC KEY BLOCK',
    );
}

my $good  = armoured( Crypt::OpenPGP::KeyRing->new( Filename => $pubring )
                ->find_keyblock_by_keyid($packed) );
my $wrong = armoured( Crypt::OpenPGP::KeyRing->new( Filename => $otherpub )
                ->find_keyblock_by_index(0) );

my($body, @urls);
{
    no warnings 'redefine';
    *LWP::UserAgent::request = sub {
        push @urls, $_[1]->uri->as_string;
        HTTP::Response->new( 200, 'OK', [], $body );
    };
}

my $server = Crypt::OpenPGP::KeyServer->new( Server => 'keys.example' );
isa_ok $server, 'Crypt::OpenPGP::KeyServer';

## Matching key is accepted, and the full key ID is sent.
{
    ($body, @urls) = ($good);
    my $kb = $server->find_keyblock_by_keyid($packed);
    isa_ok $kb, 'Crypt::OpenPGP::KeyBlock';
    is $kb->key->key_id, $packed, 'returned keyblock has the requested key';
    like $urls[0], qr/search=0x39f560a90d7f1559$/i,
        'full 16-digit key ID is sent to the keyserver';
}

## A key that does not match the requested key ID is discarded.
{
    ($body, @urls) = ($wrong);
    my $kb = $server->find_keyblock_by_keyid($packed);
    ok !$kb, 'non-matching key from keyserver is rejected';
    like $server->errstr, qr/no key matching KeyID/,
        'error says the returned key does not match';
}

## Short key IDs are refused without contacting the server.
{
    ($body, @urls) = ($good);
    my $kb = $server->find_keyblock_by_keyid( substr $packed, -4, 4 );
    ok !$kb, 'short KeyID is rejected';
    is scalar(@urls), 0, 'no request made for a short KeyID';
}

## verify() with AutoKeyRetrieve: the signer's key is not in the local ring.
my $signer = Crypt::OpenPGP->new( SecRing => $secring, PubRing => $pubring );
my $sig = $signer->sign( KeyID => $key_id, Data => "hello\n",
                         Passphrase => $pass );
ok $sig, 'signature created';

my $pgp = Crypt::OpenPGP->new( PubRing         => $otherpub,
                               KeyServer       => 'keys.example',
                               AutoKeyRetrieve => 1 );
{
    ($body, @urls) = ($good);
    my $res = $pgp->verify( Signature => $sig );
    is $res, $uid, 'verify succeeds with matching key from keyserver';
}
{
    ($body, @urls) = ($wrong);
    my $res = eval { $pgp->verify( Signature => $sig ) };
    is $@, '', 'verify does not die on non-matching key from keyserver';
    ok !$res, 'verify fails with non-matching key from keyserver';
    like $pgp->errstr, qr/Could not find public key/, 'error is reported';
}

## encrypt() with AutoKeyRetrieve must not use a non-matching key.
{
    ($body, @urls) = ($wrong);
    my $ct = $pgp->encrypt( Recipients => $key_id, Data => "hello\n" );
    ok !$ct, 'encrypt refuses non-matching key from keyserver';
    like $pgp->errstr, qr/No known recipients/, 'no recipient was selected';
}

## find_keyblock_by_uid(): an index entry names its key in the link to
## it. SKS puts the 64-bit key ID in the href and the 32-bit one in the
## link text; Hockeypuck puts the fingerprint in the href and the 64-bit
## key ID in the text. Either must be followed; a 32-bit key ID alone
## must not be.
{
    my $fp_hex = unpack 'H*', Crypt::OpenPGP::KeyRing->new( Filename => $pubring )
                     ->find_keyblock_by_keyid($packed)->key->fingerprint;
    my $index;
    no warnings 'redefine';
    local *LWP::UserAgent::request = sub {
        my $url = $_[1]->uri->as_string;
        push @urls, $url;
        HTTP::Response->new( 200, 'OK', [],
                             $url =~ /op=index/ ? $index : $good );
    };
    my $entry = sub {
        my( $href, $text, $flag ) = @_;
        qq{pub  2048R/<a href="/pks/lookup?op=get&amp;search=0x$href">} .
        qq{$text</a> 2014-01-01 } . ( $flag || '' ) .
        qq{<a href="/pks/lookup?op=vindex&amp;search=0x$href">} .
        qq{Foo Bar &lt;foo\@bar.com&gt;</a>\n};
    };

    ($index, @urls) = ( $entry->( lc $key_id, substr $key_id, -8 ) );
    my @kbs = $server->find_keyblock_by_uid('foo@bar.com');
    is scalar @kbs, 1, 'SKS-style index entry is followed';
    is $kbs[0]->key->key_id, $packed, '... to the right key';
    like $urls[0], qr/op=index&search=foo%40bar\.com$/, 'index is searched';
    like $urls[1], qr/op=get&search=0x39f560a90d7f1559$/i,
        'key is fetched by the 64-bit key ID from the href';

    ($index, @urls) = ( $entry->( $fp_hex, $key_id ) );
    @kbs = $server->find_keyblock_by_uid('foo@bar.com');
    is scalar @kbs, 1, 'Hockeypuck-style index entry is followed';
    like $urls[1], qr/op=get&search=0x39f560a90d7f1559$/i,
        'key is fetched by the 64-bit key ID from the text';

    ($index, @urls) = ( $entry->( substr( $key_id, -8 ), substr $key_id, -8 ) );
    @kbs = $server->find_keyblock_by_uid('foo@bar.com');
    is scalar @kbs, 0, 'entry with only a short key ID is skipped';
    is scalar @urls, 1, '... and no key is fetched for it';

    ($index, @urls) = ( $entry->( lc $key_id, substr( $key_id, -8 ),
                                  '*** KEY REVOKED *** ' ) );
    @kbs = $server->find_keyblock_by_uid('foo@bar.com');
    is scalar @kbs, 0, 'revoked entry is skipped by default';
}
